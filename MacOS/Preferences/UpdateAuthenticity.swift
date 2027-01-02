import Foundation
import CryptoKit

// MARK: - Update Authenticity Models & Verifier (Preferences App ONLY — Never in IME!)
//
// Trust model:
// - The detached `KeyKeyMac-UpdateAuth.json` statement is signed with Ed25519
//   (`Curve25519.Signing`) by a project key pinned at build time in
//   `KeyKeyBuildConfig` (1-2 public keys for staged rotation).
// - The canonical statement binds the configured channel owner/repo, tag,
//   version, installer asset name, manifest asset name, and the exact SHA-256
//   digests of the manifest bytes and installer bytes.
// - Builds generated without a pinned key are explicitly `unsigned-unkeyed`:
//   the updater refuses to check, download, stage, or open updates rather than
//   falling back to checksum-only trust.
// - No network access lives in this file; it only parses and verifies bytes
//   already fetched by the bounded updater transport.

// MARK: - Trusted Key & Policy

public struct KeyKeyUpdateAuthKey: Equatable {
    public let rawPublicKey: Data
    public let base64: String
    public let fingerprint: String
    fileprivate let publicKey: Curve25519.Signing.PublicKey

    public init?(base64: String) {
        guard let raw = KeyKeyUpdateAuthStatement.decodeStrictBase64(base64, expectedBytes: 32) else {
            return nil
        }
        guard let parsed = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else {
            return nil
        }
        self.rawPublicKey = raw
        self.base64 = base64
        self.fingerprint = KeyKeyUpdateAuthVerifier.sha256Hex(raw)
        self.publicKey = parsed
    }

    public init?(rawPublicKey raw: Data) {
        guard raw.count == 32 else { return nil }
        guard let parsed = try? Curve25519.Signing.PublicKey(rawRepresentation: raw) else {
            return nil
        }
        self.rawPublicKey = raw
        self.base64 = raw.base64EncodedString()
        self.fingerprint = KeyKeyUpdateAuthVerifier.sha256Hex(raw)
        self.publicKey = parsed
    }

    public static func == (lhs: KeyKeyUpdateAuthKey, rhs: KeyKeyUpdateAuthKey) -> Bool {
        return lhs.rawPublicKey == rhs.rawPublicKey
            && lhs.base64 == rhs.base64
            && lhs.fingerprint == rhs.fingerprint
    }
}

public enum KeyKeyUpdateAuthMode: Equatable {
    case unsignedUnkeyed
    case projectSigned(keys: [KeyKeyUpdateAuthKey])
}

public struct KeyKeyUpdateAuthPolicy: Equatable {
    public let mode: KeyKeyUpdateAuthMode

    public init(mode: KeyKeyUpdateAuthMode) {
        self.mode = mode
    }

    public static func unsignedUnkeyed() -> KeyKeyUpdateAuthPolicy {
        return KeyKeyUpdateAuthPolicy(mode: .unsignedUnkeyed)
    }

    public var isProjectSigned: Bool {
        if case .projectSigned = mode { return true }
        return false
    }

    public var isUnsignedUnkeyed: Bool {
        return !isProjectSigned
    }

    public var trustedKeys: [KeyKeyUpdateAuthKey] {
        if case .projectSigned(let keys) = mode { return keys }
        return []
    }

    /// Builds a project-signed policy from 1-2 standard-base64 raw 32-byte
    /// Ed25519 public keys. Returns nil for malformed, duplicated, or
    /// out-of-range key lists.
    public static func projectSigned(keysBase64: [String]) -> KeyKeyUpdateAuthPolicy? {
        guard keysBase64.count >= 1 && keysBase64.count <= 2 else { return nil }
        var keys: [KeyKeyUpdateAuthKey] = []
        var seenFingerprints = Set<String>()
        for text in keysBase64 {
            guard let key = KeyKeyUpdateAuthKey(base64: text) else { return nil }
            guard seenFingerprints.insert(key.fingerprint).inserted else { return nil }
            keys.append(key)
        }
        return KeyKeyUpdateAuthPolicy(mode: .projectSigned(keys: keys))
    }

