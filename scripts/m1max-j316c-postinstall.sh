#!/usr/bin/env bash
# M1 Max 16-inch MacBook Pro (J316c / T6001) Aurora Linux Post-Install & Bundle Applier
#
# Configures a smooth, long-battery daily-driver environment on J316c (Omarchy Mac, Arch/ALARM,
# Fedora Aurora, Debian/Ubuntu Aurora, and direct Aura Stage-2 EL2 setups):
#   - Hardware guard (apple,j316c DT compatible check)
#   - Pre-built kernel + DTB (stock 500-nit or optional 1000-nit XDR) + modules.tar.zst + initramfs
#   - Auto-detects Aura Stage-2 (update-m1n1 / one-shot aura-try), Omarchy/Aurora Limine, GRUB,
#     BLS/systemd-boot, and direct Aura stage2-el2.bin without overwriting the fallback kernel
#   - Pre-built ARM64 Mesa Borealis (hk Vulkan + Gallium/Zink) with fail-safe activation for
#     Hyprland/Wayland, Vulkan ICD, and Flatpak GL extensions
#   - Bundled Enclave iMessage client (enclave-messages + imsg + desktop entry + user daemon)
#   - Bundled aurora-als-brightness daemon (pinned to T6001 E-cores 0-1, zero-jump startup)
#   - Timestamped rollback backups (/root/aurora-j316c-backup/<tag>) + --rollback restore
#   - Battery & standby polish: safe s2idle default, zswap (wkdm, max_pool_percent=35),
#     brcmfmac.roamoff=1, sysctl writeback/swappiness tuning, logind lid/power suspend,
#     sleep-aurora-sep ordering, optional macsmc battery charge limit (e.g. 80%)
#   - Speaker safety & AID9 check (speakerguardd v2 / speakersafetyd)
#   - Touch ID / SEP setup (mesacal-j316c.bin check + extraction prompt, aurora-sep, rearm)
#
# Usage:
#   sudo m1max-j316c-postinstall.sh [OPTIONS]
#
# Options:
#   --apply-bundle DIR          Apply an unpacked aurora-m1max-j316c-* release directory (e.g. ".")
#   --apply-overlay PATH        Apply a packed aurora-m1max-j316c-*.tar.zst release archive
#   --rollback DIR              Restore files from a previous /root/aurora-j316c-backup/<tag>
#   --enable-hdr                Add appledrm.panel_hdr=1 (opt-in Mini-LED HDR/EDR)
#   --xdr-1000nit               Install the 1000-nit patched t6001-j316c-1000nit.dtb (default: stock 500-nit)
#   --deep-sleep-test           Add apple_sleep.deep=1 (dry-run only; interactive testing, never untested_commit)
#   --deep-sleep-dryrun         Alias for --deep-sleep-test
#   --battery-limit PCT         Persist macsmc battery charge limit (60-100, e.g. 80)
#   --enable-als-brightness     Install/enable aurora-als-brightness (default: auto when bundled)
#   --no-als-brightness         Skip installing/enabling aurora-als-brightness
#   --enable-enclave            Install/enable Enclave iMessage + imsg (default: auto when bundled)
#   --no-enclave                Skip installing Enclave iMessage + imsg
#   --esp-mount PATH            Override EFI System Partition mountpoint (default: auto-detect)
#   --dry-run                   Print all actions and checks without modifying the system
#   --force                     Bypass apple,j316c DT compatible check (testing only)
#   -h, --help                  Show this help

set -euo pipefail

BUNDLE_DIR=""
OVERLAY_PATH=""
ROLLBACK_DIR=""
ENABLE_HDR=0
XDR_1000NIT=0
DEEP_SLEEP_TEST=0
BATTERY_LIMIT=""
ALS_MODE="auto"
ENCLAVE_MODE="auto"
ESP_MOUNT=""
DETECTED_ESP=""
DRY_RUN=0
FORCE=0
TAG="j316c-$(date +%Y%m%d-%H%M%S)"
BACKUP_ROOT="/root/aurora-j316c-backup"
BACKUP_DIR="${BACKUP_ROOT}/${TAG}"
TMP_EXTRACT=""
INSTALLED_KREL=""
INSTALLED_IMAGE_GZ=""
INSTALLED_DTB_SRC=""
INSTALLED_INITRD=""

log()  { printf '[j316c-postinstall] %s\n' "$*"; }
warn() { printf '[j316c-postinstall] WARN: %s\n' "$*" >&2; }
die()  { printf '[j316c-postinstall] ERROR: %s\n' "$*" >&2; exit 1; }

cleanup() {
  if [ -n "$TMP_EXTRACT" ] && [ -d "$TMP_EXTRACT" ]; then
    rm -rf "$TMP_EXTRACT"
  fi
}
trap cleanup EXIT

run_cmd() {
  if [ "$DRY_RUN" -eq 1 ]; then
    printf '  DRY-RUN: %s\n' "$*"
  else
    "$@"
  fi
}

usage() {
  sed -n '2,41p' "$0" | sed 's/^# \{0,1\}//'
}

while [ $# -gt 0 ]; do
  case "$1" in
    --apply-bundle) BUNDLE_DIR="${2:-}"; shift 2 ;;
    --apply-overlay) OVERLAY_PATH="${2:-}"; shift 2 ;;
    --rollback) ROLLBACK_DIR="${2:-}"; shift 2 ;;
    --enable-hdr) ENABLE_HDR=1; shift ;;
    --xdr-1000nit) XDR_1000NIT=1; shift ;;
    --deep-sleep-test|--deep-sleep-dryrun) DEEP_SLEEP_TEST=1; shift ;;
    --battery-limit) BATTERY_LIMIT="${2:-}"; shift 2 ;;
    --enable-als-brightness) ALS_MODE="enable"; shift ;;
    --no-als-brightness) ALS_MODE="disable"; shift ;;
    --enable-enclave) ENCLAVE_MODE="enable"; shift ;;
    --no-enclave) ENCLAVE_MODE="disable"; shift ;;
    --esp-mount) ESP_MOUNT="${2:-}"; shift 2 ;;
    --dry-run) DRY_RUN=1; shift ;;
    --force) FORCE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "Unknown option: $1 (try --help)" ;;
  esac
done

if [ -n "$BUNDLE_DIR" ] && [ -n "$OVERLAY_PATH" ]; then
  die "Specify only one of --apply-bundle or --apply-overlay"
fi

if [ -n "$BATTERY_LIMIT" ]; then
  if ! [[ "$BATTERY_LIMIT" =~ ^[0-9]+$ ]] || [ "$BATTERY_LIMIT" -lt 60 ] || [ "$BATTERY_LIMIT" -gt 100 ]; then
    die "--battery-limit must be an integer between 60 and 100 (got '$BATTERY_LIMIT')"
  fi
fi

# --- Hardware guard ---
check_hardware() {
  local compat_file="/proc/device-tree/compatible"
  if [ ! -r "$compat_file" ]; then
    if [ "$DRY_RUN" -eq 1 ] || [ "$FORCE" -eq 1 ]; then
      warn "No /proc/device-tree/compatible (continuing because --dry-run or --force is set)"
      return 0
    fi
    die "Not running on a Device Tree arm64 kernel (/proc/device-tree/compatible missing). Use --force to override."
  fi
  if ! tr '\0' '\n' < "$compat_file" | grep -qx 'apple,j316c'; then
    local found
    found="$(tr '\0' ', ' < "$compat_file")"
    if [ "$DRY_RUN" -eq 1 ] || [ "$FORCE" -eq 1 ]; then
      warn "Board compatible is '${found}' (expected apple,j316c); continuing due to --dry-run/--force"
      return 0
    fi
    die "Refusing to run on non-J316c hardware (found: ${found}). Use --force only if you know what you are doing."
  fi
  log "Hardware verified: Apple MacBook Pro 16-inch M1 Max (apple,j316c / T6001)"
}

require_root() {
  if [ "$DRY_RUN" -eq 0 ] && [ "$(id -u)" -ne 0 ]; then
    die "Must be run as root (try sudo $0 ...)"
  fi
}

