#!/usr/bin/env python3
"""
audit-privacy-license.py

Lightweight allowlist-based privacy and license audit for KeyKeyMac.

Modes:
  source     - IME compile-unit separation, forbidden networking APIs/URLs,
               MIT license and third-party notice presence in the repository.
  artifacts  - Verify LICENSE.txt / THIRD_PARTY_NOTICES.md in both app bundles,
               the .pkg payload and the .dmg mount.

Only Python 3 standard library and macOS CLI tools (pkgutil, hdiutil) are used.
"""

from __future__ import annotations

import argparse
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from urllib.parse import urlparse

# ---------------------------------------------------------------------------
# Constants / rules
# ---------------------------------------------------------------------------

FORBIDDEN_IME_BASENAMES = {
    "UpdateChecker.swift",
    "UpdateModels.swift",
    "UpdateStrings.swift",
    "UpdateCoordinator.swift",
    "PreferencesStore.swift",
    "PreferencesTabsCore.swift",
    "PreferencesTabsExtra.swift",
    "PreferencesMain.swift",
    "KeyKeyBuildConfig.swift",
}

# (label, compiled regex). Word boundaries are used for identifier-like tokens.
FORBIDDEN_NETWORK_TOKENS = [
    ("URLSession", re.compile(r"\bURLSession\b")),
    ("URLSessionConfiguration", re.compile(r"\bURLSessionConfiguration\b")),
    ("NSURLConnection", re.compile(r"\bNSURLConnection\b")),
    ("CFNetwork", re.compile(r"\bCFNetwork\b")),
    ("import Network", re.compile(r"\bimport\s+Network\b")),
    ("NWConnection", re.compile(r"\bNWConnection\b")),
    ("NWListener", re.compile(r"\bNWListener\b")),
    ("NWBrowser", re.compile(r"\bNWBrowser\b")),
    ("NWPathMonitor", re.compile(r"\bNWPathMonitor\b")),
    ("CFSocket", re.compile(r"\bCFSocket\b")),
    ("getaddrinfo", re.compile(r"\bgetaddrinfo\b")),
    ("socket(", re.compile(r"\bsocket\s*\(")),
    ("connect(", re.compile(r"\bconnect\s*\(")),
]

CRYPTOKIT_IMPORT_RE = re.compile(r"\bimport\s+CryptoKit\b")
ACTIVE_URL_RE = re.compile(r"""https?://[^\s"'<>)]+""")
PACKAGE_NETWORK_RE = re.compile(
    r"""(?:\.?(?:linkedFramework|linkedLibrary)\s*\(\s*["'](?:Network|CFNetwork|NetworkExtension)["']\s*\)|-framework\s+(?:Network|CFNetwork|NetworkExtension)\b)"""
)

ALLOWED_UPDATER_HOSTS = {
    "api.github.com",
    "github.com",
    "objects.githubusercontent.com",
    "release-assets.githubusercontent.com",
    "github-releases.githubusercontent.com",
}

REQUIRED_LEGAL_FILES = ("LICENSE.txt", "THIRD_PARTY_NOTICES.md")


# Non-updater Preferences files may keep only these documented author/profile links.
ALLOWED_PREFS_STATIC_URLS = {
    "https://www.linkedin.com/in/keithlihk/",
    "https://keithli.com/",
}

# Shared Localization (upstream v1.2.1) defines documented author/repository URL constants.
ALLOWED_SHARED_LOCALIZATION_URLS = ALLOWED_PREFS_STATIC_URLS | {
    "https://github.com/keithligh/KeyKeyMac",
    "https://github.com/keithligh/KeyKeyMac/releases",
    "https://api.github.com/repos/keithligh/KeyKeyMac/releases/latest",
}


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------


def _line_number_at(text: str, index: int) -> int:
    return text.count("\n", 0, index) + 1


