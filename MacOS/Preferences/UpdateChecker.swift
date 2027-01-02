import Foundation
import CryptoKit

// MARK: - Manual SHA-256-Verified GitHub Releases Updater (Preferences App ONLY — Never in IME!)
//
// Trust model / limitations:
// - Updates are user-initiated only; no startup, background, or periodic checks.
// - The release channel is fixed at build time by `KeyKeyBuildConfig`; there is no
//   runtime user-selectable channel. Metadata, release page, tag, and asset URLs must
//   all belong to the configured owner/repository/tag.
// - In `project-signed` builds, the detached `KeyKeyMac-UpdateAuth.json` statement is
//   fetched first (bounded 16 KiB) and verified with Ed25519 against the build-time
//   pinned project key(s) before the manifest or installer is fetched; its bindings
//   must match the channel/tag/version/installer asset and exact manifest/installer
//   SHA-256 digests before any staging directory or file is created.
// - `SHA256SUMS.txt` parsing is strict and unambiguous. When GitHub supplies an asset
//   `digest` (`sha256:<64 hex>`), it must equal the accepted manifest digest.
// - Builds without a pinned project key are explicitly `unsigned-unkeyed`: they refuse
//   to check, download, stage, or open updates with honest guidance and never fall back
//   to checksum-only trust.

public enum KeyKeyUpdateStatus: Equatable {
    case idle
    case checking
    case upToDate(current: String)
    case updateAvailable(KeyKeyReleaseCandidate)
    case downloading(progress: Double)
    case verifiedReady(
        installerURL: URL,
        assetName: String,
        sha256: String,
        authenticity: KeyKeyVerifiedAuthenticity
    )
    case failed(KeyKeyUpdateFailure)
}

// MARK: - HTTP Transport & Redirect Guard

public protocol KeyKeyHTTPTransport {
    func get(_ url: URL, acceptJSON: Bool) async throws -> (Data, HTTPURLResponse)
    func get(_ url: URL, acceptJSON: Bool, maxBytes: Int) async throws -> (Data, HTTPURLResponse)
}

public extension KeyKeyHTTPTransport {
    /// Bounded fetch used by the updater. Custom transports that implement only
    /// `get(_:acceptJSON:)` still fail closed via this post-fetch byte cap.
    func get(_ url: URL, acceptJSON: Bool, maxBytes: Int) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await get(url, acceptJSON: acceptJSON)
        if data.count > maxBytes {
            throw KeyKeyUpdateSizeLimitError(message: "Response exceeded the \(maxBytes)-byte size limit.")
        }
        return (data, response)
    }
}

/// Bounded HTTP delegate: enforces per-transfer redirect scope (see
/// `KeyKeyRedirectPolicy.isAllowedTarget`) and aborts the transfer as soon as the
/// response body exceeds `maxBytes`, so oversized payloads are never fully buffered.
private final class KeyKeyBoundedHTTPDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let initialURL: URL
    private let maxBytes: Int
    private let lock = NSLock()
    private var buffer = Data()
    private var response: HTTPURLResponse?
    private var finished = false
    private var continuation: CheckedContinuation<(Data, HTTPURLResponse), Error>?
    private var pendingResult: Result<(Data, HTTPURLResponse), Error>?
    private var hopCount = 0
    private weak var session: URLSession?

    init(initialURL: URL, maxBytes: Int) {
        self.initialURL = initialURL
        self.maxBytes = maxBytes
    }

    func run(request: URLRequest, configuration: URLSessionConfiguration) async throws -> (Data, HTTPURLResponse) {
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: request)
        self.session = session
        defer { session.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                if let pending = pendingResult {
                    // `finish` ran on the delegate queue before the continuation was
                    // registered (for example an immediately-cancelled task). Resume
                    // once with the stored result instead of dropping it forever.
                    pendingResult = nil
                    lock.unlock()
                    continuation.resume(with: pending)
                    return
                }
                self.continuation = continuation
                lock.unlock()
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private func finish(_ result: Result<(Data, HTTPURLResponse), Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let continuation = self.continuation
        self.continuation = nil
        if continuation == nil {
            pendingResult = result
        }
        buffer.removeAll(keepingCapacity: false)
        lock.unlock()
        continuation?.resume(with: result)
    }

    private func sizeLimitError() -> KeyKeyUpdateSizeLimitError {
        KeyKeyUpdateSizeLimitError(message: "Response exceeded the \(maxBytes)-byte size limit.")
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let http = response as? HTTPURLResponse else {
            finish(.failure(URLError(.badServerResponse)))
            completionHandler(.cancel)
            return
        }
        if http.expectedContentLength > 0, http.expectedContentLength > Int64(maxBytes) {
            finish(.failure(sizeLimitError()))
            completionHandler(.cancel)
            return
        }
        lock.lock()
        self.response = http
        lock.unlock()
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        lock.lock()
        if buffer.count + data.count > maxBytes {
            lock.unlock()
            finish(.failure(sizeLimitError()))
            dataTask.cancel()
            return
        }
        buffer.append(data)
        lock.unlock()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        lock.lock()
        hopCount += 1
        let nextHop = hopCount
        lock.unlock()
        guard let url = request.url,
              KeyKeyRedirectPolicy.allowsRedirect(nextHops: nextHop, to: url, from: initialURL) else {
            finish(.failure(URLError(.badServerResponse)))
            completionHandler(nil)
            task.cancel()
            return
        }
        completionHandler(request)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
            return
        }
        lock.lock()
        let http = response
        let data = buffer
        lock.unlock()
        guard let http else {
            finish(.failure(URLError(.badServerResponse)))
            return
        }
        if let finalURL = http.url, !KeyKeyRedirectPolicy.isAllowedTarget(finalURL, from: initialURL) {
            finish(.failure(URLError(.badServerResponse)))
            return
        }
        finish(.success((data, http)))
    }
}

