<p align="center"><img src="data/vaultdesk.svg" width="96" alt="VaultDesk icon"></p>

# VaultDesk

Virtual machines with encrypted disks, in a small native Linux app. A Vala and GTK3 interface, a Rust engine, and QEMU/KVM underneath. No web view, database or background service.

## Install

```bash
curl -fsSL https://raw.githubusercontent.com/franc417/Vaultdesk/main/install.sh | bash
```

The script detects your distro and desktop, installs the packages, builds VaultDesk and installs it to `/usr/local`. To remove it (your machines are kept):

```bash
curl -fsSL https://raw.githubusercontent.com/franc417/Vaultdesk/main/install.sh | bash -s -- --uninstall
```

## Status: version 0.3

**Works:** home page and running view styled after the mockups; search; create from an ISO or import a disk image; encrypted disks; start, pause, shut down, restart, force off, delete; per-machine settings; controls panel; folder sharing; NAT, isolated, offline and bridged networking; sound on/off and volume; ISO downloads with a progress bar and SHA-256 check; live CPU and RAM; full screen (Ctrl+Alt+F).

**Not finished:** the New machine page, dialogs, Activity and Settings do not match the mockups yet. Windows comes after Linux.

**Not yet tested:** real publisher downloads, bridged networking, sound volume, file transfer through the shared folder, installing a real OS.

## Bridged networking

Bridged mode puts the machine on your local network like a separate computer. It needs a **wired** connection (Wi-Fi cannot be bridged) and NetworkManager. Set it up once, using your interface name from `ip link`:

```bash
curl -fsSL https://raw.githubusercontent.com/franc417/Vaultdesk/main/scripts/bridge-setup.sh | sudo bash -s -- enp3s0
```

This creates the bridge `br0` and lets QEMU use it. Your connection may drop for a few seconds. Then choose **Bridged (br0)** in the machine's settings.

## Sound

The slider changes VaultDesk's own volume through `pactl` (PipeWire or PulseAudio). It takes effect while the guest is playing sound.

## Use

1. Open **OS images** to download an installer, or bring your own ISO or disk image.
2. Press **+**. Choose a name, disk size, memory, CPUs, the ISO and a passphrase.
3. Press play, enter the passphrase and follow the installer.

Inside a Linux guest, install `spice-vdagent` so the screen follows the window size, and `spice-webdavd` to see the shared folder. Hover the controls icon to peek at the panel, click it to pin it.

## Where things are kept

| What | Where |
|---|---|
| Encrypted disk | `~/VaultDesk/NAME/disk.qcow2` (grows as it is used) |
| Machine settings | `~/VaultDesk/NAME/vm.conf` |
| Control sockets | `$XDG_RUNTIME_DIR/vaultdesk/` |

Set `VAULTDESK_HOME` to keep machines somewhere else.

## Security

- The passphrase is passed to QEMU over a pipe. It is not saved or put on a command line. **If you forget it, the data is gone.**
- Only the virtual disk is encrypted. Machine names, settings, ISOs and anything you share are not. An imported source image stays unencrypted where it was.
- Downloads are checked against the publisher's checksum list, not its signature.
- The screen and control sockets are local, in a directory only your user can open.

## Compatibility

x86_64 only.

| Distro family | State |
|---|---|
| Ubuntu 24.04 | Build and install tested in a container, without KVM |
| Debian, Mint (apt) | Untested |
| Fedora (dnf) | Untested |
| Arch (pacman) | Untested |
| openSUSE (zypper) | Untested |
| NixOS, immutable and other distros | Not supported yet |

The interface is plain GTK3, so it should run on any desktop. KDE also gets the Breeze GTK theme. Wayland and real desktop sessions are still untested.

## Build from source

```bash
VAULTDESK_SRC="$PWD" ./install.sh
```

## Screenshots of the current app

![Home](docs/screens/app-home.png)
![A running machine at its boot screen](docs/screens/app-viewer.png)
![The controls panel](docs/screens/app-panel.png)
![Downloading an ISO](docs/screens/app-download.png)

## Design of the finished product

These are mockups, not the current app.

![Home](docs/screens/design-home.png)
![New machine](docs/screens/design-new-machine.png)
![Running machine](docs/screens/design-running.png)
![Controls panel](docs/screens/design-running-panel.png)
![Dialogs](docs/screens/design-dialogs.png)
