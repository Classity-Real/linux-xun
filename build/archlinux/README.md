# Arch Linux ARM image (experimental, first pass)

Status: builds a flashable KDE Plasma rootfs image for the `Linux`
partition (`PARTLABEL=Linux`, `/dev/mmcblk1p92`), reusing the existing xun
kernel, DTB, initramfs and boot chain untouched. Android userdata
(`/dev/mmcblk1p91`) and Android boot are never touched by this pipeline,
same guarantee as the Alpine and Debian images.

Not yet tested on hardware. CI build success means the image assembles and
passes static checks (`verify-rootfs.sh`), not that it boots.

## Known gaps in this first pass

These exist because they have no official Arch Linux ARM package, and
building them from source (reusing the patches/source already in this repo
where there is any) is deliberately deferred rather than guessed at blind,
per the same honest-disclosure approach used earlier for Debian's USB
gadget work:

- **No sensors.** `hexagonrpcd`/`libssc` (the patched ADSP sensor daemon
  built from source for Debian, see `build/debian/build-sensors.sh`) is not
  ported. `xun-sensors.service` does not exist on this image.
- **No modem/Wi-Fi firmware bring-up.** `qbootctl`, `rmtfs` and `tqftpserv`
  (Qualcomm platform helpers Debian/Alpine carry as packages) have no Arch
  Linux ARM package. `xun-modem.service` (which starts the modem DSP and
  rebinds `ath10k_snoc`) depends on `rmtfs`/`tqftpserv` and is therefore not
  enabled either, so Wi-Fi is not expected to come up on this image yet.
- **No MTP mode.** `umtp-responder`, which `xun-usb-mode` uses for the MTP
  USB function, has no official Arch package.
- **Only KDE Plasma.** XFCE/GNOME/Budgie are not ported; their touch-mapping
  and session-startup work from the Debian image is KDE-equivalent-only
  here so far (KDE itself doesn't need a labwc touch-mapping fix).

Everything else carried over from the Debian image is unaffected: touch,
display, GPU, Bluetooth, audio (ALSA/PulseAudio/UCM), USB (ConfigFS
gadget via `xun-usb-mode`, minus its MTP function), charging, and the
`PARTLABEL=Linux` boot/initramfs chain (already distro-agnostic; no changes
were needed there for this migration).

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
