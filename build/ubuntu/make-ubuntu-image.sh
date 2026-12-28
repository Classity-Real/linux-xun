#!/bin/bash
# Build a Kubuntu (Ubuntu + minimal KDE Plasma) install image for the xun
# tablet, modeled directly on build/make-install-image.sh (the Alpine
# image's orchestrator) and build/image-inner.sh's container pattern.
#
#   SSH_PUBKEY='ssh-ed25519 ...' ./build/ubuntu/make-ubuntu-image.sh \
#       [out/xun-ubuntu.img] [size] [suite]
#
# The rootfs is debootstrapped and configured inside an aarch64 Ubuntu
# container (the host needs Docker and a registered qemu-aarch64 binfmt
# entry, same requirement as the Alpine build), then wrapped in a sparse
# ext4 image labelled tapas_root, same as the Alpine/Debian images. Default
# size is 12 GiB; the backing file is sparse, so only populated filesystem
# blocks consume build storage.
set -eu
cd "$(dirname "$0")"
BASE=$PWD
IMG=${1:-$BASE/out/xun-ubuntu.img}
# Accept an absolute path or one already relative to this script's directory
# (build/ubuntu/); the caller is responsible for the rest.
case "$IMG" in
	/*) ;;
	*) IMG="$BASE/$IMG" ;;
esac
SIZE=${2:-12G}
SUITE=${3:-noble}

: "${SSH_PUBKEY:?set SSH_PUBKEY to the public key that should have access to the tablet}"
mkdir -p "$BASE/ssh" "$BASE/out"
printf '%s\n' "$SSH_PUBKEY" >"$BASE/ssh/xun_key.pub"
ssh-keygen -l -f "$BASE/ssh/xun_key.pub" >/dev/null

if ! docker run --rm --platform linux/arm64 ubuntu:24.04 uname -m 2>/dev/null |
	grep -q aarch64; then
	echo "registering aarch64 binfmt handlers..."
	docker run --rm --privileged multiarch/qemu-user-static --reset -p yes
fi

rm -f "$IMG" "$IMG.sparse"
IMG_REL=${IMG#"$BASE"/}
docker run --rm --platform linux/arm64 --privileged \
	-v "$BASE:/build" \
	-v "$BASE/../firmware:/firmware:ro" \
	-v "$BASE/../ucm2:/ucm2:ro" \
	-v "$BASE/../set-locale.sh:/set-locale.sh:ro" \
	-w /build \
	-e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
	-e DESKTOP="${DESKTOP:-KDE Plasma Desktop}" \
	-e SUITE="$SUITE" \
	-e SKIP_E2FSCK="${SKIP_E2FSCK:-0}" \
	-e IMG="/build/$IMG_REL" -e SIZE="$SIZE" \
	${MIRROR:+-e MIRROR="$MIRROR"} \
	${LOCALE:+-e LOCALE="$LOCALE"} ${TZ_NAME:+-e TZ_NAME="$TZ_NAME"} \
	${KB_LAYOUT:+-e KB_LAYOUT="$KB_LAYOUT"} \
	ubuntu:24.04 /bin/bash /build/image-inner.sh

echo "converting to Android sparse image..."
img2simg "$IMG" "$IMG.sparse"
chown "$(id -u):$(id -g)" "$IMG.sparse"
echo "image: $IMG ($(du -h "$IMG" | cut -f1) on disk, sparse $IMG.sparse $(du -h "$IMG.sparse" | cut -f1))"
