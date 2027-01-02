import Foundation
import CryptoKit

// MARK: - Deterministic Updater Verification Tests (No Live Network)
//
// Covers strict SHA256SUMS.txt grammar, release metadata/asset provenance and API
// digest validation, build-time channel configuration, fail-closed staging/cleanup,
// trilingual failure guidance, and explicit "Open Installer" behavior.

private final class UpdaterMockTransport: KeyKeyHTTPTransport, @unchecked Sendable {
    typealias Handler = (URL, Bool) async throws -> (Data, HTTPURLResponse)

    var handler: Handler
    private let lock = NSLock()
    private var recordedRequests: [(url: URL, acceptJSON: Bool)] = []

    var requests: [(url: URL, acceptJSON: Bool)] {
        lock.lock()
        defer { lock.unlock() }
        return recordedRequests
    }

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    func get(_ url: URL, acceptJSON: Bool) async throws -> (Data, HTTPURLResponse) {
        lock.lock()
        recordedRequests.append((url, acceptJSON))
        lock.unlock()
        return try await handler(url, acceptJSON)
    }
}

private final class UpdaterResultBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue: T?
    private var finished = false

    func set(_ value: T) {
        lock.lock()
        storedValue = value
        finished = true
        lock.unlock()
    }

    var isFinished: Bool {
        lock.lock()
        defer { lock.unlock() }
        return finished
    }

    var value: T? {
        lock.lock()
        defer { lock.unlock() }
        return storedValue
    }
}

private final class UpdaterTestGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if isOpen {
                lock.unlock()
                continuation.resume()
            } else {
                waiters.append(continuation)
                lock.unlock()
            }
        }
    }

    func open() {
        lock.lock()
        isOpen = true
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
        for waiter in pending { waiter.resume() }
    }
}

private func updaterAwait<T>(_ operation: @escaping () async -> T, timeout: TimeInterval = 10.0) -> T? {
    let box = UpdaterResultBox<T>()
    Task {
        let value = await operation()
        box.set(value)
    }
    let completed = updaterWaitUntil(timeout: timeout) { box.isFinished }
    return completed ? box.value : nil
}

