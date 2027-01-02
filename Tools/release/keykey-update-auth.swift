#!/usr/bin/env swift
// Offline Ed25519 update-authenticity tooling for KeyKeyMac releases.
//
// Commands:
//   keygen      Generate a new signing key file (0600, outside repo/dist/build)
//   fingerprint Derive the stable lowercase SHA-256 fingerprint of a key
//   sign        Sign the canonical KeyKeyMac-UpdateAuth.json statement
//   verify      Verify a statement, manifest, and installer fail-closed
//
// CryptoKit (Curve25519.Signing + SHA256) only. No third-party dependencies.

import Foundation
import CryptoKit
import Darwin

struct ToolError: Error, CustomStringConvertible {
    let message: String
    var description: String { message }
    init(_ message: String) { self.message = message }
}

func fail(_ message: String) -> ToolError { ToolError(message) }

let statementAssetName = "KeyKeyMac-UpdateAuth.json"
let manifestAssetName = "SHA256SUMS.txt"
let maxStatementBytes = 16_384
let maxManifestBytes = 1_048_576

// Lexicographic field order in the canonical statement file.
let statementFieldOrder = [
    "algorithm",
    "channel",
    "installer_asset",
    "installer_sha256",
    "key_fingerprint",
    "manifest_asset",
    "manifest_sha256",
    "signature",
    "tag",
    "version",
]
// Signed payload fields: the same order without "signature".
let payloadFieldOrder = [
    "algorithm",
    "channel",
    "installer_asset",
    "installer_sha256",
    "key_fingerprint",
    "manifest_asset",
    "manifest_sha256",
    "tag",
    "version",
]
let expectedStatementFields = Set(statementFieldOrder)

// MARK: - Small helpers

func lowercaseHex(_ bytes: [UInt8]) -> String {
    let digits: [UInt8] = Array("0123456789abcdef".utf8)
    var out: [UInt8] = []
    out.reserveCapacity(bytes.count * 2)
    for b in bytes {
        out.append(digits[Int(b >> 4)])
        out.append(digits[Int(b & 0x0F)])
    }
    return String(decoding: out, as: UTF8.self)
}

func sha256Hex(_ data: Data) -> String {
    return lowercaseHex(Array(SHA256.hash(data: data)))
}

func fingerprintHex(_ rawPublicKey: Data) -> String {
    return lowercaseHex(Array(SHA256.hash(data: rawPublicKey)))
}

func errnoDescription() -> String {
    return String(cString: strerror(errno))
}

func expandTilde(_ path: String) -> String {
    if path == "~" { return NSHomeDirectory() }
    if path.hasPrefix("~/") { return NSHomeDirectory() + String(path.dropFirst(1)) }
    return path
}

func pathExists(_ path: String) -> Bool {
    return FileManager.default.fileExists(atPath: path)
}

func isDirectory(_ path: String) -> Bool {
    var isDir: ObjCBool = false
    let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDir)
    return exists && isDir.boolValue
}

func isRegularFile(_ path: String) -> Bool {
    guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
          let type = attrs[.type] as? FileAttributeType else {
        return false
    }
    return type == .typeRegular
}

func isLowerHex64(_ value: String) -> Bool {
    let bytes = Array(value.utf8)
    guard bytes.count == 64 else { return false }
    for b in bytes {
        let isDigit = b >= 48 && b <= 57
        let isLower = b >= 97 && b <= 102
        if !(isDigit || isLower) { return false }
    }
    return true
}

