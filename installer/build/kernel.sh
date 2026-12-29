#!/bin/bash
set -euo pipefail
cd /work
export TARKIN_WORK=/w TARKIN_OUT_NAME="${KERNEL_TREE:?}"
REPO=/work
. build/lib.sh
# Reuse matching patched source trees. Never combine out/ binaries and another kbuild.
./build/fetch-kernel.sh
./build/fetch-scp-firmware.sh
./build/build-kernel.sh
./build/pack-initramfs.sh
