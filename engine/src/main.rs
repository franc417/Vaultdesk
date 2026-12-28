//! VaultDesk engine: encrypted qcow2 disks and QEMU control. Passphrases travel only over stdin.
use std::io::{BufRead, BufReader, Read, Write};
use std::os::unix::{fs::DirBuilderExt, net::UnixStream};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::{collections::HashMap, env, fs, time::Duration};

type Res = Result<(), String>;
fn err(e: impl std::fmt::Display) -> String { e.to_string() }

fn home() -> PathBuf {
    env::var_os("VAULTDESK_HOME").map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(env::var_os("HOME").unwrap_or_default()).join("VaultDesk"))
}

/// Private directory for sockets. Falls back when XDG_RUNTIME_DIR is missing.
fn run_dir() -> Result<PathBuf, String> {
    let d = env::var_os("XDG_RUNTIME_DIR").map(|p| PathBuf::from(p).join("vaultdesk"))
        .unwrap_or_else(|| home().join(".run"));
    fs::DirBuilder::new().recursive(true).mode(0o700).create(&d).map_err(err)?;
    Ok(d)
}

fn check_name(n: &str) -> Res {
    let ok = !n.is_empty() && n.len() <= 40 && !n.starts_with('-') && n != "isos"
        && n.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_');
    if ok { Ok(()) } else { Err("Name: use up to 40 letters, numbers, - or _".into()) }
}

/// QEMU splits option strings on commas, so literal commas are doubled.
fn esc(p: &Path) -> String { p.display().to_string().replace(',', ",,") }

fn passphrase() -> Result<String, String> {
    let mut s = String::new();
    std::io::stdin().read_to_string(&mut s).map_err(err)?;
    Ok(s.trim_end_matches(|c| c == '\n' || c == '\r').to_string())
}

fn conf(name: &str) -> Result<HashMap<String, String>, String> {
    let text = fs::read_to_string(home().join(name).join("vm.conf")).map_err(|_| format!("No machine named {name}"))?;
    Ok(text.lines().filter_map(|l| l.split_once('=')).map(|(k, v)| (k.into(), v.into())).collect())
}

fn feed(mut cmd: Command, secret: &str) -> Res {
    let mut child = cmd.stdin(Stdio::piped()).spawn().map_err(|e| format!("Could not run QEMU: {e}"))?;
    child.stdin.take().ok_or("no stdin")?.write_all(secret.as_bytes()).map_err(err)?;
    let status = child.wait().map_err(err)?;
    if status.success() { Ok(()) } else { Err(format!("QEMU failed ({status})")) }
}

fn create(name: &str, disk: u32, ram: u32, cpus: u32, iso: &str) -> Res {
    check_name(name)?;
    if !(4..=4000).contains(&disk) || !(512..=262144).contains(&ram) || !(1..=64).contains(&cpus) {
        return Err("Disk 4-4000 GB, memory 512-262144 MB, CPUs 1-64".into());
    }
    let iso = fs::canonicalize(iso).map_err(|_| "ISO file not found".to_string())?;
    let is_iso = iso.extension().is_some_and(|e| e.eq_ignore_ascii_case("iso"));
    let pass = passphrase()?;
    if pass.chars().count() < 8 { return Err("Passphrase needs at least 8 characters".into()); }
    fs::create_dir_all(home()).map_err(err)?;
    let dir = home().join(name);
    fs::DirBuilder::new().mode(0o700).create(&dir).map_err(|_| format!("{name} already exists"))?;
    let mut c = Command::new("qemu-img");
    c.args(if is_iso { ["create", "-q", "-f"] } else { ["convert", "-q", "-O"] }).args(["qcow2", "--object", "secret,id=k,file=/dev/stdin",
            "-o", "encrypt.format=luks,encrypt.key-secret=k"]);
    if is_iso { c.arg(dir.join("disk.qcow2")).arg(format!("{disk}G")); } else { c.arg(&iso).arg(dir.join("disk.qcow2")); }
    let made = feed(c, &pass).and_then(|_| fs::write(dir.join("vm.conf"),
        format!("cpus={cpus}\nram={ram}\ndisk={}\niso={}\n", if is_iso { disk } else { 0 }, if is_iso { iso.display().to_string() } else { String::new() })).map_err(err));
    if made.is_err() { let _ = fs::remove_dir_all(&dir); }
    made
}

fn qmp(name: &str, command: &str) -> Result<String, String> {
    let s = UnixStream::connect(run_dir()?.join(format!("{name}.qmp"))).map_err(|_| format!("{name} is not running"))?;
    s.set_read_timeout(Some(Duration::from_secs(2))).map_err(err)?;
    let mut w = s.try_clone().map_err(err)?;
    let mut r = BufReader::new(s);
    let mut line = String::new();
    r.read_line(&mut line).map_err(err)?; // greeting
    let mut reply = String::new();
    for c in ["qmp_capabilities", command] {
        let msg = if c.starts_with('{') { c.to_string() } else { format!("{{\"execute\":\"{c}\"}}") };
        writeln!(w, "{msg}").map_err(err)?;
        loop {
            reply.clear();
            if r.read_line(&mut reply).map_err(err)? == 0 { return Ok(reply); }
            if reply.contains("\"error\"") { return Err(reply); }
            if reply.contains("\"return\"") { break; }
        }
    }
    Ok(reply)
}

