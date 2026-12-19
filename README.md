# KeyKeyMac (`v1.0.16`) — Native macOS Universal Port of KeyKeyWin

**KeyKeyMac** is the native macOS (`arm64` Apple Silicon + `x86_64` Intel Universal Binary) port of **KeyKeyWin `v1.0.16`** (MIT License, created by Keith Li), pairing the zero-dependency pure-Rust linguistic engine (`EngineRust`, zero-copy POSIX `mmap` `KeyKeyLexicon.klm`, inbox `libsqlite3.dylib`) with native macOS `InputMethodKit` (`IMKServer` / `IMKInputController`), non-activating AppKit panels, and a standalone 9-tab SwiftUI/AppKit Preferences application.

---

## Highlights & Product Parity

- **11 Built-In Input Methods (Day-1 Zero-Copy `mmap` Lexicon):**
  - **Smart Cantonese (`智慧粵語`, Default Primary IM):** Gboard / Rime-Cantonese 4-tier DAG with **NewYale (`新耶魯`)** default scheme unifying Yale, Sidney Lau, traditional HK spellings, EduHK, Guangdong, and Jyutping (with **LSHK Jyutping always last**).
  - **RelaxHK (`鬆馳粵拼`) & NewYale (`.cin`)**: Bundled verbatim (`DataTables/Relaxhk.cin` untouched with all `11,671` entries; `DataTables/NewYale.cin` exact-key homophones preserved up to `4096`).
  - **Cangjie 5 (HK) / Quick 5 (HK) / Cangjie 3 / Quick 3**: Authentic Yahoo! KeyKey `1.1.2528` behavior, `<head>*<tail>` wildcards, and per-IM `UseOverrideTable` Chinese punctuation width parity (`~ -> ～`, full-width / mixed-width / half-width).
  - **5-Stroke (`五筆畫`, `Generic-stroke5-cin`)**: Simultaneous triple letter keymaps (`hspnz`, `wsadz`, Apple/HK `jklui` + `o` wildcard) plus opt-in **G6 One-Handed Numpad Mode** (`78945`, `6` wildcard, `.` delete/unlock, `0` lock, `+`/`-` page) above the fold in **Preferences → Generic → 5-Stroke**.
  - **Smart Phonetic (`智慧注音`) & Traditional Phonetic (`傳統注音`)**: All 5 layouts (`Standard`, `ETen`, `Hsu`, `ETen26`, `HanyuPinyin`), `Shift + ,` full-width punctuation contract, and `BopomofoCorrection`.
  - **Custom OpenVanilla `.cin` Tables**: Drag-and-drop or import in **Preferences → Generic** (UTF-8, UTF-16LE/BE, Big5/CP950).
- **Non-Intrusive First-Time Shortcuts:** Bare `Shift` tap toggle, Simplified toggle, Repeat Last Commit, and OneKey trigger are disabled by default so IDE shortcuts (e.g. PyCharm / IntelliJ Double-Shift) are never hijacked.
- **10-Second Reverse-Lookup (`反查`) Tooltip:** Strictly decoupled from brief `750 ms` mode-switch toasts; dismissed immediately on click, next non-modifier keystroke, or popup toggle.
- **Strict Offline IME Privacy Boundary:** `KeyKey.app` (`InputMethodKit` server) links zero networking libraries and makes zero network calls. Manual update checks with mandatory `SHA256SUMS.txt` verification run strictly on user click inside the separate `KeyKeyPreferences.app`.
- **100% Settings & User Phrase Compatibility:** Reads and writes the same Apple XML `com.keykeywin.KeyKey*.plist` files and SQLite WAL `OVIMMandarinPackage/SmartMandarinUserData.db` under `~/Library/Application Support/KeyKey/`, enabling seamless Windows ↔ macOS migration.

---

## Installing & Enabling on macOS

### Option A: Per-User Install (Already Staged by `--install-user`)
1. Copy `build/stage/KeyKey.app` to `~/Library/Input Methods/KeyKey.app` (or install `dist/KeyKeyMac-1.0.16.pkg` for all users in `/Library/Input Methods/KeyKey.app`).
2. Open **System Settings → Keyboard → Text Input → Input Sources → Edit… → `+`**.
3. Under **Chinese, Traditional**, select **KeyKey** (`奇摩輸入法 KeyKey`) and click **Add**.
4. Switch input sources with `⌃Space` or `🌐` (Globe key). Open **Preferences…** from the menu bar Input Source menu or the Floating Status Bar gear (`⚙`).

### Reloading After Rebuilding
```bash
./Tools/build-macos.sh --install-user --package
```
(`--install-user` automatically runs `killall KeyKey` so macOS restarts the updated `InputMethodKit` server on next activation.)

---

## Building from Source & Running Tests

Requirements: macOS 13+ with Xcode Command Line Tools (`xcode-select --install`) and Rust (`aarch64-apple-darwin` + `x86_64-apple-darwin` targets).

```bash
# Full Universal build + Rust unit tests + Golden KeyKeyMacTests + .pkg/.dmg packaging
./Tools/build-macos.sh --package

# Run only Rust unit tests (72+ linguistic, DAG, KLM mmap, SQLite WAL, & CoreFoundation tests)
cargo test --manifest-path EngineRust/Cargo.toml

# Run only the native macOS golden behavioral suite against KeyKeyLexicon.klm
./build/universal/KeyKeyMacTests ./build/stage/KeyKey.app/Contents/Resources
```

---

## License & Third-Party Attributions

Released under the **MIT License** ([LICENSE.txt](LICENSE.txt)). Mandatory third-party corpus and lexicon attributions (OpenVanilla, McBopomofo, OpenFormosa, YuetYam, Rime Cantonese, OpenCC, and NewYale) are preserved verbatim in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and accessible from **Preferences → About → View Notices…**.
