#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CARGO_BIN="${CARGO_BIN:-$HOME/.cargo/bin/cargo}"
VERSION="1.0.16"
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

echo "=== [3/7] Generating KeyKey.icns & KeyKeyMenuTemplate.pdf ==="
swiftc -O -sdk "$SDK_PATH" \
  "$ROOT_DIR/MacOS/Shared/KeyKeyIconRenderer.swift" \
  "$ROOT_DIR/Tools/IconGen.swift" \
  -framework AppKit -framework CoreGraphics \
  -o "$BUILD_DIR/IconGen"

ICONSET_DIR="$BUILD_DIR/KeyKey.iconset"
rm -rf "$ICONSET_DIR"
"$BUILD_DIR/IconGen" "$ICONSET_DIR" "$BUILD_DIR/KeyKeyMenuTemplate.pdf"
iconutil -c icns "$ICONSET_DIR" -o "$BUILD_DIR/KeyKey.icns"

echo "=== [4/7] Compiling Universal KeyKey (IME) & KeyKeyPreferences (arm64 + x86_64) ==="
for ARCH in arm64 x86_64; do
  swiftc -O -target "${ARCH}-apple-macos${MIN_MACOS}" -sdk "$SDK_PATH" \
    -import-objc-header "$ROOT_DIR/include/keykey_engine_ffi.h" \
    "${SHARED_SRCS[@]}" "${IME_SRCS[@]}" \
    "$UNIV_DIR/libkeykey_engine.a" \
    -lsqlite3 -framework CoreFoundation -framework Carbon -framework InputMethodKit -framework AppKit \
    -o "$BUILD_DIR/KeyKey-${ARCH}"

  swiftc -O -target "${ARCH}-apple-macos${MIN_MACOS}" -sdk "$SDK_PATH" \
    -import-objc-header "$ROOT_DIR/include/keykey_engine_ffi.h" \
    "${SHARED_SRCS[@]}" "${PREFS_SRCS[@]}" \
    "$UNIV_DIR/libkeykey_engine.a" \
    -lsqlite3 -framework CoreFoundation -framework AppKit -framework SwiftUI -framework CryptoKit \
    -o "$BUILD_DIR/KeyKeyPreferences-${ARCH}"
done

lipo -create "$BUILD_DIR/KeyKey-arm64" "$BUILD_DIR/KeyKey-x86_64" -output "$UNIV_DIR/KeyKey"
lipo -create "$BUILD_DIR/KeyKeyPreferences-arm64" "$BUILD_DIR/KeyKeyPreferences-x86_64" -output "$UNIV_DIR/KeyKeyPreferences"

echo "=== [5/7] Assembling KeyKey.app & Embedded KeyKeyPreferences.app Bundles ==="
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" \
         "$APP_BUNDLE/Contents/Resources/Databases" \
         "$APP_BUNDLE/Contents/Resources/DataTables" \
         "$APP_BUNDLE/Contents/Resources/en.lproj" \
         "$APP_BUNDLE/Contents/Resources/zh-Hant.lproj" \
         "$APP_BUNDLE/Contents/Resources/zh-Hans.lproj" \
         "$PREFS_BUNDLE/Contents/MacOS" \
         "$PREFS_BUNDLE/Contents/Resources"

cp "$UNIV_DIR/KeyKey" "$APP_BUNDLE/Contents/MacOS/KeyKey"
cp "$ROOT_DIR/MacOS/IME/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$ROOT_DIR/MacOS/IME/Resources/en.lproj/InfoPlist.strings" "$APP_BUNDLE/Contents/Resources/en.lproj/"
cp "$ROOT_DIR/MacOS/IME/Resources/zh-Hant.lproj/InfoPlist.strings" "$APP_BUNDLE/Contents/Resources/zh-Hant.lproj/"
cp "$ROOT_DIR/MacOS/IME/Resources/zh-Hans.lproj/InfoPlist.strings" "$APP_BUNDLE/Contents/Resources/zh-Hans.lproj/"
cp "$BUILD_DIR/KeyKey.icns" "$APP_BUNDLE/Contents/Resources/KeyKey.icns"
cp "$BUILD_DIR/KeyKeyMenuTemplate.pdf" "$APP_BUNDLE/Contents/Resources/KeyKeyMenuTemplate.pdf"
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

