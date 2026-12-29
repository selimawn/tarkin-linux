#!/bin/bash
# Called in the native ARM64 builder after installer/build/kernel.sh.
set -euo pipefail
cd /work
export TARKIN_WORK=/w TARKIN_OUT_NAME="${KERNEL_TREE:?}"
REPO=/work
. build/lib.sh

export_dir=/work/out/kernel-release
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p "$export_dir" "$stage/dtbs" "$stage/modules" "$stage/firmware/mediatek/mt8189"
cp "$KOUT_IMG/Image" "$KOUT_IMG/initramfs.cpio.gz" "$stage/"
cp "$KOUT/.config" "$stage/kernel.config"
cp "$REPO_OUT/patch-status.txt" "$stage/"
cp "$KOUT"/arch/arm64/boot/dts/mediatek/*.dtb "$KOUT"/arch/arm64/boot/dts/mediatek/*.dtbo "$stage/dtbs/"
make -C "$KSRC" O="$KOUT" ARCH=arm64 INSTALL_MOD_PATH="$stage/modules" INSTALL_MOD_STRIP=1 modules_install
find "$stage/modules" -type l \( -name build -o -name source \) -delete
# Firmware is loaded by Linux, never written to the Chromebook firmware.
cp -a firmware/mediatek firmware/regulatory.* firmware/LICENCE.mediatek "$stage/firmware/"
scp_image="$stage/firmware/mediatek/mt8189/scp.img"
python3 tools/scp/patch-scp-hevc.py "$SCP_FW_DL" "$scp_image"
echo "$SCP_FW_PATCHED_SHA256  $scp_image" | sha256sum --check
cp "$SCP_FW_DL" "$scp_image.orig"
make -s -C "$KSRC" O="$KOUT" ARCH=arm64 kernelrelease > "$stage/kernel-release.txt"
expected_release=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["kernel_release"])' "$MANIFEST")
if [ "$(cat "$stage/kernel-release.txt")" != "$expected_release" ]; then
    echo "Version inattendue du noyau, attendu $expected_release" >&2
    exit 1
fi
mkdir -p /w/installer/payload
TARKIN_KERNEL_ONLY=/w/installer/payload/kernel.bin TARKIN_DISK_ENV=/work/installer/build/emmc.env \
    TARKIN_IMAGE="$KOUT_IMG/Image" TARKIN_INITRAMFS="$KOUT_IMG/initramfs.cpio.gz" TARKIN_DT="$stage/dtbs" \
    ./build/pack-boot-image.sh
cp /w/installer/payload/kernel.bin "$stage/kernel.bin"
cp "$stage/kernel.bin" "$export_dir/tarkin-emmc-kernel.bin"
mkdir "$stage/tools"
cp kernel/initramfs-src/{evread,tarkin-gpt-list,tarkin-readfile,tarkin-syscollect} "$stage/tools/"
cp "$(command -v dtc)" "$stage/tools/"
tar -C "$stage" -cJf "$export_dir/tarkin-kernel-arm64.tar.xz" .
tar -cJf "$export_dir/tarkin-distributions.tar.xz" installer/distros/nixos/configuration.nix \
  installer/build/{nixos,nix-env,ubuntu,base,payloads}.sh installer/distros/ubuntu/ installer/distros/debian/
cp installer/distributions.json "$export_dir/tarkin-distributions.json"
cp "$stage/kernel-release.txt" "$export_dir/"
cd "$export_dir"
sha256sum tarkin-emmc-kernel.bin tarkin-kernel-arm64.tar.xz tarkin-distributions.tar.xz tarkin-distributions.json kernel-release.txt > SHA256SUMS