# --- ESP auto-detection ---
detect_esp_mount() {
  if [ -n "$ESP_MOUNT" ]; then
    DETECTED_ESP="$ESP_MOUNT"
    return 0
  fi

  local cand
  for cand in /boot/efi /efi /boot /mnt/esp; do
    if [ -d "$cand/aurora" ] || [ -d "$cand/m1n1" ] || [ -f "$cand/limine.conf" ] || [ -d "$cand/EFI" ]; then
      DETECTED_ESP="$cand"
      return 0
    fi
  done

  if command -v findmnt >/dev/null 2>&1; then
    while IFS= read -r mnt; do
      [ -n "$mnt" ] || continue
      if [ -d "$mnt/aurora" ] || [ -d "$mnt/m1n1" ] || [ -d "$mnt/EFI" ] || [ -f "$mnt/limine.conf" ]; then
        DETECTED_ESP="$mnt"
        return 0
      fi
    done < <(findmnt -rn -t vfat -o TARGET 2>/dev/null || true)
  fi

  DETECTED_ESP="/boot/efi"
}

backup_file() {
  local path="$1"
  local safe
  safe="$(printf '%s' "$path" | tr '/' '_')"
  if [ "$DRY_RUN" -eq 1 ]; then
    if [ -e "$path" ] || [ -L "$path" ]; then
      printf '  DRY-RUN: backup %s -> %s/%s\n' "$path" "$BACKUP_DIR" "$safe"
    else
      printf '  DRY-RUN: record new file %s in %s/created.list\n' "$path" "$BACKUP_DIR"
    fi
    return 0
  fi
  mkdir -p "$BACKUP_DIR"
  if [ -e "$path" ] || [ -L "$path" ]; then
    if [ ! -e "${BACKUP_DIR}/${safe}" ] && [ ! -L "${BACKUP_DIR}/${safe}" ]; then
      cp -a "$path" "${BACKUP_DIR}/${safe}"
      printf '%s\t%s\n' "$safe" "$path" >> "${BACKUP_DIR}/manifest.tsv"
    fi
  else
    if ! grep -Fqx "$path" "${BACKUP_DIR}/created.list" 2>/dev/null; then
      printf '%s\n' "$path" >> "${BACKUP_DIR}/created.list"
    fi
  fi
}

stop_user_enclave_service() {
  local target_user="${SUDO_USER:-}"
  [ -n "$target_user" ] && [ "$target_user" != "root" ] || return 0
  local uid
  uid="$(id -u "$target_user" 2>/dev/null || true)"
  [ -n "$uid" ] || return 0
  if [ -S "/run/user/${uid}/bus" ] && command -v systemctl >/dev/null 2>&1; then
    run_cmd sudo -u "$target_user" \
      XDG_RUNTIME_DIR="/run/user/${uid}" \
      DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/${uid}/bus" \
      systemctl --user disable --now enclave-messages.service >/dev/null 2>&1 || true
  fi
}

do_rollback() {
  local dir="$1"
  [ -d "$dir" ] || die "Rollback directory not found: ${dir}"
  if [ ! -f "${dir}/manifest.tsv" ] && [ ! -f "${dir}/created.list" ]; then
    die "Rollback metadata missing in ${dir}"
  fi
  detect_esp_mount
  log "Restoring files from ${dir}..."
  stop_user_enclave_service
  if [ -f "${dir}/manifest.tsv" ]; then
    while IFS=$'\t' read -r safe orig; do
      [ -n "$safe" ] && [ -n "$orig" ] || continue
      [ -e "${dir}/${safe}" ] || [ -L "${dir}/${safe}" ] || { warn "Missing backup artifact ${dir}/${safe}"; continue; }
      log "Restoring ${orig}"
      run_cmd mkdir -p "$(dirname "$orig")"
      run_cmd cp -a "${dir}/${safe}" "${orig}"
    done < "${dir}/manifest.tsv"
  fi
  if [ -f "${dir}/created.list" ]; then
    while IFS= read -r created; do
      [ -n "$created" ] || continue
      if [ -e "$created" ] || [ -L "$created" ]; then
        log "Removing newly created file ${created}"
        run_cmd rm -f "$created"
      fi
    done < "${dir}/created.list"
  fi
  if [ "$DRY_RUN" -eq 0 ]; then
    command -v ldconfig >/dev/null 2>&1 && ldconfig || true
    command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database /usr/local/share/applications >/dev/null 2>&1 || true
    command -v systemctl >/dev/null 2>&1 && systemctl daemon-reload || true
    regenerate_bootloader ""
  else
    printf '  DRY-RUN: run ldconfig, update-desktop-database, systemctl daemon-reload, and refresh bootloader\n'
  fi
  log "Rollback complete. Reboot to return to the previous configuration."
}

check_elf_arch() {
  local f="$1" expected="$2"
  command -v readelf >/dev/null 2>&1 || return 0
  local arch
  arch="$(readelf -h "$f" | awk '/Machine:/{$1=""; print $0}')"
  echo "$arch" | grep -qi "$expected" || die "ELF arch mismatch on ${f}: got '${arch}', expected '${expected}'"
}

check_pt_tls() {
  local f="$1"
  command -v readelf >/dev/null 2>&1 || return 0
  local has_static_tls=0
  if readelf -d "$f" 2>/dev/null | grep -q 'STATIC_TLS'; then
    has_static_tls=1
  fi
  local tls_hex
  tls_hex="$(readelf -lW "$f" | awk '/^[[:space:]]*TLS[[:space:]]/{print $6; exit}')"
  if [ -n "$tls_hex" ]; then
    local tls_dec=$((tls_hex))
    if [ "$has_static_tls" -eq 1 ]; then
      [ "$tls_dec" -le 128 ] || die "Refusing ${f}: STATIC_TLS PT_TLS=${tls_dec}B > 128B (breaks dlopen/FEX)"
      log "PT_TLS OK (STATIC_TLS): $(basename "$f") = ${tls_dec}B (<=128B)"
    else
      log "PT_TLS OK (dynamic TLS, no STATIC_TLS): $(basename "$f") = ${tls_dec}B"
    fi
  fi
}

install_atomic_file() {
  local src="$1" dst="$2" mode="${3:-0755}"
  backup_file "$dst"
  if [ "$DRY_RUN" -eq 1 ]; then
    if [ -L "$src" ]; then
      printf '  DRY-RUN: symlink %s -> %s\n' "$dst" "$(readlink "$src")"
    else
      printf '  DRY-RUN: install -m %s %s -> %s (atomic rename)\n' "$mode" "$src" "$dst"
    fi
  else
    mkdir -p "$(dirname "$dst")"
    if [ -L "$src" ]; then
      ln -sfn "$(readlink "$src")" "${dst}.new"
      mv -Tf "${dst}.new" "$dst"
      log "Linked ${dst} -> $(readlink "$src")"
    else
      install -m "$mode" -o root -g root "$src" "${dst}.new"
      mv -f "${dst}.new" "$dst"
      log "Installed ${dst}"
    fi
  fi
}

install_atomic_so() {
  local src="$1" dst="$2"
  [ -d "$(dirname "$dst")" ] || { log "Skip missing Mesa target dir: $(dirname "$dst")"; return 0; }
  install_atomic_file "$src" "$dst" 0755
}

compute_bootargs_extra() {
  local args="user4k=on brcmfmac.roamoff=1 zswap.enabled=1 zswap.compressor=wkdm zswap.zpool=zsmalloc zswap.max_pool_percent=35"
  if [ "$ENABLE_HDR" -eq 1 ]; then
    args="${args} appledrm.panel_hdr=1"
  fi
  if [ "$DEEP_SLEEP_TEST" -eq 1 ]; then
    args="${args} apple_sleep.deep=1"
  fi
  printf '%s\n' "$args"
}

merge_cmdline_tokens() {
  local base="$1" extra="$2"
  python3 - "$base" "$extra" <<'PY'
import sys
base_toks = sys.argv[1].split()
extra_toks = sys.argv[2].split()
out = []
seen = set()
for tok in base_toks + extra_toks:
    if tok in ("rootwait", "panic=0"):
        continue
    key = tok.split("=", 1)[0] if "=" in tok else tok
    if tok in seen:
        continue
    # Replace earlier value of the same tunable key from extra
    if tok in extra_toks and "=" in tok:
        out = [x for x in out if not (x.startswith(key + "="))]
    out.append(tok)
    seen.add(tok)
print(" ".join(out))
PY
}

