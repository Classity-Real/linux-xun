#!/bin/bash
# Build an Arch Linux ARM root filesystem image for the Redmi Pad SE (xun).
# Runs as root in a privileged arm64 container started by
# make-archlinux-image.sh. /src is build/ (read-only), /out receives the
# image. Structurally mirrors build/debian/image-inner.sh; the difference
# is the rootfs seed (the official ArchLinuxARM tarball instead of
# debootstrap) and the package manager (pacman instead of apt).
set -euo pipefail

SRC=${SRC:-/src}
OUT=${OUT:-/out}
R=${ROOTFS:-/rootfs}
D=$SRC/archlinux
DESKTOP=${DESKTOP:-KDE Plasma Desktop}
SIZE=${SIZE:-64G}
MIRROR=${MIRROR:-http://os.archlinuxarm.org}
TARBALL_URL=${TARBALL_URL:-$MIRROR/os/ArchLinuxARM-aarch64-latest.tar.gz}

case "$DESKTOP" in
"KDE Plasma Desktop") list=kde slug=kde ;;
"GNOME Desktop") list=gnome slug=gnome ;;
*) echo "Unsupported desktop selection: $DESKTOP (only KDE Plasma Desktop and GNOME Desktop are ported so far)" >&2; exit 1 ;;
esac
IMG=$OUT/xun-archlinux-$slug.img

apt-get update -qq
apt-get install -y -qq --no-install-recommends curl ca-certificates e2fsprogs \
	android-sdk-libsparse-utils >/dev/null

# --- rootfs seed -------------------------------------------------------------
# No official Arch Linux ARM aarch64 container image exists (Docker Hub's
# archlinux/archlinux is x86_64-only), so there is nothing to debootstrap
# from. Instead, extract the upstream tarball directly: it already contains
# a working aarch64 pacman and a minimal base system, which the chroot/run()
# helper below then builds on, the same way debootstrap's minbase seed does
# for the Debian image.
rm -rf "$R"
mkdir -p "$R"
tarball=/var/tmp/archlinuxarm.tar.gz
curl -fL --retry 3 -o "$tarball" "$TARBALL_URL"
tar --numeric-owner -xpzf "$tarball" -C "$R"
rm -f "$tarball"

# The ArchLinuxARM tarball ships /etc/resolv.conf as a (dangling, since
# systemd-resolved isn't running here) symlink; cp refuses to write through
# that, so remove it first instead of following it.
rm -f "$R/etc/resolv.conf"
cp /etc/resolv.conf "$R/etc/resolv.conf"
mount -t proc proc "$R/proc"
mount --rbind /sys "$R/sys"; mount --make-rslave "$R/sys"
mount --rbind /dev "$R/dev"; mount --make-rslave "$R/dev"
cleanup() { umount -R "$R/proc" "$R/sys" "$R/dev" 2>/dev/null || true; }
trap cleanup EXIT

run() { chroot "$R" /usr/bin/env PATH=/usr/sbin:/usr/bin:/sbin:/bin "$@"; }

# pacman 7's download sandboxing needs Landlock, which this
# privileged-but-emulated (qemu-user-static) chroot doesn't have ("switching
# to sandbox user 'alpm' failed!"); turn it off for this build only.
if ! grep -q '^DisableSandbox' "$R/etc/pacman.conf"; then
	sed -i '/^\[options\]/a DisableSandbox' "$R/etc/pacman.conf"
fi
# CheckSpace's statvfs() on the cache dir also doesn't work under
# qemu-user-static ("could not determine cachedir mount point", then a
# false "not enough free disk space"); turn that check off too.
sed -i '/^CheckSpace/d' "$R/etc/pacman.conf"
mkdir -p "$R/var/cache/pacman/pkg"

# Man pages, info pages and most packaged docs are pure size on a tablet
# nobody is reading `man` on locally -- ssh in and `man` still works from
# any other machine. NoExtract skips extracting these files at install
# time (safe: nothing depends on them being present), rather than trying to
# delete them afterward package by package. Must go under [options], like
# DisableSandbox above -- not appended at EOF, which would land it under
# whichever repo section happens to be last and be silently ignored.
sed -i '/^\[options\]/a NoExtract = usr/share/man/* usr/share/doc/* usr/share/info/*' \
	"$R/etc/pacman.conf"

# pacman's package signature keyring has to be initialized before anything
# can be installed; the tarball ships pacman-key but not a populated keyring.
run pacman-key --init
run pacman-key --populate archlinuxarm
run pacman -Syu --noconfirm

pkgs=$(cat "$D/packages/base.txt" "$D/packages/$list.txt" |
	sed -e 's/#.*//' -e 's/[[:space:]]*$//' | grep -v '^$' | sort -u | tr '\n' ' ')
