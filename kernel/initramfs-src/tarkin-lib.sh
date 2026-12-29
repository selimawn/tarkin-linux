# Sourced by tarkin-find-data / tarkin-mount-data / collect-inventory / init
# Fixed identifiers of the USB data partition (not a machine UUID).
DATA_PARTUUID="7a2c1f10-7a6b-4e1d-9c1e-74a7b1e2a003"
DATA_GPT_LABEL="TARKIN-INV"
DATA_MOUNT="/mnt/data"
ROOT_PARTUUID="7a2c1f10-7a6b-4e1d-9c1e-74a7b1e2a004"
ROOT_GPT_LABEL="TARKIN-ROOT"
SYSFS="${TARKIN_SYSFS:-/sys}"

# Boot medium. Default "usb": root/data only on a USB disk (above PARTUUIDs).
# The eMMC install mode is selected by the kernel command line baked into the
# eMMC image's KERN-A (tarkin.media=emmc tarkin.root=<PARTUUID>
# tarkin.data=<PARTUUID>); its partitions have their own PARTUUIDs, so a USB
# stick and the eMMC never share an identifier. Only that mode may look at
# mmcblk*, and only at the user area of an internal eMMC (never boot0/1/rpmb).
TARKIN_MEDIA=usb
for _arg in $(cat "${TARKIN_CMDLINE:-/proc/cmdline}" 2>/dev/null); do
	case "$_arg" in
		tarkin.media=emmc) TARKIN_MEDIA=emmc ;;
		tarkin.root=*) _cmd_root=${_arg#tarkin.root=} ;;
		tarkin.data=*) _cmd_data=${_arg#tarkin.data=} ;;
	esac
done
if [ "$TARKIN_MEDIA" = emmc ]; then
	[ -n "${_cmd_root:-}" ] && ROOT_PARTUUID=$_cmd_root
	[ -n "${_cmd_data:-}" ] && DATA_PARTUUID=$_cmd_data
fi
unset _arg _cmd_root _cmd_data

# $1 = sysfs block name. True for the user area of a built-in eMMC
# (mmcblkN or mmcblkNpM on an MMC host), never mmcblkNbootX / rpmb / gp.
is_internal_emmc_blk() {
	case "$1" in
		mmcblk[0-9]|mmcblk[0-9]p[0-9]|mmcblk[0-9]p[0-9][0-9]) ;;
		*) return 1 ;;
	esac
	path=$(blk_syspath "$1") || return 1
	case "$path" in
		*/mmc_host/*|*/mmc[0-9]*/*) ;;
		*) return 1 ;;
	esac
	disk=${1%%p*}
	[ "$(cat "$SYSFS/class/block/$disk/device/type" 2>/dev/null)" = MMC ] || return 1
	[ "$(cat "$SYSFS/class/block/$disk/removable" 2>/dev/null)" = 0 ] || return 1
	return 0
}

# Basenames we never copy (sysfs attributes or DT properties).
denied_basename() {
	n=$(printf '%s' "$1" | tr 'A-Z' 'a-z')
	case "$n" in
		serial|serial_number|serial-number|serial_num|serialno|iserial|uniq|unique_id|unique-id|device_unique_id|product_uuid|product_serial|board_serial|chassis_serial|chassis_uuid|machine_id|machine-id|vm_generation_id|cid|csd|enhanced_cid|address|perm_addr|permanent_address|mac_address|mac-address|local_mac_address|local-mac-address|dev_addr|stable_device_secret|stable-device-secret|stabledevicesecret)
			return 0 ;;
	esac
	return 1
}

is_forbidden_blkname() {
	case "$1" in
		mmcblk*|mmc*|nvme*|loop*|ram*|zram*|dm-*|md*|mtd*|mtdblock*|nbd*|ubiblock*)
			return 0 ;;
	esac
	return 1
}

# $1 = sysfs block name (sda, sda1, mmcblk0p1, ...)
# prints the resolved device path; returns 0 if it is a USB-hosted block device.
blk_syspath() {
	readlink -f "$SYSFS/class/block/$1" 2>/dev/null
}

is_usb_blk() {
	# Walk up from the partition to the disk if needed, then require a USB
	# path segment and reject anything that also looks like mmc/nvme/platform mmc.
	name=$1
	path=$(blk_syspath "$name") || return 1
	[ -n "$path" ] || return 1
	case "$path" in
		*/mmcblk*|*/mmc_*|*/mmc/*|*nvme*)
			return 1 ;;
	esac
	case "$path" in
		*/usb[0-9]*|*/usb/*|*/usb-storage*|*/xhci*|*/dwc3*|*/ehci*|*/ohci*|*/uhci*)
			return 0 ;;
	esac
	# Some platforms use '.../11260000.usb/...' without a /usbN/ component.
	case "$path" in
		*.usb/*|*/usb@*|*/udc/*)
			return 0 ;;
	esac
	return 1
}
