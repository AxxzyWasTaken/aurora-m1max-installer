# M1 Max 16-inch MacBook Pro (`J316c` / `T6001`, `G13C` GPU) — Aurora Support Audit

**Date:** 2026-12-29
**Baseline Audited:**
- `aurora-installer` (`macOS/scripts/supported-models.json`, `NativeInspectionPolicySource.swift`, `FirmwareBundlePlanner.swift`, `MacOSStubCatalog.swift`)
- `aurora-silicon/linux` `upstream/main` @ `8d0c39ffc7e85`
- `aurora-silicon/mesa` `upstream/aurora-wip` @ `fee39ac793aa`
- All 44 open `aurora-silicon/linux` PRs and 3 open `aurora-silicon/mesa` PRs by `AxxzyWasTaken`

---

## 1. Executive Verdict: Does Stock `aurora-installer` Give an M1 Max 16" Everything?

**Short answer: Almost everything works out of the box — M1 Max 16" (`J316c`) is a first-class, non-caution supported laptop in `aurora-installer` — EXCEPT for five concrete gaps/opt-ins that a daily driver should know about upfront:**

1. **Deep Sleep (S2R `deep`) is DISABLED by default on `T6001` (`s2idle` is the default).**
   Unlike T6000 (M1 Pro) and T8103 (M1), `drivers/soc/apple/sleep.c` marks `t6001_sleep_soc.untested = true` and refuses `apple,sleep-tested` in DT because no T6001 has yet been validated through full S2R cycles. Stock M1 Max uses **`s2idle`** (which wakes reliably and keeps Wi-Fi/BT/NVMe/DCP happy, though standby battery drain is higher than `deep`). See Section 3 for the exact S2R ground truth and safe testing flags.
2. **Touch ID (`&sep` + `&mesa`) is wired in DT as untested on `J316c` and needs per-machine factory calibration.**
   `t6001-j316c.dts` carries an explicit upstream note that J316c's own platform DT was derived from J314s/J316s and is still untested. Per-device `apple/mesacal-j316c.bin` cannot be redistributed and must be extracted from macOS (`extract-mesa-calibration`), alongside `aurora-sep.service`, `aurora-touchid-rearm`, and `HandlePowerKey=suspend` in `logind`.
3. **Display HDR/EDR and 1000-nit sustained XDR brightness are gated off by default.**
   120 Hz ProMotion works out of the box, but SDR brightness is capped at `500 nits` (`apple,max-brightness = <500>` in `t600x-j314-j316-aurora.dtsi`), and panel HDR/EDR (`dcp_edr_prepare_v13_5()`) is opt-in via `appledrm.panel_hdr=1`.
4. **Ambient-light auto-brightness (`aurora-als-brightness`) is not bundled by default.**
   The kernel exposes `aop-sensors-als` with extracted `apple/aop-als-cal.bin`, so `aurora-als-brightness` works natively once installed/enabled, alongside `aurora-kbd-light` for keyboard backlighting.
5. **6 open cross-platform Linux PRs + 1 open Mesa `hk` PR (plus 2 rebase-needed Linux PRs, notably BCM4377 `s2idle` D3hot `#7347`) are not yet merged into stock images.**
   These deliver measurable daily-driver wins in `user4k`/FEX teardown (`#9064`), BCM4387 Wi-Fi idle power (`#9045`), `macsmc` polling efficiency (`#9014`), USB4/Thunderbolt security (`#8721`), `apple-soc` cpufreq idle wakes (`#7641`), DCP RTKit batching (`#7636`), and Borealis `hk` Vulkan CPU overhead (`mesa#5020`).

---

## 2. Complete Subsystem Matrix: Stock `aurora-installer` vs Custom J316c Overlay

