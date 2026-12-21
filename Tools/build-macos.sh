#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CARGO_BIN="${CARGO_BIN:-$HOME/.cargo/bin/cargo}"
VERSION="1.0.21"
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
"$CARGO_BIN" test --manifest-path "$ROOT_DIR/EngineRust/Cargo.toml"

echo "=== [2/7] Building Universal Rust libkeykey_engine.a & KeyKeyDbCooker (arm64 + x86_64) ==="
"$CARGO_BIN" build --manifest-path "$ROOT_DIR/EngineRust/Cargo.toml" --release --target aarch64-apple-darwin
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
SHARED_SRCS=(
  "$ROOT_DIR/MacOS/Shared/KeyKeyWireDecoder.swift"
  "$ROOT_DIR/MacOS/Shared/PlistStore.swift"
  "$ROOT_DIR/MacOS/Shared/CinHelper.swift"
  "$ROOT_DIR/MacOS/Shared/Localization.swift"
  "$ROOT_DIR/MacOS/Shared/MacKeyTranslator.swift"
  "$ROOT_DIR/MacOS/Shared/KeyKeyEngineWrapper.swift"
  "$ROOT_DIR/MacOS/Shared/KeyKeyTheme.swift"
  "$ROOT_DIR/MacOS/Shared/KeyKeyIconRenderer.swift"
)
IME_SRCS=(
  "$ROOT_DIR/MacOS/IME/ToolTipAndToastPanel.swift"
  "$ROOT_DIR/MacOS/IME/CandidatePanel.swift"
  "$ROOT_DIR/MacOS/IME/FloatingInputBufferPanel.swift"
  "$ROOT_DIR/MacOS/IME/FloatingBarPanel.swift"
  "$ROOT_DIR/MacOS/IME/SymbolPanel.swift"
  "$ROOT_DIR/MacOS/IME/PunctuationKeyboardPanel.swift"
  "$ROOT_DIR/MacOS/IME/KeyKeyInputController.swift"
  "$ROOT_DIR/MacOS/IME/AppDelegate.swift"
  "$ROOT_DIR/MacOS/IME/main.swift"
)
PREFS_SRCS=(
  "$ROOT_DIR/MacOS/Preferences/UpdateChecker.swift"
  "$ROOT_DIR/MacOS/Preferences/PreferencesStore.swift"
  "$ROOT_DIR/MacOS/Preferences/PreferencesTabsCore.swift"
  "$ROOT_DIR/MacOS/Preferences/PreferencesTabsExtra.swift"
  "$ROOT_DIR/MacOS/Preferences/PreferencesMain.swift"
)

echo "=== [3/7] Generating KeyKey.icns, KeyKeyMenuTemplate.{pdf,tiff} & docs/assets/keykey-logo.png ==="
swiftc -O -sdk "$SDK_PATH" \
  "$ROOT_DIR/MacOS/Shared/KeyKeyIconRenderer.swift" \
  "$ROOT_DIR/Tools/IconGen.swift" \
  -framework AppKit -framework CoreGraphics -framework CoreText \
  -o "$BUILD_DIR/IconGen"

ICONSET_DIR="$BUILD_DIR/KeyKey.iconset"
rm -rf "$ICONSET_DIR"
"$BUILD_DIR/IconGen" "$ICONSET_DIR" "$BUILD_DIR/KeyKeyMenuTemplate.pdf" "$ROOT_DIR/docs/assets/keykey-logo.png"
iconutil -c icns "$ICONSET_DIR" -o "$BUILD_DIR/KeyKey.icns"

swiftc -O -sdk "$SDK_PATH" \
  "$ROOT_DIR/Tools/LicenseGen.swift" \
  -framework Foundation -framework AppKit \
  -o "$BUILD_DIR/LicenseGen"

echo "=== [4/7] Compiling Universal KeyKey (IME) & KeyKeyPreferences (arm64 + x86_64) ==="
for ARCH in arm64 x86_64; do
  swiftc -O -target "${ARCH}-apple-macos${MIN_MACOS}" -sdk "$SDK_PATH" \
    -file-prefix-map "$ROOT_DIR"=keykeymac \
    -import-objc-header "$ROOT_DIR/include/keykey_engine_ffi.h" \
    "${SHARED_SRCS[@]}" "${IME_SRCS[@]}" \
    "$UNIV_DIR/libkeykey_engine.a" \
    -lsqlite3 -framework CoreFoundation -framework CoreText -framework Carbon -framework InputMethodKit -framework AppKit \
    -o "$BUILD_DIR/KeyKey-${ARCH}"

  swiftc -O -target "${ARCH}-apple-macos${MIN_MACOS}" -sdk "$SDK_PATH" \
    -file-prefix-map "$ROOT_DIR"=keykeymac \
    -import-objc-header "$ROOT_DIR/include/keykey_engine_ffi.h" \
    "${SHARED_SRCS[@]}" "${PREFS_SRCS[@]}" \
    "$UNIV_DIR/libkeykey_engine.a" \
    -lsqlite3 -framework CoreFoundation -framework CoreText -framework AppKit -framework SwiftUI -framework CryptoKit \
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

# Inside-out code signing (never --deep): supports Developer ID Hardened Runtime or ad-hoc fallback
if [[ -n "${APPLE_DEV_ID_APP:-}" ]]; then
  echo "Signing bundles with Developer ID Application: $APPLE_DEV_ID_APP (Hardened Runtime)"
  codesign --force --options runtime --timestamp --sign "$APPLE_DEV_ID_APP" "$PREFS_BUNDLE"
  codesign --force --options runtime --timestamp --sign "$APPLE_DEV_ID_APP" "$APP_BUNDLE"
