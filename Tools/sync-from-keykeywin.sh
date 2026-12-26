#!/usr/bin/env bash
set -euo pipefail

# One-way downstream sync from upstream keithligh/KeyKeyWin into KeyKeyMac.
# Fetches KeyKeyWin branches and tags into an isolated remote ref namespace
# (refs/remotes/<remote>/tags/*) so KeyKeyMac's own refs/tags/* never collide.

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
REMOTE_NAME="${KEYKEYWIN_REMOTE_NAME:-keykeywin}"
REMOTE_URL="${KEYKEYWIN_REMOTE_URL:-https://github.com/keithligh/KeyKeyWin.git}"

DRY_RUN=0
RECOOK=0
NO_VERSION_BUMP=0
FORCE=0
TARGET_REF=""

usage() {
  cat <<'EOF'
Usage: ./Tools/sync-from-keykeywin.sh [options] [<ref>]

Pulls shared engine and table layers (EngineRust/, DataTables/, Tools/BuildDatabase.py)
from upstream keithligh/KeyKeyWin while preserving KeyKeyMac's macOS FFI and #[cfg] guards.

Options:
  --dry-run          Fetch upstream and show docs/CROSS_PLATFORM_SYNC.md + git delta without editing files
  --recook           Rebuild KeyKeyDbCooker and regenerate Databases/KeyKeyLexicon.klm
  --no-version-bump  Skip bumping macOS Info.plist / packaging / README versions if Cargo.toml version changed
  --force            Allow running on a dirty git working tree
  -h, --help         Show this help message

Arguments:
  <ref>              Upstream KeyKeyWin tag, branch, or commit SHA (e.g. v1.0.17, 1.0.17, main).
                     Defaults to the highest v* tag on keykeywin (or keykeywin/main).
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --recook) RECOOK=1; shift ;;
    --no-version-bump) NO_VERSION_BUMP=1; shift ;;
    --force) FORCE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    -*)
      echo "[ERROR] Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      if [[ -n "$TARGET_REF" ]]; then
        echo "[ERROR] Unexpected extra argument: $1" >&2
        usage >&2
        exit 2
      fi
      TARGET_REF="$1"
      shift
      ;;
  esac
done

cd "$ROOT_DIR"

if [[ "$DRY_RUN" -eq 0 && "$FORCE" -eq 0 ]]; then
  if [[ -n "$(git status --porcelain)" ]]; then
    echo "[ERROR] Working tree has uncommitted changes. Commit/stash first or pass --force." >&2
    exit 1
  fi
fi

# Configure isolated upstream remote for KeyKeyWin without touching tracked repo config.
EXISTING_URL="$(git remote get-url "$REMOTE_NAME" 2>/dev/null || true)"
if [[ -z "$EXISTING_URL" ]]; then
  git remote add "$REMOTE_NAME" "$REMOTE_URL"
elif [[ "$EXISTING_URL" != "$REMOTE_URL" ]]; then
  git remote set-url "$REMOTE_NAME" "$REMOTE_URL"
fi
# Persist --no-tags so future `git fetch --all` or IDE auto-fetches never import
# KeyKeyWin tags into KeyKeyMac's refs/tags/* namespace.
git config "remote.${REMOTE_NAME}.tagOpt" --no-tags

echo "=== Fetching upstream $REMOTE_NAME ($REMOTE_URL) ==="
git fetch --no-tags --prune "$REMOTE_NAME" \
  "+refs/heads/*:refs/remotes/${REMOTE_NAME}/*" \
  "+refs/tags/*:refs/remotes/${REMOTE_NAME}/tags/*"

resolve_upstream_commit() {
  local ref="$1"
  local candidate
  for candidate in \
    "refs/remotes/${REMOTE_NAME}/tags/${ref}" \
    "refs/remotes/${REMOTE_NAME}/tags/v${ref}" \
    "refs/remotes/${REMOTE_NAME}/${ref}" \
    "$ref"; do
    if git rev-parse --verify --quiet "${candidate}^{commit}" >/dev/null 2>&1; then
      git rev-parse "${candidate}^{commit}"
      return 0
    fi
  done
  return 1
}