| Subsystem | Hardware on `J316c` / `T6001` | Stock `aurora-installer` (13.5 stub) | Custom J316c Overlay / Post-Install | Upstream Caveats / Honest Ground Truth |
| :--- | :--- | :--- | :--- | :--- |
| **Installer & Boot Stub** | `apple,j316c`, `T6001`, min macOS `12.0` | **Supported (no stage1 caution)**; installs macOS `13.5` (`22G74`) stub, `m1n1` + `U-Boot` + GRUB. Offers Fedora Remix, ALARM, NixOS, Debian, Omarchy. | Pre-flight `J316c` bootstrap + atomic overlay staging + timestamped rollback backups + `fsck.vfat`. | Stock installer handles partitioning and firmware extraction cleanly; always run stock stage 1 first. |
| **Sleep / Wake (S2R vs `s2idle`)** | `apple,t6001-sleep` (8× AMCC + South PMGR), `m1n1` EL2 | **`s2idle` default**; `deep` hidden because `t6001_sleep_soc.untested = true`. | Safe `s2idle` default + `sleep-aurora-sep.conf` + optional `--deep-sleep deep-dryrun` (`apple_sleep.deep=1`) and `aurora-sleep-test` guidance; tracks BT `s2idle` D3hot PR `#7347`. | **Genuine upstream gap:** T6001 deep S2R is implemented in code/DT but unvalidated on real T6001 silicon. Do not force `untested_commit=1` for unattended daily use until verified via `aurora-sleep-test`. |
| **GPU & 3D Graphics** | Apple `G13C` (24-core or 32-core M1 Max AGX2) | **`drm/asahi`** (module `aurora`, binds `apple,agx-t6001` on fw 13.5) + Mesa Borealis `hk` Vulkan + Gallium `aurora` / Zink + Flatpak GL + FEX guest overlay. | Adds Mesa `#5020` (shared `hk` pass-merge/pool CPU win). Optional `--include-exp272` tracks `drm_aurora` PRs (`#8720`, `#8747`, `#8751`, `#9063`) for 27.2-stub testers. | `drm/aurora` (`drm_aurora`) is **not** active on the stock 13.5 stub (requires 27.2 stub + `drm_aurora.g13_g14_support=1`). `drm/asahi` + Mesa `hk` is mature and full-featured on 13.5. |
| **Internal Display (16.2" Mini-LED)** | `apple,panel-j316`, `apple,panel-mini-led`, 120 Hz ProMotion, camera notch | **120 Hz ProMotion works** via `appledrm` (`dcp` fw 13.5); SDR capped at **500 nits**; panel HDR off by default. | Adds Linux `#7636` (IOMFB RTKit early-ring batching), optional `--enable-hdr` (`appledrm.panel_hdr=1`), and optional `--xdr-1000nit` DTB patch (`500 -> 1000` nits). | `dcp_edr_prepare_v13_5()` is present in `appledrm`; HDR on J316c is simply outside the auto-allowlist (`j414s/j516c/j714s/j716c` on fw 27.2). |
| **6-Speaker Audio + Mic + 3.5mm Jack** | `apple,j316-macaudio`, `AID9`, 6× `sn012776`/`tas2764` I2S/MCA (`2x 2W+1T`), `cs42l84` jack, `aop_audio` mic | **Works out of the box**; installer extracts `AID9` DSP tuning + per-unit `speaker-thiele-small` from pinned 27.2 IPSW; protected by `speakerguardd` v2 / `speakersafetyd`. | Verifies `AID9` tuning, `speakerguardd` v2 (`aurora-speaker-upgrade --check`), and PipeWire/WirePlumber speaker graph. | J316c uses `macaudio` (I2S/MCA), **not** M4's `aop_spkr`. Never bypass speaker protection (`speakerguardd`). |
| **Touch ID & SEP** | `&sep` + `&mesa` (SPI2, GPIO 196 pwr / 195 IRQ) | DT node present; userspace `aurora-sep`, `aurora-touchid-rearm`, `fprintd-aurora` available, but `mesacal-j316c.bin` is per-device factory data. | Checks `/lib/firmware/apple/mesacal-j316c.bin`, enables `aurora-sep.service` + `aurora-touchid-rearm.socket` + `aurora-touchid-boot.service`, configures `HandlePowerKey=suspend` + `sleep-aurora-sep.conf`. | **Upstream caveat:** `t6001-j316c.dts` explicitly marks J316c Touch ID as untested. Works once calibration matches; report any GPIO/SPI mismatch upstream. |
| **Wi-Fi & Bluetooth** | Broadcom BCM4387 (`pci14e4,4433` / `5f71`, board type `apple,madagascar`) | **Works out of the box**; installer extracts all 4 `madagascar` firmware blobs. Runtime PM D3hot (`#9054`) already merged in `upstream/main`. | Sets `brcmfmac.roamoff=1`, includes Wi-Fi `ps_nap` burst threshold PR `#9045`, verifies all 4 firmware files, tracks BT `s2idle` D3hot PR `#7347` (`--include-rebase`). | Adding `brcmfmac.roamoff=1` avoids roaming stalls on multi-AP networks. |
| **ALS & Keyboard Backlight** | `apple,t6000-aop-als` (`aop-sensors-als`) + `fpwm0` `kbd_backlight` | Extracted `apple/aop-als-cal.bin` + `aurora-kbd-light.service`; no auto-brightness daemon enabled by default. | Enables `aurora-kbd-light.service`, verifies `aop-sensors-als` IIO node, and optionally wires `aurora-als-brightness` daemon. | `aop-sensors-als` name matches `aurora-als-brightness` default config directly. |
| **Fans, Thermals & High Power Mode** | Dual SMC fans with 100°C `apple,fan-guard-keys` + `&clpc { apple,high-power-mode; }` | **Works out of the box**; High Power Mode enabled specifically for J316c in DT + `power-profiles-daemon`. | Includes `macsmc` hwmon/fan/guard caching PR `#9014` + `cpufreq` unpark PR `#7641` + optional `macsmc` battery charge-limit persistence (`--battery-limit`). | Fan hardware guard keys (`TCMz`, `Tg05`, `Tg0D`, `Tg0L`, `Tg0T`) remain active for thermal safety. |
| **USB4 / TB4, HDMI, SD Card, Webcam** | 3× USB4 (`atcphy0..2`), HDMI 2.0 (`dcpext0`/`atcphy3`), O2 Micro `pci17a0,9755` SD, `isp-imx558` webcam + privacy LED | **All work out of the box** (installer extracts `isp-imx558` firmware; SD card powered down cleanly on sleep via GPIO 26). | Adds USB4/Thunderbolt XDomain & `tbnet` hardening PR `#8721`. | HDMI 2.0 on T6001 is wired through `dcpext0` + `atcphy3` DP-to-HDMI; DP Alt Mode works on all 3 USB-C ports. |
| **Memory, 4K Compat & FEX** | 16K arm64 kernel + `user4k` + `zswap` (`wkdm`) | `user4k=on` shipped via `50-aurora-user4k.cfg` on Fedora/ALARM; `wkdm` built into kernel. | Ensures `user4k=on zswap.enabled=1 zswap.compressor=wkdm zswap.zpool=zsmalloc` and includes `user4k` teardown PR `#9064`. | `wkdm` is Apple Silicon's fast hardware-friendly swap compressor; `user4k` enables 4K x86/FEX apps without a separate 4K kernel. |

---

## 3. Sleep-to-RAM (S2R Deep Sleep) vs `s2idle` — Ground Truth on `T6001`

This is the single most important nuance for an M1 Max 16" daily driver:

### What is actually in `aurora-silicon/linux` (`upstream/main` @ `cd8b238473c1c`)
- **Device Tree (`t6001-j316c.dts` + `t6000-j314-j316-sleep.dtsi`):** `apple,t6001-sleep` is fully described, covering all 8 AMCC memory controller channels, South PMGR, DCP/IOMFB, NVMe/ANS2, DART, and SD card sleep-low GPIO 26.
- **GPU (`drivers/gpu/drm/asahi/hw/t600x.rs`):** `t6001` sets `sleep_restart: true` with the comment: *"Parked and restarted as on T6000. Its sleep controller is still untested."*
- **Sleep Driver (`drivers/soc/apple/sleep.c`):** `t6001_sleep_soc` explicitly sets **`.untested = true`**, and the DT binding explicitly forbids `apple,sleep-tested` on T6001 until real T6001 hardware completes full sleep/wake validation.
- **Module name & exact kernel parameters:** The built object is `apple-sleep.o`, so its kernel module parameter prefix is **`apple_sleep.*`** (not `apple_soc_sleep.*`):
  - **Default (stock):** `mem_sleep` is **`s2idle`** only. Closing the lid suspends CPU/peripherals cleanly via `s2idle` with reliable wake every time.
  - **`apple_sleep.deep=1`** (`--deep-sleep deep-dryrun`): Exposes `deep` in `/sys/power/mem_sleep` in **safe dry-run mode** (walks the full kernel suspend/resume path without committing the SoC power-down).
  - **`apple_sleep.deep=1 apple_sleep.untested_commit=1`** (`--deep-sleep deep-commit`): Actually commits T6001 deep S2R (keeps `apple_sleep.pmu_notes=1` enabled by default for crash forensics). **Only use this interactively with `aurora-sleep-test` first** — never assume unattended lid-close safety until your specific J316c passes repeated `aurora-sleep-test` cycles.
- **SEP ordering requirement:** `apple_sep` MUST be bound before any deep-sleep attempt (`sleep-aurora-sep.conf` with `After=aurora-sep.service`), otherwise deep sleep can refuse or misbehave.
- **Bluetooth & Wi-Fi in `s2idle`:**
  - Broadcom Wi-Fi (`brcmfmac`) already suspends cleanly and benefits from `#9045` (`ps_nap` burst threshold).
  - Broadcom Bluetooth (`hci_bcm4377`) already has runtime PM D3hot (`#9054`, merged in `upstream/main`). Open PR `#7347` (`fix/bat1-bcm4377-s2idle-quiesce`) additionally quiesces BT to D3hot during `s2idle` when no wake sources are armed; it currently needs a tiny test-file rebase in `drivers/bluetooth/hci_bcm4377_test.c` and is tracked in the `--include-rebase` tier.

### Daily-Driver Recommendation for Lid-Close Sleep
1. Keep **`s2idle`** as the default boot configuration (`--deep-sleep s2idle`) so closing the lid wakes 100% reliably with zero risk of losing work.
2. Install `sleep-aurora-sep.conf` and `aurora-touchid-rearm` so Touch ID re-arms cleanly on every wake.
3. If you want to help validate true low-drain `deep` S2R on your J316c, test interactively using `apple_sleep.deep=1` first, then one-shot `aurora-sleep-test` with `apple_sleep.untested_commit=1`.

---

## 4. Curated Open `AxxzyWasTaken` PR Audit (44 Linux + 3 Mesa PRs)

All mergeability results below were verified via read-only `git merge-tree --write-tree` against `upstream/main` (`cd8b238473c1c`) and `upstream/aurora-wip` (`fee39ac793aa`).

### 4.1 Included by Default — Linux (`default` tier: 7 PRs, ALL CLEAN cumulatively)

| PR | Branch | Commits | `git merge-tree` | Why Included for M1 Max (`J316c`) |
| :---: | :--- | :---: | :---: | :--- |
| `#9064` | `pr/mm-user4k-inline-owner-free` | 1 | CLEAN (indiv + stack) | Drops non-final `anon_vma` refs inline and reclaims empty subpage PMD PTEs — speeds up `user4k`/FEX workloads on all 16K Apple Silicon kernels. |
| `#9045` | `pr/brcmfmac-ps-nap-tiers` | 1 | CLEAN (indiv + stack) | Raises `brcmfmac` `ps_nap` TX fast-wake burst threshold to 5 frames — improves BCM4387 (`apple,madagascar`) idle Wi-Fi power. |
| `#9014` | `pr/t6041-smc-hwmon-pmgr` | 3 | CLEAN (indiv + stack) | Caches `macsmc` electrical/fan/guard reads and gates thermal `set_trips` across all Apple Silicon Macs (its T6041 SPMI auto-pm guard is strictly compat-gated and inert on T6001). |
| `#8721` | `fix/thunderbolt-untrusted-router-safety` | 2 | CLEAN (indiv + stack) | Bounds USB4/Thunderbolt XDomain property DAG amplification and hardens `tbnet` RX/TX across all 3 J316c TB4 ports. |
| `#7641` | `bat15/cpufreq-defer-unpark-verify-cancel` | 3 | CLEAN (indiv + stack) | Defers `apple-soc` cluster unpark past IRQ-only idle wakes and cancels redundant `verify_timer` wakes. |
| `#7636` | `bat15/dcp-iomfb-rx-early-ring` | 2 | CLEAN (indiv + stack) | Batches DCP IOMFB RTKit RX messages via `recv_message_early` ring in shared `dcp-rtkit` code (benefits J316c 120 Hz ProMotion and external DP/HDMI). |
| `#7347` | `fix/bat1-bcm4377-s2idle-quiesce` | 3 | CLEAN (indiv + stack) | Quiesces Bluetooth to D3hot in `s2idle` without wake sources (rebased onto `upstream/main` with open-ring D3hot guard). |

### 4.2 Mesa Baseline (`upstream/aurora-wip` @ `fee39ac793aa`)

Clean `upstream/aurora-wip` already ships `#5021` + `#5025` Borealis `hk` Vulkan CPU hot-path wins for G13C. `#5020` is tracked in `--include-rebase` pending its updated head.

### 4.3 Opt-In: Applicable M1 Max PRs Needing Rebase (`--include-rebase`: 1 Linux + 1 Mesa PR)

| PR | Branch | Status | Notes |
| :---: | :--- | :---: | :--- |
| `#8702` | `pr/drm-aurora-isolation-va-bounds` | CONFLICT (`resources.rs`) | Hardens `drm/asahi/gem.rs` (`HAS_DUMB_BUFFERS` gating) and `drm/aurora` VA bounds; opt-in after rebase. |
| `mesa#5020` | `perf/hk-draw-desc-hotpath` | Pending head update | Shared Borealis `hk` Vulkan pass-merge/pool CPU optimization; opt-in pending freshly pushed head. |

### 4.4 Opt-In: Experimental macOS 27.2 Stub + `drm_aurora` Stack (`--include-exp272`: 4 Linux + 1 Mesa PR)

Only relevant if you manually switch J316c off the stock 13.5 stub to a 27.2 stub with `drm_aurora.g13_g14_support=1`:
- **Linux (all 4 CLEAN locally):** `#8720` (UAT VM teardown UAF fix), `#8747` (multi end-timestamp copies), `#8751` (skip unused timeline `inner_chain`), `#9063` (narrow metadata WC clear & coalesce `StampSlot` locks).
- **Mesa (DRAFT + CONFLICT in `test-aurora-submit.c`):** `#4854` (`DRM_AURORA_FEAT_END_TIMESTAMP_COPIES` counterpart to Linux `#8747`).

### 4.5 Relevant Open Distro & Userspace PRs by `AxxzyWasTaken` (Informational)

These live outside `linux` and `mesa` and also improve M1 Max 16" video playback / gaming once merged into distro repos:
- **Fedora (`fedora-aurora`):** `#1220` (KWin YCbCr/underlay), `#1221` (Firefox Wayland video layers)
- **ALARM (`alarm-aurora`):** `#1073` (KWin), `#1074` (Firefox), `#1075` (Mutter YCbCr)
- **Debian (`debian-aurora`):** `#464`, `#465`
- **Ubuntu (`ubuntu-aurora`):** `#169`, `#170`
- **NixOS (`nixos-aurora`):** `#755`
- **Wine (`aurora-silicon/wine`):** `#3` (ARM64 `ntdll` WFxT / alert spin efficiency)

### 4.6 Explicitly Excluded PRs (32 Linux + 1 Mesa — M4/M5/M6/TouchBar-Only)

These are **enforced out** by `manifest.json` and `m1max-installer`'s manifest validator so M4/M5/M6-specific changes cannot leak into an M1 Max build:
- **T6041 / T6040 / M4-only (18 Linux PRs):** `#6841`, `#7409`, `#7426`, `#7536`, `#7539`, `#7628`, `#7631`, `#7632`, `#7633` (DT opt-in only on 8 `t6041-j616c.dts` domains), `#7634`, `#7637`, `#7645`, `#8645`, `#8689`, `#8883`, `#9015`, `#9021`, `#9023`.
- **G17P / SKSM 26B123 `drm_aurora`-only (10 Linux PRs):** `#7177`, `#7362`, `#7363`, `#7469`, `#7470`, `#7535`, `#8791`, `#9060`, `#9061`, `#9062`.
- **M6 / T8152-only (1 Linux PR):** `#7242`.
- **M4+ `aop_spkr`-only (1 Linux PR):** `#9059` (J316c uses `macaudio` I2S/MCA, not `aop_spkr`).
- **Touch Bar (`J293`) only (2 Linux PRs):** `#7196`, `#7197` (16" M1 Max has physical function keys).
- **Mesa G17P / AGX3-only (1 Mesa PR):** `#5022`.

---

## 5. Recommended Workflow for an M1 Max 16" (`J316c`) Install

1. **Stage 1 (macOS):** Run `scripts/m1max-j316c-bootstrap.sh --mode macos` to verify `J316c` hardware, macOS >= 12.0, and free APFS space, then run stock `aurora-installer` (installs the 13.5 stub, `m1n1`, `U-Boot`, extracted `madagascar` Wi-Fi/BT, `AID9` speaker tuning, ALS cal, and `isp-imx558` firmware).
2. **Optional Custom Overlay Build (on build host or on the M1 Max):**
   - Inspect plan & verify clean git merges:
     `./m1max-installer plan`
     `./m1max-installer verify-stack`
   - Build self-contained overlay bundle (`tar.zst`):
     `./m1max-installer build-overlay --enable-hdr` (add `--xdr-1000nit` if you want sustained 1000-nit SDR; add `--dry-run` first to review exact commands).
3. **Stage 2 (First boot into Aurora Linux on J316c):**
   - Run `sudo scripts/m1max-j316c-postinstall.sh --apply-overlay <bundle.tar.zst> --enable-hdr --battery-limit 80` (or `--dry-run` first).
   - Extract `apple/mesacal-j316c.bin` if enabling Touch ID, enroll fingerprints via `fprintd-enroll`, and reboot into the new kernel + daily-driver configuration.
