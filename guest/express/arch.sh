#!/bin/bash
# Runs on the Arch live CD and installs to the virtual disk without questions.
exec > >(tee /dev/ttyS0 >/dev/tty1) 2>&1
set -eE
trap 'echo "VaultDesk: install failed. Force off and start again."' ERR
chvt 1 || true
echo "VaultDesk: installing Arch Linux. No typing is needed."
until curl -fsI https://geo.mirror.pkgbuild.com >/dev/null; do sleep 2; done
systemctl start pacman-init.service || true
echo 'label: dos
,,L,*' | sfdisk --wipe always /dev/vda
mkfs.ext4 -F /dev/vda1
mount /dev/vda1 /mnt
pacstrap -K /mnt base linux grub networkmanager sudo
genfstab -U /mnt >>/mnt/etc/fstab
cp /run/vd/vd-post.sh /run/vd/vd-setup.sh /mnt/root/
arch-chroot /mnt sh -ec '
grub-install --target=i386-pc /dev/vda
grub-mkconfig -o /boot/grub/grub.cfg
useradd -m -G wheel,audio,video @USER@
printf "root:%s\n@USER@:%s\n" "$0" "$0" | chpasswd -e
echo "%wheel ALL=(ALL:ALL) ALL" >/etc/sudoers.d/wheel
echo @HOST@ >/etc/hostname
sed -i "s/^#en_US.UTF-8/en_US.UTF-8/" /etc/locale.gen
locale-gen
echo LANG=en_US.UTF-8 >/etc/locale.conf
systemctl enable NetworkManager
sh /root/vd-post.sh
' '@HASH@'
umount -R /mnt
echo VD-INSTALLED >/dev/ttyS0
reboot