fn state(name: &str) -> &'static str {
    match qmp(name, "query-status") {
        Ok(r) if r.contains("\"paused\"") => "paused",
        Ok(_) => "running",
        Err(_) => "off",
    }
}

fn start(name: &str) -> Res {
    check_name(name)?;
    let c = conf(name)?;
    if state(name) != "off" { return Err(format!("{name} is already running")); }
    let get = |k: &str| c.get(k).cloned().unwrap_or_default();
    let pass = passphrase()?;
    let (run, disk) = (run_dir()?, home().join(name).join("disk.qcow2"));
    let (spice, mon) = (run.join(format!("{name}.spice")), run.join(format!("{name}.qmp")));
    let _ = fs::remove_file(&spice);
    let mut q = Command::new("qemu-system-x86_64");
    q.args(["-name", name, "-machine", "q35", "-m", &get("ram"), "-smp", &get("cpus")]);
    if fs::OpenOptions::new().read(true).write(true).open("/dev/kvm").is_ok() {
        q.args(["-enable-kvm", "-cpu", "host"]);
    } else {
        eprintln!("warning: /dev/kvm is not usable, the machine will be very slow");
    }
    q.args(["-object", "secret,id=k,file=/dev/stdin", "-drive"])
        .arg(format!("file={},if=virtio,format=qcow2,discard=unmap,encrypt.key-secret=k", esc(&disk)));
    let iso = get("iso");
    if Path::new(&iso).is_file() { q.args(["-cdrom", &iso]); }
    // Disk first, then CD: an empty disk falls through to the installer.
    let nic = match get("net").as_str() {
        "offline" => "none".to_string(),
        "bridged" => {
            if !Path::new("/sys/class/net/br0/bridge").exists() { return Err("No bridge br0. See Bridged networking in the README.".into()); }
            "bridge,id=n0,br=br0,model=virtio-net-pci".to_string()
        }
        "isolated" => "user,id=n0,model=virtio-net-pci,restrict=on".to_string(),
        _ => match get("fwd").split_once(':') {
            Some((h, g)) => format!("user,id=n0,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:{h}-:{g}"),
            None => "user,id=n0,model=virtio-net-pci".to_string(),
        },
    };
    q.args(["-nic", &nic]);
    q.arg("-pidfile").arg(run.join(format!("{name}.pid")));
    q.args(["-boot", "order=cd", "-vga", "virtio", "-display", "none",
            "-device", "virtio-serial-pci", "-chardev", "spicevmc,id=agent,name=vdagent",
            "-device", "virtserialport,chardev=agent,name=com.redhat.spice.0",
            "-audiodev", "spice,id=snd", "-device", "intel-hda", "-device", "hda-output,audiodev=snd", "-spice"])
        .arg(format!("unix=on,addr={},disable-ticketing=on", esc(&spice)))
        .arg("-qmp").arg(format!("unix:{},server=on,wait=off", esc(&mon)));
    // Folder sharing. Must come after the virtio-serial bus above.
    q.args(["-chardev", "spiceport,id=dav,name=org.spice-space.webdav.0",
            "-device", "virtserialport,chardev=dav,name=org.spice-space.webdav.0"]);
    feed(q, &pass)
}

fn set(name: &str, cpus: u32, ram: u32, net: &str, fwd: &str) -> Res {
    check_name(name)?;
    let c = conf(name)?;
    let port = |p: &str| p.parse::<u16>().is_ok_and(|v| v > 0);
    if !(1..=64).contains(&cpus) || !(512..=262144).contains(&ram) || !["nat", "offline", "isolated", "bridged"].contains(&net)
        || !(fwd.is_empty() || fwd.split_once(':').is_some_and(|(h, g)| port(h) && port(g))) {
        return Err("Check CPUs, memory, network and port (host:guest)".into());
    }
    let g = |k: &str| c.get(k).cloned().unwrap_or_default();
    fs::write(home().join(name).join("vm.conf"),
        format!("cpus={cpus}\nram={ram}\ndisk={}\niso={}\nnet={net}\nfwd={fwd}\n", g("disk"), g("iso"))).map_err(err)
}

