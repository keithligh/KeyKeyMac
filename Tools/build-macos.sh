#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
set -a
# shellcheck source=Tools/test-timeouts.env
source "$ROOT_DIR/Tools/test-timeouts.env"
set +a
CARGO_BIN="${CARGO_BIN:-$HOME/.cargo/bin/cargo}"
VERSION="$(sed -n 's/^version = "\([^"]*\)".*/\1/p' "$ROOT_DIR/EngineRust/Cargo.toml" | tr -d '\r' | head -n 1)"
if [[ -z "$VERSION" ]]; then
  echo "[ERROR] Could not read version from EngineRust/Cargo.toml" >&2
  exit 1
fi
MIN_MACOS="13.0"
BUILD_DIR="$ROOT_DIR/build"
UNIV_DIR="$BUILD_DIR/universal"
STAGE_DIR="$BUILD_DIR/stage"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$STAGE_DIR/KeyKey.app"
PREFS_BUNDLE="$APP_BUNDLE/Contents/SharedSupport/KeyKeyPreferences.app"

INSTALL_USER=0
MAKE_PACKAGES=0
for arg in "$@"; do
  case "$arg" in
    --install-user) INSTALL_USER=1 ;;
    --package) MAKE_PACKAGES=1 ;;
  esac
done

mkdir -p "$UNIV_DIR" "$STAGE_DIR" "$DIST_DIR"
mkdir -p "$BUILD_DIR/data"
ln -sfn "$ROOT_DIR/Databases" "$BUILD_DIR/data/Databases"

echo "=== [0/7] Verifying version consistency and generating build config ==="
python3 "$ROOT_DIR/Tools/check-version-consistency.py" --repo-root "$ROOT_DIR"
GENERATED_DIR="$BUILD_DIR/generated"
mkdir -p "$GENERATED_DIR"
BUILD_CONFIG_SWIFT="$GENERATED_DIR/KeyKeyBuildConfig.swift"
python3 "$ROOT_DIR/Tools/generate-release-config.py" \
  --config "$ROOT_DIR/Tools/release-channel.conf" \
  --version "$VERSION" \
  --output "$BUILD_CONFIG_SWIFT"

# Signing mode is all-or-nothing: never degrade a requested signed build to ad-hoc.
SIGNED_MODE=0
SIGNING_ENV_COUNT=0
for SIGNING_VAR in APPLE_DEV_ID_APP APPLE_DEV_ID_INSTALLER APPLE_NOTARY_PROFILE; do
  if [[ -n "${!SIGNING_VAR:-}" ]]; then
    SIGNING_ENV_COUNT=$((SIGNING_ENV_COUNT + 1))
  fi
done
if [[ "$SIGNING_ENV_COUNT" -eq 0 ]]; then
  if [[ -n "${APPLE_NOTARY_KEYCHAIN:-}" ]]; then
    echo "[ERROR] Partial signing configuration: require all of APPLE_DEV_ID_APP, APPLE_DEV_ID_INSTALLER, APPLE_NOTARY_PROFILE (and APPLE_NOTARY_KEYCHAIN only with them)." >&2
    exit 1
  fi
  SIGNED_MODE=0
  echo "[UNSIGNED] Building unsigned/unnotarized artifacts (ad-hoc signed). Set APPLE_DEV_ID_APP / APPLE_DEV_ID_INSTALLER / APPLE_NOTARY_PROFILE for signed/notarized output."
elif [[ "$SIGNING_ENV_COUNT" -eq 3 ]]; then
  SIGNED_MODE=1
  echo "[SIGNED] Signed/notarized build requested; all signing/notarization env variables present."
else
  echo "[ERROR] Partial signing configuration: require all of APPLE_DEV_ID_APP, APPLE_DEV_ID_INSTALLER, APPLE_NOTARY_PROFILE (and APPLE_NOTARY_KEYCHAIN only with them)." >&2
  exit 1
fi

python3 "$ROOT_DIR/Tools/audit-privacy-license.py" --source-only --repo-root "$ROOT_DIR"

# Scrub local build-machine paths from Rust & Swift release Mach-O binaries
# Use CARGO_ENCODED_RUSTFLAGS (0x1f unit-separated) so paths with spaces never split in Cargo.
CARGO_SEP="$(printf '\037')"
REMAP_ENCODED="--remap-path-prefix=${ROOT_DIR}=keykeymac${CARGO_SEP}--remap-path-prefix=${HOME}/.cargo=cargo${CARGO_SEP}--remap-path-prefix=${HOME}/.rustup=rustup"
if [[ -n "${CARGO_ENCODED_RUSTFLAGS:-}" ]]; then
  export CARGO_ENCODED_RUSTFLAGS="${CARGO_ENCODED_RUSTFLAGS}${CARGO_SEP}${REMAP_ENCODED}"
