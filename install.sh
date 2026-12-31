#!/usr/bin/env bash
# VaultDesk installer: finds the distro and desktop, installs what is needed, builds and installs.
set -euo pipefail

main() {
    local repo=https://github.com/franc417/Vaultdesk.git prefix=/usr/local sudo="" desktop="${XDG_CURRENT_DESKTOP:-unknown}"
    if [ "$(id -u)" -ne 0 ]; then
        sudo=$(command -v sudo || command -v doas) || { echo "Run as root, or install sudo or doas."; exit 1; }
    fi
    if [ "${1:-}" = "--uninstall" ]; then
        $sudo rm -f $prefix/bin/vd $prefix/bin/vaultdesk $prefix/bin/vaultdesk-engine $prefix/share/applications/vaultdesk.desktop \
            $prefix/share/icons/hicolor/scalable/apps/vaultdesk.svg
        echo "VaultDesk removed. Your machines in ~/VaultDesk were kept."; return
    fi
    [ "$(uname -m)" = x86_64 ] || { echo "Only x86_64 is supported for now."; exit 1; }
    local distro; distro=$( . /etc/os-release 2>/dev/null; echo "${PRETTY_NAME:-unknown Linux}")
    echo "Distro: $distro    Desktop: $desktop"

    local pkgs=() theme=""
    if command -v apt-get >/dev/null; then
        $sudo apt-get update
        pkgs=(git cargo valac gcc pkg-config libgtk-3-dev libspice-client-gtk-3.0-dev qemu-system-x86 qemu-utils
              qemu-system-gui adwaita-icon-theme librsvg2-common gstreamer1.0-plugins-good gstreamer1.0-pulseaudio pulseaudio-utils aria2 libnotify-bin libsecret-tools openssl cpio libarchive-tools spice-client-glib-usb-acl-helper)
        if apt-cache show qemu-system-modules-spice >/dev/null 2>&1; then pkgs+=(qemu-system-modules-spice); fi
        $sudo apt-get install -y "${pkgs[@]}"; theme=breeze-gtk-theme
        [[ $desktop != *KDE* ]] || $sudo apt-get install -y $theme || true
    elif command -v dnf >/dev/null; then
        pkgs=(git vala gcc pkgconf-pkg-config gtk3-devel spice-gtk3-devel spice-gtk3-vala qemu-kvm qemu-img
              qemu-ui-spice-core qemu-char-spice qemu-audio-spice qemu-device-display-virtio-vga adwaita-icon-theme pulseaudio-utils aria2 libnotify libsecret openssl cpio bsdtar qemu-device-usb-redirect)
        command -v cargo >/dev/null || pkgs+=(cargo)
        $sudo dnf install -y "${pkgs[@]}"
        [[ $desktop != *KDE* ]] || $sudo dnf install -y breeze-gtk || true
    elif command -v pacman >/dev/null; then
        pkgs=(git vala gcc pkgconf gtk3 spice-gtk qemu-desktop adwaita-icon-theme gst-plugins-good libpulse aria2 libnotify libsecret openssl cpio libarchive qemu-hw-usb-redirect)
        command -v cargo >/dev/null || pkgs+=(rust)
        $sudo pacman -S --needed --noconfirm "${pkgs[@]}" || { echo "Update your system (pacman -Syu), then run this again."; exit 1; }
        [[ $desktop != *KDE* ]] || $sudo pacman -S --needed --noconfirm breeze-gtk || true
    elif command -v zypper >/dev/null; then
        pkgs=(git vala gcc pkgconf-pkg-config gtk3-devel spice-gtk-devel qemu-x86 qemu-tools qemu-ui-spice-core
              qemu-chardev-spice qemu-audio-spice qemu-hw-display-virtio-vga adwaita-icon-theme pulseaudio-utils aria2 libnotify-tools libsecret-tools openssl cpio bsdtar qemu-hw-usb-redirect)
        command -v cargo >/dev/null || pkgs+=(cargo)
        $sudo zypper --non-interactive install "${pkgs[@]}"
        [[ $desktop != *KDE* ]] || $sudo zypper --non-interactive install gtk3-metatheme-breeze || true
    else
        echo "Unsupported package manager. Install: git, cargo, vala, gcc, GTK3 and spice-gtk development files, QEMU with SPICE."; exit 1
    fi

    # The mockup font; VaultDesk falls back to another sans font without it.
    if command -v apt-get >/dev/null; then $sudo apt-get install -y fonts-inter || true
    elif command -v dnf >/dev/null; then $sudo dnf install -y rsms-inter-fonts || true
    elif command -v pacman >/dev/null; then $sudo pacman -S --needed --noconfirm inter-font || true
    else $sudo zypper --non-interactive install inter-fonts || true; fi

    work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
    if [ -n "${VAULTDESK_SRC:-}" ]; then cp -r "$VAULTDESK_SRC/." "$work/"; else git clone --depth 1 "$repo" "$work"; fi
    cd "$work"
    (cd engine && cargo build --release)
    valac -X -O2 -X -w -X -include -X spice-client-gtk.h --pkg posix --pkg gtk+-3.0 --pkg spice-client-gtk-3.0 ui/main.vala -o vaultdesk
    $sudo install -Dm755 vaultdesk $prefix/bin/vaultdesk
    $sudo install -Dm755 vd $prefix/bin/vd
    $sudo install -Dm755 engine/target/release/vaultdesk-engine $prefix/bin/vaultdesk-engine
    $sudo install -Dm644 data/vaultdesk.desktop $prefix/share/applications/vaultdesk.desktop
    $sudo install -Dm644 data/vaultdesk.svg $prefix/share/icons/hicolor/scalable/apps/vaultdesk.svg

    if [ ! -e /dev/kvm ]; then
        echo "WARNING: /dev/kvm is missing. Turn on virtualization in your BIOS/UEFI settings."
    elif [ "$(id -u)" -ne 0 ] && [ ! -w /dev/kvm ]; then
        $sudo usermod -aG kvm "$USER"; echo "Added you to the kvm group. Log out and back in."
    fi
    echo "Done. Start VaultDesk from your app menu, or run: vd   (update later with: vd update)"
}
main "$@"
