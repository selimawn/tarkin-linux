#!/bin/sh
# Assemble out/tarkin-debian.img (GPT: KERN-A + TARKININV FAT + ext4 root).
# Uses system cgpt/futility/mkimage/lz4/mke2fs/mtools (native arm64 builder).
# Never writes to a block device. Refuses an output path under /dev/.
set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/build/lib.sh"
. "${TARKIN_DISK_ENV:?select an installer disk layout}"

# TARKIN_MEDIA (from the disk env or the environment): usb (default) or emmc.
# emmc = eMMC install image: same rootfs, own PARTUUIDs (disk env), KERN-A
# cmdline gets tarkin.media=emmc tarkin.root=/tarkin.data=, /etc/fstab in the
# ext4 points at those PARTUUIDs. The rootfs directory itself is not changed.
TARKIN_MEDIA=${TARKIN_MEDIA:-usb}
case "$TARKIN_MEDIA" in usb|emmc) ;; *) echo "TARKIN_MEDIA inconnu: $TARKIN_MEDIA" >&2; exit 1;; esac
USB_ROOT_PARTUUID=7a2c1f10-7a6b-4e1d-9c1e-74a7b1e2a004
USB_DATA_PARTUUID=7a2c1f10-7a6b-4e1d-9c1e-74a7b1e2a003
if [ "$TARKIN_MEDIA" = emmc ] && { [ "$ROOT_PARTUUID" = "$USB_ROOT_PARTUUID" ] || [ "$DATA_PARTUUID" = "$USB_DATA_PARTUUID" ]; }; then
	echo "image eMMC avec les PARTUUID de la clé USB: refus" >&2
	exit 1
fi

HERE=$REPO/installer/boot
IMAGE=${TARKIN_IMAGE:-$KOUT_IMG/Image}
RD=${TARKIN_INITRAMFS:-$KOUT_IMG/initramfs.cpio.gz}
DT=${TARKIN_DT:-$KOUT/arch/arm64/boot/dts/mediatek}
KEYS=${TARKIN_KEYS:-$REPO/build/devkeys}
ROOTFS=${TARKIN_ROOTFS:-$WORK/rootfs}
OUT=${TARKIN_OUT_IMAGE:-$PACK/tarkin-debian.img}
B=$PACK
mkdir -p "$B" "$(dirname "$OUT")"