elif [[ -n "${RUSTFLAGS:-}" ]]; then
  EXISTING_ENCODED=""
  IFS=$' \t\n' read -r -d '' -a RUSTFLAGS_ARR <<< "$RUSTFLAGS" || true
  for tok in "${RUSTFLAGS_ARR[@]}"; do
    if [[ -n "$EXISTING_ENCODED" ]]; then
      EXISTING_ENCODED="${EXISTING_ENCODED}${CARGO_SEP}${tok}"
    else
      EXISTING_ENCODED="$tok"
    fi
  done
  if [[ -n "$EXISTING_ENCODED" ]]; then
    export CARGO_ENCODED_RUSTFLAGS="${EXISTING_ENCODED}${CARGO_SEP}${REMAP_ENCODED}"
  else
    export CARGO_ENCODED_RUSTFLAGS="$REMAP_ENCODED"
  fi
else
  export CARGO_ENCODED_RUSTFLAGS="$REMAP_ENCODED"
fi

echo "=== [1/7] Running Rust Unit Tests (EngineRust) ==="
python3 "$ROOT_DIR/Tools/run-with-timeout.py" --label rust-unit-tests --phase test \
  --tier rust-tests -- \
  "$CARGO_BIN" test --manifest-path "$ROOT_DIR/EngineRust/Cargo.toml"

echo "=== [2/7] Building Universal Rust libkeykey_engine.a & KeyKeyDbCooker (arm64 + x86_64) ==="
python3 "$ROOT_DIR/Tools/run-with-timeout.py" --label rust-build-aarch64 --phase build \
  --tier rust-build -- \
  "$CARGO_BIN" build --manifest-path "$ROOT_DIR/EngineRust/Cargo.toml" --release --target aarch64-apple-darwin
python3 "$ROOT_DIR/Tools/run-with-timeout.py" --label rust-build-x86_64 --phase build \
  --tier rust-build -- \
  "$CARGO_BIN" build --manifest-path "$ROOT_DIR/EngineRust/Cargo.toml" --release --target x86_64-apple-darwin

lipo -create \
  "$ROOT_DIR/EngineRust/target/aarch64-apple-darwin/release/libkeykey_engine.a" \
  "$ROOT_DIR/EngineRust/target/x86_64-apple-darwin/release/libkeykey_engine.a" \
  -output "$UNIV_DIR/libkeykey_engine.a"

lipo -create \
  "$ROOT_DIR/EngineRust/target/aarch64-apple-darwin/release/KeyKeyDbCooker" \
  "$ROOT_DIR/EngineRust/target/x86_64-apple-darwin/release/KeyKeyDbCooker" \
  -output "$UNIV_DIR/KeyKeyDbCooker"

lipo -info "$UNIV_DIR/libkeykey_engine.a"
lipo -info "$UNIV_DIR/KeyKeyDbCooker"

SDK_PATH="$(xcrun --show-sdk-path)"
# Discover Swift sources dynamically (bash 3.2 compatible: no mapfile).
SHARED_SRCS=()
while IFS= read -r source_file; do
  SHARED_SRCS+=("$source_file")
done < <(find "$ROOT_DIR/MacOS/Shared" -maxdepth 1 -type f -name '*.swift' | LC_ALL=C sort)
IME_SRCS=()
while IFS= read -r source_file; do
  IME_SRCS+=("$source_file")
done < <(find "$ROOT_DIR/MacOS/IME" -maxdepth 1 -type f -name '*.swift' | LC_ALL=C sort)
# Keep UpdateChecker.swift as the first Preferences entry (privacy-audit static
# anchor) and auto-discover the remaining Preferences sources.
PREFS_SRCS=("$ROOT_DIR/MacOS/Preferences/UpdateChecker.swift")
while IFS= read -r source_file; do
  if [[ "$source_file" != "$ROOT_DIR/MacOS/Preferences/UpdateChecker.swift" ]]; then
    PREFS_SRCS+=("$source_file")
  fi
done < <(find "$ROOT_DIR/MacOS/Preferences" -maxdepth 1 -type f -name '*.swift' | LC_ALL=C sort)

echo "=== [3/7] Generating KeyKey.icns, KeyKeyMenuTemplate.{pdf,tiff} & docs/assets/keykey-logo.png ==="
python3 "$ROOT_DIR/Tools/run-with-timeout.py" --label swiftc-icongen --phase build \
  --tier swift-build -- \
  swiftc -O -sdk "$SDK_PATH" \
  "$ROOT_DIR/MacOS/Shared/KeyKeyIconRenderer.swift" \
  "$ROOT_DIR/Tools/IconGen.swift" \
  -framework AppKit -framework CoreGraphics -framework CoreText \
  -o "$BUILD_DIR/IconGen"

ICONSET_DIR="$BUILD_DIR/KeyKey.iconset"
rm -rf "$ICONSET_DIR"
"$BUILD_DIR/IconGen" "$ICONSET_DIR" "$BUILD_DIR/KeyKeyMenuTemplate.pdf" "$ROOT_DIR/docs/assets/keykey-logo.png"
iconutil -c icns "$ICONSET_DIR" -o "$BUILD_DIR/KeyKey.icns"

