#!/usr/bin/env bash
# M1 Max 16-inch MacBook Pro (J316c / T6001) Aurora Linux Post-Install & Bundle Applier
#
# Configures a smooth, long-battery daily-driver environment on J316c:
#   - Hardware guard (apple,j316c DT compatible check)
#   - Pre-built kernel + DTB (stock 500-nit or optional 1000-nit XDR) + modules.tar.zst install
#   - Pre-built ARM64 Mesa Borealis (hk Vulkan + Gallium/Zink) install across host/Flatpak/FEX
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
#   --esp-mount PATH            EFI System Partition mountpoint (default: /boot/efi)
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
ESP_MOUNT="/boot/efi"
DRY_RUN=0
FORCE=0
TAG="j316c-$(date +%Y%m%d-%H%M%S)"
BACKUP_ROOT="/root/aurora-j316c-backup"
BACKUP_DIR="${BACKUP_ROOT}/${TAG}"
TMP_EXTRACT=""
INSTALLED_KREL=""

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
  sed -n '2,32p' "$0" | sed 's/^# \{0,1\}//'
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

backup_file() {
  local path="$1"
  local safe
  safe="$(printf '%s' "$path" | tr '/' '_')"
  if [ "$DRY_RUN" -eq 1 ]; then
    if [ -e "$path" ]; then
      printf '  DRY-RUN: backup %s -> %s/%s\n' "$path" "$BACKUP_DIR" "$safe"
    else
      printf '  DRY-RUN: record new file %s in %s/created.list\n' "$path" "$BACKUP_DIR"
    fi
    return 0
  fi
  mkdir -p "$BACKUP_DIR"
  if [ -e "$path" ] || [ -L "$path" ]; then
    cp -a "$path" "${BACKUP_DIR}/${safe}"
    printf '%s\t%s\n' "$safe" "$path" >> "${BACKUP_DIR}/manifest.tsv"
  else
    printf '%s\n' "$path" >> "${BACKUP_DIR}/created.list"
  fi
}

