import Foundation

// MARK: - Updater Verification Models (Preferences App ONLY — Never in IME!)
//
// Trust model for the project-signed open-source release channel:
// - Release metadata, release page URL, and asset download URLs must belong to the
//   build-time configured GitHub owner/repository/tag channel (`KeyKeyBuildConfig`).
// - A detached `KeyKeyMac-UpdateAuth.json` statement (Ed25519 via CryptoKit) must be
//   signed by a build-time pinned project public key and must bind the channel, tag,
//   version, installer asset name, `SHA256SUMS.txt` asset name, and the exact
//   manifest/installer SHA-256 digests before any installer is staged.
// - `SHA256SUMS.txt` is parsed with a strict, unambiguous grammar and must contain
//   exactly one entry for the selected installer asset name.
// - When GitHub supplies an asset `digest` (`sha256:<64 hex>`), it must equal the
//   accepted manifest digest; malformed digests fail closed.
// - Builds without a pinned project key are explicitly `unsigned-unkeyed` and refuse
//   to check, download, stage, or open updates rather than falling back to
//   checksum-only trust.

public enum KeyKeyUpdateFailureCategory: Equatable {
    case network
    case invalidMetadata
    case missingChecksum
    case malformedChecksum
    case checksumMismatch
    case untrustedSource
    case sizeLimit
    case diskWrite
    case launchFailed
    case unsignedBuild
    case missingAuthenticity
    case invalidAuthenticity
}

public enum KeyKeyUpdateFailure: Equatable, Error {
    case network(statusCode: Int?, detail: String)
    case invalidMetadata(String)
    case untrustedSource(String)
    case missingChecksumEntry(String)
    case malformedChecksum(String)
    case checksumMismatch(expected: String, actual: String)
    case sizeLimitExceeded(String)
    case diskWrite(String)
    case launchFailed(String)
    case unsignedBuild(String)
    case missingAuthenticity(String)
    case invalidAuthenticity(String)

    public var category: KeyKeyUpdateFailureCategory {
        switch self {
        case .network: return .network
        case .invalidMetadata: return .invalidMetadata
        case .missingChecksumEntry: return .missingChecksum
        case .malformedChecksum: return .malformedChecksum
        case .checksumMismatch: return .checksumMismatch
        case .untrustedSource: return .untrustedSource
        case .sizeLimitExceeded: return .sizeLimit
        case .diskWrite: return .diskWrite
        case .launchFailed: return .launchFailed
        case .unsignedBuild: return .unsignedBuild
        case .missingAuthenticity: return .missingAuthenticity
        case .invalidAuthenticity: return .invalidAuthenticity
        }
    }

    /// Secondary technical detail shown beneath the localized user-facing message.
    /// Never contains credentials or session tokens; digests are shown in full so the
    /// user can verify them independently.
    public var technicalDetail: String {
        switch self {
        case .network(let statusCode, let detail):
            if let code = statusCode {
                if detail.lowercased().contains("http") { return detail }
                return detail.isEmpty ? "HTTP \(code)" : "HTTP \(code): \(detail)"
            }
            return detail
        case .invalidMetadata(let detail):
            return detail
        case .untrustedSource(let detail):
            return detail
        case .missingChecksumEntry(let detail):
            return detail
        case .malformedChecksum(let detail):
            return detail
        case .checksumMismatch(let expected, let actual):
            return "Expected \(expected), got \(actual)"
        case .sizeLimitExceeded(let detail):
            return detail
        case .diskWrite(let detail):
            return detail
        case .launchFailed(let detail):
            return detail
        case .unsignedBuild(let detail):
            return detail
        case .missingAuthenticity(let detail):
            return detail
        case .invalidAuthenticity(let detail):
            return detail
        }
    }
}

// MARK: - Safe Name / Digest Validation Helpers

public enum KeyKeyUpdateValidation {
    public static func matchesFullPattern(_ pattern: String, _ value: String) -> Bool {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(value.startIndex..<value.endIndex, in: value)
        guard let match = regex.firstMatch(in: value, options: [], range: range) else {
            return false
        }
        return match.range == range
    }