private func updaterWaitUntil(timeout: TimeInterval = 5.0, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() {
        if Date() >= deadline { return false }
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    return true
}

private func updaterSHA256Hex(_ data: Data) -> String {
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

// Runtime-generated ephemeral Ed25519 key material only; never committed or persisted.
private final class UpdaterSigningFixture {
    let privateKey: Curve25519.Signing.PrivateKey
    let publicKeyBase64: String
    let fingerprint: String
    let policy: KeyKeyUpdateAuthPolicy

    init() {
        let key = Curve25519.Signing.PrivateKey()
        self.privateKey = key
        let raw = key.publicKey.rawRepresentation
        self.publicKeyBase64 = raw.base64EncodedString()
        self.fingerprint = updaterSHA256Hex(raw)
        self.policy = KeyKeyUpdateAuthPolicy.projectSigned(keysBase64: [self.publicKeyBase64])!
    }
}

private let updaterTestSigning = UpdaterSigningFixture()

private func updaterChannelSlug() -> String {
    let ch = updaterChannel()
    return "\(ch.owner)/\(ch.repo)"
}

private func updaterStatementFields(
    manifestData: Data,
    installerSHA256: String,
    installerAsset: String = "KeyKeyMac-1.3.0.pkg",
    tag: String = "v1.3.0",
    version: String = "1.3.0",
    channel: String? = nil,
    manifestAsset: String = "SHA256SUMS.txt",
    algorithm: String = "ed25519",
    keyFingerprint: String? = nil,
    overrides: [String: String] = [:]
) -> [String: String] {
    var fields: [String: String] = [
        "algorithm": algorithm,
        "channel": channel ?? updaterChannelSlug(),
        "installer_asset": installerAsset,
        "installer_sha256": installerSHA256,
        "key_fingerprint": keyFingerprint ?? updaterTestSigning.fingerprint,
        "manifest_asset": manifestAsset,
        "manifest_sha256": updaterSHA256Hex(manifestData),
        "tag": tag,
        "version": version
    ]
    for (k, v) in overrides { fields[k] = v }
    return fields
}

private func updaterSignedStatement(
    fields: [String: String],
    signingKey: Curve25519.Signing.PrivateKey? = nil
) -> Data {
    var full = fields
    let payload = KeyKeyUpdateAuthStatement.canonicalPayload(fields: full)!
    let signature = try! (signingKey ?? updaterTestSigning.privateKey).signature(for: payload)
    full["signature"] = signature.base64EncodedString()
    return KeyKeyUpdateAuthStatement.canonicalFile(fields: full)!
}

private func validStatementTextSignature(_ text: String) -> Data {
    let pattern = "\"signature\":\"([^\"]+)\""
    let regex = try! NSRegularExpression(pattern: pattern)
    let ns = text as NSString
    let match = regex.firstMatch(in: text, options: [], range: NSRange(location: 0, length: ns.length))!
    let encoded = ns.substring(with: match.range(at: 1))
    return Data(base64Encoded: encoded, options: [])!
}

private func updaterValidStatement(
    manifestData: Data,
    installerSHA256: String? = nil,
    installerAsset: String = "KeyKeyMac-1.3.0.pkg",
    tag: String = "v1.3.0",
    version: String = "1.3.0",
    signingKey: Curve25519.Signing.PrivateKey? = nil
) -> Data {
    let digest: String
    if let explicit = installerSHA256 {
        digest = explicit
    } else if case .success(let parsed) = KeyKeyChecksumManifest.digest(for: installerAsset, from: manifestData) {
        digest = parsed
    } else {
        digest = String(repeating: "a", count: 64)
    }
    let fields = updaterStatementFields(
        manifestData: manifestData,
        installerSHA256: digest,
        installerAsset: installerAsset,
        tag: tag,
        version: version
    )
    return updaterSignedStatement(fields: fields, signingKey: signingKey)
}

private func updaterHTTPResponse(
    _ data: Data,
    status: Int = 200,
    headers: [String: String] = [:],
    url: URL? = nil
) -> HTTPURLResponse {
    let fallback = URL(string: "https://api.github.com/")!
    return HTTPURLResponse(
        url: url ?? fallback,
        statusCode: status,
        httpVersion: "HTTP/1.1",
        headerFields: headers
    )!
}

private func updaterChannel() -> KeyKeyUpdateChannel {
    return KeyKeyUpdateChannel.configured!
}

private func updaterStagingDirs() -> [URL] {
    return KeyKeyUpdateChecker.stagingDirectories()
}

private func updaterManifestLine(_ digest: String, _ name: String) -> String {
    return "\(digest)  \(name)\n"
}

private func updaterReleaseJSON(
    tag: String = "v1.3.0",
    version: String = "1.3.0",
    htmlURL: String? = nil,
    includeHTMLURL: Bool = true,
    owner: String? = nil,
    repo: String? = nil,
    includePkg: Bool = true,
    includeDMG: Bool = false,
    includeSums: Bool = true,
    includeAuth: Bool = true,
    duplicateAuth: Bool = false,
    pkgURL: String? = nil,
    dmgURL: String? = nil,
    sumsURL: String? = nil,
    authURL: String? = nil,
    pkgDigest: Any? = nil,
    dmgDigest: Any? = nil,
    sumsDigest: Any? = nil,
    authDigest: Any? = nil,
    tagValue: Any? = nil,
    assetsOverride: Any? = nil
) -> Data {
    let ch = updaterChannel()
    let effectiveOwner = owner ?? ch.owner
    let effectiveRepo = repo ?? ch.repo
    var obj: [String: Any] = [:]
    if let tagValue = tagValue {
        obj["tag_name"] = tagValue
    } else {
        obj["tag_name"] = tag
    }
    if includeHTMLURL {
        obj["html_url"] = htmlURL ?? "https://github.com/\(effectiveOwner)/\(effectiveRepo)/releases/tag/\(tag)"
    }
    let base = "https://github.com/\(effectiveOwner)/\(effectiveRepo)/releases/download/\(tag)"
    var assets: [[String: Any]] = []
    if includeSums {
        var a: [String: Any] = [
            "name": "SHA256SUMS.txt",
            "browser_download_url": sumsURL ?? "\(base)/SHA256SUMS.txt"
        ]
        if let d = sumsDigest { a["digest"] = d }
        assets.append(a)
    }
    if includeAuth {
        let authName = KeyKeyUpdateAuthStatement.statementAssetName
        var a: [String: Any] = [
            "name": authName,
            "browser_download_url": authURL ?? "\(base)/\(authName)"
        ]
        if let d = authDigest { a["digest"] = d }
        assets.append(a)
        if duplicateAuth {
            assets.append(a)
        }
    }
    if includePkg {
        var a: [String: Any] = [
            "name": "KeyKeyMac-\(version).pkg",
            "browser_download_url": pkgURL ?? "\(base)/KeyKeyMac-\(version).pkg"
        ]
        if let d = pkgDigest { a["digest"] = d }
        assets.append(a)
    }
    if includeDMG {
        var a: [String: Any] = [
            "name": "KeyKeyMac-\(version)-Universal.dmg",
            "browser_download_url": dmgURL ?? "\(base)/KeyKeyMac-\(version)-Universal.dmg"
        ]
        if let d = dmgDigest { a["digest"] = d }
        assets.append(a)
    }
    if let override = assetsOverride {
        obj["assets"] = override
    } else {
        obj["assets"] = assets
    }
    return try! JSONSerialization.data(withJSONObject: obj)
}

private func updaterCandidate(
    version: String = "1.3.0",
    rawTag: String? = nil,
    installerName: String? = nil,
    apiDigest: String? = nil
) -> KeyKeyReleaseCandidate {
    let ch = updaterChannel()
    let tag = rawTag ?? "v\(version)"
    let assetName = installerName ?? "KeyKeyMac-\(version).pkg"
    let page = URL(string: "https://github.com/\(ch.owner)/\(ch.repo)/releases/tag/\(tag)")!
    let sums = URL(string: "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/\(tag)/SHA256SUMS.txt")!
    let installerURL = URL(string: "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/\(tag)/\(assetName)")!
    return KeyKeyReleaseCandidate(
        rawTag: tag,
        version: version,
        releasePageURL: page,
        installer: KeyKeyReleaseAsset(name: assetName, downloadURL: installerURL, apiDigest: apiDigest),
        checksum: KeyKeyReleaseAsset(name: "SHA256SUMS.txt", downloadURL: sums, apiDigest: nil)
    )
}

private func updaterStatusFor(_ operation: @escaping () async -> KeyKeyUpdateStatus) -> KeyKeyUpdateStatus {
    if let result = updaterAwait(operation) {
        return result
    }
    return .failed(.network(statusCode: nil, detail: "Test timeout"))
}

private func updaterFailureCategory(_ status: KeyKeyUpdateStatus) -> KeyKeyUpdateFailureCategory? {
    if case .failed(let failure) = status { return failure.category }
    return nil
}

private func updaterCandidateFrom(_ status: KeyKeyUpdateStatus) -> KeyKeyReleaseCandidate? {
    if case .updateAvailable(let candidate) = status { return candidate }
    return nil
}

private func updaterExpectedFailure(
    _ result: Result<String, KeyKeyUpdateFailure>,
    _ label: String,
    category: KeyKeyUpdateFailureCategory
) {
    switch result {
    case .success(let value):
        expect(false, "\(label) (unexpectedly succeeded with \(value))")
    case .failure(let failure):
        let detail = failure.technicalDetail
        expect(failure.category == category && !detail.isEmpty,
               "\(label) [\(failure.category)] \(detail)")
    }
}

private func updaterDownloadTransport(
    manifestData: Data,
    installerData: Data,
    statementData: Data? = nil,
    installerAsset: String = "KeyKeyMac-1.3.0.pkg",
    tag: String = "v1.3.0",
    version: String = "1.3.0",
    statementStatus: Int = 200,
    manifestStatus: Int = 200,
    installerStatus: Int = 200,
    statementHeaders: [String: String] = [:],
    manifestHeaders: [String: String] = [:],
    installerHeaders: [String: String] = [:],
    throwOnStatement: Error? = nil,
    throwOnManifest: Error? = nil,
    throwOnInstaller: Error? = nil
) -> UpdaterMockTransport {
    return UpdaterMockTransport { url, _ in
        if url.lastPathComponent == KeyKeyUpdateAuthStatement.statementAssetName {
            if let err = throwOnStatement { throw err }
            let stmt = statementData ?? updaterValidStatement(
                manifestData: manifestData,
                installerAsset: installerAsset,
                tag: tag,
                version: version
            )
            return (stmt, updaterHTTPResponse(stmt, status: statementStatus, headers: statementHeaders, url: url))
        }
        if url.lastPathComponent == "SHA256SUMS.txt" {
            if let err = throwOnManifest { throw err }
            return (manifestData, updaterHTTPResponse(manifestData, status: manifestStatus, headers: manifestHeaders, url: url))
        }
        if let err = throwOnInstaller { throw err }
        return (installerData, updaterHTTPResponse(installerData, status: installerStatus, headers: installerHeaders, url: url))
    }
}

@MainActor
func runUpdaterTests() {
    // Hermetic isolation: never touch the real home or shared system temp even when
    // this suite is launched directly without the runner's environment contract.
    KeyKeyTestIsolation.setEnvironmentOverridesIfNeeded()
    let validHex = String(repeating: "a", count: 64)
    let upperHex = String(repeating: "A", count: 64)
    let zeroHex = String(repeating: "0", count: 64)
    let installerAssetName = "KeyKeyMac-1.3.0.pkg"
    let signedPolicy = updaterTestSigning.policy

    // MARK: U-MAN — Strict SHA256SUMS.txt grammar

    do {
        let withLF = KeyKeyChecksumManifest.digest(
            for: installerAssetName,
            from: Data(updaterManifestLine(validHex, installerAssetName).utf8)
        )
        expect(withLF == .success(validHex), "U-MAN-01: manifest accepts exact 64-hex entry with trailing LF")

        let withoutLF = KeyKeyChecksumManifest.digest(
            for: installerAssetName,
            from: Data("\(validHex)  \(installerAssetName)".utf8)
        )
        expect(withoutLF == .success(validHex), "U-MAN-01: manifest accepts exact entry without trailing LF")

        let uppercase = KeyKeyChecksumManifest.digest(
            for: installerAssetName,
            from: Data(updaterManifestLine(upperHex, installerAssetName).utf8)
        )
        expect(uppercase == .success(validHex), "U-MAN-01: uppercase hex is normalized to lowercase")

        let multi = "\(upperHex)  Other-1.3.0.dmg\n\(validHex)  \(installerAssetName)\n"
        let multiResult = KeyKeyChecksumManifest.digest(for: installerAssetName, from: Data(multi.utf8))
        expect(multiResult == .success(validHex), "U-MAN-01: selects exact entry among multiple entries")

        updaterExpectedFailure(
            KeyKeyChecksumManifest.digest(for: "", from: Data(updaterManifestLine(validHex, installerAssetName).utf8)),
            "U-MAN-01: manifest rejects empty asset name",
            category: .malformedChecksum
        )
        updaterExpectedFailure(
            KeyKeyChecksumManifest.digest(for: "../x", from: Data(updaterManifestLine(validHex, "../x").utf8)),
            "U-MAN-01: manifest rejects traversal asset name",
            category: .malformedChecksum
        )
        expect(KeyKeyChecksumManifest.isValidDigestHex(validHex), "U-MAN-01: isValidDigestHex accepts 64 hex")
        expect(!KeyKeyChecksumManifest.isValidDigestHex(String(repeating: "a", count: 63)), "U-MAN-01: isValidDigestHex rejects 63 hex")
        expect(!KeyKeyChecksumManifest.isValidDigestHex(String(repeating: "g", count: 64)), "U-MAN-01: isValidDigestHex rejects non-hex")

        // Missing entry
        let missing = KeyKeyChecksumManifest.digest(
            for: installerAssetName,
            from: Data(updaterManifestLine(validHex, "Other-1.3.0.dmg").utf8)
        )
        if case .failure(let failure) = missing {
            expect(failure.category == .missingChecksum, "U-MAN-02: missing entry reports missingChecksum")
        } else {
            expect(false, "U-MAN-02: missing entry rejected")
        }

        // Digest length / non-hex variants
        let shortHex = String(repeating: "a", count: 63)
        let longHex = String(repeating: "a", count: 65)
        let nonHex = String(repeating: "g", count: 64)
        let badDigestManifests = [
            shortHex,
            longHex,
            nonHex
        ]
        for (idx, badHex) in badDigestManifests.enumerated() {
            updaterExpectedFailure(
                KeyKeyChecksumManifest.digest(
                    for: installerAssetName,
                    from: Data("\(badHex)  \(installerAssetName)\n".utf8)
                ),
                "U-MAN-02: malformed digest variant \(idx)",
                category: .malformedChecksum
            )
        }

        // Separator and prefix variants
        let malformedLines = [
            "\(validHex) \(installerAssetName)\n",        // one space
            "\(validHex)   \(installerAssetName)\n",      // three spaces
            "\(validHex)\t\(installerAssetName)\n",       // tab
            "\(validHex)  *\(installerAssetName)\n",      // star prefix
            " \(validHex)  \(installerAssetName)\n",      // leading space
            "\(validHex)  \(installerAssetName) \n",      // trailing space
            "\(validHex)  \(installerAssetName)\(String(repeating: "a", count: 0))\n\(validHex)  \(installerAssetName)\n"
        ]
        for (idx, line) in malformedLines.enumerated() {
            updaterExpectedFailure(
                KeyKeyChecksumManifest.digest(for: installerAssetName, from: Data(line.utf8)),
                "U-MAN-02: rejects malformed manifest line \(idx)",
                category: .malformedChecksum
            )
        }

        // Duplicate filenames (same and conflicting digests)
        let duplicateSame = "\(validHex)  \(installerAssetName)\n\(validHex)  \(installerAssetName)\n"
        updaterExpectedFailure(
            KeyKeyChecksumManifest.digest(for: installerAssetName, from: Data(duplicateSame.utf8)),
            "U-MAN-03: rejects duplicate filename with same digest",
            category: .malformedChecksum
        )
        let duplicateConflict = "\(validHex)  \(installerAssetName)\n\(zeroHex)  \(installerAssetName)\n"
        updaterExpectedFailure(
            KeyKeyChecksumManifest.digest(for: installerAssetName, from: Data(duplicateConflict.utf8)),
            "U-MAN-03: rejects duplicate filename with conflicting digest",
            category: .malformedChecksum
        )

        // Encoding and line-ending rules
        let body = Data(updaterManifestLine(validHex, installerAssetName).utf8)
        updaterExpectedFailure(
            KeyKeyChecksumManifest.digest(for: installerAssetName, from: Data([0xEF, 0xBB, 0xBF]) + body),
            "U-MAN-03: rejects UTF-8 BOM",
            category: .malformedChecksum
        )
        updaterExpectedFailure(
            KeyKeyChecksumManifest.digest(for: installerAssetName, from: Data("\(validHex)  \(installerAssetName)\r\n".utf8)),
            "U-MAN-03: rejects CRLF line endings",
            category: .malformedChecksum
        )
        updaterExpectedFailure(
            KeyKeyChecksumManifest.digest(
                for: installerAssetName,
                from: Data("\(validHex)  Other.dmg\n\n\(validHex)  \(installerAssetName)\n".utf8)
            ),
            "U-MAN-03: rejects blank interior line",
            category: .malformedChecksum
        )
        updaterExpectedFailure(
            KeyKeyChecksumManifest.digest(
                for: installerAssetName,
                from: Data("\(validHex)  Other.dmg\n   \n\(validHex)  \(installerAssetName)\n".utf8)
            ),
            "U-MAN-03: rejects whitespace-only line",
            category: .malformedChecksum
        )
        updaterExpectedFailure(
            KeyKeyChecksumManifest.digest(for: installerAssetName, from: Data([0xFF])),
            "U-MAN-03: rejects invalid UTF-8",
            category: .malformedChecksum
        )
        updaterExpectedFailure(
            KeyKeyChecksumManifest.digest(for: installerAssetName, from: Data()),
            "U-MAN-03: rejects empty manifest data",
            category: .malformedChecksum
        )
        updaterExpectedFailure(
            KeyKeyChecksumManifest.digest(for: installerAssetName, from: Data("\n".utf8)),
            "U-MAN-03: rejects newline-only manifest",
            category: .malformedChecksum
        )
        updaterExpectedFailure(
            KeyKeyChecksumManifest.digest(
                for: installerAssetName,
                from: Data("\(validHex)  \(installerAssetName)\n\n".utf8)
            ),
            "U-MAN-03: rejects double trailing newline",
            category: .malformedChecksum
        )
        let oversized = Data(repeating: 0x61, count: KeyKeyChecksumManifest.maxBytes + 1)
        let oversizedResult = KeyKeyChecksumManifest.digest(for: installerAssetName, from: oversized)
        if case .failure(let failure) = oversizedResult {
            expect(failure.category == .sizeLimit, "U-MAN-03: rejects oversized manifest with sizeLimit")
        } else {
            expect(false, "U-MAN-03: rejects oversized manifest")
        }

        // Path-like / query-like filenames (both as target and as an extra entry)
        let unsafeNames = ["../x", "a/b", "a\\b", ".", "..", "a?b", "a#b", "a%20b", "a b", "a*b"]
        for (idx, unsafe) in unsafeNames.enumerated() {
            let line = "\(validHex)  \(unsafe)\n"
            updaterExpectedFailure(
                KeyKeyChecksumManifest.digest(for: installerAssetName, from: Data(line.utf8)),
                "U-MAN-04: rejects unsafe entry filename variant \(idx)",
                category: .malformedChecksum
            )
            let mixed = "\(validHex)  \(installerAssetName)\n\(line)"
            updaterExpectedFailure(
                KeyKeyChecksumManifest.digest(for: installerAssetName, from: Data(mixed.utf8)),
                "U-MAN-04: rejects manifest containing unsafe filename variant \(idx)",
                category: .malformedChecksum
            )
        }
    }

    // MARK: U-META / U-CHAN — Release metadata, provenance, digest, redirect policy

    do {
        let ch = updaterChannel()
        expect(ch.owner == KeyKeyBuildConfig.updateChannelOwner, "U-CHAN-01: configured owner matches generated config")
        expect(ch.repo == KeyKeyBuildConfig.updateChannelRepo, "U-CHAN-01: configured repo matches generated config")
        expect(ch.apiURL?.absoluteString == KeyKeyBuildConfig.updateChannelAPIURL, "U-CHAN-01: apiURL matches generated config")
        expect(ch.pageURL?.absoluteString == KeyKeyBuildConfig.updateChannelPageURL, "U-CHAN-01: pageURL matches generated config")
        expect(ch.downloadBaseURL?.absoluteString == KeyKeyBuildConfig.updateChannelDownloadBaseURL, "U-CHAN-01: downloadBaseURL matches generated config")
        expect(KeyKeyBuildConfig.updateChannelAPIURL.contains(ch.owner) && KeyKeyBuildConfig.updateChannelAPIURL.contains(ch.repo), "U-CHAN-01: generated API URL contains owner/repo")

        let invalidComponents = ["", ".", "..", "a/b", "a\\b", "a b", "a..b", ".hidden", "-dash", "a@b", "a?b"]
        var allInvalidRejected = true
        for value in invalidComponents {
            if KeyKeyUpdateChannel(owner: value, repo: ch.repo) != nil { allInvalidRejected = false }
            if KeyKeyUpdateChannel(owner: ch.owner, repo: value) != nil { allInvalidRejected = false }
        }
        expect(allInvalidRejected, "U-CHAN-01: channel rejects invalid owner/repo components")
        let otherChannel = KeyKeyUpdateChannel(owner: "other-owner", repo: ch.repo)
        expect(otherChannel != nil && otherChannel?.apiURL == nil, "U-CHAN-01: non-configured channel rejects generated API URL")
        let wrongChannel = otherChannel!
        let noRequestTransport = UpdaterMockTransport { _, _ in
            throw URLError(.badServerResponse)
        }
        let wrongChannelStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(channel: wrongChannel, transport: noRequestTransport, policy: signedPolicy)
        }
        expect(updaterFailureCategory(wrongChannelStatus) == .untrustedSource && noRequestTransport.requests.isEmpty,
               "U-META-01: invalid/mismatched channel fails untrustedSource before network")

        let expectedAPI = ch.apiURL!

        // Non-200 HTTP
        let non200Transport = UpdaterMockTransport { _, _ in
            (Data(), updaterHTTPResponse(Data(), status: 503))
        }
        let non200 = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: non200Transport, policy: signedPolicy)
        }
        if case .failed(.network(let code, _)) = non200 {
            expect(code == 503, "U-META-01: non-200 response maps to network failure with status code")
        } else {
            expect(false, "U-META-01: non-200 response fails")
        }
        expect(non200Transport.requests.first?.url == expectedAPI && non200Transport.requests.first?.acceptJSON == true,
               "U-META-01: metadata request uses configured API URL and JSON Accept header")

        // Timeout/throw
        let throwTransport = UpdaterMockTransport { _, _ in
            throw URLError(.notConnectedToInternet)
        }
        let thrown = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: throwTransport, policy: signedPolicy)
        }
        expect(updaterFailureCategory(thrown) == .network, "U-META-01: transport error maps to network failure")

        // Invalid JSON / non-object / missing or malformed tag
        let invalidJSON = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                (Data("{not-json".utf8), updaterHTTPResponse(Data(), status: 200))
            }, policy: signedPolicy)
        }
        expect(updaterFailureCategory(invalidJSON) == .invalidMetadata, "U-META-01: invalid JSON maps to invalidMetadata")

        let arrayJSON = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                (Data("[]".utf8), updaterHTTPResponse(Data(), status: 200))
            }, policy: signedPolicy)
        }
        expect(updaterFailureCategory(arrayJSON) == .invalidMetadata, "U-META-01: non-object JSON maps to invalidMetadata")

        let missingTag = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                let obj: [String: Any] = ["html_url": "https://github.com/\(ch.owner)/\(ch.repo)/releases/tag/v1.3.0", "assets": []]
                let data = try! JSONSerialization.data(withJSONObject: obj)
                return (data, updaterHTTPResponse(data, status: 200))
            }, policy: signedPolicy)
        }
        expect(updaterFailureCategory(missingTag) == .invalidMetadata, "U-META-01: missing tag_name maps to invalidMetadata")

        let nonStringTag = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                let data = updaterReleaseJSON(tagValue: 123)
                return (data, updaterHTTPResponse(data, status: 200))
            }, policy: signedPolicy)
        }
        expect(updaterFailureCategory(nonStringTag) == .invalidMetadata, "U-META-01: non-string tag_name maps to invalidMetadata")

        let malformedTags = ["v../../1.0", "v1.2", "1.2.3.4", "v1.2.3-beta", "vv1.2.3", ""]
        for (idx, badTag) in malformedTags.enumerated() {
            let status = updaterStatusFor {
                await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                    let data = updaterReleaseJSON(tag: badTag, version: badTag)
                    return (data, updaterHTTPResponse(data, status: 200))
                }, policy: signedPolicy)
            }
            expect(updaterFailureCategory(status) == .invalidMetadata, "U-META-02: malformed tag variant \(idx) rejected")
        }

        // Oversized metadata (data count and Content-Length)
        let oversizedMeta = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                let data = Data(repeating: 0x61, count: KeyKeyUpdateChecker.maxMetadataBytes + 1)
                return (data, updaterHTTPResponse(data, status: 200))
            }, policy: signedPolicy)
        }
        expect(updaterFailureCategory(oversizedMeta) == .sizeLimit, "U-META-02: oversized metadata maps to sizeLimit")

        let declaredMeta = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                let data = updaterReleaseJSON()
                return (data, updaterHTTPResponse(data, status: 200, headers: ["Content-Length": "\(KeyKeyUpdateChecker.maxMetadataBytes + 1)"]))
            }, policy: signedPolicy)
        }
        expect(updaterFailureCategory(declaredMeta) == .sizeLimit, "U-META-02: declared oversized metadata maps to sizeLimit")

        // Equal / older versions -> upToDate
        let equalData = updaterReleaseJSON(tag: "v\(KeyKeyBuildConfig.appVersion)", version: KeyKeyBuildConfig.appVersion)
        let equalStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                (equalData, updaterHTTPResponse(equalData, status: 200))
            }, policy: signedPolicy)
        }
        expect(equalStatus == .upToDate(current: KeyKeyBuildConfig.appVersion), "U-META-02: equal version reports upToDate")
        let olderData = updaterReleaseJSON(tag: "v1.1.2", version: "1.1.2")
        let olderStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                (olderData, updaterHTTPResponse(olderData, status: 200))
            }, policy: signedPolicy)
        }
        expect(olderStatus == .upToDate(current: KeyKeyBuildConfig.appVersion), "U-META-02: older version reports upToDate")

        // Uppercase `V` tag prefixes remain supported consistently by discovery.
        let upperTagMetaData = updaterReleaseJSON(tag: "V1.3.0", version: "1.3.0")
        let upperTagStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                (upperTagMetaData, updaterHTTPResponse(upperTagMetaData, status: 200))
            }, policy: signedPolicy)
        }
        if let upperCandidate = updaterCandidateFrom(upperTagStatus) {
            expect(upperCandidate.rawTag == "V1.3.0" && upperCandidate.version == "1.3.0",
                   "U-META-03: uppercase V tag prefix is accepted by release discovery")
        } else {
            expect(false, "U-META-03: uppercase V tag release returns candidate")
        }

        // Valid newer release (pkg preferred over dmg), absent digest
        let validMetaData = updaterReleaseJSON(includePkg: true, includeDMG: true)
        let validMetaStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                (validMetaData, updaterHTTPResponse(validMetaData, status: 200))
            }, policy: signedPolicy)
        }
        if let candidate = updaterCandidateFrom(validMetaStatus) {
            expect(candidate.version == "1.3.0" && candidate.rawTag == "v1.3.0", "U-META-03: candidate parses tag/version")
            expect(candidate.installer.name == "KeyKeyMac-1.3.0.pkg", "U-META-03: .pkg is preferred over .dmg")
            expect(candidate.checksum.name == "SHA256SUMS.txt", "U-META-03: exact SHA256SUMS.txt companion selected")
            expect(candidate.installer.apiDigest == nil, "U-META-03: absent API digest accepted")
            expect(ch.matchesReleasePage(candidate.releasePageURL, rawTag: candidate.rawTag), "U-META-03: candidate release URL matches channel")
            expect(ch.matchesDownloadURL(candidate.installer.downloadURL, rawTag: candidate.rawTag, assetName: candidate.installer.name), "U-META-03: candidate installer URL matches channel")
            expect(ch.matchesDownloadURL(candidate.checksum.downloadURL, rawTag: candidate.rawTag, assetName: candidate.checksum.name), "U-META-03: candidate checksum URL matches channel")
        } else {
            expect(false, "U-META-03: valid newer release returns candidate")
        }

        // Digest variants
        let digestHex = String(repeating: "AB", count: 32)
        let digestData = updaterReleaseJSON(pkgDigest: "sha256:\(digestHex)")
        let digestStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                (digestData, updaterHTTPResponse(digestData, status: 200))
            }, policy: signedPolicy)
        }
        expect(updaterCandidateFrom(digestStatus)?.installer.apiDigest == "sha256:" + digestHex.lowercased(),
               "U-META-03: valid API digest is normalized to lowercase")

        let nullDigestData = updaterReleaseJSON(pkgDigest: NSNull())
        let nullDigestStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                (nullDigestData, updaterHTTPResponse(nullDigestData, status: 200))
            }, policy: signedPolicy)
        }
        expect(updaterCandidateFrom(nullDigestStatus)?.installer.apiDigest == nil, "U-META-03: null API digest accepted as absent")

        let malformedDigests: [Any] = ["sha256:abc", "md5:" + zeroHex, "SHA256:" + zeroHex, 42, ["x"]]
        for (idx, badDigest) in malformedDigests.enumerated() {
            let data = updaterReleaseJSON(pkgDigest: badDigest)
            let status = updaterStatusFor {
                await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                    (data, updaterHTTPResponse(data, status: 200))
                }, policy: signedPolicy)
            }
            expect(updaterFailureCategory(status) == .malformedChecksum, "U-META-03: malformed API digest variant \(idx) rejected")
        }

        // Malformed digest on the SHA256SUMS.txt asset itself is rejected too.
        let badSumsDigestData = updaterReleaseJSON(sumsDigest: "sha256:nothex")
        let badSumsDigestStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                (badSumsDigestData, updaterHTTPResponse(badSumsDigestData, status: 200))
            }, policy: signedPolicy)
        }
        expect(updaterFailureCategory(badSumsDigestStatus) == .malformedChecksum,
               "U-META-03: malformed checksum asset API digest rejected")

        // .dmg fallback when no pkg
        let dmgData = updaterReleaseJSON(includePkg: false, includeDMG: true)
        let dmgStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                (dmgData, updaterHTTPResponse(dmgData, status: 200))
            }, policy: signedPolicy)
        }
        expect(updaterCandidateFrom(dmgStatus)?.installer.name == "KeyKeyMac-1.3.0-Universal.dmg",
               "U-META-03: .dmg fallback selected when no .pkg exists")

        // Missing html_url / wrong owner/repo/tag / unsafe URLs -> untrustedSource
        let missingHTMLData = updaterReleaseJSON(includeHTMLURL: false)
        let missingHTMLStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                (missingHTMLData, updaterHTTPResponse(missingHTMLData, status: 200))
            }, policy: signedPolicy)
        }
        expect(updaterFailureCategory(missingHTMLStatus) == .untrustedSource, "U-META-04: missing html_url maps to untrustedSource")

        let badHTMLURLs = [
            "https://github.com/other-owner/\(ch.repo)/releases/tag/v1.3.0",
            "https://github.com/\(ch.owner)/other-repo/releases/tag/v1.3.0",
            "https://github.com/\(ch.owner)/\(ch.repo)/releases/tag/v9.9.9",
            "http://github.com/\(ch.owner)/\(ch.repo)/releases/tag/v1.3.0",
            "https://evil.example/\(ch.owner)/\(ch.repo)/releases/tag/v1.3.0",
            "https://user:pass@github.com/\(ch.owner)/\(ch.repo)/releases/tag/v1.3.0",
            "https://github.com:8443/\(ch.owner)/\(ch.repo)/releases/tag/v1.3.0",
            "https://github.com/\(ch.owner)/\(ch.repo)/releases/tag/v1.3.0?x=1",
            "https://github.com/\(ch.owner)/\(ch.repo)/releases/tag/v1.3.0#frag"
        ]
        for (idx, url) in badHTMLURLs.enumerated() {
            let data = updaterReleaseJSON(htmlURL: url)
            let status = updaterStatusFor {
                await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                    (data, updaterHTTPResponse(data, status: 200))
                }, policy: signedPolicy)
            }
            expect(updaterFailureCategory(status) == .untrustedSource, "U-META-04: untrusted html_url variant \(idx) rejected")
        }

        // Missing checksum asset
        let missingSums = updaterReleaseJSON(includeSums: false)
        let missingSumsStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                (missingSums, updaterHTTPResponse(missingSums, status: 200))
            }, policy: signedPolicy)
        }
        expect(updaterFailureCategory(missingSumsStatus) == .missingChecksum, "U-META-04: missing SHA256SUMS.txt rejected")

        // Missing installer asset
        let missingInstaller = updaterReleaseJSON(includePkg: false, includeDMG: false)
        let missingInstallerStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                (missingInstaller, updaterHTTPResponse(missingInstaller, status: 200))
            }, policy: signedPolicy)
        }
        expect(updaterFailureCategory(missingInstallerStatus) == .invalidMetadata, "U-META-04: missing installer asset rejected")

        // Non-array assets / malformed asset entries / duplicates
        let nonArrayAssets = updaterReleaseJSON(assetsOverride: "not-an-array")
        let nonArrayStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                (nonArrayAssets, updaterHTTPResponse(nonArrayAssets, status: 200))
            }, policy: signedPolicy)
        }
        expect(updaterFailureCategory(nonArrayStatus) == .invalidMetadata, "U-META-04: non-array assets rejected")

        let duplicateAssets: [[String: Any]] = [
            ["name": "SHA256SUMS.txt", "browser_download_url": "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/SHA256SUMS.txt"],
            ["name": "SHA256SUMS.txt", "browser_download_url": "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/SHA256SUMS.txt"],
            ["name": "KeyKeyMac-UpdateAuth.json", "browser_download_url": "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/KeyKeyMac-UpdateAuth.json"],
            ["name": "KeyKeyMac-1.3.0.pkg", "browser_download_url": "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/KeyKeyMac-1.3.0.pkg"]
        ]
        let duplicateData = updaterReleaseJSON(assetsOverride: duplicateAssets)
        let duplicateStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                (duplicateData, updaterHTTPResponse(duplicateData, status: 200))
            }, policy: signedPolicy)
        }
        expect(updaterFailureCategory(duplicateStatus) == .invalidMetadata, "U-META-04: duplicate checksum asset rejected")

        // Wrong asset download URLs -> untrustedSource
        let badPkgURLs = [
            "https://github.com/other-owner/\(ch.repo)/releases/download/v1.3.0/KeyKeyMac-1.3.0.pkg",
            "https://github.com/\(ch.owner)/other-repo/releases/download/v1.3.0/KeyKeyMac-1.3.0.pkg",
            "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v9.9.9/KeyKeyMac-1.3.0.pkg",
            "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/KeyKeyMac-9.9.9.pkg",
            "http://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/KeyKeyMac-1.3.0.pkg",
            "https://evil.example/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/KeyKeyMac-1.3.0.pkg",
            "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/KeyKeyMac-1.3.0.pkg?token=1",
            "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/KeyKeyMac-1%2E2.0.pkg"
        ]
        for (idx, url) in badPkgURLs.enumerated() {
            let data = updaterReleaseJSON(pkgURL: url)
            let status = updaterStatusFor {
                await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                    (data, updaterHTTPResponse(data, status: 200))
                }, policy: signedPolicy)
            }
            expect(updaterFailureCategory(status) == .untrustedSource, "U-META-04: untrusted asset URL variant \(idx) rejected")
        }

        let badSumsURL = "https://github.com/other-owner/\(ch.repo)/releases/download/v1.3.0/SHA256SUMS.txt"
        let badSumsData = updaterReleaseJSON(sumsURL: badSumsURL)
        let badSumsStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                (badSumsData, updaterHTTPResponse(badSumsData, status: 200))
            }, policy: signedPolicy)
        }
        expect(updaterFailureCategory(badSumsStatus) == .untrustedSource, "U-META-04: untrusted checksum asset URL rejected")

        // Unrelated assets ignored, wrong-version installer ignored
        let extraAssets: [[String: Any]] = [
            ["name": "SHA256SUMS.txt", "browser_download_url": "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/SHA256SUMS.txt"],
            ["name": "KeyKeyMac-UpdateAuth.json", "browser_download_url": "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/KeyKeyMac-UpdateAuth.json"],
            ["name": "KeyKeyMac-1.3.0.pkg", "browser_download_url": "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/KeyKeyMac-1.3.0.pkg"],
            ["name": "notes.txt", "browser_download_url": "http://evil.example/notes.txt"]
        ]
        let extraData = updaterReleaseJSON(assetsOverride: extraAssets)
        let extraStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                (extraData, updaterHTTPResponse(extraData, status: 200))
            }, policy: signedPolicy)
        }
        expect(updaterCandidateFrom(extraStatus) != nil, "U-META-04: unrelated assets are ignored")
        let wrongVersionAssets: [[String: Any]] = [
            ["name": "SHA256SUMS.txt", "browser_download_url": "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/SHA256SUMS.txt"],
            ["name": "KeyKeyMac-UpdateAuth.json", "browser_download_url": "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/KeyKeyMac-UpdateAuth.json"],
            ["name": "KeyKeyMac-9.9.9.pkg", "browser_download_url": "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/KeyKeyMac-9.9.9.pkg"]
        ]
        let wrongVersionData = updaterReleaseJSON(assetsOverride: wrongVersionAssets)
        let wrongVersionStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                (wrongVersionData, updaterHTTPResponse(wrongVersionData, status: 200))
            }, policy: signedPolicy)
        }
        expect(updaterFailureCategory(wrongVersionStatus) == .invalidMetadata, "U-META-04: wrong-version installer asset rejected")

        // Redirect policy pure checks (each hop validated against the initial request URL)
        let allowedURL = URL(string: "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/KeyKeyMac-1.3.0.pkg")!
        let otherRepoURL = URL(string: "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.2.1/KeyKeyMac-1.2.1.pkg")!
        let otherOwnerURL = URL(string: "https://github.com/other-org/\(ch.repo)/releases/download/v1.3.0/KeyKeyMac-1.3.0.pkg")!
        let cdnURL = URL(string: "https://objects.githubusercontent.com/asset?sig=1")!
        let apiURL = ch.apiURL!
        expect(KeyKeyRedirectPolicy.allowsRedirect(nextHops: 1, to: allowedURL, from: allowedURL), "U-META-05: redirect hop 1 allowed")
        expect(KeyKeyRedirectPolicy.allowsRedirect(nextHops: 5, to: allowedURL, from: allowedURL), "U-META-05: redirect hop 5 allowed (per-transfer cap)")
        expect(!KeyKeyRedirectPolicy.allowsRedirect(nextHops: 6, to: allowedURL, from: allowedURL), "U-META-05: redirect hop 6 rejected")
        expect(!KeyKeyRedirectPolicy.allowsRedirect(nextHops: 0, to: allowedURL, from: allowedURL), "U-META-05: redirect hop 0 rejected")
        expect(KeyKeyRedirectPolicy.allowsRedirect(nextHops: 1, to: cdnURL, from: allowedURL), "U-META-05: allowlisted GitHub CDN host allowed")
        expect(!KeyKeyRedirectPolicy.allowsRedirect(nextHops: 1, to: URL(string: "https://foo.githubusercontent.com/asset")!, from: allowedURL), "U-META-05: arbitrary githubusercontent subdomain rejected (exact allowlist)")
        expect(!KeyKeyRedirectPolicy.allowsRedirect(nextHops: 1, to: URL(string: "https://githubusercontent.com/asset")!, from: allowedURL), "U-META-05: bare githubusercontent domain rejected")
        expect(!KeyKeyRedirectPolicy.allowsRedirect(nextHops: 1, to: otherRepoURL, from: allowedURL), "U-META-05: github.com redirect to different tag/asset rejected")
        expect(!KeyKeyRedirectPolicy.allowsRedirect(nextHops: 1, to: otherOwnerURL, from: allowedURL), "U-META-05: github.com redirect to different owner/repo rejected")
        expect(!KeyKeyRedirectPolicy.allowsRedirect(nextHops: 1, to: URL(string: "http://github.com/\(ch.owner)/\(ch.repo)")!, from: allowedURL), "U-META-05: plain HTTP redirect rejected")
        expect(!KeyKeyRedirectPolicy.allowsRedirect(nextHops: 1, to: URL(string: "https://evil.example/x")!, from: allowedURL), "U-META-05: off-host redirect rejected")
        expect(!KeyKeyRedirectPolicy.allowsRedirect(nextHops: 1, to: URL(string: "https://user:pass@github.com/x")!, from: allowedURL), "U-META-05: userinfo redirect rejected")
        expect(!KeyKeyRedirectPolicy.allowsRedirect(nextHops: 1, to: URL(string: "https://github.com:8443/x")!, from: allowedURL), "U-META-05: non-443 port redirect rejected")
        expect(!KeyKeyRedirectPolicy.allowsRedirect(nextHops: 1, to: URL(string: "file:///tmp/x")!, from: allowedURL), "U-META-05: file scheme redirect rejected")
        expect(KeyKeyRedirectPolicy.allowsRedirect(nextHops: 1, to: apiURL, from: apiURL), "U-META-05: API request kept on same URL")
        expect(!KeyKeyRedirectPolicy.allowsRedirect(nextHops: 1, to: otherOwnerURL, from: apiURL), "U-META-05: API redirect to a different URL rejected")
        expect(!KeyKeyRedirectPolicy.allowsRedirect(nextHops: 1, to: cdnURL, from: apiURL), "U-META-05: API redirect to CDN host rejected")
        expect(KeyKeyRedirectPolicy.isAllowedURL(URL(string: "https://github.com:443/x")!), "U-META-05: explicit port 443 allowed")
    }

    // MARK: U-DL — Fail-closed download/verify/staging/cleanup

    do {
        let pkgData = Data("KeyKeyMac verified installer payload".utf8)
        let pkgHex = updaterSHA256Hex(pkgData)
        let manifest = Data(updaterManifestLine(pkgHex, installerAssetName).utf8)
        let candidate = updaterCandidate()
        let fm = FileManager.default

        KeyKeyUpdateChecker.cleanupStaleStagingDirectories()
        let successTransport = updaterDownloadTransport(manifestData: manifest, installerData: pkgData)
        let successStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: candidate, transport: successTransport, policy: signedPolicy)
        }
        if case .verifiedReady(let installerURL, let assetName, let sha256, let authenticity) = successStatus {
            expect(assetName == installerAssetName, "U-DL-01: verified assetName matches selected installer")
            expect(sha256 == pkgHex, "U-DL-01: verified sha256 matches manifest/installer digest")
            expect(authenticity.keyFingerprint == updaterTestSigning.fingerprint
                   && authenticity.algorithm == "ed25519"
                   && authenticity.keyProvenance.contains(updaterTestSigning.fingerprint),
                   "U-DL-01: verified status carries project signature provenance")
            expect(fm.fileExists(atPath: installerURL.path), "U-DL-01: staged installer exists")
            let contents = (try? Data(contentsOf: installerURL)) ?? Data()
            expect(contents == pkgData, "U-DL-01: staged installer bytes equal downloaded payload")
            let attrs = try? fm.attributesOfItem(atPath: installerURL.path)
            let perms = (attrs?[.posixPermissions] as? NSNumber)?.intValue ?? 0
            expect((perms & 0o777) == 0o600, "U-DL-01: staged installer POSIX mode is 0600")
            let stageDir = installerURL.deletingLastPathComponent()
            expect(stageDir.lastPathComponent.hasPrefix("KeyKeyMac-Update-"), "U-DL-01: staging directory uses KeyKeyMac-Update prefix")
            let dirAttrs = try? fm.attributesOfItem(atPath: stageDir.path)
            let dirPerms = (dirAttrs?[.posixPermissions] as? NSNumber)?.intValue ?? 0
            expect((dirPerms & 0o777) == 0o700, "U-DL-01: staging directory POSIX mode is 0700")
            let statementURL = updaterChannel().validatedDownloadURL(
                rawTag: candidate.rawTag,
                assetName: KeyKeyUpdateAuthStatement.statementAssetName
            )!
            expect(successTransport.requests.count == 3
                   && successTransport.requests[0].url == statementURL
                   && successTransport.requests[1].url == candidate.checksum.downloadURL
                   && successTransport.requests[2].url == candidate.installer.downloadURL
                   && successTransport.requests[0].acceptJSON == false,
                   "U-DL-01: statement, manifest, then installer are downloaded without JSON Accept header")
            KeyKeyUpdateChecker.cleanupStagingDirectory(containing: installerURL)
            expect(!fm.fileExists(atPath: installerURL.path) && !fm.fileExists(atPath: stageDir.path),
                   "U-DL-01: cleanup helper removes staged file and staging directory")
            KeyKeyUpdateChecker.cleanupStagingDirectory(containing: installerURL)
            let stagingAfterRepeat = Set(updaterStagingDirs().map { $0.standardizedFileURL.path })
            expect(!fm.fileExists(atPath: installerURL.path)
                   && !fm.fileExists(atPath: stageDir.path)
                   && !stagingAfterRepeat.contains(stageDir.standardizedFileURL.path),
                   "U-DL-01: cleanup helper is safe for already-removed staging path")

            // Cleanup must never delete unrelated temp files or another run's staging base.
            let activeBase = KeyKeyUpdateChecker.stagingBaseDirectory().standardizedFileURL
            let marker = activeBase.appendingPathComponent("KeyKeyUpdateTestMarker-\(UUID().uuidString).txt")
            try? Data("keep".utf8).write(to: marker)
            KeyKeyUpdateChecker.cleanupStaleStagingDirectories()
            expect(fm.fileExists(atPath: marker.path), "U-DL-01: stale cleanup leaves unrelated temp files untouched")
            try? fm.removeItem(at: marker)
        } else {
            expect(false, "U-DL-01: valid manifest and installer return verifiedReady (got \(successStatus))")
        }

        // Manifest failures happen before installer download
        let validOtherManifest = Data(updaterManifestLine(validHex, "Other-1.3.0.dmg").utf8)
        let missingEntryTransport = updaterDownloadTransport(manifestData: validOtherManifest, installerData: pkgData)
        let missingEntryStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: candidate, transport: missingEntryTransport, policy: signedPolicy)
        }
        expect(updaterFailureCategory(missingEntryStatus) == .missingChecksum
               && missingEntryTransport.requests.count == 2
               && updaterStagingDirs().isEmpty,
               "U-DL-02: missing manifest entry fails before installer fetch with no staging")

        let badManifest = Data("\(String(repeating: "a", count: 63))  \(installerAssetName)\n".utf8)
        let malformedTransport = updaterDownloadTransport(manifestData: badManifest, installerData: pkgData)
        let malformedStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: candidate, transport: malformedTransport, policy: signedPolicy)
        }
        expect(updaterFailureCategory(malformedStatus) == .malformedChecksum
               && malformedTransport.requests.count == 2
               && updaterStagingDirs().isEmpty,
               "U-DL-02: malformed manifest fails before installer fetch with no staging")

        let manifest500Transport = updaterDownloadTransport(manifestData: manifest, installerData: pkgData, manifestStatus: 500)
        let manifest500Status = updaterStatusFor {
            await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: candidate, transport: manifest500Transport, policy: signedPolicy)
        }
        if case .failed(.network(let code, _)) = manifest500Status {
            expect(code == 500 && manifest500Transport.requests.count == 2, "U-DL-02: manifest HTTP 500 maps to network failure")
        } else {
            expect(false, "U-DL-02: manifest HTTP 500 fails")
        }

        let manifestBigHeaderTransport = updaterDownloadTransport(
            manifestData: manifest,
            installerData: pkgData,
            manifestHeaders: ["Content-Length": "\(KeyKeyChecksumManifest.maxBytes + 1)"]
        )
        let manifestBigHeaderStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: candidate, transport: manifestBigHeaderTransport, policy: signedPolicy)
        }
        expect(updaterFailureCategory(manifestBigHeaderStatus) == .sizeLimit
               && manifestBigHeaderTransport.requests.count == 2,
               "U-DL-02: declared oversized manifest maps to sizeLimit before installer fetch")

        // API digest mismatch between GitHub digest and manifest digest
        let apiMismatchCandidate = updaterCandidate(apiDigest: "sha256:" + zeroHex)
        let apiMismatchTransport = updaterDownloadTransport(manifestData: manifest, installerData: pkgData)
        let apiMismatchStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: apiMismatchCandidate, transport: apiMismatchTransport, policy: signedPolicy)
        }
        if case .failed(.checksumMismatch(let expected, let actual)) = apiMismatchStatus {
            expect(expected == zeroHex && actual == pkgHex, "U-DL-02: API digest mismatch reports expected/actual")
        } else {
            expect(false, "U-DL-02: API digest mismatch fails")
        }
        expect(apiMismatchTransport.requests.count == 2 && updaterStagingDirs().isEmpty,
               "U-DL-02: API digest mismatch fails before installer fetch with no staging")

        // Valid GitHub API installer digest must equal the manifest digest (sha256: prefix stripped).
        let sumsHex = updaterSHA256Hex(manifest)
        let apiMatchCandidate = updaterCandidate(apiDigest: "sha256:" + pkgHex.uppercased())
        expect(apiMatchCandidate.checksum.apiDigest == nil, "U-DL-02: candidate checksum digest absent by default")
        let apiMatchTransport = updaterDownloadTransport(manifestData: manifest, installerData: pkgData)
        let apiMatchStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: apiMatchCandidate, transport: apiMatchTransport, policy: signedPolicy)
        }
        if case .verifiedReady(_, let assetName, let sha256, _) = apiMatchStatus {
            expect(assetName == installerAssetName && sha256 == pkgHex,
                   "U-DL-01: valid GitHub API installer digest matching manifest verifies")
        } else {
            expect(false, "U-DL-01: valid GitHub API installer digest matching manifest verifies (got \(apiMatchStatus))")
        }

        // Checksum asset API digest: valid matching digest succeeds; mismatch fails before installer fetch.
        let sumsDigestHex = sumsHex
        let checksumDigestCandidate = KeyKeyReleaseCandidate(
            rawTag: candidate.rawTag,
            version: candidate.version,
            releasePageURL: candidate.releasePageURL,
            installer: candidate.installer,
            checksum: KeyKeyReleaseAsset(
                name: candidate.checksum.name,
                downloadURL: candidate.checksum.downloadURL,
                apiDigest: "sha256:" + sumsDigestHex
            )
        )
        let checksumDigestTransport = updaterDownloadTransport(manifestData: manifest, installerData: pkgData)
        let checksumDigestStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: checksumDigestCandidate, transport: checksumDigestTransport, policy: signedPolicy)
        }
        if case .verifiedReady = checksumDigestStatus {
            expect(checksumDigestTransport.requests.count == 3, "U-DL-01: matching checksum asset API digest verifies manifest")
        } else {
            expect(false, "U-DL-01: matching checksum asset API digest verifies manifest (got \(checksumDigestStatus))")
        }
        let badChecksumDigestCandidate = KeyKeyReleaseCandidate(
            rawTag: candidate.rawTag,
            version: candidate.version,
            releasePageURL: candidate.releasePageURL,
            installer: candidate.installer,
            checksum: KeyKeyReleaseAsset(
                name: candidate.checksum.name,
                downloadURL: candidate.checksum.downloadURL,
                apiDigest: "sha256:" + zeroHex
            )
        )
        let badChecksumDigestTransport = updaterDownloadTransport(manifestData: manifest, installerData: pkgData)
        let badChecksumDigestStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: badChecksumDigestCandidate, transport: badChecksumDigestTransport, policy: signedPolicy)
        }
        expect(updaterFailureCategory(badChecksumDigestStatus) == .checksumMismatch
               && badChecksumDigestTransport.requests.count == 2
               && updaterStagingDirs().isEmpty,
               "U-DL-02: checksum asset API digest mismatch fails before installer fetch with no staging")

        // Installer hash mismatch
        let mismatchedManifest = Data(updaterManifestLine(zeroHex, installerAssetName).utf8)
        let hashMismatchTransport = updaterDownloadTransport(manifestData: mismatchedManifest, installerData: pkgData)
        let hashMismatchStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: candidate, transport: hashMismatchTransport, policy: signedPolicy)
        }
        if case .failed(.checksumMismatch(let expected, let actual)) = hashMismatchStatus {
            expect(expected == zeroHex && actual == pkgHex, "U-DL-02: installer hash mismatch reports expected/actual and leaks no staging")
        } else {
            expect(false, "U-DL-02: installer hash mismatch fails")
        }
        expect(hashMismatchTransport.requests.count == 3 && updaterStagingDirs().isEmpty,
               "U-DL-02: installer hash mismatch leaves no staging directory")

        // Empty installer
        let emptyHex = updaterSHA256Hex(Data())
        let emptyManifest = Data(updaterManifestLine(emptyHex, installerAssetName).utf8)
        let emptyTransport = updaterDownloadTransport(manifestData: emptyManifest, installerData: Data())
        let emptyStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: candidate, transport: emptyTransport, policy: signedPolicy)
        }
        expect(updaterFailureCategory(emptyStatus) == .sizeLimit && updaterStagingDirs().isEmpty,
               "U-DL-02: empty installer payload maps to sizeLimit with no staging")

        // Oversized installer (declared Content-Length checked before body cap)
        let oversizedTransport = updaterDownloadTransport(
            manifestData: manifest,
            installerData: pkgData,
            installerHeaders: ["Content-Length": "\(KeyKeyUpdateChecker.maxInstallerBytes + 1)"]
        )
        let oversizedStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: candidate, transport: oversizedTransport, policy: signedPolicy)
        }
        expect(updaterFailureCategory(oversizedStatus) == .sizeLimit && updaterStagingDirs().isEmpty,
               "U-DL-02: oversized installer maps to sizeLimit with no staging")

        let installer500Transport = updaterDownloadTransport(manifestData: manifest, installerData: pkgData, installerStatus: 500)
        let installer500Status = updaterStatusFor {
            await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: candidate, transport: installer500Transport, policy: signedPolicy)
        }
        if case .failed(.network(let code, _)) = installer500Status {
            expect(code == 500 && updaterStagingDirs().isEmpty, "U-DL-02: installer HTTP 500 maps to network failure with no staging")
        } else {
            expect(false, "U-DL-02: installer HTTP 500 fails")
        }

        // Cancellation during manifest and installer fetch
        let cancelManifestTransport = updaterDownloadTransport(
            manifestData: manifest,
            installerData: pkgData,
            throwOnManifest: CancellationError()
        )
        let cancelManifestStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: candidate, transport: cancelManifestTransport, policy: signedPolicy)
        }
        expect(cancelManifestStatus == .idle && updaterStagingDirs().isEmpty && cancelManifestTransport.requests.count == 2,
               "U-DL-03: cancellation during manifest fetch returns idle with no staging")

        let cancelInstallerTransport = updaterDownloadTransport(
            manifestData: manifest,
            installerData: pkgData,
            throwOnInstaller: CancellationError()
        )
        let cancelInstallerStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: candidate, transport: cancelInstallerTransport, policy: signedPolicy)
        }
        expect(cancelInstallerStatus == .idle && updaterStagingDirs().isEmpty && cancelInstallerTransport.requests.count == 3,
               "U-DL-03: cancellation during installer fetch returns idle with no staging")

        // Malformed candidate API digest fails before network
        let malformedDigestCandidate = updaterCandidate(apiDigest: "sha256:xyz")
        let noNetwork = UpdaterMockTransport { _, _ in
            throw URLError(.badServerResponse)
        }
        let malformedDigestStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: malformedDigestCandidate, transport: noNetwork, policy: signedPolicy)
        }
        expect(updaterFailureCategory(malformedDigestStatus) == .malformedChecksum && noNetwork.requests.isEmpty,
               "U-DL-03: malformed candidate API digest rejected before network")

        // Untrusted candidate URLs (owner/repo/tag/asset mismatch)
        let ch = updaterChannel()
        let baseCandidate = updaterCandidate()
        let badCandidateURLs: [URL] = [
            URL(string: "https://github.com/other-owner/\(ch.repo)/releases/download/v1.3.0/KeyKeyMac-1.3.0.pkg")!,
            URL(string: "https://github.com/\(ch.owner)/other-repo/releases/download/v1.3.0/KeyKeyMac-1.3.0.pkg")!,
            URL(string: "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v9.9.9/KeyKeyMac-1.3.0.pkg")!,
            URL(string: "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/KeyKeyMac-9.9.9.pkg")!,
            URL(string: "http://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/KeyKeyMac-1.3.0.pkg")!
        ]
        for (idx, badURL) in badCandidateURLs.enumerated() {
            let badCandidate = KeyKeyReleaseCandidate(
                rawTag: baseCandidate.rawTag,
                version: baseCandidate.version,
                releasePageURL: baseCandidate.releasePageURL,
                installer: KeyKeyReleaseAsset(name: baseCandidate.installer.name, downloadURL: badURL, apiDigest: nil),
                checksum: baseCandidate.checksum
            )
            let transport = UpdaterMockTransport { _, _ in
                throw URLError(.badServerResponse)
            }
            let status = updaterStatusFor {
                await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: badCandidate, transport: transport, policy: signedPolicy)
            }
            expect(updaterFailureCategory(status) == .untrustedSource && transport.requests.isEmpty && updaterStagingDirs().isEmpty,
                   "U-CHAN-03: candidate URL mismatch variant \(idx) rejected before network")
        }

        // Bad page/checksum URLs also rejected before network
        let badPageCandidate = KeyKeyReleaseCandidate(
            rawTag: baseCandidate.rawTag,
            version: baseCandidate.version,
            releasePageURL: URL(string: "https://github.com/other-owner/\(ch.repo)/releases/tag/v1.3.0")!,
            installer: baseCandidate.installer,
            checksum: baseCandidate.checksum
        )
        let badPageTransport = UpdaterMockTransport { _, _ in throw URLError(.badServerResponse) }
        let badPageStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: badPageCandidate, transport: badPageTransport, policy: signedPolicy)
        }
        expect(updaterFailureCategory(badPageStatus) == .untrustedSource && badPageTransport.requests.isEmpty,
               "U-CHAN-03: candidate release page mismatch rejected before network")

        let badChecksumCandidate = KeyKeyReleaseCandidate(
            rawTag: baseCandidate.rawTag,
            version: baseCandidate.version,
            releasePageURL: baseCandidate.releasePageURL,
            installer: baseCandidate.installer,
            checksum: KeyKeyReleaseAsset(
                name: "SHA256SUMS.txt",
                downloadURL: URL(string: "https://github.com/other-owner/\(ch.repo)/releases/download/v1.3.0/SHA256SUMS.txt")!,
                apiDigest: nil
            )
        )
        let badChecksumTransport = UpdaterMockTransport { _, _ in throw URLError(.badServerResponse) }
        let badChecksumStatus = updaterStatusFor {
            await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: badChecksumCandidate, transport: badChecksumTransport, policy: signedPolicy)
        }
        expect(updaterFailureCategory(badChecksumStatus) == .untrustedSource && badChecksumTransport.requests.isEmpty,
               "U-CHAN-03: candidate checksum URL mismatch rejected before network")
    }

    // MARK: T-ISO-02 — Per-run updater staging base scoping and scoped cleanup

    do {
        KeyKeyTestIsolation.setEnvironmentOverridesIfNeeded()
        let fm = FileManager.default
        let activeBaseURL = KeyKeyUpdateChecker.stagingBaseDirectory()
        let activeBasePath = activeBaseURL.standardizedFileURL.path

        // A foreign base simulating another concurrent run or real host temp artifacts.
        let foreignBase = KeyKeyTestIsolation.makeDirectory(prefix: "ForeignStagingBase")
        defer { KeyKeyTestIsolation.remove(foreignBase) }
        let foreignUpdateDir = (foreignBase as NSString).appendingPathComponent("KeyKeyMac-Update-foreign-run")
        try? fm.createDirectory(atPath: foreignUpdateDir, withIntermediateDirectories: true)
        let foreignMarker = (foreignUpdateDir as NSString).appendingPathComponent("owner-marker.txt")
        try? Data("foreign-run".utf8).write(to: URL(fileURLWithPath: foreignMarker))

        // A sibling base next to the active base must also remain untouched.
        let siblingBase = KeyKeyTestIsolation.makeDirectory(prefix: "SiblingStagingBase")
        defer { KeyKeyTestIsolation.remove(siblingBase) }
        let siblingUpdateDir = (siblingBase as NSString).appendingPathComponent("KeyKeyMac-Update-sibling")
        try? fm.createDirectory(atPath: siblingUpdateDir, withIntermediateDirectories: true)

        // Active-base stale staging dir, unrelated non-prefix marker, and an escaping symlink.
        let staleDir = (activeBasePath as NSString).appendingPathComponent("KeyKeyMac-Update-stale-\(UUID().uuidString)")
        try? fm.createDirectory(atPath: staleDir, withIntermediateDirectories: true)
        let unrelatedMarker = (activeBasePath as NSString).appendingPathComponent("KeyKeyUpdateTestMarker-\(UUID().uuidString).txt")
        try? Data("keep".utf8).write(to: URL(fileURLWithPath: unrelatedMarker))
        defer { try? fm.removeItem(atPath: unrelatedMarker) }
        let escapeLink = (activeBasePath as NSString).appendingPathComponent("KeyKeyMac-Update-link-\(UUID().uuidString)")
        try? fm.createSymbolicLink(atPath: escapeLink, withDestinationPath: foreignUpdateDir)
        defer { try? fm.removeItem(atPath: escapeLink) }

        let listedBefore = updaterStagingDirs()
        expect(listedBefore.contains { $0.standardizedFileURL.path == staleDir },
               "T-ISO-02: staging enumeration uses per-run base and includes active stale staging dir")
        expect(!listedBefore.contains {
            $0.standardizedFileURL.path == foreignUpdateDir || $0.standardizedFileURL.path == escapeLink
        },
               "T-ISO-02: staging enumeration never scans sibling/foreign base or symlink entries")

        KeyKeyUpdateChecker.cleanupStaleStagingDirectories()
        expect(!fm.fileExists(atPath: staleDir),
               "T-ISO-02: scoped stale cleanup removes active-base staging dir")
        expect(fm.fileExists(atPath: unrelatedMarker),
               "T-ISO-02: scoped stale cleanup leaves unrelated non-prefix file inside base intact")
        expect(fm.fileExists(atPath: foreignMarker) && fm.fileExists(atPath: siblingUpdateDir),
               "T-ISO-02: scoped stale cleanup leaves foreign and sibling KeyKeyMac-Update-* dirs intact")
        expect(fm.fileExists(atPath: foreignMarker),
               "T-ISO-02: symlink entry inside base is never followed to delete outside target")

        // Another live Preferences instance's verified-ready staging dir has no handoff marker;
        // its owning PID keeps another instance's stale cleanup from deleting it.
        let liveOwnedDir = (activeBasePath as NSString).appendingPathComponent("KeyKeyMac-Update-live-\(UUID().uuidString)")
        try? fm.createDirectory(atPath: liveOwnedDir, withIntermediateDirectories: true)
        let liveOwnerMarker = (liveOwnedDir as NSString).appendingPathComponent(KeyKeyUpdateChecker.stagingOwnerMarkerFileName)
        let liveInstall = (liveOwnedDir as NSString).appendingPathComponent("KeyKeyMac-1.3.0.pkg")
        try? Data("\(getppid())".utf8).write(to: URL(fileURLWithPath: liveOwnerMarker))
        try? Data("live-owned".utf8).write(to: URL(fileURLWithPath: liveInstall))
        KeyKeyUpdateChecker.cleanupStaleStagingDirectories()
        expect(fm.fileExists(atPath: liveInstall) && fm.fileExists(atPath: liveOwnedDir),
               "T-ISO-02: stale cleanup preserves another live Preferences instance's active staging")
        KeyKeyUpdateChecker.cleanupStagingDirectory(containing: URL(fileURLWithPath: liveInstall))
        expect(fm.fileExists(atPath: liveInstall),
               "T-ISO-02: targeted cleanup also preserves another live instance's active staging")
        try? Data("999999".utf8).write(to: URL(fileURLWithPath: liveOwnerMarker))
        KeyKeyUpdateChecker.cleanupStaleStagingDirectories()
        expect(!fm.fileExists(atPath: liveOwnedDir),
               "T-ISO-02: stale cleanup removes staging owned by a dead process")

        // Explicit baseDir overload cleans only the requested base.
        let siblingStale = (siblingBase as NSString).appendingPathComponent("KeyKeyMac-Update-sibling-stale")
        try? fm.createDirectory(atPath: siblingStale, withIntermediateDirectories: true)
        let siblingMarker = (siblingBase as NSString).appendingPathComponent("KeyKeyUpdateSiblingMarker-\(UUID().uuidString).txt")
        try? Data("keep-sibling".utf8).write(to: URL(fileURLWithPath: siblingMarker))
        let otherBaseStale = (activeBasePath as NSString).appendingPathComponent("KeyKeyMac-Update-other-\(UUID().uuidString)")
        try? fm.createDirectory(atPath: otherBaseStale, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: otherBaseStale) }
        KeyKeyUpdateChecker.cleanupStaleStagingDirectories(baseDir: URL(fileURLWithPath: siblingBase, isDirectory: true))
        expect(!fm.fileExists(atPath: siblingStale)
               && !fm.fileExists(atPath: siblingUpdateDir)
               && fm.fileExists(atPath: siblingMarker)
               && fm.fileExists(atPath: otherBaseStale)
               && fm.fileExists(atPath: foreignMarker),
               "T-ISO-02: baseDir overload cleans only the requested base and preserves non-staging markers and other bases")

        // cleanupStagingDirectory(containing:) refuses targets outside the resolved base.
        let foreignInstaller = (foreignUpdateDir as NSString).appendingPathComponent("KeyKeyMac-1.3.0.pkg")
        try? Data("foreign".utf8).write(to: URL(fileURLWithPath: foreignInstaller))
        KeyKeyUpdateChecker.cleanupStagingDirectory(
            containing: URL(fileURLWithPath: foreignInstaller),
            baseDir: activeBaseURL
        )
        expect(fm.fileExists(atPath: foreignUpdateDir) && fm.fileExists(atPath: foreignMarker),
               "T-ISO-02: scoped cleanupStagingDirectory refuses target outside resolved base")

        // Invalid/relative/empty env overrides fall back to the production default temp dir.
        let envKey = "KEYKEY_UPDATE_STAGING_ROOT"
        let savedRaw = ProcessInfo.processInfo.environment[envKey]
        defer {
            if let saved = savedRaw {
                setenv(envKey, saved, 1)
            } else {
                unsetenv(envKey)
            }
        }
        let defaultTempPath = FileManager.default.temporaryDirectory.standardizedFileURL.path
        setenv(envKey, "relative/staging", 1)
        expect(KeyKeyUpdateChecker.stagingBaseDirectory().standardizedFileURL.path == defaultTempPath,
               "T-ISO-02: relative KEYKEY_UPDATE_STAGING_ROOT override is ignored (default temp base)")
        setenv(envKey, "", 1)
        expect(KeyKeyUpdateChecker.stagingBaseDirectory().standardizedFileURL.path == defaultTempPath,
               "T-ISO-02: empty KEYKEY_UPDATE_STAGING_ROOT override is ignored (default temp base)")
        setenv(envKey, foreignBase, 1)
        expect(KeyKeyUpdateChecker.stagingBaseDirectory().standardizedFileURL.path
                 == URL(fileURLWithPath: foreignBase).standardizedFileURL.path,
               "T-ISO-02: absolute KEYKEY_UPDATE_STAGING_ROOT override is honored")
        if let saved = savedRaw {
            setenv(envKey, saved, 1)
        } else {
            unsetenv(envKey)
        }
        expect(KeyKeyUpdateChecker.stagingBaseDirectory().standardizedFileURL.path == activeBasePath,
               "T-ISO-02: restored per-run staging base remains active for subsequent updater tests")
    }

    // MARK: U-UI — Trilingual strings and explicit Open Installer coordinator

    do {
        struct FailureExpectation {
            let failure: KeyKeyUpdateFailure
            let detailToken: String
            let enTokens: [String]
            let hkTokens: [String]
            let cnTokens: [String]
        }

        let expectations: [FailureExpectation] = [
            FailureExpectation(
                failure: .network(statusCode: 404, detail: "HTTP 404"),
                detailToken: "HTTP 404",
                enTokens: ["retry", "release page"],
                hkTokens: ["重試", "發佈頁面"],
                cnTokens: ["重试", "发布页面"]
            ),
            FailureExpectation(
                failure: .network(statusCode: nil, detail: "offline"),
                detailToken: "offline",
                enTokens: ["retry"],
                hkTokens: ["重試"],
                cnTokens: ["重试"]
            ),
            FailureExpectation(
                failure: .invalidMetadata("bad metadata"),
                detailToken: "bad metadata",
                enTokens: ["retry"],
                hkTokens: ["重試"],
                cnTokens: ["重试"]
            ),
            FailureExpectation(
                failure: .untrustedSource("owner mismatch"),
                detailToken: "owner mismatch",
                enTokens: ["do not install", "build from source"],
                hkTokens: ["不要安裝", "從原始碼"],
                cnTokens: ["不要安装", "从源代码"]
            ),
            FailureExpectation(
                failure: .missingChecksumEntry("missing entry"),
                detailToken: "missing entry",
                enTokens: ["do not install", "retry", "build from source"],
                hkTokens: ["不要安裝", "重試", "從原始碼"],
                cnTokens: ["不要安装", "重试", "从源代码"]
            ),
            FailureExpectation(
                failure: .malformedChecksum("bad hex"),
                detailToken: "bad hex",
                enTokens: ["do not install", "retry", "build from source"],
                hkTokens: ["不要安裝", "重試", "從原始碼"],
                cnTokens: ["不要安装", "重试", "从源代码"]
            ),
            FailureExpectation(
                failure: .checksumMismatch(expected: validHex, actual: zeroHex),
                detailToken: validHex,
                enTokens: ["do not install", "retry", "release page"],
                hkTokens: ["不要安裝", "重試", "發佈頁面"],
                cnTokens: ["不要安装", "重试", "发布页面"]
            ),
            FailureExpectation(
                failure: .sizeLimitExceeded("too large"),
                detailToken: "too large",
                enTokens: ["retry", "build from source"],
                hkTokens: ["重試", "從原始碼"],
                cnTokens: ["重试", "从源代码"]
            ),
            FailureExpectation(
                failure: .diskWrite("no space"),
                detailToken: "no space",
                enTokens: ["retry", "disk"],
                hkTokens: ["重試", "磁碟"],
                cnTokens: ["重试", "磁盘"]
            ),
            FailureExpectation(
                failure: .launchFailed("open failed"),
                detailToken: "open failed",
                enTokens: ["check for updates", "download the installer again", "release page"],
                hkTokens: ["檢查更新", "重新下載", "發佈頁面"],
                cnTokens: ["检查更新", "重新下载", "发布页面"]
            )
        ]

        for (idx, exp) in expectations.enumerated() {
            let hk = KeyKeyUpdateStrings.failureText(exp.failure, lang: "zh-HK")
            let cn = KeyKeyUpdateStrings.failureText(exp.failure, lang: "zh-CN")
            let en = KeyKeyUpdateStrings.failureText(exp.failure, lang: "en")
            expect(!hk.title.isEmpty && !hk.guidance.isEmpty && hk.detail.contains(exp.detailToken),
                   "U-UI-01: zh-HK failure \(idx) title/guidance/detail populated")
            expect(!cn.title.isEmpty && !cn.guidance.isEmpty && cn.detail.contains(exp.detailToken),
                   "U-UI-01: zh-CN failure \(idx) title/guidance/detail populated")
            expect(!en.title.isEmpty && !en.guidance.isEmpty && en.detail.contains(exp.detailToken),
                   "U-UI-01: en failure \(idx) title/guidance/detail populated")
            expect(exp.hkTokens.allSatisfy { hk.guidance.contains($0) },
                   "U-UI-01: zh-HK failure \(idx) guidance actionable")
            expect(exp.cnTokens.allSatisfy { cn.guidance.contains($0) },
                   "U-UI-01: zh-CN failure \(idx) guidance actionable")
            let lowerEN = en.guidance.lowercased()
            expect(exp.enTokens.allSatisfy { lowerEN.contains($0.lowercased()) },
                   "U-UI-01: en failure \(idx) guidance actionable")
        }
        let mismatchDetail = KeyKeyUpdateStrings.failureText(
            .checksumMismatch(expected: validHex, actual: zeroHex),
            lang: "en"
        ).detail
        expect(mismatchDetail.contains(validHex) && mismatchDetail.contains(zeroHex),
               "U-UI-01: mismatch technical detail includes full expected/actual digests")
        let launchFailedHK = KeyKeyUpdateStrings.failureText(.launchFailed("x"), lang: "zh-HK").guidance
        let launchFailedCN = KeyKeyUpdateStrings.failureText(.launchFailed("x"), lang: "zh-CN").guidance
        let launchFailedEN = KeyKeyUpdateStrings.failureText(.launchFailed("x"), lang: "en").guidance
        expect(!launchFailedHK.contains("權限") && !launchFailedCN.contains("权限")
               && !launchFailedEN.lowercased().contains("permission"),
               "U-UI-01: launchFailed guidance does not suggest checking permissions for a deleted staged file")

        let verifiedAuth = KeyKeyVerifiedAuthenticity.projectSigned(keyFingerprint: updaterTestSigning.fingerprint)
        let verifiedHK = KeyKeyUpdateStrings.verifiedText(assetName: installerAssetName, sha256: validHex, authenticity: verifiedAuth, lang: "zh-HK")
        let verifiedCN = KeyKeyUpdateStrings.verifiedText(assetName: installerAssetName, sha256: validHex, authenticity: verifiedAuth, lang: "zh-CN")
        let verifiedEN = KeyKeyUpdateStrings.verifiedText(assetName: installerAssetName, sha256: validHex, authenticity: verifiedAuth, lang: "en")
        for (lang, text) in [("zh-HK", verifiedHK), ("zh-CN", verifiedCN), ("en", verifiedEN)] {
            expect(!text.title.isEmpty && text.guidance.contains(installerAssetName) && text.guidance.contains(validHex) && text.detail.contains(validHex),
                   "U-UI-02: \(lang) verified text includes full sha256 and asset name")
            expect(text.guidance.contains(updaterTestSigning.fingerprint)
                   && text.guidance.contains(verifiedAuth.keyProvenance)
                   && text.detail.contains(updaterTestSigning.fingerprint),
                   "U-UI-01: \(lang) verified text includes key fingerprint and provenance")
        }
        let availableEN = KeyKeyUpdateStrings.updateAvailableText(version: "1.3.0", lang: "en")
        expect(availableEN.guidance.contains("1.3.0") && availableEN.detail.contains("1.3.0"),
               "U-UI-02: updateAvailableText includes version")

        // Coordinator: check does not open anything
        let pkgData = Data("coordinator installer bytes".utf8)
        let pkgHex = updaterSHA256Hex(pkgData)
        let manifestData = Data(updaterManifestLine(pkgHex, installerAssetName).utf8)
        let metaData = updaterReleaseJSON()
        var openCalls: [URL] = []
        let coordinatorTransport = UpdaterMockTransport { url, _ in
            if url == updaterChannel().apiURL {
                return (metaData, updaterHTTPResponse(metaData, status: 200))
            }
            if url.lastPathComponent == KeyKeyUpdateAuthStatement.statementAssetName {
                let stmt = updaterValidStatement(manifestData: manifestData)
                return (stmt, updaterHTTPResponse(stmt, status: 200))
            }
            if url.lastPathComponent == "SHA256SUMS.txt" {
                return (manifestData, updaterHTTPResponse(manifestData, status: 200))
            }
            return (pkgData, updaterHTTPResponse(pkgData, status: 200))
        }
        let coordinator = KeyKeyUpdateCoordinator(
            transport: coordinatorTransport,
            policy: signedPolicy,
            opener: { url in
                openCalls.append(url)
                return true
            }
        )
        var statuses: [KeyKeyUpdateStatus] = []
        coordinator.startCheck { statuses.append($0) }
        expect(statuses.first == .checking, "U-UI-02: coordinator emits checking state")
        let gotCandidate = updaterWaitUntil {
            if case .updateAvailable = statuses.last { return true }
            return false
        }
        expect(gotCandidate && openCalls.isEmpty, "U-UI-02: metadata check completes without opening any installer")
        var downloadedCandidate: KeyKeyReleaseCandidate?
        if case .updateAvailable(let candidate) = statuses.last {
            downloadedCandidate = candidate
        }
        expect(downloadedCandidate != nil, "U-UI-02: coordinator exposes candidate for download")
        guard let candidateToDownload = downloadedCandidate else {
            expect(false, "U-UI-02: missing candidate blocks remaining coordinator tests")
            return
        }
        coordinator.startDownload(candidate: candidateToDownload) { statuses.append($0) }
        expect(statuses.last == .downloading(progress: 0.3), "U-UI-02: coordinator emits downloading state")
        let gotVerified = updaterWaitUntil {
            if case .verifiedReady = statuses.last { return true }
            return false
        }
        expect(gotVerified && openCalls.isEmpty, "U-UI-02: verified download does not auto-open installer")
        var stagedURL: URL?
        if case .verifiedReady(let url, let assetName, let sha256, let authenticity) = statuses.last {
            stagedURL = url
            expect(assetName == installerAssetName && sha256 == pkgHex && FileManager.default.fileExists(atPath: url.path),
                   "U-UI-02: verified status reports asset/digest and staged file")
            expect(authenticity.algorithm == "ed25519"
                   && authenticity.keyFingerprint == updaterTestSigning.fingerprint
                   && authenticity.keyProvenance.contains(updaterTestSigning.fingerprint)
                   && authenticity.statementAssetName == KeyKeyUpdateAuthStatement.statementAssetName,
                   "U-UI-01: verified status reports signature key provenance and fingerprint")
        }
        guard let firstStaged = stagedURL else {
            expect(false, "U-UI-02: missing staged URL blocks remaining coordinator tests")
            return
        }
        let openResult = coordinator.openVerifiedInstaller()
        expect(openResult == nil && openCalls.count == 1 && openCalls.first == firstStaged,
               "U-UI-02: explicit Open Installer calls opener exactly once and consumes verified state")
        let repeatOpen = coordinator.openVerifiedInstaller()
        expect(repeatOpen == nil && openCalls.count == 1,
               "U-UI-02: ready state consumed after successful handoff (no repeat open)")
        let cancelStatus = coordinator.cancel()
        expect(cancelStatus == .idle && FileManager.default.fileExists(atPath: firstStaged.path),
               "U-UI-02: cancel returns idle but preserves handed-off installer during grace period")
        KeyKeyUpdateChecker.cleanupStaleStagingDirectories()
        expect(FileManager.default.fileExists(atPath: firstStaged.path),
               "U-UI-02: launch/termination stale cleanup preserves handed-off installer during grace period")
        KeyKeyUpdateChecker.cleanupStaleStagingDirectories(gracePeriod: 0)
        expect(!FileManager.default.fileExists(atPath: firstStaged.path)
               && !FileManager.default.fileExists(atPath: firstStaged.deletingLastPathComponent().path),
               "U-UI-02: handed-off installer removed once the grace period expires")

        // Coordinator: failed open surfaces launchFailed, cleans staging, and clears state
        var failingOpenCount = 0
        let failingCoordinator = KeyKeyUpdateCoordinator(
            transport: updaterDownloadTransport(manifestData: manifestData, installerData: pkgData),
            policy: signedPolicy,
            opener: { _ in
                failingOpenCount += 1
                return false
            }
        )
        var failingStatuses: [KeyKeyUpdateStatus] = []
        failingCoordinator.startDownload(candidate: candidateToDownload) { failingStatuses.append($0) }
        let failingVerified = updaterWaitUntil {
            if case .verifiedReady = failingStatuses.last { return true }
            return false
        }
        var failingStagedURL: URL?
        if case .verifiedReady(let url, _, _, _) = failingStatuses.last {
            failingStagedURL = url
        }
        expect(failingVerified && failingStagedURL != nil && failingOpenCount == 0,
               "U-UI-03: failed-open setup verifies without auto-opening")
        let failedOpenStatus = failingCoordinator.openVerifiedInstaller()
        if case .failed(.launchFailed) = failedOpenStatus {
            expect(failingOpenCount == 1, "U-UI-03: failed explicit open reports launchFailed")
        } else {
            expect(false, "U-UI-03: failed explicit open returns launchFailed")
        }
        if let staged = failingStagedURL {
            expect(!FileManager.default.fileExists(atPath: staged.path)
                   && !FileManager.default.fileExists(atPath: staged.deletingLastPathComponent().path),
                   "U-UI-03: failed explicit open cleans up staged installer")
        }
        let secondOpen = failingCoordinator.openVerifiedInstaller()
        expect(secondOpen == nil && failingOpenCount == 1, "U-UI-03: state cleared after failed open (no repeat open)")

        // Coordinator: cancellation race with an in-flight download that still completes
        // must not leave a staged installer behind.
        do {
            let racePkg = Data("cancellation race payload".utf8)
            let raceHex = updaterSHA256Hex(racePkg)
            let raceManifest = Data(updaterManifestLine(raceHex, installerAssetName).utf8)
            let raceGate = UpdaterTestGate()
            let raceTransport = UpdaterMockTransport { url, _ in
                if url.lastPathComponent == KeyKeyUpdateAuthStatement.statementAssetName {
                    let stmt = updaterValidStatement(manifestData: raceManifest)
                    return (stmt, updaterHTTPResponse(stmt, status: 200))
                }
                if url.lastPathComponent == "SHA256SUMS.txt" {
                    return (raceManifest, updaterHTTPResponse(raceManifest, status: 200))
                }
                await raceGate.wait()
                return (racePkg, updaterHTTPResponse(racePkg, status: 200))
            }
            let raceCoordinator = KeyKeyUpdateCoordinator(
                transport: raceTransport,
                policy: signedPolicy,
                opener: { _ in true }
            )
            var raceStatuses: [KeyKeyUpdateStatus] = []
            raceCoordinator.startDownload(candidate: candidateToDownload) { raceStatuses.append($0) }
            let raceTask = raceCoordinator.inFlightTaskForTesting
            let reachedInstaller = updaterWaitUntil { raceTransport.requests.count >= 3 }
            expect(reachedInstaller, "U-UI-03: cancellation-race download reaches installer fetch")
            _ = raceCoordinator.cancel()
            raceGate.open()
            if let raceTask = raceTask {
                _ = updaterAwait { await raceTask.value; return true }
            } else {
                expect(false, "U-UI-03: cancellation-race task handle available for completion barrier")
            }
            expect(updaterStagingDirs().isEmpty,
                   "U-UI-03: cancellation race removes late staged installer directory after task completion barrier")
            let raceHistory = raceStatuses
            let sawVerified = raceHistory.contains {
                if case .verifiedReady = $0 { return true }
                return false
            }
            expect(!sawVerified && raceHistory == [.downloading(progress: 0.3)],
                   "U-UI-03: cancellation race publishes no stale status in complete history (history=\(raceHistory))")
            withExtendedLifetime(raceCoordinator) {}
        }

        // Coordinator: starting a new download removes the previous staged directory
        var dynamicPayload = Data("first payload".utf8)
        var dynamicManifest = Data(updaterManifestLine(updaterSHA256Hex(dynamicPayload), installerAssetName).utf8)
        let dynamicTransport = UpdaterMockTransport { url, _ in
            if url.lastPathComponent == KeyKeyUpdateAuthStatement.statementAssetName {
                let stmt = updaterValidStatement(manifestData: dynamicManifest)
                return (stmt, updaterHTTPResponse(stmt, status: 200))
            }
            if url.lastPathComponent == "SHA256SUMS.txt" {
                return (dynamicManifest, updaterHTTPResponse(dynamicManifest, status: 200))
            }
            return (dynamicPayload, updaterHTTPResponse(dynamicPayload, status: 200))
        }
        let dynamicCoordinator = KeyKeyUpdateCoordinator(
            transport: dynamicTransport,
            policy: signedPolicy,
            opener: { _ in true }
        )
        var dynamicStatuses: [KeyKeyUpdateStatus] = []
        dynamicCoordinator.startDownload(candidate: candidateToDownload) { dynamicStatuses.append($0) }
        let firstReady = updaterWaitUntil {
            if case .verifiedReady = dynamicStatuses.last { return true }
            return false
        }
        var firstDynamicURL: URL?
        if case .verifiedReady(let url, _, _, _) = dynamicStatuses.last { firstDynamicURL = url }
        expect(firstReady && firstDynamicURL != nil, "U-UI-03: first dynamic download verifies")

        dynamicPayload = Data("second payload".utf8)
        dynamicManifest = Data(updaterManifestLine(updaterSHA256Hex(dynamicPayload), installerAssetName).utf8)
        dynamicCoordinator.startDownload(candidate: candidateToDownload) { dynamicStatuses.append($0) }
        if let oldURL = firstDynamicURL {
            expect(!FileManager.default.fileExists(atPath: oldURL.path)
                   && !FileManager.default.fileExists(atPath: oldURL.deletingLastPathComponent().path),
                   "U-UI-03: starting a new download removes prior staging directory")
        }
        let secondReady = updaterWaitUntil {
            if case .verifiedReady(let url, _, let sha256, _) = dynamicStatuses.last {
                return url != firstDynamicURL && sha256 == updaterSHA256Hex(Data("second payload".utf8))
            }
            if case .failed = dynamicStatuses.last { return true }
            return false
        }
        if case .verifiedReady(let secondURL, _, _, _) = dynamicStatuses.last {
            expect(secondReady && FileManager.default.fileExists(atPath: secondURL.path),
                   "U-UI-03: superseding download stages new verified installer")
            _ = dynamicCoordinator.cancel()
            expect(!FileManager.default.fileExists(atPath: secondURL.path)
                   && !FileManager.default.fileExists(atPath: secondURL.deletingLastPathComponent().path),
                   "U-UI-03: final cancel removes superseding staging directory")
        } else {
            expect(false, "U-UI-03: superseding download verifies (got \(String(describing: dynamicStatuses.last)))")
        }
    }

    // MARK: U-AUTH / U-CONF / U-PLACE-05 — Signed authenticity, unsigned mode, staging privacy

    do {
        let fm = FileManager.default
        let ch = updaterChannel()
        let slug = updaterChannelSlug()
        let pkgData = Data("signed authenticity installer payload".utf8)
        let pkgHex = updaterSHA256Hex(pkgData)
        let manifest = Data(updaterManifestLine(pkgHex, installerAssetName).utf8)
        let candidate = updaterCandidate()
        let statementURL = ch.validatedDownloadURL(
            rawTag: candidate.rawTag,
            assetName: KeyKeyUpdateAuthStatement.statementAssetName
        )!
        let validStatement = updaterValidStatement(manifestData: manifest)
        let fields = updaterStatementFields(manifestData: manifest, installerSHA256: pkgHex)
        let activeBaseURL = KeyKeyUpdateChecker.stagingBaseDirectory().standardizedFileURL

        func snapshotStagingPaths() -> Set<String> {
            return Set(updaterStagingDirs().map { $0.standardizedFileURL.path })
        }

        // MARK: U-AUTH-01 — Valid signed flow, ordering, authenticity provenance
        do {
            KeyKeyUpdateChecker.cleanupStaleStagingDirectories()
            let transport = updaterDownloadTransport(manifestData: manifest, installerData: pkgData)
            let status = updaterStatusFor {
                await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: candidate, transport: transport, policy: signedPolicy)
            }
            if case .verifiedReady(let url, let assetName, let sha256, let authenticity) = status {
                expect(transport.requests.map { $0.url } == [statementURL, candidate.checksum.downloadURL, candidate.installer.downloadURL],
                       "U-AUTH-01: statement is fetched before manifest and installer")
                expect(authenticity.algorithm == "ed25519"
                       && authenticity.keyFingerprint == updaterTestSigning.fingerprint
                       && authenticity.keyProvenance == "Ed25519 project key \(updaterTestSigning.fingerprint)"
                       && authenticity.statementAssetName == KeyKeyUpdateAuthStatement.statementAssetName,
                       "U-AUTH-01: verified authenticity reports algorithm/key provenance/fingerprint/statement")
                expect(assetName == installerAssetName && sha256 == pkgHex,
                       "U-AUTH-01: verified asset and SHA-256 match signed release")
                let dir = url.deletingLastPathComponent()
                let dirMode = ((try? fm.attributesOfItem(atPath: dir.path))?[.posixPermissions] as? NSNumber)?.intValue ?? 0
                let fileMode = ((try? fm.attributesOfItem(atPath: url.path))?[.posixPermissions] as? NSNumber)?.intValue ?? 0
                expect((dirMode & 0o777) == 0o700 && (fileMode & 0o777) == 0o600,
                       "U-AUTH-01: staging directory is 0700 and installer file is 0600")
                KeyKeyUpdateChecker.cleanupStagingDirectory(containing: url)
            } else {
                expect(false, "U-AUTH-01: valid signed flow returns verifiedReady (got \(status))")
            }
            expect(updaterStagingDirs().isEmpty, "U-AUTH-01: cleanup leaves no staged directory")
        }

        // MARK: U-AUTH-02 — Canonical statement parser/verifier negative matrix
        do {
            let expectRejected: (Data, String, Bool) -> Void = { data, label, expectMissing in
                let result = KeyKeyUpdateAuthVerifier.verify(
                    statementData: data,
                    policy: signedPolicy,
                    channelSlug: slug,
                    tag: candidate.rawTag,
                    version: candidate.version,
                    installerAssetName: installerAssetName,
                    manifestData: manifest,
                    installerData: pkgData
                )
                switch result {
                case .success:
                    expect(false, "\(label) was accepted")
                case .failure(let failure):
                    let want: KeyKeyUpdateFailureCategory = expectMissing ? .missingAuthenticity : .invalidAuthenticity
                    expect(failure.category == want, "\(label) [\(failure.category)]")
                }
            }

            expectRejected(Data(), "U-AUTH-02: empty statement", true)
            expectRejected(Data(repeating: 0x61, count: KeyKeyUpdateAuthStatement.maxStatementBytes + 1),
                           "U-AUTH-02: oversized statement", false)
            expectRejected(Data([0xFF, 0xFE, 0x00]), "U-AUTH-02: non-UTF-8 statement", false)
            expectRejected(Data([0xEF, 0xBB, 0xBF]) + validStatement, "U-AUTH-02: BOM statement", false)

            let validText = String(decoding: validStatement, as: UTF8.self)
            expectRejected(Data(validText.replacingOccurrences(of: "\n", with: "\r\n").utf8),
                           "U-AUTH-02: CRLF statement", false)
            expectRejected(Data((" " + validText).utf8), "U-AUTH-02: leading whitespace statement", false)
            expectRejected(Data((String(validText.dropLast()) + " \n").utf8),
                           "U-AUTH-02: trailing whitespace statement", false)
            expectRejected(validStatement + Data("\n".utf8), "U-AUTH-02: double trailing LF statement", false)
            expectRejected(Data(validText.dropLast().utf8), "U-AUTH-02: missing trailing LF statement", false)
            expectRejected(validStatement + Data("garbage".utf8), "U-AUTH-02: trailing garbage statement", false)
            expectRejected(Data(validText.replacingOccurrences(of: "{", with: "{ ").utf8),
                           "U-AUTH-02: non-canonical JSON whitespace statement", false)

            let swapped = validText.replacingOccurrences(
                of: "{\"algorithm\":\"ed25519\",\"channel\":\"\(slug)\"",
                with: "{\"channel\":\"\(slug)\",\"algorithm\":\"ed25519\""
            )
            expect(swapped != validText, "U-AUTH-02: swapped-field fixture is distinct")
            expectRejected(Data(swapped.utf8), "U-AUTH-02: out-of-order fields statement", false)

            let extraField = validText.replacingOccurrences(of: "}", with: ",\"extra\":\"x\"}")
            expectRejected(Data(extraField.utf8), "U-AUTH-02: unexpected extra field statement", false)
            let missingField = validText.replacingOccurrences(of: "\"algorithm\":\"ed25519\",", with: "")
            expectRejected(Data(missingField.utf8), "U-AUTH-02: missing field statement", false)
            let missingSignature = validText.replacingOccurrences(
                of: ",\"signature\":\"[^\"]+\"", with: "", options: .regularExpression
            )
            expectRejected(Data(missingSignature.utf8), "U-AUTH-02: missing signature field statement", false)
            let duplicateField = validText.replacingOccurrences(
                of: "\"algorithm\":\"ed25519\",",
                with: "\"algorithm\":\"ed25519\",\"algorithm\":\"ed25519\","
            )
            expectRejected(Data(duplicateField.utf8), "U-AUTH-02: duplicate JSON key statement", false)
            let escaped = validText.replacingOccurrences(of: "ed25519", with: "ed255\\u003119")
            expectRejected(Data(escaped.utf8), "U-AUTH-02: JSON escape statement", false)

            let wrongAlgorithmFields = updaterStatementFields(
                manifestData: manifest, installerSHA256: pkgHex, algorithm: "rsa"
            )
            expectRejected(updaterSignedStatement(fields: wrongAlgorithmFields),
                           "U-AUTH-02: unsupported algorithm statement", false)
            let wrongManifestAssetFields = updaterStatementFields(
                manifestData: manifest, installerSHA256: pkgHex, manifestAsset: "SUMS.txt"
            )
            expectRejected(updaterSignedStatement(fields: wrongManifestAssetFields),
                           "U-AUTH-02: wrong manifest_asset statement", false)
            let upperDigestFields = updaterStatementFields(
                manifestData: manifest, installerSHA256: pkgHex.uppercased()
            )
            expectRejected(updaterSignedStatement(fields: upperDigestFields),
                           "U-AUTH-02: uppercase statement digest rejected", false)

            let sigPattern = "\"signature\":\"[^\"]+\""
            let badBase64 = validText.replacingOccurrences(
                of: sigPattern,
                with: "\"signature\":\"-" + String(repeating: "A", count: 87) + "\"",
                options: .regularExpression
            )
            expectRejected(Data(badBase64.utf8), "U-AUTH-02: malformed base64 signature", false)
            let shortBase64 = validText.replacingOccurrences(
                of: sigPattern,
                with: "\"signature\":\"" + String(repeating: "A", count: 86) + "\"",
                options: .regularExpression
            )
            expectRejected(Data(shortBase64.utf8), "U-AUTH-02: truncated signature", false)
            let longBase64 = validText.replacingOccurrences(
                of: sigPattern,
                with: "\"signature\":\"" + String(repeating: "A", count: 92) + "\"",
                options: .regularExpression
            )
            expectRejected(Data(longBase64.utf8), "U-AUTH-02: oversized signature", false)

            var sigBytes = validStatementTextSignature(validText)
            sigBytes[0] ^= 0x01
            let flippedBase64 = sigBytes.base64EncodedString()
            let flipped = validText.replacingOccurrences(
                of: sigPattern,
                with: "\"signature\":\"\(flippedBase64)\"",
                options: .regularExpression
            )
            expectRejected(Data(flipped.utf8), "U-AUTH-02: signature bit flip", false)

            let upperTagFields = updaterStatementFields(
                manifestData: manifest,
                installerSHA256: pkgHex,
                tag: "V1.3.0",
                version: "1.3.0"
            )
            let upperTagResult = KeyKeyUpdateAuthVerifier.verify(
                statementData: updaterSignedStatement(fields: upperTagFields),
                policy: signedPolicy,
                channelSlug: slug,
                tag: "V1.3.0",
                version: "1.3.0",
                installerAssetName: installerAssetName,
                manifestData: manifest,
                installerData: pkgData
            )
            var upperTagAccepted = false
            if case .success = upperTagResult {
                upperTagAccepted = true
            }
            expect(upperTagAccepted, "U-AUTH-02: uppercase V tag statement is accepted consistently")

            let wrongKey = Curve25519.Signing.PrivateKey()
            expectRejected(updaterSignedStatement(fields: fields, signingKey: wrongKey),
                           "U-AUTH-02: statement signed by unpinned key", false)
            let otherKey = Curve25519.Signing.PrivateKey()
            let otherFingerprint = updaterSHA256Hex(otherKey.publicKey.rawRepresentation)
            var unknownFields = fields
            unknownFields["key_fingerprint"] = otherFingerprint
            expectRejected(updaterSignedStatement(fields: unknownFields, signingKey: otherKey),
                           "U-AUTH-02: unknown key fingerprint", false)

            let wrongChannelFields = updaterStatementFields(
                manifestData: manifest, installerSHA256: pkgHex, channel: "other-owner/KeyKeyMac"
            )
            expectRejected(updaterSignedStatement(fields: wrongChannelFields),
                           "U-AUTH-02: wrong channel binding", false)
            let wrongTagFields = updaterStatementFields(
                manifestData: manifest, installerSHA256: pkgHex, tag: "v2.0.0", version: "2.0.0"
            )
            expectRejected(updaterSignedStatement(fields: wrongTagFields),
                           "U-AUTH-02: wrong tag binding", false)
            let wrongVersionFields = updaterStatementFields(
                manifestData: manifest, installerSHA256: pkgHex, tag: "1.2.1", version: "1.2.1"
            )
            expectRejected(updaterSignedStatement(fields: wrongVersionFields),
                           "U-AUTH-02: wrong version binding", false)
            let wrongAssetFields = updaterStatementFields(
                manifestData: manifest, installerSHA256: pkgHex, installerAsset: "KeyKeyMac-1.3.0-Universal.dmg"
            )
            expectRejected(updaterSignedStatement(fields: wrongAssetFields),
                           "U-AUTH-02: wrong installer asset binding", false)

            let otherManifest = Data(updaterManifestLine(pkgHex, installerAssetName).utf8 + Data("\n".utf8))
            let mismatchManifestStatement = updaterValidStatement(manifestData: otherManifest, installerSHA256: pkgHex)
            expectRejected(mismatchManifestStatement, "U-AUTH-02: manifest digest mismatch against statement", false)

            let wrongEntryStatement = updaterValidStatement(manifestData: manifest, installerSHA256: validHex)
            expectRejected(wrongEntryStatement, "U-AUTH-02: manifest entry digest mismatch against statement", false)

            let manifestWithZero = Data(updaterManifestLine(zeroHex, installerAssetName).utf8)
            let statementWithZero = updaterValidStatement(manifestData: manifestWithZero, installerSHA256: zeroHex)
            let installerMismatchResult = KeyKeyUpdateAuthVerifier.verify(
                statementData: statementWithZero,
                policy: signedPolicy,
                channelSlug: slug,
                tag: candidate.rawTag,
                version: candidate.version,
                installerAssetName: installerAssetName,
                manifestData: manifestWithZero,
                installerData: pkgData
            )
            if case .failure(let failure) = installerMismatchResult {
                expect(failure.category == .checksumMismatch, "U-AUTH-02: installer bytes digest mismatch rejected")
            } else {
                expect(false, "U-AUTH-02: installer bytes digest mismatch rejected")
            }
        }

        // MARK: U-AUTH-02/03/05 — Download integration failure matrix (no staging/installer fetch)
        do {
            let wrongKey = Curve25519.Signing.PrivateKey()
            let otherKey = Curve25519.Signing.PrivateKey()
            let otherFingerprint = updaterSHA256Hex(otherKey.publicKey.rawRepresentation)
            let wrongChannelFields = updaterStatementFields(
                manifestData: manifest, installerSHA256: pkgHex, channel: "other-owner/KeyKeyMac"
            )
            let wrongTagFields = updaterStatementFields(
                manifestData: manifest, installerSHA256: pkgHex, tag: "v2.0.0", version: "2.0.0"
            )
            let wrongAssetFields = updaterStatementFields(
                manifestData: manifest, installerSHA256: pkgHex, installerAsset: "KeyKeyMac-1.3.0-Universal.dmg"
            )
            var unknownFields = fields
            unknownFields["key_fingerprint"] = otherFingerprint
            let wrongEntryStatement = updaterValidStatement(manifestData: manifest, installerSHA256: validHex)
            let otherManifest = Data(updaterManifestLine(pkgHex, installerAssetName).utf8 + Data("\n".utf8))
            let mismatchManifestStatement = updaterValidStatement(manifestData: otherManifest, installerSHA256: pkgHex)
            let manifestWithZero = Data(updaterManifestLine(zeroHex, installerAssetName).utf8)
            let statementWithZero = updaterValidStatement(manifestData: manifestWithZero, installerSHA256: zeroHex)

            let invalidStatementCases: [(String, Data, Int)] = [
                ("wrong signing key", updaterSignedStatement(fields: fields, signingKey: wrongKey), 1),
                ("unknown fingerprint", updaterSignedStatement(fields: unknownFields, signingKey: otherKey), 1),
                ("wrong channel", updaterSignedStatement(fields: wrongChannelFields), 1),
                ("wrong tag", updaterSignedStatement(fields: wrongTagFields), 1),
                ("wrong installer asset", updaterSignedStatement(fields: wrongAssetFields), 1),
                ("manifest digest mismatch", mismatchManifestStatement, 2),
                ("manifest entry mismatch", wrongEntryStatement, 2)
            ]
            for (label, statementData, expectedRequests) in invalidStatementCases {
                let before = snapshotStagingPaths()
                let transport = updaterDownloadTransport(
                    manifestData: manifest,
                    installerData: pkgData,
                    statementData: statementData
                )
                let status = updaterStatusFor {
                    await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: candidate, transport: transport, policy: signedPolicy)
                }
                expect(updaterFailureCategory(status) == .invalidAuthenticity
                       && transport.requests.count == expectedRequests
                       && snapshotStagingPaths() == before,
                       "U-AUTH-02: \(label) fails closed with invalidAuthenticity before staging")
            }

            let beforeInstallerMismatch = snapshotStagingPaths()
            let installerMismatchTransport = updaterDownloadTransport(
                manifestData: manifestWithZero,
                installerData: pkgData,
                statementData: statementWithZero
            )
            let installerMismatchStatus = updaterStatusFor {
                await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: candidate, transport: installerMismatchTransport, policy: signedPolicy)
            }
            expect(updaterFailureCategory(installerMismatchStatus) == .checksumMismatch
                   && installerMismatchTransport.requests.count == 3
                   && snapshotStagingPaths() == beforeInstallerMismatch,
                   "U-AUTH-02: installer bytes digest mismatch fails closed with no staging")

            // Statement fetch failures (U-AUTH-03)
            struct FetchCase {
                let label: String
                let transport: UpdaterMockTransport
                let expectedCategory: KeyKeyUpdateFailureCategory
            }
            let oversizedStatement = Data(repeating: 0x61, count: KeyKeyUpdateAuthStatement.maxStatementBytes + 1)
            let fetchCases: [FetchCase] = [
                FetchCase(label: "404", transport: updaterDownloadTransport(manifestData: manifest, installerData: pkgData, statementStatus: 404), expectedCategory: .missingAuthenticity),
                FetchCase(label: "500", transport: updaterDownloadTransport(manifestData: manifest, installerData: pkgData, statementStatus: 500), expectedCategory: .network),
                FetchCase(label: "offline", transport: updaterDownloadTransport(manifestData: manifest, installerData: pkgData, throwOnStatement: URLError(.notConnectedToInternet)), expectedCategory: .network),
                FetchCase(label: "non-allowlisted redirect", transport: updaterDownloadTransport(manifestData: manifest, installerData: pkgData, throwOnStatement: URLError(.badServerResponse)), expectedCategory: .network),
                FetchCase(label: "empty", transport: updaterDownloadTransport(manifestData: manifest, installerData: pkgData, statementData: Data()), expectedCategory: .missingAuthenticity),
                FetchCase(label: "oversized body", transport: updaterDownloadTransport(manifestData: manifest, installerData: pkgData, statementData: oversizedStatement), expectedCategory: .invalidAuthenticity),
                FetchCase(label: "oversized header", transport: updaterDownloadTransport(manifestData: manifest, installerData: pkgData, statementHeaders: ["Content-Length": "\(KeyKeyUpdateAuthStatement.maxStatementBytes + 1)"]), expectedCategory: .invalidAuthenticity),
                FetchCase(label: "transport size cap", transport: updaterDownloadTransport(manifestData: manifest, installerData: pkgData, throwOnStatement: KeyKeyUpdateSizeLimitError(message: "too large")), expectedCategory: .invalidAuthenticity)
            ]
            for fetchCase in fetchCases {
                let before = snapshotStagingPaths()
                let status = updaterStatusFor {
                    await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: candidate, transport: fetchCase.transport, policy: signedPolicy)
                }
                expect(updaterFailureCategory(status) == fetchCase.expectedCategory
                       && fetchCase.transport.requests.count == 1
                       && snapshotStagingPaths() == before,
                       "U-AUTH-03: statement fetch \(fetchCase.label) fails closed without staging")
            }
        }

        // MARK: U-AUTH-04 — Trilingual failure guidance honesty
        do {
            let forbiddenEN = try! NSRegularExpression(
                pattern: "\\b(verified|signed|trusted|safe)\\b",
                options: [.caseInsensitive]
            )
            let forbiddenZH = ["已驗證", "已验证", "已簽署", "已签署", "受信任", "安全", "已認證", "已认证"]
            let secretRaw = updaterTestSigning.privateKey.rawRepresentation
            let secretBase64 = secretRaw.base64EncodedString()
            let secretHex = secretRaw.map { String(format: "%02x", $0) }.joined()
            let newFailures: [(KeyKeyUpdateFailure, String)] = [
                (.unsignedBuild("unsigned-unkeyed build"), "unsigned-unkeyed build"),
                (.missingAuthenticity("statement missing"), "statement missing"),
                (.invalidAuthenticity("statement invalid"), "statement invalid")
            ]
            let checksumEN = KeyKeyUpdateStrings.failureText(.checksumMismatch(expected: validHex, actual: zeroHex), lang: "en")
            let networkEN = KeyKeyUpdateStrings.failureText(.network(statusCode: nil, detail: "offline"), lang: "en")
            for (failure, detailToken) in newFailures {
                let hk = KeyKeyUpdateStrings.failureText(failure, lang: "zh-HK")
                let cn = KeyKeyUpdateStrings.failureText(failure, lang: "zh-CN")
                let en = KeyKeyUpdateStrings.failureText(failure, lang: "en")
                for (lang, text) in [("zh-HK", hk), ("zh-CN", cn), ("en", en)] {
                    expect(!text.title.isEmpty && !text.guidance.isEmpty && text.detail.contains(detailToken),
                           "U-AUTH-04: \(lang) authenticity failure title/guidance/detail populated")
                    let combined = text.title + " " + text.guidance
                    let ns = combined as NSString
                    let range = NSRange(location: 0, length: ns.length)
                    let enHit = forbiddenEN.firstMatch(in: combined, options: [], range: range) != nil
                    let zhHit = forbiddenZH.contains { combined.contains($0) }
                    expect(!enHit && !zhHit, "U-AUTH-04: \(lang) failure text has no positive verified/signed/trusted/safe label")
                    expect(!combined.contains(secretBase64) && !combined.contains(secretHex)
                           && !text.detail.contains(secretBase64) && !text.detail.contains(secretHex),
                           "U-AUTH-04: \(lang) failure text contains no private key material")
                }
                expect(hk.guidance.contains("SHA-256") && hk.guidance.contains("從原始碼")
                       && cn.guidance.contains("SHA-256") && cn.guidance.contains("从源代码"),
                       "U-AUTH-04: authentic Chinese guidance directs manual SHA-256 check or source build")
                let combinedEN = (en.title + " " + en.guidance).lowercased()
                expect(combinedEN.contains("sha-256") && combinedEN.contains("build from source"),
                       "U-AUTH-04: authentic English guidance directs manual SHA-256 check or source build")
                let combined = en.title + " " + en.guidance
                expect(combined != checksumEN.title + " " + checksumEN.guidance
                       && combined != networkEN.title + " " + networkEN.guidance,
                       "U-AUTH-04: authenticity failure text is distinct from checksum/network failures")
            }
            let unsignedEN = KeyKeyUpdateStrings.failureText(.unsignedBuild("unsigned-unkeyed build"), lang: "en")
            expect((unsignedEN.title + " " + unsignedEN.guidance).lowercased().contains("unsigned/unkeyed"),
                   "U-AUTH-04: unsigned build guidance names the unsigned/unkeyed status honestly")

            let wrongKey = Curve25519.Signing.PrivateKey()
            let badResult = KeyKeyUpdateAuthVerifier.verify(
                statementData: updaterSignedStatement(fields: fields, signingKey: wrongKey),
                policy: signedPolicy,
                channelSlug: slug,
                tag: candidate.rawTag,
                version: candidate.version,
                installerAssetName: installerAssetName,
                manifestData: manifest,
                installerData: pkgData
            )
            if case .failure(let failure) = badResult {
                expect(!failure.technicalDetail.contains(secretBase64) && !failure.technicalDetail.contains(secretHex),
                       "U-AUTH-04: verifier technical detail exposes no private key material")
            } else {
                expect(false, "U-AUTH-04: wrong-key statement rejected")
            }
        }

        // MARK: U-AUTH-05/UI — Coordinator fail-closed, no staging, no open
        do {
            let before = snapshotStagingPaths()
            var openCalls: [URL] = []
            let failingTransport = updaterDownloadTransport(
                manifestData: manifest,
                installerData: pkgData,
                statementStatus: 404
            )
            let coordinator = KeyKeyUpdateCoordinator(
                transport: failingTransport,
                policy: signedPolicy,
                opener: { url in
                    openCalls.append(url)
                    return true
                }
            )
            var statuses: [KeyKeyUpdateStatus] = []
            coordinator.startDownload(candidate: candidate) { statuses.append($0) }
            let failed = updaterWaitUntil {
                if case .failed = statuses.last { return true }
                return false
            }
            expect(failed && updaterFailureCategory(statuses.last ?? .idle) == .missingAuthenticity,
                   "U-AUTH-05: coordinator surfaces typed authenticity failure")
            expect(snapshotStagingPaths() == before && openCalls.isEmpty && coordinator.openVerifiedInstaller() == nil,
                   "U-AUTH-05: failure leaves no staging, never opens, and clears verified state")

            let missingMeta = updaterReleaseJSON(includeAuth: false)
            let checkTransport = UpdaterMockTransport { _, _ in
                (missingMeta, updaterHTTPResponse(missingMeta, status: 200))
            }
            let checkCoordinator = KeyKeyUpdateCoordinator(
                transport: checkTransport,
                policy: signedPolicy,
                opener: { url in
                    openCalls.append(url)
                    return true
                }
            )
            var checkStatuses: [KeyKeyUpdateStatus] = []
            checkCoordinator.startCheck { checkStatuses.append($0) }
            let checkFailed = updaterWaitUntil {
                if case .failed = checkStatuses.last { return true }
                return false
            }
            expect(checkFailed && updaterFailureCategory(checkStatuses.last ?? .idle) == .missingAuthenticity
                   && openCalls.isEmpty && snapshotStagingPaths() == before,
                   "U-AUTH-07: coordinator check with missing statement asset fails closed with no staging/open")
        }

        // MARK: U-AUTH-06 — Unsigned/unkeyed policy refuses honestly with zero network
        do {
            let unsignedPolicy = KeyKeyUpdateAuthPolicy.unsignedUnkeyed()
            let noNet = UpdaterMockTransport { _, _ in throw URLError(.badServerResponse) }
            let checkStatus = updaterStatusFor {
                await KeyKeyUpdateChecker.checkLatestRelease(transport: noNet, policy: unsignedPolicy)
            }
            expect(updaterFailureCategory(checkStatus) == .unsignedBuild && noNet.requests.isEmpty,
                   "U-AUTH-06: unsigned checkLatestRelease refuses with zero transport requests")
            let channelCheckStatus = updaterStatusFor {
                await KeyKeyUpdateChecker.checkLatestRelease(channel: ch, transport: noNet, policy: unsignedPolicy)
            }
            expect(updaterFailureCategory(channelCheckStatus) == .unsignedBuild && noNet.requests.isEmpty,
                   "U-AUTH-06: unsigned channel-explicit check refuses with zero transport requests")

            let before = snapshotStagingPaths()
            let downloadTransport = UpdaterMockTransport { _, _ in throw URLError(.badServerResponse) }
            let downloadStatus = updaterStatusFor {
                await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: candidate, transport: downloadTransport, policy: unsignedPolicy)
            }
            expect(updaterFailureCategory(downloadStatus) == .unsignedBuild
                   && downloadTransport.requests.isEmpty
                   && snapshotStagingPaths() == before,
                   "U-AUTH-06: unsigned download refuses with zero requests and no staging")

            var openCalls: [URL] = []
            let unsignedCoordinator = KeyKeyUpdateCoordinator(
                transport: noNet,
                policy: unsignedPolicy,
                opener: { url in
                    openCalls.append(url)
                    return true
                }
            )
            var statuses: [KeyKeyUpdateStatus] = []
            unsignedCoordinator.startCheck { statuses.append($0) }
            let checkFailed = updaterWaitUntil {
                if case .failed = statuses.last { return true }
                return false
            }
            expect(checkFailed && updaterFailureCategory(statuses.last ?? .idle) == .unsignedBuild
                   && noNet.requests.isEmpty && openCalls.isEmpty,
                   "U-AUTH-06: unsigned coordinator check fails honestly with no network/open")
            unsignedCoordinator.startDownload(candidate: candidate) { statuses.append($0) }
            let downloadFailed = updaterWaitUntil {
                if case .failed = statuses.last { return true }
                return false
            }
            expect(downloadFailed && updaterFailureCategory(statuses.last ?? .idle) == .unsignedBuild
                   && noNet.requests.isEmpty && openCalls.isEmpty && snapshotStagingPaths() == before,
                   "U-AUTH-06: unsigned coordinator download refuses with no staging/open")
            expect(unsignedCoordinator.openVerifiedInstaller() == nil && openCalls.isEmpty,
                   "U-AUTH-06: unsigned coordinator never opens an installer")
        }

        // MARK: U-AUTH-07 — Project-signed build + release missing/duplicate/invalid statement
        do {
            let missingAuthData = updaterReleaseJSON(includeAuth: false)
            let missingAuthStatus = updaterStatusFor {
                await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                    (missingAuthData, updaterHTTPResponse(missingAuthData, status: 200))
                }, policy: signedPolicy)
            }
            expect(updaterFailureCategory(missingAuthStatus) == .missingAuthenticity,
                   "U-AUTH-07: release metadata missing statement asset maps to missingAuthenticity")
            if case .failed(let failure) = missingAuthStatus {
                for lang in ["zh-HK", "zh-CN", "en"] {
                    let text = KeyKeyUpdateStrings.failureText(failure, lang: lang)
                    expect(!text.title.isEmpty && !text.guidance.isEmpty, "U-AUTH-07: \(lang) missing authenticity guidance populated")
                }
            } else {
                expect(false, "U-AUTH-07: missing statement failure inspectable")
            }

            let duplicateAuthData = updaterReleaseJSON(duplicateAuth: true)
            let duplicateAuthStatus = updaterStatusFor {
                await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                    (duplicateAuthData, updaterHTTPResponse(duplicateAuthData, status: 200))
                }, policy: signedPolicy)
            }
            expect(updaterFailureCategory(duplicateAuthStatus) == .missingAuthenticity,
                   "U-AUTH-07: duplicate statement assets map to missingAuthenticity")

            let badAuthURLData = updaterReleaseJSON(
                authURL: "https://github.com/other-owner/\(ch.repo)/releases/download/v1.3.0/KeyKeyMac-UpdateAuth.json"
            )
            let badAuthURLStatus = updaterStatusFor {
                await KeyKeyUpdateChecker.checkLatestRelease(transport: UpdaterMockTransport { _, _ in
                    (badAuthURLData, updaterHTTPResponse(badAuthURLData, status: 200))
                }, policy: signedPolicy)
            }
            expect(updaterFailureCategory(badAuthURLStatus) == .invalidAuthenticity,
                   "U-AUTH-07: untrusted statement asset URL fails closed")

            let before = snapshotStagingPaths()
            let notFoundTransport = updaterDownloadTransport(
                manifestData: manifest,
                installerData: pkgData,
                statementStatus: 404
            )
            let notFoundStatus = updaterStatusFor {
                await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: candidate, transport: notFoundTransport, policy: signedPolicy)
            }
            expect(updaterFailureCategory(notFoundStatus) == .missingAuthenticity
                   && notFoundTransport.requests.count == 1
                   && snapshotStagingPaths() == before,
                   "U-AUTH-07: signed build download with missing statement fails closed")
        }

        // MARK: U-CONF-01/02 — Build-config policy resolution
        do {
            let secondKey = Curve25519.Signing.PrivateKey()
            let thirdKey = Curve25519.Signing.PrivateKey()
            let secondRaw = secondKey.publicKey.rawRepresentation
            let secondBase64 = secondRaw.base64EncodedString()
            let secondFingerprint = updaterSHA256Hex(secondRaw)
            let thirdBase64 = thirdKey.publicKey.rawRepresentation.base64EncodedString()
            let thirdFingerprint = updaterSHA256Hex(thirdKey.publicKey.rawRepresentation)
            let statementName = KeyKeyUpdateAuthStatement.statementAssetName

            expect(KeyKeyBuildConfig.updateAuthStatementAssetName == statementName,
                   "U-CONF-01: generated statement asset constant matches verifier constant")
            let buildTimePolicy = KeyKeyUpdateAuthPolicy.buildTime()
            if KeyKeyBuildConfig.updateAuthenticityMode == "unsigned-unkeyed" {
                expect(buildTimePolicy.isUnsignedUnkeyed && buildTimePolicy.trustedKeys.isEmpty,
                       "U-CONF-01: generated unsigned-unkeyed config resolves to refusing unsigned policy")
            } else {
                expect(buildTimePolicy.isProjectSigned
                       && buildTimePolicy.trustedKeys.count == KeyKeyBuildConfig.updatePublicKeysBase64.count,
                       "U-CONF-01: generated project-signed config resolves to pinned keys")
            }

            let unsignedResolved = KeyKeyUpdateAuthPolicy.resolve(
                mode: "unsigned-unkeyed", keysBase64: [], fingerprints: [], statementAssetName: statementName
            )
            expect(unsignedResolved.isUnsignedUnkeyed, "U-CONF-01: unsigned-unkeyed mode resolves unsigned")
            let unsignedWithKeys = KeyKeyUpdateAuthPolicy.resolve(
                mode: "unsigned-unkeyed",
                keysBase64: [updaterTestSigning.publicKeyBase64],
                fingerprints: [updaterTestSigning.fingerprint],
                statementAssetName: statementName
            )
            expect(unsignedWithKeys.isUnsignedUnkeyed, "U-CONF-01: unsigned mode with stray keys fails closed as unsigned")
            let signedResolved = KeyKeyUpdateAuthPolicy.resolve(
                mode: "project-signed",
                keysBase64: [updaterTestSigning.publicKeyBase64],
                fingerprints: [updaterTestSigning.fingerprint],
                statementAssetName: statementName
            )
            expect(signedResolved.isProjectSigned
                   && signedResolved.trustedKeys.count == 1
                   && signedResolved.trustedKeys.first?.fingerprint == updaterTestSigning.fingerprint,
                   "U-CONF-01: valid project-signed config resolves pinned key")
            let twoKeysResolved = KeyKeyUpdateAuthPolicy.resolve(
                mode: "project-signed",
                keysBase64: [updaterTestSigning.publicKeyBase64, secondBase64],
                fingerprints: [updaterTestSigning.fingerprint, secondFingerprint],
                statementAssetName: statementName
            )
            expect(twoKeysResolved.isProjectSigned && twoKeysResolved.trustedKeys.count == 2,
                   "U-CONF-02: one-to-two pinned keys support staged rotation")
            var secondFields = fields
            secondFields["key_fingerprint"] = secondFingerprint
            let rotatedStatement = updaterSignedStatement(fields: secondFields, signingKey: secondKey)
            let rotatedResult = KeyKeyUpdateAuthVerifier.verifyBindingsOnly(
                statementData: rotatedStatement,
                policy: twoKeysResolved,
                channelSlug: slug,
                tag: candidate.rawTag,
                version: candidate.version,
                installerAssetName: installerAssetName
            )
            if case .success(let authenticity) = rotatedResult {
                expect(authenticity.keyFingerprint == secondFingerprint,
                       "U-CONF-02: statement signed by rotated second pinned key verifies")
            } else {
                expect(false, "U-CONF-02: rotated second pinned key verifies")
            }

            let malformedCases: [(String, KeyKeyUpdateAuthPolicy)] = [
                ("empty keys", KeyKeyUpdateAuthPolicy.resolve(
                    mode: "project-signed", keysBase64: [], fingerprints: [], statementAssetName: statementName
                )),
                ("mismatched fingerprint", KeyKeyUpdateAuthPolicy.resolve(
                    mode: "project-signed", keysBase64: [updaterTestSigning.publicKeyBase64],
                    fingerprints: [secondFingerprint], statementAssetName: statementName
                )),
                ("duplicate key", KeyKeyUpdateAuthPolicy.resolve(
                    mode: "project-signed", keysBase64: [updaterTestSigning.publicKeyBase64, updaterTestSigning.publicKeyBase64],
                    fingerprints: [updaterTestSigning.fingerprint, updaterTestSigning.fingerprint], statementAssetName: statementName
                )),
                ("three keys", KeyKeyUpdateAuthPolicy.resolve(
                    mode: "project-signed",
                    keysBase64: [updaterTestSigning.publicKeyBase64, secondBase64, thirdBase64],
                    fingerprints: [updaterTestSigning.fingerprint, secondFingerprint, thirdFingerprint],
                    statementAssetName: statementName
                )),
                ("invalid base64", KeyKeyUpdateAuthPolicy.resolve(
                    mode: "project-signed", keysBase64: ["not-base64!"], fingerprints: ["bad"], statementAssetName: statementName
                )),
                ("wrong key length", KeyKeyUpdateAuthPolicy.resolve(
                    mode: "project-signed", keysBase64: [Data(repeating: 0x01, count: 31).base64EncodedString()],
                    fingerprints: ["bad"], statementAssetName: statementName
                )),
                ("unknown mode", KeyKeyUpdateAuthPolicy.resolve(
                    mode: "trust-everything", keysBase64: [updaterTestSigning.publicKeyBase64],
                    fingerprints: [updaterTestSigning.fingerprint], statementAssetName: statementName
                )),
                ("wrong statement asset", KeyKeyUpdateAuthPolicy.resolve(
                    mode: "project-signed", keysBase64: [updaterTestSigning.publicKeyBase64],
                    fingerprints: [updaterTestSigning.fingerprint], statementAssetName: "OtherAuth.json"
                ))
            ]
            for (label, policy) in malformedCases {
                expect(policy.isUnsignedUnkeyed, "U-CONF-02: malformed config (\(label)) fails closed as unsigned")
            }
            expect(KeyKeyUpdateAuthPolicy.projectSigned(keysBase64: []) == nil
                   && KeyKeyUpdateAuthPolicy.projectSigned(keysBase64: [updaterTestSigning.publicKeyBase64, updaterTestSigning.publicKeyBase64]) == nil,
                   "U-CONF-02: explicit projectSigned policy rejects empty/duplicate keys")
            expect(KeyKeyUpdateAuthKey(base64: "not-base64!") == nil
                   && KeyKeyUpdateAuthKey(base64: Data(repeating: 0x01, count: 31).base64EncodedString()) == nil,
                   "U-CONF-02: KeyKeyUpdateAuthKey rejects malformed key material")
        }

        // MARK: U-PLACE-05 — Updater staging privacy/placement/cleanup
        do {
            KeyKeyUpdateChecker.cleanupStaleStagingDirectories()
            switch KeyKeyUpdateChecker.stageVerifiedInstaller(
                installerData: pkgData,
                assetName: installerAssetName,
                baseDir: activeBaseURL
            ) {
            case .success(let url):
                let dir = url.deletingLastPathComponent()
                let dirMode = ((try? fm.attributesOfItem(atPath: dir.path))?[.posixPermissions] as? NSNumber)?.intValue ?? 0
                let fileMode = ((try? fm.attributesOfItem(atPath: url.path))?[.posixPermissions] as? NSNumber)?.intValue ?? 0
                expect((dirMode & 0o777) == 0o700 && (fileMode & 0o777) == 0o600,
                       "U-PLACE-05: staged directory is 0700 and installer file is 0600")
                expect(dir.lastPathComponent.hasPrefix("KeyKeyMac-Update-"),
                       "U-PLACE-05: staging directory uses validated KeyKeyMac-Update prefix")
                let ownerMarker = dir.appendingPathComponent(KeyKeyUpdateChecker.stagingOwnerMarkerFileName)
                let ownerPid = (try? String(contentsOf: ownerMarker, encoding: .utf8))?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                expect(ownerPid == String(getpid()),
                       "U-PLACE-05: staged installer records owning Preferences PID")
                KeyKeyUpdateChecker.cleanupStagingDirectory(containing: url, baseDir: activeBaseURL)
                expect(!fm.fileExists(atPath: dir.path), "U-PLACE-05: scoped cleanup removes own staging directory")
            case .failure(let failure):
                expect(false, "U-PLACE-05: direct staging helper succeeds (\(failure))")
            }

            let beforeUnsafe = snapshotStagingPaths()
            if case .failure = KeyKeyUpdateChecker.stageVerifiedInstaller(
                installerData: pkgData,
                assetName: "../KeyKeyMac-1.3.0.pkg",
                baseDir: activeBaseURL
            ) {
                expect(snapshotStagingPaths() == beforeUnsafe, "U-PLACE-05: unsafe asset name rejected before staging")
            } else {
                expect(false, "U-PLACE-05: unsafe asset name rejected before staging")
            }
            if case .failure(let failure) = KeyKeyUpdateChecker.stageVerifiedInstaller(
                installerData: Data(),
                assetName: installerAssetName,
                baseDir: activeBaseURL
            ) {
                expect(failure.category == .sizeLimit && snapshotStagingPaths() == beforeUnsafe,
                       "U-PLACE-05: empty installer payload rejected before staging")
            } else {
                expect(false, "U-PLACE-05: empty installer payload rejected before staging")
            }

            let foreignDir = activeBaseURL.appendingPathComponent("PreexistingForeignTarget", isDirectory: true)
            try? fm.createDirectory(at: foreignDir, withIntermediateDirectories: true)
            let foreignMarker = foreignDir.appendingPathComponent("keep.txt")
            try? Data("keep".utf8).write(to: foreignMarker)
            defer { try? fm.removeItem(at: foreignDir) }
            let symlinkName = "KeyKeyMac-Update-symlink-\(UUID().uuidString)"
            let symlinkPath = activeBaseURL.appendingPathComponent(symlinkName)
            try? fm.createSymbolicLink(atPath: symlinkPath.path, withDestinationPath: foreignDir.path)
            defer { try? fm.removeItem(at: symlinkPath) }
            if case .failure = KeyKeyUpdateChecker.stageVerifiedInstaller(
                installerData: pkgData,
                assetName: installerAssetName,
                baseDir: activeBaseURL,
                fixedDirectoryName: symlinkName
            ) {
                expect(fm.fileExists(atPath: foreignMarker.path)
                       && (try? fm.attributesOfItem(atPath: foreignMarker.path)) != nil,
                       "U-PLACE-05: pre-existing symlink staging path rejected without touching target")
            } else {
                expect(false, "U-PLACE-05: pre-existing symlink staging path rejected")
            }

            let unexpectedName = "KeyKeyMac-Update-file-\(UUID().uuidString)"
            let unexpectedPath = activeBaseURL.appendingPathComponent(unexpectedName)
            try? Data("unexpected".utf8).write(to: unexpectedPath)
            defer { try? fm.removeItem(at: unexpectedPath) }
            if case .failure = KeyKeyUpdateChecker.stageVerifiedInstaller(
                installerData: pkgData,
                assetName: installerAssetName,
                baseDir: activeBaseURL,
                fixedDirectoryName: unexpectedName
            ) {
                let untouched = (try? Data(contentsOf: unexpectedPath)) == Data("unexpected".utf8)
                expect(untouched, "U-PLACE-05: pre-existing unexpected file staging path rejected without overwrite")
            } else {
                expect(false, "U-PLACE-05: pre-existing unexpected file staging path rejected")
            }

            let foreignBase = KeyKeyTestIsolation.makeDirectory(prefix: "T41ForeignStagingBase")
            defer { KeyKeyTestIsolation.remove(foreignBase) }
            let foreignUpdateDir = (foreignBase as NSString).appendingPathComponent("KeyKeyMac-Update-foreign-run")
            try? fm.createDirectory(atPath: foreignUpdateDir, withIntermediateDirectories: true)
            let foreignBaseMarker = (foreignUpdateDir as NSString).appendingPathComponent("owner-marker.txt")
            try? Data("foreign".utf8).write(to: URL(fileURLWithPath: foreignBaseMarker))
            let beforeFail = snapshotStagingPaths()
            let failingTransport = updaterDownloadTransport(
                manifestData: manifest,
                installerData: pkgData,
                statementData: updaterValidStatement(manifestData: manifest, installerSHA256: validHex)
            )
            let status = updaterStatusFor {
                await KeyKeyUpdateChecker.downloadAndVerifyInstaller(candidate: candidate, transport: failingTransport, policy: signedPolicy)
            }
            expect(updaterFailureCategory(status) == .invalidAuthenticity
                   && snapshotStagingPaths() == beforeFail
                   && fm.fileExists(atPath: foreignBaseMarker),
                   "U-PLACE-05: failure creates no staging and leaves foreign base untouched")
        }
    }

    // MARK: U-CHAN — Channel matching helpers

    do {
        let ch = updaterChannel()
        let page = URL(string: "https://github.com/\(ch.owner.lowercased())/\(ch.repo.lowercased())/releases/tag/v1.3.0")!
        expect(ch.matchesReleasePage(page, rawTag: "v1.3.0"), "U-CHAN-02: release page path matches owner/repo case-insensitively")
        expect(!ch.matchesReleasePage(page, rawTag: "v1.2.1"), "U-CHAN-02: release page tag mismatch rejected")
        expect(!ch.matchesReleasePage(URL(string: "https://github.com/\(ch.owner)/\(ch.repo)/releases/tag/v1.3.0?x=1")!, rawTag: "v1.3.0"),
               "U-CHAN-02: release page with query rejected")
        expect(!ch.matchesReleasePage(URL(string: "https://github.com/\(ch.owner)/\(ch.repo)/releases/tag/../v1.3.0")!, rawTag: "v1.3.0"),
               "U-CHAN-02: release page with traversal path rejected")

        let pkgName = "KeyKeyMac-1.3.0.pkg"
        let dl = URL(string: "https://github.com/\(ch.owner.uppercased())/\(ch.repo.uppercased())/releases/download/v1.3.0/\(pkgName)")!
        expect(ch.matchesDownloadURL(dl, rawTag: "v1.3.0", assetName: pkgName), "U-CHAN-02: download URL matches owner/repo case-insensitively")
        expect(!ch.matchesDownloadURL(dl, rawTag: "v1.2.1", assetName: pkgName), "U-CHAN-02: download URL tag mismatch rejected")
        expect(!ch.matchesDownloadURL(dl, rawTag: "v1.3.0", assetName: "KeyKeyMac-9.9.9.pkg"), "U-CHAN-02: download URL asset mismatch rejected")
        expect(!ch.matchesDownloadURL(URL(string: "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/\(pkgName)#frag")!, rawTag: "v1.3.0", assetName: pkgName),
               "U-CHAN-02: download URL with fragment rejected")
        expect(!ch.matchesDownloadURL(URL(string: "https://github.com/\(ch.owner)/\(ch.repo)/releases/download/v1.3.0/..%2F\(pkgName)")!, rawTag: "v1.3.0", assetName: pkgName),
               "U-CHAN-02: percent-encoded download path rejected")
        expect(!KeyKeyUpdateValidation.isSafeName("KeyKeyMac-1.3.0.pkg?x"), "U-CHAN-02: safe name rejects query-like characters")
        expect(KeyKeyUpdateValidation.isSafeName(pkgName), "U-CHAN-02: safe name accepts expected installer filename")
    }
}