stage_direct_aura_el2_trial() {
  local esp="$1" extra_args="$2"
  local stage2_base="${esp}/aurora/stage2-el2.bin"
  [ -f "$stage2_base" ] || return 1
  [ -n "$INSTALLED_KREL" ] && [ -f "$INSTALLED_IMAGE_GZ" ] && [ -f "$INSTALLED_DTB_SRC" ] || return 1

  local esp_dev esp_uuid root_src root_partuuid root_fstype
  esp_dev="$(findmnt -rn -o SOURCE --target "$esp" 2>/dev/null || true)"
  esp_uuid="$(blkid -s PARTUUID -o value "$esp_dev" 2>/dev/null || true)"
  root_src="$(findmnt -rn -o SOURCE / 2>/dev/null || true)"
  root_partuuid="$(blkid -s PARTUUID -o value "$root_src" 2>/dev/null || true)"
  root_fstype="$(findmnt -rn -o FSTYPE / 2>/dev/null || echo ext4)"

  if [ -z "$esp_uuid" ] || [ -z "$root_partuuid" ]; then
    warn "Could not resolve ESP/root PARTUUID for direct Aura stage2-el2.bin trial; skipping aura-try"
    return 1
  fi

  local tag="m1max"
  local rel_img="aurora/el2/Image-${tag}.gz"
  local rel_dtb="aurora/el2/t6001-j316c-${tag}.dtb"
  local rel_initrd="-"
  local rel_s2="aurora/stage2-el2-${tag}.bin"
  if [ -n "$INSTALLED_INITRD" ] && [ -f "$INSTALLED_INITRD" ]; then
    rel_initrd="aurora/el2/initrd-${tag}.img"
  fi

  local base_cmdline="root=PARTUUID=${root_partuuid} rootfstype=${root_fstype} rw rootdelay=5 console=tty0 no_console_suspend panic=10"
  if [ -r /proc/cmdline ]; then
    local live_extra
    live_extra="$(tr ' ' '\n' < /proc/cmdline | grep -E '^(rootflags=|cryptdevice=|rd\.luks)' | paste -sd' ' - || true)"
    [ -n "$live_extra" ] && base_cmdline="${base_cmdline} ${live_extra}"
  fi
  local full_cmdline
  full_cmdline="$(merge_cmdline_tokens "$base_cmdline" "$extra_args")"
  local boot_line="boot=${esp_uuid};${rel_img};${rel_dtb};${rel_initrd}"
  local args_line="chosen.bootargs=${full_cmdline}"

  log "Staging safe one-shot Aura Stage-2 EL2 trial (${rel_s2}) on ${esp} (daily stage2-el2.bin untouched)"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf '  DRY-RUN: stage %s/%s, %s/%s, initrd=%s\n' "$esp" "$rel_img" "$esp" "$rel_dtb" "$rel_initrd"
    printf '  DRY-RUN: compose %s/%s (STACKBOTboot= byte-verified) and arm %s/aura-try\n' "$esp" "$rel_s2" "$esp"
    printf '  DRY-RUN:   %s\n' "$boot_line"
    printf '  DRY-RUN:   %s\n' "$args_line"
    return 0
  fi

  mkdir -p "${esp}/aurora/el2"
  install_atomic_file "$INSTALLED_IMAGE_GZ" "${esp}/${rel_img}" 0644
  install_atomic_file "$INSTALLED_DTB_SRC" "${esp}/${rel_dtb}" 0644
  if [ "$rel_initrd" != "-" ]; then
    install_atomic_file "$INSTALLED_INITRD" "${esp}/${rel_initrd}" 0644
  fi

  backup_file "${esp}/${rel_s2}"
  python3 - "$stage2_base" "${esp}/${rel_s2}.new" "$boot_line" "$args_line" <<'PY'
import sys
base_path, out_path, boot_line, args_line = sys.argv[1:5]
raw = open(base_path, "rb").read()
idx = raw.rfind(b"STACKBOT")
if idx < 0:
    sys.exit("ERROR: stage2-el2.bin does not contain STACKBOT marker")
base = raw[:idx + len(b"STACKBOT")]
payload = f"{boot_line}\n{args_line}\n".encode("ascii")
out = base + payload
with open(out_path, "wb") as f:
    f.write(out)
verify = open(out_path, "rb").read()
tail = verify[idx:]
assert tail.startswith(b"STACKBOTboot="), f"bad STACKBOT tail: {tail[:24]!r}"
assert b"rootwait" not in tail, "rootwait forbidden in aura-try bootargs"
PY
  mv -f "${esp}/${rel_s2}.new" "${esp}/${rel_s2}"

  backup_file "${esp}/aura-try"
  printf 'armed\n%s\n' "$rel_s2" > "${esp}/aura-try.new"
  sync "${esp}/aura-try.new" 2>/dev/null || sync
  mv -f "${esp}/aura-try.new" "${esp}/aura-try"
  sync
  log "Armed one-shot ${esp}/aura-try -> ${rel_s2} (next reboot boots ${INSTALLED_KREL}; fallback stays stage2-el2.bin)"
  return 0
}

update_limine_conf_entry() {
  local conf="$1" esp="$2" extra_args="$3"
  [ -f "$conf" ] && [ -n "$INSTALLED_KREL" ] || return 1
  [ -f "/boot/vmlinuz-${INSTALLED_KREL}" ] && [ -f "/boot/initramfs-${INSTALLED_KREL}.img" ] || return 1

  local dst_dir="${esp}/Aurora/m1max/${INSTALLED_KREL}"
  local rel_prefix="/Aurora/m1max/${INSTALLED_KREL}"
  local base_cmdline=""
  if [ -r /proc/cmdline ]; then
    base_cmdline="$(cat /proc/cmdline)"
  else
    local root_src root_uuid
    root_src="$(findmnt -rn -o SOURCE / 2>/dev/null || true)"
    root_uuid="$(blkid -s UUID -o value "$root_src" 2>/dev/null || true)"
    [ -n "$root_uuid" ] && base_cmdline="root=UUID=${root_uuid} rw"
  fi
  local full_cmdline
  full_cmdline="$(merge_cmdline_tokens "$base_cmdline" "$extra_args")"

  log "Updating Limine boot menu (${conf}) with Aurora M1 Max (${INSTALLED_KREL}) entry (no dtb_path; preserves Aura/U-Boot live DTB)"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf '  DRY-RUN: copy /boot/vmlinuz-%s & /boot/initramfs-%s.img -> %s/\n' "$INSTALLED_KREL" "$INSTALLED_KREL" "$dst_dir"
    printf '  DRY-RUN: append /Aurora M1 Max (%s) entry to %s (keeping existing entries intact)\n' "$INSTALLED_KREL" "$conf"
    return 0
  fi

  local need avail
  need=$(( $(stat -c '%s' "/boot/vmlinuz-${INSTALLED_KREL}") + $(stat -c '%s' "/boot/initramfs-${INSTALLED_KREL}.img") + 4194304 ))
  avail="$(df -B1 --output=avail "$esp" 2>/dev/null | tail -n 1 || echo 0)"
  if [ "${avail:-0}" -lt "$need" ]; then
    warn "ESP ${esp} has ${avail} bytes free (< ${need} needed for Limine kernel copy); leaving ${conf} unchanged"
    return 1
  fi

  install_atomic_file "/boot/vmlinuz-${INSTALLED_KREL}" "${dst_dir}/Image" 0644
  install_atomic_file "/boot/initramfs-${INSTALLED_KREL}.img" "${dst_dir}/initramfs.img" 0644
  backup_file "$conf"

  python3 - "$conf" "$INSTALLED_KREL" "$rel_prefix" "$full_cmdline" <<'PY'
import sys
conf_path, krel, rel_prefix, cmdline = sys.argv[1:5]
begin_mark = f"# BEGIN aurora-m1max ({krel})"
end_mark = f"# END aurora-m1max ({krel})"
text = open(conf_path, "r", encoding="utf-8", errors="replace").read()
out_lines = []
skip = False
for line in text.splitlines():
    if line.strip() == begin_mark:
        skip = True
        continue
    if line.strip() == end_mark:
        skip = False
        continue
    if not skip:
        out_lines.append(line)
block = [
    "",
    begin_mark,
    f"/Aurora M1 Max ({krel})",
    "  protocol: linux",
    f"  path: boot():{rel_prefix}/Image",
    f"  module_path: boot():{rel_prefix}/initramfs.img",
    f"  cmdline: {cmdline}",
    end_mark,
]
new_text = "\n".join(out_lines).rstrip() + "\n" + "\n".join(block) + "\n"
with open(conf_path + ".new", "w", encoding="utf-8") as f:
    f.write(new_text)
PY
  mv -f "${conf}.new" "$conf"
  sync
  return 0
}

