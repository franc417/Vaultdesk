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
    // bootindex: disk, then CD. Index 0 is left for the installer kernel of an automatic install.
    q.args(["-device", "virtio-blk-pci,drive=disk,bootindex=1"]);
    let iso = get("iso");
    if Path::new(&iso).is_file() {
        q.arg("-drive").arg(format!("file={},if=none,id=cd,media=cdrom,readonly=on", esc(Path::new(&iso))));
        q.args(["-device", "ide-cd,drive=cd,bootindex=2"]);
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
    for i in 0..3 {
        q.arg("-chardev").arg(format!("spicevmc,id=usb{i},name=usbredir"));
        q.args(["-device", &format!("usb-redir,chardev=usb{i}")]);
    }
    // Automatic install: answers stay attached until the guest reports success.
    let (auto, log) = (home().join(name).join("auto"), home().join(name).join("install.log"));
    let done = |l: &Path| fs::read(l).is_ok_and(|b| String::from_utf8_lossy(&b).contains("VD-INSTALLED"));
    if done(&log) { let _ = fs::remove_dir_all(&auto); }
    let kind = fs::read_to_string(auto.join("kind")).unwrap_or_default();
    let boots_installer = auto.join("vmlinuz").is_file();
    if auto.is_dir() {
        q.arg("-serial").arg(format!("file:{}", log.display()));
        if matches!(kind.as_str(), "alpine" | "arch" | "ubuntu") {
            let label = if kind == "alpine" { "" } else { ",label=CIDATA" };
            q.arg("-drive").arg(format!("driver=vvfat,dir={},if=none,id=seed,readonly=on{label}", esc(&auto.join("disk"))));
            q.args(["-device", "virtio-blk-pci,drive=seed"]);
        }
        if boots_installer {
            q.arg("-no-reboot").arg("-kernel").arg(auto.join("vmlinuz")).arg("-initrd").arg(auto.join("initrd"))
                .arg("-append").arg(fs::read_to_string(auto.join("append")).unwrap_or_default());
        }
    }
    q.arg("-chardev").arg(format!("socket,id=qga,path={},server=on,wait=off", esc(&run.join(format!("{name}.qga")))));
    q.args(["-device", "virtserialport,chardev=qga,name=org.qemu.guest_agent.0"]);
    let share = get("share");
    if Path::new(&share).is_dir() {
        q.arg("-virtfs").arg(format!("local,path={},mount_tag=shared,security_model=none", esc(Path::new(&share))));
    }
    feed(q, &pass)?;
    if boots_installer && done(&log) { println!("RELAUNCH"); }
    Ok(())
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

const DESKTOPS: [&str; 6] = ["xfce", "lxqt", "mate", "gnome", "plasma", "none"];

fn run(c: &mut Command, what: &str) -> Res {
    if c.status().map_err(|e| format!("{what}: {e}"))?.success() { Ok(()) } else { Err(format!("{what} failed")) }
}

/// Unattended install: each distro gets the answer file its own installer reads.
fn express(name: &str, user: &str, desktop: &str, flags: &str) -> Res {
    check_name(name)?;
    let iso = conf(name)?.get("iso").cloned().unwrap_or_default();
    if user == "root" || user.len() > 30 || !user.starts_with(|c: char| c.is_ascii_lowercase())
        || !user.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-' || c == '_') {
        return Err("Guest user name: small letters, numbers, - or _, starting with a letter".into());
    }
    if !DESKTOPS.contains(&desktop) || !flags.split(',').all(|f| ["", "autologin", "dev", "tz"].contains(&f)) {
        return Err("Unknown desktop or option".into());
    }
    let file = Path::new(&iso).file_name().unwrap_or_default().to_string_lossy().to_lowercase();
    let kind = ["alpine", "kali", "debian", "ubuntu", "arch"].into_iter().find(|k| file.contains(k))
        .ok_or("Automatic install works with Alpine, Arch, Debian, Kali and Ubuntu ISOs")?;
    let pass = passphrase()?;
    if pass.is_empty() { return Err("Choose a password for the guest".into()); }
    let mut child = Command::new("openssl").args(["passwd", "-6", "-stdin"])
        .stdin(Stdio::piped()).stdout(Stdio::piped()).spawn().map_err(err)?;
    child.stdin.take().ok_or("no stdin")?.write_all(pass.as_bytes()).map_err(err)?;
    let out = child.wait_with_output().map_err(err)?;
    let hash = String::from_utf8_lossy(&out.stdout).trim().to_string();
    if !out.status.success() || !hash.starts_with("$6$") { return Err("Could not hash the password with openssl".into()); }
    let zone = fs::read_link("/etc/localtime").ok()
        .and_then(|p| p.to_string_lossy().split_once("zoneinfo/").map(|(_, z)| z.to_string()))
        .filter(|z| flags.contains("tz") && z.chars().all(|c| c.is_ascii_alphanumeric() || "_+-/".contains(c)))
        .unwrap_or_default();
    let host = name.replace('_', "-");
    let (mirror, path) = if kind == "kali" { ("http.kali.org", "kali") } else { ("deb.debian.org", "debian") };
    let fill = |t: &str| t.replace("@USER@", user).replace("@HOST@", &host).replace("@HASH@", &hash)
        .replace("@DESKTOP@", desktop).replace("@FLAGS@", flags).replace("@TZ@", &zone)
        .replace("@MIRROR@", mirror).replace("@DIR@", path);
    let auto = home().join(name).join("auto");
    let _ = fs::remove_dir_all(&auto);
    let (disk, work) = (auto.join("disk"), auto.join("work"));
    let put = |p: PathBuf, text: String| -> Res {
        fs::create_dir_all(p.parent().ok_or("bad path")?).map_err(err)?;
        fs::write(p, text).map_err(err)
    };
    fs::create_dir_all(&disk).map_err(err)?;
    put(auto.join("kind"), kind.into())?;
    let post = fill(include_str!("../../guest/express/post.sh"));
    let setup = include_str!("../../guest/setup.sh").to_string();
    // Copies the installer's kernel out of the ISO so that answers can be passed to it.
    let kernel = |kernel: &str, initrd: &str, args: &str| -> Res {
        fs::create_dir_all(&work).map_err(err)?;
        run(Command::new("bsdtar").arg("-xf").arg(&iso).arg("-C").arg(&work).args([kernel, initrd]), "Reading the ISO (bsdtar)")?;
        for (from, to) in [(kernel, "vmlinuz"), (initrd, "initrd")] {
            fs::rename(work.join(from), auto.join(to)).map_err(err)?;
            fs::set_permissions(auto.join(to), fs::Permissions::from_mode(0o600)).map_err(err)?;
        }
        put(auto.join("append"), args.into())
    };
    match kind {
        "alpine" => {
            let tree = work.clone();
            put(tree.join("etc/.default_boot_services"), String::new())?;
            put(tree.join("etc/issue"), "VaultDesk is installing this machine by itself. Do not log in, just wait.\n\n".into())?;
            put(tree.join("etc/vd-setup.sh"), setup)?;
            put(tree.join("etc/vd-post.sh"), post)?;
            put(tree.join("etc/vd-first.sh"), include_str!("../../guest/express/first-boot.sh").into())?;
            put(tree.join("etc/vd-express.sh"), fill(include_str!("../../guest/express/install.sh")))?;
            let start = tree.join("etc/local.d/vd-express.start");
            put(start.clone(), "#!/bin/sh\nsetsid sh /etc/vd-express.sh </dev/null >/dev/tty1 2>&1 &\n".into())?;
            fs::set_permissions(start, fs::Permissions::from_mode(0o755)).map_err(err)?;
            fs::create_dir_all(tree.join("etc/runlevels/default")).map_err(err)?;
            std::os::unix::fs::symlink("/etc/init.d/local", tree.join("etc/runlevels/default/local")).map_err(err)?;
            run(Command::new("tar").args(["--owner=0", "--group=0", "--numeric-owner", "--mode=u+w,a+rX", "-C"]).arg(&tree)
                .arg("-czf").arg(disk.join("vd.apkovl.tar.gz")).arg("etc"), "Building the install overlay")?;
        }
        "arch" | "ubuntu" => {
            put(disk.join("meta-data"), format!("instance-id: vd-{host}\nlocal-hostname: {host}\n"))?;
            put(disk.join("vd-post.sh"), post)?;
            put(disk.join("vd-setup.sh"), setup)?;
            if kind == "arch" {
                put(disk.join("user-data"), include_str!("../../guest/express/arch.yaml").into())?;
                put(disk.join("arch.sh"), fill(include_str!("../../guest/express/arch.sh")))?;
            } else {
                put(disk.join("user-data"), fill(include_str!("../../guest/express/ubuntu.yaml")))?;
                kernel("casper/vmlinuz", "casper/initrd", "autoinstall")?;
            }
        }
        _ => {
            kernel("install.amd/vmlinuz", "install.amd/initrd.gz", "auto=true priority=critical")?;
            put(work.join("preseed.cfg"), fill(include_str!("../../guest/express/preseed.cfg")))?;
            put(work.join("vd/vd-post.sh"), post)?;
            put(work.join("vd/vd-setup.sh"), setup)?;
            // The answers join the installer's initrd as a second archive.
            run(Command::new("sh").arg("-c")
                .arg("printf 'preseed.cfg\\nvd\\nvd/vd-post.sh\\nvd/vd-setup.sh\\n' | cpio -o -H newc --quiet | gzip >> ../initrd")
                .current_dir(&work), "Adding answers to the installer (cpio)")?;
        }
    }
    let _ = fs::remove_dir_all(&work);
    Ok(())
}

