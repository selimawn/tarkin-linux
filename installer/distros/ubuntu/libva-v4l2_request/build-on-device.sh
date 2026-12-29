#!/bin/bash
# Build megi's libva-v4l2_request with the Tarkin patches and install it.
#   build-on-device.sh SRC_DIR   (SRC_DIR: libva-v4l2_request at cac6ece)
# Needs: meson ninja-build gcc pkg-config libva-dev libdrm-dev libgbm-dev
#        linux-libc-dev (>= 6.x headers with the stateless codec controls).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
src=${1:?usage: $0 SRC_DIR}
cd "$src"
for p in "$here"/patches/*.patch; do
	if git apply --check "$p" 2>/dev/null; then git apply "$p"
	else git apply --reverse --check "$p" >/dev/null 2>&1 || { echo "patch fails: $p" >&2; exit 1; }
	fi
done
[ -d build ] || meson setup build --buildtype=release
ninja -C build
dri=/usr/lib/$(gcc -print-multiarch)/dri
sudo install -m 0644 build/src/v4l2_request_drv_video.so "$dri/v4l2_request_drv_video.so"
sudo install -D -m 0644 "$here/90-tarkin-libva.conf" /etc/environment.d/90-tarkin-libva.conf
LIBVA_DRIVER_NAME=v4l2_request vainfo --display drm --device /dev/dri/renderD129 | grep VAProfile
