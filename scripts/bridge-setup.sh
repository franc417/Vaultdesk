#!/usr/bin/env bash
# One-time bridged networking setup (NetworkManager, wired only). Usage: sudo bash bridge-setup.sh IFACE
set -euo pipefail
dev=${1:?Usage: sudo bash bridge-setup.sh IFACE   (list interfaces with: ip link)}
[ -e "/sys/class/net/$dev" ] || { echo "No interface $dev"; exit 1; }
[ ! -d "/sys/class/net/$dev/wireless" ] || { echo "Wi-Fi cannot be bridged. Use a cable, or keep NAT."; exit 1; }
command -v nmcli >/dev/null || { echo "This script needs NetworkManager."; exit 1; }
[ -e /sys/class/net/br0 ] || {
    nmcli con add type bridge ifname br0 con-name br0
    nmcli con add type ethernet ifname "$dev" master br0 con-name br0-port
    nmcli con up br0
    nmcli con up br0-port
}
mkdir -p /etc/qemu
grep -qx 'allow br0' /etc/qemu/bridge.conf 2>/dev/null || echo 'allow br0' >> /etc/qemu/bridge.conf
for h in /usr/lib/qemu/qemu-bridge-helper /usr/libexec/qemu-bridge-helper; do [ ! -e "$h" ] || chmod u+s "$h"; done
echo "Bridge br0 is ready. Undo with: nmcli con delete br0-port br0"
