#!/usr/bin/env python3
"""Validate release version consistency across repository metadata and docs.

Canonical version source: EngineRust/Cargo.toml ([package] version).
"""

from __future__ import annotations

import argparse
import glob
import importlib.util
import os
import re
import sys

GENERATOR_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "generate-release-config.py")

CARGO_VERSION_RE = re.compile(r'^version = "([^"]+)"', re.MULTILINE)
LOCALIZATION_VERSION_RE = re.compile(r'public\s+static\s+let\s+appVersion\s*=\s*"([^"]*)"')
PLIST_VERSION_RE = re.compile(
    r"<key>\s*CFBundleShortVersionString\s*</key>\s*<string>\s*([^<]*?)\s*</string>",
    re.DOTALL,
)
BUILD_SCRIPT_LITERAL_RE = re.compile(r'^VERSION="([0-9][^"]*)"', re.MULTILINE)
DIST_TITLE_RE = re.compile(r"<title>\s*KeyKey for macOS\s+([^<]*?)\s*</title>")
DIST_CHOICE_RE = re.compile(r'<choice\b[^>]*\btitle="KeyKey for macOS\s+([^"]*)"')
DIST_PKGREF_RE = re.compile(r'<pkg-ref\b[^>]*\bversion="([^"]*)"')
WELCOME_H1_RE = re.compile(r"<h1\b[^>]*>(.*?)</h1>", re.DOTALL | re.IGNORECASE)
MARKDOWN_HEADING_RE = re.compile(r"^#{1,6}\s+.*$")
BADGE_VERSION_RE = re.compile(r"badge-release\.svg.*?\bv([0-9]+\.[0-9]+\.[0-9]+(?:[-.][A-Za-z0-9.-]+)?)")
ARTIFACT_VERSION_RE = re.compile(
    r"KeyKeyMac-([0-9]+\.[0-9]+\.[0-9]+)(?:-Universal)?\.(?:pkg|dmg)"
)
DOWNLOAD_URL_VERSION_RE = re.compile(
    r"releases/download/v([0-9]+\.[0-9]+\.[0-9]+(?:[-.][A-Za-z0-9.-]+)?)/"
)
GENERIC_V_TOKEN_RE = re.compile(r"\bv([0-9]+\.[0-9]+\.[0-9]+(?:[-.][A-Za-z0-9.-]+)?)\b")
RELEASE_HEADING_RE = re.compile(r"^##\s+KeyKey for macOS\s+v([^\s]+)\s*$", re.MULTILINE)


def load_generator():
    sys.dont_write_bytecode = True
    spec = importlib.util.spec_from_file_location("generate_release_config", GENERATOR_PATH)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"cannot load generator module from {GENERATOR_PATH}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def read_text(path: str, errors: list[str], root: str) -> str | None:
    rel = os.path.relpath(path, root)
    try:
        with open(path, "r", encoding="utf-8") as handle:
            return handle.read()
    except FileNotFoundError:
        errors.append(f"{rel}: file is missing")
    except (OSError, UnicodeDecodeError) as exc:
        errors.append(f"{rel}: cannot read file: {exc}")
    return None


def read_canonical_version(root: str, errors: list[str]) -> str | None:
    path = os.path.join(root, "EngineRust", "Cargo.toml")
    text = read_text(path, errors, root)
    if text is None:
        return None
    match = CARGO_VERSION_RE.search(text)
    if not match:
        errors.append("EngineRust/Cargo.toml: no package version found")
        return None
    version = match.group(1).strip()
    if not version:
        errors.append("EngineRust/Cargo.toml: empty package version")
        return None
    return version


def check_single(
    root: str,
    rel_path: str,
    regex: re.Pattern[str],
    canonical: str,
    errors: list[str],
    label: str,
    *,
    require_match: bool = True,
):
    path = os.path.join(root, rel_path)
    text = read_text(path, errors, root)
    if text is None:
        return
    matches = list(regex.finditer(text))
    if not matches:
        if require_match:
            errors.append(f"{rel_path}: missing {label} (expected '{canonical}')")
        return
    for match in matches:
        value = match.group(1).strip()
        if value != canonical:
            errors.append(
                f"{rel_path}: {label} is '{value}', expected '{canonical}'"
            )


