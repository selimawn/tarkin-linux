#!/bin/bash
# Called in the Linux builder, only on staging trees and regular files.
set -euo pipefail
cd /work
W=/w/installer
P=$W/payload
U=$W/ubuntu
D=$W/debian
N=$W/nixos
K=$(cat "/w/kbuild-$KERNEL_TREE/include/config/kernel.release")
test -e "$U.stamp"
test -e "$N/etc/NIXOS"
test -e "$U/lib/modules/$K/modules.dep"
test -f "$U/usr/lib/aarch64-linux-gnu/dri/v4l2_request_drv_video.so"
cmp "$N/etc/nixos/configuration.nix" installer/distros/nixos/configuration.nix
mkdir -p "$P"
rm -rf "$D"
cp -a "$W/base" "$D"
# The Ubuntu build installed and stripped the modules from the same kbuild
# tree, patched the SCP image, and verified its SHA-256. Share that exact set.
for root in "$D" "$N"; do
    mkdir -p "$root/lib/modules"
    cp -a "$U/lib/modules/$K" "$root/lib/modules/"
    mkdir -p "$root/lib/firmware"
    cp -a --remove-destination "$U/lib/firmware/"{mediatek,regulatory.*,LICENCE.mediatek} "$root/lib/firmware/"
done
mkdir -p "$N/opt/tarkin/lib"
ln -sfn /lib/modules "$N/opt/tarkin/lib/modules"
install -m 755 installer/src/tarkin-boot "$N/opt/tarkin/"
chroot "$D" dpkg-divert --local --no-rename --divert /lib/firmware/mediatek/mt8189/scp.img.orig --add /lib/firmware/mediatek/mt8189/scp.img
cp -a installer/distros/debian/overlay/usr/share/alsa/. "$D/usr/share/alsa/"
cp installer/distros/debian/overlay/etc/{hosts,hostname,locale.gen} "$D/etc/"
cp installer/distros/debian/overlay/etc/default/{locale,console-setup,keyboard} "$D/etc/default/"
cp -a installer/distros/debian/overlay/etc/systemd/system/*binfmt* "$D/etc/systemd/system/"
chroot "$D" setupcon --save-only
cp installer/distros/debian/overlay/etc/udev/rules.d/*.rules "$D/etc/udev/rules.d/"
chroot "$D" locale-gen
chroot "$D" systemctl enable NetworkManager
chroot "$D" systemctl mask NetworkManager-wait-online
# Do not leave a builder resolver, machine ID, dev accounts or keys.
rm -f "$D/etc/resolv.conf"
ln -s /run/NetworkManager/resolv.conf "$D/etc/resolv.conf"
echo "Tarkin Linux · Debian 13 · nmtui pour le Wi-Fi" >"$D/etc/motd"
for root in "$U" "$D"; do
    chroot "$root" passwd -l root
    if ! chroot "$root" id tarkin >/dev/null 2>&1; then
        chroot "$root" useradd -m -s /bin/bash -G sudo,netdev,audio,video tarkin
    fi
    chroot "$root" passwd -l tarkin
    install -m 755 installer/src/tarkin-boot /usr/bin/cgpt "$root/usr/local/sbin/"
    rm -f "$root/etc/fstab.tarkin-guard" "$root/etc/machine-id" "$root/var/lib/dbus/machine-id" \
        "$root"/etc/ssh/ssh_host_* "$root/var/lib/systemd/random-seed"
    touch "$root/etc/machine-id"
    # The installer resizes explicitly. An automatic grow would be unsafe in dual mode.
    chroot "$root" systemctl mask tarkin-growroot.service
    mkdir -p "$root/mnt/data"
    cat > "$root/etc/fstab" <<'FSTAB'
PARTUUID=7a2c1f10-7a6b-4e1d-9c1e-74a7b1e2b004 / ext4 errors=remount-ro 0 1
PARTUUID=7a2c1f10-7a6b-4e1d-9c1e-74a7b1e2b003 /mnt/data vfat nofail,noexec,nodev,nosuid,umask=0077 0 0
tmpfs /tmp tmpfs defaults,nosuid,nodev 0 0
FSTAB
done
# Partition images allow read-back verification before resizing and provisioning.
for pair in debian:1536 nixos:3072 ubuntu:5120; do
    name=${pair%:*}
    root=$W/$name
    test ! -e "$root/home/selim"
    test ! -e "$root/etc/sudoers.d/zz-selim-dev"
    test -z "$(find "$root/etc" "$root/home" "$root/root" \( -name '*.nmconnection' -o -name authorized_keys -o -name 'ssh_host_*' \) -print -quit)"
    test -s "$root/lib/modules/$K/modules.dep"
    echo "936aee7c1c8d59479ac087a4ffb0c9ff4dd95f5eb5054070b353551952b93ff5  $root/lib/firmware/mediatek/mt8189/scp.img" | sha256sum -c -
    rm -f "$P/$name.ext4"
    truncate -s "${pair#*:}M" "$P/$name.ext4"
    mke2fs -q -t ext4 -F -m 1 -L TARKIN-ROOT -d "$root" "$P/$name.ext4"
    e2fsck -fn "$P/$name.ext4"
    sha256sum "$P/$name.ext4" > "$P/$name.sha256"
    zstd -f -T3 -8 "$P/$name.ext4" -o "$P/$name.zst"
done
