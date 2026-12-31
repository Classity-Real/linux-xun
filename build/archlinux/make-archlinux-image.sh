#!/bin/sh
# Build an Arch Linux ARM install image for the xun tablet. Separate from,
# and leaves untouched, the Alpine and Debian paths.
#
#   ./build/archlinux/make-archlinux-image.sh
#
# Variables: DESKTOP ("KDE Plasma Desktop", the only one so far), SIZE
# (64G), MIRROR, LOCALE, TZ_NAME, KB_LAYOUT.
#
# Needs Docker; registers qemu-aarch64 binfmt if the host is not arm64.
# Unlike build/debian (which debootstraps inside an official arm64
# `debian:$SUITE` container), there is no official Arch Linux ARM container
# image, so image-inner.sh extracts the upstream ArchLinuxARM aarch64
# tarball itself; the outer container here only needs tar/curl/e2fsprogs,
# so a small arm64 Debian image is used to provide them.
set -eu
BUILD=$(cd "$(dirname "$0")/.." && pwd)
OUT=$BUILD/out
mkdir -p "$OUT"

if ! docker run --rm --platform linux/arm64 debian:trixie-slim uname -m 2>/dev/null |
	grep -q aarch64; then
	echo "registering aarch64 binfmt handlers..."
	docker run --rm --privileged multiarch/qemu-user-static --reset -p yes
fi

# build/ is mounted read-only; only build/out is written.
docker run --rm --privileged --platform linux/arm64 \
	-v "$BUILD:/src:ro" -v "$OUT:/out" \
	-e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
	-e DESKTOP="${DESKTOP:-KDE Plasma Desktop}" -e SIZE="${SIZE:-64G}" \
	${MIRROR:+-e MIRROR="$MIRROR"} ${LOCALE:+-e LOCALE="$LOCALE"} \
	${TZ_NAME:+-e TZ_NAME="$TZ_NAME"} ${KB_LAYOUT:+-e KB_LAYOUT="$KB_LAYOUT"} \
	debian:trixie-slim bash /src/archlinux/image-inner.sh