    /// Fail-closed policy resolution from generated build configuration
    /// constants. Any malformed, inconsistent, or unsupported configuration
    /// degrades to explicit `unsigned-unkeyed` refusal rather than trusting a
    /// partial key set.
    public static func resolve(
        mode: String,
        keysBase64: [String],
        fingerprints: [String],
        statementAssetName: String
    ) -> KeyKeyUpdateAuthPolicy {
        guard statementAssetName == KeyKeyUpdateAuthStatement.statementAssetName else {
            return .unsignedUnkeyed()
        }
        guard mode == "project-signed" else {
            return .unsignedUnkeyed()
        }
        guard keysBase64.count >= 1,
              keysBase64.count <= 2,
              keysBase64.count == fingerprints.count else {
            return .unsignedUnkeyed()
        }
        var keys: [KeyKeyUpdateAuthKey] = []
        var seenFingerprints = Set<String>()
        for index in keysBase64.indices {
            guard let key = KeyKeyUpdateAuthKey(base64: keysBase64[index]) else {
                return .unsignedUnkeyed()
            }
            guard fingerprints[index] == key.fingerprint else {
                return .unsignedUnkeyed()
            }
            guard seenFingerprints.insert(key.fingerprint).inserted else {
                return .unsignedUnkeyed()
            }
            keys.append(key)
        }
        return KeyKeyUpdateAuthPolicy(mode: .projectSigned(keys: keys))
    }

    public static func buildTime() -> KeyKeyUpdateAuthPolicy {
        return resolve(
            mode: KeyKeyBuildConfig.updateAuthenticityMode,
            keysBase64: KeyKeyBuildConfig.updatePublicKeysBase64,
            fingerprints: KeyKeyBuildConfig.updateSigningKeyFingerprints,
            statementAssetName: KeyKeyBuildConfig.updateAuthStatementAssetName
        )
    }
}

public struct KeyKeyVerifiedAuthenticity: Equatable {
    public let algorithm: String
    public let keyFingerprint: String
    public let keyProvenance: String
    public let statementAssetName: String

    public init(
        algorithm: String,
        keyFingerprint: String,
        keyProvenance: String,
        statementAssetName: String
    ) {
        self.algorithm = algorithm
        self.keyFingerprint = keyFingerprint
        self.keyProvenance = keyProvenance
        self.statementAssetName = statementAssetName
    }

    public static func projectSigned(
        keyFingerprint: String,
        statementAssetName: String = KeyKeyUpdateAuthStatement.statementAssetName
    ) -> KeyKeyVerifiedAuthenticity {
        return KeyKeyVerifiedAuthenticity(
            algorithm: "ed25519",
            keyFingerprint: keyFingerprint,
            keyProvenance: "Ed25519 project key \(keyFingerprint)",
            statementAssetName: statementAssetName
        )
    }
}

// MARK: - Strict Canonical Statement Parser

public enum KeyKeyUpdateAuthStatementError: Error, Equatable {
    case empty
    case oversized(Int)
    case invalidEncoding(String)
    case invalidSyntax(String)
    case missingField(String)
    case duplicateField(String)
    case unexpectedField(String)
    case invalidField(String)

    public var detail: String {
        switch self {
        case .empty:
            return "Update authenticity statement is empty."
        case .oversized(let bytes):
            return "Update authenticity statement is \(bytes) bytes, exceeding the 16384-byte limit."
        case .invalidEncoding(let detail), .invalidSyntax(let detail),
             .missingField(let detail), .duplicateField(let detail),
             .unexpectedField(let detail), .invalidField(let detail):
            return detail
        }
    }
}

public struct KeyKeyUpdateAuthStatement: Equatable {
    public static let statementAssetName = "KeyKeyMac-UpdateAuth.json"
    public static let manifestAssetName = "SHA256SUMS.txt"
    public static let maxStatementBytes = 16_384

    public static let statementFieldOrder: [String] = [
        "algorithm",
        "channel",
        "installer_asset",
        "installer_sha256",
        "key_fingerprint",
        "manifest_asset",
        "manifest_sha256",
        "signature",
        "tag",
        "version"
    ]

    public static let payloadFieldOrder: [String] = [
        "algorithm",
        "channel",
        "installer_asset",
        "installer_sha256",
        "key_fingerprint",
        "manifest_asset",
        "manifest_sha256",
        "tag",
        "version"
    ]

    private static let expectedFieldSet = Set(statementFieldOrder)

