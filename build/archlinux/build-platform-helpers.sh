#!/bin/sh
# Builds qrtr, rmtfs, tqftpserv and qbootctl from source inside the arm64
# chroot (no official Arch Linux ARM package exists for any of these --
# see build/archlinux/README.md). All four are from the linux-msm GitHub
# org (the same upstream Debian packages this port's other images use):
#
#   https://github.com/linux-msm/qrtr        (libqrtr -- rmtfs/tqftpserv need it)
#   https://github.com/linux-msm/rmtfs       (Qualcomm Remote Filesystem Service)
#   https://github.com/linux-msm/tqftpserv   (serves modem/WLAN firmware over QRTR)
#   https://github.com/linux-msm/qbootctl    (A/B slot bootctl over UFS/eMMC)
#
# The in-kernel net/qrtr nameservice (not a separate qrtr-ns daemon -- there
# isn't one upstream) is what actually routes QRTR; this script only needs
# to provide libqrtr for rmtfs/tqftpserv to link against.
#
# Run inside the chroot (called by image-inner.sh via `run sh ...`).
set -eu
work=/var/tmp/platform-helpers
mkdir -p "$work" && cd "$work"

pacman -S --noconfirm --needed base-devel meson ninja git xz zstd

clone() { # clone <repo> <preferred-tag-or-branch>
	git clone --depth 1 --branch "$2" "https://github.com/linux-msm/$1" "$1" 2>/dev/null && return
	rm -rf "$1"
	git clone --depth 1 "https://github.com/linux-msm/$1" "$1"
}

# qrtr -- libqrtr, qrtr-cfg, qrtr-lookup (the nameservice itself is in the
# kernel, net/qrtr/ns.c, not a separate daemon here)
clone qrtr v1.2
cd qrtr
meson setup build --prefix=/usr --buildtype=release
ninja -C build
ninja -C build install
cd "$work"

# rmtfs -- plain Makefile, not meson. Needs libqrtr (just built), libudev
# (part of systemd-libs, already installed) and pthread (glibc).
clone rmtfs master
cd rmtfs
make prefix=/usr
make prefix=/usr DESTDIR=/ install
cd "$work"

# tqftpserv -- serves wlanmdsp.mbn (and the rest of the modem/WLAN firmware
# split) over QRTR; this is the piece ath10k_snoc on WCN3990 actually
# depends on. xz/zstd let it decompress compressed firmware splits if a
# future firmware update needs that (this device's current firmware
# doesn't).
clone tqftpserv v1.1.1
cd tqftpserv
meson setup build --prefix=/usr --buildtype=release
ninja -C build
ninja -C build install
cd "$work"

# qbootctl -- A/B slot bootctl over the UFS/eMMC boot_control HAL
# equivalent; no external library dependencies, only linux/bsg.h (from
# linux-api-headers, already present).
clone qbootctl master
cd qbootctl
meson setup build --prefix=/usr --buildtype=release
ninja -C build
ninja -C build install
cd "$work"

ldconfig 2>/dev/null || true
cd / && rm -rf "$work"
# Leave base-devel (gcc, make, etc.) in place -- removing a whole group
# post-hoc risks pacman refusing over some other package depending on a
# member of it. Only the two packages pulled in solely for this build.
pacman -Rns --noconfirm meson ninja 2>/dev/null || true