func isASCIISafeComponent(_ value: String) -> Bool {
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

func isValidOwnerRepoComponent(_ value: String) -> Bool {
    guard !value.isEmpty else { return false }
    if value == "." || value == ".." { return false }
    if value.contains("..") { return false }
    if value.hasPrefix(".") || value.hasPrefix("-") { return false }
    if value.contains("/") || value.contains("\\") { return false }
    return isASCIISafeComponent(value)
}

func isSafeAssetName(_ value: String) -> Bool {
    guard !value.isEmpty else { return false }
    if value == "." || value == ".." { return false }
    if value.contains("..") { return false }
    if value.contains("/") || value.contains("\\") { return false }
    for b in value.utf8 {
        let isUpper = b >= 65 && b <= 90
        let isLower = b >= 97 && b <= 122
        let isDigit = b >= 48 && b <= 57
        let isPunct = b == 46 || b == 95 || b == 43 || b == 45 // . _ + -
        if !(isUpper || isLower || isDigit || isPunct) { return false }
    }
    return true
}

func isValidVersion(_ value: String) -> Bool {
    guard !value.isEmpty else { return false }
    let pattern = "\\A[0-9]+\\.[0-9]+\\.[0-9]+([.-][A-Za-z0-9.-]+)?\\z"
    guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
    let range = NSRange(value.startIndex..<value.endIndex, in: value)
    guard let match = regex.firstMatch(in: value, options: [], range: range) else { return false }
    return match.range == range
}

func isValidTag(_ value: String) -> Bool {
    guard !value.isEmpty else { return false }
    if value == "." || value == ".." { return false }
    if value.contains("..") { return false }
    return isASCIISafeComponent(value)
}

func splitChannel(_ value: String) -> (owner: String, repo: String)? {
    let parts = value.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    guard parts.count == 2 else { return nil }
    guard isValidOwnerRepoComponent(parts[0]), isValidOwnerRepoComponent(parts[1]) else { return nil }
    return (parts[0], parts[1])
}

func decodeStrictBase64(_ text: String, expectedBytes: Int, label: String) throws -> Data {
    let bytes = Array(text.utf8)
    guard !bytes.isEmpty else { throw fail("\(label): base64 value is empty") }
    guard bytes.count % 4 == 0 else {
        throw fail("\(label): expected standard base64 with padding (length must be a multiple of 4)")
    }
    var sawPadding = false
    var paddingCount = 0
    for (index, b) in bytes.enumerated() {
        let isAlpha = (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || (b >= 48 && b <= 57) || b == 43 || b == 47
        if b == 61 { // '='
            if index < bytes.count - 2 { throw fail("\(label): invalid base64 padding position") }
            sawPadding = true
            paddingCount += 1
            if paddingCount > 2 { throw fail("\(label): too many base64 padding characters") }
        } else {
            if sawPadding { throw fail("\(label): unexpected character after base64 padding") }
            if !isAlpha { throw fail("\(label): invalid base64 character (standard alphabet only)") }
        }
    }
    guard let decoded = Data(base64Encoded: text, options: []) else {
        throw fail("\(label): invalid standard base64 value")
    }
    guard decoded.base64EncodedString() == text else {
        throw fail("\(label): non-canonical base64 encoding (padding or alphabet mismatch)")
    }
    guard decoded.count == expectedBytes else {
        throw fail("\(label): decoded \(decoded.count) bytes, expected \(expectedBytes)")
    }
    return decoded
}

// MARK: - Path safety guards

func detectRepoRoots() -> [String] {
    var roots = Set<String>()
    let candidates: [String] = [#filePath, CommandLine.arguments[0]]
    for candidate in candidates {
        let resolved = URL(fileURLWithPath: candidate).standardizedFileURL.path
        let parts = resolved.split(separator: "/").map(String.init)
        if parts.count >= 4 {
            let tail = Array(parts.suffix(3))
            if tail == ["Tools", "release", "keykey-update-auth.swift"] {
                let rootParts = Array(parts.dropLast(3))
                if !rootParts.isEmpty {
                    roots.insert("/" + rootParts.joined(separator: "/"))
                }
            }
        }
    }
    let cwd = FileManager.default.currentDirectoryPath
    let marker = URL(fileURLWithPath: cwd)
        .appendingPathComponent("Tools")
        .appendingPathComponent("release")
        .appendingPathComponent("keykey-update-auth.swift")
        .path
    if FileManager.default.fileExists(atPath: marker) {
        roots.insert(URL(fileURLWithPath: cwd).standardizedFileURL.path)
    }
    return Array(roots).map { URL(fileURLWithPath: $0).standardizedFileURL.path }
}

/// Resolve a user-supplied path lexically and through existing symlinks so the
/// repository/dist/build guards cannot be bypassed with `..` or symlinks.
func canonicalGuardPaths(_ rawPath: String) -> [String] {
    let expanded = expandTilde(rawPath)
    let stdURL = URL(fileURLWithPath: expanded).standardizedFileURL
    var paths = [stdURL.path]
    paths.append(URL(fileURLWithPath: expanded).resolvingSymlinksInPath().path)
    let parent = stdURL.deletingLastPathComponent()
    let resolvedParent = parent.resolvingSymlinksInPath()
    paths.append(resolvedParent.appendingPathComponent(stdURL.lastPathComponent).standardizedFileURL.path)
    return Array(Set(paths))
}

/// Refuse private-key paths inside the repository root or any dist/build directory.
func validatedPrivateKeyPath(_ rawPath: String, label: String = "key path") throws -> String {
    let expanded = expandTilde(rawPath)
    guard !expanded.isEmpty else { throw fail("\(label) is empty") }
    let candidates = canonicalGuardPaths(rawPath)
    let roots = detectRepoRoots()
    for candidate in candidates {
        let components = candidate.lowercased().split(separator: "/").map(String.init)
        for component in components {
            if component == "dist" || component == "build" {
                throw fail("refusing \(label) inside a dist/ or build/ directory: \(rawPath)")
            }
        }
        for root in roots {
            if candidate == root || candidate.hasPrefix(root + "/") {
                throw fail("refusing \(label) inside the repository root: \(rawPath)")
            }
        }
    }
    return URL(fileURLWithPath: expanded).standardizedFileURL.path
}

// MARK: - Bounded file I/O

func readBoundedFile(path: String, maxBytes: Int, label: String) throws -> Data {
    guard pathExists(path) else { throw fail("\(label) not found: \(path)") }
    guard isRegularFile(path) else { throw fail("\(label) is not a regular file: \(path)") }
    if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
       let size = attrs[.size] as? NSNumber,
       size.intValue > maxBytes {
        throw fail("\(label) exceeds maximum size of \(maxBytes) bytes: \(path)")
    }
    let data: Data
    do {
        data = try Data(contentsOf: URL(fileURLWithPath: path))
    } catch {
        throw fail("cannot read \(label): \(path)")
    }
    if data.isEmpty { throw fail("\(label) is empty: \(path)") }
    if data.count > maxBytes {
        throw fail("\(label) exceeds maximum size of \(maxBytes) bytes: \(path)")
    }
    return data
}

func sha256FileHex(path: String, label: String) throws -> String {
    guard pathExists(path) else { throw fail("\(label) not found: \(path)") }
    guard isRegularFile(path) else { throw fail("\(label) is not a regular file: \(path)") }
    let handle: FileHandle
    do {
        handle = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
    } catch {
        throw fail("cannot open \(label): \(path)")
    }
    defer { try? handle.close() }
    var hasher = SHA256()
    while true {
        let chunk: Data?
        do {
            chunk = try handle.read(upToCount: 1_048_576)
        } catch {
            throw fail("cannot read \(label): \(path)")
        }
        guard let data = chunk else { break }
        if data.isEmpty { break }
        hasher.update(data: data)
    }
    let digest = hasher.finalize()
    return lowercaseHex(Array(digest))
}

func writeAll(fd: Int32, data: Data) throws {
    try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
        guard let base = buffer.baseAddress else { return }
        var written = 0
        while written < buffer.count {
            let result = Darwin.write(fd, base + written, buffer.count - written)
            if result < 0 {
                if errno == EINTR { continue }
                throw fail("write failed: \(errnoDescription())")
            }
            if result == 0 { throw fail("short write") }
            written += result
        }
    }
}

func writeNewKeyFile(path: String, data: Data) throws {
    let fd = path.withCString { Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL, mode_t(0o600)) }
    if fd < 0 {
        if errno == EEXIST { throw fail("refusing to overwrite existing key file: \(path)") }
        throw fail("cannot create key file at \(path): \(errnoDescription())")
    }
    var fdClosed = false
    var success = false
    defer {
        if !fdClosed { _ = close(fd) }
        if !success { path.withCString { _ = unlink($0) } }
    }
    try writeAll(fd: fd, data: data)
    guard fsync(fd) == 0 else { throw fail("failed to flush key file: \(errnoDescription())") }
    let closeResult = close(fd)
    fdClosed = true
    guard closeResult == 0 else { throw fail("failed to close key file: \(errnoDescription())") }
    guard path.withCString({ chmod($0, mode_t(0o600)) }) == 0 else {
        throw fail("failed to set key file permissions to 0600: \(errnoDescription())")
    }
    success = true
}

func writeFileAtomically(path: String, data: Data, mode: mode_t = 0o600) throws {
    let stdURL = URL(fileURLWithPath: path).standardizedFileURL
    let finalPath = stdURL.path
    let parent = stdURL.deletingLastPathComponent().path
    guard isDirectory(parent) else { throw fail("output directory does not exist: \(parent)") }
    if pathExists(finalPath) && isDirectory(finalPath) {
        throw fail("output path is a directory: \(finalPath)")
    }
    let tempName = ".\(stdURL.lastPathComponent).tmp-\(getpid())-\(UUID().uuidString)"
    let tempPath = URL(fileURLWithPath: parent).appendingPathComponent(tempName).path
    let fd = tempPath.withCString { Darwin.open($0, O_WRONLY | O_CREAT | O_EXCL, mode) }
    guard fd >= 0 else {
        throw fail("cannot create temporary output file in \(parent): \(errnoDescription())")
    }
    var fdClosed = false
    var renamed = false
    defer {
        if !fdClosed { _ = close(fd) }
        if !renamed { tempPath.withCString { _ = unlink($0) } }
    }
    try writeAll(fd: fd, data: data)
    guard fsync(fd) == 0 else { throw fail("failed to flush output file: \(errnoDescription())") }
    let closeResult = close(fd)
    fdClosed = true
    guard closeResult == 0 else { throw fail("failed to close output file: \(errnoDescription())") }
    guard tempPath.withCString({ chmod($0, mode) }) == 0 else {
        throw fail("failed to set output file permissions: \(errnoDescription())")
    }
    let renameResult = tempPath.withCString { oldPtr in
        finalPath.withCString { newPtr in Darwin.rename(oldPtr, newPtr) }
    }
    guard renameResult == 0 else { throw fail("cannot move output file into place: \(errnoDescription())") }
    renamed = true
}

// MARK: - Keys

func loadPrivateKey(path: String) throws -> (key: Curve25519.Signing.PrivateKey, publicRaw: Data, fingerprint: String) {
    let validatedPath = try validatedPrivateKeyPath(path, label: "private key path")
    guard pathExists(validatedPath) else { throw fail("private key file not found: \(path)") }
    guard isRegularFile(validatedPath) else { throw fail("private key path is not a regular file: \(path)") }
    if let attrs = try? FileManager.default.attributesOfItem(atPath: validatedPath),
       let size = attrs[.size] as? NSNumber,
       size.intValue != 32 {
        throw fail("private key file must contain exactly 32 raw bytes: \(path)")
    }
    let data: Data
    do {
        data = try Data(contentsOf: URL(fileURLWithPath: validatedPath))
    } catch {
        throw fail("cannot read private key file: \(path)")
    }
    guard data.count == 32 else { throw fail("private key file must contain exactly 32 raw bytes: \(path)") }
    let key: Curve25519.Signing.PrivateKey
    do {
        key = try Curve25519.Signing.PrivateKey(rawRepresentation: data)
    } catch {
        throw fail("private key file does not contain a valid Ed25519 key: \(path)")
    }
    let publicRaw = key.publicKey.rawRepresentation
    guard publicRaw.count == 32 else { throw fail("derived public key has unexpected length") }
    return (key, publicRaw, fingerprintHex(publicRaw))
}

func loadPublicKeyFromBase64(_ base64: String, label: String = "--public-key-base64") throws -> (key: Curve25519.Signing.PublicKey, raw: Data, fingerprint: String) {
    let raw = try decodeStrictBase64(base64, expectedBytes: 32, label: label)
    let key: Curve25519.Signing.PublicKey
    do {
        key = try Curve25519.Signing.PublicKey(rawRepresentation: raw)
    } catch {
        throw fail("\(label): not a valid Ed25519 public key")
    }
    return (key, raw, fingerprintHex(raw))
}

func loadPublicKeyFromFile(path: String) throws -> (key: Curve25519.Signing.PublicKey, raw: Data, fingerprint: String) {
    guard pathExists(path) else { throw fail("public key file not found: \(path)") }
    guard isRegularFile(path) else { throw fail("public key path is not a regular file: \(path)") }
    if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
       let size = attrs[.size] as? NSNumber,
       size.intValue > 4_096 {
        throw fail("public key file is too large: \(path)")
    }
    let data: Data
    do {
        data = try Data(contentsOf: URL(fileURLWithPath: path))
    } catch {
        throw fail("cannot read public key file: \(path)")
    }
    if data.count == 32 {
        let key: Curve25519.Signing.PublicKey
        do {
            key = try Curve25519.Signing.PublicKey(rawRepresentation: data)
        } catch {
            throw fail("public key file does not contain a valid Ed25519 public key: \(path)")
        }
        return (key, data, fingerprintHex(data))
    }
    guard let text = String(data: data, encoding: .utf8) else {
        throw fail("public key file must contain 32 raw bytes or standard base64 text: \(path)")
    }
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    return try loadPublicKeyFromBase64(trimmed, label: "--public-key-file")
}

// MARK: - Manifest grammar (matches the app's strict practical grammar)

func parseManifest(_ data: Data) throws -> [String: String] {
    let bytes = [UInt8](data)
    guard bytes.count <= maxManifestBytes else {
        throw fail("manifest exceeds maximum size of \(maxManifestBytes) bytes")
    }
    guard !bytes.isEmpty else { throw fail("manifest is empty") }
    if bytes.count >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF {
        throw fail("manifest must not contain a UTF-8 BOM")
    }
    if bytes.contains(0x0D) {
        throw fail("manifest must use LF line endings (CR is not allowed)")
    }
    guard let text = String(data: data, encoding: .utf8) else {
        throw fail("manifest is not valid UTF-8")
    }

    var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    if let last = lines.last, last.isEmpty { lines.removeLast() }
    guard !lines.isEmpty else { throw fail("manifest is empty") }

    var entries: [String: String] = [:]
    for line in lines {
        if line.isEmpty || line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw fail("manifest contains an empty or whitespace-only line")
        }
        let lineBytes = Array(line.utf8)
        guard lineBytes.count > 66 else {
            throw fail("manifest contains a malformed entry")
        }
        let digestBytes = Array(lineBytes[0..<64])
        guard let digest = String(bytes: digestBytes, encoding: .utf8), isLowerHex64(digest) else {
            throw fail("manifest contains a malformed digest (expected 64 lowercase hex characters)")
        }
        guard lineBytes[64] == 32 && lineBytes[65] == 32 else {
            throw fail("manifest entries must use exactly two spaces as separator")
        }
        guard let name = String(bytes: lineBytes[66...], encoding: .utf8), isSafeAssetName(name) else {
            throw fail("manifest contains an unsafe filename")
        }
        if entries[name] != nil {
            throw fail("manifest contains duplicate entries for '\(name)'")
        }
        entries[name] = digest
    }
    guard !entries.isEmpty else { throw fail("manifest is empty") }
    return entries
}

