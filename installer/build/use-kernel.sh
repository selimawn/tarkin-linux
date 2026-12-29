#!/bin/bash
set -euo pipefail
cd /work/out/kernel-release
sha256sum --check SHA256SUMS
mkdir -p /w/installer/kernel
tar -xJf tarkin-kernel-arm64.tar.xz -C /w/installer/kernel
cmp tarkin-emmc-kernel.bin /w/installer/kernel/kernel.bin
