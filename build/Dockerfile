# Native aarch64 Debian trixie builder for Tarkin USB images.
# Run privileged (chroot / bind-mounts).
# Use Debian's cgpt and futility packages on all ARM64 runners.
FROM debian:trixie
ENV DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8 LANG=C.UTF-8
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential bc bison flex libssl-dev libelf-dev libncurses-dev dwarves \
        kmod cpio rsync python3 python3-libfdt libfdt1 pkg-config \
        mmdebstrap debootstrap debian-archive-keyring ca-certificates \
        curl wget xz-utils lz4 zstd openssl \
        cgpt vboot-utils u-boot-tools device-tree-compiler \
        e2fsprogs dosfstools mtools gdisk fdisk parted \
        busybox-static \
        sudo fakeroot \
        git patch \
        uuid-dev \
    && rm -rf /var/lib/apt/lists/*
RUN test -x /usr/bin/futility \
    && test -x /usr/bin/cgpt \
    && test -x /usr/bin/mkimage \
    && test -x /usr/bin/fdtoverlay \
    && test -x /usr/sbin/debootstrap
# Ubuntu archive keyring, used to bootstrap noble from ports.ubuntu.com.
# Prefer the Debian package when present; otherwise fetch the Ubuntu all.deb.
RUN apt-get update && { apt-get install -y --no-install-recommends ubuntu-keyring         || apt-get install -y --no-install-recommends ubuntu-archive-keyring; }     || ( curl -fsSL "http://ports.ubuntu.com/ubuntu-ports/pool/main/u/ubuntu-keyring/ubuntu-keyring_2023.11.28.1_all.deb"             -o /tmp/ubuntu-keyring.deb         && dpkg -i /tmp/ubuntu-keyring.deb         && rm -f /tmp/ubuntu-keyring.deb )     && test -s /usr/share/keyrings/ubuntu-archive-keyring.gpg     && rm -rf /var/lib/apt/lists/*

WORKDIR /work