public final class KeyKeyURLSessionTransport: KeyKeyHTTPTransport {
    public init() {}

    public func get(_ url: URL, acceptJSON: Bool) async throws -> (Data, HTTPURLResponse) {
        try await get(url, acceptJSON: acceptJSON, maxBytes: Int.max)
    }

    public func get(_ url: URL, acceptJSON: Bool, maxBytes: Int) async throws -> (Data, HTTPURLResponse) {
        guard KeyKeyRedirectPolicy.isAllowedURL(url) else {
            throw URLError(.badURL)
        }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 180
        config.requestCachePolicy = .reloadIgnoringLocalCacheData

        var req = URLRequest(url: url)
        req.setValue("KeyKeyMac/\(KeyKeyBuildConfig.appVersion)", forHTTPHeaderField: "User-Agent")
        if acceptJSON {
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        }

        let delegate = KeyKeyBoundedHTTPDelegate(initialURL: url, maxBytes: maxBytes)
        return try await delegate.run(request: req, configuration: config)
    }
}

// MARK: - Updater Checker

public enum KeyKeyUpdateChecker {
    public static let maxMetadataBytes = 1_048_576
    public static let maxInstallerBytes = 128 * 1024 * 1024

    public static func compareSemVer(_ a: String, _ b: String) -> ComparisonResult {
        let pa = a.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".").map { Int($0) ?? 0 }
        let pb = b.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: ".").map { Int($0) ?? 0 }
        let n = max(pa.count, pb.count)
        for i in 0..<n {
            let va = i < pa.count ? pa[i] : 0
            let vb = i < pb.count ? pb[i] : 0
            if va < vb { return .orderedAscending }
            if va > vb { return .orderedDescending }
        }
        return .orderedSame
    }

    private static func isValidVersion(_ value: String) -> Bool {
        return KeyKeyUpdateValidation.matchesFullPattern("^[0-9]+\\.[0-9]+\\.[0-9]+$", value)
    }

    private static func versionFromRawTag(_ rawTag: String) -> String? {
        var trimmed = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            trimmed.removeFirst()
        }
        trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidVersion(trimmed) else { return nil }
        return trimmed
    }

    private static func declaredContentLength(_ response: HTTPURLResponse) -> Int64? {
        if let raw = response.value(forHTTPHeaderField: "Content-Length") {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if let n = Int64(trimmed) { return n }
        }
        return nil
    }

    private static func networkFailure(for error: Error) -> KeyKeyUpdateFailure {
        if let sizeError = error as? KeyKeyUpdateSizeLimitError {
            return .sizeLimitExceeded(sizeError.message)
        }
        if let urlError = error as? URLError, urlError.code == .cancelled {
            return .network(statusCode: nil, detail: "Cancelled")
        }
        return .network(statusCode: nil, detail: error.localizedDescription)
    }

    private static func isCancellation(_ error: Error) -> Bool {
        if error is CancellationError { return true }
        if let urlError = error as? URLError, urlError.code == .cancelled { return true }
        return Task.isCancelled
    }

    private static func unsignedBuildFailure() -> KeyKeyUpdateFailure {
        return .unsignedBuild(
            "This unsigned/unkeyed build has no pinned project update key; update authenticity cannot be confirmed."
        )
    }

    /// Checks the build-time configured channel for the latest release metadata.
    public static func checkLatestRelease(
        transport: KeyKeyHTTPTransport = KeyKeyURLSessionTransport(),
        policy: KeyKeyUpdateAuthPolicy = .buildTime()
    ) async -> KeyKeyUpdateStatus {
        guard policy.isProjectSigned else {
            return .failed(unsignedBuildFailure())
        }
        guard let channel = KeyKeyUpdateChannel.configured else {
            return .failed(.untrustedSource("Invalid build update channel configuration."))
        }
        return await checkLatestRelease(channel: channel, transport: transport, policy: policy)
    }

    /// Channel-explicit overload used by the configured entry point and deterministic tests.
    public static func checkLatestRelease(
        channel: KeyKeyUpdateChannel,
        transport: KeyKeyHTTPTransport = KeyKeyURLSessionTransport(),
        policy: KeyKeyUpdateAuthPolicy = .buildTime()
    ) async -> KeyKeyUpdateStatus {
        guard policy.isProjectSigned else {
            return .failed(unsignedBuildFailure())
        }
        guard let apiURL = channel.apiURL else {
            return .failed(.untrustedSource("Invalid build update channel configuration."))
        }

        do {
            let (data, http) = try await transport.get(apiURL, acceptJSON: true, maxBytes: maxMetadataBytes)
            guard http.statusCode == 200 else {
                return .failed(.network(statusCode: http.statusCode, detail: "HTTP \(http.statusCode)"))
            }
            if let declared = declaredContentLength(http), declared > Int64(maxMetadataBytes) {
                return .failed(.sizeLimitExceeded("Release metadata exceeds 1 MiB."))
            }
            guard data.count <= maxMetadataBytes else {
                return .failed(.sizeLimitExceeded("Release metadata exceeds 1 MiB."))
            }

            let jsonObject: Any
            do {
                jsonObject = try JSONSerialization.jsonObject(with: data)
            } catch {
                return .failed(.invalidMetadata("Release metadata is not valid JSON."))
            }
            guard let obj = jsonObject as? [String: Any] else {
                return .failed(.invalidMetadata("Release metadata is not a JSON object."))
            }
            guard let tagName = obj["tag_name"] as? String else {
                return .failed(.invalidMetadata("Release metadata is missing tag_name."))
            }
            let rawTag = tagName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawTag.isEmpty, KeyKeyUpdateValidation.isSafeName(rawTag) else {
                return .failed(.invalidMetadata("Malformed release tag."))
            }
            guard let latestVersion = versionFromRawTag(rawTag) else {
                return .failed(.invalidMetadata("Malformed release tag."))
            }

            guard let htmlString = obj["html_url"] as? String,
                  let htmlURL = URL(string: htmlString),
                  channel.matchesReleasePage(htmlURL, rawTag: rawTag) else {
                return .failed(.untrustedSource("Release page URL does not match configured channel/tag."))
            }

            let currentVersion = KeyKeyBuildConfig.appVersion
            guard compareSemVer(currentVersion, latestVersion) == .orderedAscending else {
                return .upToDate(current: currentVersion)
            }

            guard let assetsRaw = obj["assets"] as? [Any] else {
                return .failed(.invalidMetadata("Release metadata is missing an assets array."))
            }

            let checksumName = KeyKeyChecksumManifest.checksumAssetName
            let statementName = KeyKeyUpdateAuthStatement.statementAssetName
            let pkgName = "KeyKeyMac-\(latestVersion).pkg"
            let dmgName = "KeyKeyMac-\(latestVersion)-Universal.dmg"

            var checksumAssets: [[String: Any]] = []
            var pkgAssets: [[String: Any]] = []
            var dmgAssets: [[String: Any]] = []
            var statementAssets: [[String: Any]] = []

            for item in assetsRaw {
                guard let asset = item as? [String: Any] else {
                    return .failed(.invalidMetadata("Release metadata contains a malformed asset entry."))
                }
                guard let name = asset["name"] as? String else {
                    return .failed(.invalidMetadata("Release metadata contains an asset without a name."))
                }
                if name == checksumName {
                    checksumAssets.append(asset)
                } else if name == pkgName {
                    pkgAssets.append(asset)
                } else if name == dmgName {
                    dmgAssets.append(asset)
                } else if name == statementName {
                    statementAssets.append(asset)
                }
                // Unrelated assets are ignored.
            }

            guard checksumAssets.count <= 1 else {
                return .failed(.invalidMetadata("Release contains duplicate SHA256SUMS.txt assets."))
            }
            guard let checksumAssetDict = checksumAssets.first else {
                return .failed(.missingChecksumEntry("Release is missing SHA256SUMS.txt."))
            }

            let installerAssetDict: [String: Any]
            if !pkgAssets.isEmpty {
                guard pkgAssets.count == 1 else {
                    return .failed(.invalidMetadata("Release contains duplicate installer assets."))
                }
                installerAssetDict = pkgAssets[0]
            } else if !dmgAssets.isEmpty {
                guard dmgAssets.count == 1 else {
                    return .failed(.invalidMetadata("Release contains duplicate installer assets."))
                }
                installerAssetDict = dmgAssets[0]
            } else {
                return .failed(.invalidMetadata("Release is missing a KeyKeyMac-\(latestVersion) installer asset."))
            }

            let checksumResult = parseAsset(
                dict: checksumAssetDict,
                expectedName: checksumName,
                channel: channel,
                rawTag: rawTag,
                parseDigest: true
            )
            let checksumAsset: KeyKeyReleaseAsset
            switch checksumResult {
            case .success(let asset): checksumAsset = asset
            case .failure(let failure): return .failed(failure)
            }

            let installerResult = parseAsset(
                dict: installerAssetDict,
                expectedName: pkgAssets.isEmpty ? dmgName : pkgName,
                channel: channel,
                rawTag: rawTag,
                parseDigest: true
            )
            let installerAsset: KeyKeyReleaseAsset
            switch installerResult {
            case .success(let asset): installerAsset = asset
            case .failure(let failure): return .failed(failure)
            }

            // Project-signed builds require exactly one authenticity statement asset
            // in the release metadata before reporting an update as available.
            guard statementAssets.count <= 1 else {
                return .failed(.missingAuthenticity(
                    "Release contains duplicate \(statementName) authenticity assets."
                ))
            }
            guard let statementAssetDict = statementAssets.first else {
                return .failed(.missingAuthenticity(
                    "Release is missing the \(statementName) authenticity statement asset."
                ))
            }
            switch parseAsset(
                dict: statementAssetDict,
                expectedName: statementName,
                channel: channel,
                rawTag: rawTag,
                parseDigest: true
            ) {
            case .success:
                break
            case .failure(let failure):
                return .failed(.invalidAuthenticity(failure.technicalDetail))
            }

            let candidate = KeyKeyReleaseCandidate(
                rawTag: rawTag,
                version: latestVersion,
                releasePageURL: htmlURL,
                installer: installerAsset,
                checksum: checksumAsset
            )
            return .updateAvailable(candidate)
        } catch {
            if isCancellation(error) { return .idle }
            return .failed(networkFailure(for: error))
        }
    }

    private static func parseAsset(
        dict: [String: Any],
        expectedName: String,
        channel: KeyKeyUpdateChannel,
        rawTag: String,
        parseDigest: Bool
    ) -> Result<KeyKeyReleaseAsset, KeyKeyUpdateFailure> {
        guard let name = dict["name"] as? String,
              name == expectedName,
              KeyKeyUpdateValidation.isSafeName(name) else {
            return .failure(.untrustedSource("Release asset name does not match the configured release."))
        }
        guard let urlString = dict["browser_download_url"] as? String,
              let url = URL(string: urlString),
              channel.matchesDownloadURL(url, rawTag: rawTag, assetName: name) else {
            return .failure(.untrustedSource("Asset download URL does not match configured channel/tag."))
        }

        var apiDigest: String? = nil
        if parseDigest {
            let rawDigest: Any? = dict["digest"]
            switch parseAPIDigest(rawDigest) {
            case .success(let digest):
                apiDigest = digest
            case .failure(let failure):
                return .failure(failure)
            }
        }
        return .success(KeyKeyReleaseAsset(name: name, downloadURL: url, apiDigest: apiDigest))
    }

    private static func parseAPIDigest(_ raw: Any?) -> Result<String?, KeyKeyUpdateFailure> {
        guard let raw = raw, !(raw is NSNull) else {
            return .success(nil)
        }
        guard let digest = raw as? String,
              KeyKeyUpdateValidation.isValidAPIDigest(digest) else {
            return .failure(.malformedChecksum("Malformed GitHub asset digest."))
        }
        return .success(digest.lowercased())
    }

    /// Extracts the lowercase 64-hex digest from a validated `sha256:<64 hex>` API value.
    private static func apiDigestHex(_ digest: String) -> String? {
        guard digest.hasPrefix("sha256:") else { return nil }
        let hex = String(digest.dropFirst("sha256:".count)).lowercased()
        guard KeyKeyUpdateValidation.isValidDigestHex(hex) else { return nil }
        return hex
    }

    /// Downloads and verifies the authenticity statement, checksum manifest, and
    /// installer in that order, then stages the verified installer in an owner-only
    /// 0700 directory as an atomic 0600 file. Never opens the installer.
    public static func downloadAndVerifyInstaller(
        candidate: KeyKeyReleaseCandidate,
        transport: KeyKeyHTTPTransport = KeyKeyURLSessionTransport(),
        policy: KeyKeyUpdateAuthPolicy = .buildTime()
    ) async -> KeyKeyUpdateStatus {
        guard policy.isProjectSigned else {
            return .failed(unsignedBuildFailure())
        }
        guard let channel = KeyKeyUpdateChannel.configured,
              let _ = channel.apiURL else {
            return .failed(.untrustedSource("Invalid build update channel configuration."))
        }

        // Re-validate the entire candidate provenance before any network access.
        guard KeyKeyUpdateValidation.isSafeName(candidate.rawTag),
              let expectedVersion = versionFromRawTag(candidate.rawTag),
              expectedVersion == candidate.version,
              KeyKeyUpdateValidation.isSafeName(candidate.installer.name),
              KeyKeyUpdateValidation.isSafeName(candidate.checksum.name),
              candidate.checksum.name == KeyKeyChecksumManifest.checksumAssetName,
              candidate.installer.name == "KeyKeyMac-\(candidate.version).pkg"
                || candidate.installer.name == "KeyKeyMac-\(candidate.version)-Universal.dmg" else {
            return .failed(.untrustedSource("Release candidate metadata does not match the configured channel."))
        }
        guard channel.matchesReleasePage(candidate.releasePageURL, rawTag: candidate.rawTag),
              channel.matchesDownloadURL(
                candidate.checksum.downloadURL,
                rawTag: candidate.rawTag,
                assetName: candidate.checksum.name
              ),
              channel.matchesDownloadURL(
                candidate.installer.downloadURL,
                rawTag: candidate.rawTag,
                assetName: candidate.installer.name
              ) else {
            return .failed(.untrustedSource("Release URLs do not match configured channel/tag."))
        }
        let statementAssetName = KeyKeyUpdateAuthStatement.statementAssetName
        guard let statementURL = channel.validatedDownloadURL(
            rawTag: candidate.rawTag,
            assetName: statementAssetName
        ) else {
            return .failed(.untrustedSource("Configured channel cannot provide the update authenticity statement URL."))
        }

        var normalizedAPIDigest: String? = nil
        if let rawDigest = candidate.installer.apiDigest {
            guard KeyKeyUpdateValidation.isValidAPIDigest(rawDigest) else {
                return .failed(.malformedChecksum("Malformed GitHub asset digest."))
            }
            normalizedAPIDigest = rawDigest.lowercased()
        }
        var normalizedChecksumAPIDigest: String? = nil
        if let rawChecksumDigest = candidate.checksum.apiDigest {
            guard KeyKeyUpdateValidation.isValidAPIDigest(rawChecksumDigest) else {
                return .failed(.malformedChecksum("Malformed GitHub asset digest."))
            }
            normalizedChecksumAPIDigest = rawChecksumDigest.lowercased()
        }

        // Best-effort cleanup of stale app-owned staging directories before downloading.
        cleanupStaleStagingDirectories()

        do {
            // 1. Download and verify the detached authenticity statement FIRST.
            let statementData: Data
            let statementHTTP: HTTPURLResponse
            do {
                (statementData, statementHTTP) = try await transport.get(
                    statementURL,
                    acceptJSON: false,
                    maxBytes: KeyKeyUpdateAuthStatement.maxStatementBytes
                )
            } catch {
                if isCancellation(error) { return .idle }
                if let sizeError = error as? KeyKeyUpdateSizeLimitError {
                    return .failed(.invalidAuthenticity(
                        "Update authenticity statement exceeds the 16384-byte size limit: \(sizeError.message)"
                    ))
                }
                return .failed(networkFailure(for: error))
            }
            if statementHTTP.statusCode == 404 {
                return .failed(.missingAuthenticity("Update authenticity statement is missing (HTTP 404)."))
            }
            guard statementHTTP.statusCode == 200 else {
                return .failed(.network(statusCode: statementHTTP.statusCode, detail: "HTTP \(statementHTTP.statusCode)"))
            }
            if let declared = declaredContentLength(statementHTTP),
               declared > Int64(KeyKeyUpdateAuthStatement.maxStatementBytes) {
                return .failed(.invalidAuthenticity(
                    "Update authenticity statement exceeds the 16384-byte size limit."
                ))
            }
            guard statementData.count <= KeyKeyUpdateAuthStatement.maxStatementBytes else {
                return .failed(.invalidAuthenticity(
                    "Update authenticity statement exceeds the 16384-byte size limit."
                ))
            }
            if statementData.isEmpty {
                return .failed(.missingAuthenticity("Update authenticity statement is empty."))
            }

            let statement: KeyKeyUpdateAuthStatement
            let authenticity: KeyKeyVerifiedAuthenticity
            switch KeyKeyUpdateAuthVerifier.verifyStatement(
                statementData: statementData,
                policy: policy,
                channelSlug: KeyKeyBuildConfig.updateChannelSlug,
                tag: candidate.rawTag,
                version: candidate.version,
                installerAssetName: candidate.installer.name
            ) {
            case .success(let pair):
                statement = pair.statement
                authenticity = pair.authenticity
            case .failure(let failure):
                return .failed(failure)
            }

            // 2. Download mandatory SHA256SUMS.txt and parse strictly.
            let (sumsData, sumsHTTP) = try await transport.get(
                candidate.checksum.downloadURL,
                acceptJSON: false,
                maxBytes: KeyKeyChecksumManifest.maxBytes
            )
            guard sumsHTTP.statusCode == 200 else {
                return .failed(.network(statusCode: sumsHTTP.statusCode, detail: "HTTP \(sumsHTTP.statusCode)"))
            }
            if let declared = declaredContentLength(sumsHTTP),
               declared > Int64(KeyKeyChecksumManifest.maxBytes) {
                return .failed(.sizeLimitExceeded("SHA256SUMS.txt exceeds 1 MiB."))
            }
            guard sumsData.count <= KeyKeyChecksumManifest.maxBytes else {
                return .failed(.sizeLimitExceeded("SHA256SUMS.txt exceeds 1 MiB."))
            }
            if let checksumAPIDigest = normalizedChecksumAPIDigest {
                let manifestFileDigest = KeyKeyUpdateAuthVerifier.sha256Hex(sumsData)
                guard let checksumAPIHex = apiDigestHex(checksumAPIDigest) else {
                    return .failed(.malformedChecksum("Malformed GitHub asset digest."))
                }
                guard checksumAPIHex == manifestFileDigest else {
                    return .failed(.checksumMismatch(expected: checksumAPIHex, actual: manifestFileDigest))
                }
            }
            if case .failure(let failure) = KeyKeyUpdateAuthVerifier.verifyManifestDigest(
                statement: statement,
                manifestData: sumsData
            ) {
                return .failed(failure)
            }

            let manifestDigest: String
            switch KeyKeyChecksumManifest.digest(for: candidate.installer.name, from: sumsData) {
            case .success(let digest):
                manifestDigest = digest
            case .failure(let failure):
                return .failed(failure)
            }
            if case .failure(let failure) = KeyKeyUpdateAuthVerifier.verifyManifestInstallerDigest(
                statement: statement,
                manifestInstallerDigest: manifestDigest
            ) {
                return .failed(failure)
            }

            if let apiDigest = normalizedAPIDigest {
                guard let apiHex = apiDigestHex(apiDigest) else {
                    return .failed(.malformedChecksum("Malformed GitHub asset digest."))
                }
                guard apiHex == manifestDigest else {
                    return .failed(.checksumMismatch(expected: apiHex, actual: manifestDigest))
                }
            }
            let expectedDigest = manifestDigest

            // 3. Download installer bytes (strict cap enforced before/after fetch).
            let (pkgData, pkgHTTP) = try await transport.get(
                candidate.installer.downloadURL,
                acceptJSON: false,
                maxBytes: maxInstallerBytes
            )
            guard pkgHTTP.statusCode == 200 else {
                return .failed(.network(statusCode: pkgHTTP.statusCode, detail: "HTTP \(pkgHTTP.statusCode)"))
            }
            if let declared = declaredContentLength(pkgHTTP),
               declared > Int64(maxInstallerBytes) {
                return .failed(.sizeLimitExceeded("Installer exceeds the 128 MiB size limit."))
            }
            guard !pkgData.isEmpty else {
                return .failed(.sizeLimitExceeded("Installer download is empty."))
            }
            guard pkgData.count <= maxInstallerBytes else {
                return .failed(.sizeLimitExceeded("Installer exceeds the 128 MiB size limit."))
            }

            let actualHex = KeyKeyUpdateAuthVerifier.sha256Hex(pkgData)
            guard actualHex == expectedDigest else {
                return .failed(.checksumMismatch(expected: expectedDigest, actual: actualHex))
            }
            guard actualHex == statement.installerSHA256 else {
                return .failed(.invalidAuthenticity(
                    "Installer SHA-256 does not match the signed authenticity statement."
                ))
            }

            // 4. Stage verified installer atomically: 0700 directory / 0600 file.
            switch stageVerifiedInstaller(installerData: pkgData, assetName: candidate.installer.name) {
            case .success(let outURL):
                return .verifiedReady(
                    installerURL: outURL,
                    assetName: candidate.installer.name,
                    sha256: actualHex,
                    authenticity: authenticity
                )
            case .failure(let failure):
                return .failed(failure)
            }
        } catch {
            if isCancellation(error) { return .idle }
            return .failed(networkFailure(for: error))
        }
    }

    /// Validates and atomically stages verified installer bytes into a unique
    /// `KeyKeyMac-Update-<UUID>` directory with mode 0700 and installer file mode 0600.
    /// Existing paths/symlinks are rejected without overwriting; failures clean up
    /// only the directory created by this call.
    public static func stageVerifiedInstaller(
        installerData: Data,
        assetName: String,
        baseDir: URL? = nil,
        fixedDirectoryName: String? = nil
    ) -> Result<URL, KeyKeyUpdateFailure> {
        guard KeyKeyUpdateValidation.isSafeName(assetName) else {
            return .failure(.malformedChecksum("Installer asset name is not path-safe."))
        }
        guard !installerData.isEmpty else {
            return .failure(.sizeLimitExceeded("Installer payload is empty."))
        }
        guard installerData.count <= maxInstallerBytes else {
            return .failure(.sizeLimitExceeded("Installer exceeds the 128 MiB size limit."))
        }

        let fm = FileManager.default
        let base = resolvedStagingBase(baseDir)
        let dirName = fixedDirectoryName ?? "\(stagingDirectoryPrefix)\(UUID().uuidString)"
        guard dirName.hasPrefix(stagingDirectoryPrefix),
              KeyKeyUpdateValidation.isSafeName(dirName) else {
            return .failure(.diskWrite("Invalid installer staging directory name."))
        }
        let stageDir = base.appendingPathComponent(dirName, isDirectory: true)
        guard isDirectStagingChild(stageDir, of: base) else {
            return .failure(.diskWrite("Installer staging directory escapes the staging base."))
        }

        var existingStat = stat()
        if Darwin.lstat(stageDir.path, &existingStat) == 0 {
            return .failure(.diskWrite("Refusing to reuse an existing staging path (file, directory, or symlink)."))
        }

        var createdDir = false
        do {
            try fm.createDirectory(
                at: stageDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            createdDir = true
            var attrs = try fm.attributesOfItem(atPath: stageDir.path)
            var mode = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
            if (mode & 0o777) != 0o700 {
                try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: stageDir.path)
                attrs = try fm.attributesOfItem(atPath: stageDir.path)
                mode = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
            }
            guard (mode & 0o777) == 0o700 else {
                try? fm.removeItem(at: stageDir)
                return .failure(.diskWrite("Could not enforce 0700 permissions on the staging directory."))
            }
        } catch {
            if createdDir { try? fm.removeItem(at: stageDir) }
            return .failure(.diskWrite(error.localizedDescription))
        }

        let outURL = stageDir.appendingPathComponent(assetName)
        var targetStat = stat()
        if Darwin.lstat(outURL.path, &targetStat) == 0 {
            try? fm.removeItem(at: stageDir)
            return .failure(.diskWrite("Refusing to overwrite an existing or symlinked installer staging path."))
        }
        do {
            // Record the owning process so another Preferences instance's stale cleanup
            // does not delete an unopened verified-ready installer owned by a live instance.
            try KeyKeyPlistStore.writeTextAtomic(
                path: stageDir.appendingPathComponent(stagingOwnerMarkerFileName).path,
                utf8Content: String(Darwin.getpid()),
                requireNonEmpty: true
            )
            try KeyKeyPlistStore.writeDataAtomic(
                path: outURL.path,
                data: installerData,
                requireNonEmpty: true,
                newFileMode: 0o600
            )
            let attrs = try fm.attributesOfItem(atPath: outURL.path)
            let mode = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
            guard (mode & 0o777) == 0o600 else {
                try? fm.removeItem(at: stageDir)
                return .failure(.diskWrite("Installer staging file permissions are not 0600."))
            }
        } catch {
            try? fm.removeItem(at: stageDir)
            return .failure(.diskWrite(error.localizedDescription))
        }
        return .success(outURL)
    }

    // MARK: - Staging Base & Cleanup Helpers

    public static let stagingDirectoryPrefix = "KeyKeyMac-Update-"
    /// Grace period during which a successfully handed-off installer package is kept
    /// available for Installer.app to read (independent of the UI ready state).
    public static let handedOffInstallerGracePeriod: TimeInterval = 300
    private static let handoffMarkerFileName = ".KeyKey.installer-handoff"
    /// Marker file holding the PID of the Preferences instance that owns this staging dir.
    static let stagingOwnerMarkerFileName = ".KeyKey.installer-owner"

    /// Base directory for updater staging. Resolves the test-only
    /// `KEYKEY_UPDATE_STAGING_ROOT` override when it is an absolute path;
    /// otherwise production behavior is unchanged and uses the system temporary
    /// directory. Relative/empty overrides are ignored.
    public static func stagingBaseDirectory() -> URL {
        if let raw = ProcessInfo.processInfo.environment["KEYKEY_UPDATE_STAGING_ROOT"] {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && trimmed.hasPrefix("/") {
                return URL(fileURLWithPath: trimmed, isDirectory: true).standardizedFileURL
            }
        }
        return FileManager.default.temporaryDirectory
    }

    private static func resolvedStagingBase(_ override: URL?) -> URL {
        return (override ?? stagingBaseDirectory()).standardizedFileURL
    }

    private static func isDirectStagingChild(_ candidate: URL, of base: URL) -> Bool {
        let standardizedCandidate = candidate.standardizedFileURL
        let standardizedBase = base.standardizedFileURL
        guard standardizedCandidate.lastPathComponent.hasPrefix(stagingDirectoryPrefix) else {
            return false
        }
        let parent = standardizedCandidate.deletingLastPathComponent().standardizedFileURL
        if parent.path == standardizedBase.path { return true }
        let resolvedParent = URL(fileURLWithPath: parent.path).resolvingSymlinksInPath()
        let resolvedBase = URL(fileURLWithPath: standardizedBase.path).resolvingSymlinksInPath()
        return resolvedParent.path == resolvedBase.path
    }

    private static func isSymbolicLink(_ url: URL) -> Bool {
        guard let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey]) else {
            return false
        }
        return values.isSymbolicLink == true
    }

    /// Enumerates direct non-symlink `KeyKeyMac-Update-*` directories under the
    /// resolved staging base. Never scans the shared system temp directory when a
    /// scoped base is configured.
    public static func stagingDirectories(baseDir: URL? = nil) -> [URL] {
        let fm = FileManager.default
        let base = resolvedStagingBase(baseDir)
        guard let items = try? fm.contentsOfDirectory(
            at: base,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: []
        ) else {
            return []
        }
        var directories: [URL] = []
        for item in items {
            guard isDirectStagingChild(item, of: base) else { continue }
            if isSymbolicLink(item) { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            directories.append(item)
        }
        return directories.sorted { $0.path < $1.path }
    }

    /// Records that the staged installer has been handed to Installer.app so cleanup
    /// paths (including app termination and next launch) keep it through the grace period.
    public static func markStagedInstallerHandedOff(
        containing url: URL,
        baseDir: URL? = nil,
        at timestamp: Date = Date()
    ) {
        let fm = FileManager.default
        let base = resolvedStagingBase(baseDir)
        let dir = url.deletingLastPathComponent().standardizedFileURL
        guard isDirectStagingChild(dir, of: base) else { return }
        if isSymbolicLink(dir) { return }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
            return
        }
        let markerPath = dir.appendingPathComponent(handoffMarkerFileName).path
        try? KeyKeyPlistStore.writeTextAtomic(
            path: markerPath,
            utf8Content: String(timestamp.timeIntervalSince1970),
            requireNonEmpty: true
        )
    }

    private static func handedOffTimestamp(containingDirectory dir: URL) -> Date? {
        let markerURL = dir.appendingPathComponent(handoffMarkerFileName)
        var st = stat()
        guard Darwin.lstat(markerURL.path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_uid == Darwin.geteuid(),
              st.st_nlink == 1,
              st.st_size <= 128 else {
            return nil
        }
        let raw = (try? String(contentsOf: markerURL, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let seconds = TimeInterval(raw), seconds.isFinite, seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    private static func isWithinHandoffGrace(
        directory dir: URL,
        gracePeriod: TimeInterval,
        now: Date
    ) -> Bool {
        guard gracePeriod > 0, let handedOffAt = handedOffTimestamp(containingDirectory: dir) else {
            return false
        }
        return now.timeIntervalSince(handedOffAt) < gracePeriod
    }

    private static func stagingOwnerPID(containingDirectory dir: URL) -> Int32? {
        let markerURL = dir.appendingPathComponent(stagingOwnerMarkerFileName)
        var st = stat()
        guard Darwin.lstat(markerURL.path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_uid == Darwin.geteuid(),
              st.st_nlink == 1,
              st.st_size <= 32 else {
            return nil
        }
        let raw = (try? String(contentsOf: markerURL, encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let pid = Int32(raw), pid > 0 else { return nil }
        return pid
    }

    private static func processIsAlive(_ pid: Int32) -> Bool {
        if pid <= 0 { return false }
        if pid == Darwin.getpid() { return true }
        if Darwin.kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    private static func isOwnedByAnotherActiveProcess(_ dir: URL) -> Bool {
        guard let pid = stagingOwnerPID(containingDirectory: dir), pid != Darwin.getpid() else {
            return false
        }
        return processIsAlive(pid)
    }

    private static func shouldPreserveStagingDirectory(
        _ dir: URL,
        gracePeriod: TimeInterval,
        now: Date,
        ignoringHandoffGrace: Bool
    ) -> Bool {
        let handedOff = handedOffTimestamp(containingDirectory: dir) != nil
        if !handedOff, isOwnedByAnotherActiveProcess(dir) { return true }
        if !ignoringHandoffGrace,
           isWithinHandoffGrace(directory: dir, gracePeriod: gracePeriod, now: now) {
            return true
        }
        return false
    }

    /// Removes the app-owned staging directory containing `url` if and only if the
    /// directory itself is a direct, non-symlink `KeyKeyMac-Update-*` child of the
    /// resolved staging base. Never deletes other temporary files or another run's dirs.
    /// A directory handed off to Installer.app is retained until its grace period expires
    /// unless `ignoringHandoffGrace` is set (used by the expiry timer).
    public static func cleanupStagingDirectory(
        containing url: URL,
        baseDir: URL? = nil,
        ignoringHandoffGrace: Bool = false,
        gracePeriod: TimeInterval = handedOffInstallerGracePeriod,
        now: Date = Date()
    ) {
        let fm = FileManager.default
        let base = resolvedStagingBase(baseDir)
        let dir = url.deletingLastPathComponent().standardizedFileURL
        guard isDirectStagingChild(dir, of: base) else { return }
        if isSymbolicLink(dir) { return }
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
            return
        }
        if shouldPreserveStagingDirectory(
            dir,
            gracePeriod: gracePeriod,
            now: now,
            ignoringHandoffGrace: ignoringHandoffGrace
        ) {
            return
        }
        try? fm.removeItem(at: dir)
    }

    /// Best-effort removal of stale `KeyKeyMac-Update-*` directories under the
    /// resolved staging base only. Only direct app-owned prefix directories are touched.
    /// Directories handed off to Installer.app within the grace period are preserved.
    public static func cleanupStaleStagingDirectories(
        baseDir: URL? = nil,
        gracePeriod: TimeInterval = handedOffInstallerGracePeriod,
        now: Date = Date()
    ) {
        let fm = FileManager.default
        for item in stagingDirectories(baseDir: baseDir) {
            if shouldPreserveStagingDirectory(
                item,
                gracePeriod: gracePeriod,
                now: now,
                ignoringHandoffGrace: false
            ) {
                continue
            }
            try? fm.removeItem(at: item)
        }
    }
}
