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

## Status: version 0.1

**Works:** create a machine from an installer ISO with an encrypted disk, start it with its passphrase, view it inside the app, pause, resume, shut down, force off, delete, full screen (Ctrl+Alt+F).

**Not built yet:** ISO downloads, per-machine settings, the slide-out panel, shared folders, network modes, importing disk images, and the final visual design. Windows comes after Linux.

## Use

1. Download an installer ISO, for example from your distro's website, and check its checksum.
2. Open VaultDesk and press **+**. Choose a name, disk size, memory, CPUs, the ISO and a passphrase.
3. Press play, enter the passphrase and follow the installer.

Inside a Linux guest, install `spice-vdagent` so the screen follows the window size.

## Where things are kept

| What | Where |
|---|---|
| Encrypted disk | `~/VaultDesk/NAME/disk.qcow2` (grows as it is used) |
| Machine settings | `~/VaultDesk/NAME/vm.conf` |
| Control sockets | `$XDG_RUNTIME_DIR/vaultdesk/` |

Set `VAULTDESK_HOME` to keep machines somewhere else.

## Security

- The passphrase is passed to QEMU over a pipe. It is not saved or put on a command line. **If you forget it, the data is gone.**
- Only the virtual disk is encrypted. Machine names, settings and your ISO are not.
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

## Design of the finished product

These are mockups, not the current app.

![Home](docs/screens/design-home.png)
![New machine](docs/screens/design-new-machine.png)
![Running machine](docs/screens/design-running.png)
![Controls panel](docs/screens/design-running-panel.png)
![Dialogs](docs/screens/design-dialogs.png)
