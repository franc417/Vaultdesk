//! VaultDesk engine: encrypted qcow2 disks and QEMU control. Passphrases travel only over stdin.
use std::io::{BufRead, BufReader, Read, Write};
use std::os::unix::{fs::{DirBuilderExt, MetadataExt, PermissionsExt}, net::UnixStream};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::{collections::HashMap, env, fs, time::Duration};

type Res = Result<(), String>;
const DISTROS: [&str; 5] = ["alpine", "kali", "debian", "ubuntu", "arch"];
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

/// Asks the guest agent to power off. The order is only sent once the agent answers a ping,
/// so it can never sit in the queue and shut the machine down later.
fn agent_shutdown(name: &str) -> Option<()> {
    let s = UnixStream::connect(run_dir().ok()?.join(format!("{name}.qga"))).ok()?;
    s.set_read_timeout(Some(Duration::from_secs(1))).ok()?;
    let mut w = s.try_clone().ok()?;
    writeln!(w, "{{\"execute\":\"guest-ping\"}}").ok()?;
    let mut line = String::new();
    BufReader::new(s).read_line(&mut line).ok()?;
    if line.contains("\"return\"") { writeln!(w, "{{\"execute\":\"guest-shutdown\"}}").ok()?; }
    Some(())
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
        .arg(format!("file={},if=none,id=disk,format=qcow2,discard=unmap,encrypt.key-secret=k", esc(&disk)));
    // bootindex: the disk first, so an empty disk falls through to the installer CD.
    q.args(["-device", "virtio-blk-pci,drive=disk,bootindex=0"]);
    let iso = get("iso");
    if Path::new(&iso).is_file() {
        q.arg("-drive").arg(format!("file={},if=none,id=cd,media=cdrom,readonly=on", esc(Path::new(&iso))));
        q.args(["-device", "ide-cd,drive=cd,bootindex=1"]);
    }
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
    q.args(["-vga", "virtio", "-display", "none",
            "-device", "virtio-serial-pci", "-chardev", "spicevmc,id=agent,name=vdagent",
            "-device", "virtserialport,chardev=agent,name=com.redhat.spice.0",
            "-audiodev", "spice,id=snd", "-device", "intel-hda", "-device", "hda-output,audiodev=snd", "-spice"])
        .arg(format!("unix=on,addr={},disable-ticketing=on", esc(&spice)))
        .arg("-qmp").arg(format!("unix:{},server=on,wait=off", esc(&mon)));
    // Absolute pointer (no mouse grab) and, if chosen, a folder the guest mounts with tag "shared".
    q.args(["-device", "qemu-xhci", "-device", "usb-tablet"]);
    // Express install: a read-only USB drive with the unattended setup, until the guest reports success.
    let (seed, log) = (home().join(name).join("seed"), home().join(name).join("install.log"));
    if fs::read(&log).is_ok_and(|l| String::from_utf8_lossy(&l).contains("VD-INSTALLED")) { let _ = fs::remove_dir_all(&seed); }
    if seed.is_dir() {
        q.arg("-drive").arg(format!("file=fat:{},format=raw,if=none,id=seed,readonly=on", esc(&seed)));
        q.args(["-device", "virtio-blk-pci,drive=seed"]);
        q.arg("-serial").arg(format!("file:{}", log.display()));
    }
    q.arg("-chardev").arg(format!("socket,id=qga,path={},server=on,wait=off", esc(&run.join(format!("{name}.qga")))));
    q.args(["-device", "virtserialport,chardev=qga,name=org.qemu.guest_agent.0"]);
    let share = get("share");
    if Path::new(&share).is_dir() {
        q.arg("-virtfs").arg(format!("local,path={},mount_tag=shared,security_model=none", esc(Path::new(&share))));
    }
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
        format!("cpus={cpus}\nram={ram}\ndisk={}\niso={}\nnet={net}\nfwd={fwd}\nshare={}\n", g("disk"), g("iso"), g("share"))).map_err(err)
}

fn status_file(d: &str) -> PathBuf { home().join("isos/.status").join(d) }

/// State, bytes done, total bytes, message, worker process id.
fn put(d: &str, state: &str, got: u64, total: u64, info: &str, pid: u32) {
    let file = status_file(d);
    let tmp = file.with_extension("tmp");
    let _ = fs::create_dir_all(home().join("isos/.status"));
    if fs::write(&tmp, format!("{state}\t{got}\t{total}\t{}\t{pid}", info.replace(['\t', '\n'], " "))).is_ok() { let _ = fs::rename(tmp, file); }
}

