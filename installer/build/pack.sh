#!/bin/bash
set -euo pipefail
cd /work
W=/w/installer
P=$W/payload
R=$W/usb
OUT=/work/out/installer
export TARKIN_WORK=/w TARKIN_OUT_NAME=installer
export TARKIN_IMAGE=/w/out-$KERNEL_TREE/Image TARKIN_INITRAMFS=/w/out-$KERNEL_TREE/initramfs.cpio.gz
export TARKIN_DT=/w/kbuild-$KERNEL_TREE/arch/arm64/boot/dts/mediatek
mkdir -p "$OUT"
cmp "$TARKIN_IMAGE" "/w/kbuild-$KERNEL_TREE/arch/arm64/boot/Image"
export TARKIN_ROOTFS=$R
rm -rf "$R"
cp -a "$W/base" "$R"
mkdir -p "$R/opt/tarkin/payload" "$R/etc/systemd/logind.conf.d" "$R/etc/NetworkManager/system-connections"
cp -a "$W/debian/lib/modules" "$R/lib/"
cp -a --remove-destination "$W/debian/lib/firmware/." "$R/lib/firmware/"
cp installer/distros/debian/overlay/etc/{hostname,hosts} "$R/etc/"
cp installer/distros/debian/overlay/etc/default/{keyboard,console-setup} "$R/etc/default/"
cp -a installer/distros/debian/overlay/etc/systemd/system/*binfmt* "$R/etc/systemd/system/"
chroot "$R" setupcon --save-only
cp installer/distros/debian/overlay/etc/udev/rules.d/*.rules "$R/etc/udev/rules.d/"
cp installer/distros/debian/overlay/etc/systemd/logind.conf.d/tarkin.conf "$R/etc/systemd/logind.conf.d/"
# Same early keyboard map as the validated USB system. No persistent Wi-Fi secrets.
rm -f "$R/etc/resolv.conf" "$R/etc/machine-id" "$R/var/lib/dbus/machine-id" "$R/var/lib/systemd/random-seed"
ln -s /run/NetworkManager/resolv.conf "$R/etc/resolv.conf"
touch "$R/etc/machine-id"
cat > "$R/etc/fstab" <<'FSTAB'
PARTUUID=7a2c1f10-7a6b-4e1d-9c1e-74a7b1e2a004 / ext4 errors=remount-ro 0 1
tmpfs /etc/NetworkManager/system-connections tmpfs nosuid,nodev,noexec,mode=0700 0 0
tmpfs /var/lib/NetworkManager tmpfs nosuid,nodev,noexec,mode=0700 0 0
tmpfs /var/log tmpfs nosuid,nodev,mode=0755 0 0
FSTAB
install -m 755 /usr/bin/cgpt installer/src/tarkin-boot "$R/usr/local/sbin/"
install -m 644 installer/src/*.py "$R/opt/tarkin/"
if [ -n "${TARKIN_GITHUB_REPO:-}" ]; then
    printf '%s\n' "$TARKIN_GITHUB_REPO" > "$R/etc/tarkin-github-repo"
fi
install -m 644 installer/src/tarkin-installer.service "$R/etc/systemd/system/"
chroot "$R" systemctl mask getty@tty1.service NetworkManager-wait-online.service
chroot "$R" systemctl enable NetworkManager.service tarkin-installer.service
chroot "$R" systemctl set-default multi-user.target
chroot "$R" passwd -l root
chroot "$R" /bin/sh -ec 'for x in python3 cgpt sfdisk sgdisk blockdev udevadm nmcli nmtui-connect openssl zstd e2fsck mkfs.ext4 wipefs mkfs.fat dumpe2fs resize2fs systemd-inhibit; do command -v "$x"; done'
chroot "$R" /usr/bin/python3 -B -c 'import sys; sys.path.insert(0,"/opt/tarkin"); import installer'
# Internal and removable KERN-A must point to distinct media, even with the key still in.
TARKIN_KERNEL_ONLY=$P/kernel.bin TARKIN_DISK_ENV=/work/installer/build/emmc.env \
    TARKIN_CMDLINE=/work/installer/boot/cmdline.txt ./build/pack-boot-image.sh
cp installer/src/tarkin-boot "$P/"
python3 - "$P" <<'PY'
from pathlib import Path
import sys, hashlib, json
p = Path(sys.argv[1])
data = {'sha256': {}, 'chromeos': json.loads((p/'recovery.json').read_text())}
for name in ['debian','ubuntu','nixos']:
    data[name] = {'bytes':(p/(name+'.ext4')).stat().st_size,
                  'raw':(p/(name+'.sha256')).read_text().split()[0]}
for name in ['kernel.bin','tarkin-boot','ubuntu.zst','debian.zst','nixos.zst',*data['chromeos']['files']]:
    with (p/name).open('rb') as f:
        data['sha256'][name] = hashlib.file_digest(f, 'sha256').hexdigest()
(p/'catalog.json').write_text(json.dumps(data, sort_keys=True, indent=2))
PY
cp "$P"/{*.zst,catalog.json,kernel.bin,tarkin-boot} "$R/opt/tarkin/payload/"
cp "$P/catalog.json" "$TARKIN_IMAGE" "$TARKIN_INITRAMFS" "$OUT/"
echo "$(cat installer/boot/cmdline.txt) tarkin.installer=1 tarkin.catalog=$(sha256sum "$P/catalog.json" | cut -d' ' -f1)" > "$W/cmdline"
# 6 GiB including the offline Skywalker recovery, fits an 8 GB USB drive.
test "$(du -sm "$R" | cut -f1)" -lt 5500
export TARKIN_DISK_ENV=/work/installer/build/disk.env TARKIN_CMDLINE=$W/cmdline
export TARKIN_FAT_README=/work/installer/README-USB.txt
export TARKIN_OUT_IMAGE=$W/tarkin-installer.img
./build/pack-boot-image.sh
cp --sparse=always "$TARKIN_OUT_IMAGE" "$OUT/tarkin-installer.img.partial"
mv "$OUT/tarkin-installer.img.partial" "$OUT/tarkin-installer.img"