else
  echo "Signing bundles ad-hoc (set APPLE_DEV_ID_APP / APPLE_DEV_ID_INSTALLER / APPLE_NOTARY_PROFILE for notarized distribution)"
  codesign --force --sign - "$PREFS_BUNDLE"
  codesign --force --sign - "$APP_BUNDLE"
fi
codesign --verify --deep --strict "$APP_BUNDLE"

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

swiftc -O -sdk "$SDK_PATH" \
  -D KEYKEY_SCREENSHOT_GEN \
  -import-objc-header "$ROOT_DIR/include/keykey_engine_ffi.h" \
  "${SHARED_SRCS[@]}" \
  "${PREFS_SRCS[@]}" \
  "$ROOT_DIR/MacOS/IME/ToolTipAndToastPanel.swift" \
  "$ROOT_DIR/MacOS/IME/CandidatePanel.swift" \
  "$ROOT_DIR/MacOS/IME/FloatingInputBufferPanel.swift" \
  "$ROOT_DIR/MacOS/IME/FloatingBarPanel.swift" \
  "$ROOT_DIR/MacOS/IME/SymbolPanel.swift" \
  "$ROOT_DIR/MacOS/IME/PunctuationKeyboardPanel.swift" \
  "$ROOT_DIR/MacOS/IME/KeyKeyInputController.swift" \
  "$ROOT_DIR/MacOS/IME/AppDelegate.swift" \
  "$ROOT_DIR/MacOS/Tests/KeyKeyMacTests.swift" \
  "$UNIV_DIR/libkeykey_engine.a" \
  -lsqlite3 -framework CoreFoundation -framework CoreText -framework AppKit -framework Carbon -framework InputMethodKit -framework SwiftUI -framework CryptoKit \
  -o "$UNIV_DIR/KeyKeyMacTests"

"$UNIV_DIR/KeyKeyMacTests" "$APP_BUNDLE/Contents/Resources" "$APP_BUNDLE"

if [[ "$INSTALL_USER" -eq 1 ]]; then
  echo "=== Installing KeyKey.app to ~/Library/Input Methods/KeyKey.app ==="
  killall KeyKeyPreferences 2>/dev/null || true
  killall KeyKey 2>/dev/null || true
  mkdir -p "$HOME/Library/Input Methods" "$HOME/Library/Caches"
  INSTALL_STAGE="$(mktemp -d "$HOME/Library/Caches/com.keithli.KeyKey.stage.XXXXXX")"
  cp -R "$APP_BUNDLE" "$INSTALL_STAGE/KeyKey.app"
  "$APP_BUNDLE/Contents/MacOS/KeyKey" --deploy-bundle "$INSTALL_STAGE/KeyKey.app" "$HOME/Library/Input Methods/KeyKey.app"
  rm -rf "$INSTALL_STAGE"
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

if [[ "$MAKE_PACKAGES" -eq 1 ]]; then
  echo "=== [7/7] Packaging Production Distribution .pkg, Slim .dmg & SHA256SUMS.txt ==="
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
  cp -X "$ROOT_DIR/Packaging/macOS/scripts/preinstall" "$PKG_SCRIPTS/preinstall"
  cp -X "$ROOT_DIR/Packaging/macOS/scripts/postinstall" "$PKG_SCRIPTS/postinstall"
  chmod 755 "$PKG_SCRIPTS/preinstall" "$PKG_SCRIPTS/postinstall"
  xattr -c "$PKG_ROOT/KeyKey.app.tgz" "$PKG_SCRIPTS/preinstall" "$PKG_SCRIPTS/postinstall" 2>/dev/null || true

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

  if [[ -n "${APPLE_DEV_ID_INSTALLER:-}" ]]; then
    echo "Signing installer package with Developer ID Installer: $APPLE_DEV_ID_INSTALLER"
    productsign --timestamp --sign "$APPLE_DEV_ID_INSTALLER" "$PKG_UNSIGNED" "$PKG_OUT"
    rm -f "$PKG_UNSIGNED"
    if [[ -n "${APPLE_NOTARY_PROFILE:-}" ]]; then
      echo "Submitting $PKG_OUT for Apple Notarization (profile: $APPLE_NOTARY_PROFILE)..."
      xcrun notarytool submit "$PKG_OUT" --keychain-profile "$APPLE_NOTARY_PROFILE" --wait
      xcrun stapler staple "$PKG_OUT"
    fi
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

  if [[ -n "${APPLE_DEV_ID_APP:-}" ]]; then
    codesign --force --timestamp --sign "$APPLE_DEV_ID_APP" "$DMG_OUT"
    if [[ -n "${APPLE_NOTARY_PROFILE:-}" ]]; then
      xcrun notarytool submit "$DMG_OUT" --keychain-profile "$APPLE_NOTARY_PROFILE" --wait
      xcrun stapler staple "$DMG_OUT"
    fi
  fi

  (cd "$DIST_DIR" && shasum -a 256 "KeyKeyMac-${VERSION}.pkg" "KeyKeyMac-${VERSION}-Universal.dmg" > SHA256SUMS.txt)
  rm -rf "$PKG_ROOT" "$PKG_SCRIPTS" "$PKG_RES" "$DMG_STAGE"
  ls -lh "$PKG_OUT" "$DMG_OUT"
  cat "$DIST_DIR/SHA256SUMS.txt"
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