if [[ -z "$TARGET_REF" ]]; then
  LATEST_TAG_REF="$(git for-each-ref --sort=-v:refname --format='%(refname:short)' "refs/remotes/${REMOTE_NAME}/tags/v*" | head -n 1 || true)"
  if [[ -n "$LATEST_TAG_REF" ]]; then
    TARGET_REF="${LATEST_TAG_REF##*/}"
  else
    TARGET_REF="main"
  fi
fi

TARGET_COMMIT="$(resolve_upstream_commit "$TARGET_REF" || true)"
if [[ -z "$TARGET_COMMIT" ]]; then
  echo "[ERROR] Could not resolve upstream KeyKeyWin ref '$TARGET_REF'." >&2
  exit 1
fi

OLD_VERSION="$(sed -n 's/^VERSION="\([^"]*\)".*/\1/p' "$ROOT_DIR/Tools/build-macos.sh" | head -n 1)"
BASE_COMMIT="$(resolve_upstream_commit "v${OLD_VERSION}" || true)"

echo "Resolved upstream ref '$TARGET_REF' -> ${TARGET_COMMIT:0:12} (local KeyKeyMac version: ${OLD_VERSION})"

echo ""
echo "=== Upstream docs/CROSS_PLATFORM_SYNC.md ==="
if git cat-file -e "${TARGET_COMMIT}:docs/CROSS_PLATFORM_SYNC.md" 2>/dev/null; then
  git show "${TARGET_COMMIT}:docs/CROSS_PLATFORM_SYNC.md" | sed -n '1,80p'
else
  echo "(docs/CROSS_PLATFORM_SYNC.md not present at $TARGET_REF; inspect git delta below.)"
fi

if [[ -n "$BASE_COMMIT" && "$BASE_COMMIT" != "$TARGET_COMMIT" ]]; then
  echo ""
  echo "=== Upstream KeyKeyWin Commits (v${OLD_VERSION}..${TARGET_REF}) ==="
  git log --oneline "${BASE_COMMIT}..${TARGET_COMMIT}"
  echo ""
  echo "=== Upstream KeyKeyWin Contract & UI Diff Stat ==="
  git diff --stat "${BASE_COMMIT}..${TARGET_COMMIT}" -- \
    EngineRust DataTables Tools/BuildDatabase.py THIRD_PARTY_NOTICES.md \
    WindowsModern/Core/KeyKeyRustFfi.h WindowsModern/Preferences || true
else
  echo ""
  echo "=== Upstream KeyKeyWin Delta ==="
  echo "Baseline v${OLD_VERSION} matches target ${TARGET_COMMIT:0:12}."
fi

if [[ "$DRY_RUN" -eq 1 ]]; then
  echo ""
  echo "[DRY-RUN] No files modified."
  exit 0
fi

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/keykeywin-sync.XXXXXX")"
cleanup() {
  rm -rf "$TMP_DIR" >/dev/null 2>&1 || true
}
trap cleanup EXIT

MACOS_FFI_PATH="$ROOT_DIR/EngineRust/src/macos_ffi.rs"
HAS_LOCAL_MACOS_FFI=0
if [[ -f "$MACOS_FFI_PATH" ]]; then
  cp "$MACOS_FFI_PATH" "$TMP_DIR/macos_ffi.rs"
  HAS_LOCAL_MACOS_FFI=1
fi

echo ""
echo "=== Syncing EngineRust/, DataTables/, and Tools/BuildDatabase.py ==="
# Record existing CRLF files before extraction so syncing LF blobs from KeyKeyWin
# does not introduce spurious line-ending churn or alter Relaxhk.cin's documented SHA-256.
CRLF_MANIFEST="$TMP_DIR/crlf-files.txt"
python3 - "$ROOT_DIR" "$CRLF_MANIFEST" <<'PY'
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
out = pathlib.Path(sys.argv[2])
crlf_paths = []
for rel_base in ("EngineRust", "DataTables", "Tools/BuildDatabase.py"):
    base = root / rel_base
    if base.is_file():
        if b"\r\n" in base.read_bytes():
            crlf_paths.append(rel_base)
    elif base.is_dir():
        for p in sorted(base.rglob("*")):
            if p.is_file() and "target" not in p.relative_to(root).parts:
                if b"\r\n" in p.read_bytes():
                    crlf_paths.append(str(p.relative_to(root)))
out.write_text("\n".join(crlf_paths), encoding="utf-8")
PY

# Stage extraction into $TMP_DIR before touching EngineRust/src so an archive error
# never leaves EngineRust/src/ deleted.
ARCHIVE_STAGE="$TMP_DIR/upstream"
mkdir -p "$ARCHIVE_STAGE"
git archive "${TARGET_COMMIT}" EngineRust DataTables Tools/BuildDatabase.py | tar -x -C "$ARCHIVE_STAGE"
rm -f "$ROOT_DIR"/EngineRust/src/*.rs "$ROOT_DIR"/EngineRust/src/bin/*.rs
cp -R "$ARCHIVE_STAGE/EngineRust/." "$ROOT_DIR/EngineRust/"
cp -R "$ARCHIVE_STAGE/DataTables/." "$ROOT_DIR/DataTables/"
cp "$ARCHIVE_STAGE/Tools/BuildDatabase.py" "$ROOT_DIR/Tools/BuildDatabase.py"

if [[ ! -f "$MACOS_FFI_PATH" && "$HAS_LOCAL_MACOS_FFI" -eq 1 ]]; then
  cp "$TMP_DIR/macos_ffi.rs" "$MACOS_FFI_PATH"
fi

# Idempotently preserve macOS #[cfg] compilation guards and existing file line endings (CRLF/LF).
python3 - "$ROOT_DIR" "$CRLF_MANIFEST" <<'PY'
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
crlf_manifest = pathlib.Path(sys.argv[2])
crlf_set = set(line for line in crlf_manifest.read_text(encoding="utf-8").splitlines() if line)

for rel in sorted(crlf_set):
    p = root / rel
    if p.is_file():
        raw = p.read_bytes()
        if b"\x00" not in raw and b"\r\n" not in raw and b"\n" in raw:
            p.write_bytes(raw.replace(b"\n", b"\r\n"))

# 1. EngineRust/src/lib.rs
lib_path = root / "EngineRust" / "src" / "lib.rs"
raw = lib_path.read_bytes().decode("utf-8")
eol = "\r\n" if "\r\n" in raw else "\n"
norm = raw.replace("\r\n", "\n")
updated = norm

if "#[cfg(windows)]\npub mod win_ffi;" not in updated:
    if "pub mod win_ffi;" not in updated:
        raise SystemExit("[ERROR] Expected 'pub mod win_ffi;' in EngineRust/src/lib.rs")
    updated = updated.replace("pub mod win_ffi;", "#[cfg(windows)]\npub mod win_ffi;", 1)

if "pub mod macos_ffi;" not in updated:
    updated = updated.replace(
        "#[cfg(windows)]\npub mod win_ffi;",
        "#[cfg(windows)]\npub mod win_ffi;\n#[cfg(target_os = \"macos\")]\npub mod macos_ffi;\n#[cfg(target_os = \"macos\")]\npub use macos_ffi as win_ffi;",
        1,
    )

if updated != norm:
    lib_path.write_bytes(updated.replace("\n", eol).encode("utf-8"))

# 2. EngineRust/src/klm.rs
klm_path = root / "EngineRust" / "src" / "klm.rs"
raw_klm = klm_path.read_bytes().decode("utf-8")
eol_klm = "\r\n" if "\r\n" in raw_klm else "\n"
norm_klm = raw_klm.replace("\r\n", "\n")

unguarded_block = """        // Concurrent write open MUST fail with ERROR_SHARING_VIOLATION (Win32 32) because
        // ReadOnlyMmap omits FILE_SHARE_WRITE (prevents in-place SIGBUS/UB mutation).
        let write_err = fs::OpenOptions::new()
            .write(true)
            .open(&klm_file)
            .expect_err("concurrent write open must be denied while mmap is active");
        assert_eq!(
            write_err.raw_os_error(),
            Some(32),
            "expected Win32 ERROR_SHARING_VIOLATION (32), got: {write_err}"
        );"""

guarded_block = """        // Concurrent write open MUST fail with ERROR_SHARING_VIOLATION (Win32 32) on Windows because
        // ReadOnlyMmap omits FILE_SHARE_WRITE (prevents in-place SIGBUS/UB mutation).
        // On POSIX/macOS, mmap(PROT_READ, MAP_SHARED) has no mandatory OS share-mode write lock.
        #[cfg(windows)]
        {
            let write_err = fs::OpenOptions::new()
                .write(true)
                .open(&klm_file)
                .expect_err("concurrent write open must be denied while mmap is active");
            assert_eq!(
                write_err.raw_os_error(),
                Some(32),
                "expected Win32 ERROR_SHARING_VIOLATION (32), got: {write_err}"
            );
        }"""

updated_klm = norm_klm
if "#[cfg(windows)]\n        {\n            let write_err = fs::OpenOptions::new()" not in updated_klm:
    if unguarded_block in updated_klm:
        updated_klm = updated_klm.replace(unguarded_block, guarded_block, 1)
    elif "ERROR_SHARING_VIOLATION" in updated_klm and "#[cfg(windows)]" not in updated_klm.split("ERROR_SHARING_VIOLATION", 1)[1][:300]:
        print("[WARN] EngineRust/src/klm.rs contains ERROR_SHARING_VIOLATION without recognized #[cfg(windows)] guard; inspect before building.", file=sys.stderr)

if updated_klm != norm_klm:
    klm_path.write_bytes(updated_klm.replace("\n", eol_klm).encode("utf-8"))

# 3. EngineRust/src/engine.rs
engine_path = root / "EngineRust" / "src" / "engine.rs"
raw_eng = engine_path.read_bytes().decode("utf-8")
eol_eng = "\r\n" if "\r\n" in raw_eng else "\n"
norm_eng = raw_eng.replace("\r\n", "\n")
updated_eng = norm_eng

old_font_guard = """        let sz = root.get_i32("CandidateListFontSize", 14);
        if (11..=28).contains(&sz) {
            app.candidate_font_size = sz;
        }"""
new_font_clamp = """        let sz = root.get_i32("CandidateListFontSize", 14);
        app.candidate_font_size = sz.clamp(11, 32);"""
if new_font_clamp not in updated_eng:
    if old_font_guard in updated_eng:
        updated_eng = updated_eng.replace(old_font_guard, new_font_clamp, 1)
    elif "CandidateListFontSize" in updated_eng and ".clamp(11, 32)" not in updated_eng:
        print("[WARN] EngineRust/src/engine.rs CandidateListFontSize block changed upstream without .clamp(11, 32); inspect before building.", file=sys.stderr)

old_kb_follow = '        app.keyboard_follow_cursor = root.get_bool("KeyboardFormShouldFollowCursor", true);'
new_kb_follow = """        app.keyboard_follow_cursor = if root.get_str("KeyboardFormShouldFollowCursor").is_some() {
            root.get_bool("KeyboardFormShouldFollowCursor", true)
        } else {
            root.get_bool("ShouldKeyboardFollowCursor", true)
        };"""
if "ShouldKeyboardFollowCursor" not in updated_eng:
    if old_kb_follow in updated_eng:
        updated_eng = updated_eng.replace(old_kb_follow, new_kb_follow, 1)
    elif "KeyboardFormShouldFollowCursor" in updated_eng:
        print("[WARN] EngineRust/src/engine.rs KeyboardFormShouldFollowCursor block changed upstream; inspect before building.", file=sys.stderr)

if updated_eng != norm_eng:
    engine_path.write_bytes(updated_eng.replace("\n", eol_eng).encode("utf-8"))

# 4. EngineRust/src/user_db.rs (Apple libsqlite3 default PERSIST_WAL=1 truncates sole-writer -wal to 0 bytes)
user_db_path = root / "EngineRust" / "src" / "user_db.rs"
raw_udb = user_db_path.read_bytes().decode("utf-8")
eol_udb = "\r\n" if "\r\n" in raw_udb else "\n"
norm_udb = raw_udb.replace("\r\n", "\n")
updated_udb = norm_udb
old_wal_check = "&& post_stamp.map_or(false, |s| !s.wal_exists)"
new_wal_check = "&& post_stamp.map_or(false, |s| !s.wal_exists || s.wal_len == 0)"
if new_wal_check not in updated_udb:
    if old_wal_check in updated_udb:
        updated_udb = updated_udb.replace(old_wal_check, new_wal_check, 1)
    elif "refresh_verified_storage_after_local_commit" in updated_udb:
        print("[WARN] EngineRust/src/user_db.rs refresh_verified_storage_after_local_commit changed upstream; inspect before building.", file=sys.stderr)

if updated_udb != norm_udb:
    user_db_path.write_bytes(updated_udb.replace("\n", eol_udb).encode("utf-8"))
PY

echo ""
echo "=== Checking extern \"C\" FFI Header Parity (EngineRust/src/ffi.rs vs include/keykey_engine_ffi.h) ==="
MISSING_FFI=()
FFI_TOTAL=0
while IFS= read -r fn_name; do
  [[ -n "$fn_name" ]] || continue
  FFI_TOTAL=$((FFI_TOTAL + 1))
  if ! grep -Fwq "$fn_name" "$ROOT_DIR/include/keykey_engine_ffi.h"; then
    MISSING_FFI+=("$fn_name")
  fi
done < <(grep -Eo 'extern "C" fn [A-Za-z0-9_]+' "$ROOT_DIR/EngineRust/src/ffi.rs" | awk '{print $4}' | sort -u)

if [[ "$FFI_TOTAL" -eq 0 ]]; then
  echo "[ERROR] No extern \"C\" fn symbols found in EngineRust/src/ffi.rs; sync extraction may be incomplete." >&2
  exit 1
elif [[ "${#MISSING_FFI[@]}" -eq 0 ]]; then
  echo "[PASS] FFI header parity: all ${FFI_TOTAL} extern \"C\" symbols present in include/keykey_engine_ffi.h"
else
  echo "[ACTION REQUIRED] Missing extern \"C\" symbol(s) in include/keykey_engine_ffi.h: ${MISSING_FFI[*]}" >&2
fi

NEW_VERSION="$(sed -n 's/^version = "\([^"]*\)".*/\1/p' "$ROOT_DIR/EngineRust/Cargo.toml" | tr -d '\r' | head -n 1)"
if [[ -n "$NEW_VERSION" && -n "$OLD_VERSION" && "$NEW_VERSION" != "$OLD_VERSION" && "$NO_VERSION_BUMP" -eq 0 ]]; then
  echo ""
  echo "=== Syncing Version Strings (${OLD_VERSION} -> ${NEW_VERSION}) ==="
  python3 - "$ROOT_DIR" "$OLD_VERSION" "$NEW_VERSION" <<'PY'
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1])
old_ver = sys.argv[2]
new_ver = sys.argv[3]

