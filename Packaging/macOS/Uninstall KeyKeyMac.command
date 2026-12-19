#!/usr/bin/env bash
set -euo pipefail

# KeyKey for macOS — Clean Uninstaller
# Supports interactive double-click in Finder, --quiet, --purge-user-data, and --self-test <dir>.

QUIET=0
PURGE_USER_DATA=0
SELF_TEST_REQUESTED=0
SELF_TEST_DIR=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --quiet) QUIET=1; shift ;;
    --purge-user-data) PURGE_USER_DATA=1; shift ;;
    --self-test)
      SELF_TEST_REQUESTED=1
      if [[ $# -lt 2 ]] || [[ -z "${2:-}" ]]; then
        echo "[ERROR] --self-test requires a non-empty target directory." >&2
        exit 2
      fi
      SELF_TEST_DIR="$2"
      shift 2
      ;;
    *)
      shift
      ;;
  esac
done

run_uninstall() {
  local sys_app="$1"
  local user_app="$2"
  local user_data="$3"
  local tmp_root="$4"
  local test_mode="$5"

  # 1. Disable input source in macOS Carbon Text Input Sources (live mode only)
  if [[ "$test_mode" -eq 0 ]]; then
    if [[ -x "$user_app/Contents/MacOS/KeyKey" ]]; then
      "$user_app/Contents/MacOS/KeyKey" --unregister-input-source || true
    elif [[ -x "$sys_app/Contents/MacOS/KeyKey" ]]; then
      "$sys_app/Contents/MacOS/KeyKey" --unregister-input-source || true
    fi

    # 2. Stop running KeyKey processes
    killall KeyKeyPreferences >/dev/null 2>&1 || true
    killall KeyKey >/dev/null 2>&1 || true
  fi

  # 3. Remove per-user installation if present
  if [[ -d "$user_app" ]]; then
    echo "Removing $user_app..."
    rm -rf "$user_app"
  fi

  # 4. Remove legacy system-wide installation, staging dir, and package receipt if present
  if [[ "$test_mode" -eq 1 ]]; then
    if [[ -d "$sys_app" ]]; then
      echo "Removing $sys_app..."
      rm -rf "$sys_app"
    fi
  elif [[ -d "$sys_app" ]] || [[ -d "/Library/Application Support/KeyKeyMac" ]] || pkgutil --pkg-info com.keithli.inputmethod.KeyKey.pkg >/dev/null 2>&1; then
    echo "Administrator privileges are required to remove legacy system files and clear installer receipt."
    if [[ -d "$sys_app" ]]; then
      sudo rm -rf "$sys_app"
    fi
    if [[ -d "/Library/Application Support/KeyKeyMac" ]]; then
      sudo rm -rf "/Library/Application Support/KeyKeyMac"
    fi
    sudo pkgutil --forget com.keithli.inputmethod.KeyKey.pkg >/dev/null 2>&1 || true
  fi

  # Flush user-writable Carbon IntlDataCache so removed KeyKey.app does not linger in cache
  if [[ "$test_mode" -eq 0 ]]; then
    local user_cache_dir
    user_cache_dir="$(/usr/bin/getconf DARWIN_USER_CACHE_DIR 2>/dev/null || true)"
    case "$user_cache_dir" in
      /var/folders/*|/private/var/folders/*)
        rm -f "$user_cache_dir"/com.apple.IntlDataCache.le* \
              "$user_cache_dir"/*/com.apple.IntlDataCache.le* 2>/dev/null || true
        ;;
    esac
  fi

  # 5. Preserve ~/Library/Application Support/KeyKey by default (user phrases, .cin tables, preferences)
  if [[ -d "$user_data" ]]; then
    if [[ "$PURGE_USER_DATA" -eq 1 ]]; then
      echo "Removing user data at $user_data..."
      rm -rf "$user_data"
    elif [[ "$QUIET" -eq 0 ]] && [[ "$test_mode" -eq 0 ]] && [[ -t 0 ]]; then
      echo ""
      echo "Your personal phrases, custom .cin tables, and preferences are stored in:"
      echo "  $user_data"
      read -r -p "Also delete personal phrases and preferences? [y/N]: " REPLY
      if [[ "$REPLY" =~ ^[Yy]$ ]]; then
        rm -rf "$user_data"
        echo "Removed $user_data."
      else
        echo "Preserved $user_data."
      fi
    else
      echo "Preserved user data at $user_data (pass --purge-user-data to remove it)."
    fi
  fi

  # 6. Clean any temporary downloaded update staging directories
  rm -rf "$tmp_root"/KeyKeyMac-Update-* 2>/dev/null || true
}

if [[ "$SELF_TEST_REQUESTED" -eq 1 ]]; then
  if [[ -z "$SELF_TEST_DIR" ]]; then
    echo "[ERROR] --self-test requires a non-empty target directory." >&2
    exit 2
  fi
  mkdir -p "$SELF_TEST_DIR"
  WORK_DIR="$(mktemp -d "${SELF_TEST_DIR%/}/keykeymac-selftest.XXXXXX")"
  trap 'rm -rf "$WORK_DIR"' EXIT

  MOCK_SYS="$WORK_DIR/SystemInputMethods/KeyKey.app"
  MOCK_USER="$WORK_DIR/UserInputMethods/KeyKey.app"
  MOCK_DATA="$WORK_DIR/AppSupport/KeyKey"
  MOCK_TMP="$WORK_DIR/Tmp"

  mkdir -p "$MOCK_SYS/Contents/MacOS" "$MOCK_USER/Contents/MacOS" "$MOCK_DATA" "$MOCK_TMP/KeyKeyMac-Update-1234"
  touch "$MOCK_DATA/com.keykeywin.KeyKey.plist" "$MOCK_TMP/KeyKeyMac-Update-1234/KeyKeyMac-1.0.16.pkg"

  # Pass 1: Default quiet mode executes real run_uninstall -> removes app bundles & update cache, preserves user data
  QUIET=1
  PURGE_USER_DATA=0
  run_uninstall "$MOCK_SYS" "$MOCK_USER" "$MOCK_DATA" "$MOCK_TMP" 1

  if [[ -e "$MOCK_SYS" ]] || [[ -e "$MOCK_USER" ]]; then
    echo "[SELF-TEST FAIL] run_uninstall failed to remove mock KeyKey.app bundles" >&2
    exit 1
  fi
  if [[ -e "$MOCK_TMP/KeyKeyMac-Update-1234" ]]; then
    echo "[SELF-TEST FAIL] run_uninstall failed to remove temporary update staging" >&2
    exit 1
  fi
  if [[ ! -f "$MOCK_DATA/com.keykeywin.KeyKey.plist" ]]; then
    echo "[SELF-TEST FAIL] run_uninstall must preserve user data when PURGE_USER_DATA=0" >&2
    exit 1
  fi

  # Pass 2: --purge-user-data executes real run_uninstall -> removes user data cleanly
  PURGE_USER_DATA=1
  run_uninstall "$MOCK_SYS" "$MOCK_USER" "$MOCK_DATA" "$MOCK_TMP" 1

  if [[ -e "$MOCK_DATA" ]]; then
    echo "[SELF-TEST FAIL] run_uninstall failed to purge user data when PURGE_USER_DATA=1" >&2
    exit 1
  fi

  rm -rf "$WORK_DIR"
  trap - EXIT
  echo "[PASS] Uninstall KeyKeyMac.command --self-test passed (exercised real run_uninstall preserve & purge paths)."
  exit 0
fi

echo "=============================================="
echo "  KeyKey for macOS — Uninstaller"
echo "=============================================="

run_uninstall \
  "/Library/Input Methods/KeyKey.app" \
  "$HOME/Library/Input Methods/KeyKey.app" \
  "$HOME/Library/Application Support/KeyKey" \
  "${TMPDIR:-/tmp}" \
  0

echo ""
echo "KeyKey for macOS has been uninstalled cleanly."
if [[ "$QUIET" -eq 0 ]] && [[ -t 0 ]]; then
  read -r -p "Press Return to close this window..." _
fi
