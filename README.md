# Aurora M1 Max 16" (`J316c` / `T6001`) Installer Bundle

All-in-one daily-driver and battery-life bundle for the **16-inch MacBook Pro (M1 Max, 2021 — `J316c` / `T6001` / `G13C`)** running **Aurora Linux**.

Everything in the [`v1.0.0` release bundle](https://github.com/AxxzyWasTaken/aurora-m1max-installer/releases/tag/v1.0.0) (`aurora-m1max-j316c-v1.tar.zst`) is pre-built for `aarch64` — no kernel, Mesa, or daemon compilation on your laptop.

> **No Apple firmware included:** This repository and release contain zero Apple firmware or proprietary binaries. Your Mac's own firmware is extracted locally from macOS during Step 1 by the official `aurora-installer`.

---

## Quick Start (2 Steps)

### Step 1 — Install Aurora Linux from macOS

1. Ensure you have at least **60 GB** of free APFS space on macOS (macOS 12.0 or newer) and keep your FileVault recovery key handy.
2. Open **Terminal** on macOS and run the official Aurora Installer:
   ```sh
   curl https://aurorasilicon.org | sh
   ```
   Choose your distro (Fedora Remix, Arch/ALARM, Debian, Ubuntu, NixOS, or Omarchy). The installer sets up the macOS `13.5` boot stub, `m1n1`, `U-Boot`, GRUB, and automatically extracts your Mac's Wi-Fi/Bluetooth (`madagascar`), 6-speaker DSP (`AID9`), ambient-light sensor (`aop-als-cal.bin`), and webcam (`isp-imx558`) firmware.
3. Reboot, hold the **Power** button until **Loading startup options** appears, select your **Aurora Linux** volume, and finish the first-boot setup.

---

### Step 2 — Apply the Pre-Built M1 Max Bundle on Linux

Open a terminal inside Aurora Linux and run:

```bash
curl -LO https://github.com/AxxzyWasTaken/aurora-m1max-installer/releases/download/v1.0.0/aurora-m1max-j316c-v1.tar.zst
curl -LO https://github.com/AxxzyWasTaken/aurora-m1max-installer/releases/download/v1.0.0/aurora-m1max-j316c-v1.tar.zst.sha256
sha256sum -c aurora-m1max-j316c-v1.tar.zst.sha256

mkdir -p aurora-m1max-j316c-v1
tar --zstd -xf aurora-m1max-j316c-v1.tar.zst -C aurora-m1max-j316c-v1
cd aurora-m1max-j316c-v1

# Optional dry-run preview first:
./m1max-j316c-postinstall.sh --apply-bundle . --dry-run

# Apply with safe recommended defaults (stock 500-nit display, safe s2idle, ALS auto-brightness):
sudo ./m1max-j316c-postinstall.sh --apply-bundle .
```

Then **reboot** and choose **`7.4.0-j316c-m1max-1+`** in GRUB (your original distro kernel stays untouched as a fallback).

#### Optional Flags

Add any combination of these flags to `sudo ./m1max-j316c-postinstall.sh --apply-bundle .`:

| Flag | What It Does |
| :--- | :--- |
| `--battery-limit 80` | Persists an 80% charge cap (60–100) via `macsmc-battery` udev rule |
| `--enable-hdr` | Enables opt-in Mini-LED HDR/EDR (`appledrm.panel_hdr=1`) |
| `--xdr-1000nit` | Installs the bundled `t6001-j316c-1000nit.dtb` to unlock 1000-nit sustained XDR brightness (default is stock 500 nits) |
| `--deep-sleep-test` | Adds `apple_sleep.deep=1` (*dry-run only*) for interactive S2R testing; leave off for everyday use |
| `--no-als-brightness` | Skips installing/enabling automatic ambient-light screen brightness |

Example with HDR, 1000-nit XDR, and an 80% charge limit:

```bash
sudo ./m1max-j316c-postinstall.sh --apply-bundle . --enable-hdr --xdr-1000nit --battery-limit 80
```

#### One-Command Rollback

Every run saves an automatic timestamped backup under `/root/aurora-j316c-backup/`. To revert at any time:

```bash
sudo ./rollback.sh --list
sudo ./rollback.sh
```

---

## What's Inside the `v1.0.0` Bundle

- **Pre-Built Kernel (`7.4.0-j316c-m1max-1+`)** — `aurora-silicon/linux` `upstream/main` + 7 curated M1 Max daily-driver & battery PRs:
  - `#7347` — Bluetooth (`hci_bcm4377`) `s2idle` D3hot quiesce when no wake sources are armed (alongside merged `#9054`)
  - `#9045` — Wi-Fi (`brcmfmac`) `ps_nap` idle TX burst tuning
  - `#7641` — `apple-soc` cpufreq idle wake & `verify_timer` reduction
  - `#7636` — DCP display IOMFB RTKit early-ring message batching for 120 Hz ProMotion & external displays
  - `#9014` — `macsmc` hwmon/fan/guard read caching & thermal `set_trips` gating
  - `#9064` — `user4k` / FEX fast memory teardown
  - `#8721` — USB4 / Thunderbolt 4 XDomain & `tbnet` security hardening
  - Includes both stock `t6001-j316c.dtb` (500 nits) and optional `t6001-j316c-1000nit.dtb` (1000 nits).
- **Pre-Built ARM64 Mesa Borealis** — `aurora-silicon/mesa` `upstream/aurora-wip` (`hk` Vulkan + Gallium/Zink, including `#5021` + `#5025`, verified `PT_TLS <= 128B` for Flatpak & FEX compatibility), deployed atomically to `/opt/aurora-mesa` and any installed Flatpak GL extensions.
- **Adaptive Brightness (`aurora-als-brightness`)** — Pre-built ARM64 daemon pinned to T6001 efficiency cores (`CPUs 0-1`), driving the built-in notch ambient light sensor (`aop-sensors-als`) with smooth curves and zero-jump startup. Configurable in `/etc/aurora-als-brightness.conf`.
- **Daily-Driver & Battery Polish** — Safe `s2idle` defaults, `brcmfmac.roamoff=1`, `user4k=on`, `wkdm` zswap (`max_pool_percent=35`), low-wakeup NVMe writeback sysctls, `logind` lid/power-key suspend, SEP sleep ordering, optional battery charge cap, and `speakerguardd` v2 / `AID9` 6-speaker protection checks.

---

## Honest Notes & Known Caveats

### Sleep (`s2idle` vs Experimental `deep` S2R)
- **`s2idle` is the default** and wakes reliably every time (combined with BT D3hot `#7347`, Wi-Fi `ps_nap` `#9045`, and cpufreq unpark deferral `#7641`).
- Upstream `drivers/soc/apple/sleep.c` still marks **`t6001_sleep_soc.untested = true`**, because full deep S2R has not yet been validated across real T6001 hardware.
- Passing `--deep-sleep-test` only sets `apple_sleep.deep=1` (safe dry-run mode that walks the suspend/resume path without committing SoC power-down). Do not enable `apple_sleep.untested_commit=1` for unattended daily lid-close use unless you have tested your machine interactively with `aurora-sleep-test`.

### Touch ID Calibration
- Your Touch ID sensor calibration (`mesacal-j316c.bin`) is unique to your Mac's factory hardware and cannot be redistributed.
- Upstream also notes that `J316c` Touch ID DT wiring was derived from `J314s`/`J316s` and remains lightly tested.
- To set it up:
  1. Boot macOS and extract `mesacal-j316c.bin` using `extract-mesa-calibration`.
  2. Copy it to `/lib/firmware/apple/mesacal-j316c.bin` on Aurora Linux.
  3. Reboot and enroll your fingerprint with `fprintd-enroll`.

---

## Repository Contents & Rebuilding from Source

If you want to inspect the audit, verify PR stack mergeability, or rebuild your own bundle:

- [`FRIEND-QUICKSTART.md`](FRIEND-QUICKSTART.md) — End-user quickstart shipped inside the release tarball.
- [`M1MAX-AUDIT.md`](M1MAX-AUDIT.md) — Full `J316c` hardware matrix, S2R ground truth, and PR audit.
- [`manifest.json`](manifest.json) — Machine-readable board spec, bootargs, PR tiers, and M4/M5/M6/TouchBar exclusion guard list.
- [`scripts/`](scripts/) — `m1max-j316c-bootstrap.sh`, `m1max-j316c-postinstall.sh`, and `rollback.sh`.
- [`package.blood`](package.blood) & [`src/`](src/) — Blood CLI (`m1max-installer`) for inspecting plans, running `git merge-tree --write-tree` checks, and generating custom overlay builds.

```bash
# Build and test the Blood CLI
blood test
blood check
blood lint
blood build -o m1max-installer

# Inspect the J316c plan or verify local Linux/Mesa checkouts
./m1max-installer plan
./m1max-installer verify-stack --linux-repo /path/to/linux --mesa-repo /path/to/mesa
./m1max-installer build-overlay --dry-run --enable-hdr --xdr-1000nit
```

## License

MIT — see [`LICENSE`](LICENSE).