# shellcheck disable=SC2086
run pacman -S --noconfirm --needed $pkgs

# SENSORS is not wired up yet: hexagonrpcd (the patched ADSP sensor daemon
# built from source for Debian/Alpine) has no Arch Linux ARM package and
# porting its build to pacman/makepkg is a separate, disclosed follow-up --
# see build/archlinux/README.md. Sensors stay off on this image for now.

# qrtr/rmtfs/tqftpserv/qbootctl also have no Arch Linux ARM package, but
# unlike hexagonrpcd they're small, dependency-light and genuinely needed
# for Wi-Fi/modem bring-up (ath10k_snoc gets its WLAN firmware from the
# modem DSP, served over QRTR by tqftpserv -- see the &remoteproc_mpss
# comment in build/kernel-dts/sm6225-xiaomi-xun.dts), so build them from
# their real upstream source (github.com/linux-msm/*, the same projects
# Debian packages these from) rather than deferring them.
cp "$D/build-platform-helpers.sh" "$R/var/tmp/"
run sh /var/tmp/build-platform-helpers.sh
rm -f "$R/var/tmp/build-platform-helpers.sh"

# --- files shared with the Alpine/Debian builds (single source of truth) ---
dev=$SRC/device
put() { # put <mode> <path below device/> [destination]
	install -D -m "$1" "$dev/$2" "$R/${3:-$2}"
}
put 644 etc/NetworkManager/conf.d/99-wifi-mac.conf
put 644 etc/NetworkManager/conf.d/90-xun-wifi-powersave.conf
put 755 etc/NetworkManager/dispatcher.d/90-time-sync
put 644 etc/bluetooth/main.conf
put 644 etc/dnsmasq-xun.conf
put 644 etc/sysctl.conf etc/sysctl.d/90-xun.conf
put 644 etc/udev/rules.d/81-libssc-xiaomi-xun.rules
put 755 usr/local/bin/xun-usb-mode
put 755 usr/local/bin/time-sync
put 755 usr/local/bin/ft8203-cal
for s in 15-stability 20-gpu-perf 45-audio 75-usb-dpdm 80-usb-reconnect; do
	put 755 "etc/local.d/$s.start" "usr/local/lib/xun/$s.start"
done
# systemd runs sleep hooks from here, not from /usr/libexec/elogind
put 755 usr/libexec/elogind/system-sleep/50-usb-gadget.sh usr/lib/systemd/system-sleep/50-usb-gadget.sh

# Arch-only overlay (systemd units, pacman hooks, etc -- analogous to
# build/debian/overlay). /sbin, /bin and /lib are already symlinks into /usr
# in the ArchLinuxARM tarball, so nothing may be copied as a directory over
# them.
if [ -d "$D/overlay" ]; then
	[ ! -d "$D/overlay/etc" ] || cp -r --no-preserve=ownership "$D/overlay/etc/." "$R/etc/"
	[ ! -d "$D/overlay/usr" ] || cp -r --no-preserve=ownership "$D/overlay/usr/." "$R/usr/"