python3 "$ROOT_DIR/Tools/run-with-timeout.py" --label swiftc-licensegen --phase build \
  --tier swift-build -- \
  swiftc -O -sdk "$SDK_PATH" \
  "$ROOT_DIR/Tools/LicenseGen.swift" \
  -framework Foundation -framework AppKit \
  -o "$BUILD_DIR/LicenseGen"

echo "=== [4/7] Compiling Universal KeyKey (IME) & KeyKeyPreferences (arm64 + x86_64) ==="
for ARCH in arm64 x86_64; do
  python3 "$ROOT_DIR/Tools/run-with-timeout.py" --label "swiftc-ime-${ARCH}" --phase build \
    --tier swift-build -- \
    swiftc -O -target "${ARCH}-apple-macos${MIN_MACOS}" -sdk "$SDK_PATH" \
    -file-prefix-map "$ROOT_DIR"=keykeymac \
    -import-objc-header "$ROOT_DIR/include/keykey_engine_ffi.h" \
    "${SHARED_SRCS[@]}" "${IME_SRCS[@]}" \
    "$UNIV_DIR/libkeykey_engine.a" \
    -lsqlite3 -framework CoreFoundation -framework CoreText -framework Carbon -framework InputMethodKit -framework AppKit -framework Security \
    -o "$BUILD_DIR/KeyKey-${ARCH}"

  python3 "$ROOT_DIR/Tools/run-with-timeout.py" --label "swiftc-prefs-${ARCH}" --phase build \
    --tier swift-build -- \
    swiftc -O -target "${ARCH}-apple-macos${MIN_MACOS}" -sdk "$SDK_PATH" \
    -file-prefix-map "$ROOT_DIR"=keykeymac \
    -import-objc-header "$ROOT_DIR/include/keykey_engine_ffi.h" \
    "${SHARED_SRCS[@]}" "${PREFS_SRCS[@]}" "$BUILD_CONFIG_SWIFT" \
    "$UNIV_DIR/libkeykey_engine.a" \
    -lsqlite3 -framework CoreFoundation -framework CoreText -framework AppKit -framework SwiftUI -framework CryptoKit -framework Security \
    -o "$BUILD_DIR/KeyKeyPreferences-${ARCH}"
done

lipo -create "$BUILD_DIR/KeyKey-arm64" "$BUILD_DIR/KeyKey-x86_64" -output "$UNIV_DIR/KeyKey"
lipo -create "$BUILD_DIR/KeyKeyPreferences-arm64" "$BUILD_DIR/KeyKeyPreferences-x86_64" -output "$UNIV_DIR/KeyKeyPreferences"

echo "=== [5/7] Assembling KeyKey.app & Embedded KeyKeyPreferences.app Bundles ==="
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" \
         "$APP_BUNDLE/Contents/Resources/Databases" \
         "$APP_BUNDLE/Contents/Resources/DataTables" \
         "$APP_BUNDLE/Contents/Resources/Base.lproj" \
         "$APP_BUNDLE/Contents/Resources/en.lproj" \
         "$APP_BUNDLE/Contents/Resources/zh-Hant.lproj" \
         "$APP_BUNDLE/Contents/Resources/zh-Hans.lproj" \
         "$PREFS_BUNDLE/Contents/MacOS" \
         "$PREFS_BUNDLE/Contents/Resources"

cp "$UNIV_DIR/KeyKey" "$APP_BUNDLE/Contents/MacOS/KeyKey"
cp "$ROOT_DIR/MacOS/IME/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$ROOT_DIR/MacOS/IME/Resources/Base.lproj/InfoPlist.strings" "$APP_BUNDLE/Contents/Resources/Base.lproj/"
cp "$ROOT_DIR/MacOS/IME/Resources/en.lproj/InfoPlist.strings" "$APP_BUNDLE/Contents/Resources/en.lproj/"
cp "$ROOT_DIR/MacOS/IME/Resources/zh-Hant.lproj/InfoPlist.strings" "$APP_BUNDLE/Contents/Resources/zh-Hant.lproj/"
cp "$ROOT_DIR/MacOS/IME/Resources/zh-Hans.lproj/InfoPlist.strings" "$APP_BUNDLE/Contents/Resources/zh-Hans.lproj/"
cp "$BUILD_DIR/KeyKey.icns" "$APP_BUNDLE/Contents/Resources/KeyKey.icns"
cp "$BUILD_DIR/KeyKeyMenuTemplate.pdf" "$APP_BUNDLE/Contents/Resources/KeyKeyMenuTemplate.pdf"
cp "$BUILD_DIR/KeyKeyMenuTemplate.tiff" "$APP_BUNDLE/Contents/Resources/KeyKeyMenuTemplate.tiff"
cp "$ROOT_DIR/Databases/KeyKeyLexicon.klm" "$APP_BUNDLE/Contents/Resources/Databases/KeyKeyLexicon.klm"
cp "$ROOT_DIR/DataTables/NewYale.cin" "$APP_BUNDLE/Contents/Resources/DataTables/NewYale.cin"
cp "$ROOT_DIR/DataTables/Relaxhk.cin" "$APP_BUNDLE/Contents/Resources/DataTables/Relaxhk.cin"
cp "$ROOT_DIR/LICENSE.txt" "$APP_BUNDLE/Contents/Resources/LICENSE.txt"
cp "$ROOT_DIR/THIRD_PARTY_NOTICES.md" "$APP_BUNDLE/Contents/Resources/THIRD_PARTY_NOTICES.md"