version_files = [
    "Tools/build-macos.sh",
    "MacOS/Shared/Localization.swift",
    "MacOS/IME/Info.plist",
    "MacOS/Preferences/Info.plist",
    "Packaging/macOS/Distribution.xml",
    "Packaging/macOS/Resources/en.lproj/Welcome.html",
    "Packaging/macOS/Resources/zh-Hans.lproj/Welcome.html",
    "Packaging/macOS/Resources/zh-Hant.lproj/Welcome.html",
    "docs/assets/badge-release.svg",
    "README.md",
    "README.en.md",
]

for rel in version_files:
    p = root / rel
    if not p.is_file():
        continue
    raw = p.read_bytes().decode("utf-8")
    updated = raw.replace(old_ver, new_ver)
    if updated != raw:
        p.write_bytes(updated.encode("utf-8"))

def bump_cfbundle_version(plist_path: pathlib.Path):
    raw = plist_path.read_bytes().decode("utf-8")
    m = re.search(r"(<key>CFBundleVersion</key>\s*<string>)(\d+)(</string>)", raw)
    if not m:
        return None, None
    old_num = m.group(2)
    new_num = str(int(old_num) + 1)
    updated = raw[:m.start(2)] + new_num + raw[m.end(2):]
    plist_path.write_bytes(updated.encode("utf-8"))
    return old_num, new_num