def check_localization(root: str, canonical: str, errors: list[str]) -> None:
    check_single(
        root,
        "MacOS/Shared/Localization.swift",
        LOCALIZATION_VERSION_RE,
        canonical,
        errors,
        "appVersion",
    )


def check_plists(root: str, canonical: str, errors: list[str]) -> None:
    for rel in ("MacOS/IME/Info.plist", "MacOS/Preferences/Info.plist"):
        check_single(
            root,
            rel,
            PLIST_VERSION_RE,
            canonical,
            errors,
            "CFBundleShortVersionString",
        )


def check_build_script(root: str, canonical: str, errors: list[str]) -> None:
    rel = "Tools/build-macos.sh"
    text = read_text(os.path.join(root, rel), errors, root)
    if text is None:
        return
    for match in BUILD_SCRIPT_LITERAL_RE.finditer(text):
        value = match.group(1)
        if value != canonical:
            errors.append(
                f"{rel}: hardcoded VERSION=\"{value}\" does not match canonical '{canonical}'"
            )


def check_distribution(root: str, canonical: str, errors: list[str]) -> None:
    rel = "Packaging/macOS/Distribution.xml"
    text = read_text(os.path.join(root, rel), errors, root)
    if text is None:
        return
    title_re = re.compile(r"<title>\s*KeyKey for macOS\s+([^<]*?)\s*</title>")
    title_matches = list(title_re.finditer(text))
    if not title_matches:
        errors.append(f"{rel}: missing <title>KeyKey for macOS {canonical}</title>")
    for match in title_matches:
        value = match.group(1).strip()
        if value != canonical:
            errors.append(f"{rel}: <title> has version '{value}', expected '{canonical}'")
    choice_re = re.compile(r'<choice\b[^>]*\btitle="KeyKey for macOS\s+([^"]*)"')
    choice_matches = list(choice_re.finditer(text))
    if not choice_matches:
        errors.append(f"{rel}: missing <choice> title for KeyKey for macOS {canonical}")
    for match in choice_matches:
        value = match.group(1).strip()
        if value != canonical:
            errors.append(f"{rel}: <choice> title has version '{value}', expected '{canonical}'")
    pkgref_re = re.compile(r'<pkg-ref\b[^>]*\bversion="([^"]*)"')
    pkgref_matches = list(pkgref_re.finditer(text))
    if not pkgref_matches:
        errors.append(f"{rel}: missing <pkg-ref version=\"{canonical}\">")
    for match in pkgref_matches:
        value = match.group(1).strip()
        if value != canonical:
            errors.append(f"{rel}: <pkg-ref> version is '{value}', expected '{canonical}'")


def check_welcome(root: str, canonical: str, errors: list[str]) -> None:
    pattern = os.path.join(root, "Packaging", "macOS", "Resources", "*", "Welcome.html")
    paths = sorted(glob.glob(pattern))
    if not paths:
        errors.append("Packaging/macOS/Resources/*/Welcome.html: no Welcome.html files found")
        return
    for path in paths:
        rel = os.path.relpath(path, root)
        text = read_text(path, errors, root)
        if text is None:
            continue
        matches = list(WELCOME_H1_RE.finditer(text))
        if not matches:
            errors.append(f"{rel}: missing <h1> heading")
            continue
        for match in matches:
            heading = re.sub(r"<[^>]+>", "", match.group(1))
            accepted = (f"(v{canonical})", f"（v{canonical}）")
            if not any(token in heading for token in accepted):
                errors.append(
                    f"{rel}: <h1> '{heading.strip()}' must contain (v{canonical}) or （v{canonical}）"
                )


