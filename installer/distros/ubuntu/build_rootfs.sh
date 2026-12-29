#!/bin/sh
# Build an Ubuntu 24.04 LTS (noble) arm64 + GNOME rootfs for Tarkin (USB only).
# Bootstrap from http://ports.ubuntu.com/ubuntu-ports (main restricted universe).
# Reuses the already-built 6.6.147-tarkin-diag kernel (modules_install only).
# Clean install payload with no preset credentials.
# Never writes mmcblk* or firmware. Never prints the Wi-Fi PSK or user password.
set -eu
# Intentionally no set -x.

A=$(cd "$(dirname "$0")/../../.." && pwd)
UBU=$A/installer/distros/ubuntu
ROOT=${TARKIN_ROOTFS:?}
OV_DEB=$A/installer/distros/debian/overlay
OV_UBU=$UBU/overlay
FW=${TARKIN_FIRMWARE_DIR:-$A/firmware}
SCP_FW=${TARKIN_SCP_FW:-$A/dl/linux-firmware/mediatek/mt8189/scp.img}
SRC_INIT=$A/kernel/initramfs-src
KSRC=${TARKIN_KSRC:?}
KOUT=${TARKIN_KOUT:?}
KEYRING=/usr/share/keyrings/ubuntu-archive-keyring.gpg
SUITE=noble
MIRROR=http://ports.ubuntu.com/ubuntu-ports
COMPONENTS=main,restricted,universe
if [ -f "${KOUT:-}/include/config/kernel.release" ]; then
	MODVER=$(tr -d ' \n' < "$KOUT/include/config/kernel.release")
else
	MODVER=6.6.147-tarkin-diag
fi
STAMP=${TARKIN_ROOTFS_STAMP:-$UBU/rootfs.stamp}
# Persistent apt package cache on the Linux work volume (not the Mac bind-mount),
# so later GNOME rebuilds reuse already downloaded .debs.
WORK_BASE=${TARKIN_WORK:-$A/work}
APT_CACHE=${TARKIN_APT_CACHE:-$WORK_BASE/apt-cache-ubuntu-noble}
CACHE=$APT_CACHE
export PATH=/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}
unset DEBOOTSTRAP_DIR
export DEBIAN_FRONTEND=noninteractive
export DEBCONF_NONINTERACTIVE_SEEN=true
export LC_ALL=C
export LANG=C

# sudo is a no-op as root (container builder).
if [ "$(id -u)" -eq 0 ]; then
	sudo() { "$@"; }
fi
NATIVE_ARM64=0
case "$(uname -m)" in aarch64|arm64) NATIVE_ARM64=1 ;; esac

INCLUDE="systemd,systemd-timesyncd,systemd-sysv,udev,kmod,iproute2,iw,wpasupplicant,wireless-regdb,network-manager,bluez,sudo,openssh-client,avahi-daemon,libnss-mdns,ca-certificates,curl,wget,gnupg,less,nano,vim-tiny,pciutils,usbutils,v4l-utils,evtest,alsa-utils,alsa-ucm-conf,console-setup,keyboard-configuration,locales,tzdata,e2fsprogs,dbus,adduser,passwd,login,bash,apt,fdisk,gdisk,cloud-guest-utils,polkitd,pkexec,libpam-systemd,netplan.io"

die() { echo "build_rootfs: $*" >&2; exit 1; }

# Normal Ubuntu umask for everything this script (and sudo/chroot/dpkg/dconf
# under it) creates. A global 077 here used to leak into the image:
# /etc/dconf/db/local, mozilla.list, modules, firmware ended up 0600/0700.
umask 022
[ "${FORCE_ROOTFS:-0}" = 1 ] && [ "$ROOT" = /w/installer/ubuntu ] || die "arbre installer distinct requis"

[ -s "$KEYRING" ] || die "keyring Ubuntu manquant: $KEYRING ( reconstruire l'image docker tarkin-builder )"

cleanup_binfmt() {
	if [ -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]; then
		echo "cleanup_binfmt: suppression de l'entrée qemu-aarch64 (ne devrait pas exister)" >&2
		echo -1 | sudo tee /proc/sys/fs/binfmt_misc/qemu-aarch64 >/dev/null || true
	fi
}

chr() {
	if [ "$NATIVE_ARM64" = 1 ]; then
		sudo chroot "$ROOT" /usr/bin/env -i \
			PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
			DEBIAN_FRONTEND=noninteractive DEBCONF_NONINTERACTIVE_SEEN=true \
			UCF_FORCE_CONFFOLD=1 \
			LANG=C.UTF-8 LC_ALL=C.UTF-8 \
			TERM="${TERM:-dumb}" \
			"$@"
		return
	fi
	die "ce builder Ubuntu doit tourner en aarch64 natif"
}

# apt-get in the chroot: never prompt on conffiles (keep our overlay).
chr_apt() {
	chr apt-get -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "$@"
}

mount_chroot() {
	sudo mkdir -p "$ROOT/proc" "$ROOT/sys" "$ROOT/dev" "$ROOT/dev/pts" "$ROOT/run"
	sudo mount -t proc proc "$ROOT/proc"
	sudo mount -t sysfs sysfs "$ROOT/sys"
	sudo mount --bind /dev "$ROOT/dev"
	sudo mount --bind /dev/pts "$ROOT/dev/pts"
}

umount_chroot() {
	for m in "$ROOT/dev/pts" "$ROOT/dev" "$ROOT/sys" "$ROOT/proc" "$ROOT/run"; do
		if mountpoint -q "$m" 2>/dev/null; then
			sudo umount "$m" || sudo umount -l "$m" || true
		fi
	done
}

