#!/bin/bash
# Linux ARM64 builder only. Clean, non-personalised Debian base for USB and server.
set -euo pipefail
cd /work
W=/w/installer
mkdir -p "$W"
test ! -e "$W/base" || exit 0
TMP=$(mktemp -d "$W/base.XXXXXXXX")
trap 'rm -rf "$TMP"' EXIT
mmdebstrap --arch=arm64 --variant=minbase --include=systemd-sysv,systemd-timesyncd,udev,kmod,dbus,libpam-systemd,network-manager,wpasupplicant,wireless-regdb,iw,ca-certificates,iproute2,iputils-ping,console-setup,keyboard-configuration,kbd,locales,sudo,nano,bash,python3,dialog,e2fsprogs,fdisk,gdisk,util-linux,dosfstools,zstd,openssl,less,parted,libuuid1,libssl3t64,libfdt1,alsa-utils,alsa-ucm-conf,libnss-myhostname \
    trixie "$TMP" 'deb https://deb.debian.org/debian trixie main' 'deb https://deb.debian.org/debian-security trixie-security main'
mv "$TMP" "$W/base"