/// The machine's folder, for work that needs it shut down.
fn off(name: &str) -> Result<PathBuf, String> {
    check_name(name)?;
    conf(name)?;
    if state(name) != "off" { return Err("Shut the machine down first".into()); }
    Ok(home().join(name))
}

fn set_conf(dir: &Path, key: &str, value: &str) -> Res {
    let file = dir.join("vm.conf");
    let old = fs::read_to_string(&file).map_err(err)?;
    let mut new: String = old.lines().filter(|l| l.split_once('=').map(|p| p.0) != Some(key)).map(|l| format!("{l}\n")).collect();
    new.push_str(&format!("{key}={value}\n"));
    fs::write(file, new).map_err(err)
}

fn info(disk: &Path) -> Result<String, String> {
    output(Command::new("qemu-img").args(["info", "-U", "-f", "qcow2"]).arg(disk))
}

/// Keeps the shown disk size in step after a resize or a rollback.
fn record_size(dir: &Path) -> Res {
    let text = info(&dir.join("disk.qcow2"))?;
    let bytes = text.lines().find(|l| l.starts_with("virtual size:")).and_then(|l| l.split_once('('))
        .and_then(|(_, r)| r.split_whitespace().next()).and_then(|b| b.parse::<u64>().ok()).ok_or("Cannot read the disk size")?;
    set_conf(dir, "disk", &(bytes >> 30).to_string())
}

