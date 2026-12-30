#!/bin/sh
# First start of the installed system: desktop and VaultDesk features, then the login screen.
sleep 15
chvt 1 2>/dev/null
echo "VaultDesk: installing the desktop. This downloads packages and takes several minutes."
for h in /home/*; do mkdir -p "$h/Desktop"; chown "${h##*/}" "$h/Desktop"; done
{ apk update && setup-desktop xfce && sh /etc/vd-setup.sh; echo $? > /tmp/rc; } 2>&1 | tee /dev/ttyS0
[ "$(cat /tmp/rc)" = 0 ] || { echo "VaultDesk: setup failed. It tries again at the next start."; exit 1; }
rm -f /etc/local.d/vd-first.start /etc/vd-first.sh /etc/vd-setup.sh
echo "VaultDesk: done. Restarting to the login screen."
reboot