cp "$UNIV_DIR/KeyKeyPreferences" "$PREFS_BUNDLE/Contents/MacOS/KeyKeyPreferences"
cp "$ROOT_DIR/MacOS/Preferences/Info.plist" "$PREFS_BUNDLE/Contents/Info.plist"
cp "$BUILD_DIR/KeyKey.icns" "$PREFS_BUNDLE/Contents/Resources/KeyKey.icns"
cp "$ROOT_DIR/LICENSE.txt" "$PREFS_BUNDLE/Contents/Resources/LICENSE.txt"
cp "$ROOT_DIR/THIRD_PARTY_NOTICES.md" "$PREFS_BUNDLE/Contents/Resources/THIRD_PARTY_NOTICES.md"

printf 'APPLKEYK' > "$APP_BUNDLE/Contents/PkgInfo"
printf 'APPLKEYK' > "$PREFS_BUNDLE/Contents/PkgInfo"

plutil -lint "$APP_BUNDLE/Contents/Info.plist"
plutil -lint "$PREFS_BUNDLE/Contents/Info.plist"

# Inside-out code signing (never --deep): Developer ID Hardened Runtime or explicit ad-hoc
if [[ "$SIGNED_MODE" -eq 1 ]]; then
  echo "Signing bundles with Developer ID Application (Hardened Runtime)"
  codesign --force --options runtime --timestamp --sign "$APPLE_DEV_ID_APP" "$PREFS_BUNDLE"
  codesign --force --options runtime --timestamp --sign "$APPLE_DEV_ID_APP" "$APP_BUNDLE"
else
  echo "Signing bundles ad-hoc (unsigned/unnotarized build; set APPLE_DEV_ID_APP / APPLE_DEV_ID_INSTALLER / APPLE_NOTARY_PROFILE for signed/notarized distribution)"
  codesign --force --sign - "$PREFS_BUNDLE"
  codesign --force --sign - "$APP_BUNDLE"
fi
codesign --verify --deep --strict --verbose=2 "$PREFS_BUNDLE"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

echo "=== [6/7] Offline IME Firewall, Binary Path Hygiene & Golden KeyKeyMacTests ==="
if nm -u "$APP_BUNDLE/Contents/MacOS/KeyKey" | grep -iE 'URLSession|CFNetwork' >/dev/null; then
  echo "[ERROR] Offline IME firewall violation: networking symbol found in KeyKey IME binary!" >&2
  exit 1
fi
echo "[PASS] Offline IME firewall verified: 0 URLSession/CFNetwork symbols in KeyKey.app"

if strings "$APP_BUNDLE/Contents/MacOS/KeyKey" "$PREFS_BUNDLE/Contents/MacOS/KeyKeyPreferences" | grep -E '/Users/' >/dev/null; then
  echo "[ERROR] Binary path leak detected: '/Users/' string embedded in release Mach-O binary!" >&2
  exit 1
fi
echo "[PASS] Binary path hygiene verified: 0 '/Users/' host paths in KeyKey & KeyKeyPreferences"

# Hermetic per-run test root/env for C ABI + Swift test tiers; cleaned on exit
# unless KEYKEY_KEEP_TEST_TMP=1. Build outputs in build/ and dist/ are untouched.
TEST_RUN_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/kk-build-test-run.XXXXXX")"
TEST_RUN_ROOT_ACTIVE=1
cleanup_build_test_root() {
  local rc=$?
  trap - EXIT INT TERM
  if [[ "${TEST_RUN_ROOT_ACTIVE:-0}" == "1" && -n "${TEST_RUN_ROOT:-}" && -d "$TEST_RUN_ROOT" ]]; then
    if [[ "${KEYKEY_KEEP_TEST_TMP:-}" == "1" ]]; then
      printf '[INFO] Kept test root: %s\n' "$TEST_RUN_ROOT"
    else
      rm -rf -- "$TEST_RUN_ROOT" 2>/dev/null || true
    fi
  fi
  TEST_RUN_ROOT_ACTIVE=0
  return "$rc"
}
trap cleanup_build_test_root EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

