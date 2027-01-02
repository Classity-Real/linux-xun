# Arch Linux ARM image (experimental, first pass)

Status: builds a flashable KDE Plasma or GNOME rootfs image for the `Linux`
partition (`PARTLABEL=Linux`, `/dev/mmcblk1p92`), reusing the existing xun
kernel, DTB, initramfs and boot chain untouched. Android userdata
(`/dev/mmcblk1p91`) and Android boot are never touched by this pipeline,
same guarantee as the Alpine and Debian images.

Hardware-confirmed (KDE Plasma build): boots to the desktop, Wi-Fi and
Bluetooth both working (the qrtr/rmtfs/tqftpserv/xun-modem firmware
bring-up below is what fixed Wi-Fi). GNOME Desktop is new and has only
passed CI's static checks (`verify-rootfs.sh`) so far, not yet boot-tested
on hardware.

## Known gaps in this first pass

- **No sensors.** `hexagonrpcd`/`libssc` (the patched ADSP sensor daemon
  built from source for Debian, see `build/debian/build-sensors.sh`) is not
  ported. `xun-sensors.service` does not exist on this image. Porting it is
  a separate follow-up, deliberately deferred rather than guessed at blind,
  per the same honest-disclosure approach used earlier for Debian's USB
  gadget work.
- **No MTP mode.** `umtp-responder`, which `xun-usb-mode` uses for the MTP
  USB function, has no official Arch package and has no straightforward
  upstream source to build the way qrtr/rmtfs/tqftpserv/qbootctl do.
- **Only KDE Plasma and GNOME.** XFCE/Budgie are not ported; their
  touch-mapping and session-startup work from the Debian image is
  KDE/GNOME-equivalent-only here so far. GNOME's on-screen keyboard is its
  own built-in one (forced on via a dconf override in `image-inner.sh`
  rather than the `onboard` package KDE/XFCE use), since gnome-shell ships
  one itself.

Everything else carried over from the Debian image is unaffected: touch,
display, GPU, Bluetooth, audio (ALSA/PulseAudio/UCM), USB (ConfigFS
gadget via `xun-usb-mode`, minus its MTP function), charging, and the
`PARTLABEL=Linux` boot/initramfs chain (already distro-agnostic; no changes
were needed there for this migration).

## Modem/Wi-Fi firmware bring-up (qrtr, rmtfs, tqftpserv, qbootctl)

WCN3990 Wi-Fi (`ath10k_snoc`, node `c800000.wifi`) doesn't load its own
firmware -- the modem DSP (`remoteproc_mpss`) runs it, fed
`wlanmdsp.mbn`/the rest of the modem firmware split over QRTR by
`tqftpserv`, itself bootstrapped by `rmtfs`. None of `qrtr`, `rmtfs`,
`tqftpserv` or `qbootctl` (A/B slot bootctl) has an official Arch Linux ARM
package, so `build/archlinux/build-platform-helpers.sh` builds all four
from their real upstream source at image-build time:
[`linux-msm/qrtr`](https://github.com/linux-msm/qrtr) (for `libqrtr`; the
QRTR nameservice itself is in the kernel, `net/qrtr/ns.c`, not a separate
daemon),
[`linux-msm/rmtfs`](https://github.com/linux-msm/rmtfs),
[`linux-msm/tqftpserv`](https://github.com/linux-msm/tqftpserv) and
[`linux-msm/qbootctl`](https://github.com/linux-msm/qbootctl) -- the same
upstream projects Debian packages these from. `xun-modem.service` (starts
`remoteproc_mpss` and rebinds `ath10k_snoc` once the modem DSP is up,
reusing Debian's already-systemd-translated, timing-polled
`modem-start` script) is enabled alongside them.

Regulator wiring in `build/kernel-dts/sm6225-xiaomi-xun.dts`'s `&wifi` node
(`vdd-0.8-cx-mx`, `vdd-1.8-xo`, `vdd-1.3-rfa`, `vdd-3.3-ch0`) was checked
against the stock device tree (`docs/reference/xun-merged.dts`) and matches
it exactly; the "supply vdd-3.3-ch1 not found, using dummy regulator"
message some logs show is an optional two-RF-chain supply this
single-chain hardware was never wired to (true on stock Android too) and
is not the cause of Wi-Fi not coming up -- it was the missing
rmtfs/tqftpserv/modem chain above.

## Design notes

- No official Arch Linux ARM aarch64 Docker image exists (Docker Hub's
  `archlinux/archlinux` is x86_64-only), so unlike `build/debian` (which
  debootstraps inside an official arm64 `debian:$SUITE` container),
  `image-inner.sh` extracts the official `ArchLinuxARM-aarch64-latest.tar.gz`
  rootfs tarball directly as the seed, then customizes it via the same
  `chroot` + `multiarch/qemu-user-static` binfmt pattern already proven for
  the Debian/Ubuntu pipelines. The tarball's own bundled aarch64 `pacman`
  binary handles all further package installation from inside the chroot.
- `build/device/*` (shared hardware overlay: NetworkManager tuning,
  Bluetooth config, udev rules, `xun-usb-mode`, the `*.start` tuning
  scripts, etc.) and `build/set-locale.sh` are reused unchanged -- both were
  already distro-agnostic.
- `build/archlinux/overlay/*` holds the systemd units and session-start
  glue that are Debian-overlay-only upstream (`build/debian/overlay/*`),
  copied over and adjusted only where Arch's filesystem layout differs
  (no dpkg multiarch `/usr/lib/aarch64-linux-gnu/` directory -- Arch keeps
  everything directly under `/usr/lib`).
