import Foundation
import AppKit

// MARK: - Explicit User-Initiated Update Coordinator (Preferences App ONLY)

/// Owns the single in-flight updater task, generation tracking, and the last verified
/// staged installer. Staging cleanup is fail-closed: cancelling, starting a new check
/// or download, or a failed explicit open removes app-owned staged artifacts that have
/// not been handed to Installer.app. A successfully opened installer is consumed from
/// the UI ready state and retained independently for a bounded handoff grace period so
/// later actions and app termination do not delete the package while Installer.app reads it.
@MainActor
public final class KeyKeyUpdateCoordinator {
    private let transport: KeyKeyHTTPTransport
    private let opener: (URL) -> Bool
    private let policy: KeyKeyUpdateAuthPolicy

    private var task: Task<Void, Never>?
    private var generation: UInt64 = 0
    private var lastVerified: (url: URL, assetName: String, sha256: String, authenticity: KeyKeyVerifiedAuthenticity)?

    public init(
        transport: KeyKeyHTTPTransport = KeyKeyURLSessionTransport(),
        policy: KeyKeyUpdateAuthPolicy = .buildTime(),
        opener: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }
    ) {
        self.transport = transport
        self.policy = policy
        self.opener = opener
    }

    /// Internal test hook: the currently tracked in-flight task (if any) so test suites
    /// can await a deterministic completion barrier instead of polling filesystem state.
    var inFlightTaskForTesting: Task<Void, Never>? {
        return task
    }

    public func startCheck(onUpdate: @escaping (KeyKeyUpdateStatus) -> Void) {
        task?.cancel()
        task = nil
        generation &+= 1
        let gen = generation
        clearLastVerified()
        KeyKeyUpdateChecker.cleanupStaleStagingDirectories()
        onUpdate(.checking)

        let transport = self.transport
        let policy = self.policy
        task = Task { [weak self] in
            let result = await KeyKeyUpdateChecker.checkLatestRelease(transport: transport, policy: policy)
            guard let self = self else { return }
            guard !Task.isCancelled, self.generation == gen else { return }
            self.clearLastVerified()
            self.task = nil
            onUpdate(result)
        }
    }

    public func startDownload(
        candidate: KeyKeyReleaseCandidate,
        onUpdate: @escaping (KeyKeyUpdateStatus) -> Void
    ) {
        task?.cancel()
        task = nil
        generation &+= 1
        let gen = generation
        clearLastVerified()
        KeyKeyUpdateChecker.cleanupStaleStagingDirectories()
        onUpdate(.downloading(progress: 0.3))

        let transport = self.transport
        let policy = self.policy
        task = Task { [weak self] in
            let result = await KeyKeyUpdateChecker.downloadAndVerifyInstaller(
                candidate: candidate,
                transport: transport,
                policy: policy
            )
            guard let self = self else {
                if case .verifiedReady(let url, _, _, _) = result {
                    KeyKeyUpdateChecker.cleanupStagingDirectory(containing: url)
                }
                return
            }
            guard !Task.isCancelled, self.generation == gen else {
                // Cancellation race: the download finished and staged an installer after
                // cancel()/supersede ran. Remove that stale staging directory and ignore
                // the late result so no artifact survives cancellation.
                if case .verifiedReady(let url, _, _, _) = result {
                    KeyKeyUpdateChecker.cleanupStagingDirectory(containing: url)
                }
                return
            }
            self.task = nil
            switch result {
            case .verifiedReady(let url, let assetName, let sha256, let authenticity):
                self.lastVerified = (url, assetName, sha256, authenticity)
            default:
                self.clearLastVerified()
            }
            onUpdate(result)
        }
    }

    /// Cancels any in-flight work, removes staged artifacts, and returns `.idle`.
    public func cancel() -> KeyKeyUpdateStatus {
        task?.cancel()
        task = nil
        generation &+= 1
        clearLastVerified()
        KeyKeyUpdateChecker.cleanupStaleStagingDirectories()
        return .idle
    }

    /// Explicit "Open Installer" action. Calls the opener at most once per invocation.
    /// Returns `nil` after a successful handoff (the UI ready state is consumed; the
    /// staged installer is moved to grace-period retention) or a `.failed(.launchFailed(...))`
    /// status after cleaning up the staged installer.
    public func openVerifiedInstaller() -> KeyKeyUpdateStatus? {
        guard let verified = lastVerified else { return nil }
        guard verified.url.isFileURL, !verified.assetName.isEmpty, !verified.sha256.isEmpty else {
            clearLastVerified()
            return .failed(.launchFailed("Verified installer state is incomplete."))
        }
        if opener(verified.url) {
            // Handoff succeeded: clear the ready UI state but keep the staged installer
            // available while Installer.app launches/reads it, then remove the app-owned
            // staging directory after the bounded grace period.
            let stagedURL = verified.url
            lastVerified = nil
            KeyKeyUpdateChecker.markStagedInstallerHandedOff(containing: stagedURL)
            let graceNanoseconds = UInt64(KeyKeyUpdateChecker.handedOffInstallerGracePeriod * 1_000_000_000)
            Task.detached {
                try? await Task.sleep(nanoseconds: graceNanoseconds)
                KeyKeyUpdateChecker.cleanupStagingDirectory(
                    containing: stagedURL,
                    ignoringHandoffGrace: true
                )
            }
            return nil
        }
        clearLastVerified()
        return .failed(.launchFailed("Could not open the verified installer."))
    }

    public func discardVerifiedInstaller() {
        clearLastVerified()
    }

    public func cleanupStaging() {
        task?.cancel()
        task = nil
        generation &+= 1
        clearLastVerified()
        KeyKeyUpdateChecker.cleanupStaleStagingDirectories()
    }

    private func clearLastVerified() {
        if let verified = lastVerified {
            KeyKeyUpdateChecker.cleanupStagingDirectory(containing: verified.url)
            lastVerified = nil
        }
    }
}