# Bind the work-volume apt archives into the chroot so apt-get / mmdebstrap
# leave .debs behind for the next build. Must be unmounted before rm -rf "$ROOT".
mount_apt_cache() {
	sudo mkdir -p "$APT_CACHE/archives/partial" "$ROOT/var/cache/apt/archives/partial"
	if ! mountpoint -q "$ROOT/var/cache/apt/archives" 2>/dev/null; then
		sudo mount --bind "$APT_CACHE/archives" "$ROOT/var/cache/apt/archives"
		sudo mkdir -p "$ROOT/var/cache/apt/archives/partial"
	fi
}
umount_apt_cache() {
	if mountpoint -q "$ROOT/var/cache/apt/archives" 2>/dev/null; then
		sudo umount "$ROOT/var/cache/apt/archives" || sudo umount -l "$ROOT/var/cache/apt/archives" || true
	fi
}
trap 'umount_apt_cache; umount_chroot; cleanup_binfmt' EXIT

if [ "${FORCE_ROOTFS:-0}" != 1 ] && [ -f "$STAMP" ] && [ -x "$ROOT/sbin/init" ] \
	&& [ -d "$ROOT/lib/modules/$MODVER" ]; then
	echo "rootfs déjà présent ($STAMP, modules $MODVER) — FORCE_ROOTFS=1 pour reconstruire"
	trap - EXIT
	exit 0
fi
if [ -x "$ROOT/sbin/init" ] && [ ! -d "$ROOT/lib/modules/$MODVER" ]; then
	echo "rootfs présent mais modules $MODVER absents — réinstallation des modules"
fi

cleanup_binfmt
if [ -e /proc/sys/fs/binfmt_misc/qemu-aarch64 ]; then
	die "entrée binfmt qemu-aarch64 encore présente — refus de continuer"
fi
[ "$NATIVE_ARM64" = 1 ] || die "aarch64 requis"

install_policy_rc() {
	sudo mkdir -p "$ROOT/usr/sbin"
	printf '%s\n' '#!/bin/sh' 'exit 101' | sudo tee "$ROOT/usr/sbin/policy-rc.d" >/dev/null
	sudo chmod 755 "$ROOT/usr/sbin/policy-rc.d"
}
remove_policy_rc() {
	sudo rm -f "$ROOT/usr/sbin/policy-rc.d"
}

if [ ! -x "$ROOT/sbin/init" ] || [ "${FORCE_ROOTFS:-0}" = 1 ]; then
	if [ -d "$ROOT" ] && [ "${FORCE_ROOTFS:-0}" = 1 ]; then
		echo "suppression de l'ancien rootfs"
		umount_apt_cache
		umount_chroot
		sudo rm -rf "$ROOT"
	fi
	sudo mkdir -p "$ROOT" "$APT_CACHE/archives/partial"
	echo "bootstrap $SUITE arm64 depuis $MIRROR (components $COMPONENTS)"
	echo "apt cache persistant: $APT_CACHE/archives"
	MM=$(command -v mmdebstrap || true)
	DEBSTRAP=$(command -v debootstrap || true)
	if [ -n "$MM" ]; then
		sudo env PATH="$PATH" DEBIAN_FRONTEND=noninteractive \
			"$MM" \
			--arch=arm64 \
			--variant=minbase \
			--components="$COMPONENTS" \
			--include="$INCLUDE" \
			--keyring="$KEYRING" \
			--skip=check/empty,cleanup/apt \
			--aptopt='APT::Keep-Downloaded-Packages "true"' \
			--setup-hook="mkdir -p \"\$1/var/cache/apt/archives/partial\" && mount --bind '$APT_CACHE/archives' \"\$1/var/cache/apt/archives\"" \
			--customize-hook='umount "$1/var/cache/apt/archives" || umount -l "$1/var/cache/apt/archives" || true' \
			"$SUITE" "$ROOT" "$MIRROR"
	else
		[ -n "$DEBSTRAP" ] || die "ni mmdebstrap ni debootstrap"
		sudo env ${DEBOOTSTRAP_DIR:+DEBOOTSTRAP_DIR="$DEBOOTSTRAP_DIR"} PATH="$PATH" \
			DEBIAN_FRONTEND=noninteractive \
			"$DEBSTRAP" \
			--arch=arm64 \
			--variant=minbase \
			--keyring="$KEYRING" \
			--components="$COMPONENTS" \
			--include="$INCLUDE" \
			--cache-dir="$APT_CACHE/archives" \
			"$SUITE" "$ROOT" "$MIRROR"
	fi
fi

mount_chroot
mount_apt_cache
install_policy_rc
# Keep .debs in the bind-mounted cache during this build; remove the
# setting from the image later so the live USB does not fill up.
sudo mkdir -p "$ROOT/etc/apt/apt.conf.d"
printf '%s\n' 'APT::Keep-Downloaded-Packages "true";' \
	| sudo tee "$ROOT/etc/apt/apt.conf.d/00tarkin-build-keep-debs" >/dev/null

# Shared Tarkin overlay (fstab, udev, growroot, UCM, sudoers, locales, …)
# then the Ubuntu-specific overlay (sources, GDM, netplan, dconf, motd).
[ -d "$OV_DEB" ] || die "overlay Debian manquant: $OV_DEB"
[ -d "$OV_UBU" ] || die "overlay Ubuntu manquant: $OV_UBU"
sudo cp -a "$OV_DEB/." "$ROOT/"
sudo cp -a "$OV_UBU/." "$ROOT/"
# Debian sources.list must not remain if the copy order ever changes.
sudo rm -f "$ROOT/etc/apt/sources.list.d/debian.sources" \
	"$ROOT/etc/apt/sources.list.d/debian.list" || true