// MARK: - Strict canonical statement JSON

struct ParsedStatement {
    let fields: [String: String]
    let order: [String]
}

func readJSONString(_ bytes: [UInt8], _ index: inout Int) throws -> String {
    var out: [UInt8] = []
    while index < bytes.count {
        let b = bytes[index]
        if b == 0x22 { // '"'
            index += 1
            return String(decoding: out, as: UTF8.self)
        }
        if b == 0x5C { // '\'
            throw fail("statement contains unsupported JSON escape sequences")
        }
        if b < 0x20 || b >= 0x80 {
            throw fail("statement contains an invalid character; all field values must be safe ASCII")
        }
        out.append(b)
        index += 1
    }
    throw fail("statement contains an unterminated JSON string")
}

func parseFlatJSONObject(_ bytes: [UInt8]) throws -> ParsedStatement {
    guard bytes.count >= 2, bytes[0] == 0x7B else {
        throw fail("statement must be a JSON object")
    }
    var index = 1
    var fields: [String: String] = [:]
    var order: [String] = []
    if bytes[index] == 0x7D { // '}'
        index += 1
        guard index == bytes.count else { throw fail("statement has trailing content after the JSON object") }
        return ParsedStatement(fields: fields, order: order)
    }
    while true {
        guard index < bytes.count, bytes[index] == 0x22 else {
            throw fail("statement is malformed JSON: expected a quoted field name")
        }
        index += 1
        let key = try readJSONString(bytes, &index)
        guard index < bytes.count, bytes[index] == 0x3A else { // ':'
            throw fail("statement is malformed JSON: expected ':' after field name")
        }
        index += 1
        guard index < bytes.count, bytes[index] == 0x22 else {
            throw fail("statement field '\(key)' must be a JSON string value")
        }
        index += 1
        let value = try readJSONString(bytes, &index)
        if fields[key] != nil {
            throw fail("statement contains duplicate field '\(key)'")
        }
        fields[key] = value
        order.append(key)
        guard index < bytes.count else {
            throw fail("statement is malformed JSON: unexpected end of object")
        }
        if bytes[index] == 0x2C { // ','
            index += 1
            continue
        }
        if bytes[index] == 0x7D { // '}'
            index += 1
            break
        }
        throw fail("statement is malformed JSON: expected ',' or '}'")
    }
    guard index == bytes.count else {
        throw fail("statement has trailing content after the JSON object")
    }
    return ParsedStatement(fields: fields, order: order)
}

