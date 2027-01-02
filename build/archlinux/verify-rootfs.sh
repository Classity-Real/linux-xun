#!/bin/bash
# Static checks on the finished tree. They catch packaging mistakes, not
# hardware behaviour: passing them does not mean the tablet boots. Mirrors
# build/debian/verify-rootfs.sh, trimmed to what this first Arch pass
# actually ships (KDE only, no sensors, no qbootctl/rmtfs/tqftpserv/umtp --
# see build/archlinux/README.md).
set -u
R=$1
fails=0
ok() { echo "  ok   $1"; }
bad() { echo "  FAIL $1"; fails=$((fails + 1)); }
check() { local name=$1; shift; if "$@" >/dev/null 2>&1; then ok "$name"; else bad "$name"; fi; }
in_root() { chroot "$R" /bin/sh -c "$1"; }

echo "verifying $R ($DESKTOP)"
check "/sbin/init is systemd (what the initramfs execs)" in_root '[ "$(readlink -f /sbin/init)" = /usr/lib/systemd/systemd ]'
check "/bin, /sbin, /lib still merged-usr symlinks" test -L "$R/bin" -a -L "$R/sbin" -a -L "$R/lib"
check "fstab uses PARTLABEL=Linux" grep -q '^PARTLABEL=Linux / ' "$R/etc/fstab"
check "tty1 autologin drop-in" grep -q 'autologin xun' "$R/etc/systemd/system/getty@tty1.service.d/autologin.conf"
check "pam_systemd in the login stack" grep -rq pam_systemd "$R/etc/pam.d/system-login"
check "no SDDM (tty1 autologin only, like Debian's KDE image)" test ! -e "$R/usr/bin/sddm"
for bin in setpriv flock nsenter unshare dbus-send loginctl dnsmasq alsaucm hwclock curl ip resize2fs ssh-keygen pacman; do
	check "command $bin" in_root "PATH=/usr/sbin:/usr/bin command -v $bin"
done
check "hardware watchdog armed (xun-watchdog.conf)" grep -q '^RuntimeWatchdogSec=' "$R/etc/systemd/system.conf.d/xun-watchdog.conf"
check "journal survives a crash/hard reset (Storage=persistent)" grep -q '^Storage=persistent' "$R/etc/systemd/journald.conf.d/xun.conf"
check "NetworkManager enabled" in_root "systemctl is-enabled --quiet NetworkManager.service"
check "NetworkManager not globally unmanaged" sh -c "
	for f in '$R/etc/NetworkManager/NetworkManager.conf' '$R'/etc/NetworkManager/conf.d/*.conf; do
		[ -f \"\$f\" ] || continue
		if awk '/^\[main\]/{s=1;next} /^\[/{s=0} s && /^managed=false/{exit 1}' \"\$f\"; then :; else exit 1; fi
	done
"
check "no competing systemd-networkd" sh -c "! chroot '$R' /bin/sh -c 'systemctl is-enabled --quiet systemd-networkd.service' 2>/dev/null"
if in_root 'cd /etc/systemd/system && systemd-analyze verify --man=no --generators=no xun-*.service'; then
	ok "systemd units parse"
else
	bad "systemd units parse (see systemd-analyze output above)"
fi
for f in qcom/a630_sqe.fw qcom/a610_zap.mdt qcom/sm6225/xiaomi/xun/adsp.mdt qcom/sm6225/xiaomi/xun/modem.mdt focaltech_ts_fw_boe_ft8203.bin qca/crnv13.bin ath10k/WCN3990/hw1.0/xiaomi-xun/board-2.bin; do
	check "firmware $f" test -s "$R/usr/lib/firmware/$f"
done
check "no zstd-only firmware for WCN3990/qca" sh -c "[ -z \"\$(find '$R/usr/lib/firmware/ath10k/WCN3990' '$R/usr/lib/firmware/qca' -name '*.zst' 2>/dev/null)\" ]"
check "UCM profile" test -s "$R/usr/share/alsa/ucm2/conf.d/sm4250/SM6225-Xun.conf"
case "$DESKTOP" in
"KDE Plasma Desktop")
	check "startplasma-wayland" test -x "$R/usr/bin/startplasma-wayland"
	check "plasma-dbus-run-session-if-needed" sh -c \
		"find '$R/usr/lib' -maxdepth 3 -name plasma-dbus-run-session-if-needed 2>/dev/null | grep -q ."
	check "plasmashell restarts on failure" grep -q '^Restart=on-failure' "$R/usr/lib/systemd/user/plasma-plasmashell.service"
	check "no extra plasmashell autostart" sh -c "! grep -rl 'plasmashell --replace' '$R/etc/xdg/autostart' '$R/home/xun' 2>/dev/null | grep ."
	kbd=$(sed -n 's/^InputMethod=//p' "$R/etc/xdg/kwinrc")
	check "on-screen keyboard file $kbd" test -s "$R$kbd"
	;;
"GNOME Desktop")
	check "gnome-session" test -x "$R/usr/bin/gnome-session"
	check "gnome-shell" test -x "$R/usr/bin/gnome-shell"
	check "on-screen keyboard forced on via dconf" grep -q '^screen-keyboard-enabled=true' "$R/etc/dconf/db/local.d/00-xun"
	check "no GDM (tty1 autologin only, like the KDE image)" test ! -e "$R/usr/bin/gdm"
	;;
esac
# rmtfs/tqftpserv/qbootctl/xun-modem: built from upstream source
# (build/archlinux/build-platform-helpers.sh) since there's no Arch Linux
# ARM package for them, specifically to get Wi-Fi/modem firmware working
# (ath10k_snoc on WCN3990 gets its WLAN firmware from the modem DSP, served
# over QRTR by tqftpserv).
check "command qrtr-cfg (confirms libqrtr/qrtr built)" in_root "PATH=/usr/sbin:/usr/bin command -v qrtr-cfg"
check "command rmtfs" in_root "PATH=/usr/sbin:/usr/bin command -v rmtfs"
check "command tqftpserv" in_root "PATH=/usr/sbin:/usr/bin command -v tqftpserv"
check "command qbootctl" in_root "PATH=/usr/sbin:/usr/bin command -v qbootctl"
check "rmtfs.service enabled" in_root "systemctl is-enabled --quiet rmtfs.service"
check "tqftpserv.service enabled" in_root "systemctl is-enabled --quiet tqftpserv.service"
check "xun-modem.service enabled" in_root "systemctl is-enabled --quiet xun-modem.service"
# Disclosed gap in this first Arch pass -- fail loudly if sensors
# accidentally get enabled/referenced before they're actually ported,
# rather than silently shipping a half-wired unit.
check "xun-sensors.service correctly NOT present yet (known gap)" \
	sh -c "[ ! -e '$R/etc/systemd/system/xun-sensors.service' ] && [ ! -e '$R/usr/lib/systemd/system/xun-sensors.service' ]"
echo "verification: $fails failure(s)"
[ "$fails" = 0 ]
