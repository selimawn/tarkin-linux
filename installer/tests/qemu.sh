#!/bin/bash
# macOS HVF. Only ephemeral USB files. Direct boot does not test Depthcharge.
set -eu
cd "$(dirname "$0")/../.."
distro=${1:-debian}
case $distro in ubuntu|nixos|debian|usb) ;; *) exit 2 ;; esac
out=$PWD/out/installer
mkdir -p "$out"
rd=$out/initramfs.cpio.gz
if [ "$distro" = usb ]; then
    img=$out/tarkin-installer.img
    QEMU_EXTRA="tarkin.installer=1 tarkin.catalog=$(shasum -a 256 "$out/catalog.json"|cut -d' ' -f1) ${QEMU_EXTRA:-}"
else
    img=$out/test-$distro.img
    # In a disposable initramfs, allow the USB transport to locate the eMMC
    # PARTUUID. Keep the payload and its fstab unchanged.
    rd=$out/test-$distro.cpio.gz
    python3 - "$out/initramfs.cpio.gz" "$rd" <<'PYTEST'
import gzip,sys
data = gzip.open(sys.argv[1]).read().replace(b'74a7b1e2a004',b'74a7b1e2b004')
with gzip.open(sys.argv[2],'wb') as f: f.write(data)
PYTEST
    docker --context colima-tarkin run --rm -v tarkin-work:/w:ro -v "$out:/out" -e distro="$distro" tarkin-builder:trixie bash -ec '
    f=/w/installer/payload/$distro.ext4
    img=/out/test-$distro.img
    size=$(stat -c %s "$f")
    rm -f "$img"
    truncate -s $((size+2*1024*1024)) "$img"
    cgpt create "$img"
    cgpt add -i 3 -t data -l TARKIN-ROOT -b 2048 -s $((size/512)) -u 7a2c1f10-7a6b-4e1d-9c1e-74a7b1e2b004 "$img"
    cgpt boot -p "$img"
    dd if="$f" of="$img" bs=1M seek=1 conv=notrunc,sparse status=none'
fi
qemu-system-aarch64 -machine virt,accel=hvf -cpu host -smp 2 -m 2048 -nographic -no-reboot \
    -kernel "$out/Image" -initrd "$rd" \
    -append "console=ttyAMA0,115200n8 rdinit=/init rootwait panic=1 clk_ignore_unused pd_ignore_unused ${QEMU_EXTRA:-}" \
    -drive "if=none,id=stick,file=$img,format=raw,snapshot=on" -device qemu-xhci -device usb-storage,drive=stick -device usb-kbd -nic none
