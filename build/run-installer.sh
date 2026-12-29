#!/bin/bash
# Build the standalone Tarkin installer. No device passthrough from macOS.
set -euo pipefail
cd "$(dirname "$0")/.."
docker_cmd=(docker --context "${DOCKER_CONTEXT:-colima-tarkin}")
image=${TARKIN_BUILDER_IMAGE:-tarkin-builder:trixie}
if ! "${docker_cmd[@]}" image inspect "$image" >/dev/null 2>&1; then
    "${docker_cmd[@]}" build -t "$image" build
fi
dns=()
if [ -n "${TARKIN_DOCKER_DNS:-}" ]; then dns=(--dns "$TARKIN_DOCKER_DNS"); fi
export TARKIN_GITHUB_REPO=${TARKIN_GITHUB_REPO:-selimawn/tarkin-linux}
mkdir -p out/installer
"${docker_cmd[@]}" run --rm --privileged --name tarkin-build-installer "${dns[@]}" \
    -v "$PWD:/work" --tmpfs /work/.secrets:ro \
    -v tarkin-work:/w -v tarkin-installer-nix:/nix \
    -e TARKIN_GITHUB_REPO -e TARKIN_RELEASE_TAG -e TARKIN_COMPRESS_USB -e KERNEL_TREE=installer-6.6.156 -e JOBS="${JOBS:-6}" \
    "$image" bash -ec '
        cd /work
        test "$(uname -m)" = aarch64
        bash installer/build/kernel.sh
        bash build/export-kernel.sh
        bash installer/build/use-kernel.sh
        for stage in base ubuntu nix-env nixos payloads recovery pack verify; do
            echo "=== $stage ==="
            bash "installer/build/$stage.sh"
        done
    ' 2>&1 | tee out/installer/build.log
