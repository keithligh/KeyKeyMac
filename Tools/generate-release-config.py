#!/usr/bin/env python3
"""Generate the compile-time Swift build configuration from Tools/release-channel.conf.

The generated file is compiled only into KeyKeyPreferences and the Golden test
binary, never into the KeyKey.app IME binary.
"""

from __future__ import annotations

import argparse
import base64
import binascii
import hashlib
import os
import re
import sys
import tempfile

REQUIRED_KEYS = ("owner", "repo")
OPTIONAL_KEYS = ("update_public_keys",)
ALLOWED_KEYS = REQUIRED_KEYS + OPTIONAL_KEYS
VALUE_RE = re.compile(r"^[A-Za-z0-9_.-]+$")
VERSION_RE = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+([.-][A-Za-z0-9.-]+)?$")
BASE64_RE = re.compile(r"^[A-Za-z0-9+/]+={0,2}$")

UPDATE_AUTH_MODE_UNSIGNED = "unsigned-unkeyed"
UPDATE_AUTH_MODE_SIGNED = "project-signed"
UPDATE_AUTH_STATEMENT_ASSET_NAME = "KeyKeyMac-UpdateAuth.json"
UPDATE_PUBLIC_KEY_BYTES = 32
MAX_UPDATE_PUBLIC_KEYS = 2


class ConfigError(Exception):
    """Raised when release channel configuration is missing or malformed."""


def _validate_component(name: str, value: str) -> str:
    if not value:
        raise ConfigError(f"missing value for key '{name}'")
    if value.startswith((".", "-")):
        raise ConfigError(f"invalid {name} value '{value}': must not start with '.' or '-'")
    if not VALUE_RE.match(value):
        raise ConfigError(
            f"invalid {name} value '{value}': allowed characters are A-Z a-z 0-9 _ . -"
        )
    if ".." in value:
        raise ConfigError(f"invalid {name} value '{value}': must not contain '..'")
    if "/" in value or any(ch.isspace() for ch in value):
        raise ConfigError(f"invalid {name} value '{value}': must not contain '/' or whitespace")
    return value


def parse_update_public_keys(
    value: str, *, lineno: int | None = None, path: str | None = None
) -> tuple[list[str], list[str]]:
    """Validate 1-2 standard-base64 32-byte Ed25519 public keys.

    Returns (canonical base64 keys, lowercase hex SHA-256 fingerprints) in
    config order. Fingerprints are always derived from the decoded raw key
    bytes; no fingerprint value is accepted from config.
    """
    where = ""
    if lineno is not None:
        where = f" on line {lineno}"
        if path is not None:
            where += f" in {path}"

    def fail(detail: str) -> None:
        raise ConfigError(f"invalid update_public_keys{where}: {detail}")

    if not value:
        fail("value must not be empty (omit the key for unsigned-unkeyed mode)")
    tokens = value.split(",")
    for position, token in enumerate(tokens, start=1):
        if token == "":
            fail(f"empty public key at position {position}")
    if len(tokens) > MAX_UPDATE_PUBLIC_KEYS:
        fail(
            f"expected 1 or {MAX_UPDATE_PUBLIC_KEYS} comma-separated public keys, "
            f"got {len(tokens)}"
        )

    keys: list[str] = []
    fingerprints: list[str] = []
    seen_raw: set[bytes] = set()
    for position, token in enumerate(tokens, start=1):
        if token != token.strip() or any(ch.isspace() for ch in token):
            fail(f"public key at position {position} must not contain whitespace")
        if not BASE64_RE.match(token):
            fail(
                f"public key at position {position} must use standard base64 "
                "alphabet (A-Z a-z 0-9 + / =) only"
            )
        if len(token) % 4 != 0:
            fail(f"public key at position {position} must have complete base64 padding/length")
        try:
            raw = base64.b64decode(token, validate=True)
        except (binascii.Error, ValueError):
            fail(f"public key at position {position} is not valid standard base64")
        if base64.b64encode(raw).decode("ascii") != token:
            fail(f"public key at position {position} is not canonical standard base64")
        if len(raw) != UPDATE_PUBLIC_KEY_BYTES:
            fail(
                f"public key at position {position} must decode to "
                f"{UPDATE_PUBLIC_KEY_BYTES} bytes, got {len(raw)}"
            )
        if raw in seen_raw:
            fail(f"duplicate public key at position {position}")
        seen_raw.add(raw)
        keys.append(token)
        fingerprints.append(hashlib.sha256(raw).hexdigest())
    return keys, fingerprints


def parse_config(path: str) -> dict[str, str]:
    if not os.path.isfile(path):
        raise ConfigError(f"config file not found: {path}")
    try:
        with open(path, "r", encoding="utf-8") as handle:
            lines = handle.read().splitlines()
    except (OSError, UnicodeDecodeError) as exc:
        raise ConfigError(f"cannot read config file {path}: {exc}") from exc

    values: dict[str, str] = {}
    for lineno, raw in enumerate(lines, start=1):
        line = raw.split("#", 1)[0].strip()
        if not line:
            continue
        if "=" not in line:
            raise ConfigError(f"malformed line {lineno} in {path}: expected key=value")
        key, value = line.split("=", 1)
        key = key.strip()
        value = value.strip()
        if not key or not VALUE_RE.match(key):
            raise ConfigError(f"malformed key on line {lineno} in {path}: '{key}'")
        if key not in ALLOWED_KEYS:
            raise ConfigError(f"unknown key '{key}' on line {lineno} in {path}")
        if key in values:
            raise ConfigError(f"duplicate key '{key}' on line {lineno} in {path}")
        if key == "update_public_keys":
            parse_update_public_keys(value, lineno=lineno, path=path)
        else:
            _validate_component(key, value)
        values[key] = value

    for key in REQUIRED_KEYS:
        if key not in values:
            raise ConfigError(f"missing required key '{key}' in {path}")
    return values


