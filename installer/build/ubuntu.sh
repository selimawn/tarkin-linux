#!/bin/bash
set -euo pipefail
cd /work
export TARKIN_WORK=/w/installer
export TARKIN_ROOTFS=$TARKIN_WORK/ubuntu TARKIN_ROOTFS_STAMP=$TARKIN_WORK/ubuntu.stamp
export TARKIN_KSRC=/w/src/linux-$KERNEL_TREE TARKIN_KOUT=/w/kbuild-$KERNEL_TREE
export TARKIN_APT_CACHE=/w/apt-cache-ubuntu-noble FORCE_ROOTFS=1
mkdir -p "$TARKIN_WORK/src"
exec ./installer/distros/ubuntu/build_rootfs.sh