run_test_tiers() {
  local run_root="$1"
  mkdir -p "$run_root/tmp" "$run_root/user" "$run_root/data" "$run_root/staging"
  chmod 700 "$run_root" "$run_root/tmp" "$run_root/user" "$run_root/data" "$run_root/staging"
  export KEYKEY_TEST_ROOT="$run_root"
  export TMPDIR="$run_root/tmp"
  export KEYKEY_USER_DIR="$run_root/user"
  export KEYKEY_DATA_DIR="$run_root/data"
  export KEYKEY_UPDATE_STAGING_ROOT="$run_root/staging"
  export TZ=UTC
  export LC_ALL=en_US.UTF-8
  export LANG=en_US.UTF-8
  unset KEYKEYWIN_USER_DIR KEYKEYWIN_DATA_DIR || true
  local key
  while IFS= read -r key; do
    case "$key" in
      KEYKEY_TEST_ROOT|KEYKEY_USER_DIR|KEYKEY_DATA_DIR|KEYKEY_UPDATE_STAGING_ROOT|KEYKEY_KEEP_TEST_TMP|KEYKEY_TIMEOUT_*|KEYKEY_TEST_TIMEOUT_SECONDS|KEYKEY_BUILD_TIMEOUT_SECONDS) ;;
      *) unset "$key" ;;
    esac
  done < <(compgen -e | grep '^KEYKEY' || true)

  # Test binaries compile the app UI without MacOS/IME/main.swift (top-level CLI entry).
  IME_TEST_SRCS=()
  for source_file in "${IME_SRCS[@]}"; do
    if [[ "$(basename "$source_file")" != "main.swift" ]]; then
      IME_TEST_SRCS+=("$source_file")
    fi
  done

  LEGACY_TEST_SRCS=(
    "$ROOT_DIR/MacOS/Tests/KeyKeyMacTests.swift"
    "$ROOT_DIR/MacOS/Tests/KeyKeyUpdaterTests.swift"
  )
  if [[ -f "$ROOT_DIR/MacOS/Tests/KeyKeyTestIsolation.swift" ]]; then
    LEGACY_TEST_SRCS+=("$ROOT_DIR/MacOS/Tests/KeyKeyTestIsolation.swift")
  fi

  python3 "$ROOT_DIR/Tools/run-with-timeout.py" --label swiftc-golden-tests --phase build \
    --tier swift-build -- \
    swiftc -O -sdk "$SDK_PATH" \
    -D KEYKEY_SCREENSHOT_GEN \
    -import-objc-header "$ROOT_DIR/include/keykey_engine_ffi.h" \
    "${SHARED_SRCS[@]}" \
    "${PREFS_SRCS[@]}" \
    "$BUILD_CONFIG_SWIFT" \
    "${IME_TEST_SRCS[@]}" \
    "${LEGACY_TEST_SRCS[@]}" \
    "$UNIV_DIR/libkeykey_engine.a" \
    -lsqlite3 -framework CoreFoundation -framework CoreText -framework AppKit -framework Carbon -framework InputMethodKit -framework SwiftUI -framework CryptoKit -framework Security \
    -o "$UNIV_DIR/KeyKeyMacTests"

  python3 "$ROOT_DIR/Tools/run-with-timeout.py" --label run-golden-tests --phase test \
    --tier swift-tests -- \
    "$UNIV_DIR/KeyKeyMacTests" "$APP_BUNDLE/Contents/Resources" "$APP_BUNDLE"

  # Standalone M2 suites each define their own @main entry point and are compiled
  # into dedicated binaries. When none exist this loop is a clean no-op.
  while IFS= read -r M2_SUITE_SRC; do
    [[ -n "$M2_SUITE_SRC" ]] || continue
    M2_SUITE_NAME="$(basename "$M2_SUITE_SRC" .swift)"
    M2_SUITE_SRCS=(
      "${SHARED_SRCS[@]}"
      "${PREFS_SRCS[@]}"
      "$BUILD_CONFIG_SWIFT"
      "${IME_TEST_SRCS[@]}"
    )
    if [[ -f "$ROOT_DIR/MacOS/Tests/KeyKeyTestIsolation.swift" ]]; then
      M2_SUITE_SRCS+=("$ROOT_DIR/MacOS/Tests/KeyKeyTestIsolation.swift")
    fi
    M2_SUITE_SRCS+=("$M2_SUITE_SRC")

    python3 "$ROOT_DIR/Tools/run-with-timeout.py" --label "swiftc-${M2_SUITE_NAME}" --phase build \
      --tier swift-build -- \
      swiftc -O -sdk "$SDK_PATH" \
      -D KEYKEY_SCREENSHOT_GEN \
      -file-prefix-map "$ROOT_DIR"=keykeymac \
      -import-objc-header "$ROOT_DIR/include/keykey_engine_ffi.h" \
      "${M2_SUITE_SRCS[@]}" \
      "$UNIV_DIR/libkeykey_engine.a" \
      -lsqlite3 -framework CoreFoundation -framework CoreText -framework AppKit -framework Carbon -framework InputMethodKit -framework SwiftUI -framework CryptoKit -framework Security \
      -o "$UNIV_DIR/$M2_SUITE_NAME"

    python3 "$ROOT_DIR/Tools/run-with-timeout.py" --label "run-${M2_SUITE_NAME}" --phase test \
      --tier swift-tests -- \
      "$UNIV_DIR/$M2_SUITE_NAME" "$APP_BUNDLE/Contents/Resources" "$APP_BUNDLE"
  done < <(find "$ROOT_DIR/MacOS/Tests" -maxdepth 1 -type f -name 'KeyKeyM2*Tests.swift' | LC_ALL=C sort)
}