    public let algorithm: String
    public let channel: String
    public let installerAsset: String
    public let installerSHA256: String
    public let keyFingerprint: String
    public let manifestAsset: String
    public let manifestSHA256: String
    public let signature: String
    public let tag: String
    public let version: String
    public let signatureData: Data
    public let signedPayload: Data

    public var payloadData: Data { return signedPayload }

    public static func canonicalPayloadString(fields: [String: String]) -> String? {
        return canonicalObjectString(fields: fields, order: payloadFieldOrder)
    }

    public static func canonicalFileString(fields: [String: String]) -> String? {
        guard let object = canonicalObjectString(fields: fields, order: statementFieldOrder) else {
            return nil
        }
        return object + "\n"
    }

    public static func canonicalPayload(fields: [String: String]) -> Data? {
        guard let text = canonicalPayloadString(fields: fields) else { return nil }
        return Data(text.utf8)
    }

    public static func canonicalFile(fields: [String: String]) -> Data? {
        guard let text = canonicalFileString(fields: fields) else { return nil }
        return Data(text.utf8)
    }

    private static func canonicalObjectString(fields: [String: String], order: [String]) -> String? {
        var parts: [String] = []
        parts.reserveCapacity(order.count)
        for key in order {
            guard let value = fields[key] else { return nil }
            parts.append("\"\(key)\":\"\(value)\"")
        }
        return "{" + parts.joined(separator: ",") + "}"
    }