    public static func isValidDigestHex(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard bytes.count == 64 else { return false }
        for b in bytes {
            let isDigit = b >= 48 && b <= 57
            let isLower = b >= 97 && b <= 102
            let isUpper = b >= 65 && b <= 70
            if !(isDigit || isLower || isUpper) { return false }
        }
        return true
    }

    public static func isValidAPIDigest(_ value: String) -> Bool {
        guard value.hasPrefix("sha256:") else { return false }
        let hex = String(value.dropFirst("sha256:".count))
        return isValidDigestHex(hex)
    }

    /// Path-safe asset/tag filename: no separators, traversal, query-like characters,
    /// whitespace, or percent escapes.
    public static func isSafeName(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        if value == "." || value == ".." { return false }
        if value.contains("..") { return false }
        if value.contains("/") || value.contains("\\") { return false }
        return matchesFullPattern("^[A-Za-z0-9._+-]+$", value)
    }
}

// MARK: - Build-Time Release Channel

public struct KeyKeyUpdateChannel: Equatable {
    public let owner: String
    public let repo: String

    public init?(owner: String, repo: String) {
        guard Self.isValidComponent(owner), Self.isValidComponent(repo) else {
            return nil
        }
        self.owner = owner
        self.repo = repo
    }

    private static func isValidComponent(_ value: String) -> Bool {
        guard !value.isEmpty else { return false }
        guard value != "." && value != ".." else { return false }
        guard !value.contains("..") else { return false }
        guard !value.hasPrefix(".") && !value.hasPrefix("-") else { return false }
        guard !value.contains("/") && !value.contains("\\") else { return false }
        guard !value.contains(where: { $0.isWhitespace }) else { return false }
        return KeyKeyUpdateValidation.matchesFullPattern("^[A-Za-z0-9_.-]+$", value)
    }

    public static var configured: KeyKeyUpdateChannel? {
        return KeyKeyUpdateChannel(
            owner: KeyKeyBuildConfig.updateChannelOwner,
            repo: KeyKeyBuildConfig.updateChannelRepo
        )
    }

    /// Validated GitHub REST API endpoint for the configured channel. Rejects any
    /// generated URL that does not exactly target this channel's owner/repo.
    public var apiURL: URL? {
        guard let url = URL(string: KeyKeyBuildConfig.updateChannelAPIURL),
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        guard comps.scheme?.lowercased() == "https",
              comps.host?.lowercased() == "api.github.com",
              comps.user == nil,
              comps.password == nil,
              comps.port == nil || comps.port == 443,
              comps.query == nil,
              comps.fragment == nil,
              comps.percentEncodedQuery == nil,
              comps.percentEncodedFragment == nil else {
            return nil
        }
        let rawPath = comps.percentEncodedPath
        guard !rawPath.contains("%") && !rawPath.contains("\\") else { return nil }
        let parts = rawPath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 6,
              parts[0] == "",
              parts[1] == "repos",
              parts[2].caseInsensitiveCompare(owner) == .orderedSame,
              parts[3].caseInsensitiveCompare(repo) == .orderedSame,
              parts[4] == "releases",
              parts[5] == "latest" else {
            return nil
        }
        return url
    }

    public var pageURL: URL? {
        return githubURL(path: "/\(owner)/\(repo)/releases")
    }

    public var downloadBaseURL: URL? {
        return githubURL(path: "/\(owner)/\(repo)/releases/download")
    }

    private func githubURL(path: String) -> URL? {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = "github.com"
        comps.path = path
        return comps.url
    }

    private func splitTrustedGitHubPath(_ url: URL) -> [String]? {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        guard comps.scheme?.lowercased() == "https",
              comps.host?.lowercased() == "github.com",
              comps.user == nil,
              comps.password == nil,
              comps.port == nil || comps.port == 443,
              comps.query == nil,
              comps.fragment == nil,
              comps.percentEncodedQuery == nil,
              comps.percentEncodedFragment == nil else {
            return nil
        }
        let rawPath = comps.percentEncodedPath
        guard rawPath.hasPrefix("/"),
              !rawPath.contains("%"),
              !rawPath.contains("\\") else {
            return nil
        }
        return rawPath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
    }

