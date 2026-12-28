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
    let ok = !n.is_empty() && n.len() <= 40 && !n.starts_with('-')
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
    let pass = passphrase()?;
    if pass.chars().count() < 8 { return Err("Passphrase needs at least 8 characters".into()); }
    fs::create_dir_all(home()).map_err(err)?;
    let dir = home().join(name);
    fs::DirBuilder::new().mode(0o700).create(&dir).map_err(|_| format!("{name} already exists"))?;
    let mut c = Command::new("qemu-img");
    c.args(["create", "-q", "-f", "qcow2", "--object", "secret,id=k,file=/dev/stdin",
            "-o", "encrypt.format=luks,encrypt.key-secret=k"]).arg(dir.join("disk.qcow2")).arg(format!("{disk}G"));
    let made = feed(c, &pass).and_then(|_| fs::write(dir.join("vm.conf"),
        format!("cpus={cpus}\nram={ram}\ndisk={disk}\niso={}\n", iso.display())).map_err(err));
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
        writeln!(w, "{{\"execute\":\"{c}\"}}").map_err(err)?;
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
    q.args(["-boot", "order=cd", "-nic", "user,model=virtio-net-pci", "-vga", "virtio", "-display", "none",
            "-device", "virtio-serial-pci", "-chardev", "spicevmc,id=agent,name=vdagent",
            "-device", "virtserialport,chardev=agent,name=com.redhat.spice.0",
            "-audiodev", "spice,id=snd", "-device", "intel-hda", "-device", "hda-output,audiodev=snd", "-spice"])
        .arg(format!("unix=on,addr={},disable-ticketing=on", esc(&spice)))
        .arg("-qmp").arg(format!("unix:{},server=on,wait=off", esc(&mon)));
    feed(q, &pass)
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
                    println!("{n}\t{}\t{}\t{}\t{}", g("cpus"), g("ram"), g("disk"), state(&n));
                }
            }
            Ok(())
        }
        ["create", n, disk, ram, cpus, iso] => create(n, num(disk), num(ram), num(cpus), iso),
        ["start", n] => start(n),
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
