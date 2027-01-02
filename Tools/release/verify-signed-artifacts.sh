#!/usr/bin/env bash
# Verify final release artifacts for the selected signing mode.
#
# Usage:
#   Tools/release/verify-signed-artifacts.sh --mode signed|unsigned \
#     --pkg <path> --dmg <path> [--app-bundle <path>] [--prefs-bundle <path>] \
#     [--expected-signing-class-file <path>]
#
# When --expected-signing-class-file is supplied, its content must match the
# selected mode (`adhoc` for unsigned, `developer-id` for signed); mismatch or
# missing marker fails closed before any unsigned notice or signed pass.
#
# signed mode verifies:
#   - optional bundle codesign (--deep --strict)
#   - .pkg: pkgutil --check-signature (must report "Developer ID Installer"),
#           xcrun stapler validate, spctl --assess --type install
#   - .dmg: codesign --verify, xcrun stapler validate,
#           spctl --assess --type open --context context:primary-signature
#     (the primary-signature context is the documented Gatekeeper assessment
#     form for disk images; `spctl --assess --type open` without a context
#     expects a document/application rather than a disk image).
#
# unsigned mode validates artifact presence and then skips ONLY the
# signature/notarization/stapling/Gatekeeper checks, emitting an explicit
# [UNSIGNED] notice. It never invokes codesign/pkgutil/xcrun/spctl.
set -euo pipefail

MODE=""
PKG=""
DMG=""
APP_BUNDLE=""
PREFS_BUNDLE=""
EXPECTED_SIGNING_CLASS_FILE=""

