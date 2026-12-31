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

## Status: version 0.9

**Works:** home page and running view styled after the mockups; search; create from an ISO or import a disk image; encrypted disks; start, pause, shut down, restart, force off, delete; per-machine settings; controls panel; folder sharing; NAT, isolated, offline and bridged networking; sound on/off and volume; background ISO downloads (Alpine, Kali, Debian, Ubuntu, Arch) over several connections, with progress, cancel, resume and SHA-256 check; live CPU and RAM; full screen (Ctrl+Alt+F).

**Not finished:** the New machine page, dialogs, Activity and Settings do not match the mockups yet. Windows comes after Linux.

**Not yet tested:** real publisher downloads (Alpine and the others), bridged networking, sound volume, file transfer through the shared folder, installing a real OS.

## Update

```bash
vd update
```

`vd` opens the app. It works on the same distro families as the installer. Close VaultDesk first and reopen it afterwards.

## Automate creation

On the New machine page, fill in the machine, then press **Automate creation**. Pick a desktop (Xfce, LXQt, MATE, GNOME, KDE Plasma or none), a guest user and password, and extras (automatic login, developer tools, your time zone). **Create and install** does the rest, including the VaultDesk guest features.

| ISO | Method |
|---|---|
| Alpine | overlay applied by the live CD |
| Arch | cloud-init and `pacstrap` |
| Debian, Kali | installer preseed |
| Ubuntu | autoinstall |

![Automate creation](docs/screens/app-automate.png)

It erases only the new virtual disk and needs the internet. Debian, Kali and Ubuntu power off after installing, and VaultDesk starts them again. **None of these has been run against a real ISO yet.** The log is `~/VaultDesk/NAME/install.log`.

## Set up a Linux guest

For copy and paste both ways, a screen that follows the window, a working power button and the shared folder, run this once **inside the guest** as root (`su -`):

```sh
wget -qO- https://raw.githubusercontent.com/franc417/Vaultdesk/main/guest/setup.sh | sh
reboot
```

Choose the folder in the controls panel, then shut down and start the machine. It appears at `/mnt/shared`. The guest can change anything inside that folder. Only the Alpine, apt, dnf and pacman paths exist, and none is tested in a real guest yet.

Shut down asks the guest agent (installed by the setup above) and also presses the virtual power button. After updating VaultDesk, shut the machine down fully and start it again so it gets the agent connection.

In full screen, move the pointer to the top edge to get the exit button.

Copy and paste needs `spice-vdagent` in the guest. To paste the command above into a fresh Alpine guest, first type these as root, then log out and in:

```sh
apk add spice-vdagent
rc-update add spice-vdagentd
rc-service spice-vdagentd start
```

In a guest terminal, paste with Ctrl+Shift+V.

## Testing every feature with a tiny system

Download **alpine** in OS images and create a machine with 2 CPUs, 2048 MB and 8 GB. Log in as `root`, run `setup-alpine` (install to `vda` as `sys`), reboot, then:

```sh
setup-apkrepos -c -f
setup-desktop xfce
reboot
```

Then run the guest setup above.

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

Inside a Linux guest, install `spice-vdagent` so the screen follows the window size. Hover the controls icon to peek at the panel, click it to pin it.

## Start without a passphrase

Open a machine's settings, turn off **Ask for the passphrase when starting**, type the passphrase once and save. It is checked against the disk and stored in your desktop keyring (GNOME Keyring or KWallet), never in VaultDesk's files. While this is off, anyone using your unlocked session can start the machine. With automatic login and an unlocked keyring, the protection is weaker. Turn it back on to remove the saved passphrase.

## Screen size

With **Sharp text** on (the default, in the controls panel), the guest renders at the window's real size, so nothing is blurred. Under Xfce, the guest setup also makes text and desktop icons smaller in small windows. Turn it off to shrink a full 1280×720 desktop into the window instead: everything fits, but text is softer. After updating VaultDesk, run the guest setup again.

The guest screen keeps a 16:9 shape; untick **Keep 16:9** in the controls panel to fill the window instead.

## Snapshots, clone, backup and disk size

Open a machine's settings (the gear). Shut the machine down first.

- **Snapshots** save the disk as it is now. **Roll back** returns to it and discards newer changes. They do not save memory.
- **Clone** copies the machine under a new name, with the same passphrase. Forwarded ports are not copied.
- **Back up** writes one file with the still-encrypted disk and the settings. Restore it from the New machine page.
- **Grow disk** only enlarges. Then enlarge the partition inside the guest, for example on Alpine: `apk add cloud-utils-growpart e2fsprogs-extra; growpart /dev/vda 3; resize2fs /dev/vda3`.

## USB devices

With the machine running, open the controls panel, press **USB devices** and tick one. Your system may ask for your password. The device leaves your laptop while the guest has it, so do not tick a drive that is in use.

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
![Machine settings](docs/screens/app-settings.png)

## Design of the finished product

These are mockups, not the current app.

![Home](docs/screens/design-home.png)
![New machine](docs/screens/design-new-machine.png)
![Running machine](docs/screens/design-running.png)
![Controls panel](docs/screens/design-running-panel.png)
![Dialogs](docs/screens/design-dialogs.png)