fi
# No sensor unit shipped yet (see the SENSORS note above), so nothing to
# strip out for a sensor-disabled build, unlike the Debian image.
chmod 755 "$R"/usr/local/bin/xun-start-session "$R"/usr/local/bin/lpunpack \
	"$R"/usr/local/lib/xun/* 2>/dev/null || true
chmod 440 "$R/etc/sudoers.d/xun" 2>/dev/null || true
mkdir -p "$R/etc/xun"
printf '%s\n' "$DESKTOP" >"$R/etc/xun/desktop"

mkdir -p "$R/usr/share/alsa/ucm2" "$R/usr/lib/firmware"
cp -r --no-preserve=ownership "$SRC/ucm2/." "$R/usr/share/alsa/ucm2/"
# after pacman, so the port's firmware wins over the packaged files
cp -r --no-preserve=ownership "$SRC/firmware/." "$R/usr/lib/firmware/"

# --- desktop ----------------------------------------------------------------
case "$list" in
kde)
	install -D -m 644 "$dev/etc/xdg/kwinrc" "$R/etc/xdg/kwinrc"
	sed -i 's|^InputMethod=.*|InputMethod=/usr/share/applications/onboard.desktop|' "$R/etc/xdg/kwinrc"
	mkdir -p "$R/etc/environment.d"
	echo 'QSG_USE_SIMPLE_ANIMATION_DRIVER=1' >"$R/etc/environment.d/90-xun.conf"
	;;
gnome)
	# Force GNOME Shell's built-in on-screen keyboard on, rather than
	# relying on its no-physical-keyboard autodetection (unreliable in an
	# appliance image that never goes through a first-run wizard).
	mkdir -p "$R/etc/dconf/profile" "$R/etc/dconf/db/local.d"
	printf 'user-db:user\nsystem-db:local\n' >"$R/etc/dconf/profile/user"
	cat >"$R/etc/dconf/db/local.d/00-xun" <<'DCONF'
[org/gnome/desktop/a11y/applications]
screen-keyboard-enabled=true
DCONF
	run dconf update
	;;
esac

# --- system configuration ---------------------------------------------------
echo xun >"$R/etc/hostname"
printf '127.0.0.1 localhost xun\n::1 localhost\n' >"$R/etc/hosts"
cat >"$R/etc/fstab" <<'FSTAB'
# The initramfs already mounted / read-write; systemd grows it to the partition.
PARTLABEL=Linux / ext4 defaults,noatime,errors=remount-ro,x-systemd.growfs 0 1
FSTAB

sh "$SRC/set-locale.sh" "$R" "${LOCALE:-en_US.UTF-8}" "${TZ_NAME:-America/Sao_Paulo}" "${KB_LAYOUT:-us}"
sed -i "s/^#\(${LOCALE:-en_US.UTF-8} UTF-8\)/\1/" "$R/etc/locale.gen"
run locale-gen

# --- accounts (same names, uid and passwords as the Alpine/Debian images) --
# The ArchLinuxARM tarball ships its own default "alarm" user at UID 1000
# ("useradd: UID 1000 is not unique" otherwise); drop it so xun can have
# that UID instead, matching the Alpine/Debian images.
existing=$(run getent passwd 1000 | cut -d: -f1 || true)
[ -z "$existing" ] || run userdel -r "$existing" 2>/dev/null || run userdel "$existing" 2>/dev/null || true
run useradd -m -u 1000 -U -s /bin/bash xun
run groupadd -r nopasswdlogin
for g in wheel audio video render input uucp lp; do
	run sh -c "getent group $g >/dev/null || groupadd -r $g; usermod -aG $g xun"
done
run usermod -aG nopasswdlogin xun
printf 'xun:xun\nroot:xun\n' | run chpasswd
# sudo via the wheel group, same effect as Debian's dedicated xun sudoers file
echo '%wheel ALL=(ALL:ALL) ALL' >"$R/etc/sudoers.d/xun"
chmod 440 "$R/etc/sudoers.d/xun"
if [ -d "$D/overlay/home/xun" ]; then
	cp -r --no-preserve=ownership "$D/overlay/home/xun/." "$R/home/xun/"
fi
if [ -s "$SRC/ssh/xun_key.pub" ]; then
	install -d -m 700 "$R/root/.ssh" "$R/home/xun/.ssh"
	install -m 600 "$SRC/ssh/xun_key.pub" "$R/root/.ssh/authorized_keys"
	install -m 600 "$SRC/ssh/xun_key.pub" "$R/home/xun/.ssh/authorized_keys"
fi
run chown -R xun:xun /home/xun
mkdir -p "$R/etc/ssh/sshd_config.d"
printf 'PermitRootLogin prohibit-password\nPubkeyAuthentication yes\nPasswordAuthentication yes\n' \
	>"$R/etc/ssh/sshd_config.d/10-xun.conf"

# --- services ----------------------------------------------------------------
# xun-sensors is still left out of `units` -- hexagonrpcd has no Arch
# package yet (see build/archlinux/README.md). rmtfs/tqftpserv/xun-modem
# are now built from source above; qbootctl has no systemd unit upstream
# (it's a plain CLI tool, not something Debian's own packaging adds a
# service for), so there's nothing to enable for it here. sshd (not "ssh"
# -- that's Debian's alias) is the real unit name on Arch.
units="sshd NetworkManager bluetooth chronyd \
	xun-usb xun-usb-dpdm xun-usb-reconnect xun-stability xun-zram \
	xun-gpu-perf xun-audio xun-time-sync serial-getty@ttyGS0"
# shellcheck disable=SC2086
run systemctl enable $units
# rmtfs/tqftpserv/qbootctl were just built from their own upstream source
# (not Debian's packaging), so the exact unit filenames their build systems
# install aren't all independently confirmed; enable each individually with
# a clear warning instead of one command that would abort the whole build
# over a single wrong guess. verify-rootfs.sh below checks what actually
# matters (rmtfs.service, tqftpserv.service, xun-modem.service enabled).
for u in rmtfs rmtfs-dir tqftpserv tqftpserv-populate-readwrite xun-modem; do
	run systemctl enable "$u" || echo "WARNING: could not enable $u.service (see build/archlinux/README.md)" >&2
done
# NetworkManager handles networking on this image (same as Alpine/Debian);
# systemd-networkd got pulled in and enabled by base/dhcpcd and would fight
# it for interfaces.
run systemctl disable systemd-networkd.service || true
run systemctl mask systemd-networkd.service || true
# Both desktops follow the Debian image's KDE case: tty1 autologin execs the
# session directly, no display manager (no SDDM, no GDM), so
# multi-user.target is enough.
run systemctl set-default multi-user.target

# --- clean up ------------------------------------------------------------
# linux-aarch64 is pure bloat here: it got pulled in as a dependency during
# package install, but xun boots its own device-specific kernel/DTB, never
# this one. Strip it and its generated initramfs/boot files.
if run pacman -Qq linux-aarch64 >/dev/null 2>&1; then
	run pacman -Rns --noconfirm linux-aarch64
fi
rm -f "$R"/boot/vmlinuz-linux-aarch64 "$R"/boot/initramfs-linux-aarch64*.img

# The toolchain used only to build qrtr/rmtfs/tqftpserv/qbootctl above
# (base-devel, git) isn't needed at runtime either; build-platform-helpers.sh
# already removed meson/ninja, this removes the rest. base-devel on current
# Arch is an actual meta-package (Depends= on gcc/make/patch/etc), not a
# classic group, so `pacman -Qgq base-devel` finds nothing ("group
# 'base-devel' was not found") and silently does nothing -- -Rns on the
# meta-package itself sweeps its now-unneeded dependencies instead.
# Best-effort: if pacman refuses because something else still depends on
# one of these, leave it rather than fail the whole build over a few
# hundred MB.
run pacman -Rns --noconfirm base-devel git 2>/dev/null || true

# The ArchLinuxARM tarball pre-installs firmware for every vendor (amd,
# amdgpu, nvidia, intel, broadcom, realtek, ...), not just this device's --
# irrelevant on a Qualcomm SoC, and easily the single biggest contributor to
# image size (each vendor's blob set runs hundreds of MB). This device's
# own firmware (qcom/ath10k/focaltech, already verified present above) is
# supplied by build/firmware, copied in earlier in this script -- keep only
# linux-firmware-qcom/atheros as a fallback for anything that tree doesn't
# cover and drop the rest. Best-effort: package names can change upstream.
# linux-firmware (the catch-all umbrella) Depends= on every one of its own
# per-vendor sub-packages, so it has to come out in the same transaction as
# them or pacman refuses the whole removal ("breaks dependency ... required
# by linux-firmware"). linux-firmware-qcom/atheros don't depend on that
# umbrella (only on -whence, for the shared licensing text), so they're
# unaffected and stay.
run pacman -Rns --noconfirm \
	linux-firmware \
	linux-firmware-amd linux-firmware-amdgpu linux-firmware-broadcom \
	linux-firmware-cirrus linux-firmware-intel linux-firmware-mediatek \
	linux-firmware-nvidia linux-firmware-other linux-firmware-radeon \
	linux-firmware-realtek linux-firmware-ti \
	2>/dev/null || true

# NoExtract (above) only stops *future* extraction; the base tarball itself
# already shipped with man/doc/info pages from before pacman.conf was
# touched. Nothing at runtime depends on these being present.
rm -rf "$R"/usr/share/man/* "$R"/usr/share/doc/* "$R"/usr/share/info/*

run pacman -Scc --noconfirm
rm -f "$R"/etc/ssh/ssh_host_* "$R/var/lib/dbus/machine-id" "$R/etc/machine-id"
: >"$R/etc/machine-id"
printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' >"$R/etc/resolv.conf"
run pacman -Q >"$OUT/xun-archlinux-$slug.packages.txt"
cleanup
trap - EXIT

SRC="$SRC" DESKTOP="$DESKTOP" bash "$D/verify-rootfs.sh" "$R"

# --- image -------------------------------------------------------------------
# Same ext4 feature restrictions and label as the proven Alpine/Debian images.
rm -f "$IMG"
truncate -s "$SIZE" "$IMG"
mke2fs -q -t ext4 -L tapas_root -m 0 \
	-E root_owner=0:0,lazy_itable_init=0,lazy_journal_init=0 \
	-O '^metadata_csum,^64bit,^metadata_csum_seed' -d "$R" -F "$IMG"
e2fsck -fn "$IMG"
img2simg "$IMG" "$IMG.sparse"
echo "rootfs: $(du -sh "$R" | cut -f1)  image: $IMG.sparse ($(du -h "$IMG.sparse" | cut -f1))"