    public init(data: Data) throws {
        let bytes = [UInt8](data)
        if bytes.isEmpty {
            throw KeyKeyUpdateAuthStatementError.empty
        }
        if bytes.count > KeyKeyUpdateAuthStatement.maxStatementBytes {
            throw KeyKeyUpdateAuthStatementError.oversized(bytes.count)
        }
        if bytes.count >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF {
            throw KeyKeyUpdateAuthStatementError.invalidEncoding(
                "Update authenticity statement must not contain a UTF-8 BOM."
            )
        }
        if bytes.contains(0x0D) {
            throw KeyKeyUpdateAuthStatementError.invalidEncoding(
                "Update authenticity statement must use LF line endings only."
            )
        }
        guard String(data: data, encoding: .utf8) != nil else {
            throw KeyKeyUpdateAuthStatementError.invalidEncoding(
                "Update authenticity statement is not valid UTF-8."
            )
        }
        guard bytes.last == 0x0A else {
            throw KeyKeyUpdateAuthStatementError.invalidEncoding(
                "Update authenticity statement must end with a single trailing LF."
            )
        }
        let body = Array(bytes.dropLast())
        if body.isEmpty {
            throw KeyKeyUpdateAuthStatementError.empty
        }
        if body.contains(0x0A) {
            throw KeyKeyUpdateAuthStatementError.invalidEncoding(
                "Update authenticity statement must be a single canonical line."
            )
        }

        let parsed = try KeyKeyUpdateAuthStatement.parseFlatJSONObject(body)
        let fields = parsed.fields

        for key in KeyKeyUpdateAuthStatement.statementFieldOrder {
            guard fields[key] != nil else {
                throw KeyKeyUpdateAuthStatementError.missingField(
                    "Update authenticity statement is missing required field '\(key)'."
                )
            }
        }
        for key in parsed.order {
            guard KeyKeyUpdateAuthStatement.expectedFieldSet.contains(key) else {
                throw KeyKeyUpdateAuthStatementError.unexpectedField(
                    "Update authenticity statement contains unexpected field '\(key)'."
                )
            }
        }

        guard let canonical = KeyKeyUpdateAuthStatement.canonicalFileString(fields: fields),
              Data(canonical.utf8) == data else {
            throw KeyKeyUpdateAuthStatementError.invalidField(
                "Update authenticity statement is not in canonical JSON form."
            )
        }

        guard let algorithm = fields["algorithm"], algorithm == "ed25519" else {
            throw KeyKeyUpdateAuthStatementError.invalidField(
                "Unsupported update authenticity statement algorithm (expected 'ed25519')."
            )
        }
        guard let channel = fields["channel"], KeyKeyUpdateAuthStatement.isValidChannel(channel) else {
            throw KeyKeyUpdateAuthStatementError.invalidField(
                "Invalid update authenticity statement channel field."
            )
        }
        guard let installerAsset = fields["installer_asset"],
              KeyKeyUpdateValidation.isSafeName(installerAsset) else {
            throw KeyKeyUpdateAuthStatementError.invalidField(
                "Invalid update authenticity statement installer_asset field."
            )
        }
        guard let manifestAsset = fields["manifest_asset"],
              manifestAsset == KeyKeyUpdateAuthStatement.manifestAssetName else {
            throw KeyKeyUpdateAuthStatementError.invalidField(
                "Invalid update authenticity statement manifest_asset field."
            )
        }
        guard let tag = fields["tag"], KeyKeyUpdateAuthStatement.isValidTag(tag) else {
            throw KeyKeyUpdateAuthStatementError.invalidField(
                "Invalid update authenticity statement tag field."
            )
        }
        guard let version = fields["version"], KeyKeyUpdateAuthStatement.isValidVersion(version) else {
            throw KeyKeyUpdateAuthStatementError.invalidField(
                "Invalid update authenticity statement version field."
            )
        }
        guard tag == version || tag == "v" + version || tag == "V" + version else {
            throw KeyKeyUpdateAuthStatementError.invalidField(
                "Update authenticity statement tag does not match its version."
            )
        }
        guard let installerSHA = fields["installer_sha256"],
              KeyKeyUpdateAuthStatement.isLowercaseHex64(installerSHA) else {
            throw KeyKeyUpdateAuthStatementError.invalidField(
                "Invalid update authenticity statement installer_sha256 field."
            )
        }
        guard let manifestSHA = fields["manifest_sha256"],
              KeyKeyUpdateAuthStatement.isLowercaseHex64(manifestSHA) else {
            throw KeyKeyUpdateAuthStatementError.invalidField(
                "Invalid update authenticity statement manifest_sha256 field."
            )
        }
        guard let keyFingerprint = fields["key_fingerprint"],
              KeyKeyUpdateAuthStatement.isLowercaseHex64(keyFingerprint) else {
            throw KeyKeyUpdateAuthStatementError.invalidField(
                "Invalid update authenticity statement key_fingerprint field."
            )
        }
        guard let signature = fields["signature"] else {
            throw KeyKeyUpdateAuthStatementError.missingField(
                "Update authenticity statement is missing required field 'signature'."
            )
        }
        guard signature.utf8.count == 88 else {
            throw KeyKeyUpdateAuthStatementError.invalidField(
                "Invalid update authenticity statement signature length (expected 88 base64 characters)."
            )
        }
        guard let signatureData = KeyKeyUpdateAuthStatement.decodeStrictBase64(signature, expectedBytes: 64) else {
            throw KeyKeyUpdateAuthStatementError.invalidField(
                "Invalid update authenticity statement signature encoding."
            )
        }
        guard let payloadText = KeyKeyUpdateAuthStatement.canonicalPayloadString(fields: fields) else {
            throw KeyKeyUpdateAuthStatementError.invalidField(
                "Update authenticity statement signed payload could not be reconstructed."
            )
        }

        self.algorithm = algorithm
        self.channel = channel
        self.installerAsset = installerAsset
        self.installerSHA256 = installerSHA
        self.keyFingerprint = keyFingerprint
        self.manifestAsset = manifestAsset
        self.manifestSHA256 = manifestSHA
        self.signature = signature
        self.tag = tag
        self.version = version
        self.signatureData = signatureData
        self.signedPayload = Data(payloadText.utf8)
    }

    // MARK: Field Validation Helpers

    private static func isLowercaseHex64(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard bytes.count == 64 else { return false }
        for b in bytes {
            let isDigit = b >= 48 && b <= 57
            let isLower = b >= 97 && b <= 102
            if !(isDigit || isLower) { return false }
        }
        return true
    }

    private static func isASCIISafeComponent(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        for b in value.utf8 {
            let isUpper = b >= 65 && b <= 90
            let isLower = b >= 97 && b <= 122
            let isDigit = b >= 48 && b <= 57
            let isPunct = b == 46 || b == 95 || b == 45 // . _ -
            if !(isUpper || isLower || isDigit || isPunct) { return false }
        }
        return true
    }

