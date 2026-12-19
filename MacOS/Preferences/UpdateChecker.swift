import Foundation
import CryptoKit

// MARK: - Manual SHA-256-Verified GitHub Releases Updater (Preferences App ONLY — Never in IME!)

public enum KeyKeyUpdateStatus: Equatable {
    case idle
    case checking
    case upToDate(current: String)
    case updateAvailable(latest: String, releaseURL: String, pkgURL: String, sumsURL: String, assetName: String)
    case downloading(progress: Double)
    case verifiedReady(installerURL: URL, sha256: String)
    case failed(message: String)
}

private final class GitHubRedirectGuard: NSObject, URLSessionTaskDelegate {
    private var hopCount = 0
    private let maxHops = 5

    private static let allowedHosts: Set<String> = [
        "api.github.com",
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
        "github-releases.githubusercontent.com"
    ]

    static func isAllowedURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else {
            return false
        }
        return allowedHosts.contains(host) || host.hasSuffix(".githubusercontent.com")
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        hopCount += 1
        guard hopCount <= maxHops,
              let url = request.url,
              Self.isAllowedURL(url) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

public enum KeyKeyUpdateChecker {
    private static let maxJsonBytes = 1 * 1024 * 1024
    private static let maxInstallerBytes = 128 * 1024 * 1024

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

    public static func checkLatestRelease() async -> KeyKeyUpdateStatus {
        guard let url = URL(string: KeyKeyLocalization.githubReleasesApiURL) else {
            return .failed(message: "Invalid release URL.")
        }
        let guardDelegate = GitHubRedirectGuard()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 25
        let session = URLSession(configuration: config, delegate: guardDelegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var req = URLRequest(url: url)
        req.setValue("KeyKeyMac/\(KeyKeyLocalization.appVersion)", forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                let code = (response as? HTTPURLResponse)?.statusCode ?? -1
                return .failed(message: "HTTP \(code)")
            }
            guard data.count <= maxJsonBytes,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tagName = obj["tag_name"] as? String else {
                return .failed(message: "Invalid release metadata.")
            }
            let latest = tagName.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
            let htmlURL = (obj["html_url"] as? String) ?? "https://github.com/keithligh/KeyKeyMac/releases"
            if compareSemVer(KeyKeyLocalization.appVersion, latest) != .orderedAscending {
                return .upToDate(current: KeyKeyLocalization.appVersion)
            }

            var pkgURL = ""
            var assetName = ""
            var sumsURL = ""
            if let assets = obj["assets"] as? [[String: Any]] {
                for asset in assets {
                    let name = (asset["name"] as? String) ?? ""
                    let dl = (asset["browser_download_url"] as? String) ?? ""
                    if name == "SHA256SUMS.txt" {
                        sumsURL = dl
                    } else if name.hasSuffix(".pkg") || name.hasSuffix(".dmg") {
                        if pkgURL.isEmpty || name.hasSuffix(".pkg") {
                            pkgURL = dl
                            assetName = name
                        }
                    }
                }
            }
            return .updateAvailable(
                latest: latest,
                releaseURL: htmlURL,
                pkgURL: pkgURL,
                sumsURL: sumsURL,
                assetName: assetName
            )
        } catch is CancellationError {
            return .idle
        } catch {
            return .failed(message: error.localizedDescription)
        }
    }

    public static func downloadAndVerifyInstaller(
        pkgURLString: String,
        sumsURLString: String,
        assetName: String
    ) async -> KeyKeyUpdateStatus {
        guard let pkgURL = URL(string: pkgURLString),
              let sumsURL = URL(string: sumsURLString),
              GitHubRedirectGuard.isAllowedURL(pkgURL),
              GitHubRedirectGuard.isAllowedURL(sumsURL),
              !assetName.isEmpty else {
            return .failed(message: "Release is missing verified GitHub HTTPS installer or SHA256SUMS.txt URL.")
        }

        let guardDelegate = GitHubRedirectGuard()
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 180
        let session = URLSession(configuration: config, delegate: guardDelegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        do {
            // 1. Download mandatory SHA256SUMS.txt
            let (sumsData, sumsResp) = try await session.data(from: sumsURL)
            guard (sumsResp as? HTTPURLResponse)?.statusCode == 200,
                  sumsData.count <= maxJsonBytes,
                  let sumsText = String(data: sumsData, encoding: .utf8) else {
                return .failed(message: "Failed to fetch SHA256SUMS.txt.")
            }

            var expectedHex: String?
            for line in sumsText.split(separator: "\n") {
                let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
                if parts.count >= 2 {
                    let hash = String(parts[0]).lowercased()
                    let file = String(parts[1]).trimmingCharacters(in: CharacterSet(charactersIn: "* \r"))
                    if file == assetName && hash.count == 64 {
                        expectedHex = hash
                        break
                    }
                }
            }
            guard let expected = expectedHex else {
                return .failed(message: "SHA256SUMS.txt does not contain checksum for \(assetName).")
            }

            // 2. Download installer binary and verify SHA-256 strictly before launching
            let (pkgData, pkgResp) = try await session.data(from: pkgURL)
            guard (pkgResp as? HTTPURLResponse)?.statusCode == 200,
                  !pkgData.isEmpty,
                  pkgData.count <= maxInstallerBytes else {
                return .failed(message: "Installer download failed or exceeded size cap.")
            }

            let digest = SHA256.hash(data: pkgData)
            let actualHex = digest.map { String(format: "%02x", $0) }.joined()
            guard actualHex == expected else {
                return .failed(message: "SHA-256 verification failed! Expected \(expected.prefix(16))..., got \(actualHex.prefix(16))...")
            }

            let stageDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("KeyKeyMac-Update-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: stageDir, withIntermediateDirectories: true)
            let outURL = stageDir.appendingPathComponent(assetName)
            try pkgData.write(to: outURL, options: .atomic)
            return .verifiedReady(installerURL: outURL, sha256: actualHex)
        } catch is CancellationError {
            return .idle
        } catch {
            return .failed(message: error.localizedDescription)
        }
    }
}