def check_readme(root: str, rel: str, canonical: str, errors: list[str]) -> None:
    text = read_text(os.path.join(root, rel), errors, root)
    if text is None:
        return
    for match in ARTIFACT_VERSION_RE.finditer(text):
        value = match.group(1)
        if value != canonical:
            errors.append(
                f"{rel}: release artifact 'KeyKeyMac-{value}' does not match canonical '{canonical}'"
            )
    for match in DOWNLOAD_URL_VERSION_RE.finditer(text):
        value = match.group(1)
        if value != canonical:
            errors.append(
                f"{rel}: download URL tag 'v{value}' does not match canonical 'v{canonical}'"
            )
    for lineno, line in enumerate(text.splitlines(), start=1):
        if "badge-release.svg" in line:
            for match in GENERIC_V_TOKEN_RE.finditer(line):
                value = match.group(1)
                if value != canonical:
                    errors.append(
                        f"{rel}:{lineno}: release badge references v{value}, expected v{canonical}"
                    )
        if MARKDOWN_HEADING_RE.match(line):
            for match in GENERIC_V_TOKEN_RE.finditer(line):
                value = match.group(1)
                if value != canonical:
                    errors.append(
                        f"{rel}:{lineno}: heading references v{value}, expected v{canonical}"
                    )


def check_release_notes(root: str, canonical: str, errors: list[str]) -> None:
    rel = "ReleaseNotes.md"
    text = read_text(os.path.join(root, rel), errors, root)
    if text is None:
        return
    headings = list(RELEASE_HEADING_RE.finditer(text))
    if not headings:
        errors.append(f"{rel}: missing heading '## KeyKey for macOS v{canonical}'")
    for match in headings:
        value = match.group(1)
        if value != canonical:
            errors.append(
                f"{rel}: release heading version is 'v{value}', expected 'v{canonical}'"
            )
    for match in ARTIFACT_VERSION_RE.finditer(text):
        value = match.group(1)
        if value != canonical:
            errors.append(
                f"{rel}: release artifact 'KeyKeyMac-{value}' does not match canonical '{canonical}'"
            )
    for match in DOWNLOAD_URL_VERSION_RE.finditer(text):
        value = match.group(1)
        if value != canonical:
            errors.append(
                f"{rel}: download URL tag 'v{value}' does not match canonical 'v{canonical}'"
            )


def check_release_channel(root: str, errors: list[str]) -> None:
    rel = "Tools/release-channel.conf"
    path = os.path.join(root, rel)
    try:
        generator = load_generator()
        generator.parse_config(path)
    except Exception as exc:  # ConfigError or module load issue
        errors.append(f"{rel}: invalid release channel config: {exc}")


def check_repo(root: str) -> tuple[str | None, list[str]]:
    errors: list[str] = []
    canonical = read_canonical_version(root, errors)
    if canonical is None:
        return None, errors

    check_localization(root, canonical, errors)
    check_plists(root, canonical, errors)
    check_build_script(root, canonical, errors)
    check_distribution(root, canonical, errors)
    check_welcome(root, canonical, errors)
    check_readme(root, "README.md", canonical, errors)
    check_readme(root, "README.en.md", canonical, errors)
    check_release_notes(root, canonical, errors)
    check_release_channel(root, errors)
    return canonical, errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Validate release version consistency across repository files."
    )
    parser.add_argument(
        "--repo-root",
        default=os.getcwd(),
        help="Repository root directory (default: current working directory)",
    )
    args = parser.parse_args(argv)

    root = os.path.abspath(args.repo_root)
    if not os.path.isdir(root):
        print(f"[ERROR] repo root not found: {root}", file=sys.stderr)
        return 1

    canonical, errors = check_repo(root)
    if errors:
        print(f"[ERROR] Version consistency check failed ({len(errors)} issue(s)):", file=sys.stderr)
        for error in errors:
            print(f"  - {error}", file=sys.stderr)
        return 1
    print(f"[PASS] Version consistency: {canonical}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