fn status(d: &str) -> Option<Vec<String>> {
    let mut v: Vec<String> = fs::read_to_string(status_file(d)).ok()?.split('\t').map(String::from).collect();
    if v.len() != 5 { return None; }
    if (v[0] == "downloading" || v[0] == "checking") && !Path::new("/proc").join(&v[4]).exists() { v[0] = "stopped".into(); }
    Some(v)
}

fn active(d: &str) -> bool { status(d).is_some_and(|v| v[0] == "downloading" || v[0] == "checking") }

/// Starts a worker in its own session, so the download outlives the app.
fn begin(d: &str) -> Res {
    if !DISTROS.contains(&d) { return Err("Choose alpine, kali, debian, ubuntu or arch".into()); }
    if active(d) { return Ok(()); }
    let child = Command::new("setsid").arg(env::current_exe().map_err(err)?).args(["fetch", d])
        .stdin(Stdio::null()).stdout(Stdio::null()).stderr(Stdio::null()).spawn().map_err(err)?;
    put(d, "downloading", 0, 0, "Starting", child.id());
    Ok(())
}

fn cancel(d: &str) -> Res {
    if !DISTROS.contains(&d) { return Err("Unknown download".into()); }
    if active(d) {
        if let Some(v) = status(d) { let _ = Command::new("kill").args(["--", &format!("-{}", v[4])]).status(); }
    }
    let _ = fs::remove_file(status_file(d));
    Ok(())
}

fn output(c: &mut Command) -> Result<String, String> {
    let o = c.output().map_err(err)?;
    if o.status.success() { Ok(String::from_utf8_lossy(&o.stdout).into()) } else { Err(String::from_utf8_lossy(&o.stderr).into()) }
}

/// Official installer images, checked against the publisher's SHA-256 list.
fn download(distro: &str) -> Result<String, String> {
    // The first address provides the checksum list; extra ones are additional sources.
    let (bases, sums, pattern): (&[&str], &str, &str) = match distro {
        "alpine" => (&["https://dl-cdn.alpinelinux.org/alpine/latest-stable/releases/x86_64/"], "latest-releases.yaml", "alpine-standard-"),
        "kali" => (&["https://cdimage.kali.org/current/", "https://kali.download/base-images/current/"], "SHA256SUMS", "installer-amd64.iso"),
        "debian" => (&["https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/"], "SHA256SUMS", "-amd64-netinst.iso"),
        "ubuntu" => (&["https://releases.ubuntu.com/26.04/", "https://mirrors.edge.kernel.org/ubuntu-releases/26.04/"], "SHA256SUMS", "desktop-amd64.iso"),
        _ => (&["https://geo.mirror.pkgbuild.com/iso/latest/"], "sha256sums.txt", "archlinux-x86_64.iso"),
    };
    let bases: Vec<String> = match env::var("VAULTDESK_MIRROR") { Ok(m) => vec![m], Err(_) => bases.iter().map(|b| b.to_string()).collect() };
    let list = output(Command::new("curl").args(["-fsSL", &format!("{}{sums}", bases[0])]))?;
    let found = if distro == "alpine" {
        let mut lines = list.lines().map(str::trim)
            .skip_while(|l| !l.strip_prefix("file: ").is_some_and(|f| f.starts_with(pattern) && f.ends_with(".iso")));
        let file = lines.next().and_then(|l| l.strip_prefix("file: "));
        file.zip(lines.find_map(|l| l.strip_prefix("sha256: "))).map(|(f, h)| (h.to_string(), f.to_string()))
    } else {
        list.lines().filter_map(|l| l.split_once(char::is_whitespace))
            .map(|(h, f)| (h.to_string(), f.trim().trim_start_matches('*').to_string()))
            .find(|(_, f)| f.ends_with(pattern) && !f.contains("edu") && !f.contains("mac"))
    };
    let (hash, file) = found.filter(|(_, f)| !f.contains('/')).ok_or("Image not found in the publisher's list")?;
    let dir = home().join("isos");
    fs::create_dir_all(&dir).map_err(err)?;
    let (done, part) = (dir.join(&file), dir.join(format!("{file}.part")));
    if done.exists() { return Ok(file); }
    let urls: Vec<String> = bases.iter().map(|b| format!("{b}{file}")).collect();
    let total: u64 = output(Command::new("curl").args(["-fsSLI", &urls[0]]))?.lines()
        .filter_map(|l| l.to_ascii_lowercase().strip_prefix("content-length:").and_then(|v| v.trim().parse().ok())).last().unwrap_or(0);
    // Allocated blocks, not file length: parallel downloads write a file with gaps.
    let have = || fs::metadata(&part).map(|m| m.blocks() * 512).unwrap_or(0);
    let free: u64 = output(Command::new("df").arg("-Pk").arg(&dir))?.lines().nth(1)
        .and_then(|l| l.split_whitespace().nth(3)).and_then(|v| v.parse().ok()).map(|k: u64| k * 1024).unwrap_or(u64::MAX);
    if total.saturating_sub(have()) > free { return Err(format!("Not enough space: {} MB needed, {} MB free", total / 1_000_000, free / 1_000_000)); }
    let parallel = Command::new("aria2c").arg("--version").stdout(Stdio::null()).status().is_ok_and(|s| s.success());
    let mut c = if parallel {
        let mut c = Command::new("aria2c");
        c.args(["-q", "-x16", "-s16", "-k1M", "--file-allocation=none", "--continue=true", "--always-resume=false", "--auto-file-renaming=false", "--max-tries=5", "-d"])
            .arg(&dir).arg("-o").arg(format!("{file}.part")).args(&urls);
        c
    } else {
        let mut c = Command::new("curl");
        c.args(["-fsSL", "--retry", "3", "-C", "-", "-o"]).arg(&part).arg(&urls[0]);
        c
    };
    let mut child = c.spawn().map_err(err)?;
    loop {
        if let Some(s) = child.try_wait().map_err(err)? {
            if !s.success() { return Err("Download failed. Start it again to resume.".into()); }
            break;
        }
        put(distro, "downloading", have().min(total.max(1)), total, &file, std::process::id());
        std::thread::sleep(Duration::from_millis(500));
    }
    put(distro, "checking", total, total, &file, std::process::id());
    if !output(Command::new("sha256sum").arg(&part))?.starts_with(&hash) {
        let _ = fs::remove_file(&part);
        return Err("Checksum does not match, download removed".into());
    }
    fs::rename(&part, &done).map_err(err)?;
    Ok(file)
}