old_ime_build, new_ime_build = bump_cfbundle_version(root / "MacOS" / "IME" / "Info.plist")
bump_cfbundle_version(root / "MacOS" / "Preferences" / "Info.plist")

if old_ime_build and new_ime_build:
    tests_path = root / "MacOS" / "Tests" / "KeyKeyMacTests.swift"
    raw_t = tests_path.read_bytes().decode("utf-8")
    updated_t = raw_t.replace(
        f'== "{old_ime_build}", "S12: KeyKey.app Info.plist bumps CFBundleVersion = {old_ime_build}',
        f'== "{new_ime_build}", "S12: KeyKey.app Info.plist bumps CFBundleVersion = {new_ime_build}',
    )
    if updated_t != raw_t:
        tests_path.write_bytes(updated_t.encode("utf-8"))
    print(f"Bumped CFBundleVersion: {old_ime_build} -> {new_ime_build}")
PY
fi

COOKER_DEFAULT_VER="$(sed -n 's/.*--version", default="\([^"]*\)".*/\1/p' "$ROOT_DIR/Tools/BuildDatabase.py" | tr -d '\r' | head -n 1)"

if [[ "$RECOOK" -eq 1 ]]; then
  echo ""
  echo "=== Recooking Databases/KeyKeyLexicon.klm via Tools/BuildDatabase.py ==="
  CARGO_BIN="${CARGO_BIN:-$HOME/.cargo/bin/cargo}"
  "$CARGO_BIN" build --release --manifest-path "$ROOT_DIR/EngineRust/Cargo.toml" --bin KeyKeyDbCooker
  COOK_OUT="$TMP_DIR/cook"
  mkdir -p "$COOK_OUT"
  python3 "$ROOT_DIR/Tools/BuildDatabase.py" \
    --cooker "$ROOT_DIR/EngineRust/target/release/KeyKeyDbCooker" \
    --repo-root "$ROOT_DIR" \
    --output "$COOK_OUT/KeyKey.db"
  cp "$COOK_OUT/KeyKeyLexicon.klm" "$ROOT_DIR/Databases/KeyKeyLexicon.klm"
  if [[ -n "$COOKER_DEFAULT_VER" ]]; then
    python3 - "$ROOT_DIR/MacOS/Tests/KeyKeyMacTests.swift" "$COOKER_DEFAULT_VER" <<'PY'
