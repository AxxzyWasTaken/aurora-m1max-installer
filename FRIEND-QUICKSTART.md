# M1 Max 16" (`J316c` / `T6001`) — Friend Quickstart (`v1.1.0`)

Everything in this release bundle (`aurora-m1max-j316c-v1.1.tar.zst`) is **pre-built** for the **16-inch MacBook Pro (M1 Max, 2021 — `J316c`)**. You do not need to compile a kernel, Mesa, Enclave, or any daemon on your laptop.

---

## Step 1 — Install Linux from macOS (macOS 15+)

1. Make sure you have at least **60 GB** of free APFS space on macOS 15+ and keep your FileVault recovery key handy.
2. Download and run one of the native macOS `.dmg` installers:
   - **Recommended — Omarchy Mac (Arch + Hyprland):**
     Download **`Omarchy-Mac-Installer-2.4.2.dmg`** from [omarchy.org/#install](https://omarchy.org/#install) ([direct link](https://mac.omarchy.org/v1/installer/2.4.2/Omarchy-Mac-Installer-2.4.2.dmg)).
     Omarchy Mac uses Aurora under the hood (Aura bootloader + automatic firmware extraction for Wi-Fi/BT, 6-speaker DSP, ambient-light sensor, and webcam). Step 2 installs our custom M1 Max kernel, Mesa Borealis, Enclave iMessage, auto-brightness, and battery tuning cleanly right on top.
   - **Other Distros (Fedora / Arch / Debian / Ubuntu / NixOS):**
     Download **`Aurora-Installer-0.2.0.dmg`** from [aurorasilicon.org/docs/download/](https://aurorasilicon.org/docs/download/).
3. Reboot, hold the **Power** button until **Loading startup options** appears, select your new Linux volume, and finish the first-boot wizard.

---

## Step 2 — Apply the Pre-Built M1 Max Stack (One Command)

Open a terminal on Omarchy Mac / Aurora Linux and run:

```sh
curl -fsSL https://raw.githubusercontent.com/AxxzyWasTaken/aurora-m1max-installer/main/install.sh | bash
```

### Popular Optional Flags

Add flags via `bash -s --` (for example, 1000-nit sustained XDR brightness + 80% battery charge cap):

```sh
curl -fsSL https://raw.githubusercontent.com/AxxzyWasTaken/aurora-m1max-installer/main/install.sh | bash -s -- --xdr-1000nit --battery-limit 80
```

Available flags:
- **`--battery-limit 80`** — Cap battery charging at 80% via `macsmc-battery` (great for battery health when plugged in).
- **`--enable-hdr`** — Enable opt-in Mini-LED HDR/EDR (`appledrm.panel_hdr=1`).
- **`--xdr-1000nit`** — Install the bundled `t6001-j316c-1000nit.dtb` to unlock full 1000-nit sustained XDR brightness (default is stock 500 nits).
- **`--no-enclave`** — Skip installing Enclave iMessage (`enclave-messages` + `imsg`).
- **`--no-als-brightness`** — Skip automatic ambient-light screen brightness if you prefer manual keys only.
- **`--deep-sleep-test`** — Opt-in *dry-run* flag (`apple_sleep.deep=1`) for interactive S2R testing only. Leave this off for everyday reliability.
- **`--dry-run`** — Preview every action without modifying files.

### Manual Tarball Install (If You Already Downloaded `aurora-m1max-j316c-v1.1.tar.zst`)

```bash
sha256sum -c aurora-m1max-j316c-v1.1.tar.zst.sha256
mkdir -p aurora-m1max-j316c-v1.1
tar --zstd -xf aurora-m1max-j316c-v1.1.tar.zst -C aurora-m1max-j316c-v1.1
cd aurora-m1max-j316c-v1.1

# Optional dry-run preview first:
./m1max-j316c-postinstall.sh --apply-bundle . --dry-run

# Apply:
sudo ./m1max-j316c-postinstall.sh --apply-bundle .
```

**Reboot!** Select **`7.4.0-j316c-m1max-1+`** in Limine / GRUB (your original distro kernel stays untouched as a fallback).

---

## What You Get Out of the Box

- **Pre-built Kernel (`7.4.0-j316c-m1max-1+`)** with 7 M1 Max daily-driver & battery improvements:
  - Bluetooth `s2idle` D3hot quiesce (`#7347` + upstream `#9054`) for lower standby drain
  - Wi-Fi `ps_nap` idle burst tuning (`#9045`) + `brcmfmac.roamoff=1` for rock-solid Wi-Fi & lower idle power
  - `apple-soc` cpufreq idle wake reduction (`#7641`)
  - DCP display RTKit message batching (`#7636`) for smoother 120 Hz ProMotion & external displays
  - `macsmc` hwmon/fan/guard read caching (`#9014`)
  - `user4k` / FEX fast memory teardown (`#9064`) + `wkdm` zswap (`max_pool_percent=35`)
  - USB4 / Thunderbolt 4 XDomain & `tbnet` security hardening (`#8721`)
- **Pre-built ARM64 Mesa Borealis (`hk` Vulkan + Gallium/Zink)** from clean `upstream/aurora-wip` (includes `#5021` + `#5025`, verified `PT_TLS <= 128B` and `GLIBC <= 2.38`), automatically activated for Hyprland/Wayland, Vulkan apps, and Flatpak GL extensions.
- **Enclave iMessage (`enclave-messages` + `imsg`)**: Native Rust iMessage desktop app + CLI with a background sync daemon (`enclave-messages.service`). Open **Enclave** from your app launcher after reboot to sign in.
- **Smooth Auto-Brightness (`aurora-als-brightness`)**: Lightweight (~575 KB, <1 MB RAM, 0.0% idle CPU) daemon pinned to the M1 Max's efficiency cores (`CPUs 0-1`), using the built-in notch ambient light sensor (`aop-sensors-als`) with zero-jump startup. Customize anytime in `/etc/aurora-als-brightness.conf`.
- **Omarchy Mac / Aura / Limine / GRUB Auto-Detection**: Automatically builds the initramfs (`mkinitcpio` / `dracut`), refreshes Aura Stage-2 (`update-m1n1` with safe one-shot `aura-try` when supported), and updates Limine, GRUB, BLS, or direct Aura EL2 without touching your fallback kernel.
- **Safe Sleep by Default (`s2idle`)**: Closing the lid suspends and wakes reliably every time. Deep sleep (`deep`) is kept off by default because upstream still marks `T6001` deep S2R untested.
- **6-Speaker Audio Protection**: Automatically checks `speakerguardd` v2 / `speakersafetyd` + `AID9` tuning.

---

## Optional: Setting Up Touch ID

Your Touch ID sensor calibration (`mesacal-j316c.bin`) is unique to your Mac's factory hardware and cannot be redistributed in a bundle. To enable Touch ID:

1. Boot macOS and extract your calibration file with `extract-mesa-calibration` (creates `mesacal-j316c.bin`).
2. Copy it to `/lib/firmware/apple/mesacal-j316c.bin` on Linux.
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
Your stock distro kernel also remains selectable directly from Limine / GRUB.