( run_test_tiers "$TEST_RUN_ROOT" )
cleanup_build_test_root

if [[ "$INSTALL_USER" -eq 1 ]]; then
  echo "=== Installing KeyKey.app to ~/Library/Input Methods/KeyKey.app ==="
  killall KeyKeyPreferences 2>/dev/null || true
  killall KeyKey 2>/dev/null || true
  mkdir -p "$HOME/Library/Input Methods" "$HOME/Library/Caches"
  INSTALL_STAGE="$(mktemp -d "$HOME/Library/Caches/com.keithli.KeyKey.stage.XXXXXX")"
  INSTALL_STAGE_ACTIVE=1
  cleanup_install_stage() {
    local rc=$?
    trap - EXIT INT TERM
    if [[ "${INSTALL_STAGE_ACTIVE:-0}" == "1" && -n "${INSTALL_STAGE:-}" && -d "$INSTALL_STAGE" ]]; then
      rm -rf -- "$INSTALL_STAGE" 2>/dev/null || true
    fi
    INSTALL_STAGE_ACTIVE=0
    return "$rc"
  }
  trap cleanup_install_stage EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  if ! chmod 700 "$INSTALL_STAGE" || [[ "$(stat -f '%Lp' "$INSTALL_STAGE" 2>/dev/null || true)" != "700" ]]; then
    echo "[ERROR] Failed to create private 0700 install staging directory." >&2
    exit 1
  fi
  cp -R "$APP_BUNDLE" "$INSTALL_STAGE/KeyKey.app"
  EXPECTED_INSTALL_SIGNING_CLASS="adhoc"
  if [[ "$SIGNED_MODE" -eq 1 ]]; then
    EXPECTED_INSTALL_SIGNING_CLASS="developer-id"
  fi
  # The freshly built app's CLI deploys the staged copy via KeyKeyBundleDeployer
  # (validates staged bundle and target before the atomic swap); the staged copy is never executed.
  "$APP_BUNDLE/Contents/MacOS/KeyKey" \
    --deploy-bundle "$INSTALL_STAGE/KeyKey.app" "$HOME/Library/Input Methods/KeyKey.app" \
    --expect-signing "$EXPECTED_INSTALL_SIGNING_CLASS"
  if [[ ! -x "$HOME/Library/Input Methods/KeyKey.app/Contents/MacOS/KeyKey" ]]; then
    echo "[ERROR] Deployed KeyKey.app is missing its executable." >&2
    exit 1
  fi
  cleanup_install_stage
  USER_CACHE_DIR="$(/usr/bin/getconf DARWIN_USER_CACHE_DIR 2>/dev/null || true)"
  case "$USER_CACHE_DIR" in
    /var/folders/*|/private/var/folders/*)
      rm -f "$USER_CACHE_DIR"/com.apple.IntlDataCache.le* \
            "$USER_CACHE_DIR"/*/com.apple.IntlDataCache.le* 2>/dev/null || true
      ;;
  esac
  LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
  if [[ -x "$LSREGISTER" ]]; then
    "$LSREGISTER" -u "/Library/Input Methods/KeyKey.app" >/dev/null 2>&1 || true
    "$LSREGISTER" -f -R -trusted "$HOME/Library/Input Methods/KeyKey.app" || true
  fi
  "$HOME/Library/Input Methods/KeyKey.app/Contents/MacOS/KeyKey" --register-input-source || true
  /usr/bin/open -g "$HOME/Library/Input Methods/KeyKey.app" --args --select-on-launch || true
  sleep 0.5
  "$HOME/Library/Input Methods/KeyKey.app/Contents/MacOS/KeyKey" --select-running || true
  echo "Installed, registered, and launched $HOME/Library/Input Methods/KeyKey.app"
fi

# Failure-closed notarization helper for a single final artifact (implemented in
# Tools/release/notarize-and-staple.sh so its accept/reject/staple paths are fixture-tested).
notarize_and_staple() {
  local artifact="$1"
  local -a args=(--artifact "$artifact" --profile "$APPLE_NOTARY_PROFILE" --work-dir "$BUILD_DIR")
  if [[ -n "${APPLE_NOTARY_KEYCHAIN:-}" ]]; then
    args+=(--keychain "$APPLE_NOTARY_KEYCHAIN")
  fi
  bash "$ROOT_DIR/Tools/release/notarize-and-staple.sh" "${args[@]}"
}

