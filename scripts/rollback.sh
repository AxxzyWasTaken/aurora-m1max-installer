#!/usr/bin/env bash
# Atomic rollback helper for M1 Max 16-inch (J316c / T6001) post-install snapshots
# Restores kernel/bootloader configs (Aura/Limine/GRUB/BLS), Mesa Borealis activation,
# Enclave iMessage (enclave-messages + imsg + user daemon), and ALS brightness settings.
#
# Usage:
#   sudo ./rollback.sh                  # Restores the most recent backup in /root/aurora-j316c-backup/
#   sudo ./rollback.sh --list           # Lists available backup snapshots
#   sudo ./rollback.sh <BACKUP_DIR>     # Restores a specific snapshot directory
#   sudo ./rollback.sh --dry-run [DIR]  # Shows what would be restored without modifying files

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKUP_ROOT="/root/aurora-j316c-backup"
DRY_RUN=0
LIST_ONLY=0
TARGET=""

die() { printf '[j316c-rollback] ERROR: %s\n' "$*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --list) LIST_ONLY=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help)
      sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *) TARGET="$1"; shift ;;
  esac
done

if [ "$LIST_ONLY" -eq 1 ]; then
  if [ ! -d "$BACKUP_ROOT" ]; then
    printf '[j316c-rollback] No backups found in %s\n' "$BACKUP_ROOT"
    exit 0
  fi
  printf 'Available rollback snapshots in %s:\n' "$BACKUP_ROOT"
  ls -1dt "${BACKUP_ROOT}"/j316c-* 2>/dev/null || printf '  (none)\n'
  exit 0
fi

if [ -z "$TARGET" ]; then
  if [ -d "$BACKUP_ROOT" ]; then
    TARGET="$(ls -1dt "${BACKUP_ROOT}"/j316c-* 2>/dev/null | head -n 1 || true)"
  fi
  if [ -z "$TARGET" ]; then
    if [ "$DRY_RUN" -eq 1 ]; then
      printf '[j316c-rollback] DRY-RUN: no snapshots exist in %s yet (nothing to roll back).\n' "$BACKUP_ROOT"
      exit 0
    fi
    die "No rollback snapshot found in ${BACKUP_ROOT}. Pass a snapshot directory explicitly."
  fi
fi

POST="${SCRIPT_DIR}/m1max-j316c-postinstall.sh"
[ -x "$POST" ] || die "Expected m1max-j316c-postinstall.sh alongside rollback.sh at ${POST}"

CMD=("$POST" --rollback "$TARGET")
[ "$DRY_RUN" -eq 1 ] && CMD+=(--dry-run)

exec "${CMD[@]}"