import pathlib
import re
import sys

p = pathlib.Path(sys.argv[1])
ver = sys.argv[2]
raw = p.read_bytes().decode("utf-8")
updated = re.sub(
    r'runtime\.databaseVersion == "[^"]+", "S2: Lexicon version == [^\s"]+',
    f'runtime.databaseVersion == "{ver}", "S2: Lexicon version == {ver}',
    raw,
    count=1,
)
if updated != raw:
    p.write_bytes(updated.encode("utf-8"))
PY
  fi
  echo "[PASS] Recooked Databases/KeyKeyLexicon.klm (SHA-256: $(shasum -a 256 "$ROOT_DIR/Databases/KeyKeyLexicon.klm" | awk '{print $1}'))"
elif [[ -n "$BASE_COMMIT" && "$BASE_COMMIT" != "$TARGET_COMMIT" ]]; then
  if ! git diff --quiet "${BASE_COMMIT}..${TARGET_COMMIT}" -- DataTables Tools/BuildDatabase.py EngineRust/src/bin/cooker.rs; then
    echo ""
    echo "[NOTE] DataTables/, BuildDatabase.py, or cooker.rs changed upstream."
    echo "       Re-run with --recook to regenerate Databases/KeyKeyLexicon.klm."
  fi
fi

echo ""
echo "=== Sync Complete ==="
echo "Next: review 'git status' / 'git diff', wire any new MacOS/ UI or FFI changes noted above, then run './Tools/build-macos.sh --package'."