if [[ "$MAKE_PACKAGES" -eq 1 ]]; then
  echo "=== [7/7] Packaging Production Distribution .pkg, Slim .dmg & SHA256SUMS.txt ==="
  # Remove stale artifacts from earlier/other versions before packaging so dist/
  # only ever contains the current release's pkg/dmg/sums/mode.
  rm -f "$DIST_DIR"/KeyKeyMac-*.pkg "$DIST_DIR"/KeyKeyMac-*.dmg \
    "$DIST_DIR"/SHA256SUMS.txt "$DIST_DIR"/SIGNING_MODE \
    "$DIST_DIR"/KeyKeyMac-UpdateAuth.json
  PKG_COMP="$BUILD_DIR/KeyKeyMac-component.pkg"
  PKG_UNSIGNED="$BUILD_DIR/KeyKeyMac-${VERSION}-unsigned.pkg"
  PKG_OUT="$DIST_DIR/KeyKeyMac-${VERSION}.pkg"
  DMG_OUT="$DIST_DIR/KeyKeyMac-${VERSION}-Universal.dmg"

  chmod 755 \
    "$ROOT_DIR/Packaging/macOS/scripts/preinstall" \
    "$ROOT_DIR/Packaging/macOS/scripts/postinstall" \
    "$ROOT_DIR/Packaging/macOS/Uninstall KeyKeyMac.command"

  export COPYFILE_DISABLE=1
  PKG_ROOT="$BUILD_DIR/pkg-root"
  PKG_SCRIPTS="$BUILD_DIR/pkg-scripts"
  rm -rf "$PKG_ROOT" "$PKG_SCRIPTS" "$PKG_COMP" "$PKG_UNSIGNED" "$PKG_OUT"
  mkdir -p "$PKG_ROOT" "$PKG_SCRIPTS"
  (cd "$STAGE_DIR" && COPYFILE_DISABLE=1 tar -czf "$PKG_ROOT/KeyKey.app.tgz" KeyKey.app)
  EXPECTED_SIGNING_CLASS_MARKER="$PKG_ROOT/expected-signing-class.txt"
  if [[ "$SIGNED_MODE" -eq 1 ]]; then
    EXPECTED_MARKER_CLASS="developer-id"
  else
    EXPECTED_MARKER_CLASS="adhoc"
  fi
  printf '%s\n' "$EXPECTED_MARKER_CLASS" > "$EXPECTED_SIGNING_CLASS_MARKER"
  chmod 0644 "$EXPECTED_SIGNING_CLASS_MARKER"
  cp -X "$ROOT_DIR/Packaging/macOS/scripts/preinstall" "$PKG_SCRIPTS/preinstall"
  cp -X "$ROOT_DIR/Packaging/macOS/scripts/postinstall" "$PKG_SCRIPTS/postinstall"
  chmod 755 "$PKG_SCRIPTS/preinstall" "$PKG_SCRIPTS/postinstall"
  xattr -c "$PKG_ROOT/KeyKey.app.tgz" "$EXPECTED_SIGNING_CLASS_MARKER" "$PKG_SCRIPTS/preinstall" "$PKG_SCRIPTS/postinstall" 2>/dev/null || true
  MARKER_MODE="$(stat -f '%Lp' "$EXPECTED_SIGNING_CLASS_MARKER" 2>/dev/null || true)"
  MARKER_CONTENT="$(tr -d ' \t\r\n' < "$EXPECTED_SIGNING_CLASS_MARKER" 2>/dev/null || true)"
  if [[ "$MARKER_MODE" != "644" ]]; then
    echo "[ERROR] expected-signing-class.txt must be mode 0644 (got '${MARKER_MODE}')." >&2
    exit 1
  fi
  if [[ "$MARKER_CONTENT" != "$EXPECTED_MARKER_CLASS" ]]; then
    echo "[ERROR] expected-signing-class.txt mismatch: SIGNED_MODE=${SIGNED_MODE} requires '${EXPECTED_MARKER_CLASS}' (got '${MARKER_CONTENT}')." >&2
    exit 1
  fi
  echo "[INFO] Packaged expected-signing-class marker: ${MARKER_CONTENT} (mode ${MARKER_MODE})"

  COPYFILE_DISABLE=1 pkgbuild \
    --root "$PKG_ROOT" \
    --scripts "$PKG_SCRIPTS" \
    --install-location "/Library/Application Support/KeyKeyMac" \
    --identifier "com.keithli.inputmethod.KeyKey.pkg" \
    --version "$VERSION" \
    "$PKG_COMP"

  PKG_RES="$BUILD_DIR/pkg-resources"
  rm -rf "$PKG_RES"
  mkdir -p "$PKG_RES"
  cp -R "$ROOT_DIR/Packaging/macOS/Resources/." "$PKG_RES/"
  # Generate richly formatted, Light/Dark-Mode-adaptive RTF License documents for Installer.app
  "$BUILD_DIR/LicenseGen" "$ROOT_DIR/LICENSE.txt" "$ROOT_DIR/THIRD_PARTY_NOTICES.md" "$PKG_RES"

  productbuild \
    --distribution "$ROOT_DIR/Packaging/macOS/Distribution.xml" \
    --resources "$PKG_RES" \
    --package-path "$BUILD_DIR" \
    "$PKG_UNSIGNED"

  if [[ "$SIGNED_MODE" -eq 1 ]]; then
    bash "$ROOT_DIR/Tools/release/sign-installer.sh" \
      --identity "$APPLE_DEV_ID_INSTALLER" \
      --input "$PKG_UNSIGNED" \
      --output "$PKG_OUT"
    rm -f "$PKG_UNSIGNED"
    notarize_and_staple "$PKG_OUT"
  else
    mv "$PKG_UNSIGNED" "$PKG_OUT"
  fi

  DMG_STAGE="$BUILD_DIR/dmg-stage"
  rm -rf "$DMG_STAGE" "$DMG_OUT"
  mkdir -p "$DMG_STAGE"
  cp "$PKG_OUT" "$DMG_STAGE/"
  cp "$ROOT_DIR/Packaging/macOS/Uninstall KeyKeyMac.command" "$DMG_STAGE/"
  chmod 755 "$DMG_STAGE/Uninstall KeyKeyMac.command"
  cp "$ROOT_DIR/README.md" "$ROOT_DIR/README.en.md" "$ROOT_DIR/LICENSE.txt" "$ROOT_DIR/THIRD_PARTY_NOTICES.md" "$DMG_STAGE/"

  for attempt in 1 2 3; do
    if hdiutil create -volname "KeyKeyMac ${VERSION}" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_OUT"; then
      break
    fi
    if [[ "$attempt" -eq 3 ]]; then
      exit 1
    fi
    sleep 2
  done

  if [[ "$SIGNED_MODE" -eq 1 ]]; then
    codesign --force --timestamp --sign "$APPLE_DEV_ID_APP" "$DMG_OUT"
    notarize_and_staple "$DMG_OUT"
  fi

  (cd "$DIST_DIR" && shasum -a 256 "KeyKeyMac-${VERSION}.pkg" "KeyKeyMac-${VERSION}-Universal.dmg" > SHA256SUMS.txt)
  # Keep build/pkg-root (including expected-signing-class.txt) for post-build inspection.
  rm -rf "$PKG_SCRIPTS" "$PKG_RES" "$DMG_STAGE"
  ls -lh "$PKG_OUT" "$DMG_OUT"
  cat "$DIST_DIR/SHA256SUMS.txt"

  if [[ "$SIGNED_MODE" -eq 1 ]]; then
    bash "$ROOT_DIR/Tools/release/verify-signed-artifacts.sh" --mode signed \
      --pkg "$PKG_OUT" --dmg "$DMG_OUT" --app-bundle "$APP_BUNDLE" --prefs-bundle "$PREFS_BUNDLE" \
      --expected-signing-class-file "$EXPECTED_SIGNING_CLASS_MARKER"
    printf 'signed-notarized\n' > "$DIST_DIR/SIGNING_MODE"
    echo "[SIGNED] Signed/notarized artifacts verified (pkg + dmg)."
  else
    bash "$ROOT_DIR/Tools/release/verify-signed-artifacts.sh" --mode unsigned --pkg "$PKG_OUT" --dmg "$DMG_OUT" \
      --expected-signing-class-file "$EXPECTED_SIGNING_CLASS_MARKER"
    printf 'unsigned-unnotarized\n' > "$DIST_DIR/SIGNING_MODE"
    echo "[UNSIGNED] Unsigned/unnotarized artifacts packaged (ad-hoc signed; checksums: $DIST_DIR/SHA256SUMS.txt)."
  fi
  python3 "$ROOT_DIR/Tools/audit-privacy-license.py" --artifacts-only \
    --repo-root "$ROOT_DIR" --stage-dir "$STAGE_DIR" --dist-dir "$DIST_DIR"
fi

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "$LSREGISTER" ]]; then
  "$LSREGISTER" -u "$PREFS_BUNDLE" >/dev/null 2>&1 || true
  "$LSREGISTER" -u "$APP_BUNDLE" >/dev/null 2>&1 || true
  if [[ "$INSTALL_USER" -eq 1 ]] && [[ -d "$HOME/Library/Input Methods/KeyKey.app" ]]; then
    "$LSREGISTER" -f -R -trusted "$HOME/Library/Input Methods/KeyKey.app" >/dev/null 2>&1 || true
  fi
fi

echo "=== KeyKeyMac Universal Build & Verification COMPLETE ==="