func canonicalObjectString(fields: [String: String], order: [String]) -> String {
    var parts: [String] = []
    parts.reserveCapacity(order.count)
    for key in order {
        let value = fields[key] ?? ""
        parts.append("\"\(key)\":\"\(value)\"")
    }
    return "{" + parts.joined(separator: ",") + "}"
}

func canonicalPayloadString(fields: [String: String]) -> String {
    return canonicalObjectString(fields: fields, order: payloadFieldOrder)
}

func canonicalStatementString(fields: [String: String]) -> String {
    return canonicalObjectString(fields: fields, order: statementFieldOrder)
}

// MARK: - Argument parsing

func parseOptions(_ args: [String], allowed: Set<String>) throws -> [String: String] {
    var options: [String: String] = [:]
    var index = 0
    while index < args.count {
        let token = args[index]
        guard token.hasPrefix("--") else {
            throw fail("unexpected argument '\(token)'")
        }
        guard allowed.contains(token) else {
            throw fail("unknown option '\(token)'")
        }
        guard options[token] == nil else {
            throw fail("duplicate option '\(token)'")
        }
        guard index + 1 < args.count else {
            throw fail("missing value for option '\(token)'")
        }
        let value = args[index + 1]
        if value.hasPrefix("--") {
            throw fail("missing value for option '\(token)'")
        }
        options[token] = value
        index += 2
    }
    return options
}