/// Runs qemu-img on the encrypted disk, with the passphrase from stdin.
fn on_disk(dir: &Path, command: &str, before: &[&str], after: &[&str]) -> Res {
    let mut c = Command::new("qemu-img");
    c.arg(command).args(["--object", "secret,id=k,file=/dev/stdin"]).args(before).arg("--image-opts")
        .arg(format!("driver=qcow2,encrypt.key-secret=k,file.filename={}", esc(&dir.join("disk.qcow2")))).args(after);
    feed(c, &passphrase()?).map_err(|_| "That did not work. Check the passphrase and free space.".to_string())
}

fn snapshot(name: &str, action: &str, tag: &str) -> Res {
    check_name(tag)?;
    let dir = off(name)?;
    let flag = match action { "create" => "-c", "revert" => "-a", _ => "-d" };
    if action == "create" && snapshots(name)?.iter().any(|(t, _)| t == tag) { return Err("A snapshot with that name exists".into()); }
    on_disk(&dir, "snapshot", &[flag, tag], &[])?;
    record_size(&dir)
}

fn snapshots(name: &str) -> Result<Vec<(String, String)>, String> {
    check_name(name)?;
    let text = info(&home().join(name).join("disk.qcow2"))?;
    Ok(text.lines().skip_while(|l| !l.starts_with("Snapshot list:")).skip(2)
        .take_while(|l| l.starts_with(|c: char| c.is_ascii_digit()))
        .filter_map(|l| {
            let w: Vec<&str> = l.split_whitespace().collect();
            let day = w.iter().position(|p| p.len() == 10 && p.as_bytes()[4] == b'-')?;
            Some((w.get(1)?.to_string(), format!("{} {}", w[day], w.get(day + 1)?.get(..5)?)))
        }).collect())
}