do_rollback() {
  local dir="$1"
  [ -d "$dir" ] || die "Rollback directory not found: ${dir}"
  if [ ! -f "${dir}/manifest.tsv" ] && [ ! -f "${dir}/created.list" ]; then
    die "Rollback metadata missing in ${dir}"
  fi
  log "Restoring files from ${dir}..."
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
    command -v systemctl >/dev/null 2>&1 && systemctl daemon-reload || true
    regenerate_bootloader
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

regenerate_bootloader() {
  if command -v update-m1n1 >/dev/null 2>&1; then
    log "Refreshing m1n1 / ESP stage via update-m1n1"
    run_cmd update-m1n1 || warn "update-m1n1 returned non-zero; check ESP status"
  fi
  if command -v grub2-mkconfig >/dev/null 2>&1 && [ -f /boot/grub2/grub.cfg ]; then
    log "Regenerating /boot/grub2/grub.cfg"
    run_cmd grub2-mkconfig -o /boot/grub2/grub.cfg
  elif command -v grub-mkconfig >/dev/null 2>&1 && [ -f /boot/grub/grub.cfg ]; then
    log "Regenerating /boot/grub/grub.cfg"
    run_cmd grub-mkconfig -o /boot/grub/grub.cfg
  elif command -v update-grub >/dev/null 2>&1; then
    log "Regenerating GRUB via update-grub"
    run_cmd update-grub
  else
    warn "No grub2-mkconfig/grub-mkconfig/update-grub found; update bootloader entry manually if needed"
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

apply_bundle_root() {
  local root="$1"
  if [ -z "$root" ]; then
    if [ -n "$OVERLAY_PATH" ] && [ "$DRY_RUN" -eq 1 ]; then
      log "DRY-RUN: would extract ${OVERLAY_PATH}, check ESP with fsck.vfat -n, install kernel + DTB (xdr_1000nit=${XDR_1000NIT}) + modules.tar.zst, deploy ARM64 Mesa libs (ELF/PT_TLS/ldd checks), and install aurora-als-brightness."
    fi
    return 0
  fi

  log "Applying J316c release bundle from: ${root}"

  # 1. Kernel + DTB (500-nit stock or optional 1000-nit XDR) + modules
  local dtb_src="${root}/kernel/t6001-j316c.dtb"
  if [ "$XDR_1000NIT" -eq 1 ] && [ -f "${root}/kernel/t6001-j316c-1000nit.dtb" ]; then
    dtb_src="${root}/kernel/t6001-j316c-1000nit.dtb"
    log "Selecting 1000-nit XDR DTB (--xdr-1000nit): $(basename "$dtb_src")"
  else
    log "Selecting stock 500-nit DTB: $(basename "$dtb_src")"
  fi

  if [ -f "${root}/kernel/Image.gz" ] && [ -f "$dtb_src" ]; then
    local krel
    krel="$(cat "${root}/kernel/kernel.release" 2>/dev/null || echo "7.4.0-j316c-m1max-1")"
    INSTALLED_KREL="$krel"
    log "Installing kernel ${krel} + apple/t6001-j316c.dtb"

    if mountpoint -q "$ESP_MOUNT" 2>/dev/null; then
      local esp_dev
      esp_dev="$(findmnt -n -o SOURCE "$ESP_MOUNT" || true)"
      if [ -n "$esp_dev" ] && command -v fsck.vfat >/dev/null 2>&1; then
        log "Running read-only fsck.vfat check on ${esp_dev}"
        run_cmd fsck.vfat -n "$esp_dev" || warn "fsck.vfat reported issues on ${esp_dev}; check before rebooting"
      fi
    fi

    install_atomic_file "${root}/kernel/Image.gz" "/boot/vmlinuz-${krel}" 0644
    install_atomic_file "$dtb_src" "/boot/dtb-${krel}/apple/t6001-j316c.dtb" 0644
    if [ -f "${root}/kernel/config.gz" ]; then
      if [ "$DRY_RUN" -eq 1 ]; then
        printf '  DRY-RUN: extract config.gz -> /boot/config-%s\n' "$krel"
      else
        backup_file "/boot/config-${krel}"
        gzip -dc "${root}/kernel/config.gz" > "/boot/config-${krel}.new"
        chmod 0644 "/boot/config-${krel}.new"
        mv -f "/boot/config-${krel}.new" "/boot/config-${krel}"
      fi
    fi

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

    # Build initramfs so the new kernel is immediately bootable on Fedora/Arch/Debian
    if [ "$DRY_RUN" -eq 1 ]; then
      printf '  DRY-RUN: generate initramfs for %s (dracut / mkinitcpio / update-initramfs)\n' "$krel"
    else
      if command -v dracut >/dev/null 2>&1; then
        log "Generating initramfs with dracut for ${krel}"
        dracut --force --kver "$krel" "/boot/initramfs-${krel}.img" || warn "dracut failed; check /boot/initramfs-${krel}.img"
      elif command -v mkinitcpio >/dev/null 2>&1; then
        log "Generating initramfs with mkinitcpio for ${krel}"
        mkinitcpio -k "$krel" -g "/boot/initramfs-${krel}.img" || warn "mkinitcpio failed; check /boot/initramfs-${krel}.img"
      elif command -v update-initramfs >/dev/null 2>&1; then
        log "Generating initramfs with update-initramfs for ${krel}"
        update-initramfs -c -k "$krel" || warn "update-initramfs failed"
      else
        warn "No dracut/mkinitcpio/update-initramfs found; generate initramfs for ${krel} manually if needed"
      fi
    fi
  else
    log "No kernel payload in bundle; skipping kernel install"
  fi

  # 2. Mesa Borealis ARM64 libraries (host + Flatpak aarch64 + FEX paths)
  if [ -d "${root}/mesa/lib" ]; then
    log "Verifying and installing pre-built ARM64 Mesa Borealis libraries..."
    local vk_so="${root}/mesa/lib/libvulkan_aurora.so"
    if [ -f "$vk_so" ]; then
      check_elf_arch "$vk_so" "AArch64"
      check_pt_tls "$vk_so"
      install_atomic_file "$vk_so" "/opt/aurora-mesa/lib/libvulkan_aurora.so" 0755
      install_atomic_so "$vk_so" "/var/lib/flatpak/extension/org.freedesktop.Platform.GL.aurora/aarch64/25.08/lib/libvulkan_aurora.so"
      install_atomic_so "$vk_so" "/var/lib/flatpak/extension/org.freedesktop.Platform.GL.aurora/aarch64/26.08/lib/libvulkan_aurora.so"
      install_atomic_so "$vk_so" "/usr/lib64/libvulkan_aurora.so"
      install_atomic_so "$vk_so" "/usr/lib/aarch64-linux-gnu/libvulkan_aurora.so"
      if [ "$DRY_RUN" -eq 0 ] && [ -f "/opt/aurora-mesa/lib/libvulkan_aurora.so" ]; then
        if ldd /opt/aurora-mesa/lib/libvulkan_aurora.so 2>/dev/null | grep -q "not found"; then
          warn "ldd reported missing shared lib on /opt/aurora-mesa/lib/libvulkan_aurora.so; verify distro Vulkan deps"
        fi
      fi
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
}

configure_bootargs() {
  local args="user4k=on brcmfmac.roamoff=1 zswap.enabled=1 zswap.compressor=wkdm zswap.zpool=zsmalloc zswap.max_pool_percent=35"
  if [ "$ENABLE_HDR" -eq 1 ]; then
    args="${args} appledrm.panel_hdr=1"
  fi
  if [ "$DEEP_SLEEP_TEST" -eq 1 ]; then
    args="${args} apple_sleep.deep=1"
    warn "Opt-in --deep-sleep-test enabled (dry-run only: apple_sleep.deep=1; untested_commit=1 is NOT set)."
  fi

  local dropin="/etc/default/grub.d/60-m1max-j316c.cfg"
  log "Configuring GRUB bootargs drop-in: ${dropin}"
  log "  Bootargs: ${args}"

  if [ "$DRY_RUN" -eq 1 ]; then
    printf '  DRY-RUN: write %s with GRUB_CMDLINE_LINUX_DEFAULT+="%s"\n' "$dropin" "$args"
    return 0
  fi

  mkdir -p /etc/default/grub.d
  backup_file "$dropin"
  cat > "$dropin" <<EOF
# Managed by m1max-j316c-postinstall.sh (M1 Max 16-inch J316c / T6001)
GRUB_CMDLINE_LINUX_DEFAULT="\${GRUB_CMDLINE_LINUX_DEFAULT} ${args}"
EOF

  regenerate_bootloader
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