case "$OUT" in /dev/*) echo "refusing block device" >&2; exit 1;; esac

need() { command -v "$1" >/dev/null || { echo "outil manquant: $1" >&2; exit 1; }; }
need cgpt; need futility; need mkimage; need lz4; need mke2fs; need mkfs.fat; need mcopy
[ -f "$IMAGE" ] && [ -f "$RD" ] || { echo "Image ou initramfs manquant" >&2; exit 1; }
[ -x "$ROOTFS/sbin/init" ] || { echo "rootfs manquant" >&2; exit 1; }
[ -f "$KEYS/kernel.keyblock" ] || { echo "clés vboot dev manquantes dans $KEYS" >&2; exit 1; }

export SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH:-1762646400}
export MTOOLS_SKIP_CHECK=1
export PATH="/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

sha256sum "$IMAGE" "$RD" | tee "$B/input-pins-debian.txt"
ls -l "$IMAGE" "$RD"

# 1. kernel -> LZ4 independent-block frame (depthcharge ulz4fn)
lz4 -9 -BI -f -q "$IMAGE" "$B/Image.lz4"

# 2. FIT (same SKU map / conf-53 layout as the diag / Debian images)
python3 "$HERE/make_its.py" "$HERE/tarkin-sku-map.json" "$B/Image.lz4" "$RD" "$DT" "$B/tarkin-debian.its"
mkimage -f "$B/tarkin-debian.its" "$B/tarkin-debian.fit" > "$B/mkimage-debian.log"

# 3. vboot kernel partition, developer keys, dummy bootloader
head -c 512 /dev/zero > "$B/dummy-bootloader.bin"
CMDLINE_FILE=${TARKIN_CMDLINE:-$HERE/cmdline.txt}
[ -f "$CMDLINE_FILE" ] || { echo "cmdline manquante: $CMDLINE_FILE" >&2; exit 1; }
tr -d '\n' < "$CMDLINE_FILE" > "$B/cmdline-debian.bin"
if [ "$TARKIN_MEDIA" = emmc ]; then
	printf ' tarkin.media=emmc tarkin.root=%s tarkin.data=%s' "$ROOT_PARTUUID" "$DATA_PARTUUID" \
		>> "$B/cmdline-debian.bin"
fi
echo "cmdline ($TARKIN_MEDIA): $(cat "$B/cmdline-debian.bin")"
futility vbutil_kernel --pack "$B/kern-debian.bin" \
  --keyblock "$KEYS/kernel.keyblock" --signprivate "$KEYS/kernel_data_key.vbprivk" \
  --version 1 --vmlinuz "$B/tarkin-debian.fit" --bootloader "$B/dummy-bootloader.bin" \
  --config "$B/cmdline-debian.bin" --arch aarch64
futility vbutil_kernel --verify "$B/kern-debian.bin" --signpubkey "$KEYS/kernel_subkey.vbpubk" --verbose \
  > "$B/verify-kern-debian.log"

# The installer carries an independently signed internal kernel as a file.
if [ -n "${TARKIN_KERNEL_ONLY:-}" ]; then
	[ "$TARKIN_MEDIA" = emmc ] && [ "$TARKIN_KERNEL_ONLY" = "$TARKIN_WORK/installer/payload/kernel.bin" ] || exit 1
	install -m 644 "$B/kern-debian.bin" "$TARKIN_KERNEL_ONLY"
	exit 0
fi

# 4. GPT
rm -f "$OUT"
truncate -s "$IMAGE_BYTES" "$OUT"
cgpt create "$OUT"
cgpt add -i 1 -t kernel    -b "$KERN_START" -s "$KERN_SIZE" -u "$KERN_PARTUUID" -l KERN-A -P 10 -T 5 -S 1 "$OUT"
cgpt add -i 2 -t basicdata -b "$DATA_START" -s "$DATA_SIZE" -u "$DATA_PARTUUID" -l TARKIN-INV "$OUT"
cgpt add -i 3 -t data      -b "$ROOT_START" -s "$ROOT_SIZE" -u "$ROOT_PARTUUID" -l TARKIN-ROOT "$OUT"
cgpt boot -p "$OUT" >/dev/null
python3 "$HERE/set_disk_guid.py" "$OUT" "$DISK_GUID"
KS=$(stat -c %s "$B/kern-debian.bin"); [ "$KS" -le $((KERN_SIZE*512)) ]
dd if="$B/kern-debian.bin" of="$OUT" bs=512 seek="$KERN_START" conv=notrunc status=none

# 5. FAT32 on DATA
FAT_K=$((DATA_SIZE * 512 / 1024))
mkfs.fat -F 32 -n TARKININV -i 7A2C1F03 -I --invariant --mbr=n --offset="$DATA_START" "$OUT" "$FAT_K" \
  > "$B/mkfs.fat-debian.log"
mcopy -o -i "$OUT@@$((DATA_START * 512))" "$REPO/installer/src/tarkin-boot" ::tarkin-boot
if [ -n "${TARKIN_FAT_README:-}" ] && [ -f "$TARKIN_FAT_README" ]; then
	mcopy -o -i "$OUT@@$((DATA_START * 512))" "$TARKIN_FAT_README" ::README.TXT
fi

# 6. ext4 rootfs via mke2fs -d (no loop device / no mmc)
ROOT_IMG=$B/rootfs.ext4
ROOT_BYTES=$((ROOT_SIZE * 512))
rm -f "$ROOT_IMG"
truncate -s "$ROOT_BYTES" "$ROOT_IMG"
rm -rf "$ROOTFS/dev"
mkdir -p "$ROOTFS/dev"
mke2fs -t ext4 -F -L TARKIN-ROOT \
  -m 1 -E lazy_itable_init=0,lazy_journal_init=0,discard=0 \
  -d "$ROOTFS" "$ROOT_IMG"
mkdir -p "$ROOTFS/dev"
dd if="$ROOT_IMG" of="$OUT" bs=512 seek="$ROOT_START" conv=notrunc status=progress
rm -f "$ROOT_IMG"

OUTDIR=${REPO_OUT:-$REPO/out}
mkdir -p "$OUTDIR"
cgpt show "$OUT" > "${TARKIN_CGPT_LOG:-$OUTDIR/cgpt-show-debian.txt}"
sha256sum "$OUT" | tee "$OUT.sha256"
echo "image brute: $OUT"
