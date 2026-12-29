#!/bin/bash
# Check the actual, exported raw USB image, including the embedded binaries.
set -euo pipefail
cd /work/out/installer
tmp=$(mktemp -d /w/installer/verify.XXXXXX)
loop=
mounted=no
cleanup() {
    if [ "$mounted" = yes ]; then umount "$tmp/root" || return; fi
    if [ -n "$loop" ]; then losetup --detach "$loop"; fi
    rm -rf "$tmp"
}
trap cleanup EXIT
img=tarkin-installer.img
test "$(stat -c %s "$img")" = 6442450944
sfdisk --verify "$img"
cgpt show "$img"
test "$(cgpt show -i 3 -u "$img" | tr '[:upper:]' '[:lower:]')" = 7a2c1f10-7a6b-4e1d-9c1e-74a7b1e2a004
dd if="$img" of="$tmp/usb" bs=1M skip=1 count=64 status=none
loop=$(losetup --find --show --read-only --offset "$((193*1024*1024))" \
    --sizelimit "$((12187615*512))" "$img")
e2fsck -fn "$loop"
mkdir "$tmp/root"
mount -t ext4 -o ro,noload,nodev,nosuid,noexec "$loop" "$tmp/root"
mounted=yes
cd "$tmp/root/opt/tarkin/payload"
cmp catalog.json /work/out/installer/catalog.json
cmp ../installer.py /work/installer/src/installer.py
cmp ../releases.py /work/installer/src/releases.py
cmp ../storage.py /work/installer/src/storage.py
cmp ../skywalker.py /work/installer/src/skywalker.py
cmp tarkin-boot /work/installer/src/tarkin-boot
MTOOLS_SKIP_CHECK=1 mcopy -i "/work/out/installer/$img@@$((65*1024*1024))" ::tarkin-boot "$tmp/fat-boot"
cmp "$tmp/fat-boot" tarkin-boot
for kernel in "$tmp/usb" kernel.bin; do
    name=${kernel##*/}
    futility vbutil_kernel --verify "$kernel" --signpubkey /work/build/devkeys/kernel_subkey.vbpubk --verbose > "$tmp/$name.txt"
    grep 'Body verification succeeded' "$tmp/$name.txt"
    futility vbutil_kernel --get-vmlinuz "$kernel" --vmlinuz-out "$tmp/$name.fit"
done
grep -F "tarkin.installer=1 tarkin.catalog=$(sha256sum catalog.json | cut -d' ' -f1)" "$tmp/usb.txt"
grep -F 'tarkin.media=emmc tarkin.root=7a2c1f10-7a6b-4e1d-9c1e-74a7b1e2b004' "$tmp/kernel.bin.txt"
! grep -q 'tarkin.installer' "$tmp/kernel.bin.txt" || exit 1
python3 - "$tmp/usb.fit" "$tmp/kernel.bin.fit" <<'PY'
import sys, hashlib, libfdt, json, subprocess
from pathlib import Path
out = Path('/work/out/installer')
a, b = [Path(i).read_bytes() for i in sys.argv[1:]]
f = libfdt.Fdt(a)
assert a[:f.totalsize()] == b[:f.totalsize()]
configs = json.loads(Path('/work/installer/boot/tarkin-sku-map.json').read_text())['configs']
n = next(i for i, c in enumerate(configs, 1) if 'google,tarkin-sku4101' in c['compatible'])
assert 'google,tarkin-sku4101' in bytes(f.getprop(f.path_offset(f'/configurations/conf-{n}'),'compatible')).decode().split('\0')
assert bytes(f.getprop(f.path_offset('/images/ramdisk-1'),'data')) == (out/'initramfs.cpio.gz').read_bytes()
assert subprocess.check_output(['lz4','-dc'], input=bytes(f.getprop(f.path_offset('/images/kernel'),'data'))) == (out/'Image').read_bytes()
catalog = json.loads(Path('catalog.json').read_text())
sys.path.insert(0,'/work/installer/src')
sys.dont_write_bytecode = True
import skywalker
recovery = catalog['chromeos']
assert recovery['version'] == skywalker.VERSION
assert set(recovery['files']) == {skywalker.archive(i) for i in skywalker.SOURCES}
assert set(recovery['files']).issubset(catalog['sha256'])
for name, digest in catalog['sha256'].items():
    with open(name,'rb') as src: assert hashlib.file_digest(src,'sha256').hexdigest() == digest
    if name.endswith('.zst'):
        with subprocess.Popen(['zstd','-dc',name],stdout=subprocess.PIPE) as proc:
            spec = recovery['files'][name] if name.startswith('chromeos-') else catalog[name[:-4]]
            assert hashlib.file_digest(proc.stdout,'sha256').hexdigest() == spec['raw']
            assert proc.wait()==0
    print('PASS', name)
PY
cd /work/out/installer
umount "$tmp/root"
mounted=no
losetup --detach "$loop"
loop=
# Payloads already use Zstandard. The outer XZ compresses free space for writing tools.
artifacts=("$img" Image initramfs.cpio.gz catalog.json)
if [ "${TARKIN_COMPRESS_USB:-1}" = 1 ]; then
    xz -T5 -0 -c "$img" > "$img.xz.tmp"
    xz -t "$img.xz.tmp"
    mv "$img.xz.tmp" "$img.xz"
    artifacts+=("$img.xz")
fi
sha256sum "${artifacts[@]}" > SHA256SUMS
cat SHA256SUMS