write_bls_entry() {
  local entries_dir="$1" extra_args="$2"
  [ -d "$entries_dir" ] && [ -n "$INSTALLED_KREL" ] || return 1
  [ -f "/boot/vmlinuz-${INSTALLED_KREL}" ] || return 1

  local entry_file="${entries_dir}/aurora-m1max-${INSTALLED_KREL}.conf"
  local linux_prefix="/vmlinuz-${INSTALLED_KREL}"
  local initrd_prefix="/initramfs-${INSTALLED_KREL}.img"
  local sample_opts=""
  local existing
  existing="$(find "$entries_dir" -maxdepth 1 -name '*.conf' ! -name 'aurora-m1max-*' | head -n 1 || true)"
  if [ -n "$existing" ] && [ -r "$existing" ]; then
    if grep -Eq '^linux[[:space:]]+/boot/' "$existing"; then
      linux_prefix="/boot/vmlinuz-${INSTALLED_KREL}"
      initrd_prefix="/boot/initramfs-${INSTALLED_KREL}.img"
    fi
    sample_opts="$(awk '/^options[[:space:]]+/{sub(/^options[[:space:]]+/, ""); print; exit}' "$existing" || true)"
  fi
  if [ -z "$sample_opts" ] && [ -r /proc/cmdline ]; then
    sample_opts="$(cat /proc/cmdline)"
  fi
  local full_opts
  full_opts="$(merge_cmdline_tokens "$sample_opts" "$extra_args")"

  log "Writing BLS boot entry: ${entry_file}"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf '  DRY-RUN: write %s (linux %s, initrd %s)\n' "$entry_file" "$linux_prefix" "$initrd_prefix"
    return 0
  fi

  backup_file "$entry_file"
  cat > "${entry_file}.new" <<EOF
title Aurora M1 Max (${INSTALLED_KREL})
version ${INSTALLED_KREL}
linux ${linux_prefix}
initrd ${initrd_prefix}
options ${full_opts}
EOF
  chmod 0644 "${entry_file}.new"
  mv -f "${entry_file}.new" "$entry_file"
  return 0
}

regenerate_bootloader() {
  local extra_args="${1:-}"
  detect_esp_mount
  local handled=0

  # 1. Aura Stage-2 updater (Omarchy Mac / Arch ALARM Aurora / Fedora Aurora)
  #    On Aura Stage 1 >= 1.0.0b4, update-m1n1 composes m1n1/boot.bin.next with our
  #    t6001-j316c.dtb and automatically arms one-shot aura-try (safe rollback on failure).
  if command -v update-m1n1 >/dev/null 2>&1; then
    log "Refreshing Aura Stage-2 (m1n1/boot.bin + DTB + one-shot aura-try if supported) via update-m1n1"
    run_cmd update-m1n1 || warn "update-m1n1 returned non-zero; check ESP and /usr/lib/modules/*/dtbs"
  fi

  # 2. Omarchy Mac / Aurora Limine boot menu
  if [ -x /usr/lib/aurora/aurora-limine-update ] && [ -f "${DETECTED_ESP}/Aurora/limine/state" ]; then
    log "Refreshing Aurora Limine menu via /usr/lib/aurora/aurora-limine-update"
    run_cmd /usr/lib/aurora/aurora-limine-update && handled=1 || warn "aurora-limine-update returned non-zero"
  elif command -v omarchy-mac-boot-update >/dev/null 2>&1; then
    log "Refreshing Omarchy Mac boot menu via omarchy-mac-boot-update"
    run_cmd omarchy-mac-boot-update && handled=1 || warn "omarchy-mac-boot-update returned non-zero"
  elif command -v limine-update >/dev/null 2>&1; then
    log "Refreshing Limine boot menu via limine-update"
    run_cmd limine-update && handled=1 || warn "limine-update returned non-zero"
  else
    local lconf=""
    for cand in "${DETECTED_ESP}/limine.conf" "${DETECTED_ESP}/EFI/limine/limine.conf" "/boot/limine.conf"; do
      if [ -f "$cand" ]; then
        lconf="$cand"
        break
      fi
    done
    if [ -n "$lconf" ] && [ -n "$INSTALLED_KREL" ]; then
      update_limine_conf_entry "$lconf" "$DETECTED_ESP" "$extra_args" && handled=1 || true
    fi
  fi

  # 3. GRUB (Arch/ALARM Aurora, Fedora Aurora, Debian/Ubuntu Aurora)
  if command -v grub2-mkconfig >/dev/null 2>&1 && [ -f /boot/grub2/grub.cfg ]; then
    log "Regenerating /boot/grub2/grub.cfg"
    run_cmd grub2-mkconfig -o /boot/grub2/grub.cfg
    handled=1
  elif command -v grub-mkconfig >/dev/null 2>&1 && [ -f /boot/grub/grub.cfg ]; then
    log "Regenerating /boot/grub/grub.cfg"
    run_cmd grub-mkconfig -o /boot/grub/grub.cfg
    handled=1
  elif command -v update-grub >/dev/null 2>&1; then
    log "Regenerating GRUB via update-grub"
    run_cmd update-grub
    handled=1
  fi

  # 4. BLS / systemd-boot entries (Fedora BLS or systemd-boot on ESP)
  if [ -n "$INSTALLED_KREL" ]; then
    if [ -d /boot/loader/entries ]; then
      write_bls_entry /boot/loader/entries "$extra_args" && handled=1 || true
    elif [ -d "${DETECTED_ESP}/loader/entries" ]; then
      write_bls_entry "${DETECTED_ESP}/loader/entries" "$extra_args" && handled=1 || true
    fi
  fi

  # 5. Direct Aura Stage-2 EL2 (ESP/aurora/stage2-el2.bin + one-shot aura-try)
  if [ "$handled" -eq 0 ] && [ -f "${DETECTED_ESP}/aurora/stage2-el2.bin" ]; then
    stage_direct_aura_el2_trial "$DETECTED_ESP" "$extra_args" && handled=1 || true
  fi

  if [ "$handled" -eq 0 ]; then
    if [ -n "$INSTALLED_KREL" ]; then
      warn "No Limine, GRUB, BLS, or direct Aura stage2-el2.bin config detected at ${DETECTED_ESP}."
      warn "Kernel and initramfs are installed at /boot/vmlinuz-${INSTALLED_KREL} and /boot/initramfs-${INSTALLED_KREL}.img; wire them into your bootloader manually."
    else
      log "Bootloader refresh skipped (no Limine/GRUB/BLS/stage2-el2 config detected)."
    fi
  fi
}

resolve_bundle_root() {
  if [ -n "$BUNDLE_DIR" ]; then
    [ -d "$BUNDLE_DIR" ] || die "Bundle directory not found: ${BUNDLE_DIR}"
    if [ -d "${BUNDLE_DIR}/kernel" ] || [ -d "${BUNDLE_DIR}/mesa" ] || [ -d "${BUNDLE_DIR}/bin" ]; then
      printf '%s\n' "$BUNDLE_DIR"
      return 0
    fi
    local sub
    sub="$(find "$BUNDLE_DIR" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
    [ -n "$sub" ] || die "Invalid bundle directory layout: ${BUNDLE_DIR}"
    printf '%s\n' "$sub"
    return 0
  fi

  if [ -n "$OVERLAY_PATH" ]; then
    [ -f "$OVERLAY_PATH" ] || die "Overlay archive not found: ${OVERLAY_PATH}"
    if [ "$DRY_RUN" -eq 1 ]; then
      printf '%s\n' ""
      return 0
    fi
    TMP_EXTRACT="$(mktemp -d /var/tmp/m1max-bundle.XXXXXX)"
    zstd -dc "$OVERLAY_PATH" | tar -C "$TMP_EXTRACT" -xf -
    if [ -d "${TMP_EXTRACT}/kernel" ] || [ -d "${TMP_EXTRACT}/mesa" ] || [ -d "${TMP_EXTRACT}/bin" ]; then
      printf '%s\n' "$TMP_EXTRACT"
      return 0
    fi
    local root
    root="$(find "$TMP_EXTRACT" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
    [ -n "$root" ] || die "Invalid overlay archive layout"
    printf '%s\n' "$root"
    return 0
  fi

  printf '%s\n' ""
}

detect_max_dtb_abi() {
  local max_abi=1
  local f val
  for f in /usr/lib/modules/*/dtb-abi /lib/modules/*/dtb-abi; do
    [ -r "$f" ] || continue
    val="$(tr -d '[:space:]' < "$f")"
    if [[ "$val" =~ ^[0-9]+$ ]] && [ "$val" -gt "$max_abi" ]; then
      max_abi="$val"
    fi
  done
  printf '%s\n' "$max_abi"
}

