#!/bin/sh
# Pack the Tarkin initramfs (busybox + helpers + diag modules + firmware).
# Compiles the small C helpers statically; uses the system busybox-static and dtc.
set -eu
REPO=$(cd "$(dirname "$0")/.." && pwd)
. "$REPO/build/lib.sh"
H=$REPO/kernel/initramfs-src
if [ -f "$KOUT/include/config/kernel.release" ]; then
	MODVER=$(tr -d ' \n' < "$KOUT/include/config/kernel.release")
else
	echo "kernel.release manquant dans $KOUT — lancer build-kernel.sh d'abord" >&2
	exit 1
fi
echo "initramfs MODVER=$MODVER"
mkdir -p "$KOUT_IMG" "$H"

# Compile helpers (static, aarch64)
CC=${CC:-gcc}
for src in evread tarkin-gpt-list tarkin-readfile tarkin-syscollect; do
	$CC -static -Os -Wall -o "$H/$src" "$H/$src.c"
done
# System dtc (not committed as a binary)
DTC=$(command -v dtc)
BUSYBOX=$(command -v busybox || true)
if [ -z "$BUSYBOX" ]; then
	for c in /bin/busybox /usr/bin/busybox /bin/busybox-static; do
		[ -x "$c" ] && BUSYBOX=$c && break
	done
fi
[ -x "$BUSYBOX" ] || { echo "busybox-static introuvable" >&2; exit 1; }
[ -x "$DTC" ] || { echo "dtc introuvable" >&2; exit 1; }

S=$(mktemp -d)
chmod 755 "$S"
mkdir -p "$S/bin" "$S/dev" "$S/proc" "$S/sys" "$S/tmp" "$S/root" "$S/etc" "$S/mnt/data" "$S/lib/firmware"
mkdir -p "$S/lib/modules/$MODVER"

cp "$BUSYBOX" "$S/bin/busybox"
cp "$H/evread" "$S/bin/evread"
cp "$DTC" "$S/bin/dtc"
cp "$H/tarkin-gpt-list" "$S/bin/tarkin-gpt-list"
cp "$H/tarkin-readfile" "$S/bin/tarkin-readfile"
cp "$H/tarkin-syscollect" "$S/bin/tarkin-syscollect"
cp "$H/init" "$S/init"
for f in tarkin-lib.sh tarkin-find-data tarkin-find-root tarkin-find-emmc-root tarkin-mount-data \
	collect-inventory tarkin-early-log tarkin-signal-done \
	load-diag-modules test-input sanitize.awk EXCLUSIONS.txt; do
	cp "$H/$f" "$S/bin/$f"
done

KB=$KOUT
copy_ko() {
	src=$1; name=$2
	if [ -f "$src" ]; then
		cp "$src" "$S/lib/modules/$MODVER/$name"
	else
		echo "WARN: module absent $src" >&2
	fi
}
copy_ko "$KB/drivers/media/common/videobuf2/videobuf2-common.ko"  videobuf2-common.ko
copy_ko "$KB/drivers/media/common/videobuf2/videobuf2-memops.ko"  videobuf2-memops.ko
copy_ko "$KB/drivers/media/common/videobuf2/videobuf2-v4l2.ko"    videobuf2-v4l2.ko
copy_ko "$KB/drivers/media/common/videobuf2/videobuf2-vmalloc.ko" videobuf2-vmalloc.ko
copy_ko "$KB/drivers/media/common/uvc.ko"                        uvc.ko
copy_ko "$KB/drivers/media/usb/uvc/uvcvideo.ko"                  uvcvideo.ko
copy_ko "$KB/net/wireless/cfg80211.ko"                           cfg80211.ko
copy_ko "$KB/net/mac80211/mac80211.ko"                           mac80211.ko
copy_ko "$KB/drivers/net/wireless/mediatek/mt76/mt76.ko"         mt76.ko
copy_ko "$KB/drivers/net/wireless/mediatek/mt76/mt76-connac-lib.ko" mt76-connac-lib.ko
copy_ko "$KB/drivers/net/wireless/mediatek/mt76/mt792x-lib.ko"    mt792x-lib.ko
copy_ko "$KB/drivers/net/wireless/mediatek/mt76/mt7925/mt7925-common.ko" mt7925-common.ko
copy_ko "$KB/drivers/net/wireless/mediatek/mt76/mt7925/mt7925e.ko" mt7925e.ko
copy_ko "$KB/crypto/ecc.ko"                         ecc.ko
copy_ko "$KB/crypto/ecdh_generic.ko"                ecdh_generic.ko
copy_ko "$KB/net/bluetooth/bluetooth.ko"            bluetooth.ko
copy_ko "$KB/drivers/bluetooth/btmtk.ko"            btmtk.ko
copy_ko "$KB/drivers/bluetooth/btintel.ko"          btintel.ko
copy_ko "$KB/drivers/bluetooth/btusb.ko"            btusb.ko

