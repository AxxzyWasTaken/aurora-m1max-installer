#!/usr/bin/env bash
# M1 Max 16-inch MacBook Pro (J316c / T6001) Aurora Installer Bootstrap
#
# Runs J316c pre-flight checks on macOS (or Linux) and chains cleanly between:
#   Stage 1 (macOS): Stock aurora-installer (13.5 / 22G74 stub, m1n1, U-Boot, firmware extraction)
#   Stage 2 (Linux): m1max-j316c-postinstall.sh --apply-bundle . (or --apply-overlay PATH)
#
# Usage:
#   m1max-j316c-bootstrap.sh [--mode auto|macos|linux] [--bundle DIR] [--overlay PATH] [--dry-run] [--postinstall-args "..."]

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="auto"
BUNDLE_DIR=""
OVERLAY=""
DRY_RUN=0
POSTINSTALL_ARGS=""
INSTALLER_URL="https://aurorasilicon.org"

log()  { printf '[j316c-bootstrap] %s\n' "$*"; }
warn() { printf '[j316c-bootstrap] WARN: %s\n' "$*" >&2; }
die()  { printf '[j316c-bootstrap] ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
  sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
  case "$1" in
    --mode) MODE="${2:-}"; shift 2 ;;
    --bundle) BUNDLE_DIR="${2:-}"; shift 2 ;;
    --overlay) OVERLAY="${2:-}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --postinstall-args) POSTINSTALL_ARGS="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown option: $1 (try --help)" ;;
  esac
done

if [ "$MODE" = "auto" ]; then
  case "$(uname -s)" in
    Darwin) MODE="macos" ;;
    Linux)  MODE="linux" ;;
    *) die "Unsupported OS '$(uname -s)'; pass --mode macos or --mode linux" ;;
  esac
fi

run_macos_stage1() {
  log "=== Stage 1: macOS Pre-Flight for M1 Max 16-inch (J316c / T6001) ==="

  if [ "$(uname -s)" = "Darwin" ]; then
    local model hw_target macos_ver
    model="$(sysctl -n hw.model 2>/dev/null || echo unknown)"
    hw_target="$(sysctl -n hw.target 2>/dev/null || echo unknown)"
    macos_ver="$(sw_vers -productVersion 2>/dev/null || echo unknown)"
    log "Detected macOS ${macos_ver} | hw.model=${model} | hw.target=${hw_target}"

    if ! printf '%s' "$hw_target" | grep -qi 'J316c'; then
      warn "hw.target '${hw_target}' does not look like J316c (M1 Max 16-inch, MacBookPro18,2)."
      warn "Double-check your hardware before applying a J316c-specific overlay."
    fi

    local major
    major="$(printf '%s' "$macos_ver" | cut -d. -f1)"
    if [[ "$major" =~ ^[0-9]+$ ]] && [ "$major" -lt 12 ]; then
      die "macOS ${macos_ver} is below the minimum supported 12.0 required by aurora-installer."
    fi
  else
    log "Non-macOS host (--mode macos): printing Stage 1 steps only."
  fi

  cat <<EOF

Next steps on macOS (J316c / T6001):
  1. Ensure at least 60 GB free APFS space and FileVault recovery key backed up.
  2. Run the official Aurora Installer (installs macOS 13.5 / 22G74 stub + extracts
     BCM4387 madagascar Wi-Fi/BT, AID9 6-speaker DSP tuning, ALS cal, and ISP webcam firmware):
       curl ${INSTALLER_URL} | sh
     (or run the native Aurora Installer.app from your aurora-installer build)
  3. Reboot and hold Power -> Options -> select Aurora Linux to finish Stage 1.
  4. Copy and unpack aurora-m1max-j316c-v1.tar.zst into Aurora Linux, then run Stage 2:
       sudo ./m1max-j316c-postinstall.sh --apply-bundle .
     Optional extras:
       --enable-hdr --xdr-1000nit --battery-limit 80

Notes specific to M1 Max 16" (J316c):
  - Default sleep mode is s2idle (reliable wake, Bluetooth D3hot + Wi-Fi ps_nap battery tuning).
    T6001 deep S2R is marked .untested=true upstream; opt in only for interactive testing with
    --deep-sleep-test.
  - Auto-brightness (aurora-als-brightness) is bundled and enabled automatically (pinned to
    T6001 E-cores 0-1, zero-jump startup).
  - For Touch ID, extract apple/mesacal-j316c.bin from macOS using extract-mesa-calibration.
EOF
}

run_linux_stage2() {
  log "=== Stage 2: Aurora Linux Post-Install for M1 Max 16-inch (J316c / T6001) ==="
  local post="${SCRIPT_DIR}/m1max-j316c-postinstall.sh"
  [ -x "$post" ] || die "Post-install script not executable: ${post}"

  local cmd=("$post")
  if [ -n "$BUNDLE_DIR" ]; then
    cmd+=(--apply-bundle "$BUNDLE_DIR")
  elif [ -n "$OVERLAY" ]; then
    cmd+=(--apply-overlay "$OVERLAY")
  elif [ -d "${SCRIPT_DIR}/kernel" ] || [ -d "${SCRIPT_DIR}/mesa" ]; then
    cmd+=(--apply-bundle "${SCRIPT_DIR}")
  fi
  [ "$DRY_RUN" -eq 1 ] && cmd+=(--dry-run)
  if [ -n "$POSTINSTALL_ARGS" ]; then
    # shellcheck disable=SC2206
    cmd+=($POSTINSTALL_ARGS)
  fi

  if [ "$DRY_RUN" -eq 1 ]; then
    log "DRY-RUN: invoking ${cmd[*]}"
    "${cmd[@]}"
  else
    if [ "$(id -u)" -ne 0 ]; then
      exec sudo "${cmd[@]}"
    else
      exec "${cmd[@]}"
    fi
  fi
}

case "$MODE" in
  macos) run_macos_stage1 ;;
  linux) run_linux_stage2 ;;
  *) die "Invalid --mode '${MODE}' (expected auto|macos|linux)" ;;
esac
