#!/bin/bash
# Keep each CI build on its own native ARM64 runner and staging directory.
set -euo pipefail
cd "$(dirname "$0")/.."
state="${RUNNER_TEMP:?}/tarkin"
mkdir -p "$state"
if ! docker image inspect tarkin-ci >/dev/null 2>&1; then
    docker build --pull -t tarkin-ci build
fi
docker run --rm --privileged --tmpfs /work/.secrets:ro \
    -v "$PWD:/work" -v "$state:/w" -v "$state/nix:/nix" \
    -e JOBS=4 -e KERNEL_TREE=installer-6.6.147 -e TARKIN_GITHUB_REPO="${GITHUB_REPOSITORY:?}" \
    -e TARKIN_RELEASE_TAG -e TARKIN_CI_PACK=1 -e TARKIN_COMPRESS_USB=0 \
    tarkin-ci bash -ec 'cd /work; test "$(uname -m)" = aarch64; exec bash -ec "$1"' ci "${1:?}"
