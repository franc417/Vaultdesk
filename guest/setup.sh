#!/bin/sh
# Run as root INSIDE a Linux guest: window-following resolution, power button and shared folder.
set -e
[ "$(id -u)" -eq 0 ] || { echo "Run as root (su -)."; exit 1; }
if command -v apk >/dev/null; then
    sed -i '/community/s/^#//' /etc/apk/repositories; apk update
    apk add spice-vdagent xrandr acpid qemu-guest-agent
    rc-update add qemu-guest-agent default || true
    rc-update add spice-vdagentd default || true; rc-update add acpid default || true
    rc-service spice-vdagentd start || true; rc-service acpid start || true
    for m in 9p 9pnet_virtio; do grep -qx $m /etc/modules || echo $m >> /etc/modules; done
    rc-update add netmount default || true
elif command -v apt-get >/dev/null; then apt-get update; apt-get install -y spice-vdagent x11-xserver-utils qemu-guest-agent
elif command -v dnf >/dev/null; then dnf install -y spice-vdagent xrandr qemu-guest-agent
elif command -v pacman >/dev/null; then pacman -S --needed --noconfirm spice-vdagent xorg-xrandr qemu-guest-agent
fi

# Xfce and other desktops do not follow the window by themselves.
cat > /usr/local/bin/vd-resize <<'F'
#!/bin/sh
[ -z "$WAYLAND_DISPLAY" ] || exit 0
# Follow the window size. In small windows Xfce draws smaller text and icons at full sharpness.
last=
while sleep 0.3; do
    info=$(xrandr)
    out=$(echo "$info" | awk '/ connected/{o=$1} /\+/ && !/\*/ && o {print o; exit}')
    [ -z "$out" ] || xrandr --output "$out" --auto
    mode=$(echo "$info" | awk '/\*/{print $1; exit}')
    [ -n "$mode" ] && [ "$mode" != "$last" ] || continue
    last=$mode
    command -v xfconf-query >/dev/null || continue
    # Size as a percentage of a 1280x720 desktop, kept between 75 and 100.
    p=$(( ${mode%x*} * 100 / 1280 )); q=$(( ${mode#*x} * 100 / 720 ))
    [ "$q" -ge "$p" ] || p=$q
    [ "$p" -le 100 ] || p=100
    [ "$p" -ge 75 ] || p=75
    xfconf-query -c xsettings -p /Xft/DPI -n -t int -s $(( 96 * p / 100 ))
    xfconf-query -c xfce4-desktop -p /desktop-icons/icon-size -n -t int -s $(( 48 * p / 100 ))
done
F
chmod +x /usr/local/bin/vd-resize
mkdir -p /etc/xdg/autostart
printf '[Desktop Entry]\nType=Application\nName=Follow window size\nExec=/usr/local/bin/vd-resize\n' > /etc/xdg/autostart/vd-resize.desktop

# Shared folder, mounted at /mnt/shared
modprobe 9pnet_virtio 2>/dev/null || true; modprobe 9p 2>/dev/null || true
mkdir -p /mnt/shared
grep -q ' /mnt/shared ' /etc/fstab || echo 'shared /mnt/shared 9p trans=virtio,version=9p2000.L,msize=262144,nofail,_netdev 0 0' >> /etc/fstab
mountpoint -q /mnt/shared || mount /mnt/shared || echo "No shared folder yet: choose one in VaultDesk, shut down, start again."
for h in /home/*; do [ ! -d "$h/Desktop" ] || ln -sfn /mnt/shared "$h/Desktop/Shared"; done
echo "Done. Reboot the guest."