func requiredOption(_ options: [String: String], _ name: String) throws -> String {
    guard let value = options[name], !value.isEmpty else {
        throw fail("missing required option \(name)")
    }
    return value
}

func validateVersionArgument(_ value: String) throws {
    guard isValidVersion(value) else {
        throw fail("invalid version '\(value)': expected semantic version like 1.2.3")
    }
}

func validateTagArgument(_ value: String) throws {
    guard isValidTag(value) else {
        throw fail("invalid tag '\(value)': expected a safe tag like v1.2.3")
    }
}

func validateOwnerRepoArguments(owner: String, repo: String) throws {
    guard isValidOwnerRepoComponent(owner) else {
        throw fail("invalid owner '\(owner)'")
    }
    guard isValidOwnerRepoComponent(repo) else {
        throw fail("invalid repo '\(repo)'")
    }
}

// MARK: - keygen

func runKeygen(args: [String]) throws {
    let options = try parseOptions(args, allowed: ["--key"])
    let rawPath = try requiredOption(options, "--key")
    let keyPath = try validatedPrivateKeyPath(rawPath, label: "key path")
    let parent = URL(fileURLWithPath: keyPath).deletingLastPathComponent().path
    guard isDirectory(parent) else {
        throw fail("parent directory does not exist for key path: \(parent)")
    }
    guard !pathExists(keyPath) else {
        throw fail("refusing to overwrite existing key file: \(keyPath)")
    }
    let key = Curve25519.Signing.PrivateKey()
    let privateRaw = key.rawRepresentation
    guard privateRaw.count == 32 else { throw fail("unexpected generated private key length") }
    let publicRaw = key.publicKey.rawRepresentation
    guard publicRaw.count == 32 else { throw fail("unexpected generated public key length") }
    try writeNewKeyFile(path: keyPath, data: privateRaw)
    let publicBase64 = publicRaw.base64EncodedString()
    let fingerprint = fingerprintHex(publicRaw)
    print("[OK] Generated Ed25519 update signing key")
    print("key_file=\(keyPath)")
    print("public_key_base64=\(publicBase64)")
    print("key_fingerprint=\(fingerprint)")
}