# GDM autologin replaces the console getty autologin (no double login).
sudo rm -rf "$ROOT/etc/systemd/system/getty@tty1.service.d"
# Do not leave custom.conf in place before gdm3 is unpacked: dpkg would
# prompt on stdin and fail the build. Re-install it after the packages.
sudo rm -f "$ROOT/etc/gdm3/custom.conf"
sudo chmod 755 "$ROOT/usr/local/sbin/tarkin-growroot"
if [ -x "$ROOT/usr/local/sbin/tarkin-alsa-defaults" ]; then
	sudo chmod 755 "$ROOT/usr/local/sbin/tarkin-alsa-defaults"
fi
sudo rm -f "$ROOT/etc/sudoers.d/selim" "$ROOT/etc/sudoers.d/90-selim-dev"
sudo mkdir -p "$ROOT/mnt/data" "$ROOT/var/lib/tarkin"
# netplan is picky about permissions
sudo chmod 600 "$ROOT/etc/netplan/"*.yaml 2>/dev/null || true

# Timezone
sudo ln -sfn /usr/share/zoneinfo/Europe/Paris "$ROOT/etc/localtime"
echo 'Europe/Paris' | sudo tee "$ROOT/etc/timezone" >/dev/null

# Locales + keyboard (files already copied from the Debian overlay)
chr locale-gen
chr update-locale LANG=fr_FR.UTF-8 LC_ALL=fr_FR.UTF-8
chr dpkg-reconfigure -f noninteractive tzdata || true
chr dpkg-reconfigure -f noninteractive keyboard-configuration || true
chr dpkg-reconfigure -f noninteractive console-setup || true

chr passwd -l root
printf 'Tarkin Linux · Ubuntu 24.04 LTS\n' | sudo tee "$ROOT/etc/motd" >/dev/null

sudo rm -f "$ROOT/etc/machine-id"
sudo touch "$ROOT/etc/machine-id"
sudo chmod 644 "$ROOT/etc/machine-id"
sudo rm -rf "$ROOT/var/lib/dbus/machine-id" || true

# Make sure apt sees Ubuntu ports with universe.
chr apt-get update -qq

# Mesa Panfrost + GPU validation tools
chr_apt install -y --no-install-recommends \
	libgl1-mesa-dri libglx-mesa0 libegl-mesa0 mesa-utils kmscube \
	|| chr_apt install -y --no-install-recommends \
		libgl1-mesa-dri libegl-mesa0 mesa-utils
chr_apt install -y --no-install-recommends glmark2-es2 || \
	chr_apt install -y --no-install-recommends glmark2 || \
	echo "glmark2 non disponible dans ce miroir — gpu-validate s'en passera"

# GNOME (lean but complete Wayland session). ubuntu-desktop-minimal is the
# smallest official Ubuntu GNOME metapackage. Recommends stay off (overlay);
# essential session pieces are listed explicitly. Recommends that stock
# Ubuntu relies on and whose absence broke something are added by name:
#  - libpam-gnome-keyring: /etc/pam.d/gdm-* call pam_gnome_keyring.so
#    (keyring unlocked at login); Recommends of gnome-keyring.
#  - ibus: GNOME Shell input-method backend (Recommends of gnome-shell,
#    gnome-control-center, ubuntu-desktop-minimal); missing -> shell errors.
#  - gir1.2-dbusmenu-glib-0.4: ubuntu-dock imports gi://Dbusmenu for app
#    quicklists ("Failed to import DBusMenu" otherwise).
echo "installation de GNOME (ubuntu-desktop-minimal + session)"
chr_apt install -y --no-install-recommends \
	ubuntu-desktop-minimal \
	ubuntu-session gdm3 gnome-shell \
	gnome-control-center gnome-terminal gnome-settings-daemon gnome-keyring \
	libpam-gnome-keyring ibus gir1.2-dbusmenu-glib-0.4 \
	nautilus gvfs gvfs-backends gvfs-fuse \
	dbus-user-session rtkit \
	pipewire pipewire-pulse pipewire-audio wireplumber libspa-0.2-bluetooth \
	network-manager \
	xwayland xserver-xorg-core xserver-xorg-input-libinput xserver-xorg-video-modesetting \
	fonts-dejavu-core fonts-liberation2 fonts-noto-core \
	yaru-theme-gtk yaru-theme-icon yaru-theme-sound adwaita-icon-theme \
	librsvg2-common gsettings-desktop-schemas \
	xdg-desktop-portal xdg-desktop-portal-gnome xdg-user-dirs \
	dconf-cli dconf-gsettings-backend \
	gnome-bluetooth-sendto || \
chr_apt install -y --no-install-recommends \
	ubuntu-session gdm3 gnome-shell \
	gnome-control-center gnome-terminal gnome-settings-daemon gnome-keyring \
	libpam-gnome-keyring \
	nautilus gvfs gvfs-backends \
	dbus-user-session rtkit \
	pipewire pipewire-pulse wireplumber libspa-0.2-bluetooth \
	network-manager \
	xwayland xserver-xorg-core xserver-xorg-input-libinput \
	fonts-dejavu-core fonts-liberation2 \
	yaru-theme-gtk yaru-theme-icon adwaita-icon-theme \
	xdg-desktop-portal-gnome dconf-cli

