#!/usr/bin/env bash
# Sign a flat macOS installer package with a Developer ID Installer identity.
# Fails closed on missing inputs or when productsign produces no output; never prints secrets.
#
# Usage:
#   Tools/release/sign-installer.sh --identity <name> --input <unsigned.pkg> --output <signed.pkg>
set -euo pipefail

IDENTITY=""
INPUT=""
OUTPUT=""

usage() {
  echo "usage: $0 --identity <name> --input <unsigned.pkg> --output <signed.pkg>" >&2
  exit 2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --identity)
      [[ $# -ge 2 ]] || usage
      IDENTITY="$2"
      shift 2
      ;;
    --input)
      [[ $# -ge 2 ]] || usage
      INPUT="$2"
      shift 2
      ;;
    --output)
      [[ $# -ge 2 ]] || usage
      OUTPUT="$2"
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

if [[ -z "$IDENTITY" || -z "$INPUT" || -z "$OUTPUT" ]]; then
  echo "[ERROR] sign-installer: --identity, --input and --output are all required." >&2
  exit 2
fi
if [[ ! -f "$INPUT" || ! -s "$INPUT" ]]; then
  echo "[ERROR] sign-installer: input package missing or empty: ${INPUT}" >&2
  exit 1
fi
if [[ "$INPUT" == "$OUTPUT" ]]; then
  echo "[ERROR] sign-installer: output must differ from input: ${OUTPUT}" >&2
  exit 1
fi
if [[ -e "$OUTPUT" && "$INPUT" -ef "$OUTPUT" ]]; then
  echo "[ERROR] sign-installer: output must not refer to the same file as input: ${OUTPUT}" >&2
  exit 1
fi

echo "Signing installer package with Developer ID Installer"
rm -f "$OUTPUT"
if ! productsign --timestamp --sign "$IDENTITY" "$INPUT" "$OUTPUT"; then
  echo "[ERROR] sign-installer: productsign failed for ${INPUT}" >&2
  rm -f "$OUTPUT"
  exit 1
fi
if [[ ! -s "$OUTPUT" ]]; then
  echo "[ERROR] sign-installer: productsign produced no output at ${OUTPUT}" >&2
  rm -f "$OUTPUT"
  exit 1
fi
echo "[PASS] Installer package signed: ${OUTPUT}"
