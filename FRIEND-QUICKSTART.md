# M1 Max 16" (`J316c` / `T6001`) Aurora Linux — Friend Quickstart

Everything in this release bundle (`aurora-m1max-j316c-v1.tar.zst`) is **pre-built** for the **16-inch MacBook Pro (M1 Max, 2021 — `J316c`)**. You do not need to compile a kernel, Mesa, or any daemon on your laptop.

---

## Step 1 — Install Aurora Linux from macOS

1. Make sure you have at least **60 GB** of free APFS space on macOS (macOS 12.0 or newer) and keep your FileVault recovery key handy.
2. Open Terminal on macOS and run the official Aurora Installer:
   ```sh
   curl https://aurorasilicon.org | sh
   ```
   Pick your preferred distro (Fedora Remix, Arch/ALARM, Debian, Ubuntu, NixOS, or Omarchy). The installer sets up the macOS `13.5` boot stub, `m1n1`, `U-Boot`, GRUB, and automatically extracts your Mac's Wi-Fi/BT (`madagascar`), 6-speaker DSP (`AID9`), ambient-light sensor (`aop-als-cal.bin`), and webcam (`isp-imx558`) firmware.
3. Reboot, hold the **Power** button until **Loading startup options** appears, select your new **Aurora Linux** volume, and finish the first-boot wizard.

---

## Step 2 — Apply the Pre-Built M1 Max Daily-Driver Bundle on Linux

Copy `aurora-m1max-j316c-v1.tar.zst` (and `.sha256`) onto your Aurora Linux install (USB stick, AirDrop/LocalSend, or `scp`), then open a terminal:

```bash
# 1. Verify integrity and unpack
sha256sum -c aurora-m1max-j316c-v1.tar.zst.sha256
mkdir -p aurora-m1max-j316c-v1
tar --zstd -xf aurora-m1max-j316c-v1.tar.zst -C aurora-m1max-j316c-v1
cd aurora-m1max-j316c-v1

# 2. Preview everything first (optional dry-run)
./m1max-j316c-postinstall.sh --apply-bundle . --dry-run

# 3. Apply the bundle (recommended defaults: stock 500-nit display, safe s2idle, ALS auto-brightness)
sudo ./m1max-j316c-postinstall.sh --apply-bundle .
```

### Popular Optional Flags (add any of these to command #3)

- **`--battery-limit 80`** — Cap battery charging at 80% via `macsmc-battery` (great for battery health when plugged in).
- **`--enable-hdr`** — Enable opt-in Mini-LED HDR/EDR (`appledrm.panel_hdr=1`).
- **`--xdr-1000nit`** — Install the bundled `t6001-j316c-1000nit.dtb` to unlock full 1000-nit sustained XDR brightness (default is stock 500 nits).
- **`--no-als-brightness`** — Skip automatic ambient-light screen brightness if you prefer manual keys only.
- **`--deep-sleep-test`** — Opt-in *dry-run* flag (`apple_sleep.deep=1`) for interactive S2R testing only. Leave this off for everyday reliability.

Example with HDR, 1000-nit XDR, and 80% battery charge cap:
```bash
sudo ./m1max-j316c-postinstall.sh --apply-bundle . --enable-hdr --xdr-1000nit --battery-limit 80
```

4. **Reboot!** Select `7.4.0-j316c-m1max-1` at boot (your original distro kernel stays untouched in GRUB as a fallback).

---

## What You Get Out of the Box

- **Pre-built Kernel (`7.4.0-j316c-m1max-1`)** with 7 M1 Max daily-driver & battery improvements:
  - Bluetooth `s2idle` D3hot quiesce (`#7347` + upstream `#9054`) for lower standby drain
  - Wi-Fi `ps_nap` idle burst tuning (`#9045`) + `brcmfmac.roamoff=1` for rock-solid Wi-Fi & lower idle power
  - `apple-soc` cpufreq idle wake reduction (`#7641`)
  - DCP display RTKit message batching (`#7636`) for smoother 120 Hz ProMotion & external displays
  - `macsmc` hwmon/fan/guard read caching (`#9014`)
  - `user4k` / FEX fast memory teardown (`#9064`) + `wkdm` zswap (`max_pool_percent=35`)
  - USB4 / Thunderbolt 4 XDomain & `tbnet` security hardening (`#8721`)
- **Pre-built ARM64 Mesa Borealis (`hk` Vulkan + Gallium/Zink)** from clean `upstream/aurora-wip` (includes `#5021` + `#5025` Vulkan CPU hot-path wins, verified `PT_TLS <= 128B` for FEX/Flatpak compatibility).
- **Smooth Auto-Brightness (`aurora-als-brightness`)**: Lightweight (~575 KB, <1 MB RAM, 0.0% idle CPU) daemon pinned to the M1 Max's efficiency cores (`CPUs 0-1`), using the built-in notch ambient light sensor (`aop-sensors-als`) with zero-jump startup. Customize anytime in `/etc/aurora-als-brightness.conf`.
- **Safe Sleep by Default (`s2idle`)**: Closing the lid suspends and wakes reliably every time. Deep sleep (`deep`) is kept off by default because upstream still marks `T6001` deep S2R untested.
- **6-Speaker Audio Protection**: Automatically checks `speakerguardd` v2 / `speakersafetyd` + `AID9` tuning.

---

## Optional: Setting Up Touch ID

Your Touch ID sensor calibration (`mesacal-j316c.bin`) is unique to your Mac's factory hardware and cannot be redistributed in a bundle. To enable Touch ID:

1. Boot macOS and extract your calibration file with `extract-mesa-calibration` (creates `mesacal-j316c.bin`).
2. Copy it to `/lib/firmware/apple/mesacal-j316c.bin` on Aurora Linux.
3. Reboot, then run:
   ```bash
   fprintd-enroll
   ```

---

## Instant Rollback

Every run saves an automatic timestamped backup under `/root/aurora-j316c-backup/`. If you ever want to undo changes:

```bash
sudo ./rollback.sh --list
sudo ./rollback.sh
```
Your stock distro kernel also remains selectable directly from the GRUB boot menu.
