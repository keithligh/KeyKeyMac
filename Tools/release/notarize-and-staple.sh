#!/usr/bin/env bash
# Notarize and staple one final macOS artifact (fail-closed).
#
# Requires notarytool JSON status == "Accepted" (not just exit code), stapler
# staple + validate, and aborts on any failure without printing secret values.
#
# Usage:
#   Tools/release/notarize-and-staple.sh --artifact <path> --profile <name> \
#     --work-dir <dir> [--keychain <path>]
set -euo pipefail

ARTIFACT=""
PROFILE=""
WORK_DIR=""
KEYCHAIN=""

usage() {
  echo "usage: $0 --artifact <path> --profile <name> --work-dir <dir> [--keychain <path>]" >&2
  exit 2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --artifact)
      [[ $# -ge 2 ]] || usage
      ARTIFACT="$2"
      shift 2
      ;;
    --profile)
      [[ $# -ge 2 ]] || usage
      PROFILE="$2"
      shift 2
      ;;
    --work-dir)
      [[ $# -ge 2 ]] || usage
      WORK_DIR="$2"
      shift 2
      ;;
    --keychain)
      [[ $# -ge 2 ]] || usage
      KEYCHAIN="$2"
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

if [[ -z "$ARTIFACT" || -z "$PROFILE" || -z "$WORK_DIR" ]]; then
  echo "[ERROR] notarize-and-staple: --artifact, --profile and --work-dir are required." >&2
  exit 2
fi
if [[ ! -f "$ARTIFACT" || ! -s "$ARTIFACT" ]]; then
  echo "[ERROR] notarize-and-staple: artifact missing or empty: ${ARTIFACT}" >&2
  exit 1
fi

mkdir -p "$WORK_DIR"
base="$(basename "$ARTIFACT")"
json="$WORK_DIR/notary-${base}.json"
errlog="$WORK_DIR/notary-${base}.stderr"
log_json="$WORK_DIR/notary-${base}-log.json"
log_err="$WORK_DIR/notary-${base}-log.stderr"

submit_rc=0
accepted=0
local_args=()
nargs=(notarytool submit "$ARTIFACT" --keychain-profile "$PROFILE" --wait --timeout 1h --output-format json)
if [[ -n "$KEYCHAIN" ]]; then
  nargs+=(--keychain "$KEYCHAIN")
fi
echo "Submitting $ARTIFACT for Apple Notarization (profile: $PROFILE)..."
xcrun "${nargs[@]}" > "$json" 2> "$errlog" || submit_rc=$?

if [[ "$submit_rc" -eq 0 ]]; then
  if python3 - "$json" <<'PY'
import json, sys

try:
    with open(sys.argv[1], encoding="utf-8") as handle:
        data = json.load(handle)
except Exception as exc:  # noqa: BLE001 - diagnostics only
    print(f"[ERROR] Unable to parse notarization response {sys.argv[1]}: {exc}", file=sys.stderr)
    sys.exit(1)
status = str(data.get("status", ""))
submission_id = data.get("id") or data.get("submissionId") or ""
if status != "Accepted":
    print(
        f"[ERROR] Notarization not accepted for submission {submission_id}: status={status}",
        file=sys.stderr,
    )
    sys.exit(1)
print(f"[PASS] Notarization accepted: {submission_id}")
PY
  then
    accepted=1
  fi
fi

sid="$(python3 - "$json" <<'PY' 2>/dev/null || true
import json, sys

try:
    with open(sys.argv[1], encoding="utf-8") as handle:
        data = json.load(handle)
except Exception:  # noqa: BLE001 - best effort only
    sys.exit(0)
print(data.get("id") or data.get("submissionId") or "")
PY
)"

if [[ -n "$sid" ]]; then
  local_args=(notarytool log "$sid" --keychain-profile "$PROFILE" "$log_json")
  if [[ -n "$KEYCHAIN" ]]; then
    local_args+=(--keychain "$KEYCHAIN")
  fi
  if xcrun "${local_args[@]}" > /dev/null 2> "$log_err"; then
    echo "[PASS] Notarization log saved: $log_json"
  else
    echo "[WARN] Could not fetch notarization log for submission $sid (see $log_err)" >&2
  fi
fi

if [[ "$accepted" -ne 1 ]]; then
  if [[ "$submit_rc" -ne 0 ]]; then
    echo "[ERROR] notarytool submit failed for $ARTIFACT (exit $submit_rc)" >&2
  fi
  if [[ -s "$errlog" ]]; then
    echo "[ERROR] notarytool stderr:" >&2
    tail -n 10 "$errlog" >&2 || true
  fi
  exit 1
fi

if ! xcrun stapler staple "$ARTIFACT"; then
  echo "[ERROR] stapler staple failed for ${ARTIFACT}" >&2
  exit 1
fi
if ! xcrun stapler validate "$ARTIFACT"; then
  echo "[ERROR] stapler validate failed for ${ARTIFACT}" >&2
  exit 1
fi
echo "[PASS] Notarization stapled and validated: ${ARTIFACT}"