/// Official installer images, checked against the publisher's SHA-256 list.
fn download(distro: &str) -> Res {
    let (base, sums, end) = match distro {
        "kali" => ("https://cdimage.kali.org/current/", "SHA256SUMS", "installer-amd64.iso"),
        "debian" => ("https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/", "SHA256SUMS", "-amd64-netinst.iso"),
        "ubuntu" => ("https://releases.ubuntu.com/26.04/", "SHA256SUMS", "desktop-amd64.iso"),
        "arch" => ("https://geo.mirror.pkgbuild.com/iso/latest/", "sha256sums.txt", "archlinux-x86_64.iso"),
        _ => return Err("Choose kali, debian, ubuntu or arch".into()),
    };
    let out = |c: &mut Command| -> Result<String, String> {
        let o = c.output().map_err(err)?;
        if o.status.success() { Ok(String::from_utf8_lossy(&o.stdout).into()) } else { Err(String::from_utf8_lossy(&o.stderr).into()) }
    };
    let base = env::var("VAULTDESK_MIRROR").unwrap_or_else(|_| base.to_string());
    let list = out(Command::new("curl").args(["-fsSL", &format!("{base}{sums}")]))?;
    let (hash, file) = list.lines().filter_map(|l| l.split_once(char::is_whitespace))
        .map(|(h, f)| (h, f.trim().trim_start_matches('*')))
        .find(|(_, f)| f.ends_with(end) && !f.contains("edu") && !f.contains("mac") && !f.contains('/'))
        .ok_or("Image not found in the publisher's list")?;
    let dir = home().join("isos");
    fs::create_dir_all(&dir).map_err(err)?;
    let (done, part) = (dir.join(file), dir.join(format!("{file}.part")));
    if !done.exists() {
        let url = format!("{base}{file}");
        let total: u64 = out(Command::new("curl").args(["-fsSLI", &url]))?.lines()
            .filter_map(|l| l.to_ascii_lowercase().strip_prefix("content-length:").and_then(|v| v.trim().parse().ok())).last().unwrap_or(0);
        let mut child = Command::new("curl").args(["-fsSL", "--retry", "3", "-C", "-", "-o"]).arg(&part).arg(&url).spawn().map_err(err)?;
        loop {
            if let Some(status) = child.try_wait().map_err(err)? {
                if !status.success() { return Err("Download failed. Try again to resume it.".into()); }
                break;
            }
            let got = fs::metadata(&part).map(|m| m.len()).unwrap_or(0);
            if writeln!(std::io::stdout(), "PROGRESS {got} {total}").is_err() { let _ = child.kill(); return Err("Cancelled".into()); }
            std::thread::sleep(Duration::from_millis(400));
        }
        println!("VERIFY");
        if !out(Command::new("sha256sum").arg(&part))?.starts_with(hash) {
            let _ = fs::remove_file(&part);
            return Err("Checksum does not match, download removed".into());
        }
        fs::rename(&part, &done).map_err(err)?;
    }
    println!("{}", done.display());
    Ok(())
}

fn main() {
    let args: Vec<String> = env::args().skip(1).collect();
    let a: Vec<&str> = args.iter().map(String::as_str).collect();
    let num = |s: &str| s.parse::<u32>().unwrap_or(0);
    let result = match a.as_slice() {
        ["list"] => {
            let mut names: Vec<String> = fs::read_dir(home()).into_iter().flatten().flatten()
                .filter_map(|e| e.file_name().into_string().ok()).filter(|n| check_name(n).is_ok()).collect();
            names.sort();
            for n in names {
                if let Ok(c) = conf(&n) {
                    let g = |k: &str| c.get(k).cloned().unwrap_or_default();
                    let iso = g("iso").to_lowercase();
                    let os = ["Kali", "Debian", "Ubuntu", "Arch"].iter().find(|o| iso.rsplit('/').next().unwrap_or("").contains(&o.to_lowercase())).copied().unwrap_or("Linux");
                    println!("{n}\t{}\t{}\t{}\t{}\t{}\t{}\t{os}", g("cpus"), g("ram"), g("disk"), state(&n), g("net"), g("fwd"));
                }
            }
            Ok(())
        }
        ["create", n, disk, ram, cpus, iso] => create(n, num(disk), num(ram), num(cpus), iso),
        ["start", n] => start(n),
        ["set", n, cpus, ram, net, fwd] => set(n, num(cpus), num(ram), net, fwd),
        ["download", d] => download(d),
        ["cable", n, v] => check_name(n).and_then(|_| qmp(n, &format!("{{\"execute\":\"set_link\",\"arguments\":{{\"name\":\"n0\",\"up\":{}}}}}", *v == "on")).map(|_| ())),
        ["reset", n] => check_name(n).and_then(|_| qmp(n, "system_reset").map(|_| ())),
        ["sock", n] => check_name(n).and_then(|_| { println!("{}", run_dir()?.join(format!("{n}.spice")).display()); Ok(()) }),
        [cmd @ ("pause" | "resume" | "shutdown" | "kill"), n] => check_name(n).and_then(|_| {
            let q = match *cmd { "pause" => "stop", "resume" => "cont", "shutdown" => "system_powerdown", _ => "quit" };
            qmp(n, q).map(|_| ())
        }),
        ["delete", n] => check_name(n).and_then(|_| {
            conf(n)?;
            if state(n) != "off" { return Err("Shut the machine down first".into()); }
            fs::remove_dir_all(home().join(n)).map_err(err)
        }),
        _ => Err("usage: vaultdesk-engine list | create NAME DISK_GB RAM_MB CPUS ISO | start|sock|pause|resume|shutdown|kill|delete NAME".into()),
    };
    if let Err(e) = result { eprintln!("{e}"); std::process::exit(1); }
}