# zram swap (compressed RAM, zstd), no swap on the eMMC. Config from the
# overlay: /etc/systemd/zram-generator.conf (conffile, our copy is kept) and
# /etc/sysctl.d/90-tarkin-zram.conf (swappiness 180, page-cluster 0).
# Kernel: CONFIG_ZRAM=m with the zstd backend.
echo "installation de zram (systemd-zram-generator)"
chr_apt install -y --no-install-recommends systemd-zram-generator

# Firefox from the Mozilla APT repo (native arm64 deb). Ubuntu's own
# firefox / chromium-browser packages are snap shims; snapd in a chroot
# image is fragile, so we do not use them.
echo "installation de Firefox (packages.mozilla.org, deb arm64)"
sudo mkdir -p "$ROOT/etc/apt/keyrings"
sudo curl -fsSL https://packages.mozilla.org/apt/repo-signing-key.gpg \
	-o "$ROOT/etc/apt/keyrings/packages.mozilla.org.asc"
# Store a dearmored keyring if gpg is available; apt also accepts the raw key.
if chr gpg --dearmor -o /etc/apt/keyrings/packages.mozilla.org.gpg \
	/etc/apt/keyrings/packages.mozilla.org.asc 2>/dev/null; then
	MOZ_SIGNEDBY=/etc/apt/keyrings/packages.mozilla.org.gpg
else
	MOZ_SIGNEDBY=/etc/apt/keyrings/packages.mozilla.org.asc
fi
sudo chmod 644 "$ROOT/etc/apt/keyrings/"packages.mozilla.org.*
printf '%s\n' "deb [signed-by=${MOZ_SIGNEDBY}] https://packages.mozilla.org/apt mozilla main" \
	| sudo tee "$ROOT/etc/apt/sources.list.d/mozilla.list" >/dev/null
printf '%s\n' 'Package: *' 'Pin: origin packages.mozilla.org' 'Pin-Priority: 1000' \
	| sudo tee "$ROOT/etc/apt/preferences.d/mozilla" >/dev/null
chr apt-get update -qq
chr_apt install -y --no-install-recommends firefox firefox-l10n-fr

# Google Chrome (native arm64 deb, dl.google.com APT repo, amd64 + arm64):
# Chromium-based second browser alongside Firefox. Ubuntu's
# chromium-browser is a snap shim (see above); Google's repo ships a real
# arm64 .deb. Proprietary, Widevine included; updates via its own repo.
echo "installation de Google Chrome (dl.google.com, deb arm64)"
sudo curl -fsSL https://dl.google.com/linux/linux_signing_key.pub \
	-o "$ROOT/etc/apt/keyrings/google-chrome.asc"
# Store a dearmored keyring if gpg is available; apt also accepts the raw key.
if chr gpg --dearmor -o /etc/apt/keyrings/google-chrome.gpg \
	/etc/apt/keyrings/google-chrome.asc 2>/dev/null; then
	CHROME_SIGNEDBY=/etc/apt/keyrings/google-chrome.gpg
else
	CHROME_SIGNEDBY=/etc/apt/keyrings/google-chrome.asc
fi
sudo chmod 644 "$ROOT/etc/apt/keyrings"/google-chrome.*
printf '%s\n' "deb [arch=arm64 signed-by=${CHROME_SIGNEDBY}] https://dl.google.com/linux/chrome/deb/ stable main" \
	| sudo tee "$ROOT/etc/apt/sources.list.d/google-chrome.list" >/dev/null
printf '%s\n' 'Package: *' 'Pin: origin dl.google.com' 'Pin-Priority: 1000' \
	| sudo tee "$ROOT/etc/apt/preferences.d/google-chrome" >/dev/null
chr apt-get update -qq
chr_apt install -y --no-install-recommends google-chrome-stable

# Hardware video decode for Firefox (docs/HARDWARE.md): VA-API driver for
# the MT8189 V4L2 stateless decoder = megi's libva-v4l2_request at a pinned
# commit + libva-v4l2_request/patches (MM21 untiling, H.264 PicNum, …).
# Built in the chroot against Ubuntu's libva; build deps that were not already
# in the image are purged afterwards. Runtime: libva2/libva-drm2, and
# libavcodec60, which Firefox needs for H.264 at all (VP9 uses its own ffvpx).
# Env (LIBVA_DRIVER_NAME, MOZ_DISABLE_RDD_SANDBOX) comes from the overlay
# /etc/environment.d/90-tarkin-libva.conf and 91-tarkin-firefox-rdd.conf.
LIBVA_REQ_URL=https://xff.cz/git/libva-v4l2_request
LIBVA_REQ_REV=cac6ece0e23ac1f944dd3af266680aff0c3184df
LIBVA_REQ_CACHE=$WORK_BASE/src/libva-v4l2_request
LIBVA_REQ_SRC=/tmp/libva-v4l2_request
echo "libva-v4l2_request $(printf '%.7s' "$LIBVA_REQ_REV") + patches Tarkin"
chr_apt install -y --no-install-recommends libva2 libva-drm2 libavcodec60
if [ ! -d "$LIBVA_REQ_CACHE/.git" ]; then
	mkdir -p "$(dirname "$LIBVA_REQ_CACHE")"
	git clone -q "$LIBVA_REQ_URL" "$LIBVA_REQ_CACHE" || die "clone $LIBVA_REQ_URL"
