# Kubuntu (Ubuntu + KDE Plasma) image for xun

Builds an Ubuntu ARM64 rootfs with a minimal KDE Plasma Wayland desktop for
the Redmi Pad SE (`xun`), as an alternative userspace to the Alpine image in
`build/` and the experimental Debian image workflow. Dispatch it from
Actions as **xun Kubuntu image**
(`.github/workflows/build-ubuntu.yml`), or run it locally:

```sh
SSH_PUBKEY="$(cat ~/.ssh/id_ed25519.pub)" ./build/ubuntu/make-ubuntu-image.sh
```

## Scope

This pipeline only builds the userspace that goes on the existing `Linux`
GPT partition. It does **not** touch, and was not asked to touch:

- the Android boot chain, the v4 boot shim, the kernel, or the initramfs
  (root is still found by `GPT PARTLABEL=Linux`, set up in
  `build/build-xun.sh`);
- USB/OTG, charging, or any kernel driver code at all;
- the ADSP sensor stack (`hexagonrpcd`/`libssc`/`iio-sensor-proxy`) or
  cameras -- carrying those over from the Alpine image is a separate,
  larger piece of work than "build a minimal KDE desktop" and is not
  included here yet.

Everything it does build -- the rootfs, package set and device overlay --
is new: it is not a retarget of the broken `build/debian/*` experiment
referenced by `.github/workflows/build-debian.yml` (those files were never
actually committed; see the preflight check in that workflow). It is
modeled on `build/install-image-inner.sh`'s container approach and reuses
the same `build/firmware/`, `build/ucm2/` and `build/set-locale.sh` that the
Alpine image uses, translating the Alpine/OpenRC device overlay
(`build/device/etc/local.d/*.start`) into the systemd units under
`overlay/etc/systemd/system/`.

## Layout

| Path | Purpose |
| --- | --- |
| `make-ubuntu-image.sh` | Orchestrator: starts the arm64 container, converts the result to a sparse image |
| `image-inner.sh` | Runs inside the container: debootstrap, package install, device overlay, accounts, ext4 image |
| `packages/base.txt` | Base system and board services (NetworkManager, Bluetooth, qbootctl/qrtr-tools/rmtfs/tqftpserv from Ubuntu universe, zram-tools, audio, graphics) |
| `packages/kde.txt` | `kde-plasma-desktop` plus a carefully selected, Wayland-only set of KDE packages, installed with `--no-install-recommends` and deliberately **no Firefox** |
| `overlay/` | Files copied onto the rootfs as-is: systemd units translated from the Alpine `local.d` scripts, SDDM autologin, NetworkManager MAC-persistence conf, sysctl.d, zram-tools config |

## Why some things look different from the Alpine image

- **Base/variant**: `debootstrap --variant=minbase` plus an explicit
  package list, the same philosophy as the Alpine image's curated
  `install-packages.txt`/`desktop-kde.txt`, rather than the `kubuntu-desktop`
  or `kde-full` metapackages the handoff asked to avoid.
- **zram**: the Alpine image rolls its own OpenRC service
  (`build/device/etc/init.d/xun-zram`). Debian/Ubuntu ships `zram-tools`
  with its own `zramswap.service`, so that's used directly instead of a
  custom unit.
- **sysctls**: `/etc/sysctl.conf` under OpenRC becomes
  `/etc/sysctl.d/99-xun-stability.conf`, applied automatically by
  `systemd-sysctl.service` -- same values, no custom script needed.
- **GPU devfreq/schedutil tuning, boot-success (`qbootctl`), pstore
  preservation, and the ADSP audio-routing workaround** have no systemd
  package equivalent, so those are carried over close to verbatim as
  oneshot `xun-*.service` units calling the same shell logic.
- **ext4 feature set**: this kernel's `base.config` has no
  `CONFIG_CRYPTO_CRC32C`, so `mke2fs`'s default `metadata_csum`/`64bit`
  features produce a filesystem whose journal/superblock checksums the
  kernel can't verify ("no valid journal superblock found"). `image-inner.sh`
  disables those and lazy init, exactly like `build/install-image-inner.sh`
  does for the Alpine image -- this is a kernel property, not an Alpine
  quirk, so it applies here too.

## Known gaps / next steps

- Sensors and cameras are not wired up (see Scope above).
- Only `KDE Plasma Desktop` is implemented; `image-inner.sh` will refuse
  any other `$DESKTOP` value.
- `rmtfs`/`qrtr-tools`/`tqftpserv`/`qbootctl` are confirmed present in
  Ubuntu `noble`'s `universe` component for `arm64`; if a future suite drops
  one, `image-inner.sh`'s package install will fail loudly rather than
  silently produce an image missing a Qualcomm platform helper.
- Nothing here has been flash-tested on real hardware -- the e2fsck checks
  (build-time and the CI workflow's post-sparse round trip) catch a broken
  image build, not a broken boot.
