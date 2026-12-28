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

## Status: version 0.2

**Works:** a home page with **+ New machine**; create from an ISO or import a disk image (qcow2, raw, vmdk, vdi) into an encrypted disk; start, view, pause, shut down, restart, force off, delete; per-machine settings (CPU, memory, network, port forwarding); slide-out controls panel; folder sharing; network modes (NAT, isolated, offline) and a cable switch; ISO downloads for Kali, Debian, Ubuntu and Arch with SHA-256 checks; full screen (Ctrl+Alt+F).

**Not finished:** bridged networking, sound controls, download progress, and parts of the mockup design. Windows comes after Linux.

**Not yet tested:** the ISO downloads, file transfer through the shared folder, installing a real OS.

## Use

1. Open **OS images** to download an installer, or bring your own ISO or disk image.
2. Press **+ New machine**. Choose a name, disk size, memory, CPUs, the ISO and a passphrase.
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

## Design of the finished product

These are mockups, not the current app.

![Home](docs/screens/design-home.png)
![New machine](docs/screens/design-new-machine.png)
![Running machine](docs/screens/design-running.png)
![Controls panel](docs/screens/design-running-panel.png)
![Dialogs](docs/screens/design-dialogs.png)