    public func matchesReleasePage(_ url: URL, rawTag: String) -> Bool {
        guard KeyKeyUpdateValidation.isSafeName(rawTag),
              let parts = splitTrustedGitHubPath(url) else {
            return false
        }
        guard parts.count == 6,
              parts[0] == "",
              parts[1].caseInsensitiveCompare(owner) == .orderedSame,
              parts[2].caseInsensitiveCompare(repo) == .orderedSame,
              parts[3] == "releases",
              parts[4] == "tag",
              parts[5] == rawTag else {
            return false
        }
        return true
    }

    public func matchesDownloadURL(_ url: URL, rawTag: String, assetName: String) -> Bool {
        guard KeyKeyUpdateValidation.isSafeName(rawTag),
              KeyKeyUpdateValidation.isSafeName(assetName),
              let parts = splitTrustedGitHubPath(url) else {
            return false
        }
        guard parts.count == 7,
              parts[0] == "",
              parts[1].caseInsensitiveCompare(owner) == .orderedSame,
              parts[2].caseInsensitiveCompare(repo) == .orderedSame,
              parts[3] == "releases",
              parts[4] == "download",
              parts[5] == rawTag,
              parts[6] == assetName else {
            return false
        }
        return true
    }

    /// Canonical validated download URL for a safe asset name at an exact tag.
    public func validatedDownloadURL(rawTag: String, assetName: String) -> URL? {
        guard KeyKeyUpdateValidation.isSafeName(rawTag),
              KeyKeyUpdateValidation.isSafeName(assetName),
              let url = downloadBaseURL?
                .appendingPathComponent(rawTag)
                .appendingPathComponent(assetName),
              matchesDownloadURL(url, rawTag: rawTag, assetName: assetName) else {
            return nil
        }
        return url
    }
}

// MARK: - Release Metadata Models

public struct KeyKeyReleaseAsset: Equatable {
    public let name: String
    public let downloadURL: URL
    public let apiDigest: String?

    public init(name: String, downloadURL: URL, apiDigest: String?) {
        self.name = name
        self.downloadURL = downloadURL
        self.apiDigest = apiDigest
    }
}

public struct KeyKeyReleaseCandidate: Equatable {
    public let rawTag: String
    public let version: String
    public let releasePageURL: URL
    public let installer: KeyKeyReleaseAsset
    public let checksum: KeyKeyReleaseAsset

    public init(
        rawTag: String,
        version: String,
        releasePageURL: URL,
        installer: KeyKeyReleaseAsset,
        checksum: KeyKeyReleaseAsset
    ) {
        self.rawTag = rawTag
        self.version = version
        self.releasePageURL = releasePageURL
        self.installer = installer
        self.checksum = checksum
    }
}

// MARK: - Strict SHA256SUMS.txt Manifest Parser

public enum KeyKeyChecksumManifest {
    public static let maxBytes = 1_048_576
    public static let checksumAssetName = "SHA256SUMS.txt"

    public static func isValidDigestHex(_ value: String) -> Bool {
        return KeyKeyUpdateValidation.isValidDigestHex(value)
    }

