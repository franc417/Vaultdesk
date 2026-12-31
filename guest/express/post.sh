#!/bin/sh
# Runs inside the new system: desktop, VaultDesk features and extras. Same file for every distro.
VDUSER=@USER@; DESKTOP=@DESKTOP@; FLAGS=",@FLAGS@,"; TZNAME="@TZ@"
set -e
export DEBIAN_FRONTEND=noninteractive
has() { case $FLAGS in *",$1,"*) return 0;; esac; return 1; }
. /etc/os-release
case $ID in
    alpine) add() { apk add "$@"; }; apk update ;;
    arch) add() { pacman -S --needed --noconfirm "$@"; } ;;
    *) add() { apt-get install -y "$@"; }; apt-get update ;;
esac
DM=
case $ID:$DESKTOP in
    *:none) ;;
    alpine:*) setup-desktop "$DESKTOP" ;;
    arch:xfce) add xorg-server xfce4 lightdm lightdm-gtk-greeter firefox; DM=lightdm ;;
    arch:lxqt) add xorg-server lxqt sddm breeze-icons firefox; DM=sddm ;;
    arch:mate) add xorg-server mate lightdm lightdm-gtk-greeter firefox; DM=lightdm ;;
    arch:gnome) add gnome gdm firefox; DM=gdm ;;
    arch:plasma) add xorg-server plasma-meta konsole dolphin sddm firefox; DM=sddm ;;
    kali:lxqt) add xorg lxqt sddm; DM=sddm ;;
    kali:plasma) add kali-desktop-kde; DM=sddm ;;
    kali:gnome) add kali-desktop-gnome; DM=gdm3 ;;
    kali:*) add "kali-desktop-$DESKTOP" lightdm; DM=lightdm ;;
    ubuntu:gnome) DM=gdm3 ;;
    *:xfce) add xorg xfce4 lightdm; DM=lightdm ;;
    *:mate) add xorg mate-desktop-environment lightdm; DM=lightdm ;;
    *:lxqt) add xorg lxqt sddm; DM=sddm ;;
    *:gnome) add gnome-core gdm3; DM=gdm3 ;;
    *:plasma) add kde-plasma-desktop sddm; DM=sddm ;;
esac
[ "$ID" != kali ] || add kali-linux-default
[ "$ID" != debian ] || [ "$DESKTOP" = none ] || add firefox-esr
if [ -n "$DM" ]; then systemctl enable --force "$DM"; systemctl set-default graphical.target; fi

if has dev; then
    case $ID in
        alpine) add git build-base python3 nano curl ;;
        arch) add git base-devel python nano curl ;;
        *) add git build-essential python3 nano curl ;;
    esac
fi
if [ -n "$TZNAME" ]; then
    if [ "$ID" = alpine ]; then setup-timezone "$TZNAME"; else ln -sf "/usr/share/zoneinfo/$TZNAME" /etc/localtime; echo "$TZNAME" >/etc/timezone; fi
fi
if has autologin && [ "$DESKTOP" != none ]; then
    mkdir -p /etc/lightdm/lightdm.conf.d /etc/sddm.conf.d
    printf '[Seat:*]\nautologin-user=%s\n' "$VDUSER" >/etc/lightdm/lightdm.conf.d/50-vaultdesk.conf
    printf '[Autologin]\nUser=%s\nSession=%s\n' "$VDUSER" "$DESKTOP" >/etc/sddm.conf.d/vaultdesk.conf
    for f in /etc/gdm/custom.conf /etc/gdm3/custom.conf /etc/gdm3/daemon.conf; do
        [ ! -d "${f%/*}" ] || printf '[daemon]\nAutomaticLoginEnable=True\nAutomaticLogin=%s\n' "$VDUSER" >"$f"
    done
    getent group autologin >/dev/null || groupadd -r autologin 2>/dev/null || addgroup -S autologin
    gpasswd -a "$VDUSER" autologin 2>/dev/null || adduser "$VDUSER" autologin
fi

for h in /home/*; do [ ! -d "$h" ] || { mkdir -p "$h/Desktop"; chown "${h##*/}" "$h/Desktop"; }; done
sh "${0%/*}/vd-setup.sh"
for h in /home/*; do chown -h "${h##*/}" "$h/Desktop/Shared" 2>/dev/null || true; done