def resolve_update_auth(config: dict[str, str]) -> tuple[str, list[str], list[str]]:
    """Derive (authenticity mode, public keys, fingerprints) from parsed config."""
    if "update_public_keys" not in config:
        return UPDATE_AUTH_MODE_UNSIGNED, [], []
    keys, fingerprints = parse_update_public_keys(config["update_public_keys"])
    return UPDATE_AUTH_MODE_SIGNED, keys, fingerprints


def validate_version(version: str) -> str:
    if not VERSION_RE.match(version):
        raise ConfigError(f"invalid version '{version}': expected semantic version like 1.2.3")
    return version


def _swift_string_array(values: list[str]) -> str:
    if not values:
        return "[]"
    return "[" + ", ".join(f'"{value}"' for value in values) + "]"


def render_swift(
    version: str,
    owner: str,
    repo: str,
    public_keys: list[str],
    fingerprints: list[str],
    authenticity_mode: str,
) -> str:
    if authenticity_mode == UPDATE_AUTH_MODE_UNSIGNED:
        if public_keys or fingerprints:
            raise ConfigError("unsigned-unkeyed mode must not carry public keys or fingerprints")
    elif authenticity_mode == UPDATE_AUTH_MODE_SIGNED:
        if not public_keys or len(public_keys) != len(fingerprints):
            raise ConfigError("project-signed mode requires parallel public keys and fingerprints")
    else:
        raise ConfigError(f"unknown update authenticity mode '{authenticity_mode}'")

    slug = f"{owner}/{repo}"
    keys_literal = _swift_string_array(public_keys)
    fingerprints_literal = _swift_string_array(fingerprints)
    return (
        "// Generated by Tools/generate-release-config.py from Tools/release-channel.conf. Do not edit.\n"
        "public enum KeyKeyBuildConfig {\n"
        f'    public static let appVersion = "{version}"\n'
        f'    public static let updateChannelOwner = "{owner}"\n'
        f'    public static let updateChannelRepo = "{repo}"\n'
        f'    public static let updateChannelSlug = "{slug}"\n'
        f'    public static let updateChannelAPIURL = "https://api.github.com/repos/{slug}/releases/latest"\n'
        f'    public static let updateChannelPageURL = "https://github.com/{slug}/releases"\n'
        f'    public static let updateChannelDownloadBaseURL = "https://github.com/{slug}/releases/download"\n'
        f'    public static let updateAuthenticityMode = "{authenticity_mode}"\n'
        f"    public static let updatePublicKeysBase64: [String] = {keys_literal}\n"
        f"    public static let updateSigningKeyFingerprints: [String] = {fingerprints_literal}\n"
        f'    public static let updateAuthStatementAssetName = "{UPDATE_AUTH_STATEMENT_ASSET_NAME}"\n'
        "}\n"
    )


def write_atomic(path: str, content: str) -> None:
    directory = os.path.dirname(os.path.abspath(path))
    os.makedirs(directory, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(prefix=".KeyKeyBuildConfig.", suffix=".tmp", dir=directory)
    try:
        with os.fdopen(fd, "w", encoding="utf-8", newline="\n") as handle:
            handle.write(content)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(tmp_path, path)
    except BaseException:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        raise


def _auth_summary(mode: str, fingerprints: list[str]) -> str:
    if mode == UPDATE_AUTH_MODE_SIGNED:
        return f"{mode} ({len(fingerprints)} key(s): {', '.join(fingerprints)})"
    return mode


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Generate KeyKeyBuildConfig.swift from validated release channel config."
    )
    parser.add_argument("--config", required=True, help="Path to release-channel.conf")
    parser.add_argument("--version", required=True, help="Application semantic version")
    parser.add_argument("--output", required=True, help="Path to generated Swift file")
    args = parser.parse_args(argv)

    try:
        validate_version(args.version)
        config = parse_config(args.config)
        authenticity_mode, public_keys, fingerprints = resolve_update_auth(config)
        swift = render_swift(
            args.version,
            config["owner"],
            config["repo"],
            public_keys,
            fingerprints,
            authenticity_mode,
        )
    except ConfigError as exc:
        print(f"[ERROR] {exc}", file=sys.stderr)
        return 1

    try:
        write_atomic(args.output, swift)
    except OSError as exc:
        print(f"[ERROR] failed to write {args.output}: {exc}", file=sys.stderr)
        return 1

    print(
        f"[OK] Generated {args.output} for {config['owner']}/{config['repo']} "
        f"v{args.version} update-auth: {_auth_summary(authenticity_mode, fingerprints)}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
