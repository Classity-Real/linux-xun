# Linux for Xiaomi Pad SE
Native mainline Linux support for the Xiaomi Redmi Pad SE 11" tablet
(codename **`xun`**, Qualcomm **SM6225** / Snapdragon 680).

> I know this is vibecoded project but
> why would I care? It’s not harmful, it’s not serious, it’s made for fun.

**Status: usable.** Runs smoothly, sometimes crashes, Debloated, and it’s suitable for experiment people or just wanna run Debian on Xiaomi Pad SE.

## What works

- Display: M84 panel, 1200×1920, correct orientation, 90 Hz mode list.
- Touch: FocalTech FT8203 over GENI SPI, multi-touch.
- GPU: Adreno 610 with freedreno, KDE Plasma/KWin on Wayland.
- Wi-Fi: WCN3990 with the modem DSP serving the firmware, NetworkManager.
- Storage and I/O: eMMC rootfs, SD card, USB (gadget and host). The default
  USB profile exposes MTP + NCM + ACM with session-locked MTP storage, and OTG
  host mode powers external devices through the SC89890H boost with automatic
  role switching.
- Desk: SDDM autologin into KDE Plasma (Wayland), passwordless local lock-screen
  unlock through a dedicated PAM group, and a touchscreen keyboard for SDDM
  and Plasma.
- Apps: Dolphin, Kate, Konsole and Firefox.
- Power: the power key opens the shutdown dialog, and a shutdown powers the
  PMIC down instead of resetting the SoC. Deep suspend works with the power
  key as the wake source; the USB gadget is restored on resume, including a
  workaround that rebinds xHCI when a HID device was attached directly over
  OTG.
  key as the wake source; the USB gadget is restored on resume.
- Audio: WCD937x behind the AudioReach ADSP, four FS1815 speaker amplifiers,
  UCM routing, PulseAudio playback and internal microphone capture.
- Sensors: hall/cover switch as `SW_LID`; double-tap on the touchscreen wakes
  the panel.
- Bluetooth: QCA combo over UART, firmware download, scanning and pairing.
- Clock: PMIC RTC, chrony, HTTP fallback.
- Battery and charging: SH366101 fuel gauge and BQ2589X charger through
  power_supply/upower, with USB charger type detection, 18 W Quick Charge
  fast charging (9 V / 2 A) and a 15 W 5 V/3 A fallback for PD-only supplies
  through the WUSB3801 CC controller.

## What is missing

- Cameras: GC08A3 rear and HI556 front are identified and wired in the DTS,
  but the sensor dies do not answer on I2C (`docs/CAMERAS.md`).
- Accelerometer and ambient light: they live on the ADSP sensor core (SSC).
  This fork adds the hexagonrpcd + libssc + iio-sensor-proxy path
  ([`docs/SENSORS.md`](docs/SENSORS.md)); it is not yet verified on a unit.

## What is still working on.
Currently fixing some hang by saying “Handover signaled, but it already happened” and it’s pretty hard don’t you think? Fast Charging is working, OTG and MTP is working, SSH is working.

## Will it be released?
Since the boot will find the partition name:“Linux” so technically it needs some dual booting script but I’ll make a userdata only boot.

## Credits
 - https://t.me/g99mybeloved: Sent Fixes.
 - Codex, Claude, Qoder: Fixes some stuff in the way
 - /home/whitey: Main Repository owner and some lazy bum.
