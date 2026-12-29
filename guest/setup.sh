#!/bin/sh
# Run as root INSIDE a Linux guest: window-following resolution, power button and shared folder.
set -e
[ "$(id -u)" -eq 0 ] || { echo "Run as root (su -)."; exit 1; }
if command -v apk >/dev/null; then
    sed -i '/community/s/^#//' /etc/apk/repositories; apk update
    apk add spice-vdagent xrandr acpid qemu-guest-agent
    rc-update add qemu-guest-agent default
    rc-update add spice-vdagentd default; rc-update add acpid default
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
while sleep 0.3; do
    out=$(xrandr | awk '/ connected/{o=$1} /\+/ && !/\*/ && o {print o; exit}')
    [ -z "$out" ] || xrandr --output "$out" --auto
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