activate_mesa_runtime() {
  local icd_src="/opt/aurora-mesa/share/vulkan/icd.d/aurora_icd.aarch64.json"
  local vk_files="$icd_src"
  if [ -f /usr/share/vulkan/icd.d/lvp_icd.aarch64.json ]; then
    vk_files="${vk_files}:/usr/share/vulkan/icd.d/lvp_icd.aarch64.json"
  fi

  if [ "$DRY_RUN" -eq 1 ]; then
    printf '  DRY-RUN: verify ldd on /opt/aurora-mesa/lib/{libvulkan_aurora.so,libEGL_mesa.so.0}\n'
    printf '  DRY-RUN: write /etc/ld.so.conf.d/00-aurora-mesa.conf (/opt/aurora-mesa/lib) + ldconfig\n'
    printf '  DRY-RUN: install /etc/vulkan/icd.d/00-aurora_icd.aarch64.json\n'
    printf '  DRY-RUN: write /etc/environment.d/60-aurora-mesa.conf & /etc/profile.d/60-aurora-mesa.sh (VK_DRIVER_FILES, LIBGL_DRIVERS_PATH, GBM_BACKENDS_PATH)\n'
    return 0
  fi

  # Fail-safe linkage check before exposing /opt/aurora-mesa/lib globally
  local ldd_ok=1
  if [ -f /opt/aurora-mesa/lib/libvulkan_aurora.so ]; then
    if LD_LIBRARY_PATH=/opt/aurora-mesa/lib ldd /opt/aurora-mesa/lib/libvulkan_aurora.so 2>/dev/null | grep -q "not found"; then
      warn "ldd reported missing shared lib on /opt/aurora-mesa/lib/libvulkan_aurora.so; skipping global Mesa activation"
      ldd_ok=0
    fi
  fi
  if [ -f /opt/aurora-mesa/lib/libEGL_mesa.so.0 ]; then
    if LD_LIBRARY_PATH=/opt/aurora-mesa/lib ldd /opt/aurora-mesa/lib/libEGL_mesa.so.0 2>/dev/null | grep -q "not found"; then
      warn "ldd reported missing shared lib on /opt/aurora-mesa/lib/libEGL_mesa.so.0; skipping global ld.so.conf activation"
      ldd_ok=0
    fi
  fi

  if [ "$ldd_ok" -eq 1 ]; then
    local ldconf="/etc/ld.so.conf.d/00-aurora-mesa.conf"
    mkdir -p /etc/ld.so.conf.d
    backup_file "$ldconf"
    printf '/opt/aurora-mesa/lib\n' > "${ldconf}.new"
    chmod 0644 "${ldconf}.new"
    mv -f "${ldconf}.new" "$ldconf"
    command -v ldconfig >/dev/null 2>&1 && ldconfig || true
    log "Activated /opt/aurora-mesa/lib via ${ldconf} + ldconfig"

    if [ -f "$icd_src" ]; then
      install_atomic_file "$icd_src" "/etc/vulkan/icd.d/00-aurora_icd.aarch64.json" 0644
    fi

    # Systemd user session / Hyprland / Wayland environment drop-in (Omarchy, Arch, Fedora, Debian)
    local envd="/etc/environment.d/60-aurora-mesa.conf"
    mkdir -p /etc/environment.d
    backup_file "$envd"
    cat > "${envd}.new" <<EOF
# Managed by m1max-j316c-postinstall.sh (Mesa Borealis runtime for Hyprland/Wayland/Vulkan)
VK_DRIVER_FILES=${vk_files}
LIBGL_DRIVERS_PATH=/opt/aurora-mesa/lib/dri
GBM_BACKENDS_PATH=/opt/aurora-mesa/lib/gbm
EOF
    chmod 0644 "${envd}.new"
    mv -f "${envd}.new" "$envd"

    # Login shell fallback
    local prof="/etc/profile.d/60-aurora-mesa.sh"
    mkdir -p /etc/profile.d
    backup_file "$prof"
    cat > "${prof}.new" <<EOF
# Managed by m1max-j316c-postinstall.sh (Mesa Borealis runtime)
export VK_DRIVER_FILES="\${VK_DRIVER_FILES:-${vk_files}}"
export LIBGL_DRIVERS_PATH="\${LIBGL_DRIVERS_PATH:-/opt/aurora-mesa/lib/dri}"
export GBM_BACKENDS_PATH="\${GBM_BACKENDS_PATH:-/opt/aurora-mesa/lib/gbm}"
EOF
    chmod 0644 "${prof}.new"
    mv -f "${prof}.new" "$prof"
    log "Configured Mesa Borealis environment (${envd} + ${prof})"
  fi
}

install_enclave_bundle() {
  local root="$1"
  [ "$ENCLAVE_MODE" != "disable" ] || { log "Skipping Enclave iMessage (--no-enclave)"; return 0; }
  if [ ! -f "${root}/bin/enclave-messages" ]; then
    [ "$ENCLAVE_MODE" = "enable" ] && warn "Bundled bin/enclave-messages not found in ${root}"
    return 0
  fi

  check_elf_arch "${root}/bin/enclave-messages" "AArch64"
  if [ -f "${root}/bin/imsg" ]; then
    check_elf_arch "${root}/bin/imsg" "AArch64"
  fi

  log "Installing Enclave iMessage client (enclave-messages + imsg + desktop entry + user daemon)..."
  install_atomic_file "${root}/bin/enclave-messages" "/usr/local/bin/enclave-messages" 0755
  if [ -f "${root}/bin/imsg" ]; then
    install_atomic_file "${root}/bin/imsg" "/usr/local/bin/imsg" 0755
  fi

  local desktop_dst="/usr/local/share/applications/enclave-messages.desktop"
  if [ -f "${root}/bin/enclave-messages.desktop" ]; then
    install_atomic_file "${root}/bin/enclave-messages.desktop" "$desktop_dst" 0644
  else
    backup_file "$desktop_dst"
    if [ "$DRY_RUN" -eq 1 ]; then
      printf '  DRY-RUN: write %s\n' "$desktop_dst"
    else
      mkdir -p "$(dirname "$desktop_dst")"
      cat > "${desktop_dst}.new" <<'EOF'
[Desktop Entry]
Type=Application
Name=Enclave
GenericName=iMessage Client
Comment=Native iMessage client for Apple Silicon Linux
Exec=/usr/local/bin/enclave-messages
Icon=enclave-messages
Terminal=false
Categories=Network;InstantMessaging;Chat;
Keywords=iMessage;Messages;Chat;SMS;Apple;Enclave;
StartupWMClass=enclave-messages
EOF
      chmod 0644 "${desktop_dst}.new"
      mv -f "${desktop_dst}.new" "$desktop_dst"
    fi
  fi

  local svc_dst="/usr/lib/systemd/user/enclave-messages.service"
  if [ -f "${root}/bin/enclave-messages.service" ]; then
    install_atomic_file "${root}/bin/enclave-messages.service" "$svc_dst" 0644
  else
    backup_file "$svc_dst"
    if [ "$DRY_RUN" -eq 1 ]; then
      printf '  DRY-RUN: write %s (ExecStart=/usr/local/bin/enclave-messages --daemon)\n' "$svc_dst"
    else
      mkdir -p "$(dirname "$svc_dst")"
      cat > "${svc_dst}.new" <<'EOF'
[Unit]
Description=Enclave Background Sync Daemon
Documentation=https://github.com/AxxzyWasTaken/enclave-messages
After=network-online.target graphical-session.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=/usr/local/bin/enclave-messages --daemon
Restart=on-failure
RestartSec=5
Nice=5
IOSchedulingClass=best-effort
MemoryHigh=128M
MemoryMax=256M
NoNewPrivileges=true

[Install]
WantedBy=default.target
EOF
      chmod 0644 "${svc_dst}.new"
      mv -f "${svc_dst}.new" "$svc_dst"
    fi
  fi

  if [ "$DRY_RUN" -eq 0 ]; then
    command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database /usr/local/share/applications >/dev/null 2>&1 || true
  fi

  # Enable the user service cleanly for $SUDO_USER without launching any GUI as root
  local target_user="${SUDO_USER:-}"
  if [ -n "$target_user" ] && [ "$target_user" != "root" ]; then
    local uid user_home
    uid="$(id -u "$target_user" 2>/dev/null || true)"
    user_home="$(getent passwd "$target_user" | cut -d: -f6 || true)"
    if [ -n "$uid" ] && [ -S "/run/user/${uid}/bus" ] && command -v systemctl >/dev/null 2>&1; then
      log "Enabling user service enclave-messages.service for ${target_user}"
      if [ "$DRY_RUN" -eq 1 ]; then
        printf '  DRY-RUN: systemctl --user (as %s) daemon-reload && enable --now enclave-messages.service\n' "$target_user"
      else
        sudo -u "$target_user" \
          XDG_RUNTIME_DIR="/run/user/${uid}" \
          DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/${uid}/bus" \
          systemctl --user daemon-reload >/dev/null 2>&1 || true
        sudo -u "$target_user" \
          XDG_RUNTIME_DIR="/run/user/${uid}" \
          DBUS_SESSION_BUS_ADDRESS="unix:path=/run/user/${uid}/bus" \
          systemctl --user enable --now enclave-messages.service >/dev/null 2>&1 || \
          warn "Could not start user service enclave-messages.service right now; it will start on next login"
      fi
    elif [ -n "$user_home" ] && [ -d "$user_home" ]; then
      local wants_dir="${user_home}/.config/systemd/user/default.target.wants"
      local link_path="${wants_dir}/enclave-messages.service"
      log "Staging user service enable symlink for ${target_user}: ${link_path}"
      backup_file "$link_path"
      if [ "$DRY_RUN" -eq 1 ]; then
        printf '  DRY-RUN: ln -sfn %s %s (owned by %s)\n' "$svc_dst" "$link_path" "$target_user"
      else
        sudo -u "$target_user" mkdir -p "$wants_dir"
        sudo -u "$target_user" ln -sfn "$svc_dst" "$link_path"
      fi
    fi
  else
    log "Enclave user service installed at ${svc_dst} (enable as your user with: systemctl --user enable --now enclave-messages.service)"
  fi
}