// MARK: - fingerprint

func runFingerprint(args: [String]) throws {
    let options = try parseOptions(args, allowed: ["--key", "--public-key-base64", "--public-key-file"])
    let provided = [options["--key"], options["--public-key-base64"], options["--public-key-file"]].compactMap { $0 }.count
    guard provided == 1 else {
        throw fail("provide exactly one of --key, --public-key-base64, or --public-key-file")
    }
    let fingerprint: String
    if let keyPath = options["--key"] {
        fingerprint = try loadPrivateKey(path: keyPath).fingerprint
    } else if let base64 = options["--public-key-base64"] {
        fingerprint = try loadPublicKeyFromBase64(base64).fingerprint
    } else if let publicPath = options["--public-key-file"] {
        fingerprint = try loadPublicKeyFromFile(path: publicPath).fingerprint
    } else {
        throw fail("missing key input")
    }
    print(fingerprint)
}

// MARK: - sign

func runSign(args: [String]) throws {
    let options = try parseOptions(
        args,
        allowed: [
            "--key", "--owner", "--repo", "--tag", "--version",
            "--installer-asset", "--sums", "--output", "--installer-file",
        ]
    )
    let keyPath = try requiredOption(options, "--key")
    let owner = try requiredOption(options, "--owner")
    let repo = try requiredOption(options, "--repo")
    let tag = try requiredOption(options, "--tag")
    let version = try requiredOption(options, "--version")
    let installerAsset = try requiredOption(options, "--installer-asset")
    let sumsPath = try requiredOption(options, "--sums")
    let outputPath = try requiredOption(options, "--output")

    try validateOwnerRepoArguments(owner: owner, repo: repo)
    try validateTagArgument(tag)
    try validateVersionArgument(version)
    guard tag == version || tag == "v" + version || tag == "V" + version else {
        throw fail("tag '\(tag)' must equal version '\(version)' or 'v\(version)'")
    }
    guard isSafeAssetName(installerAsset) else {
        throw fail("invalid installer asset name '\(installerAsset)'")
    }

    let keyMaterial = try loadPrivateKey(path: keyPath)
    let manifestData = try readBoundedFile(path: sumsPath, maxBytes: maxManifestBytes, label: "manifest")
    let manifestEntries = try parseManifest(manifestData)
    guard let installerDigest = manifestEntries[installerAsset] else {
        throw fail("manifest does not contain an entry for installer asset '\(installerAsset)'")
    }
    if let installerFile = options["--installer-file"] {
        let actualDigest = try sha256FileHex(path: installerFile, label: "installer file")
        guard actualDigest == installerDigest else {
            throw fail("installer file SHA-256 does not match manifest entry for '\(installerAsset)'")
        }
    }
    let manifestDigest = sha256Hex(manifestData)
    let channel = "\(owner)/\(repo)"
    var fields: [String: String] = [
        "algorithm": "ed25519",
        "channel": channel,
        "installer_asset": installerAsset,
        "installer_sha256": installerDigest,
        "key_fingerprint": keyMaterial.fingerprint,
        "manifest_asset": manifestAssetName,
        "manifest_sha256": manifestDigest,
        "tag": tag,
        "version": version,
    ]
    let payloadData = Data(canonicalPayloadString(fields: fields).utf8)
    let signature: Data
    do {
        signature = try keyMaterial.key.signature(for: payloadData)
    } catch {
        throw fail("failed to sign statement payload")
    }
    guard signature.count == 64 else { throw fail("unexpected signature length") }
    fields["signature"] = signature.base64EncodedString()
    let statementString = canonicalStatementString(fields: fields) + "\n"
    guard let statementData = statementString.data(using: .utf8) else {
        throw fail("failed to encode statement as UTF-8")
    }
    guard statementData.count <= maxStatementBytes else {
        throw fail("statement exceeds maximum size of \(maxStatementBytes) bytes")
    }
    try writeFileAtomically(path: outputPath, data: statementData)
    print("[OK] Signed update authenticity statement")
    print("output=\(outputPath)")
    print("tag=\(tag)")
    print("version=\(version)")
    print("installer_asset=\(installerAsset)")
    print("installer_sha256=\(installerDigest)")
    print("manifest_sha256=\(manifestDigest)")
    print("key_fingerprint=\(keyMaterial.fingerprint)")
}

// MARK: - verify

