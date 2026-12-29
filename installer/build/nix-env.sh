#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive NIX_REMOTE=local
apt-get update -qq
apt-get install -y --no-install-recommends nix-bin
nix --version
getent group nixbld >/dev/null || groupadd --system nixbld
for n in 1 2 3 4; do
    id "nixbld$n" >/dev/null 2>&1 || useradd -r -M -g nixbld -G nixbld -s /usr/sbin/nologin "nixbld$n"
done
mkdir -p /w/installer
cd /w/installer
tarball=nixexprs.tar.xz
version=nixos-26.05.16309.505a3d0ea1cf
if [ ! -f "$tarball" ]; then
    curl -fsSL --retry 3 "https://releases.nixos.org/nixos/26.05/$version/$tarball" -o "$tarball.partial"
    mv "$tarball.partial" "$tarball"
fi
echo "76af08c6b0c6a996ce7a379ff02faa09a94d35fd3f62f60ba77f28042df330f0  $tarball" | sha256sum -c -
if [ ! -f "nixpkgs/.$version" ]; then
    rm -rf nixpkgs
    mkdir nixpkgs
    tar -xJf "$tarball" -C nixpkgs --strip-components=1
    touch "nixpkgs/.$version"
fi