    private static func isValidChannel(_ value: String) -> Bool {
        let parts = value.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return false }
        return KeyKeyUpdateChannel(owner: parts[0], repo: parts[1]) != nil
    }

    private static func isValidTag(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        if value == "." || value == ".." { return false }
        if value.contains("..") { return false }
        return isASCIISafeComponent(value)
    }

    private static func isValidVersion(_ value: String) -> Bool {
        return KeyKeyUpdateValidation.matchesFullPattern(
            "^[0-9]+\\.[0-9]+\\.[0-9]+([.-][A-Za-z0-9.-]+)?$",
            value
        )
    }

    // MARK: Strict Canonical JSON Scanner

    private struct ParsedFlatObject {
        let fields: [String: String]
        let order: [String]
    }

    private static func readJSONString(_ bytes: [UInt8], _ index: inout Int) throws -> String {
        var out: [UInt8] = []
        while index < bytes.count {
            let b = bytes[index]
            if b == 0x22 { // '"'
                index += 1
                guard let text = String(bytes: out, encoding: .utf8) else {
                    throw KeyKeyUpdateAuthStatementError.invalidEncoding(
                        "Update authenticity statement contains invalid UTF-8."
                    )
                }
                return text
            }
            if b == 0x5C { // '\'
                throw KeyKeyUpdateAuthStatementError.invalidSyntax(
                    "Update authenticity statement contains unsupported JSON escape sequences."
                )
            }
            if b < 0x20 || b >= 0x80 {
                throw KeyKeyUpdateAuthStatementError.invalidSyntax(
                    "Update authenticity statement contains an invalid character; field values must be safe ASCII."
                )
            }
            out.append(b)
            index += 1
        }
        throw KeyKeyUpdateAuthStatementError.invalidSyntax(
            "Update authenticity statement contains an unterminated JSON string."
        )
    }

    private static func parseFlatJSONObject(_ bytes: [UInt8]) throws -> ParsedFlatObject {
        guard bytes.count >= 2, bytes[0] == 0x7B else { // '{'
            throw KeyKeyUpdateAuthStatementError.invalidSyntax(
                "Update authenticity statement must be a JSON object."
            )
        }
        var index = 1
        var fields: [String: String] = [:]
        var order: [String] = []
        if bytes[index] == 0x7D { // '}'
            index += 1
            guard index == bytes.count else {
                throw KeyKeyUpdateAuthStatementError.invalidSyntax(
                    "Update authenticity statement has trailing content after the JSON object."
                )
            }
            return ParsedFlatObject(fields: fields, order: order)
        }
        while true {
            guard index < bytes.count, bytes[index] == 0x22 else {
                throw KeyKeyUpdateAuthStatementError.invalidSyntax(
                    "Update authenticity statement is malformed JSON: expected a quoted field name."
                )
            }
            index += 1
            let key = try readJSONString(bytes, &index)
            guard index < bytes.count, bytes[index] == 0x3A else { // ':'
                throw KeyKeyUpdateAuthStatementError.invalidSyntax(
                    "Update authenticity statement is malformed JSON: expected ':' after field name."
                )
            }
            index += 1
            guard index < bytes.count, bytes[index] == 0x22 else {
                throw KeyKeyUpdateAuthStatementError.invalidSyntax(
                    "Update authenticity statement field '\(key)' must be a JSON string value."
                )
            }
            index += 1
            let value = try readJSONString(bytes, &index)
            if fields[key] != nil {
                throw KeyKeyUpdateAuthStatementError.duplicateField(
                    "Update authenticity statement contains duplicate field '\(key)'."
                )
            }
            fields[key] = value
            order.append(key)
            guard index < bytes.count else {
                throw KeyKeyUpdateAuthStatementError.invalidSyntax(
                    "Update authenticity statement is malformed JSON: unexpected end of object."
                )
            }
            if bytes[index] == 0x2C { // ','
                index += 1
                continue
            }
            if bytes[index] == 0x7D { // '}'
                index += 1
                break
            }
            throw KeyKeyUpdateAuthStatementError.invalidSyntax(
                "Update authenticity statement is malformed JSON: expected ',' or '}'."
            )
        }
        guard index == bytes.count else {
            throw KeyKeyUpdateAuthStatementError.invalidSyntax(
                "Update authenticity statement has trailing content after the JSON object."
            )
        }
        return ParsedFlatObject(fields: fields, order: order)
    }

    fileprivate static func decodeStrictBase64(_ text: String, expectedBytes: Int) -> Data? {
        let bytes = Array(text.utf8)
        guard !bytes.isEmpty, bytes.count % 4 == 0 else { return nil }
        var sawPadding = false
        var paddingCount = 0
        for (index, b) in bytes.enumerated() {
            let isAlpha = (b >= 65 && b <= 90)
                || (b >= 97 && b <= 122)
                || (b >= 48 && b <= 57)
                || b == 43 || b == 47
            if b == 61 { // '='
                if index < bytes.count - 2 { return nil }
                sawPadding = true
                paddingCount += 1
                if paddingCount > 2 { return nil }
            } else {
                if sawPadding { return nil }
                if !isAlpha { return nil }
            }
        }
        guard let decoded = Data(base64Encoded: text, options: []) else { return nil }
        guard decoded.base64EncodedString() == text else { return nil }
        guard decoded.count == expectedBytes else { return nil }
        return decoded
    }
}

