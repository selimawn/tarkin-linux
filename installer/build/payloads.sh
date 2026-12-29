#!/bin/bash
# Finish and export one or all distribution images from native ARM64 staging trees.
set -euo pipefail
cd /work
W=/w/installer
P=$W/payload
K=$(cat "$W/kernel/kernel-release.txt")
overlay=/work/installer/distros/debian/overlay
mkdir -p "$P"

if [ "$#" = 0 ]; then set -- debian ubuntu nixos; fi

for name in "$@"; do
    root=$W/$name
    case "$name" in
      debian)
        size=1536
        rm -rf "$root"
        cp -a "$W/base" "$root"
        cp -a "$overlay/usr/share/alsa/." "$root/usr/share/alsa/"
        cp "$overlay/etc/"{hosts,hostname,locale.gen} "$root/etc/"
        cp "$overlay/etc/default/"{locale,console-setup,keyboard} "$root/etc/default/"
        cp -a "$overlay/etc/systemd/system/"*binfmt* "$root/etc/systemd/system/"
        chroot "$root" setupcon --save-only
        cp -a "$overlay/etc/udev/rules.d/"*.rules "$root/etc/udev/rules.d/"
        chroot "$root" locale-gen
        chroot "$root" systemctl enable NetworkManager
        chroot "$root" systemctl mask NetworkManager-wait-online
        rm -f "$root/etc/resolv.conf"
        ln -s /run/NetworkManager/resolv.conf "$root/etc/resolv.conf"
        echo "Tarkin Linux · Debian 13 · nmtui pour le Wi-Fi" >"$root/etc/motd"
        chroot "$root" dpkg-divert --local --no-rename --divert /lib/firmware/mediatek/mt8189/scp.img.orig --add /lib/firmware/mediatek/mt8189/scp.img
        bash installer/build/kernel-files.sh "$root"
        ;;
      ubuntu)
        size=5120
        test -f "$root/usr/lib/aarch64-linux-gnu/dri/v4l2_request_drv_video.so"
        test -e "$root.stamp"
        ;;
      nixos)
        size=3072
        test -e "$root/etc/NIXOS"
        cmp "$root/etc/nixos/configuration.nix" installer/distros/nixos/configuration.nix
        bash installer/build/kernel-files.sh "$root"
        mkdir -p "$root/opt/tarkin/lib"
        ln -sfn /lib/modules "$root/opt/tarkin/lib/modules"
        install -m 755 installer/src/tarkin-boot "$root/opt/tarkin/"
        ;;
      *) exit 2 ;;
    esac
    if [ "$name" != nixos ]; then
        install -D -m 644 "$overlay/etc/modprobe.d/90-tarkin-mt7925.conf" "$root/etc/modprobe.d/90-tarkin-mt7925.conf"
        install -D -m 644 "$overlay/etc/NetworkManager/conf.d/90-tarkin-mt7925.conf" "$root/etc/NetworkManager/conf.d/90-tarkin-mt7925.conf"
        install -D -m 644 "$overlay/etc/systemd/system/tarkin-cpufreq.service" "$root/etc/systemd/system/tarkin-cpufreq.service"
        chroot "$root" systemctl enable tarkin-cpufreq.service
        chroot "$root" passwd -l root
        if ! chroot "$root" id tarkin >/dev/null 2>&1; then
            chroot "$root" useradd -m -s /bin/bash -G sudo,netdev,audio,video tarkin
        fi
        chroot "$root" passwd -l tarkin
        install -m 755 installer/src/tarkin-boot /usr/bin/cgpt "$root/usr/local/sbin/"
        rm -f "$root/etc/fstab.tarkin-guard" "$root/etc/machine-id" "$root/var/lib/dbus/machine-id" \
            "$root"/etc/ssh/ssh_host_* "$root/var/lib/systemd/random-seed"
        touch "$root/etc/machine-id"
        chroot "$root" systemctl mask tarkin-growroot.service
        mkdir -p "$root/mnt/data"
        cat > "$root/etc/fstab" <<'FSTAB'
PARTUUID=7a2c1f10-7a6b-4e1d-9c1e-74a7b1e2b004 / ext4 errors=remount-ro 0 1
PARTUUID=7a2c1f10-7a6b-4e1d-9c1e-74a7b1e2b003 /mnt/data vfat nofail,noexec,nodev,nosuid,umask=0077 0 0
tmpfs /tmp tmpfs defaults,nosuid,nodev 0 0
FSTAB
    fi
    test ! -e "$root/home/selim"
    test ! -e "$root/etc/sudoers.d/zz-selim-dev"
    test -z "$(find "$root/etc" "$root/home" "$root/root" \( -name '*.nmconnection' -o -name authorized_keys -o -name 'ssh_host_*' \) -print -quit)"
    test -s "$root/lib/modules/$K/modules.dep"
    cmp "$W/kernel/firmware/mediatek/mt8189/scp.img" "$root/lib/firmware/mediatek/mt8189/scp.img"
    img=$(mktemp "$P/$name.ext4.XXXXXX")
    trap 'rm -f "$img"' EXIT
    truncate -s "${size}M" "$img"
    mke2fs -q -t ext4 -F -m 1 -L TARKIN-ROOT -d "$root" "$img"
    e2fsck -fn "$img"
    zstd -f -T3 -8 "$img" -o "$P/$name.zst"
    python3 installer/build/profile.py "$img" "$P/$name.zst" "$K"
    rm -f "$img"
    trap - EXIT
done
