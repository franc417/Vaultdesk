#!/bin/sh
# Runs on the Alpine live CD and installs to the virtual disk without questions.
rm -f /etc/local.d/vd-express.start /etc/vd-express.sh
[ "$(awk '$2=="/"{print $3}' /proc/mounts | tail -n 1)" = tmpfs ] || exit 0
say() { echo "VaultDesk: $*"; echo "VaultDesk: $*" > /dev/ttyS0; }
say "automatic install started"
printf 'Welcome to Alpine Linux\n\n' > /etc/issue
sleep 15
chvt 1 2>/dev/null
say "installing Alpine. No typing is needed."
mv /etc/vd-setup.sh /etc/vd-first.sh /etc/vd-post.sh /tmp/
cat > /tmp/answers <<'A'
KEYMAPOPTS="us us"
HOSTNAMEOPTS="@HOST@"
DEVDOPTS="mdev"
INTERFACESOPTS="auto lo
iface lo inet loopback

auto eth0
iface eth0 inet dhcp
"
TIMEZONEOPTS="none"
PROXYOPTS="none"
APKREPOSOPTS="-c -1"
USEROPTS="-a -u -g audio,input,video,netdev @USER@"
SSHDOPTS="none"
NTPOPTS="none"
DISKOPTS="-m sys /dev/vda"
LBUOPTS="none"
APKCACHEOPTS="none"
A
export ERASE_DISKS=/dev/vda
{ setup-alpine -e -f /tmp/answers; echo $? > /tmp/rc; } 2>&1 | tee /dev/ttyS0
[ "$(cat /tmp/rc)" = 0 ] || { say "install failed. Force off and start again."; exit 1; }
for p in /dev/vda?; do
    mount "$p" /mnt 2>/dev/null || continue
    [ -f /mnt/etc/alpine-release ] && break
    umount /mnt
done
[ -f /mnt/etc/alpine-release ] || { say "installed system not found"; exit 1; }
printf 'root:%s\n@USER@:%s\n' '@HASH@' '@HASH@' | chroot /mnt chpasswd -e
cp /tmp/vd-setup.sh /tmp/vd-first.sh /tmp/vd-post.sh /mnt/etc/
printf '#!/bin/sh\nsetsid sh /etc/vd-first.sh </dev/null >/dev/tty1 2>&1 &\n' > /mnt/etc/local.d/vd-first.start
chmod 755 /mnt/etc/local.d/vd-first.start
mkdir -p /mnt/etc/runlevels/default
ln -sf /etc/init.d/local /mnt/etc/runlevels/default/local
umount /mnt; sync
echo VD-INSTALLED > /dev/ttyS0
reboot