func verifyStatementBytes(_ data: Data, trustedKey: Curve25519.Signing.PublicKey, trustedFingerprint: String, owner: String, repo: String, tag: String, version: String, manifestPath: String, installerPath: String) throws {
    let bytes = [UInt8](data)
    if bytes.count >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF {
        throw fail("statement must not contain a UTF-8 BOM")
    }
    if bytes.contains(0x0D) {
        throw fail("statement must not contain CR bytes (LF-only canonical encoding)")
    }
    guard String(data: data, encoding: .utf8) != nil else {
        throw fail("statement is not valid UTF-8")
    }
    guard bytes.last == 0x0A else {
        throw fail("statement must end with exactly one trailing newline")
    }
    let body = Array(bytes.dropLast())
    if body.isEmpty { throw fail("statement is empty") }
    if body.contains(0x0A) {
        throw fail("statement must be a single canonical line with one trailing newline")
    }

    let parsed = try parseFlatJSONObject(body)
    let fields = parsed.fields
    for key in statementFieldOrder {
        if fields[key] == nil {
            throw fail("statement is missing required field '\(key)'")
        }
    }
    for key in parsed.order {
        if !expectedStatementFields.contains(key) {
            throw fail("statement contains unexpected field '\(key)'")
        }
    }

    let expectedString = canonicalStatementString(fields: fields) + "\n"
    guard let expectedData = expectedString.data(using: .utf8), expectedData == data else {
        throw fail("statement is not in canonical JSON form (field order, whitespace, or escaping)")
    }

    guard fields["algorithm"] == "ed25519" else {
        throw fail("unsupported statement algorithm (expected 'ed25519')")
    }
    let channel = fields["channel"] ?? ""
    guard splitChannel(channel) != nil else {
        throw fail("invalid statement channel field (expected '<owner>/<repo>')")
    }
    let installerAsset = fields["installer_asset"] ?? ""
    guard isSafeAssetName(installerAsset) else {
        throw fail("invalid statement installer_asset field")
    }
    guard fields["manifest_asset"] == manifestAssetName else {
        throw fail("invalid statement manifest_asset field (expected '\(manifestAssetName)')")
    }
    let statementTag = fields["tag"] ?? ""
    guard isValidTag(statementTag) else {
        throw fail("invalid statement tag field")
    }
    let statementVersion = fields["version"] ?? ""
    guard isValidVersion(statementVersion) else {
        throw fail("invalid statement version field")
    }
    guard statementTag == statementVersion || statementTag == "v" + statementVersion
        || statementTag == "V" + statementVersion else {
        throw fail("statement tag does not match statement version")
    }
    guard let installerSha = fields["installer_sha256"], isLowerHex64(installerSha) else {
        throw fail("invalid statement installer_sha256 field (expected 64 lowercase hex characters)")
    }
    guard let manifestSha = fields["manifest_sha256"], isLowerHex64(manifestSha) else {
        throw fail("invalid statement manifest_sha256 field (expected 64 lowercase hex characters)")
    }
    guard let statementFingerprint = fields["key_fingerprint"], isLowerHex64(statementFingerprint) else {
        throw fail("invalid statement key_fingerprint field (expected 64 lowercase hex characters)")
    }
    guard let signatureText = fields["signature"] else {
        throw fail("statement is missing required field 'signature'")
    }
    let signatureData = try decodeStrictBase64(signatureText, expectedBytes: 64, label: "statement signature")

    guard statementFingerprint == trustedFingerprint else {
        throw fail("key fingerprint mismatch: statement is not signed by the supplied trusted public key")
    }
    let payloadData = Data(canonicalPayloadString(fields: fields).utf8)
    guard trustedKey.isValidSignature(signatureData, for: payloadData) else {
        throw fail("Ed25519 signature verification failed")
    }

    let expectedChannel = "\(owner)/\(repo)"
    guard channel == expectedChannel else {
        throw fail("channel mismatch: statement is for a different owner/repo")
    }
    guard statementTag == tag else {
        throw fail("tag mismatch: statement tag does not match the requested tag")
    }
    guard statementVersion == version else {
        throw fail("version mismatch: statement version does not match the requested version")
    }

    let manifestData = try readBoundedFile(path: manifestPath, maxBytes: maxManifestBytes, label: "manifest")
    let manifestEntries = try parseManifest(manifestData)
    guard sha256Hex(manifestData) == manifestSha else {
        throw fail("manifest digest mismatch: manifest bytes do not match statement manifest_sha256")
    }
    guard let manifestInstallerDigest = manifestEntries[installerAsset] else {
        throw fail("manifest does not contain an entry for statement installer asset '\(installerAsset)'")
    }
    guard manifestInstallerDigest == installerSha else {
        throw fail("installer digest mismatch: manifest entry does not match statement installer_sha256")
    }
    let actualInstallerDigest = try sha256FileHex(path: installerPath, label: "installer file")
    guard actualInstallerDigest == installerSha else {
        throw fail("installer file digest mismatch: installer bytes do not match statement installer_sha256")
    }

    print("[OK] Update authenticity statement verified")
    print("key_fingerprint=\(statementFingerprint)")
    print("tag=\(statementTag)")
    print("version=\(statementVersion)")
    print("installer_asset=\(installerAsset)")
}