apply_bundle_root() {
  local root="$1"
  if [ -z "$root" ]; then
    if [ -n "$OVERLAY_PATH" ] && [ "$DRY_RUN" -eq 1 ]; then
      log "DRY-RUN: would extract ${OVERLAY_PATH}, check ESP with fsck.vfat -n, install kernel + DTB (xdr_1000nit=${XDR_1000NIT}) + modules.tar.zst + initramfs, deploy & activate ARM64 Mesa Borealis, install aurora-als-brightness, and install Enclave iMessage + imsg."
    fi
    return 0
  fi

  detect_esp_mount
  log "Applying J316c release bundle from: ${root} (detected ESP: ${DETECTED_ESP})"

  # 1. Kernel + DTB (500-nit stock or optional 1000-nit XDR) + modules + initramfs
  local dtb_src="${root}/kernel/t6001-j316c.dtb"
  if [ "$XDR_1000NIT" -eq 1 ] && [ -f "${root}/kernel/t6001-j316c-1000nit.dtb" ]; then
    dtb_src="${root}/kernel/t6001-j316c-1000nit.dtb"
    log "Selecting 1000-nit XDR DTB (--xdr-1000nit): $(basename "$dtb_src")"
  else
    log "Selecting stock 500-nit DTB: $(basename "$dtb_src")"
  fi

  if [ -f "${root}/kernel/Image.gz" ] && [ -f "$dtb_src" ]; then
    local krel
    krel="$(tr -d '[:space:]' < "${root}/kernel/kernel.release" 2>/dev/null || echo "7.4.0-j316c-m1max-1+")"
    INSTALLED_KREL="$krel"
    INSTALLED_IMAGE_GZ="${root}/kernel/Image.gz"
    INSTALLED_DTB_SRC="$dtb_src"
    log "Installing kernel ${krel} + apple/t6001-j316c.dtb"

    if mountpoint -q "$DETECTED_ESP" 2>/dev/null; then
      local esp_dev
      esp_dev="$(findmnt -n -o SOURCE "$DETECTED_ESP" || true)"
      if [ -n "$esp_dev" ] && command -v fsck.vfat >/dev/null 2>&1; then
        log "Running read-only fsck.vfat check on ${esp_dev}"
        run_cmd fsck.vfat -n "$esp_dev" || warn "fsck.vfat reported issues on ${esp_dev}; check before rebooting"
      fi
    fi

    # Extract modules first so /usr/lib/modules/${krel} exists for Arch/Omarchy metadata
    if [ -f "${root}/kernel/modules.tar.zst" ]; then
      log "Extracting kernel modules for ${krel}"
      if [ "$DRY_RUN" -eq 1 ]; then
        printf '  DRY-RUN: zstd -dc %s/kernel/modules.tar.zst | tar -C / -xf - && depmod -a %s\n' "$root" "$krel"
      else
        zstd -dc "${root}/kernel/modules.tar.zst" | tar -C / -xf -
        depmod -a "$krel"
        log "Installed modules and ran depmod -a ${krel}"
      fi
    elif [ -d "${root}/kernel/modroot/lib/modules/${krel}" ]; then
      run_cmd cp -a "${root}/kernel/modroot/lib/modules/${krel}" "/lib/modules/"
      run_cmd depmod -a "$krel"
    fi

    # Install uncompressed ARM64 Image to /boot/vmlinuz-${krel} AND /usr/lib/modules/${krel}/vmlinuz
    # Uncompressed Image with CONFIG_EFI_STUB=y boots cleanly across Limine, GRUB, U-Boot, and BLS.
    if [ "$DRY_RUN" -eq 1 ]; then
      printf '  DRY-RUN: decompress %s/kernel/Image.gz -> /boot/vmlinuz-%s and /usr/lib/modules/%s/vmlinuz\n' "$root" "$krel" "$krel"
    else
      backup_file "/boot/vmlinuz-${krel}"
      gzip -dc "${root}/kernel/Image.gz" > "/boot/vmlinuz-${krel}.new"
      chmod 0644 "/boot/vmlinuz-${krel}.new"
      mv -f "/boot/vmlinuz-${krel}.new" "/boot/vmlinuz-${krel}"
      log "Installed uncompressed ARM64 kernel image: /boot/vmlinuz-${krel}"

      if [ -d "/usr/lib/modules/${krel}" ]; then
        install_atomic_file "/boot/vmlinuz-${krel}" "/usr/lib/modules/${krel}/vmlinuz" 0644
      fi
    fi

    # Install chosen DTB to all distro/update-m1n1 lookup paths:
    #   - /boot/dtb-${krel}/apple/t6001-j316c.dtb      (Fedora / legacy)
    #   - /usr/lib/modules/${krel}/dtbs/t6001-j316c.dtb (Arch / Omarchy update-m1n1)
    #   - /usr/lib/modules/${krel}/dtb/apple/t6001-j316c.dtb (Fedora update-m1n1)
    install_atomic_file "$dtb_src" "/boot/dtb-${krel}/apple/t6001-j316c.dtb" 0644
    if [ "$DRY_RUN" -eq 1 ] || [ -d "/usr/lib/modules/${krel}" ]; then
      install_atomic_file "$dtb_src" "/usr/lib/modules/${krel}/dtbs/t6001-j316c.dtb" 0644
      install_atomic_file "$dtb_src" "/usr/lib/modules/${krel}/dtb/apple/t6001-j316c.dtb" 0644

      local abi_gen
      abi_gen="$(detect_max_dtb_abi)"
      if [ "$DRY_RUN" -eq 1 ]; then
        printf '  DRY-RUN: write /usr/lib/modules/%s/pkgbase (%s) and dtb-abi (%s)\n' "$krel" "$krel" "$abi_gen"
      else
        backup_file "/usr/lib/modules/${krel}/pkgbase"
        printf '%s\n' "$krel" > "/usr/lib/modules/${krel}/pkgbase"
        backup_file "/usr/lib/modules/${krel}/dtb-abi"
        printf '%s\n' "$abi_gen" > "/usr/lib/modules/${krel}/dtb-abi"
      fi
    fi

    if [ -f "${root}/kernel/config.gz" ]; then
      if [ "$DRY_RUN" -eq 1 ]; then
        printf '  DRY-RUN: extract config.gz -> /boot/config-%s\n' "$krel"
      else
        backup_file "/boot/config-${krel}"
        gzip -dc "${root}/kernel/config.gz" > "/boot/config-${krel}.new"
        chmod 0644 "/boot/config-${krel}.new"
        mv -f "/boot/config-${krel}.new" "/boot/config-${krel}"
        if [ -d "/usr/lib/modules/${krel}" ]; then
          install_atomic_file "/boot/config-${krel}" "/usr/lib/modules/${krel}/config" 0644
        fi
      fi
    fi

    # Build initramfs (mandatory for Btrfs root on Omarchy/Arch, LUKS, etc.)
    local initrd_out="/boot/initramfs-${krel}.img"
    INSTALLED_INITRD="$initrd_out"
    if [ "$DRY_RUN" -eq 1 ]; then
      printf '  DRY-RUN: generate initramfs %s (mkinitcpio / dracut / update-initramfs)\n' "$initrd_out"
    else
      backup_file "$initrd_out"
      if command -v mkinitcpio >/dev/null 2>&1; then
        log "Generating initramfs with mkinitcpio for ${krel}"
        mkinitcpio -k "$krel" -g "$initrd_out" || warn "mkinitcpio failed; check ${initrd_out}"
      elif command -v dracut >/dev/null 2>&1; then
        log "Generating initramfs with dracut for ${krel}"
        dracut --force --kver "$krel" "$initrd_out" || warn "dracut failed; check ${initrd_out}"
      elif command -v update-initramfs >/dev/null 2>&1; then
        log "Generating initramfs with update-initramfs for ${krel}"
        update-initramfs -c -k "$krel" || warn "update-initramfs failed"
        [ -f "/boot/initrd.img-${krel}" ] && INSTALLED_INITRD="/boot/initrd.img-${krel}"
      else
        warn "No mkinitcpio/dracut/update-initramfs found; generate initramfs for ${krel} manually if needed"
      fi
    fi
  else
    log "No kernel payload in bundle; skipping kernel install"
  fi

  # 2. Mesa Borealis ARM64 libraries (host + Flatpak aarch64 + Hyprland/Vulkan activation)
  if [ -d "${root}/mesa/lib" ]; then
    log "Verifying and installing pre-built ARM64 Mesa Borealis libraries..."
    local vk_so="${root}/mesa/lib/libvulkan_aurora.so"
    if [ -f "$vk_so" ]; then
      check_elf_arch "$vk_so" "AArch64"
      check_pt_tls "$vk_so"
      install_atomic_file "$vk_so" "/opt/aurora-mesa/lib/libvulkan_aurora.so" 0755
      install_atomic_so "$vk_so" "/var/lib/flatpak/extension/org.freedesktop.Platform.GL.aurora/aarch64/25.08/lib/libvulkan_aurora.so"
      install_atomic_so "$vk_so" "/var/lib/flatpak/extension/org.freedesktop.Platform.GL.aurora/aarch64/26.08/lib/libvulkan_aurora.so"
      # Also refresh libvulkan_asahi.so inside Flatpak GL extensions when that filename is used
      for fp_ver in 25.08 26.08; do
        local fp_asahi="/var/lib/flatpak/extension/org.freedesktop.Platform.GL.aurora/aarch64/${fp_ver}/lib/libvulkan_asahi.so"
        if [ -f "$fp_asahi" ]; then
          install_atomic_file "$vk_so" "$fp_asahi" 0755
        fi
      done
    fi

    for so in "${root}"/mesa/lib/*.so*; do
      [ -e "$so" ] || [ -L "$so" ] || continue
      local base
      base="$(basename "$so")"
      [ "$base" = "libvulkan_aurora.so" ] && continue
      if [ ! -L "$so" ]; then
        check_elf_arch "$so" "AArch64"
        check_pt_tls "$so"
      fi
      install_atomic_file "$so" "/opt/aurora-mesa/lib/${base}" 0755
      if [ ! -L "$so" ] && [[ "$base" == libgallium* ]]; then
        install_atomic_so "$so" "/var/lib/flatpak/extension/org.freedesktop.Platform.GL.aurora/aarch64/25.08/lib/${base}"
        install_atomic_so "$so" "/var/lib/flatpak/extension/org.freedesktop.Platform.GL.aurora/aarch64/26.08/lib/${base}"
      fi
    done

    if [ -d "${root}/mesa/lib/dri" ]; then
      for dri_so in "${root}"/mesa/lib/dri/*.so; do
        [ -e "$dri_so" ] || [ -L "$dri_so" ] || continue
        if [ ! -L "$dri_so" ]; then
          check_elf_arch "$dri_so" "AArch64"
          check_pt_tls "$dri_so"
        fi
        install_atomic_file "$dri_so" "/opt/aurora-mesa/lib/dri/$(basename "$dri_so")" 0755
      done
    fi

    if [ -d "${root}/mesa/lib/gbm" ]; then
      for gbm_so in "${root}"/mesa/lib/gbm/*.so; do
        [ -e "$gbm_so" ] || [ -L "$gbm_so" ] || continue
        if [ ! -L "$gbm_so" ]; then
          check_elf_arch "$gbm_so" "AArch64"
          check_pt_tls "$gbm_so"
        fi
        install_atomic_file "$gbm_so" "/opt/aurora-mesa/lib/gbm/$(basename "$gbm_so")" 0755
      done
    fi

    if [ -f "${root}/mesa/share/vulkan/icd.d/aurora_icd.aarch64.json" ]; then
      install_atomic_file "${root}/mesa/share/vulkan/icd.d/aurora_icd.aarch64.json" "/opt/aurora-mesa/share/vulkan/icd.d/aurora_icd.aarch64.json" 0644
    fi
    if [ -d "${root}/mesa/share/drirc.d" ]; then
      for conf in "${root}"/mesa/share/drirc.d/*.conf; do
        [ -f "$conf" ] || continue
        install_atomic_file "$conf" "/opt/aurora-mesa/share/drirc.d/$(basename "$conf")" 0644
      done
    fi
    if [ -d "${root}/mesa/share/glvnd/egl_vendor.d" ]; then
      for ej in "${root}"/mesa/share/glvnd/egl_vendor.d/*.json; do
        [ -f "$ej" ] || continue
        install_atomic_file "$ej" "/opt/aurora-mesa/share/glvnd/egl_vendor.d/$(basename "$ej")" 0644
      done
    fi

    activate_mesa_runtime
  fi

  # 3. Bundled aurora-als-brightness ARM64 binary + J316c E-core systemd unit + default config
  if [ "$ALS_MODE" != "disable" ] && [ -f "${root}/bin/aurora-als-brightness" ]; then
    check_elf_arch "${root}/bin/aurora-als-brightness" "AArch64"
    log "Installing bundled aurora-als-brightness (ARM64, T6001 E-core pinned 0-1, zero-jump startup)"
    install_atomic_file "${root}/bin/aurora-als-brightness" "/usr/local/bin/aurora-als-brightness" 0755
    if [ -f "${root}/bin/aurora-als-brightness.service" ]; then
      install_atomic_file "${root}/bin/aurora-als-brightness.service" "/etc/systemd/system/aurora-als-brightness.service" 0644
    fi
    if [ -f "${root}/bin/aurora-als-brightness.conf" ] && [ ! -f /etc/aurora-als-brightness.conf ]; then
      install_atomic_file "${root}/bin/aurora-als-brightness.conf" "/etc/aurora-als-brightness.conf" 0644
    fi
    ALS_MODE="enable"
  fi

  # 4. Bundled Enclave iMessage client + imsg CLI + desktop entry + user systemd service
  install_enclave_bundle "$root"
}

configure_bootargs() {
  local args
  args="$(compute_bootargs_extra)"
  if [ "$DEEP_SLEEP_TEST" -eq 1 ]; then
    warn "Opt-in --deep-sleep-test enabled (dry-run only: apple_sleep.deep=1; untested_commit=1 is NOT set)."
  fi

  local dropin="/etc/default/grub.d/60-m1max-j316c.cfg"
  log "Configuring kernel bootargs drop-in (read by GRUB and aurora-limine-cmdline): ${dropin}"
  log "  Bootargs: ${args}"

  if [ "$DRY_RUN" -eq 1 ]; then
    printf '  DRY-RUN: write %s with GRUB_CMDLINE_LINUX_DEFAULT+="%s"\n' "$dropin" "$args"
  else
    mkdir -p /etc/default/grub.d
    backup_file "$dropin"
    cat > "$dropin" <<EOF
# Managed by m1max-j316c-postinstall.sh (M1 Max 16-inch J316c / T6001)
GRUB_CMDLINE_LINUX_DEFAULT="\${GRUB_CMDLINE_LINUX_DEFAULT} ${args}"
EOF
  fi

  regenerate_bootloader "$args"
}

configure_battery_and_sysctl() {
  local sysctl_dropin="/etc/sysctl.d/60-m1max-j316c-battery.conf"
  log "Configuring daily-driver memory & battery sysctl tuning: ${sysctl_dropin}"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf '  DRY-RUN: write %s (vm.swappiness=100 for wkdm zswap, dirty_writeback_centisecs=1500, vfs_cache_pressure=75)\n' "$sysctl_dropin"
  else
    mkdir -p /etc/sysctl.d
    backup_file "$sysctl_dropin"
    cat > "$sysctl_dropin" <<'EOF'
# M1 Max 16-inch (J316c / T6001) battery & wkdm zswap responsiveness polish
# Favor fast in-RAM wkdm zswap compression over dropping clean page cache.
vm.swappiness = 100
vm.vfs_cache_pressure = 75
# Reduce periodic NVMe flush wakeups on battery (15 s writeback window).
vm.dirty_writeback_centisecs = 1500
vm.dirty_expire_centisecs = 3000
EOF
    sysctl --system >/dev/null 2>&1 || true
  fi
}

configure_sleep_and_touchid() {
  log "Configuring lid/power-key suspend, SEP sleep ordering, and Touch ID units..."
  local logind_dropin="/etc/systemd/logind.conf.d/60-m1max-touchid.conf"
  local sleep_dropin="/etc/systemd/system/systemd-suspend.service.d/sleep-aurora-sep.conf"

  if [ "$DRY_RUN" -eq 1 ]; then
    printf '  DRY-RUN: write %s (HandlePowerKey=suspend, HandleLidSwitch=suspend)\n' "$logind_dropin"
    printf '  DRY-RUN: write %s (After=aurora-sep.service)\n' "$sleep_dropin"
  else
    mkdir -p /etc/systemd/logind.conf.d /etc/systemd/system/systemd-suspend.service.d
    backup_file "$logind_dropin"
    cat > "$logind_dropin" <<'EOF'
[Login]
HandlePowerKey=suspend
HandleLidSwitch=suspend
HandleLidSwitchExternalPower=suspend
EOF
    backup_file "$sleep_dropin"
    cat > "$sleep_dropin" <<'EOF'
[Unit]
After=aurora-sep.service
EOF
    command -v systemctl >/dev/null 2>&1 && systemctl daemon-reload || true
  fi

  if [ ! -f /lib/firmware/apple/mesacal-j316c.bin ] && [ ! -f /usr/lib/firmware/apple/mesacal-j316c.bin ]; then
    warn "Touch ID calibration missing: /lib/firmware/apple/mesacal-j316c.bin"
    warn "  To enable Touch ID:"
    warn "    1. Boot macOS and run: extract-mesa-calibration (creates mesacal-j316c.bin)"
    warn "    2. Copy to /lib/firmware/apple/mesacal-j316c.bin on Aurora Linux"
    warn "    3. Reboot and enroll your finger with: fprintd-enroll"
  else
    log "Touch ID calibration present: apple/mesacal-j316c.bin"
  fi

  for unit in aurora-sep.service aurora-touchid-rearm.socket aurora-touchid-boot.service aurora-kbd-light.service power-profiles-daemon.service; do
    if command -v systemctl >/dev/null 2>&1 && systemctl list-unit-files "$unit" 2>/dev/null | grep -q "$unit"; then
      log "Enabling unit: ${unit}"
      run_cmd systemctl enable --now "$unit" || warn "Could not start ${unit} right now (may require reboot)"
    else
      warn "Unit not installed yet: ${unit} (install corresponding Aurora package)"
    fi
  done
}

configure_battery_limit() {
  [ -n "$BATTERY_LIMIT" ] || return 0
  local udev_rule="/etc/udev/rules.d/60-m1max-battery-limit.rules"
  log "Configuring macsmc battery charge limit: ${BATTERY_LIMIT}%"
  if [ "$DRY_RUN" -eq 1 ]; then
    printf '  DRY-RUN: write %s setting charge_control_end_threshold=%s\n' "$udev_rule" "$BATTERY_LIMIT"
    return 0
  fi
  backup_file "$udev_rule"
  cat > "$udev_rule" <<EOF
ACTION=="add|change", SUBSYSTEM=="power_supply", KERNEL=="macsmc-battery", ATTR{charge_control_end_threshold}="${BATTERY_LIMIT}"
EOF
  if [ -w /sys/class/power_supply/macsmc-battery/charge_control_end_threshold ]; then
    printf '%s\n' "$BATTERY_LIMIT" > /sys/class/power_supply/macsmc-battery/charge_control_end_threshold
  fi
}

configure_als_brightness() {
  [ "$ALS_MODE" = "enable" ] || return 0
  log "Enabling ambient-light auto-brightness (aop-sensors-als -> aurora-als-brightness)..."
  if [ "$DRY_RUN" -eq 1 ]; then
    printf '  DRY-RUN: systemctl daemon-reload && systemctl enable --now aurora-als-brightness.service\n'
    return 0
  fi
  if ! [ -x /usr/local/bin/aurora-als-brightness ] && ! command -v aurora-als-brightness >/dev/null 2>&1; then
    warn "aurora-als-brightness binary not found; pass --apply-bundle . from the release bundle"
    return 0
  fi
  if command -v systemctl >/dev/null 2>&1 && systemctl list-unit-files aurora-als-brightness.service 2>/dev/null | grep -q aurora-als-brightness.service; then
    systemctl daemon-reload
    systemctl enable --now aurora-als-brightness.service || warn "aurora-als-brightness will start on next boot once aop-sensors-als is ready"
  else
    warn "aurora-als-brightness.service unit not found"
  fi
}

verify_daily_driver_health() {
  log "Running J316c daily-driver health checks..."

  # 1. Wi-Fi firmware (BCM4387 apple,madagascar)
  local missing_fw=0
  for f in brcmfmac4387c2-pcie.apple,madagascar.bin brcmfmac4387c2-pcie.apple,madagascar.txt brcmfmac4387c2-pcie.apple,madagascar.clm_blob brcmfmac4387c2-pcie.apple,madagascar.txcap_blob; do
    if [ ! -f "/lib/firmware/brcm/${f}" ] && [ ! -f "/usr/lib/firmware/brcm/${f}" ]; then
      warn "Missing Wi-Fi firmware: brcm/${f}"
      missing_fw=1
    fi
  done
  [ "$missing_fw" -eq 0 ] && log "Wi-Fi firmware OK (BCM4387 apple,madagascar)"

  # 2. ALS calibration & IIO node
  if [ -f /lib/firmware/apple/aop-als-cal.bin ] || [ -f /usr/lib/firmware/apple/aop-als-cal.bin ]; then
    log "ALS calibration OK (apple/aop-als-cal.bin)"
  else
    warn "Missing ALS calibration: apple/aop-als-cal.bin"
  fi

  # 3. Speaker safety (AID9 / speakerguardd v2 / speakersafetyd)
  if command -v aurora-speaker-upgrade >/dev/null 2>&1; then
    log "Checking speaker protection status via aurora-speaker-upgrade --check"
    if [ "$DRY_RUN" -eq 0 ]; then
      aurora-speaker-upgrade --check || warn "Run 'sudo aurora-speaker-upgrade' to ensure speakerguardd v2 is active"
    fi
  elif command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet speakerguardd.service 2>/dev/null; then
    log "Speaker safety OK: speakerguardd.service is active (AID9)"
  elif command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet speakersafetyd.service 2>/dev/null; then
    log "Speaker safety active (speakersafetyd); consider upgrading to speakerguardd v2"
  else
    warn "No active speakerguardd/speakersafetyd service detected; keep speaker volume muted until aurora-audio is installed"
  fi

  # 4. Sleep mode status
  if [ -r /sys/power/mem_sleep ]; then
    log "Current /sys/power/mem_sleep: $(cat /sys/power/mem_sleep)"
  fi
}

# --- Main ---
require_root
check_hardware

if [ -n "$ROLLBACK_DIR" ]; then
  do_rollback "$ROLLBACK_DIR"
  exit 0
fi

RESOLVED_ROOT="$(resolve_bundle_root)"
if [ -n "$RESOLVED_ROOT" ] || [ -n "$OVERLAY_PATH" ]; then
  apply_bundle_root "$RESOLVED_ROOT"
fi

configure_bootargs
configure_battery_and_sysctl
configure_sleep_and_touchid
configure_battery_limit
configure_als_brightness
verify_daily_driver_health

if [ "$DRY_RUN" -eq 1 ]; then
  log "DRY-RUN complete (no files modified)."
else
  log "Post-install complete! Backups stored in ${BACKUP_DIR}."
  log "To roll back at any time: sudo ./rollback.sh ${BACKUP_DIR}"
  if [ -n "$INSTALLED_KREL" ]; then
    log "Reboot and select kernel ${INSTALLED_KREL} (your stock kernel remains available as fallback)."
  else
    log "Reboot to activate updated bootargs and daily-driver settings."
  fi
fi
