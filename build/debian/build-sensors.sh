#!/bin/sh
# Runs inside the arm64 rootfs chroot (trixie or forky). Trixie has no
# libssc, and its iio-sensor-proxy cannot talk to the ADSP sensor core, so
# both are taken as binaries from forky there (their dependencies are all
# satisfiable from trixie); on forky they're already ordinary packages.
#
# hexagonrpcd is always rebuilt from source with the port's sns_reg_version
# patch (build/sensors/hexagonrpcd/0001-*.patch), on forky too -- Debian's
# unpatched hexagonrpcd never serves sns_reg_version, so the ADSP can never
# write its sensor registry and keeps retrying indefinitely. That's visible
# at boot as endless "qcom_q6v5_pas ...remoteproc: Handover signaled, but it
# already happened" spam from the ADSP PAS node, with no further boot
# progress -- not a cosmetic warning, a boot-blocking loop.
#
# On trixie this needs a temporary forky apt source (removed again once the
# build is done); on forky the base system already *is* forky, so that
# machinery is skipped and the source package is fetched directly.
set -eu
MIRROR=$1
SUITE=$2
PATCH=$3
export DEBIAN_FRONTEND=noninteractive
work=/var/tmp/sensors
mkdir -p "$work" && cd "$work"

if [ "$SUITE" != forky ]; then
	cat >/etc/apt/sources.list.d/xun-forky-tmp.sources <<SRC
Types: deb deb-src
URIs: $MIRROR
Suites: forky
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
SRC
	printf 'Package: *\nPin: release n=forky\nPin-Priority: -1\n' >/etc/apt/preferences.d/zz-forky-tmp
	printf 'Package: libssc2 libssc-bin iio-sensor-proxy\nPin: release n=forky\nPin-Priority: 990\n' \
		>/etc/apt/preferences.d/aa-forky-sensors
	apt-get update
	src_target=hexagonrpc/forky
else
	# The base debian.sources only has Types: deb (no deb-src), so
	# "apt-get source" would otherwise fail with no source URIs to use.
	# Add one just for the suite already in use -- no secondary release or
	# pinning needed here, unlike the trixie branch above.
	cat >/etc/apt/sources.list.d/xun-forky-src-tmp.sources <<SRC
Types: deb-src
URIs: $MIRROR
Suites: forky
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
SRC
	apt-get update
	src_target=hexagonrpc
fi

apt-get install -y --no-install-recommends libssc2 iio-sensor-proxy

# build hexagonrpcd, then remove everything that was only needed to build it
apt-mark showmanual >manual.before
dpkg-query -W -f '${Package}\n' | sort >pkgs.before
apt-get install -y --no-install-recommends build-essential dpkg-dev debhelper \
	dh-sequence-installsysusers meson
apt-get source "$src_target"
cd hexagonrpc-*/
cp "$PATCH" debian/patches.xun-sns-reg-version.patch
mkdir -p debian/patches
mv debian/patches.xun-sns-reg-version.patch debian/patches/0001-xun-sns-reg-version.patch
echo 0001-xun-sns-reg-version.patch >>debian/patches/series
patch -p1 <debian/patches/0001-xun-sns-reg-version.patch
mkdir -p .pc && echo 2 >.pc/.version && echo 0001-xun-sns-reg-version.patch >.pc/applied-patches
sed -i '1s/(\([^)]*\))/(\1+xun1)/' debian/changelog
DEB_BUILD_OPTIONS=nocheck dpkg-buildpackage -b -uc -us
cd "$work"
apt-get install -y --no-install-recommends ./hexagonrpcd_*.deb ./libhexagonrpc0.4_*.deb
apt-mark hold hexagonrpcd libhexagonrpc0.4

dpkg-query -W -f '${Package}\n' | sort >pkgs.after
comm -13 pkgs.before pkgs.after | grep -vE '^(hexagonrpcd|libhexagonrpc0\.4)$' >build-only || true
# shellcheck disable=SC2046
[ ! -s build-only ] || apt-get purge -y $(cat build-only)

if [ "$SUITE" != forky ]; then
	rm /etc/apt/sources.list.d/xun-forky-tmp.sources /etc/apt/preferences.d/zz-forky-tmp \
		/etc/apt/preferences.d/aa-forky-sensors
else
	rm /etc/apt/sources.list.d/xun-forky-src-tmp.sources
fi
apt-get update
cd / && rm -rf "$work"