fi
git -C "$LIBVA_REQ_CACHE" cat-file -e "$LIBVA_REQ_REV^{commit}" 2>/dev/null \
	|| git -C "$LIBVA_REQ_CACHE" fetch -q origin \
	|| die "fetch $LIBVA_REQ_URL"
git -C "$LIBVA_REQ_CACHE" cat-file -e "$LIBVA_REQ_REV^{commit}" \
	|| die "libva-v4l2_request: commit $LIBVA_REQ_REV introuvable"
sudo rm -rf "$ROOT$LIBVA_REQ_SRC"
sudo mkdir -p "$ROOT$LIBVA_REQ_SRC"
git -C "$LIBVA_REQ_CACHE" archive "$LIBVA_REQ_REV" | sudo tar -C "$ROOT$LIBVA_REQ_SRC" -xf -
for p in "$UBU"/libva-v4l2_request/patches/*.patch; do
	sudo patch -d "$ROOT$LIBVA_REQ_SRC" -p1 --forward --quiet < "$p" \
		|| die "libva-v4l2_request: patch $(basename "$p") échoue"
done
LIBVA_BUILD_DEPS="meson ninja-build gcc libc6-dev pkg-config libva-dev libdrm-dev linux-libc-dev"
LIBVA_NEW_DEPS=
for d in $LIBVA_BUILD_DEPS; do
	chr dpkg-query -W -f '${Status}\n' "$d" 2>/dev/null | grep -q 'install ok installed' \
		|| LIBVA_NEW_DEPS="$LIBVA_NEW_DEPS $d"
done
chr_apt install -y --no-install-recommends $LIBVA_BUILD_DEPS
chr /bin/sh -c "set -e; cd $LIBVA_REQ_SRC; meson setup build --prefix=/usr --buildtype=release; ninja -C build; install -m 0644 build/src/v4l2_request_drv_video.so \"\$(pkg-config --variable=driverdir libva)/\""
sudo rm -rf "$ROOT$LIBVA_REQ_SRC"
if [ -n "$LIBVA_NEW_DEPS" ]; then
	chr_apt purge -y $LIBVA_NEW_DEPS
	chr_apt autoremove -y --purge
fi

# DNS: Ubuntu's NetworkManager ships dns=systemd-resolved
# (/usr/lib/NetworkManager/conf.d/10-dns-resolved.conf), but systemd-resolved
# is only a Recommends in noble and --no-install-recommends dropped it: NM then
# wrote "nameserver 127.0.0.53" with nothing listening, and the image kept the
# build host's (Docker) resolv.conf -> no name resolution at all on the device.
# Installed last so the chroot keeps working DNS for the apt steps above.
# Also install AppArmor userspace (kernel now enables CONFIG_SECURITY_APPARMOR=y).
chr_apt install -y --no-install-recommends systemd-resolved iputils-ping apparmor

# Use the standard login screen.
sudo mkdir -p "$ROOT/etc/gdm3"
printf '[daemon]\nAutomaticLoginEnable=False\n' | sudo tee "$ROOT/etc/gdm3/custom.conf" >/dev/null

# Finish any package left unconfigured (should be a no-op with force-confold).
chr dpkg --configure -a

# Drop the first-boot setup wizard (would block GDM autologin).
chr apt-get purge -y gnome-initial-setup oem-config oem-config-gtk 2>/dev/null || true
# Compile the GNOME keyboard dconf database.
chr dconf update || true

# Kernel modules for $MODVER (reuse the already-built kbuild tree).
echo "modules_install $MODVER"
if [ ! -s "$KOUT/modules.order" ]; then
	echo "reconstruction de modules.order depuis les .ko"
	( cd "$KOUT" && find . -name '*.ko' | sed 's|^./||;s/\.ko$/.o/' | LC_ALL=C sort > modules.order )
fi
MAKE_EXTRA="ARCH=arm64"
# shellcheck disable=SC2086
sudo env PATH="$PATH" LD_LIBRARY_PATH="${LD_LIBRARY_PATH:-}" \
	make -C "$KSRC" O="$KOUT" $MAKE_EXTRA \
	INSTALL_MOD_PATH="$ROOT" INSTALL_MOD_STRIP=1 modules_install
sudo rm -f "$ROOT/lib/modules/$MODVER/build" "$ROOT/lib/modules/$MODVER/source" || true
if command -v depmod >/dev/null 2>&1 || [ -x /sbin/depmod ]; then
	DEPMOD=$(command -v depmod 2>/dev/null || echo /sbin/depmod)
	sudo "$DEPMOD" -b "$ROOT" "$MODVER"
else
	chr depmod -a "$MODVER" || true
fi

# Official linux-firmware blobs (MT7925 Wi-Fi+BT + regulatory.db)
sudo mkdir -p "$ROOT/lib/firmware/mediatek/mt7925"
if [ -d "$FW/mediatek/mt7925" ]; then
	sudo cp "$FW/mediatek/mt7925/"*.bin "$ROOT/lib/firmware/mediatek/mt7925/"
	[ -f "$FW/LICENCE.mediatek" ] && sudo cp "$FW/LICENCE.mediatek" "$ROOT/lib/firmware/LICENCE.mediatek"
	sudo rm -f "$ROOT/lib/firmware/regulatory.db" "$ROOT/lib/firmware/regulatory.db.p7s"
	[ -f "$FW/regulatory.db" ] && sudo cp "$FW/regulatory.db" "$ROOT/lib/firmware/regulatory.db"
	[ -f "$FW/regulatory.db.p7s" ] && sudo cp "$FW/regulatory.db.p7s" "$ROOT/lib/firmware/regulatory.db.p7s"
	[ -f "$FW/regulatory.LICENSE" ] && sudo cp "$FW/regulatory.LICENSE" "$ROOT/lib/firmware/regulatory.LICENSE"
else
	die "firmware officiel absent: $FW/mediatek/mt7925"
fi
if [ -f "$SCP_FW" ]; then
	sudo mkdir -p "$ROOT/lib/firmware/mediatek/mt8189"
	if ! chr dpkg-divert --list /lib/firmware/mediatek/mt8189/scp.img | grep -q 'scp\.img\.orig'; then
		sudo rm -f "$ROOT/lib/firmware/mediatek/mt8189/scp.img"
		chr dpkg-divert --local --rename \
			--divert /lib/firmware/mediatek/mt8189/scp.img.orig \
			--add /lib/firmware/mediatek/mt8189/scp.img
	fi
	sudo cp "$SCP_FW" "$ROOT/lib/firmware/mediatek/mt8189/scp.img.orig"
	sudo python3 "$A/tools/scp/patch-scp-hevc.py" "$SCP_FW" "$ROOT/lib/firmware/mediatek/mt8189/scp.img"
	sudo chmod 644 "$ROOT/lib/firmware/mediatek/mt8189/scp.img" "$ROOT/lib/firmware/mediatek/mt8189/scp.img.orig"
	[ -f "$FW/LICENCE.mediatek" ] && sudo cp "$FW/LICENCE.mediatek" "$ROOT/lib/firmware/LICENCE.mediatek"
else
	die "scp.img absent (lancer build/fetch-scp-firmware.sh)"
fi

# Inventory + input tools (same aarch64 binaries as the initramfs)
sudo mkdir -p "$ROOT/usr/local/sbin" "$ROOT/usr/local/bin"
for t in collect-inventory test-input tarkin-find-data tarkin-find-root \
	tarkin-mount-data tarkin-lib.sh tarkin-early-log tarkin-signal-done \
	sanitize.awk EXCLUSIONS.txt evread dtc tarkin-gpt-list tarkin-readfile \
	tarkin-syscollect load-diag-modules; do
	if [ -e "$SRC_INIT/$t" ]; then
		sudo cp "$SRC_INIT/$t" "$ROOT/usr/local/sbin/$t"
		sudo cp "$SRC_INIT/$t" "$ROOT/usr/local/bin/$t"
	fi
done
sudo chmod 755 "$ROOT/usr/local/sbin/"* "$ROOT/usr/local/bin/"* 2>/dev/null || true
sudo chmod 644 "$ROOT/usr/local/sbin/tarkin-lib.sh" "$ROOT/usr/local/sbin/sanitize.awk" "$ROOT/usr/local/sbin/EXCLUSIONS.txt" || true
sudo chmod 644 "$ROOT/usr/local/bin/tarkin-lib.sh" "$ROOT/usr/local/bin/sanitize.awk" "$ROOT/usr/local/bin/EXCLUSIONS.txt" || true
if [ -f "$A/tools/gpu-validate.sh" ]; then
	sudo install -m 755 "$A/tools/gpu-validate.sh" "$ROOT/usr/local/sbin/gpu-validate"
	sudo ln -sfn /usr/local/sbin/gpu-validate "$ROOT/usr/local/bin/gpu-validate"
fi
sudo ln -sfn /usr/local/sbin/tarkin-lib.sh "$ROOT/bin/tarkin-lib.sh"
sudo ln -sfn /usr/local/sbin/sanitize.awk "$ROOT/bin/sanitize.awk"
sudo ln -sfn /usr/local/sbin/EXCLUSIONS.txt "$ROOT/bin/EXCLUSIONS.txt"

# systemd: GNOME/GDM, NetworkManager, audio, ssh, AppArmor. Mask snapd (fragile
# in a prebuilt image). Do NOT statically enable serial-getty@ttyAMA0.service:
# MT8189 has no PL011 ttyAMA0 (that caused a 90s device timeout holding up
# graphical.target on Tarkin), while QEMU gets it dynamically from
# console=ttyAMA0 via systemd-getty-generator.
chr systemctl enable systemd-timesyncd.service || true
chr systemctl enable NetworkManager.service || true
chr systemctl enable bluetooth.service || true
chr systemctl enable tarkin-growroot.service
chr systemctl disable tarkin-inventory.service || true
chr systemctl mask NetworkManager-wait-online.service || true
chr systemctl enable avahi-daemon.service || true
chr systemctl enable serial-getty@ttyS0.service || true
chr systemctl disable serial-getty@ttyAMA0.service 2>/dev/null || true
sudo rm -f "$ROOT/etc/systemd/system/getty.target.wants/serial-getty@ttyAMA0.service"
chr systemctl enable tarkin-alsa-defaults.service || true
chr systemctl disable systemd-networkd.service || true
chr systemctl disable systemd-networkd-wait-online.service || true
chr systemctl disable getty@tty1.service || true
chr systemctl enable gdm.service || chr systemctl enable gdm3.service
chr systemctl set-default graphical.target
# snapd may have been pulled in by ubuntu-desktop-minimal
chr systemctl disable snapd.service snapd.socket snapd.seeded.service \
	snapd.autoimport.service snapd.core-fixup.service \
	snapd.recovery-chooser-trigger.service snapd.system-shutdown.service 2>/dev/null || true
chr systemctl mask snapd.service snapd.socket snapd.seeded.service \
	snapd.autoimport.service snapd.core-fixup.service \
	snapd.recovery-chooser-trigger.service snapd.system-shutdown.service 2>/dev/null || true
sudo rm -f "$ROOT/etc/systemd/system/apparmor.service"
chr systemctl unmask apparmor.service 2>/dev/null || true
chr systemctl enable apparmor.service || true
chr systemctl disable cloud-init.service cloud-init-local.service \
	cloud-config.service cloud-final.service 2>/dev/null || true

remove_policy_rc

# No flashrom / vboot write tools in the image
if chr dpkg-query -W flashrom >/dev/null 2>&1; then
	die "flashrom a été installé — interdit"
fi
if [ -e "$ROOT/usr/sbin/flashrom" ] || [ -e "$ROOT/usr/bin/flashrom" ]; then
	die "binaire flashrom présent — interdit"
fi
for b in futility gsctool crossystem; do
	if [ -e "$ROOT/usr/bin/$b" ] || [ -e "$ROOT/usr/sbin/$b" ]; then
		die "outil firmware $b présent — interdit"
	fi
done

# Unmount the persistent cache first — apt-get clean must not wipe it.
umount_apt_cache
sudo rm -f "$ROOT/etc/apt/apt.conf.d/00tarkin-build-keep-debs"
chr apt-get clean || true
sudo rm -rf "$ROOT/var/cache/apt/archives/"*.deb "$ROOT/tmp/"* || true
# Point resolv.conf at resolved's stub, as on a stock Ubuntu install
# (never ship the build container's resolv.conf).
sudo rm -f "$ROOT/etc/resolv.conf"
sudo ln -s ../run/systemd/resolve/stub-resolv.conf "$ROOT/etc/resolv.conf"

# Sanity
chr test -x /sbin/init
chr test -d "/lib/modules/$MODVER"
chr test -f /lib/firmware/mediatek/mt7925/WIFI_RAM_CODE_MT7925_1_1.bin
chr test -f /lib/firmware/regulatory.db
chr test -f /lib/firmware/mediatek/mt8189/scp.img
chr test -f /lib/firmware/mediatek/mt8189/scp.img.orig
[ "$(sudo sha256sum "$ROOT/lib/firmware/mediatek/mt8189/scp.img" | awk '{print $1}')" = "936aee7c1c8d59479ac087a4ffb0c9ff4dd95f5eb5054070b353551952b93ff5" ] \
	|| die "scp.img SHA-256 inattendu (patch HEVC single-core manquant)"
chr test -x /usr/bin/aplay
chr test -d /usr/share/alsa/ucm2
chr test -f /usr/share/alsa/ucm2/conf.d/mt8189_rt5650/mt8189_rt5650.conf
chr test -f /usr/share/alsa/ucm2/MediaTek/mt8189_rt5650/HiFi.conf
chr test -x /usr/local/sbin/tarkin-alsa-defaults
chr test -x /usr/local/sbin/gpu-validate
chr test -f /usr/share/alsa/tarkin/asound.state
chr test -f /etc/gdm3/custom.conf
chr grep -q 'AutomaticLoginEnable=False' /etc/gdm3/custom.conf

# display-manager enabled
if [ ! -L "$ROOT/etc/systemd/system/display-manager.service" ] && \
   [ ! -f "$ROOT/etc/systemd/system/graphical.target.wants/gdm.service" ] && \
   [ ! -f "$ROOT/etc/systemd/system/graphical.target.wants/gdm3.service" ]; then
	die "gdm n'est pas activé"
fi
chr test -x /usr/bin/gnome-shell
chr test -x /usr/bin/firefox
chr test -x /usr/bin/google-chrome || die "google-chrome absent (navigateur Chromium-based préinstallé)"
chr dpkg-query -W -f '${Status}\n' google-chrome-stable | grep -q 'install ok installed' \
	|| die "google-chrome-stable absent"
# AV1 off by default: no AV1 in the MT8189 decoder firmware (docs/HARDWARE.md),
# so sites fall back to VP9/H.264, which the hardware decodes.
chr grep -q '"media.av1.enabled"' /etc/firefox/policies/policies.json \
	|| die "politique Firefox AV1 absente (/etc/firefox/policies/policies.json)"
# VA-API (libva-v4l2_request) (docs/HARDWARE.md).
chr test -f /usr/lib/aarch64-linux-gnu/dri/v4l2_request_drv_video.so \
	|| die "pilote VA-API v4l2_request absent"
for d in libva2 libva-drm2 libavcodec60 firefox; do
	chr dpkg-query -W -f '${Status}\n' "$d" | grep -q 'install ok installed' \
		|| die "$d absent (décodage vidéo matériel Firefox)"
done
chr grep -q '^LIBVA_DRIVER_NAME=v4l2_request$' /etc/environment.d/90-tarkin-libva.conf \
	|| die "environment.d: LIBVA_DRIVER_NAME absent"
chr dpkg-query -W -f '${Status}\n' systemd-zram-generator | grep -q 'install ok installed' \
	|| die "systemd-zram-generator absent (swap zram)"
chr grep -q '^compression-algorithm = zstd' /etc/systemd/zram-generator.conf \
	|| die "zram-generator.conf sans zstd (overlay écrasé ?)"
chr grep -q '^vm.swappiness = 180' /etc/sysctl.d/90-tarkin-zram.conf \
	|| die "sysctl zram (swappiness) absent"
if chr awk '$1 !~ /^#/ && $3 == "swap"' /etc/fstab | grep -q .; then
	die "swap disque dans fstab (seul zram est prévu)"
fi
chr dpkg-query -W -f '${Status}\n' systemd-resolved | grep -q 'install ok installed' \
	|| die "systemd-resolved absent (NetworkManager est en dns=systemd-resolved)"
[ "$(sudo readlink "$ROOT/etc/resolv.conf")" = ../run/systemd/resolve/stub-resolv.conf ] \
	|| die "/etc/resolv.conf ne pointe pas vers le stub systemd-resolved"
chr systemctl is-enabled systemd-resolved >/dev/null || die "systemd-resolved non activé"
chr dpkg-query -W -f '${Status}\n' apparmor | grep -q 'install ok installed' \
	|| die "apparmor absent"
[ "$(sudo readlink "$ROOT/etc/systemd/system/apparmor.service" 2>/dev/null || true)" != "/dev/null" ] \
	|| die "apparmor.service ne doit plus être masqué"
chr systemctl is-enabled apparmor >/dev/null || die "apparmor.service non activé"
[ ! -e "$ROOT/etc/systemd/system/getty.target.wants/serial-getty@ttyAMA0.service" ] \
	&& [ ! -L "$ROOT/etc/systemd/system/getty.target.wants/serial-getty@ttyAMA0.service" ] \
	|| die "serial-getty@ttyAMA0.service ne doit pas être activé statiquement (timeout 90s)"
chr test -x /usr/bin/ping
# Ubuntu's /etc/environment (PATH line from libpam-modules) must survive.
chr grep -q '^PATH=' /etc/environment || die "/etc/environment sans PATH (écrasé ?)"
# PAM keyring module referenced by /etc/pam.d/gdm-*
chr dpkg-query -W -f '${Status}\n' libpam-gnome-keyring | grep -q 'install ok installed' \
	|| die "libpam-gnome-keyring absent (pam_gnome_keyring.so appelé par gdm)"
chr test -f /usr/lib/aarch64-linux-gnu/security/pam_gnome_keyring.so
chr test -x /usr/bin/ibus-daemon
chr test -f /etc/fstab
chr grep -q 'PARTUUID=7a2c1f10-7a6b-4e1d-9c1e-74a7b1e2a004' /etc/fstab
chr grep -q 'PARTUUID=7a2c1f10-7a6b-4e1d-9c1e-74a7b1e2a003' /etc/fstab
if chr grep -RIn --binary-files=without-match -E '^[[:space:]]*[^#].*mmcblk' \
	/etc/fstab /etc/fstab.d /etc/systemd/system /etc/systemd/network \
	>/tmp/tarkin-mmc-refs 2>/dev/null; then
	if [ -s /tmp/tarkin-mmc-refs ]; then
		cat /tmp/tarkin-mmc-refs >&2
		die "référence mmcblk active (hors commentaire) dans fstab/systemd"
	fi
fi
chr test -f /etc/udev/rules.d/99-tarkin-no-emmc.rules
chr test -x /usr/local/sbin/collect-inventory
chr test -x /usr/local/sbin/tarkin-growroot
chr test -x /usr/bin/nmtui
chr test -x /usr/sbin/avahi-daemon
chr grep -q 'VERSION_CODENAME=noble' /etc/os-release
chr grep -q 'XKBLAYOUT="fr"' /etc/default/keyboard
chr grep -q 'fr_FR.UTF-8' /etc/default/locale
[ ! -e "$ROOT/etc/sudoers.d/zz-selim-dev" ] || die "sudoers dev"
[ ! -e "$ROOT/home/selim" ] || die "compte dev"

chr passwd -S root | grep -q '^root L' || die "root n'est pas verrouillé"
# File modes: nothing world-readable by design may be root-only (old umask 077 bug).
for f in /etc/dconf/db/local /etc/apt/sources.list.d/mozilla.list \
	/etc/apt/preferences.d/mozilla /etc/apt/sources.list.d/google-chrome.sources \
	/etc/apt/preferences.d/google-chrome /etc/environment \
	"/lib/modules/$MODVER/modules.dep" /lib/firmware/mediatek/mt8189/scp.img; do
	m=$(sudo stat -c %a "$ROOT$f")
	[ "$m" = 644 ] || die "mode $m inattendu pour $f (attendu 644)"
done
for d in "/lib/modules/$MODVER" "/lib/modules/$MODVER/kernel" /lib/firmware/mediatek/mt7925; do
	m=$(sudo stat -c %a "$ROOT$d")
	[ "$m" = 755 ] || die "mode $m inattendu pour $d (attendu 755)"
done
bad=$(sudo find "$ROOT/lib/modules/$MODVER" "$ROOT/lib/firmware" "$ROOT/etc/dconf" "$ROOT/etc/apt" \
	\( -type f ! -perm -0004 \) -o \( -type d ! -perm -0005 \) 2>/dev/null | head -5)
[ -z "$bad" ] || die "fichiers non lisibles par tous dans l'image: $bad"
# Default target must be graphical
chr systemctl get-default | grep -q graphical || die "default target n'est pas graphical.target"

umount_chroot
trap - EXIT

{
	echo "suite=$SUITE"
	echo "mirror=$MIRROR"
	echo "components=$COMPONENTS"
	echo "modver=$MODVER"
	echo "browser=firefox (packages.mozilla.org) + google-chrome (dl.google.com) arm64 debs"
	date -u +%Y-%m-%dT%H:%M:%SZ
	sudo cat "$ROOT/etc/os-release"
} | sudo tee "$STAMP" >/dev/null
sudo chmod 644 "$STAMP"
echo "rootfs OK -> $ROOT (stamp $STAMP)"
