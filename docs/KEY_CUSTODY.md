# Update Signing Key Custody and Rotation / 更新簽署密鑰保管與輪換

This document describes how maintainers generate, store, pin, use, and rotate the
offline Ed25519 key that signs the `KeyKeyMac-UpdateAuth.json` update authenticity
statement. The tooling is `Tools/release/keykey-update-auth.swift` and uses Apple
CryptoKit (`Curve25519.Signing` + `SHA256`) only. No Apple Developer ID
credentials are required for update authenticity, and independent SHA-256
verification of release artifacts remains required and documented in the release
procedure.

## 1. Key generation (offline) / 離線生成密鑰

Generate the private signing key on an offline macOS workstation, outside the
repository, `dist/`, and `build/`:

```bash
mkdir -p ~/.keykey-release-signing
chmod 0700 ~/.keykey-release-signing
swift Tools/release/keykey-update-auth.swift keygen \
  --key ~/.keykey-release-signing/update-auth.key
```

- The tool creates the key file with mode `0600` (atomic `O_CREAT|O_EXCL`), writes
  exactly 32 raw bytes, and refuses to overwrite an existing file.
- The tool refuses key paths inside the repository root, `dist/`, or `build/`.
- It prints only the public key (`public_key_base64=...`) and the stable,
  lowercase 64-hex `key_fingerprint=...` (along with `key_file=...`); it never
  prints private key bytes.
- The parent directory must already exist; the tool does not create directories
  implicitly.

**Custody rules:**

- The private key must **never** be committed to git, generated inside the
  repository, placed in `dist/` or `build/`, uploaded as a release asset, stored
  in CI secrets, or copied into application preferences/logs.
- Keep at least two offline `backup` copies (for example on encrypted offline
  media or a hardware-backed encrypted volume kept in a separate physical
  location). Label backups with the public key fingerprint, not the key bytes.
- Do not paste the private key into chat, issues, build logs, or shell history
  beyond the single `keygen` invocation.
- The default repository configuration ships **no** pinned public key, which is
  the explicit honest `unsigned-unkeyed` mode: the in-app updater refuses to
  stage or open unverified updates instead of falling back to checksum-only
  trust. Manual verification from the official release page or a build from
  source remains available.

## 2. Fingerprint verification and pinning / 指紋核對與公鑰固定

Derive the fingerprint from the private key file or from a public key:

```bash
swift Tools/release/keykey-update-auth.swift fingerprint \
  --key ~/.keykey-release-signing/update-auth.key

swift Tools/release/keykey-update-auth.swift fingerprint \
  --public-key-base64 <base64-public-key>
```

Both commands print the same lowercase 64-hex SHA-256 fingerprint of the raw
32-byte public key. Confirm that the keygen output and the fingerprint command
agree before pinning the key.

To enable project-signed update authenticity:

1. Put the public key (standard base64, not the private key) into
   `Tools/release-channel.conf` as `update_public_keys=<base64>[,<base64>]`
   (1–2 keys are supported for staged rotation).
2. Rebuild the app so the generated build configuration trusts the pinned key.
   With `update_public_keys` present, the generated
   `updateAuthenticityMode = "project-signed"`; without it, the mode is
   `unsigned-unkeyed`.
3. Never put a private key in `Tools/release-channel.conf` or any generated
   configuration; only public keys belong there.

## 3. Signing a release statement / 簽署發佈聲明

After preparing the installer and `dist/SHA256SUMS.txt` (the manifest must use
the strict `<64 lowercase hex>  <safe asset name>` grammar), sign the canonical
statement:

```bash
swift Tools/release/keykey-update-auth.swift sign \
  --key ~/.keykey-release-signing/update-auth.key \
  --owner example-org \
  --repo ExampleRepo \
  --tag vX.Y.Z \
  --version X.Y.Z \
  --installer-asset KeyKeyMac-X.Y.Z.pkg \
  --sums dist/SHA256SUMS.txt \
  --installer-file dist/KeyKeyMac-X.Y.Z.pkg \
  --output dist/KeyKeyMac-UpdateAuth.json
```