fn grow(name: &str, gb: u32) -> Res {
    let dir = off(name)?;
    if !(4..=4000).contains(&gb) { return Err("Disk 4-4000 GB".into()); }
    on_disk(&dir, "resize", &[], &[&format!("{gb}G")])
        .map_err(|_| "Could not grow the disk. Check the passphrase. The new size must be larger.".to_string())?;
    record_size(&dir)
}

fn fresh(name: &str) -> Result<PathBuf, String> {
    check_name(name)?;
    let dir = home().join(name);
    if dir.exists() { return Err(format!("{name} already exists")); }
    Ok(dir)
}

/// Removes what must not follow a copy: host paths, forwarded ports and installer state.
fn scrub(dir: &Path, keep_iso: bool) -> Res {
    set_conf(dir, "fwd", "")?;
    if !keep_iso { set_conf(dir, "iso", "")?; set_conf(dir, "share", "")?; }
    Ok(())
}

fn clone(name: &str, new: &str) -> Res {
    let from = off(name)?;
    let to = fresh(new)?;
    fs::DirBuilder::new().mode(0o700).create(&to).map_err(err)?;
    let done = run(Command::new("cp").args(["--reflink=auto", "--sparse=always"]).arg(from.join("disk.qcow2")).arg(to.join("disk.qcow2")), "Copying the disk")
        .and_then(|_| fs::copy(from.join("vm.conf"), to.join("vm.conf")).map_err(err))
        .and_then(|_| scrub(&to, true));
    if done.is_err() { let _ = fs::remove_dir_all(&to); }
    done
}

/// One file holding the disk (still encrypted) and the settings.
fn backup(name: &str, dest: &str) -> Res {
    off(name)?;
    let part = format!("{dest}.part");
    let done = run(Command::new("tar").arg("-C").arg(home()).arg("-cf").arg(&part)
        .args([format!("{name}/disk.qcow2"), format!("{name}/vm.conf")]), "Writing the backup")
        .and_then(|_| fs::rename(&part, dest).map_err(err));
    if done.is_err() { let _ = fs::remove_file(&part); }
    done
}

/// Treats the file as untrusted: exactly two plain files, and a disk that points nowhere else.
fn restore(file: &str, new: &str) -> Res {
    let to = fresh(new)?;
    let list = output(Command::new("tar").arg("-tf").arg(file))?;
    let mut names: Vec<&str> = list.lines().collect();
    names.sort();
    let old = names.first().and_then(|n| n.strip_suffix("/disk.qcow2")).ok_or("Not a VaultDesk backup")?;
    check_name(old)?;
    if names != [format!("{old}/disk.qcow2"), format!("{old}/vm.conf")] { return Err("Not a VaultDesk backup".into()); }
    let stage = home().join(".restore");
    let _ = fs::remove_dir_all(&stage);
    fs::DirBuilder::new().recursive(true).mode(0o700).create(&stage).map_err(err)?;
    let done = run(Command::new("tar").arg("-C").arg(&stage).arg("-xf").arg(file), "Reading the backup").and_then(|_| {
        let dir = stage.join(old);
        let plain = |p: PathBuf| fs::symlink_metadata(p).is_ok_and(|m| m.is_file());
        if !plain(dir.join("disk.qcow2")) || !plain(dir.join("vm.conf")) { return Err("Not a VaultDesk backup".into()); }
        let text = info(&dir.join("disk.qcow2"))?;
        if !text.contains("encrypted: yes") || text.contains("backing file") || text.contains("data file:") {
            return Err("This disk is not a plain encrypted VaultDesk disk, so it was refused".into());
        }
        scrub(&dir, false)?;
        fs::rename(&dir, &to).map_err(err)
    });
    let _ = fs::remove_dir_all(&stage);
    done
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
        ["express", n, user, desktop, flags] => express(n, user, desktop, flags),
        ["snapshots", n] => snapshots(n).map(|l| l.iter().for_each(|(t, d)| println!("{t}\t{d}"))),
        ["snapshot", action @ ("create" | "revert" | "delete"), n, tag] => snapshot(n, action, tag),
        ["grow", n, gb] => grow(n, num(gb)),
        ["clone", n, new] => clone(n, new),
        ["backup", n, dest] => backup(n, dest),
        ["restore", file, new] => restore(file, new),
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
            qmp(n, q).map(|_| ()).or_else(|e| if q == "quit" && e.contains("Broken pipe") { Ok(()) } else { Err(e) })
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
