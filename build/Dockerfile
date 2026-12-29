# Native aarch64 Debian trixie builder for Tarkin USB images.
# Run privileged (chroot / bind-mounts).
# Debian's vboot-utils ships futility (and depends on flashrom) but not
# cgpt. We build only cgpt from a pinned vboot_reference snapshot, with
# USE_FLASHROM=0 so we don't need libflashrom. flashrom may still be
# present in this *builder* image via the futility package; it is never
# copied into the USB image (verify checks it is absent from the rootfs).
FROM debian:trixie
ENV DEBIAN_FRONTEND=noninteractive LC_ALL=C.UTF-8 LANG=C.UTF-8
# Pinned vboot_reference (cgpt only).
ARG VBOOT_COMMIT=e4b568f951f1cbfb844cc18b95cbcd0d3e54f5f8
RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential bc bison flex libssl-dev libelf-dev libncurses-dev dwarves \
        kmod cpio rsync python3 python3-libfdt libfdt1 pkg-config \
        mmdebstrap debootstrap debian-archive-keyring ca-certificates \
        curl wget xz-utils lz4 zstd openssl \
        vboot-utils u-boot-tools device-tree-compiler \
        e2fsprogs dosfstools mtools gdisk fdisk parted \
        busybox-static \
        sudo fakeroot \
        git patch \
        uuid-dev \
    && rm -rf /var/lib/apt/lists/* \
    && curl -fsSL "https://chromium.googlesource.com/chromiumos/platform/vboot_reference/+archive/${VBOOT_COMMIT}.tar.gz" \
        -o /tmp/vboot.tar.gz \
    && mkdir -p /tmp/vboot \
    && tar -C /tmp/vboot -xzf /tmp/vboot.tar.gz \
    && make -C /tmp/vboot USE_FLASHROM=0 -j"$(nproc)" cgpt \
    && install -m 755 /tmp/vboot/build/cgpt/cgpt /usr/bin/cgpt \
    && rm -rf /tmp/vboot /tmp/vboot.tar.gz
RUN test -x /usr/bin/futility \
    && test -x /usr/bin/cgpt \
    && test -x /usr/bin/mkimage \
    && test -x /usr/bin/fdtoverlay \
    && test -x /usr/sbin/debootstrap
# Ubuntu archive keyring, used to bootstrap noble from ports.ubuntu.com.
# Prefer the Debian package when present; otherwise fetch the Ubuntu all.deb.
RUN apt-get update && { apt-get install -y --no-install-recommends ubuntu-keyring         || apt-get install -y --no-install-recommends ubuntu-archive-keyring; }     || ( curl -fsSL "http://ports.ubuntu.com/ubuntu-ports/pool/main/u/ubuntu-keyring/ubuntu-keyring_2023.11.28.1_all.deb"             -o /tmp/ubuntu-keyring.deb         && dpkg -i /tmp/ubuntu-keyring.deb         && rm -f /tmp/ubuntu-keyring.deb )     && test -s /usr/share/keyrings/ubuntu-archive-keyring.gpg     && rm -rf /var/lib/apt/lists/*

WORKDIR /work