- `--installer-file` is optional; when supplied, the tool confirms the
  installer's SHA-256 matches the manifest entry for the asset before signing.
- The signed payload is the canonical 9-field JSON object (no `signature`, no
  trailing newline). The output file is that object with `"signature"` inserted
  in sorted order plus exactly one trailing newline, and is written atomically
  with mode `0600`.
- `Tools/build-macos.sh --package` removes any stale
  `dist/KeyKeyMac-UpdateAuth.json` alongside old pkg/dmg/checksum artifacts, so
  signing must be redone after a rebuild/repackaging before upload. Tag prefixes
  `X.Y.Z`, `vX.Y.Z`, and `VX.Y.Z` are accepted consistently across release
  discovery, statement parsing, signing, and verification.
- No Apple credentials are needed. Independent SHA-256 verification
  (`shasum -a 256 -c SHA256SUMS.txt`) remains the recommended cross-check for
  people downloading release artifacts.

Verify the produced statement against the public key before publishing:

```bash
swift Tools/release/keykey-update-auth.swift verify \
  --statement dist/KeyKeyMac-UpdateAuth.json \
  --public-key-base64 <base64-public-key> \
  --manifest dist/SHA256SUMS.txt \
  --installer dist/KeyKeyMac-X.Y.Z.pkg \
  --owner example-org \
  --repo ExampleRepo \
  --tag vX.Y.Z \
  --version X.Y.Z
```

`verify` fails closed (exit nonzero with `[ERROR] ...` on stderr) on any
malformed, non-canonical, oversized, unsigned, tampered, wrong-key, or
wrong-binding input. On success it prints
`[OK] Update authenticity statement verified` and the deterministic fingerprint,
tag, version, and installer asset details.

## 4. Staged rotation and revocation / 分階段輪換與撤銷

`Tools/release-channel.conf` accepts 1–2 public keys in `update_public_keys` so
key rotation can be staged without silently invalidating existing installs:

1. **Prepare the new key offline** with `keygen` and record its fingerprint and
   `backup` copies next to the old key.
2. **Dual-key trust window:** add both the old and new public keys to
   `update_public_keys`, then ship a new app build that trusts both keys.
3. **Switch signing:** once users are expected to run the dual-key build, sign
   future releases with the new key only. Old builds in the dual-key window
   accept both keys; new builds accept both keys.
4. **Retire the old key:** in a later app build, remove the old public key from
   `update_public_keys`. Keep the retired private key archived offline for audit
   only, or destroy it according to your custody policy.

**Honest revocation limitations:**

- There is no remote key revocation service, no transparency log, and no online
  key lookup. Proof: verification is entirely offline against build-time pinned
  keys.
- Already-installed old app builds keep trusting the old pinned key until the
  user updates that app; rotating the repository key or publishing a new build
  does not retroactively change an installed copy.
- Unknown or mismatched `key_fingerprint` values always fail closed; no fallback
  key is trusted.
- If a key is suspected compromised, publish a new app build that removes the
  old key from `update_public_keys` and rotate to a fresh offline key. Until
  users install the new build, old builds remain limited to the old trust
  anchor; document the incident honestly.
- Following the dual-key window above means rotation does not silently invalidate
  existing installs; skipping the dual-key step can break updates for users who
  have not yet moved to the new build.

## 5. CI and test hygiene / CI 與測試衛生

- CI and release workflows may verify statements with the public key, but they
  must never hold the private signing key. The private key is not a CI secret
  and must never be committed to the repository.
- Fixture tests generate ephemeral keys in temporary directories at runtime and
  delete them on success or failure; no private key material or real keys are
  committed to the repository or embedded in fixtures.
- Never print or log private key bytes, even in error paths. Tool errors contain
  paths and field diagnostics only.
- Review any key-related change for accidental private key material before
  committing.