usage() {
  echo "usage: $0 --mode signed|unsigned --pkg <path> --dmg <path> [--app-bundle <path>] [--prefs-bundle <path>] [--expected-signing-class-file <path>]" >&2
  exit 2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode)
      [[ $# -ge 2 ]] || usage
      MODE="$2"
      shift 2
      ;;
    --pkg)
      [[ $# -ge 2 ]] || usage
      PKG="$2"
      shift 2
      ;;
    --dmg)
      [[ $# -ge 2 ]] || usage
      DMG="$2"
      shift 2
      ;;
    --app-bundle)
      [[ $# -ge 2 ]] || usage
      APP_BUNDLE="$2"
      shift 2
      ;;
    --prefs-bundle)
      [[ $# -ge 2 ]] || usage
      PREFS_BUNDLE="$2"
      shift 2
      ;;
    --expected-signing-class-file)
      [[ $# -ge 2 ]] || usage
      EXPECTED_SIGNING_CLASS_FILE="$2"
      shift 2
      ;;
    -h|--help)
      usage
      ;;
    *)
      echo "[ERROR] Unknown argument: $1" >&2
      usage
      ;;
  esac
done

if [[ "$MODE" != "signed" && "$MODE" != "unsigned" ]]; then
  echo "[ERROR] Invalid --mode '${MODE}': expected 'signed' or 'unsigned'." >&2
  exit 2
fi
if [[ -z "$PKG" || -z "$DMG" ]]; then
  echo "[ERROR] Both --pkg and --dmg are required." >&2
  exit 2
fi
if [[ ! -f "$PKG" || ! -s "$PKG" ]]; then
  echo "[FAIL] Signed artifact verification failed: ${PKG} (missing or empty pkg)" >&2
  exit 1
fi
if [[ ! -f "$DMG" || ! -s "$DMG" ]]; then
  echo "[FAIL] Signed artifact verification failed: ${DMG} (missing or empty dmg)" >&2
  exit 1
fi
if [[ -n "$APP_BUNDLE" && ! -d "$APP_BUNDLE" ]]; then
  echo "[FAIL] Signed artifact verification failed: ${APP_BUNDLE} (missing app bundle)" >&2
  exit 1
fi
if [[ -n "$PREFS_BUNDLE" && ! -d "$PREFS_BUNDLE" ]]; then
  echo "[FAIL] Signed artifact verification failed: ${PREFS_BUNDLE} (missing preferences bundle)" >&2
  exit 1
fi

if [[ -n "$EXPECTED_SIGNING_CLASS_FILE" ]]; then
  if [[ -L "$EXPECTED_SIGNING_CLASS_FILE" || ! -f "$EXPECTED_SIGNING_CLASS_FILE" || ! -r "$EXPECTED_SIGNING_CLASS_FILE" ]]; then
    echo "[FAIL] Expected signing class marker is missing, unreadable, or a symlink: ${EXPECTED_SIGNING_CLASS_FILE}" >&2
    exit 1
  fi
  ACTUAL_SIGNING_CLASS="$(tr -d ' \t\r\n' < "$EXPECTED_SIGNING_CLASS_FILE" 2>/dev/null || true)"
  if [[ "$MODE" == "signed" ]]; then
    REQUIRED_SIGNING_CLASS="developer-id"
  else
    REQUIRED_SIGNING_CLASS="adhoc"
  fi
  if [[ "$ACTUAL_SIGNING_CLASS" != "$REQUIRED_SIGNING_CLASS" ]]; then
    echo "[FAIL] Expected signing class marker mismatch: mode=${MODE} requires '${REQUIRED_SIGNING_CLASS}' (got '${ACTUAL_SIGNING_CLASS}')." >&2
    exit 1
  fi
  case "$ACTUAL_SIGNING_CLASS" in
    adhoc|developer-id) ;;
    *)
      echo "[FAIL] Expected signing class marker has invalid value: '${ACTUAL_SIGNING_CLASS}'." >&2
      exit 1
      ;;
  esac
  echo "[PASS] expected-signing-class marker matches mode (${ACTUAL_SIGNING_CLASS})"
fi

if [[ "$MODE" == "unsigned" ]]; then
  echo "[UNSIGNED] Skipping signature/notarization/stapling/Gatekeeper checks (unsigned/ad-hoc build)."
  exit 0
fi

fail_artifact() {
  local artifact="$1"
  echo "[FAIL] Signed artifact verification failed: ${artifact}" >&2
  exit 1
}

check_hardened_runtime() {
  local bundle="$1"
  local details
  if ! details="$(codesign -dv --verbose=4 "$bundle" 2>&1)"; then
    printf '%s\n' "$details" >&2
    fail_artifact "$bundle"
  fi
  if ! grep -q 'flags=.*runtime' <<<"$details"; then
    printf '%s\n' "$details" >&2
    echo "[FAIL] Signed artifact verification failed: ${bundle} (missing Hardened Runtime flag)" >&2
    exit 1
  fi
}

# Optional bundle checks first (inside-out).
if [[ -n "$PREFS_BUNDLE" ]]; then
  codesign --verify --deep --strict --verbose=2 "$PREFS_BUNDLE" || fail_artifact "$PREFS_BUNDLE"
  check_hardened_runtime "$PREFS_BUNDLE"
fi
if [[ -n "$APP_BUNDLE" ]]; then
  codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE" || fail_artifact "$APP_BUNDLE"
  check_hardened_runtime "$APP_BUNDLE"
fi

# --- .pkg verification -----------------------------------------------------
PKG_SIGNATURE_OUTPUT=""
if ! PKG_SIGNATURE_OUTPUT="$(pkgutil --check-signature "$PKG" 2>&1)"; then
  printf '%s\n' "$PKG_SIGNATURE_OUTPUT" >&2
  fail_artifact "$PKG"
fi
if ! grep -qi 'Developer ID Installer' <<<"$PKG_SIGNATURE_OUTPUT"; then
  printf '%s\n' "$PKG_SIGNATURE_OUTPUT" >&2
  echo "[FAIL] Signed artifact verification failed: ${PKG} (missing Developer ID Installer signature)" >&2
  exit 1
fi
xcrun stapler validate "$PKG" || fail_artifact "$PKG"
spctl --assess --type install --verbose=4 "$PKG" || fail_artifact "$PKG"

# --- .dmg verification -----------------------------------------------------
codesign --verify --verbose=2 "$DMG" || fail_artifact "$DMG"
xcrun stapler validate "$DMG" || fail_artifact "$DMG"
spctl --assess --type open --context context:primary-signature --verbose=4 "$DMG" || fail_artifact "$DMG"

echo "[PASS] Signed artifact verification passed (pkg + dmg)"