FW=${TARKIN_FIRMWARE_DIR:-$REPO/firmware}
if [ -d "$FW/mediatek/mt7925" ]; then
	mkdir -p "$S/lib/firmware/mediatek/mt7925"
	cp "$FW/mediatek/mt7925/"*.bin "$S/lib/firmware/mediatek/mt7925/"
	[ -f "$FW/LICENCE.mediatek" ] && cp "$FW/LICENCE.mediatek" "$S/lib/firmware/LICENCE.mediatek"
	[ -f "$FW/regulatory.db" ] && cp "$FW/regulatory.db" "$S/lib/firmware/regulatory.db"
	[ -f "$FW/regulatory.db.p7s" ] && cp "$FW/regulatory.db.p7s" "$S/lib/firmware/regulatory.db.p7s"
	[ -f "$FW/regulatory.LICENSE" ] && cp "$FW/regulatory.LICENSE" "$S/lib/firmware/regulatory.LICENSE"
else
	echo "WARN: firmware dir $FW absent" >&2
fi

mkdir -p "$S/etc/keymap"
if [ -f "$H/keymaps/fr.bmap" ]; then
	cp "$H/keymaps/fr.bmap" "$S/etc/keymap/fr.bmap"
	[ -f "$H/keymaps/fr-nrkeys256.bmap" ] && cp "$H/keymaps/fr-nrkeys256.bmap" "$S/etc/keymap/fr-nrkeys256.bmap"
fi

chmod 755 "$S/init" "$S/bin/busybox" "$S/bin/evread" "$S/bin/dtc" \
	"$S/bin/tarkin-gpt-list" "$S/bin/tarkin-readfile" "$S/bin/tarkin-syscollect" \
	"$S/bin/tarkin-find-data" "$S/bin/tarkin-find-root" "$S/bin/tarkin-find-emmc-root" "$S/bin/tarkin-mount-data" \
	"$S/bin/collect-inventory" "$S/bin/tarkin-early-log" "$S/bin/tarkin-signal-done" \
	"$S/bin/load-diag-modules" "$S/bin/test-input"
chmod 644 "$S/bin/tarkin-lib.sh" "$S/bin/sanitize.awk" "$S/bin/EXCLUSIONS.txt"
chmod 644 "$S/lib/modules/$MODVER/"*.ko 2>/dev/null || true
echo 'root:x:0:0:root:/root:/bin/sh' > "$S/etc/passwd"
find "$S" -exec touch -h -d @0 {} +
( cd "$S" && { echo .; find . -mindepth 1 | LC_ALL=C sort; } | sed 's#^\./##' | cpio --quiet -o -H newc -R 0:0 --reproducible ) > "$KOUT_IMG/initramfs.cpio.unpatched"
python3 "$H/mknodes_cpio.py" > "$KOUT_IMG/initramfs-nodes.cpio"
cat "$KOUT_IMG/initramfs-nodes.cpio" "$KOUT_IMG/initramfs.cpio.unpatched" > "$KOUT_IMG/initramfs.cpio"
rm -f "$KOUT_IMG/initramfs.cpio.unpatched" "$KOUT_IMG/initramfs-nodes.cpio"
rm -rf "$S"
gzip -n -9 -k -f "$KOUT_IMG/initramfs.cpio"
ls -l "$KOUT_IMG/initramfs.cpio" "$KOUT_IMG/initramfs.cpio.gz"
sha256sum "$KOUT_IMG/initramfs.cpio.gz"
