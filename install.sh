#!/usr/bin/env bash
# One-line installer for the Aurora M1 Max 16" (J316c / T6001) daily-driver bundle (v1.1.0)
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/AxxzyWasTaken/aurora-m1max-installer/main/install.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/AxxzyWasTaken/aurora-m1max-installer/main/install.sh | bash -s -- --xdr-1000nit --battery-limit 80

set -euo pipefail

VERSION="v1.1.0"
BUNDLE_NAME="aurora-m1max-j316c-v1.1.tar.zst"
BASE_URL="https://github.com/AxxzyWasTaken/aurora-m1max-installer/releases/download/${VERSION}"

log() { printf '[aurora-m1max-install] %s\n' "$*"; }
die() { printf '[aurora-m1max-install] ERROR: %s\n' "$*" >&2; exit 1; }

for cmd in curl sha256sum tar zstd; do
  command -v "$cmd" >/dev/null 2>&1 || die "Required tool not found: ${cmd}"
done

TMPDIR="$(mktemp -d "${TMPDIR:-/tmp}/aurora-m1max-install.XXXXXX")"
cleanup() {
  rm -rf "$TMPDIR"
}
trap cleanup EXIT

log "Downloading ${BUNDLE_NAME} (${VERSION})..."
curl -fL --progress-bar "${BASE_URL}/${BUNDLE_NAME}" -o "${TMPDIR}/${BUNDLE_NAME}"
curl -fsSL "${BASE_URL}/${BUNDLE_NAME}.sha256" -o "${TMPDIR}/${BUNDLE_NAME}.sha256"

log "Verifying SHA-256 checksum..."
(cd "$TMPDIR" && sha256sum -c "${BUNDLE_NAME}.sha256")

log "Extracting bundle..."
mkdir -p "${TMPDIR}/bundle"
tar --zstd -xf "${TMPDIR}/${BUNDLE_NAME}" -C "${TMPDIR}/bundle"

POSTINSTALL="${TMPDIR}/bundle/m1max-j316c-postinstall.sh"
[ -x "$POSTINSTALL" ] || die "Expected executable post-install script inside bundle: ${POSTINSTALL}"

log "Running M1 Max post-install..."
if [ "$(id -u)" -eq 0 ]; then
  "$POSTINSTALL" --apply-bundle "${TMPDIR}/bundle" "$@"
else
  sudo "$POSTINSTALL" --apply-bundle "${TMPDIR}/bundle" "$@"
fi
