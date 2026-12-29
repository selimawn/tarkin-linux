#!/bin/bash
# Install the exact modules and firmware supplied by the kernel build.
set -euo pipefail
root=${1:?}
bundle=/w/installer/kernel
release=$(cat "$bundle/kernel-release.txt")
test -s "$bundle/modules/lib/modules/$release/modules.dep"
mkdir -p "$root/lib/modules" "$root/lib/firmware"
cp -a "$bundle/modules/lib/modules/$release" "$root/lib/modules/"
cp -a --remove-destination "$bundle/firmware/." "$root/lib/firmware/"