func runVerify(args: [String]) throws {
    let options = try parseOptions(
        args,
        allowed: [
            "--statement", "--public-key-base64", "--public-key-file",
            "--manifest", "--installer", "--owner", "--repo", "--tag", "--version",
        ]
    )
    let statementPath = try requiredOption(options, "--statement")
    let manifestPath = try requiredOption(options, "--manifest")
    let installerPath = try requiredOption(options, "--installer")
    let owner = try requiredOption(options, "--owner")
    let repo = try requiredOption(options, "--repo")
    let tag = try requiredOption(options, "--tag")
    let version = try requiredOption(options, "--version")

    let hasBase64 = options["--public-key-base64"] != nil
    let hasFile = options["--public-key-file"] != nil
    guard hasBase64 != hasFile else {
        throw fail("provide exactly one of --public-key-base64 or --public-key-file")
    }

    try validateOwnerRepoArguments(owner: owner, repo: repo)
    try validateTagArgument(tag)
    try validateVersionArgument(version)

    let trusted: (key: Curve25519.Signing.PublicKey, raw: Data, fingerprint: String)
    if let base64 = options["--public-key-base64"] {
        trusted = try loadPublicKeyFromBase64(base64)
    } else if let publicPath = options["--public-key-file"] {
        trusted = try loadPublicKeyFromFile(path: publicPath)
    } else {
        throw fail("missing trusted public key")
    }

    let statementData = try readBoundedFile(path: statementPath, maxBytes: maxStatementBytes, label: "statement")
    try verifyStatementBytes(
        statementData,
        trustedKey: trusted.key,
        trustedFingerprint: trusted.fingerprint,
        owner: owner,
        repo: repo,
        tag: tag,
        version: version,
        manifestPath: manifestPath,
        installerPath: installerPath
    )
}

// MARK: - Help & entry point

let helpText = """
Usage: keykey-update-auth.swift <command> [options]

Offline Ed25519 update-authenticity tooling for KeyKeyMac releases.
Uses Apple CryptoKit only; no third-party dependencies and no network access.

Commands:
  keygen --key <path>
      Generate a new Ed25519 signing key. The key file is created atomically
      with mode 0600 and must be outside the repository root, dist/, and build/.
      Refuses to overwrite an existing file. Prints the public key (standard
      base64) and its lowercase SHA-256 fingerprint; never prints private bytes.
      Output lines: key_file=<path>, public_key_base64=<b64>,
      key_fingerprint=<64 lowercase hex>. The parent directory must already exist.

  fingerprint (--key <private-key-file> | --public-key-base64 <b64> | --public-key-file <path>)
      Derive and print the lowercase 64-hex SHA-256 fingerprint of the raw
      32-byte public key. Accepts a raw 32-byte private key file, a standard
      base64 public key, or a raw/base64 public key file.

  sign --key <private-key-file> --owner <owner> --repo <repo> --tag <tag>
       --version <x.y.z> --installer-asset <asset> --sums <SHA256SUMS.txt>
       --output <KeyKeyMac-UpdateAuth.json> [--installer-file <path>]
      Sign the canonical KeyKeyMac-UpdateAuth.json statement. Reads the exact
      manifest bytes, binds the digest for <asset>, and optionally verifies the
      installer file matches that digest. Writes the output atomically (0600).

  verify --statement <KeyKeyMac-UpdateAuth.json>
         (--public-key-base64 <b64> | --public-key-file <path>)
         --manifest <SHA256SUMS.txt> --installer <path>
         --owner <owner> --repo <repo> --tag <tag> --version <x.y.z>
      Verify a statement against the supplied trusted public key, manifest,
      installer bytes, and channel/tag/version bindings. Fails closed with
      clear diagnostics and exits nonzero on any mismatch or malformed input.
      On success prints "[OK] Update authenticity statement verified" plus
      key_fingerprint=, tag=, version=, and installer_asset= lines.

Global:
  --help, -h    Show this usage text and exit 0.

Notes:
  Statement asset name: \(statementAssetName)
  Manifest asset name:  \(manifestAssetName)
  Statement size cap:   \(maxStatementBytes) bytes (canonical JSON, single trailing newline)
  Public keys are pinned in Tools/release-channel.conf via update_public_keys=<base64>[,<base64>].
  Never commit or generate a private key inside the repository, dist/, or build/.
"""

func main() -> Int32 {
    let args = Array(CommandLine.arguments.dropFirst())
    if args.contains("--help") || args.contains("-h") || args.first == "help" {
        print(helpText)
        return 0
    }
    if args.isEmpty {
        fputs("[ERROR] missing command (run with --help for usage)\n", stderr)
        return 2
    }
    let command = args[0]
    let rest = Array(args.dropFirst())
    do {
        switch command {
        case "keygen":
            try runKeygen(args: rest)
        case "fingerprint":
            try runFingerprint(args: rest)
        case "sign":
            try runSign(args: rest)
        case "verify":
            try runVerify(args: rest)
        default:
            throw fail("unknown command '\(command)' (run with --help for usage)")
        }
        return 0
    } catch let error as ToolError {
        fputs("[ERROR] \(error.message)\n", stderr)
        return 1
    } catch {
        fputs("[ERROR] \(error.localizedDescription)\n", stderr)
        return 1
    }
}

exit(main())