plutil -lint "$APP_BUNDLE/Contents/Info.plist"
plutil -lint "$PREFS_BUNDLE/Contents/Info.plist"

codesign --force --deep --sign - "$PREFS_BUNDLE"
codesign --force --deep --sign - "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"

echo "=== [6/7] Offline IME Firewall Audit & Golden KeyKeyMacTests ==="
if nm -u "$APP_BUNDLE/Contents/MacOS/KeyKey" | grep -iE 'URLSession|CFNetwork' >/dev/null; then
  echo "[ERROR] Offline IME firewall violation: networking symbol found in KeyKey IME binary!" >&2
  exit 1
fi
echo "[PASS] Offline IME firewall verified: 0 URLSession/CFNetwork symbols in KeyKey.app"

swiftc -O -sdk "$SDK_PATH" \
  -import-objc-header "$ROOT_DIR/include/keykey_engine_ffi.h" \
  "${SHARED_SRCS[@]}" \
  "$ROOT_DIR/MacOS/IME/ToolTipAndToastPanel.swift" \
  "$ROOT_DIR/MacOS/Tests/KeyKeyMacTests.swift" \
  "$UNIV_DIR/libkeykey_engine.a" \
  -lsqlite3 -framework CoreFoundation -framework AppKit \
  -o "$UNIV_DIR/KeyKeyMacTests"

"$UNIV_DIR/KeyKeyMacTests" "$APP_BUNDLE/Contents/Resources"

if [[ "$INSTALL_USER" -eq 1 ]]; then
  echo "=== Installing KeyKey.app to ~/Library/Input Methods/KeyKey.app ==="
  mkdir -p "$HOME/Library/Input Methods"
  rm -rf "$HOME/Library/Input Methods/KeyKey.app"
  cp -R "$APP_BUNDLE" "$HOME/Library/Input Methods/KeyKey.app"
  killall KeyKey 2>/dev/null || true
  echo "Installed to $HOME/Library/Input Methods/KeyKey.app"
fi

if [[ "$MAKE_PACKAGES" -eq 1 ]]; then
  echo "=== [7/7] Packaging Universal .pkg, .dmg & SHA256SUMS.txt ==="
  PKG_OUT="$DIST_DIR/KeyKeyMac-${VERSION}.pkg"
  DMG_OUT="$DIST_DIR/KeyKeyMac-${VERSION}-Universal.dmg"
  pkgbuild \
    --component "$APP_BUNDLE" \
    --install-location "/Library/Input Methods" \
    --identifier "com.keithli.inputmethod.KeyKey.pkg" \
    --version "$VERSION" \
    "$PKG_OUT"

  DMG_STAGE="$BUILD_DIR/dmg-stage"
  rm -rf "$DMG_STAGE" "$DMG_OUT"
  mkdir -p "$DMG_STAGE"
  cp -R "$APP_BUNDLE" "$DMG_STAGE/KeyKey.app"
  cp "$PKG_OUT" "$DMG_STAGE/"
  cp "$ROOT_DIR/LICENSE.txt" "$ROOT_DIR/THIRD_PARTY_NOTICES.md" "$DMG_STAGE/"
  for attempt in 1 2 3; do
    if hdiutil create -volname "KeyKeyMac ${VERSION}" -srcfolder "$DMG_STAGE" -ov -format UDZO "$DMG_OUT"; then
      break
    fi
    if [[ "$attempt" -eq 3 ]]; then
      exit 1
    fi
    sleep 2
  done

  (cd "$DIST_DIR" && shasum -a 256 "KeyKeyMac-${VERSION}.pkg" "KeyKeyMac-${VERSION}-Universal.dmg" > SHA256SUMS.txt)
  cat "$DIST_DIR/SHA256SUMS.txt"
fi

echo "=== KeyKeyMac Universal Build & Verification COMPLETE ==="