    /// Parses a strict LF-only, UTF-8 (no BOM) manifest and returns the exact
    /// lowercased 64-hex digest for `assetName`. Every line must have the form
    /// `<64 hex><two spaces><safe filename>`; duplicate filenames are rejected.
    public static func digest(
        for assetName: String,
        from data: Data
    ) -> Result<String, KeyKeyUpdateFailure> {
        guard KeyKeyUpdateValidation.isSafeName(assetName) else {
            return .failure(.malformedChecksum("Installer asset name is not path-safe."))
        }
        guard data.count <= maxBytes else {
            return .failure(.sizeLimitExceeded("SHA256SUMS.txt exceeds 1 MiB."))
        }
        guard !data.isEmpty else {
            return .failure(.malformedChecksum("SHA256SUMS.txt is empty."))
        }
        // Reject UTF-8 BOM (EF BB BF) and any CR byte before decoding.
        let bytes = [UInt8](data)
        if bytes.count >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF {
            return .failure(.malformedChecksum("SHA256SUMS.txt must not contain a UTF-8 BOM."))
        }
        if bytes.contains(0x0D) {
            return .failure(.malformedChecksum("SHA256SUMS.txt must use LF line endings."))
        }
        guard let text = String(data: data, encoding: .utf8) else {
            return .failure(.malformedChecksum("SHA256SUMS.txt is not valid UTF-8."))
        }

        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        // A single trailing LF is allowed.
        if let last = lines.last, last.isEmpty {
            lines.removeLast()
        }
        guard !lines.isEmpty else {
            return .failure(.malformedChecksum("SHA256SUMS.txt is empty."))
        }

        var seenNames: Set<String> = []
        var matchedDigest: String? = nil

        for line in lines {
            if line.isEmpty || line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return .failure(.malformedChecksum("SHA256SUMS.txt contains an empty or whitespace-only line."))
            }
            let chars = Array(line)
            guard chars.count > 66 else {
                return .failure(.malformedChecksum("SHA256SUMS.txt contains a malformed entry."))
            }
            let hex = String(chars[0..<64])
            guard isValidDigestHex(hex) else {
                return .failure(.malformedChecksum("SHA256SUMS.txt contains a malformed digest."))
            }
            guard chars[64] == " " && chars[65] == " " else {
                return .failure(.malformedChecksum("SHA256SUMS.txt entries must use exactly two spaces as separator."))
            }
            let name = String(chars[66...])
            guard KeyKeyUpdateValidation.isSafeName(name) else {
                return .failure(.malformedChecksum("SHA256SUMS.txt contains an unsafe filename."))
            }
            if seenNames.contains(name) {
                return .failure(.malformedChecksum("SHA256SUMS.txt contains duplicate entries for \(name)."))
            }
            seenNames.insert(name)
            if name == assetName {
                matchedDigest = hex.lowercased()
            }
        }

        guard let digest = matchedDigest else {
            return .failure(.missingChecksumEntry("SHA256SUMS.txt does not contain an entry for \(assetName)."))
        }
        return .success(digest)
    }
}

// MARK: - Redirect Policy

/// Error thrown when a streamed/fetched response would exceed the caller's byte cap.
public struct KeyKeyUpdateSizeLimitError: Error, Equatable {
    public let message: String

    public init(message: String) {
        self.message = message
    }
}

public struct KeyKeyRedirectPolicy {
    public static let maxHops = 5

    public static let allowedHosts: Set<String> = [
        "api.github.com",
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
        "github-releases.githubusercontent.com"
    ]

    private static let cdnHosts: Set<String> = [
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
        "github-releases.githubusercontent.com"
    ]

    public static func isAllowedURL(_ url: URL) -> Bool {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return false
        }
        guard comps.scheme?.lowercased() == "https",
              comps.user == nil,
              comps.password == nil,
              comps.port == nil || comps.port == 443,
              let host = comps.host?.lowercased(),
              !host.isEmpty else {
            return false
        }
        // Exact host allowlist only: arbitrary `*.githubusercontent.com` subdomains are
        // not trusted. Candidate download URLs are additionally pinned to the configured
        // owner/repo/tag path before any request is made.
        return allowedHosts.contains(host)
    }

    /// Validates a redirect hop or final URL against the request's initial validated URL.
    ///
    /// - Release downloads from `github.com/<owner>/<repo>/releases/download/<tag>/<asset>`
    ///   may redirect only to the allowlisted GitHub CDN asset hosts or stay on the exact
    ///   same github.com asset path; redirects to another repo/tag/asset are rejected.
    /// - API / other requests may not redirect to a different URL at all.
    public static func isAllowedTarget(_ url: URL, from initialURL: URL) -> Bool {
        guard isAllowedURL(url),
              let initialComps = URLComponents(url: initialURL, resolvingAgainstBaseURL: false),
              let targetComps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let initialHost = initialComps.host?.lowercased(),
              let targetHost = targetComps.host?.lowercased() else {
            return false
        }
        if initialHost == "github.com" {
            if cdnHosts.contains(targetHost) { return true }
            if targetHost == "github.com" {
                return targetComps.query == nil
                    && targetComps.fragment == nil
                    && targetComps.percentEncodedQuery == nil
                    && targetComps.percentEncodedFragment == nil
                    && targetComps.percentEncodedPath == initialComps.percentEncodedPath
            }
            return false
        }
        return url == initialURL
    }

    public static func allowsRedirect(nextHops: Int, to url: URL, from initialURL: URL) -> Bool {
        guard nextHops >= 1 && nextHops <= maxHops else { return false }
        return isAllowedTarget(url, from: initialURL)
    }
}
