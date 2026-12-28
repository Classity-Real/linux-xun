#!/bin/bash
# Build the Kubuntu (Ubuntu + KDE Plasma) rootfs for xun. Runs as root inside
# an arm64 Ubuntu container (build/ubuntu/make-ubuntu-image.sh starts it via
# --platform linux/arm64, so binfmt makes every binary in here -- debootstrap,
# dpkg maintainer scripts, apt -- a native aarch64 execution, the same trick
# build/install-image-inner.sh uses for the Alpine image).
#
# This does NOT touch the Android boot chain, the v4 boot shim, the kernel or
# the initramfs: it only produces the userspace that goes on the "Linux" GPT
# partition, exactly like the existing Alpine/Debian rootfs builds. The
# initramfs selects root by GPT PARTLABEL=Linux (build/build-xun.sh), not by
# filesystem label, but the ext4 label is still set to "tapas_root" to match
# that existing convention in fstab.
set -euo pipefail

BASE=${BASE:-/build}
ROOT=$BASE/rootfs-install/rootfs
WORK=$BASE/rootfs-install
HOST_UID=${HOST_UID:-1000}
HOST_GID=${HOST_GID:-1000}
SUITE=${SUITE:-noble}
MIRROR=${MIRROR:-http://ports.ubuntu.com/ubuntu-ports}

export DEBIAN_FRONTEND=noninteractive

apt-get update
apt-get install -y --no-install-recommends \
	debootstrap gnupg ca-certificates e2fsprogs
update-ca-certificates

rm -rf "$ROOT"
mkdir -p "$ROOT" "$WORK"

# variant=minbase keeps this to a real base, not Ubuntu's cloud/server seed;
# component selection (main + universe) happens via the sources.list written
# below, matching the Alpine image's "minimal package installation" goal.
debootstrap --arch=arm64 --variant=minbase "$SUITE" "$ROOT" "$MIRROR"

cat >"$ROOT/etc/apt/sources.list" <<EOF
deb $MIRROR $SUITE main universe
deb $MIRROR $SUITE-updates main universe
deb $MIRROR $SUITE-security main universe
EOF

# Prevent Debian/Ubuntu package postinst scripts from starting daemons
# inside the chroot (there is no running init here to supervise them, and a
# stray foreground sshd/NetworkManager would wedge the build).
cat >"$ROOT/usr/sbin/policy-rc.d" <<'EOF'
#!/bin/sh
exit 101
EOF
chmod 755 "$ROOT/usr/sbin/policy-rc.d"

mount --bind /dev "$ROOT/dev"
mount --bind /dev/pts "$ROOT/dev/pts"
mount -t proc proc "$ROOT/proc"
mount -t sysfs sysfs "$ROOT/sys"
cleanup() {
	umount -l "$ROOT/dev/pts" 2>/dev/null || true
	umount -l "$ROOT/dev" 2>/dev/null || true
	umount -l "$ROOT/proc" 2>/dev/null || true
	umount -l "$ROOT/sys" 2>/dev/null || true
}
trap cleanup EXIT

chroot "$ROOT" apt-get update
chroot "$ROOT" apt-get install -y --no-install-recommends systemd-sysv locales

# --- package manifest ------------------------------------------------------
DESKTOP=${DESKTOP:-KDE Plasma Desktop}
if [ "$DESKTOP" != "KDE Plasma Desktop" ]; then
	echo "Unsupported desktop selection: $DESKTOP (this pipeline only builds KDE Plasma)" >&2
	exit 1
fi
PKGS=$( { sed -e 's/#.*//' -e 's/[[:space:]]*$//' "$BASE/packages/base.txt"
	sed -e 's/#.*//' -e 's/[[:space:]]*$//' "$BASE/packages/kde.txt"; } |
	grep -v '^$' | sort -u | tr '\n' ' ')
# shellcheck disable=SC2086
chroot "$ROOT" apt-get install -y --no-install-recommends $PKGS
chroot "$ROOT" apt-get clean
rm -f "$ROOT/usr/sbin/policy-rc.d"

dpkg --root="$ROOT" -l >"$BASE/out/xun-ubuntu-$SUITE-kde.packages.txt" 2>/dev/null ||
	chroot "$ROOT" dpkg -l >"$BASE/out/xun-ubuntu-$SUITE-kde.packages.txt"

# --- device overlay --------------------------------------------------------
cp -a "$BASE/overlay/." "$ROOT/"

mkdir -p "$ROOT/usr/share/alsa/ucm2"
cp -a "$BASE/../ucm2/." "$ROOT/usr/share/alsa/ucm2/" 2>/dev/null || true

mkdir -p "$ROOT/lib/firmware"
cp -a "$BASE/../firmware/." "$ROOT/lib/firmware/"
chown -R root:root "$ROOT/lib/firmware"

# --- system configuration --------------------------------------------------
echo xun >"$ROOT/etc/hostname"
cat >"$ROOT/etc/hosts" <<'HOSTS'
127.0.0.1 localhost xun
::1 localhost
HOSTS
cat >"$ROOT/etc/fstab" <<'FSTAB'
LABEL=tapas_root / ext4 defaults,noatime 0 1
FSTAB

sh "$BASE/../set-locale.sh" "$ROOT" "${LOCALE:-en_US.UTF-8}" \
	"${TZ_NAME:-America/Sao_Paulo}" "${KB_LAYOUT:-us}"
chroot "$ROOT" locale-gen "${LOCALE:-en_US.UTF-8}"

# --- accounts ---------------------------------------------------------------
HASH=$(openssl passwd -6 xun 2>/dev/null || chroot "$ROOT" openssl passwd -6 xun)
chroot "$ROOT" useradd -m -s /bin/bash -G sudo,audio,video,input,plugdev,netdev xun 2>/dev/null || true
chroot "$ROOT" usermod -p "$HASH" xun
chroot "$ROOT" usermod -p "$HASH" root

mkdir -p "$ROOT/etc/sudoers.d"
cat >"$ROOT/etc/sudoers.d/wheel" <<'SUDOERS'
%sudo ALL=(ALL) NOPASSWD: ALL
SUDOERS
chmod 440 "$ROOT/etc/sudoers.d/wheel"

# --- SSH access -------------------------------------------------------------
install -d -m 700 "$ROOT/root/.ssh"
install -m 600 "$BASE/ssh/xun_key.pub" "$ROOT/root/.ssh/authorized_keys"
install -d -m 700 -o 1000 -g 1000 "$ROOT/home/xun/.ssh"
install -m 600 -o 1000 -g 1000 "$BASE/ssh/xun_key.pub" \
	"$ROOT/home/xun/.ssh/authorized_keys"
SSHD=$ROOT/etc/ssh/sshd_config
sed -i 's/^#*PermitRootLogin.*/PermitRootLogin prohibit-password/' "$SSHD"
sed -i 's/^#*PubkeyAuthentication.*/PubkeyAuthentication yes/' "$SSHD"
sed -i 's/^#*PasswordAuthentication.*/PasswordAuthentication yes/' "$SSHD"
grep -q '^PermitRootLogin' "$SSHD" || echo 'PermitRootLogin prohibit-password' >>"$SSHD"
grep -q '^PubkeyAuthentication' "$SSHD" || echo 'PubkeyAuthentication yes' >>"$SSHD"
grep -q '^PasswordAuthentication' "$SSHD" || echo 'PasswordAuthentication yes' >>"$SSHD"

# --- services ----------------------------------------------------------------
# NetworkManager persistence, as named in the handoff.
chroot "$ROOT" systemctl enable NetworkManager.service
chroot "$ROOT" systemctl enable bluetooth.service 2>/dev/null || true
chroot "$ROOT" systemctl enable chrony.service 2>/dev/null || true
chroot "$ROOT" systemctl enable ssh.service
chroot "$ROOT" systemctl enable sddm.service
chroot "$ROOT" systemctl enable xun-boot-success.service
chroot "$ROOT" systemctl enable xun-gpu-perf.service
chroot "$ROOT" systemctl enable xun-stability.service
chroot "$ROOT" systemctl enable xun-audio-ucm.service
chroot "$ROOT" systemctl set-default graphical.target

chown -R 1000:1000 "$ROOT/home/xun"
chmod 700 "$ROOT/root"
chmod 640 "$ROOT/etc/shadow" "$ROOT/etc/gshadow"
chmod 755 "$ROOT"/usr/local/bin/xun-* 2>/dev/null || true

chroot "$ROOT" update-ca-certificates || true
chroot "$ROOT" systemd-firstboot --locale="${LOCALE:-en_US.UTF-8}" --keymap="${KB_LAYOUT:-us}" --timezone="${TZ_NAME:-America/Sao_Paulo}" 2>/dev/null || true

cleanup
trap - EXIT

# --- image -------------------------------------------------------------------
# Same ext4 feature workaround as the Alpine image and for the same reason:
# this kernel's base.config has no CONFIG_CRYPTO_CRC32C, so mke2fs's default
# metadata_csum/64bit feature set produces a filesystem the kernel can't
# verify its own journal/superblock checksums on ("no valid journal
# superblock found"). Disabling lazy init too so the image is fully written
# at build time rather than relying on a background kernel thread this jbd2
# doesn't run.
if [ -n "${IMG:-}" ]; then
	rm -f "$IMG"
	truncate -s "${SIZE:-12G}" "$IMG"
	mke2fs -q -t ext4 -L tapas_root -m 0 \
		-E root_owner=0:0,lazy_itable_init=0,lazy_journal_init=0 \
		-O ^metadata_csum,^64bit \
		-d "$ROOT" -F "$IMG"
	if [ "${SKIP_E2FSCK:-0}" = "1" ]; then
		echo "skipping build-time e2fsck (SKIP_E2FSCK=1)" >&2
	else
		e2fsck -fn "$IMG" || {
			echo "mke2fs just produced a filesystem that fails e2fsck -- the image build itself is broken, not a later download/flash step" >&2
			exit 1
		}
	fi
	chown "$HOST_UID:$HOST_GID" "$IMG"
fi

chown -R "$HOST_UID:$HOST_GID" "$ROOT" "$WORK"
echo "desktop: $DESKTOP"
echo "suite: $SUITE"
echo "rootfs: $(du -sh "$ROOT" | cut -f1)"
