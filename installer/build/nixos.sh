#!/bin/bash
set -euo pipefail
export NIX_PATH=nixpkgs=/w/installer/nixpkgs NIX_REMOTE=local
cd /w/installer
nix-build '<nixpkgs/nixos>' -A system -I nixos-config=/work/installer/distros/nixos/configuration.nix \
    --option sandbox false --option max-jobs 3 --out-link system
# Copy only the system closure. Nix already checked signatures when fetching dependencies.
root=/w/installer/nixos
rm -rf "$root"
mkdir -p "$root"/{dev,proc,sys,run,root,home,tmp,etc/nixos,opt/tarkin,boot,var,lib}
chmod 1777 "$root/tmp"
chmod 700 "$root/root"
system=$(readlink -f system)
nix --extra-experimental-features nix-command copy --no-check-sigs --to "$root" "$system"
mkdir -p "$root/nix/var/nix/profiles"
ln -s "$system" "$root/nix/var/nix/profiles/system-1-link"
ln -s system-1-link "$root/nix/var/nix/profiles/system"
touch "$root/etc/NIXOS"
cp /work/installer/distros/nixos/configuration.nix "$root/etc/nixos/"
install -m 755 /usr/bin/cgpt "$root/opt/tarkin/cgpt"
test -x "$root$system/init"
( chroot "$root" "$system/sw/bin/cgpt" show -h 2>&1 || true ) | grep "Usage: cgpt"