def _read_text(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace")


def _nonempty_file(path: Path) -> bool:
    try:
        return path.is_file() and path.stat().st_size > 0
    except OSError:
        return False


def _run_command(cmd: list[str]) -> subprocess.CompletedProcess:
    """Single indirection so unit tests can monkeypatch external tools."""
    return subprocess.run(cmd, capture_output=True, text=True)


def _is_allowed_updater_url(url: str) -> bool:
    try:
        host = (urlparse(url).hostname or "").strip().lower()
    except ValueError:
        return False
    if not host:
        return False
    return host in ALLOWED_UPDATER_HOSTS


# ---------------------------------------------------------------------------
# Comment stripping (preserves string literals and line numbers)
# ---------------------------------------------------------------------------

_RUST_RAW_PREFIX_RE = re.compile(r"(?:b?r)(#{0,255})\"")
_SWIFT_RAW_PREFIX_RE = re.compile(r"(#{1,255})\"")
_RUST_CHAR_RE = re.compile(r"'(?:\\.|[^'\\\n])'")


def strip_comments(text: str, lang: str = "swift") -> str:
    """Replace // and /* */ comments with spaces, preserving line numbers.

    String literals (including Rust raw strings and Swift extended/multiline
    strings) are preserved verbatim so URLs inside strings remain active.
    """
    out: list[str] = []
    i = 0
    n = len(text)

    def emit_masked(chunk: str) -> None:
        out.append("".join("\n" if ch == "\n" else " " for ch in chunk))

    def scan_swift_raw_string(start: int, match: re.Match[str]) -> int:
        hashes = match.group(1)
        opening_end = match.end()
        closing = '"' + hashes
        if text.startswith('""', opening_end):
            # Multiline raw opener `#"""` is closed only by `"""#`.
            opening_end += 2
            closing = '"""' + hashes
        interpolation_open = "\\" + hashes + "("
        out.append(text[start:opening_end])
        j = opening_end
        while j < n:
            if text.startswith(interpolation_open, j):
                out.append(interpolation_open)
                j = scan_swift_interpolation(j + len(interpolation_open))
                continue
            if text.startswith(closing, j):
                out.append(closing)
                return j + len(closing)
            out.append(text[j])
            j += 1
        return j

    def scan_swift_normal_string(start: int, multiline: bool) -> int:
        opening = '"""' if multiline else '"'
        closing = opening
        j = start + len(opening)
        out.append(opening)
        while j < n:
            if text[j] == "\\":
                if j + 1 < n and text[j + 1] == "(":
                    # Swift string interpolation: scan the embedded expression as code so
                    # nested strings/parentheses/comments cannot terminate the outer string
                    # or mask following code as a comment.
                    out.append("\\(")
                    j = scan_swift_interpolation(j + 2)
                    continue
                out.append(text[j : j + 2])
                j += 2
                continue
            if text.startswith(closing, j):
                out.append(closing)
                return j + len(closing)
            out.append(text[j])
            j += 1
        return j

    def scan_swift_interpolation(start: int) -> int:
        j = start
        depth = 1
        while j < n:
            if text.startswith("//", j):
                k = text.find("\n", j)
                if k == -1:
                    k = n
                emit_masked(text[j:k])
                j = k
                continue
            if text.startswith("/*", j):
                block_depth = 1
                k = j + 2
                while k < n and block_depth > 0:
                    if text.startswith("/*", k):
                        block_depth += 1
                        k += 2
                    elif text.startswith("*/", k):
                        block_depth -= 1
                        k += 2
                    else:
                        k += 1
                emit_masked(text[j:k])
                j = k
                continue
            if text.startswith('"""', j):
                j = scan_swift_normal_string(j, multiline=True)
                continue
            if text[j] == '"':
                j = scan_swift_normal_string(j, multiline=False)
                continue
            if text[j] == "#":
                m = _SWIFT_RAW_PREFIX_RE.match(text, j)
                if m:
                    j = scan_swift_raw_string(j, m)
                    continue
            if text[j] == "(":
                depth += 1
                out.append("(")
                j += 1
                continue
            if text[j] == ")":
                depth -= 1
                out.append(")")
                j += 1
                if depth == 0:
                    return j
                continue
            out.append(text[j])
            j += 1
        return j

    while i < n:
        c = text[i]

        # Rust raw string: r"...", r#"..."#, br#"..."#...
        if lang == "rust" and c in ("r", "b"):
            if i == 0 or not (text[i - 1].isalnum() or text[i - 1] == "_"):
                m = _RUST_RAW_PREFIX_RE.match(text, i)
                if m:
                    hashes = m.group(1)
                    opening_end = m.end()
                    closing = '"' + hashes
                    end = text.find(closing, opening_end)
                    if end == -1:
                        out.append(text[i:])
                        break
                    end += len(closing)
                    out.append(text[i:end])
                    i = end
                    continue

        # Swift extended string: #"..."#, ##"..."##, #"""..."""#...
        if lang == "swift" and c == "#":
            m = _SWIFT_RAW_PREFIX_RE.match(text, i)
            if m:
                i = scan_swift_raw_string(i, m)
                continue

        # Swift multiline string: """..."""
        if lang == "swift" and text.startswith('"""', i):
            i = scan_swift_normal_string(i, multiline=True)
            continue

        # Normal double-quoted string literal.
        if c == '"':
            if lang == "swift":
                i = scan_swift_normal_string(i, multiline=False)
                continue
            j = i + 1
            while j < n:
                if text[j] == "\\":
                    j += 2
                    continue
                if text[j] == '"':
                    j += 1
                    break
                j += 1
            out.append(text[i:j])
            i = j
            continue

        # Rust char literal (avoid confusing lifetimes such as 'a).
        if lang == "rust" and c == "'":
            m = _RUST_CHAR_RE.match(text, i)
            if m:
                out.append(m.group(0))
                i = m.end()
                continue

        # Line comment.
        if text.startswith("//", i):
            j = text.find("\n", i)
            if j == -1:
                j = n
            emit_masked(text[i:j])
            i = j
            continue

        # Block comment (supports nesting, as both Swift and Rust do).
        if text.startswith("/*", i):
            depth = 1
            j = i + 2
            while j < n and depth > 0:
                if text.startswith("/*", j):
                    depth += 1
                    j += 2
                elif text.startswith("*/", j):
                    depth -= 1
                    j += 2
                else:
                    j += 1
            emit_masked(text[i:j])
            i = j
            continue

        out.append(c)
        i += 1

    return "".join(out)


# ---------------------------------------------------------------------------
# Rust #[cfg(test)] module stripping (preserves line numbers)
# ---------------------------------------------------------------------------

_RUST_CFG_TEST_ATTR_RE = re.compile(r"#\s*\[\s*cfg\s*\(\s*test\s*\)\s*\]")
_RUST_ATTR_START_RE = re.compile(r"#\s*\[")
_RUST_MOD_HEADER_RE = re.compile(
    r"(?:pub(?:\s*\([^)]*\))?\s+)?mod\s+[A-Za-z_][A-Za-z0-9_]*\s*\{"
)


def _rust_skip_literal_or_comment(text: str, i: int) -> int | None:
    """If a Rust literal or comment starts at ``i``, return the index past it."""
    n = len(text)
    c = text[i]

    if c in ("r", "b"):
        if i == 0 or not (text[i - 1].isalnum() or text[i - 1] == "_"):
            m = _RUST_RAW_PREFIX_RE.match(text, i)
            if m:
                closing = '"' + m.group(1)
                end = text.find(closing, m.end())
                return n if end == -1 else end + len(closing)
    if c == '"':
        j = i + 1
        while j < n:
            if text[j] == "\\":
                j += 2
                continue
            if text[j] == '"':
                return j + 1
            j += 1
        return n
    if c == "'":
        m = _RUST_CHAR_RE.match(text, i)
        if m:
            return m.end()
    if text.startswith("//", i):
        j = text.find("\n", i)
        return n if j == -1 else j
    if text.startswith("/*", i):
        depth = 1
        j = i + 2
        while j < n and depth > 0:
            if text.startswith("/*", j):
                depth += 1
                j += 2
            elif text.startswith("*/", j):
                depth -= 1
                j += 2
            else:
                j += 1
        return j
    return None


def _skip_rust_attrs_and_whitespace(text: str, i: int) -> int:
    """Skip whitespace, comments and chained ``#[...]`` attributes."""
    n = len(text)
    while i < n:
        if text[i].isspace():
            i += 1
            continue
        skipped = _rust_skip_literal_or_comment(text, i)
        if skipped is not None and text.startswith(("//", "/*"), i):
            i = skipped
            continue
        m = _RUST_ATTR_START_RE.match(text, i)
        if not m:
            return i
        j = m.end()
        depth = 1
        while j < n and depth > 0:
            skipped = _rust_skip_literal_or_comment(text, j)
            if skipped is not None:
                j = skipped
                continue
            if text[j] == "[":
                depth += 1
            elif text[j] == "]":
                depth -= 1
            j += 1
        if depth != 0:
            return i
        i = j
    return i


def strip_rust_cfg_test_modules(text: str) -> str:
    """Blank Rust ``#[cfg(test)] mod ... { ... }`` blocks, keeping line numbers.

    Only module blocks are stripped so test-only code is not treated as shipped
    runtime code. Removed characters are replaced with spaces (newlines kept).
    Raises ValueError if a matched test module has unbalanced braces instead of
    silently truncating the file.
    """
    out: list[str] = []
    i = 0
    n = len(text)
    while i < n:
        skipped = _rust_skip_literal_or_comment(text, i)
        if skipped is not None:
            out.append(text[i:skipped])
            i = skipped
            continue

        if text[i] == "#":
            m = _RUST_CFG_TEST_ATTR_RE.match(text, i)
            if m:
                rest = _skip_rust_attrs_and_whitespace(text, m.end())
                mod_match = _RUST_MOD_HEADER_RE.match(text, rest)
                if mod_match:
                    open_brace = mod_match.end() - 1
                    depth = 1
                    k = open_brace + 1
                    while k < n and depth > 0:
                        literal_end = _rust_skip_literal_or_comment(text, k)
                        if literal_end is not None:
                            k = literal_end
                            continue
                        if text[k] == "{":
                            depth += 1
                        elif text[k] == "}":
                            depth -= 1
                        k += 1
                    if depth != 0:
                        line = _line_number_at(text, i)
                        raise ValueError(
                            "unbalanced braces in #[cfg(test)] module starting at "
                            f"line {line}"
                        )
                    removed = text[i:k]
                    out.append(
                        "".join("\n" if ch == "\n" else " " for ch in removed)
                    )
                    i = k
                    continue
                out.append(text[i:m.end()])
                i = m.end()
                continue

        out.append(text[i])
        i += 1

    return "".join(out)


# ---------------------------------------------------------------------------
# Source mode
# ---------------------------------------------------------------------------


def _extract_bash_array_body(text: str, name: str) -> str | None:
    m = re.search(r"(?m)^\s*" + re.escape(name) + r"=\(", text)
    if not m:
        return None
    i = m.end()
    start = i
    depth = 1
    in_single = False
    in_double = False
    comment = False
    n = len(text)
    while i < n:
        c = text[i]
        if comment:
            if c == "\n":
                comment = False
            i += 1
            continue
        if in_single:
            if c == "'":
                in_single = False
            i += 1
            continue
        if in_double:
            if c == "\\":
                i += 2
                continue
            if c == '"':
                in_double = False
            i += 1
            continue
        if c == "'":
            in_single = True
            i += 1
            continue
        if c == '"':
            in_double = True
            i += 1
            continue
        if c == "#":
            comment = True
            i += 1
            continue
        if c == "(":
            depth += 1
            i += 1
            continue
        if c == ")":
            depth -= 1
            if depth == 0:
                return text[start:i]
            i += 1
            continue
        i += 1
    return None


def _normalize_repo_entry(entry: str, repo_root: Path) -> str:
    entry = entry.strip()
    for prefix in ("$ROOT_DIR/", "${ROOT_DIR}/"):
        if entry.startswith(prefix):
            entry = entry[len(prefix):]
            break
    else:
        p = Path(entry)
        if p.is_absolute():
            try:
                entry = p.resolve().relative_to(repo_root.resolve()).as_posix()
            except (ValueError, OSError):
                entry = p.as_posix()
    while entry.startswith("./"):
        entry = entry[2:]
    return Path(entry).as_posix()


def _parse_build_array(text: str, name: str, repo_root: Path) -> list[str] | None:
    body = _extract_bash_array_body(text, name)
    if body is None:
        return None
    try:
        raw_tokens = shlex.split(body, comments=True)
    except ValueError:
        return None
    return [_normalize_repo_entry(tok, repo_root) for tok in raw_tokens if tok.strip()]


_BUILD_DISCOVERY_DIRS = {
    "SHARED_SRCS": "MacOS/Shared",
    "IME_SRCS": "MacOS/IME",
    "PREFS_SRCS": "MacOS/Preferences",
}


def _build_array_uses_discovery(text: str, name: str, rel_dir: str) -> bool:
    append_loop = re.search(
        r"(?m)^\s*" + re.escape(name) + r"\+=\s*\(\s*\"\$source_file\"\s*\)",
        text,
    )
    find_cmd = re.search(
        r"find\s+\"\$ROOT_DIR/"
        + re.escape(rel_dir)
        + r"\"\s+-maxdepth\s+1\s+-type\s+f\s+-name\s+'\*\.swift'",
        text,
    )
    return bool(append_loop and find_cmd)


def _resolve_build_array(text: str, name: str, repo_root: Path) -> list[str] | None:
    """Resolve a build source array, including files populated by the discovery loops."""
    parsed = _parse_build_array(text, name, repo_root)
    if parsed is None:
        return None
    rel_dir = _BUILD_DISCOVERY_DIRS.get(name)
    if not rel_dir or not _build_array_uses_discovery(text, name, rel_dir):
        return parsed
    base = repo_root / rel_dir
    discovered: list[str] = []
    if base.is_dir():
        for path in base.iterdir():
            if path.is_symlink() or not path.is_file():
                continue
            if path.name.endswith(".swift"):
                discovered.append(path.relative_to(repo_root).as_posix())
    discovered.sort(key=lambda entry: entry.encode("utf-8"))
    resolved = list(parsed)
    for entry in discovered:
        if entry not in resolved:
            resolved.append(entry)
    return resolved


def _swiftc_command_blocks(script_text: str) -> list[str]:
    lines = script_text.splitlines()
    blocks: list[str] = []
    i = 0
    while i < len(lines):
        if re.match(r"\s*swiftc\b", lines[i]):
            buf = [lines[i]]
            while buf[-1].rstrip().endswith("\\") and i + 1 < len(lines):
                i += 1
                buf.append(lines[i])
            blocks.append("\n".join(buf))
        i += 1
    return blocks


def _audit_repo_legal_files(repo_root: Path) -> list[tuple[str, str]]:
    violations: list[tuple[str, str]] = []
    license_path = repo_root / "LICENSE.txt"
    notices_path = repo_root / "THIRD_PARTY_NOTICES.md"

    if not _nonempty_file(license_path):
        violations.append(("LICENSE.txt", "missing or empty repository license file"))
    else:
        try:
            license_text = _read_text(license_path)
        except OSError as exc:
            violations.append(("LICENSE.txt", f"unable to read license file: {exc}"))
        else:
            if "mit license" not in license_text.lower():
                violations.append(("LICENSE.txt", "MIT License text not found"))

    if not _nonempty_file(notices_path):
        violations.append(
            ("THIRD_PARTY_NOTICES.md", "missing or empty repository notices file")
        )
    return violations


def _source_scan_files(repo_root: Path) -> list[tuple[str, Path, str]]:
    """Return (repo-relative path, absolute path, lang) for source scan."""
    files: list[tuple[str, Path, str]] = []

    def add_tree(rel_dir: str, pattern: str, lang: str) -> None:
        base = repo_root / rel_dir
        if not base.is_dir():
            return
        for path in sorted(base.rglob(pattern)):
            if path.is_file():
                rel = path.relative_to(repo_root).as_posix()
                files.append((rel, path, lang))

    add_tree("MacOS/IME", "*.swift", "swift")
    add_tree("MacOS/Shared", "*.swift", "swift")
    add_tree("MacOS/Preferences", "*.swift", "swift")
    add_tree("EngineRust/src", "*.rs", "rust")

    package_swift = repo_root / "Package.swift"
    if package_swift.is_file():
        files.append(("Package.swift", package_swift, "swift"))

    # Deduplicate while preserving deterministic order.
    seen: set[str] = set()
    unique: list[tuple[str, Path, str]] = []
    for item in sorted(files, key=lambda x: x[0]):
        if item[0] not in seen:
            seen.add(item[0])
            unique.append(item)
    return unique


def audit_source(repo_root: Path) -> list[tuple[str, str]]:
    violations: list[tuple[str, str]] = []
    build_script_path = repo_root / "Tools" / "build-macos.sh"
    build_script = ""
    if not build_script_path.is_file():
        violations.append(
            ("Tools/build-macos.sh", "missing build script; cannot verify compile units")
        )
        shared_srcs: list[str] | None = None
        ime_srcs: list[str] | None = None
        prefs_srcs: list[str] | None = None
    else:
        build_script = _read_text(build_script_path)
        shared_srcs = _resolve_build_array(build_script, "SHARED_SRCS", repo_root)
        ime_srcs = _resolve_build_array(build_script, "IME_SRCS", repo_root)
        prefs_srcs = _resolve_build_array(build_script, "PREFS_SRCS", repo_root)

        for name, parsed in (
            ("SHARED_SRCS", shared_srcs),
            ("IME_SRCS", ime_srcs),
            ("PREFS_SRCS", prefs_srcs),
        ):
            if parsed is None:
                violations.append(
                    (
                        "Tools/build-macos.sh",
                        f"unable to parse required shell array {name}=(...)",
                    )
                )

    # 1. Compile-unit separation.
    if shared_srcs is not None and ime_srcs is not None:
        for entry in shared_srcs + ime_srcs:
            basename = Path(entry).name
            if entry.startswith("MacOS/Preferences/") or "/MacOS/Preferences/" in entry:
                violations.append(
                    (
                        "Tools/build-macos.sh",
                        f"IME compile set contains Preferences source '{entry}'",
                    )
                )
            elif basename in FORBIDDEN_IME_BASENAMES:
                violations.append(
                    (
                        "Tools/build-macos.sh",
                        f"IME compile set contains forbidden updater/network source '{entry}'",
                    )
                )

    if prefs_srcs is not None:
        if not any(entry == "MacOS/Preferences/UpdateChecker.swift" for entry in prefs_srcs):
            violations.append(
                (
                    "Tools/build-macos.sh",
                    "PREFS_SRCS must contain MacOS/Preferences/UpdateChecker.swift",
                )
            )

    if build_script:
        if "nm -u" not in build_script or "URLSession|CFNetwork" not in build_script:
            violations.append(
                (
                    "Tools/build-macos.sh",
                    "missing offline IME firewall nm -u URLSession|CFNetwork check",
                )
            )
        if "'/Users/'" not in build_script and '"/Users/"' not in build_script:
            violations.append(
                (
                    "Tools/build-macos.sh",
                    "missing binary path-hygiene '/Users/' check",
                )
            )

        ime_blocks = [
            block
            for block in _swiftc_command_blocks(build_script)
            if "${SHARED_SRCS[@]}" in block and "${IME_SRCS[@]}" in block
        ]
        if not ime_blocks:
            violations.append(
                (
                    "Tools/build-macos.sh",
                    'IME swiftc command using "${SHARED_SRCS[@]}" "${IME_SRCS[@]}" not found',
                )
            )
        else:
            prefs_basenames = (
                {Path(e).name for e in prefs_srcs} if prefs_srcs is not None else set()
            )
            forbidden_block_tokens = {"KeyKeyBuildConfig", "UpdateChecker", "PREFS_SRCS"}
            for block in ime_blocks:
                found = set()
                for token in forbidden_block_tokens:
                    if token in block:
                        found.add(token)
                if "MacOS/Preferences/" in block:
                    found.add("MacOS/Preferences/")
                for basename in prefs_basenames:
                    if basename and basename in block:
                        found.add(basename)
                for token in sorted(found):
                    violations.append(
                        (
                            "Tools/build-macos.sh",
                            f"IME compile block references Preferences-only token '{token}'",
                        )
                    )

    # 2. Source scan (comments stripped, active strings/code only).
    for rel, path, lang in _source_scan_files(repo_root):
        try:
            original = _read_text(path)
        except OSError as exc:
            violations.append((rel, f"unable to read source file: {exc}"))
            continue
        active = strip_comments(original, lang)
        if lang == "rust":
            try:
                active = strip_rust_cfg_test_modules(active)
            except ValueError as exc:
                violations.append(
                    (rel, f"unable to strip #[cfg(test)] module: {exc}")
                )
                continue

        is_update_checker = rel == "MacOS/Preferences/UpdateChecker.swift"
        is_prefs_update_file = (
            rel.startswith("MacOS/Preferences/Update") and rel.endswith(".swift")
        )
        is_prefs_file = rel.startswith("MacOS/Preferences/")

        for token_name, pattern in FORBIDDEN_NETWORK_TOKENS:
            if is_update_checker and token_name in (
                "URLSession",
                "URLSessionConfiguration",
            ):
                continue
            for match in pattern.finditer(active):
                line = _line_number_at(active, match.start())
                violations.append(
                    (
                        f"{rel}:{line}",
                        f"forbidden networking token '{token_name}'",
                    )
                )

        if not is_prefs_file:
            for match in CRYPTOKIT_IMPORT_RE.finditer(active):
                line = _line_number_at(active, match.start())
                violations.append(
                    (f"{rel}:{line}", "import CryptoKit is only allowed under MacOS/Preferences/")
                )

        if rel == "Package.swift":
            for match in PACKAGE_NETWORK_RE.finditer(active):
                line = _line_number_at(active, match.start())
                violations.append(
                    (f"{rel}:{line}", "Package.swift links a networking framework")
                )

        # Active URL scan.
        for match in ACTIVE_URL_RE.finditer(active):
            url = match.group(0)
            line = _line_number_at(active, match.start())
            if is_prefs_update_file:
                if not _is_allowed_updater_url(url):
                    violations.append(
                        (
                            f"{rel}:{line}",
                            f"updater URL host not allowlisted: {url}",
                        )
                    )
            elif is_prefs_file:
                # Other Preferences files may contain only the documented author links.
                if url not in ALLOWED_PREFS_STATIC_URLS:
                    violations.append(
                        (
                            f"{rel}:{line}",
                            f"unexpected URL in Preferences file: {url}",
                        )
                    )
            elif rel == "MacOS/Shared/Localization.swift":
                if url not in ALLOWED_SHARED_LOCALIZATION_URLS:
                    violations.append(
                        (
                            f"{rel}:{line}",
                            f"unexpected URL in shared localization: {url}",
                        )
                    )
            else:
                violations.append(
                    (f"{rel}:{line}", f"active URL not allowed in offline source: {url}")
                )

    # 3. Repository license / notices.
    violations.extend(_audit_repo_legal_files(repo_root))
    return violations


# ---------------------------------------------------------------------------
# Artifacts mode
# ---------------------------------------------------------------------------


def audit_stage_bundles(stage_dir: Path) -> list[tuple[str, str]]:
    violations: list[tuple[str, str]] = []
    bundle_paths = [
        stage_dir / "KeyKey.app" / "Contents" / "Resources",
        stage_dir
        / "KeyKey.app"
        / "Contents"
        / "SharedSupport"
        / "KeyKeyPreferences.app"
        / "Contents"
        / "Resources",
    ]
    for resources_dir in bundle_paths:
        for filename in REQUIRED_LEGAL_FILES:
            target = resources_dir / filename
            if not _nonempty_file(target):
                violations.append(
                    (str(target), f"missing or empty {filename} in app bundle")
                )
    return violations


PKG_BUNDLE_RESOURCE_DIRS = (
    Path("KeyKey.app") / "Contents" / "Resources",
    Path("KeyKey.app")
    / "Contents"
    / "SharedSupport"
    / "KeyKeyPreferences.app"
    / "Contents"
    / "Resources",
)


def audit_pkg(pkg_path: Path) -> list[tuple[str, str]]:
    violations: list[tuple[str, str]] = []

    def fail(reason: str) -> None:
        violations.append((str(pkg_path), reason))

    try:
        with tempfile.TemporaryDirectory(prefix="kk-audit-pkg-") as tmp:
            tmp_root = Path(tmp)
            # pkgutil requires the expansion target path to not exist yet;
            # pre-creating it makes pkgutil fail with Error 17 (File exists).
            expand_dir = tmp_root / "expanded"
            result = _run_command(
                ["pkgutil", "--expand-full", str(pkg_path), str(expand_dir)]
            )
            if result.returncode != 0:
                # Fallback for older pkgutil without --expand-full.
                shutil.rmtree(expand_dir, ignore_errors=True)
                expand_dir = tmp_root / "expanded-plain"
                fallback = _run_command(
                    ["pkgutil", "--expand", str(pkg_path), str(expand_dir)]
                )
                if fallback.returncode != 0:
                    detail = (fallback.stderr or result.stderr or "").strip()
                    fail(f"pkgutil expansion failed: {detail or 'unknown error'}")
                    return violations

            if not expand_dir.is_dir():
                fail("pkgutil expansion produced no output directory")
                return violations

            archives = sorted(
                (p for p in expand_dir.rglob("*.tgz") if p.is_file()),
                key=lambda p: (p.name != "KeyKey.app.tgz", str(p)),
            )
            if archives:
                # The installer deploys only KeyKey.app.tgz; unrelated .tgz entries in the
                # expanded package must not satisfy the payload legal-file checks.
                payload_archives = [p for p in archives if p.name == "KeyKey.app.tgz"]
                if len(payload_archives) != 1:
                    fail(
                        "expected exactly one installer payload archive "
                        f"'KeyKey.app.tgz' (found {len(payload_archives)})"
                    )
                    return violations
                archive = payload_archives[0]
                extract_root = tmp_root / "payload"
                extract_root.mkdir()
                extract = _run_command(
                    ["tar", "-xzf", str(archive), "-C", str(extract_root)]
                )
                if extract.returncode != 0:
                    detail = (extract.stderr or "").strip()
                    fail(
                        f"payload extraction failed for {archive.name}: "
                        f"{detail or 'unknown error'}"
                    )
                    return violations

                for rel_dir in PKG_BUNDLE_RESOURCE_DIRS:
                    for filename in REQUIRED_LEGAL_FILES:
                        if not _nonempty_file(extract_root / rel_dir / filename):
                            fail(
                                f"missing or empty {filename} in pkg payload "
                                f"({archive.name}) at {rel_dir.as_posix()}"
                            )
            else:
                # Fallback for expanded layouts exposing legal files directly under the
                # expected per-bundle resource directories (never accept a matching filename
                # found anywhere else in the expanded package).
                payload_roots: list[Path] = []
                if (expand_dir / "KeyKey.app").is_dir() and not (expand_dir / "KeyKey.app").is_symlink():
                    payload_roots.append(expand_dir)
                for app_entry in expand_dir.rglob("KeyKey.app"):
                    if app_entry.is_symlink() or not app_entry.is_dir():
                        continue
                    root = app_entry.parent
                    if root not in payload_roots:
                        payload_roots.append(root)
                if not payload_roots:
                    fail("expanded package does not contain a KeyKey.app payload root")
                else:
                    for rel_dir in PKG_BUNDLE_RESOURCE_DIRS:
                        for filename in REQUIRED_LEGAL_FILES:
                            found = any(
                                _nonempty_file(root / rel_dir / filename)
                                for root in payload_roots
                            )
                            if not found:
                                fail(
                                    f"missing or empty {filename} in expanded package "
                                    f"at {rel_dir.as_posix()}"
                                )
    except Exception as exc:  # noqa: BLE001 - report tool failures as violations
        fail(f"package verification error: {exc}")
    return violations


def audit_dmg(dmg_path: Path) -> list[tuple[str, str]]:
    violations: list[tuple[str, str]] = []

    def fail(reason: str) -> None:
        violations.append((str(dmg_path), reason))

    attached = False
    try:
        with tempfile.TemporaryDirectory(prefix="kk-audit-dmg-") as tmp:
            mount_point = Path(tmp) / "mnt"
            mount_point.mkdir()
            try:
                attach = _run_command(
                    [
                        "hdiutil",
                        "attach",
                        "-nobrowse",
                        "-readonly",
                        "-mountpoint",
                        str(mount_point),
                        str(dmg_path),
                    ]
                )
                if attach.returncode != 0:
                    detail = (attach.stderr or "").strip()
                    fail(f"hdiutil attach failed: {detail or 'unknown error'}")
                    return violations
                attached = True

                for filename in REQUIRED_LEGAL_FILES:
                    target = mount_point / filename
                    if not _nonempty_file(target):
                        fail(f"missing or empty {filename} in mounted disk image")

                pkg_files = [
                    p for p in mount_point.rglob("*.pkg") if p.is_file()
                ]
                if not pkg_files:
                    fail("no .pkg installer found in mounted disk image")
            finally:
                if attached:
                    try:
                        detach = _run_command(["hdiutil", "detach", str(mount_point)])
                        if detach.returncode != 0:
                            detail = (detach.stderr or "").strip()
                            fail(
                                f"hdiutil detach failed: {detail or 'unknown error'}"
                            )
                    except Exception as exc:  # noqa: BLE001
                        fail(f"hdiutil detach error: {exc}")
    except Exception as exc:  # noqa: BLE001
        fail(f"disk image verification error: {exc}")
    return violations


def _find_single_dist_artifact(
    dist_dir: Path, pattern: str, label: str
) -> tuple[Path | None, tuple[str, str] | None]:
    if not dist_dir.is_dir():
        return None, (str(dist_dir), f"dist directory missing; cannot locate {label}")
    matches = sorted(p for p in dist_dir.glob(pattern) if p.is_file())
    if not matches:
        return None, (
            str(dist_dir),
            f"missing {label} matching '{pattern}'",
        )
    if len(matches) > 1:
        names = ", ".join(p.name for p in matches)
        return None, (
            str(dist_dir),
            f"multiple {label} matching '{pattern}': {names}",
        )
    return matches[0], None


def audit_artifacts(
    repo_root: Path, stage_dir: Path, dist_dir: Path
) -> list[tuple[str, str]]:
    violations: list[tuple[str, str]] = []
    violations.extend(_audit_repo_legal_files(repo_root))
    violations.extend(audit_stage_bundles(stage_dir))

    pkg_path, pkg_error = _find_single_dist_artifact(
        dist_dir, "KeyKeyMac-*.pkg", "installer package"
    )
    if pkg_error:
        violations.append(pkg_error)
    elif pkg_path is not None:
        violations.extend(audit_pkg(pkg_path))

    dmg_path, dmg_error = _find_single_dist_artifact(
        dist_dir, "KeyKeyMac-*-Universal.dmg", "universal disk image"
    )
    if dmg_error:
        violations.append(dmg_error)
    elif dmg_path is not None:
        violations.extend(audit_dmg(dmg_path))

    return violations


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Offline privacy and license audit for KeyKeyMac."
    )
    parser.add_argument(
        "--repo-root",
        default=".",
        help="Repository root directory (default: current directory).",
    )
    parser.add_argument(
        "--stage-dir",
        default=None,
        help="Build stage directory (default: <repo-root>/build/stage).",
    )
    parser.add_argument(
        "--dist-dir",
        default=None,
        help="Distribution artifact directory (default: <repo-root>/dist).",
    )
    parser.add_argument(
        "--source-only",
        action="store_true",
        help="Run source/compile-unit/privacy audit mode.",
    )
    parser.add_argument(
        "--artifacts-only",
        action="store_true",
        help="Run packaged artifact license/notices audit mode.",
    )
    parser.add_argument(
        "--all",
        action="store_true",
        help="Run source and artifacts modes.",
    )
    args = parser.parse_args(argv)

    repo_root = Path(args.repo_root).resolve()
    stage_dir = (
        Path(args.stage_dir).resolve()
        if args.stage_dir
        else repo_root / "build" / "stage"
    )
    dist_dir = (
        Path(args.dist_dir).resolve() if args.dist_dir else repo_root / "dist"
    )

    if args.all:
        modes = ["source", "artifacts"]
    else:
        selected = set()
        if args.source_only:
            selected.add("source")
        if args.artifacts_only:
            selected.add("artifacts")
        if not selected:
            selected = {"source"}
        modes = [m for m in ("source", "artifacts") if m in selected]

    all_violations: list[tuple[str, str, str]] = []
    for mode in modes:
        if mode == "source":
            findings = audit_source(repo_root)
        else:
            findings = audit_artifacts(repo_root, stage_dir, dist_dir)
        for location, reason in findings:
            all_violations.append((mode, location, reason))

    if all_violations:
        for mode, location, reason in all_violations:
            print(f"[FAIL] {mode}: {location}: {reason}")
        return 1

    print(f"[PASS] privacy/license audit ({'+'.join(modes)})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