fn fetch(d: &str) -> Res {
    let (state, info) = match download(d) { Ok(f) => ("done", f), Err(e) => ("error", e) };
    put(d, state, 0, 0, &info, std::process::id());
    let _ = Command::new("notify-send").args(["VaultDesk", &format!("{d}: {state} {info}")]).status();
    Ok(())
}

/// Unattended Alpine install: an overlay the live CD applies by itself.
fn express(name: &str, user: &str) -> Res {
    check_name(name)?;
    conf(name)?;
    if user == "root" || user.len() > 30 || !user.starts_with(|c: char| c.is_ascii_lowercase())
        || !user.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-' || c == '_') {
        return Err("Guest user name: small letters, numbers, - or _, starting with a letter".into());
    }
    let pass = passphrase()?;
    if pass.is_empty() { return Err("Choose a password for the guest".into()); }
    let mut child = Command::new("openssl").args(["passwd", "-6", "-stdin"])
        .stdin(Stdio::piped()).stdout(Stdio::piped()).spawn().map_err(err)?;
    child.stdin.take().ok_or("no stdin")?.write_all(pass.as_bytes()).map_err(err)?;
    let out = child.wait_with_output().map_err(err)?;
    let hash = String::from_utf8_lossy(&out.stdout).trim().to_string();
    if !out.status.success() || !hash.starts_with("$6$") { return Err("Could not hash the password with openssl".into()); }
    let dir = home().join(name);
    let (tree, seed) = (dir.join("ovl"), dir.join("seed"));
    let put = |path: &str, text: &str| -> Res {
        let p = tree.join(path);
        fs::create_dir_all(p.parent().ok_or("bad path")?).map_err(err)?;
        fs::write(p, text).map_err(err)
    };
    let install = include_str!("../../guest/express/install.sh")
        .replace("@USER@", user).replace("@HOST@", &name.replace('_', "-")).replace("@HASH@", &hash);
    put("etc/.default_boot_services", "")?;
    put("etc/issue", "VaultDesk is installing this machine by itself. Do not log in, just wait.\n\n")?;
    put("etc/vd-setup.sh", include_str!("../../guest/setup.sh"))?;
    put("etc/vd-first.sh", include_str!("../../guest/express/first-boot.sh"))?;
    put("etc/vd-express.sh", &install)?;
    put("etc/local.d/vd-express.start", "#!/bin/sh\nsetsid sh /etc/vd-express.sh </dev/null >/dev/tty1 2>&1 &\n")?;
    fs::set_permissions(tree.join("etc/local.d/vd-express.start"), fs::Permissions::from_mode(0o755)).map_err(err)?;
    fs::create_dir_all(tree.join("etc/runlevels/default")).map_err(err)?;
    std::os::unix::fs::symlink("/etc/init.d/local", tree.join("etc/runlevels/default/local")).map_err(err)?;
    fs::create_dir_all(&seed).map_err(err)?;
    // Root ownership and normal modes inside the guest, whatever they are here.
    let ok = Command::new("tar").args(["--owner=0", "--group=0", "--numeric-owner", "--mode=u+w,a+rX", "-C"]).arg(&tree)
        .arg("-czf").arg(seed.join("vd.apkovl.tar.gz")).arg("etc").status().map_err(err)?.success();
    let _ = fs::remove_dir_all(&tree);
    if ok { Ok(()) } else { Err("Could not build the install overlay".into()) }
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
                    let os = ["Alpine", "Kali", "Debian", "Ubuntu", "Arch"].iter().find(|o| iso.rsplit('/').next().unwrap_or("").contains(&o.to_lowercase())).copied().unwrap_or("Linux");
                    println!("{n}\t{}\t{}\t{}\t{}\t{}\t{}\t{os}", g("cpus"), g("ram"), g("disk"), state(&n), g("net"), g("fwd"));
                }
            }
            Ok(())
        }
        ["create", n, disk, ram, cpus, iso] => create(n, num(disk), num(ram), num(cpus), iso),
        ["start", n] => start(n),
        ["set", n, cpus, ram, net, fwd] => set(n, num(cpus), num(ram), net, fwd),
        ["download", d] => begin(d),
        ["check", n] => check_name(n).and_then(|_| {
            let mut c = Command::new("qemu-io");
            c.args(["-r", "-U", "--object", "secret,id=k,file=/dev/stdin", "-c", "quit", "--image-opts"])
                .arg(format!("driver=qcow2,encrypt.key-secret=k,file.filename={}", esc(&home().join(n).join("disk.qcow2"))));
            feed(c, &passphrase()?).map_err(|_| "Wrong passphrase".to_string())
        }),
        ["express", n, user] => express(n, user),
        ["share", n] => check_name(n).and_then(|_| conf(n)).map(|c| println!("{}", c.get("share").cloned().unwrap_or_default())),
        ["share", n, dir] => check_name(n).and_then(|_| {
            conf(n)?;
            if !dir.is_empty() && !Path::new(dir).is_dir() || dir.contains('\n') { return Err("Choose an existing folder".into()); }
            let file = home().join(n).join("vm.conf");
            let old = fs::read_to_string(&file).map_err(err)?;
            let mut new: String = old.lines().filter(|l| !l.starts_with("share=")).map(|l| format!("{l}\n")).collect();
            new.push_str(&format!("share={dir}\n"));
            fs::write(file, new).map_err(err)
        }),
        ["fetch", d] if DISTROS.contains(d) => fetch(d),
        ["cancel", d] => cancel(d),
        ["downloads"] => {
            for d in DISTROS { if let Some(v) = status(d) { println!("{d}\t{}", v[..4].join("\t")); } }
            Ok(())
        }
        ["cable", n, v] => check_name(n).and_then(|_| qmp(n, &format!("{{\"execute\":\"set_link\",\"arguments\":{{\"name\":\"n0\",\"up\":{}}}}}", *v == "on")).map(|_| ())),
        ["reset", n] => check_name(n).and_then(|_| qmp(n, "system_reset").map(|_| ())),
        ["sock", n] => check_name(n).and_then(|_| { println!("{}", run_dir()?.join(format!("{n}.spice")).display()); Ok(()) }),
        [cmd @ ("pause" | "resume" | "shutdown" | "kill"), n] => check_name(n).and_then(|_| {
            let q = match *cmd { "pause" => "stop", "resume" => "cont", "shutdown" => "system_powerdown", _ => "quit" };
            if *cmd == "shutdown" { agent_shutdown(n); }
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
