# Aurora M1 Max 16" (`J316c` / `T6001`) Installer Bundle

All-in-one daily-driver, battery-life, and Enclave iMessage bundle for the **16-inch MacBook Pro (M1 Max, 2021 — `J316c` / `T6001` / `G13C`)** running **Omarchy Mac** or **Aurora Linux**.

Everything in the [`v1.1.0` release bundle](https://github.com/AxxzyWasTaken/aurora-m1max-installer/releases/tag/v1.1.0) (`aurora-m1max-j316c-v1.1.tar.zst`) is pre-built for `aarch64` — no kernel, Mesa, Enclave, or daemon compilation on your laptop.

> **No Apple firmware included:** This repository and release contain zero Apple firmware or proprietary binaries. Your Mac's own firmware is extracted locally from macOS during Step 1 by the native installer.

---

## Quick Start (2 Steps)

### Step 1 — Install Linux from macOS (macOS 15+)

Ensure you have at least **60 GB** of free APFS space on macOS 15+ and keep your FileVault recovery key handy, then download and run a native macOS `.dmg` installer:

- **Recommended — Omarchy Mac (Arch + Hyprland):**
  Download **`Omarchy-Mac-Installer-2.4.2.dmg`** from [omarchy.org/#install](https://omarchy.org/#install) ([direct download](https://mac.omarchy.org/v1/installer/2.4.2/Omarchy-Mac-Installer-2.4.2.dmg)).
  Omarchy Mac uses Aurora under the hood (Aura bootloader + Apple Silicon firmware extraction for Wi-Fi/Bluetooth, 6-speaker DSP, ambient-light sensor, and webcam). Step 2 layers our custom M1 Max kernel, Mesa Borealis, Enclave iMessage, auto-brightness, and battery tuning cleanly right on top.
- **Other Distros (Fedora / Arch / Debian / Ubuntu / NixOS):**
  Download **`Aurora-Installer-0.2.0.dmg`** from [aurorasilicon.org/docs/download/](https://aurorasilicon.org/docs/download/).

After the `.dmg` finishes, reboot, hold the **Power** button until **Loading startup options** appears, select your new Linux volume, and complete the first-boot setup.

---

### Step 2 — Install the Pre-Built M1 Max Stack (One Command)

Open a terminal inside Omarchy Mac / Aurora Linux and run:

```sh
curl -fsSL https://raw.githubusercontent.com/AxxzyWasTaken/aurora-m1max-installer/main/install.sh | bash
```

With popular optional flags (1000-nit sustained XDR brightness + 80% battery charge cap):

```sh
curl -fsSL https://raw.githubusercontent.com/AxxzyWasTaken/aurora-m1max-installer/main/install.sh | bash -s -- --xdr-1000nit --battery-limit 80
```

Then **reboot**. Your stock distro kernel stays untouched as a fallback in Limine / GRUB (and on Aura Stage 1 >= 1.0.0b4, `update-m1n1` stages the updated DTB via one-shot `aura-try` with automatic fallback).

#### Optional Flags

Pass any combination of these flags after `bash -s --` (or directly to `sudo ./m1max-j316c-postinstall.sh --apply-bundle .`):

| Flag | What It Does |
| :--- | :--- |
| `--battery-limit 80` | Persists an 80% charge cap (60–100) via `macsmc-battery` udev rule |
| `--enable-hdr` | Enables opt-in Mini-LED HDR/EDR (`appledrm.panel_hdr=1`) |
| `--xdr-1000nit` | Installs the bundled `t6001-j316c-1000nit.dtb` to unlock 1000-nit sustained XDR brightness (default is stock 500 nits) |
| `--no-enclave` | Skips installing Enclave iMessage (`enclave-messages` + `imsg`) |
| `--no-als-brightness` | Skips installing/enabling automatic ambient-light screen brightness |
| `--deep-sleep-test` | Adds `apple_sleep.deep=1` (*dry-run only*) for interactive S2R testing; leave off for everyday use |
| `--dry-run` | Previews every action without modifying any files |

#### Manual Tarball Install (Alternative)

```bash
curl -LO https://github.com/AxxzyWasTaken/aurora-m1max-installer/releases/download/v1.1.0/aurora-m1max-j316c-v1.1.tar.zst
curl -LO https://github.com/AxxzyWasTaken/aurora-m1max-installer/releases/download/v1.1.0/aurora-m1max-j316c-v1.1.tar.zst.sha256
sha256sum -c aurora-m1max-j316c-v1.1.tar.zst.sha256

mkdir -p aurora-m1max-j316c-v1.1
tar --zstd -xf aurora-m1max-j316c-v1.1.tar.zst -C aurora-m1max-j316c-v1.1
cd aurora-m1max-j316c-v1.1

# Optional dry-run preview first:
./m1max-j316c-postinstall.sh --apply-bundle . --dry-run

# Apply:
sudo ./m1max-j316c-postinstall.sh --apply-bundle .
```

#### One-Command Rollback

Every run saves an automatic timestamped backup under `/root/aurora-j316c-backup/`. To revert kernel configs, Mesa activation, Enclave, and services cleanly at any time:

```bash
sudo ./rollback.sh --list
sudo ./rollback.sh
```

---

## What's Inside the `v1.1.0` Bundle

- **Pre-Built Kernel (`7.4.0-j316c-m1max-1+`)** — `aurora-silicon/linux` `upstream/main` + 7 curated M1 Max daily-driver & battery PRs:
  - `#7347` — Bluetooth (`hci_bcm4377`) `s2idle` D3hot quiesce when no wake sources are armed (alongside merged `#9054`)
  - `#9045` — Wi-Fi (`brcmfmac`) `ps_nap` idle TX burst tuning
  - `#7641` — `apple-soc` cpufreq idle wake & `verify_timer` reduction
  - `#7636` — DCP display IOMFB RTKit early-ring message batching for 120 Hz ProMotion & external displays
  - `#9014` — `macsmc` hwmon/fan/guard read caching & thermal `set_trips` gating
  - `#9064` — `user4k` / FEX fast memory teardown
  - `#8721` — USB4 / Thunderbolt 4 XDomain & `tbnet` security hardening
  - Includes both stock `t6001-j316c.dtb` (500 nits) and optional `t6001-j316c-1000nit.dtb` (1000 nits).
- **Omarchy Mac & Multi-Bootloader Support** — Automatically detects and configures Aura Stage-2 (`update-m1n1` + one-shot `aura-try`), Omarchy/Aurora **Limine** (`aurora-limine-update`, `omarchy-mac-boot-update`, `limine.conf`), **GRUB**, **BLS / systemd-boot**, and direct **Aura `stage2-el2.bin`**, building the matching initramfs (`mkinitcpio` / `dracut` / `update-initramfs`) and preserving your stock kernel for instant fallback.
- **Pre-Built ARM64 Mesa Borealis** — `aurora-silicon/mesa` `upstream/aurora-wip` (`hk` Vulkan + Gallium/Zink, including `#5021` + `#5025`, verified `PT_TLS <= 128B` and `GLIBC <= 2.38`), deployed atomically to `/opt/aurora-mesa` and Flatpak GL extensions, and activated cleanly for Hyprland/Wayland & Vulkan apps (`/etc/ld.so.conf.d/00-aurora-mesa.conf`, `/etc/environment.d/60-aurora-mesa.conf`, `/etc/vulkan/icd.d/00-aurora_icd.aarch64.json`) after verifying `ldd` linkage.
- **Enclave iMessage (`enclave-messages` + `imsg`)** — Native Rust iMessage desktop app + CLI (`AxxzyWasTaken/enclave-messages` `main` `d33e724`), installed to `/usr/local/bin/{enclave-messages,imsg}` with `.desktop` launcher entry and user background sync daemon (`/usr/lib/systemd/user/enclave-messages.service`). Launch **Enclave** from your app launcher to sign in, or pass `--no-enclave` to skip.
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
  2. Copy it to `/lib/firmware/apple/mesacal-j316c.bin` on Linux.
  3. Reboot and enroll your fingerprint with `fprintd-enroll`.

---

## Repository Contents & Rebuilding from Source

- [`install.sh`](install.sh) — One-line verified downloader & launcher for `v1.1.0`.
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