// MARK: - Verifier

public enum KeyKeyUpdateAuthVerifier {
    public static func sha256Hex(_ data: Data) -> String {
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Parses, authenticates (pinned key fingerprint + Ed25519 signature), and
    /// checks the channel/tag/version/asset bindings of a statement. Does not
    /// require the manifest or installer bytes (use the digest helpers or the
    /// combined `verify` afterwards).
    public static func verifyStatement(
        statementData: Data,
        policy: KeyKeyUpdateAuthPolicy,
        channelSlug: String,
        tag: String,
        version: String,
        installerAssetName: String,
        manifestAssetName: String = KeyKeyUpdateAuthStatement.manifestAssetName
    ) -> Result<(statement: KeyKeyUpdateAuthStatement, authenticity: KeyKeyVerifiedAuthenticity), KeyKeyUpdateFailure> {
        guard policy.isProjectSigned, !policy.trustedKeys.isEmpty else {
            return .failure(.unsignedBuild(
                "Update authenticity cannot be confirmed because this build has no pinned project key (unsigned-unkeyed mode)."
            ))
        }
        if statementData.isEmpty {
            return .failure(.missingAuthenticity("Update authenticity statement is empty."))
        }
        if statementData.count > KeyKeyUpdateAuthStatement.maxStatementBytes {
            return .failure(.invalidAuthenticity(
                "Update authenticity statement exceeds the 16384-byte size limit."
            ))
        }

        let statement: KeyKeyUpdateAuthStatement
        do {
            statement = try KeyKeyUpdateAuthStatement(data: statementData)
        } catch let error as KeyKeyUpdateAuthStatementError {
            if case .empty = error {
                return .failure(.missingAuthenticity(error.detail))
            }
            return .failure(.invalidAuthenticity(error.detail))
        } catch {
            return .failure(.invalidAuthenticity("Malformed update authenticity statement."))
        }

        guard let key = policy.trustedKeys.first(where: { $0.fingerprint == statement.keyFingerprint }) else {
            return .failure(.invalidAuthenticity(
                "Update authenticity statement key fingerprint is not pinned by this build."
            ))
        }
        guard key.publicKey.isValidSignature(statement.signatureData, for: statement.signedPayload) else {
            return .failure(.invalidAuthenticity(
                "Ed25519 signature verification failed for the update authenticity statement."
            ))
        }
        guard statement.algorithm == "ed25519" else {
            return .failure(.invalidAuthenticity(
                "Unsupported update authenticity statement algorithm (expected 'ed25519')."
            ))
        }
        guard statement.channel == channelSlug else {
            return .failure(.invalidAuthenticity(
                "Update authenticity statement channel does not match the configured release channel."
            ))
        }
        guard statement.tag == tag else {
            return .failure(.invalidAuthenticity(
                "Update authenticity statement tag does not match the release tag."
            ))
        }
        guard statement.version == version else {
            return .failure(.invalidAuthenticity(
                "Update authenticity statement version does not match the release version."
            ))
        }
        guard statement.installerAsset == installerAssetName else {
            return .failure(.invalidAuthenticity(
                "Update authenticity statement installer asset does not match the selected installer."
            ))
        }
        guard statement.manifestAsset == manifestAssetName else {
            return .failure(.invalidAuthenticity(
                "Update authenticity statement manifest asset does not match SHA256SUMS.txt."
            ))
        }

        let authenticity = KeyKeyVerifiedAuthenticity.projectSigned(keyFingerprint: key.fingerprint)
        return .success((statement: statement, authenticity: authenticity))
    }

    /// Metadata/download-stage helper returning only the verified provenance.
    public static func verifyBindingsOnly(
        statementData: Data,
        policy: KeyKeyUpdateAuthPolicy,
        channelSlug: String,
        tag: String,
        version: String,
        installerAssetName: String,
        manifestAssetName: String = KeyKeyUpdateAuthStatement.manifestAssetName
    ) -> Result<KeyKeyVerifiedAuthenticity, KeyKeyUpdateFailure> {
        switch verifyStatement(
            statementData: statementData,
            policy: policy,
            channelSlug: channelSlug,
            tag: tag,
            version: version,
            installerAssetName: installerAssetName,
            manifestAssetName: manifestAssetName
        ) {
        case .success(let pair):
            return .success(pair.authenticity)
        case .failure(let failure):
            return .failure(failure)
        }
    }

    public static func verifyManifestDigest(
        statement: KeyKeyUpdateAuthStatement,
        manifestData: Data
    ) -> Result<Void, KeyKeyUpdateFailure> {
        let actual = sha256Hex(manifestData)
        guard actual == statement.manifestSHA256 else {
            return .failure(.invalidAuthenticity(
                "SHA-256 of SHA256SUMS.txt does not match the signed authenticity statement."
            ))
        }
        return .success(())
    }

    public static func verifyManifestInstallerDigest(
        statement: KeyKeyUpdateAuthStatement,
        manifestInstallerDigest: String
    ) -> Result<Void, KeyKeyUpdateFailure> {
        guard manifestInstallerDigest == statement.installerSHA256 else {
            return .failure(.invalidAuthenticity(
                "SHA256SUMS.txt installer digest does not match the signed authenticity statement."
            ))
        }
        return .success(())
    }

    public static func verifyInstallerDigest(
        statement: KeyKeyUpdateAuthStatement,
        installerData: Data
    ) -> Result<String, KeyKeyUpdateFailure> {
        let actual = sha256Hex(installerData)
        guard actual == statement.installerSHA256 else {
            return .failure(.checksumMismatch(expected: statement.installerSHA256, actual: actual))
        }
        return .success(actual)
    }

    /// Complete fail-closed verification of statement, manifest digest, manifest
    /// grammar/binding, and (when provided) installer bytes.
    public static func verify(
        statementData: Data,
        policy: KeyKeyUpdateAuthPolicy,
        channelSlug: String,
        tag: String,
        version: String,
        installerAssetName: String,
        manifestData: Data,
        installerData: Data?,
        manifestAssetName: String = KeyKeyUpdateAuthStatement.manifestAssetName
    ) -> Result<KeyKeyVerifiedAuthenticity, KeyKeyUpdateFailure> {
        let statement: KeyKeyUpdateAuthStatement
        let authenticity: KeyKeyVerifiedAuthenticity
        switch verifyStatement(
            statementData: statementData,
            policy: policy,
            channelSlug: channelSlug,
            tag: tag,
            version: version,
            installerAssetName: installerAssetName,
            manifestAssetName: manifestAssetName
        ) {
        case .success(let pair):
            statement = pair.statement
            authenticity = pair.authenticity
        case .failure(let failure):
            return .failure(failure)
        }

        if case .failure(let failure) = verifyManifestDigest(statement: statement, manifestData: manifestData) {
            return .failure(failure)
        }

        let manifestInstallerDigest: String
        switch KeyKeyChecksumManifest.digest(for: installerAssetName, from: manifestData) {
        case .success(let digest):
            manifestInstallerDigest = digest
        case .failure(let failure):
            return .failure(failure)
        }

        if case .failure(let failure) = verifyManifestInstallerDigest(
            statement: statement,
            manifestInstallerDigest: manifestInstallerDigest
        ) {
            return .failure(failure)
        }

        if let installerData = installerData {
            if case .failure(let failure) = verifyInstallerDigest(statement: statement, installerData: installerData) {
                return .failure(failure)
            }
        }
        return .success(authenticity)
    }
}
