import Darwin
import Foundation

/// Structured failure recorded by the owner-only permission helpers and migration walker.
/// Never carries file contents or secrets: only a path, a POSIX errno, and the step name.
public struct KeyKeyPermissionStepError: Equatable {
    public let path: String
    public let errno: Int32
    public let step: String

    public init(path: String, errno: Int32, step: String) {
        self.path = path
        self.errno = errno
        self.step = step
    }
}

public enum KeyKeyPermissionMigrationStopReason: String {
    case none
    case maxEntries
    case maxSeconds
}

/// Bounded, non-secret migration report (`DESIGN.md` `permissions-migration-report`).
///
/// Path arrays are capped (`pathsTruncated` discloses capping) while the matching `*Count`
/// fields always carry the full totals so callers can report honestly after truncation.
public struct KeyKeyUserDataMigrationReport {
    public let root: String
    public let changedPaths: [String]
    public let changedCount: Int
    public let skippedSymlinks: [String]
    public let skippedSymlinkCount: Int
    public let skippedHardlinks: [String]
    public let skippedHardlinkCount: Int
    public let skippedNonRegular: [String]
    public let skippedNonRegularCount: Int
    public let failures: [KeyKeyPermissionStepError]
    public let failureCount: Int
    public let residualACLPaths: [String]
    public let residualACLCount: Int
    public let incomplete: Bool
    public let stopReason: KeyKeyPermissionMigrationStopReason
    public let processedEntries: Int
    public let durationSeconds: Double
    public let pathsTruncated: Bool

    /// True when the tree is not fully owner-only (failure, residual ACL, skipped residual entry,
    /// or the bounded walk stopped early). A clean tree yields `false`.
    public var hasIssues: Bool {
        return failureCount > 0
            || residualACLCount > 0
            || skippedHardlinkCount > 0
            || skippedSymlinkCount > 0
            || skippedNonRegularCount > 0
            || incomplete
    }

    public var failedPaths: [String] {
        return failures.map { $0.path }
    }
}

public struct KeyKeyPermissionMigrationLimits: Equatable {
    public let maxEntries: Int
    public let maxSeconds: Double

    public init(maxEntries: Int, maxSeconds: Double) {
        self.maxEntries = maxEntries
        self.maxSeconds = maxSeconds
    }
}

/// Result of tightening the user phrase SQLite database + sidecars (`tightenSQLiteArtifacts`).
public struct KeyKeySQLiteTighteningReport {
    public let dbPath: String
    public let parentDirectory: String
    public let tightenedPaths: [String]
    public let failures: [KeyKeyPermissionStepError]
    public let residualACLPaths: [String]

    public var isClean: Bool {
        return failures.isEmpty && residualACLPaths.isEmpty
    }
}

/// Owner-only local data protection helpers (`0700` directories / `0600` regular files),
/// bounded non-destructive migration, and SQLite sidecar tightening for macOS user data.
///
/// Contract highlights (`references/darwin-permissions-sqlite.md`):
/// - Never follow symlinks; classify with `lstat`/`fstatat` and pin directories via
///   `open(O_NOFOLLOW | O_DIRECTORY)` + `fchmod` on the descriptor.
/// - Never chmod hard-linked regular files (`st_nlink > 1`), non-regular entries, or
///   entries owned by another uid.
/// - Never delete, truncate, move, rename, or clear flags to force a chmod.
/// - Never touch bundled read-only `resolveDataDir` resources, user-selected import/export
///   files, or directories above the app-owned user data root.
/// - Special bits (setuid/setgid/sticky) are stripped by setting exact `0700`/`0600`.
public enum KeyKeyUserDataPermissions {
    public static let defaultMaxEntries = 20000
    public static let defaultMaxSeconds = 2.0
    public static let maxStoredPaths = 100
    public static let maxStoredFailures = 50

    public static let maxEntriesEnvKey = "KEYKEY_PERMISSION_MIGRATION_MAX_ENTRIES"
    public static let maxSecondsEnvKey = "KEYKEY_PERMISSION_MIGRATION_MAX_SECONDS"

    // MARK: - Limits

    /// Parses bounded-walk limits from the environment. Invalid, zero, negative, or non-finite
    /// values fall back to the safe defaults (`20000` entries / `2.0` seconds) rather than
    /// accepting a zero limit that would silently skip migration.
    public static func migrationLimitsFromEnvironment(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> KeyKeyPermissionMigrationLimits {
        var entries = defaultMaxEntries
        if let raw = environment[maxEntriesEnvKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
           let parsed = Int(raw), parsed > 0 {
            entries = parsed
        }
        var seconds = defaultMaxSeconds
        if let raw = environment[maxSecondsEnvKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
           let parsed = Double(raw), parsed.isFinite, parsed > 0 {
            seconds = parsed
        }
        return KeyKeyPermissionMigrationLimits(maxEntries: entries, maxSeconds: seconds)
    }

    // MARK: - Owner-only directory creation / tightening

    /// Ensures `path` exists as a real directory (single level; parent must already exist) owned
    /// by the current uid with exact mode `0700`. Creates a missing final directory with
    /// `mkdir(..., 0700)` so there is no group/other exposure window, then verifies/tightens via
    /// an `O_NOFOLLOW | O_DIRECTORY` descriptor. Never follows a symlink and never chmods the
    /// parent directory. Returns `nil` on success or a structured failure.
    @discardableResult
    public static func ensureOwnerOnlyDirectory(path: String) -> KeyKeyPermissionStepError? {
        guard !path.isEmpty else {
            return KeyKeyPermissionStepError(path: path, errno: EINVAL, step: "path")
        }
        // Strip trailing slashes so lstat/open never follow a symlinked final path component.
        let target = stripTrailingSlashes(path)
        var st = stat()
        if Darwin.lstat(target, &st) != 0 {
            let e = errno
            if e == ENOENT {
                if Darwin.mkdir(target, 0o700) != 0 {
                    let me = errno
                    if me != EEXIST {
                        return KeyKeyPermissionStepError(path: path, errno: me, step: "mkdir")
                    }
                }
                if Darwin.lstat(target, &st) != 0 {
                    return KeyKeyPermissionStepError(path: path, errno: errno, step: "lstat")
                }
            } else {
                return KeyKeyPermissionStepError(path: path, errno: e, step: "lstat")
            }
        }
        let kind = st.st_mode & S_IFMT
        if kind == S_IFLNK {
            return KeyKeyPermissionStepError(path: path, errno: ELOOP, step: "symlink")
        }
        if kind != S_IFDIR {
            return KeyKeyPermissionStepError(path: path, errno: ENOTDIR, step: "type")
        }
        if st.st_uid != Darwin.geteuid() {
            return KeyKeyPermissionStepError(path: path, errno: EPERM, step: "ownership")
        }

        let fd = Darwin.open(target, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
        if fd < 0 {
            let e = errno
            if e == EACCES || e == EPERM {
                // Mode 0000/0100 directories cannot be opened for reading by the owner; fall back
                // to a non-following lchmod only after re-verifying the inode is still our directory.
                var cur = stat()
                guard Darwin.lstat(target, &cur) == 0,
                      (cur.st_mode & S_IFMT) == S_IFDIR,
                      cur.st_dev == st.st_dev,
                      cur.st_ino == st.st_ino else {
                    return KeyKeyPermissionStepError(path: path, errno: EIO, step: "race")
                }
                if Darwin.lchmod(target, 0o700) != 0 {
                    return KeyKeyPermissionStepError(path: path, errno: errno, step: "fchmod")
                }
                return nil
            }
            if e == ENOENT { return nil }
            return KeyKeyPermissionStepError(path: path, errno: e, step: "open")
        }
        defer { Darwin.close(fd) }

        var fst = stat()
        guard Darwin.fstat(fd, &fst) == 0 else {
            return KeyKeyPermissionStepError(path: path, errno: errno, step: "fstat")
        }
        guard (fst.st_mode & S_IFMT) == S_IFDIR,
              fst.st_dev == st.st_dev,
              fst.st_ino == st.st_ino else {
            return KeyKeyPermissionStepError(path: path, errno: EIO, step: "race")
        }
        if (fst.st_mode & 0o7777) != 0o700 {
            if Darwin.fchmod(fd, 0o700) != 0 {
                return KeyKeyPermissionStepError(path: path, errno: errno, step: "fchmod")
            }
        }
        return nil
    }

    /// Tightens an existing app-owned directory to `0700` without creating it. Missing paths
    /// (and symlinks, non-directories, or other-uid owners) return without modification.
    @discardableResult
    public static func ensureOwnerOnlyDirectoryNoCreate(path: String) -> KeyKeyPermissionStepError? {
        guard !path.isEmpty else {
            return KeyKeyPermissionStepError(path: path, errno: EINVAL, step: "path")
        }
        let target = stripTrailingSlashes(path)
        var st = stat()
        if Darwin.lstat(target, &st) != 0 {
            let e = errno
            return e == ENOENT ? nil : KeyKeyPermissionStepError(path: path, errno: e, step: "lstat")
        }
        return ensureOwnerOnlyDirectory(path: path)
    }

    /// Tightens (or creates) a directory chain that is known to live under the app-owned user
    /// data root: missing components are created `0700` from the nearest existing ancestor down,
    /// and every existing component from that ancestor down to `path` is tightened to `0700`.
    /// Existing ancestors above the nearest existing component (e.g. `~/Library`,
    /// `~/Library/Application Support`, `/tmp`) are never modified.
    @discardableResult
    public static func ensureOwnerOnlyDirectoryChain(path: String) -> KeyKeyPermissionStepError? {
        guard !path.isEmpty else {
            return KeyKeyPermissionStepError(path: path, errno: EINVAL, step: "path")
        }
        let trimmedPath = stripTrailingSlashes(path)
        var components: [String] = []
        var cursor = trimmedPath
        while !cursor.isEmpty && cursor != "/" {
            components.append(cursor)
            let parent = (cursor as NSString).deletingLastPathComponent
            if parent == cursor || parent.isEmpty { break }
            cursor = parent
        }
        // Find the deepest existing component.
        var deepestExistingIndex: Int?
        for (idx, component) in components.enumerated() {
            var st = stat()
            if Darwin.lstat(component, &st) == 0 {
                deepestExistingIndex = idx
                break
            }
            let e = errno
            if e != ENOENT {
                return KeyKeyPermissionStepError(path: component, errno: e, step: "lstat")
            }
        }
        // Only the target itself (when it already exists) and components below the deepest
        // existing ancestor are ever created/tightened; existing ancestors above the chain are
        // never modified.
        if let existingIndex = deepestExistingIndex {
            if existingIndex == 0 {
                return ensureOwnerOnlyDirectory(path: components[0])
            }
            for idx in stride(from: existingIndex - 1, through: 0, by: -1) {
                if let err = ensureOwnerOnlyDirectory(path: components[idx]) {
                    return err
                }
            }
            return nil
        }
        for idx in stride(from: components.count - 1, through: 0, by: -1) {
            if let err = ensureOwnerOnlyDirectory(path: components[idx]) {
                return err
            }
        }
        return nil
    }

    /// Tightens an existing regular file to exact mode `0600` (stripping special bits) using a
    /// non-following descriptor. Skips hard links (`st_nlink > 1`), symlinks, non-regular entries
    /// and entries owned by another uid. Returns `nil` on success (including already `0600` or
    /// missing file).
    @discardableResult
    public static func tightenFile(path: String) -> KeyKeyPermissionStepError? {
        guard !path.isEmpty else {
            return KeyKeyPermissionStepError(path: path, errno: EINVAL, step: "path")
        }
        let target = stripTrailingSlashes(path)
        var st = stat()
        if Darwin.lstat(target, &st) != 0 {
            let e = errno
            return e == ENOENT ? nil : KeyKeyPermissionStepError(path: path, errno: e, step: "lstat")
        }
        let kind = st.st_mode & S_IFMT
        if kind == S_IFLNK {
            return KeyKeyPermissionStepError(path: path, errno: ELOOP, step: "symlink")
        }
        if kind != S_IFREG {
            return KeyKeyPermissionStepError(path: path, errno: EINVAL, step: "type")
        }
        if st.st_uid != Darwin.geteuid() {
            return KeyKeyPermissionStepError(path: path, errno: EPERM, step: "ownership")
        }
        if st.st_nlink > 1 {
            return KeyKeyPermissionStepError(path: path, errno: EPERM, step: "hardlink")
        }
        let outcome = tightenExistingRegularFile(path: target, expected: st)
        return outcome.failure
    }

    // MARK: - Bounded non-destructive migration

    /// Iteratively walks `rootPath` (never following symlinks) and tightens real directories to
    /// `0700` and regular files to `0600`, preserving names/bytes and skipping symlinks,
    /// hard-linked files, non-regular entries, and entries owned by another uid.
    ///
    /// Bounded by `maxEntries` and `maxSeconds` (defaults from the environment, see
    /// `migrationLimitsFromEnvironment`); on cap the walk stops with `incomplete == true`.
    /// Missing root is a clean no-op report. Never creates the root or any entry.
    public static func migrateUserDataTree(
        rootPath: String,
        maxEntries: Int? = nil,
        maxSeconds: Double? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> KeyKeyUserDataMigrationReport {
        let limits = migrationLimitsFromEnvironment(environment: environment)
        let effectiveMaxEntries: Int
        if let m = maxEntries, m > 0 {
            effectiveMaxEntries = m
        } else {
            effectiveMaxEntries = limits.maxEntries
        }
        let requestedSeconds = maxSeconds ?? limits.maxSeconds
        let effectiveMaxSeconds = (requestedSeconds.isFinite && requestedSeconds > 0)
            ? requestedSeconds
            : limits.maxSeconds

        let builder = MigrationBuilder(
            root: rootPath,
            maxEntries: effectiveMaxEntries,
            maxSeconds: effectiveMaxSeconds
        )
        guard !rootPath.isEmpty else { return builder.build() }

        // Strip trailing slashes so a symlinked root path is never followed by lstat/open.
        let rootTarget = stripTrailingSlashes(rootPath)
        var rootSt = stat()
        if Darwin.lstat(rootTarget, &rootSt) != 0 {
            let e = errno
            if e != ENOENT {
                builder.recordFailure(KeyKeyPermissionStepError(path: rootPath, errno: e, step: "lstat"))
            }
            return builder.build()
        }
        if builder.isLimitReached() { return builder.build() }
        builder.processedEntries += 1

        let rootKind = rootSt.st_mode & S_IFMT
        if rootKind == S_IFLNK {
            builder.recordSkippedSymlink(rootPath)
            return builder.build()
        }
        if rootKind != S_IFDIR {
            builder.recordSkippedNonRegular(rootPath)
            return builder.build()
        }

        var stack: [DirFrame] = []
        defer {
            for frame in stack {
                frame.close()
            }
        }
        guard let rootFrame = openDirectoryFrame(
            parentFd: nil,
            name: nil,
            path: rootTarget,
            expected: rootSt,
            builder: builder
        ) else {
            return builder.build()
        }
        stack.append(rootFrame)

        while let top = stack.last {
            if builder.isLimitReached() { break }
            guard let name = nextEntryName(top.dir) else {
                _ = stack.removeLast()
                top.close()
                continue
            }
            if name == "." || name == ".." { continue }
            if builder.isLimitReached() { break }
            builder.processedEntries += 1

            let childPath = joinPath(top.path, name)
            var st = stat()
            if Darwin.fstatat(top.fd, name, &st, AT_SYMLINK_NOFOLLOW) != 0 {
                let e = errno
                if e != ENOENT {
                    builder.recordFailure(KeyKeyPermissionStepError(path: childPath, errno: e, step: "lstat"))
                }
                continue
            }
            switch st.st_mode & S_IFMT {
            case S_IFLNK:
                builder.recordSkippedSymlink(childPath)
            case S_IFDIR:
                if let frame = openDirectoryFrame(
                    parentFd: top.fd,
                    name: name,
                    path: childPath,
                    expected: st,
                    builder: builder
                ) {
                    stack.append(frame)
                }
            case S_IFREG:
                if st.st_nlink > 1 {
                    builder.recordSkippedHardlink(childPath)
                    if hasExtendedACL(pathNoFollow: childPath) {
                        builder.recordResidualACL(childPath)
                    }
                } else if st.st_uid != Darwin.geteuid() {
                    builder.recordFailure(KeyKeyPermissionStepError(path: childPath, errno: EPERM, step: "ownership"))
                } else {
                    let outcome = tightenExistingRegularFile(path: childPath, expected: st)
                    if outcome.changed { builder.recordChanged(childPath) }
                    if let failure = outcome.failure { builder.recordFailure(failure) }
                    if outcome.residualACL { builder.recordResidualACL(childPath) }
                }
            default:
                builder.recordSkippedNonRegular(childPath)
            }
        }
        return builder.build()
    }

    // MARK: - SQLite sidecar tightening

    /// Ensures the phrase DB parent directory (`OVIMMandarinPackage`) is `0700` and tightens any
    /// existing `SmartMandarinUserData.db` + `-wal` / `-shm` / `-journal` / `.epoch` sidecars to
    /// `0600`. Never pre-creates sidecar files and tolerates missing dirs/files.
    @discardableResult
    public static func tightenSQLiteArtifacts(
        dbPath: String,
        createParentDirectory: Bool = true
    ) -> KeyKeySQLiteTighteningReport {
        var tightenedPaths: [String] = []
        var failures: [KeyKeyPermissionStepError] = []
        var residualACLPaths: [String] = []
        let parent = (dbPath as NSString).deletingLastPathComponent

        func makeReport() -> KeyKeySQLiteTighteningReport {
            return KeyKeySQLiteTighteningReport(
                dbPath: dbPath,
                parentDirectory: parent,
                tightenedPaths: tightenedPaths,
                failures: failures,
                residualACLPaths: residualACLPaths
            )
        }

        var parentFd: Int32 = -1
        defer {
            if parentFd >= 0 { Darwin.close(parentFd) }
        }

        if !parent.isEmpty && parent != dbPath {
            var pst = stat()
            if Darwin.lstat(parent, &pst) == 0 {
                if (pst.st_mode & S_IFMT) == S_IFLNK {
                    // Never process children through a rejected symlinked parent.
                    failures.append(KeyKeyPermissionStepError(path: parent, errno: ELOOP, step: "symlink"))
                    return makeReport()
                }
                if (pst.st_mode & S_IFMT) != S_IFDIR {
                    failures.append(KeyKeyPermissionStepError(path: parent, errno: ENOTDIR, step: "type"))
                    return makeReport()
                }
                if pst.st_uid != Darwin.geteuid() {
                    failures.append(KeyKeyPermissionStepError(path: parent, errno: EPERM, step: "ownership"))
                    return makeReport()
                }
                let outcome = tightenExistingDirectory(path: parent, expected: pst)
                if outcome.changed { tightenedPaths.append(parent) }
                if let failure = outcome.failure {
                    failures.append(failure)
                    return makeReport()
                }
                if outcome.residualACL { residualACLPaths.append(parent) }
                let fd = Darwin.open(parent, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
                if fd < 0 {
                    failures.append(KeyKeyPermissionStepError(path: parent, errno: errno, step: "open"))
                    return makeReport()
                }
                parentFd = fd
                var fst = stat()
                guard Darwin.fstat(fd, &fst) == 0 else {
                    failures.append(KeyKeyPermissionStepError(path: parent, errno: errno, step: "fstat"))
                    return makeReport()
                }
                guard (fst.st_mode & S_IFMT) == S_IFDIR,
                      fst.st_dev == pst.st_dev,
                      fst.st_ino == pst.st_ino else {
                    failures.append(KeyKeyPermissionStepError(path: parent, errno: EIO, step: "race"))
                    return makeReport()
                }
            } else {
                let e = errno
                if e == ENOENT {
                    if createParentDirectory {
                        if let err = ensureOwnerOnlyDirectoryChain(path: parent) {
                            failures.append(err)
                            return makeReport()
                        }
                        if let err = ensureOwnerOnlyDirectory(path: parent) {
                            failures.append(err)
                            return makeReport()
                        }
                        tightenedPaths.append(parent)
                        let fd = Darwin.open(parent, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
                        if fd < 0 {
                            failures.append(KeyKeyPermissionStepError(path: parent, errno: errno, step: "open"))
                            return makeReport()
                        }
                        parentFd = fd
                        var fst = stat()
                        guard Darwin.fstat(fd, &fst) == 0 else {
                            failures.append(KeyKeyPermissionStepError(path: parent, errno: errno, step: "fstat"))
                            return makeReport()
                        }
                        guard (fst.st_mode & S_IFMT) == S_IFDIR,
                              fst.st_uid == Darwin.geteuid() else {
                            failures.append(KeyKeyPermissionStepError(path: parent, errno: EIO, step: "race"))
                            return makeReport()
                        }
                    } else {
                        return makeReport()
                    }
                } else {
                    failures.append(KeyKeyPermissionStepError(path: parent, errno: e, step: "lstat"))
                    return makeReport()
                }
            }
        }

        let candidatePaths = [
            dbPath,
            dbPath + "-wal",
            dbPath + "-shm",
            dbPath + "-journal",
            dbPath + ".epoch"
        ]
        for artifactPath in candidatePaths where !artifactPath.isEmpty {
            if parentFd >= 0 {
                let name = (artifactPath as NSString).lastPathComponent
                guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else { continue }
                var st = stat()
                if Darwin.fstatat(parentFd, name, &st, AT_SYMLINK_NOFOLLOW) != 0 {
                    let e = errno
                    if e != ENOENT {
                        failures.append(KeyKeyPermissionStepError(path: artifactPath, errno: e, step: "lstat"))
                    }
                    continue
                }
                let kind = st.st_mode & S_IFMT
                if kind == S_IFLNK {
                    failures.append(KeyKeyPermissionStepError(path: artifactPath, errno: ELOOP, step: "symlink"))
                    continue
                }
                if kind != S_IFREG {
                    failures.append(KeyKeyPermissionStepError(path: artifactPath, errno: EINVAL, step: "type"))
                    continue
                }
                if st.st_nlink > 1 {
                    failures.append(KeyKeyPermissionStepError(path: artifactPath, errno: EPERM, step: "hardlink"))
                    continue
                }
                if st.st_uid != Darwin.geteuid() {
                    failures.append(KeyKeyPermissionStepError(path: artifactPath, errno: EPERM, step: "ownership"))
                    continue
                }
                let outcome = tightenExistingRegularFileInDirectory(
                    parentFd: parentFd,
                    name: name,
                    path: artifactPath,
                    expected: st
                )
                if outcome.changed { tightenedPaths.append(artifactPath) }
                if let failure = outcome.failure { failures.append(failure) }
                if outcome.residualACL { residualACLPaths.append(artifactPath) }
                continue
            }

            // Degenerate path without a parent directory: path-based fallback.
            var st = stat()
            if Darwin.lstat(artifactPath, &st) != 0 {
                let e = errno
                if e != ENOENT {
                    failures.append(KeyKeyPermissionStepError(path: artifactPath, errno: e, step: "lstat"))
                }
                continue
            }
            let kind = st.st_mode & S_IFMT
            if kind == S_IFLNK {
                failures.append(KeyKeyPermissionStepError(path: artifactPath, errno: ELOOP, step: "symlink"))
                continue
            }
            if kind != S_IFREG {
                failures.append(KeyKeyPermissionStepError(path: artifactPath, errno: EINVAL, step: "type"))
                continue
            }
            if st.st_nlink > 1 {
                failures.append(KeyKeyPermissionStepError(path: artifactPath, errno: EPERM, step: "hardlink"))
                continue
            }
            if st.st_uid != Darwin.geteuid() {
                failures.append(KeyKeyPermissionStepError(path: artifactPath, errno: EPERM, step: "ownership"))
                continue
            }
            var outcome = TightenOutcome()
            if (st.st_mode & 0o7777) != 0o600 {
                if let fallback = lchmodAfterIdentityCheck(path: artifactPath, expected: st, type: S_IFREG, mode: 0o600) {
                    outcome.failure = fallback
                } else {
                    outcome.changed = true
                }
            }
            if hasExtendedACL(pathNoFollow: artifactPath) { outcome.residualACL = true }
            if outcome.changed { tightenedPaths.append(artifactPath) }
            if let failure = outcome.failure { failures.append(failure) }
            if outcome.residualACL { residualACLPaths.append(artifactPath) }
        }

        return makeReport()
    }

    // MARK: - Diagnostics (non-secret)

    /// Localized, non-modal warning for Preferences when migration could not fully enforce
    /// owner-only permissions. Returns `nil` for a clean tree. Paths are reduced to
    /// root-relative/basename form and never include file contents.
    public static func localizedWarning(for report: KeyKeyUserDataMigrationReport, lang: String) -> String? {
        guard report.hasIssues else { return nil }
        let skippedCount = report.skippedSymlinkCount + report.skippedHardlinkCount + report.skippedNonRegularCount
        return KeyKeyLocalization.userDataPermissionWarning(
            lang: lang,
            changedCount: report.changedCount,
            failureCount: report.failureCount,
            residualACLCount: report.residualACLCount,
            skippedCount: skippedCount,
            incomplete: report.incomplete,
            representativePaths: representativeIssuePaths(for: report)
        )
    }

    /// Concise `NSLog`-safe summary (counts + root-relative representative paths, no contents,
    /// no full home path).
    public static func logSummary(for report: KeyKeyUserDataMigrationReport) -> String {
        var parts: [String] = [
            "root=\((report.root as NSString).lastPathComponent)",
            "changed=\(report.changedCount)",
            "skippedSymlinks=\(report.skippedSymlinkCount)",
            "skippedHardlinks=\(report.skippedHardlinkCount)",
            "skippedNonRegular=\(report.skippedNonRegularCount)",
            "failures=\(report.failureCount)",
            "residualACL=\(report.residualACLCount)",
            "incomplete=\(report.incomplete ? "true:\(report.stopReason.rawValue)" : "false")",
            "processed=\(report.processedEntries)",
            "durationMs=\(Int((report.durationSeconds * 1000.0).rounded()))"
        ]
        if !report.failures.isEmpty {
            let items = report.failures.prefix(3).map { f -> String in
                "\(relativePath(f.path, root: report.root)):\(f.step):\(f.errno)"
            }
            parts.append("firstFailures=\(items.joined(separator: ","))")
        }
        if !report.residualACLPaths.isEmpty {
            let items = report.residualACLPaths.prefix(3).map { relativePath($0, root: report.root) }
            parts.append("residualACLPaths=\(items.joined(separator: ","))")
        }
        if report.pathsTruncated {
            parts.append("pathsTruncated=true")
        }
        return parts.joined(separator: " ")
    }

    /// Concise log summary for SQLite tightening reports (non-secret).
    public static func logSummary(for report: KeyKeySQLiteTighteningReport) -> String {
        return "sqliteTightening tightened=\(report.tightenedPaths.count) failures=\(report.failures.count) residualACL=\(report.residualACLPaths.count)"
    }

    private static func representativeIssuePaths(for report: KeyKeyUserDataMigrationReport) -> [String] {
        var candidates: [String] = []
        candidates.append(contentsOf: report.failures.map { $0.path })
        candidates.append(contentsOf: report.residualACLPaths)
        candidates.append(contentsOf: report.skippedHardlinks)
        candidates.append(contentsOf: report.skippedSymlinks)
        candidates.append(contentsOf: report.skippedNonRegular)
        var seen = Set<String>()
        var result: [String] = []
        for path in candidates {
            let rel = relativePath(path, root: report.root)
            if seen.insert(rel).inserted {
                result.append(rel)
            }
            if result.count >= 3 { break }
        }
        return result
    }

    private static func relativePath(_ path: String, root: String) -> String {
        let trimmedRoot = root.hasSuffix("/") ? String(root.dropLast()) : root
        if path == trimmedRoot || path == root {
            let base = (trimmedRoot as NSString).lastPathComponent
            return base.isEmpty ? "." : base
        }
        let prefix = trimmedRoot + "/"
        if path.hasPrefix(prefix) {
            return String(path.dropFirst(prefix.count))
        }
        let base = (path as NSString).lastPathComponent
        return base.isEmpty ? path : base
    }

    // MARK: - Low-level descriptor helpers

    private static func stripTrailingSlashes(_ path: String) -> String {
        var result = path
        while result.count > 1 && result.hasSuffix("/") {
            result.removeLast()
        }
        return result
    }

    private struct TightenOutcome {
        var changed: Bool = false
        var failure: KeyKeyPermissionStepError? = nil
        var residualACL: Bool = false
    }

    /// Descriptor-pinned variant used by `tightenSQLiteArtifacts`: all path resolution is
    /// relative to the already-verified parent directory fd (`fstatat`/`fchmodat`) so an
    /// intermediate symlink swap cannot redirect processing outside the accepted tree. It
    /// deliberately does not open the live SQLite DB/WAL/SHM files, because closing a
    /// descriptor for a locked file drops the process's POSIX record locks.
    private static func tightenExistingRegularFileInDirectory(
        parentFd: Int32,
        name: String,
        path: String,
        expected: stat
    ) -> TightenOutcome {
        var outcome = TightenOutcome()
        if expected.st_uid != Darwin.geteuid() {
            outcome.failure = KeyKeyPermissionStepError(path: path, errno: EPERM, step: "ownership")
            return outcome
        }
        if expected.st_nlink > 1 {
            if hasExtendedACL(pathNoFollow: path) { outcome.residualACL = true }
            return outcome
        }

        if (expected.st_mode & 0o7777) != 0o600 {
            if Darwin.fchmodat(parentFd, name, 0o600, AT_SYMLINK_NOFOLLOW) != 0 {
                let e = errno
                if e == ENOENT { return outcome }
                outcome.failure = KeyKeyPermissionStepError(path: path, errno: e, step: "fchmod")
                return outcome
            }
            outcome.changed = true
        }
        if hasExtendedACL(pathNoFollow: path) { outcome.residualACL = true }
        return outcome
    }

    private static func tightenExistingRegularFile(path: String, expected: stat) -> TightenOutcome {
        var outcome = TightenOutcome()
        if expected.st_uid != Darwin.geteuid() {
            outcome.failure = KeyKeyPermissionStepError(path: path, errno: EPERM, step: "ownership")
            return outcome
        }
        if expected.st_nlink > 1 {
            if hasExtendedACL(pathNoFollow: path) { outcome.residualACL = true }
            return outcome
        }

        let fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        if fd < 0 {
            let e = errno
            if e == ENOENT { return outcome }
            if e == EACCES || e == EPERM {
                // Mode 0000/0200 files cannot be opened for reading by the owner: tighten with a
                // non-following lchmod after verifying the final component is still the same inode.
                if let fallback = lchmodAfterIdentityCheck(path: path, expected: expected, type: S_IFREG, mode: 0o600) {
                    outcome.failure = fallback
                    return outcome
                }
                outcome.changed = true
                if hasExtendedACL(pathNoFollow: path) { outcome.residualACL = true }
                return outcome
            }
            outcome.failure = KeyKeyPermissionStepError(path: path, errno: e, step: "open")
            return outcome
        }
        defer { Darwin.close(fd) }

        var fst = stat()
        guard Darwin.fstat(fd, &fst) == 0 else {
            outcome.failure = KeyKeyPermissionStepError(path: path, errno: errno, step: "fstat")
            return outcome
        }
        guard (fst.st_mode & S_IFMT) == S_IFREG,
              fst.st_dev == expected.st_dev,
              fst.st_ino == expected.st_ino else {
            outcome.failure = KeyKeyPermissionStepError(path: path, errno: EIO, step: "race")
            return outcome
        }
        if (fst.st_mode & 0o7777) != 0o600 {
            if Darwin.fchmod(fd, 0o600) != 0 {
                outcome.failure = KeyKeyPermissionStepError(path: path, errno: errno, step: "fchmod")
            } else {
                outcome.changed = true
            }
        }
        if hasExtendedACL(fd: fd) { outcome.residualACL = true }
        return outcome
    }

    private static func tightenExistingDirectory(path: String, expected: stat) -> TightenOutcome {
        var outcome = TightenOutcome()
        if expected.st_uid != Darwin.geteuid() {
            outcome.failure = KeyKeyPermissionStepError(path: path, errno: EPERM, step: "ownership")
            return outcome
        }
        let fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
        if fd < 0 {
            let e = errno
            if e == ENOENT { return outcome }
            if e == EACCES || e == EPERM {
                if let fallback = lchmodAfterIdentityCheck(path: path, expected: expected, type: S_IFDIR, mode: 0o700) {
                    outcome.failure = fallback
                    return outcome
                }
                outcome.changed = true
                if hasExtendedACL(pathNoFollow: path) { outcome.residualACL = true }
                return outcome
            }
            outcome.failure = KeyKeyPermissionStepError(path: path, errno: e, step: "open")
            return outcome
        }
        defer { Darwin.close(fd) }

        var fst = stat()
        guard Darwin.fstat(fd, &fst) == 0 else {
            outcome.failure = KeyKeyPermissionStepError(path: path, errno: errno, step: "fstat")
            return outcome
        }
        guard (fst.st_mode & S_IFMT) == S_IFDIR,
              fst.st_dev == expected.st_dev,
              fst.st_ino == expected.st_ino else {
            outcome.failure = KeyKeyPermissionStepError(path: path, errno: EIO, step: "race")
            return outcome
        }
        if (fst.st_mode & 0o7777) != 0o700 {
            if Darwin.fchmod(fd, 0o700) != 0 {
                outcome.failure = KeyKeyPermissionStepError(path: path, errno: errno, step: "fchmod")
            } else {
                outcome.changed = true
            }
        }
        if hasExtendedACL(fd: fd) { outcome.residualACL = true }
        return outcome
    }

    private static func lchmodAfterIdentityCheck(
        path: String,
        expected: stat,
        type: mode_t,
        mode: mode_t
    ) -> KeyKeyPermissionStepError? {
        var cur = stat()
        guard Darwin.lstat(path, &cur) == 0,
              (cur.st_mode & S_IFMT) == type,
              cur.st_dev == expected.st_dev,
              cur.st_ino == expected.st_ino,
              cur.st_uid == Darwin.geteuid() else {
            return KeyKeyPermissionStepError(path: path, errno: EIO, step: "race")
        }
        if Darwin.lchmod(path, mode) != 0 {
            return KeyKeyPermissionStepError(path: path, errno: errno, step: "fchmod")
        }
        return nil
    }

    private final class DirFrame {
        let dir: UnsafeMutablePointer<DIR>
        let path: String

        init(dir: UnsafeMutablePointer<DIR>, path: String) {
            self.dir = dir
            self.path = path
        }

        var fd: Int32 {
            return dirfd(dir)
        }

        func close() {
            _ = closedir(dir)
        }
    }

    private static func openDirectoryFrame(
        parentFd: Int32?,
        name: String?,
        path: String,
        expected: stat,
        builder: MigrationBuilder
    ) -> DirFrame? {
        if expected.st_uid != Darwin.geteuid() {
            builder.recordFailure(KeyKeyPermissionStepError(path: path, errno: EPERM, step: "ownership"))
            return nil
        }
        var fd: Int32 = -1
        if let pfd = parentFd, let n = name {
            fd = Darwin.openat(pfd, n, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
        } else {
            fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
        }
        if fd < 0 {
            let e = errno
            if e == ENOENT { return nil }
            if e == EACCES || e == EPERM {
                if let fallback = lchmodAfterIdentityCheck(path: path, expected: expected, type: S_IFDIR, mode: 0o700) {
                    builder.recordFailure(fallback)
                    return nil
                }
                builder.recordChanged(path)
                if hasExtendedACL(pathNoFollow: path) { builder.recordResidualACL(path) }
                if let pfd = parentFd, let n = name {
                    fd = Darwin.openat(pfd, n, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
                } else {
                    fd = Darwin.open(path, O_RDONLY | O_NOFOLLOW | O_DIRECTORY | O_CLOEXEC)
                }
                if fd < 0 {
                    builder.recordFailure(KeyKeyPermissionStepError(path: path, errno: errno, step: "open"))
                    return nil
                }
            } else {
                builder.recordFailure(KeyKeyPermissionStepError(path: path, errno: e, step: "open"))
                return nil
            }
        }

        var fst = stat()
        guard Darwin.fstat(fd, &fst) == 0 else {
            let e = errno
            Darwin.close(fd)
            builder.recordFailure(KeyKeyPermissionStepError(path: path, errno: e, step: "fstat"))
            return nil
        }
        guard (fst.st_mode & S_IFMT) == S_IFDIR,
              fst.st_dev == expected.st_dev,
              fst.st_ino == expected.st_ino else {
            Darwin.close(fd)
            builder.recordFailure(KeyKeyPermissionStepError(path: path, errno: EIO, step: "race"))
            return nil
        }
        if (fst.st_mode & 0o7777) != 0o700 {
            if Darwin.fchmod(fd, 0o700) != 0 {
                // Record honestly but keep traversing: children can still be tightened.
                builder.recordFailure(KeyKeyPermissionStepError(path: path, errno: errno, step: "fchmod"))
            } else {
                builder.recordChanged(path)
            }
        }
        if hasExtendedACL(fd: fd) { builder.recordResidualACL(path) }
        guard let dir = fdopendir(fd) else {
            let e = errno
            Darwin.close(fd)
            builder.recordFailure(KeyKeyPermissionStepError(path: path, errno: e, step: "fdopendir"))
            return nil
        }
        return DirFrame(dir: dir, path: path)
    }

    private static func nextEntryName(_ dir: UnsafeMutablePointer<DIR>) -> String? {
        guard let ent = Darwin.readdir(dir) else { return nil }
        return withUnsafePointer(to: ent.pointee.d_name) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { cStr in
                String(cString: cStr)
            }
        }
    }

    private static func joinPath(_ parent: String, _ name: String) -> String {
        if parent.hasSuffix("/") { return parent + name }
        return parent + "/" + name
    }

    /// True when the file/directory has an explicit macOS extended ACL entry. `acl_get_fd_np` /
    /// `acl_get_link_np` return `NULL` (`ENOENT`) when no extended ACL exists; when they return an
    /// ACL we count entries (a non-empty entry set means residual non-POSIX access we must report
    /// rather than strip).
    private static func hasExtendedACL(fd: Int32) -> Bool {
        guard let acl = acl_get_fd_np(fd, ACL_TYPE_EXTENDED) else { return false }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        var entry: acl_entry_t? = nil
        if acl_get_entry(acl, ACL_FIRST_ENTRY.rawValue, &entry) != 0 { return false }
        var count = 1
        while acl_get_entry(acl, ACL_NEXT_ENTRY.rawValue, &entry) == 0 {
            count += 1
            if count > 1024 { break }
        }
        return count > 0
    }

    private static func hasExtendedACL(pathNoFollow path: String) -> Bool {
        guard let acl = acl_get_link_np(path, ACL_TYPE_EXTENDED) else { return false }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        var entry: acl_entry_t? = nil
        if acl_get_entry(acl, ACL_FIRST_ENTRY.rawValue, &entry) != 0 { return false }
        var count = 1
        while acl_get_entry(acl, ACL_NEXT_ENTRY.rawValue, &entry) == 0 {
            count += 1
            if count > 1024 { break }
        }
        return count > 0
    }

    // MARK: - Report accumulator

    private final class MigrationBuilder {
        let root: String
        let maxEntries: Int
        let maxSeconds: Double
        let startedNanos: UInt64
        var processedEntries: Int = 0
        var stopReason: KeyKeyPermissionMigrationStopReason = .none
        var pathsTruncated: Bool = false

        var changedPaths: [String] = []
        var changedCount: Int = 0
        var skippedSymlinks: [String] = []
        var skippedSymlinkCount: Int = 0
        var skippedHardlinks: [String] = []
        var skippedHardlinkCount: Int = 0
        var skippedNonRegular: [String] = []
        var skippedNonRegularCount: Int = 0
        var failures: [KeyKeyPermissionStepError] = []
        var failureCount: Int = 0
        var residualACLPaths: [String] = []
        var residualACLCount: Int = 0

        init(root: String, maxEntries: Int, maxSeconds: Double) {
            self.root = root
            self.maxEntries = maxEntries
            self.maxSeconds = maxSeconds
            self.startedNanos = DispatchTime.now().uptimeNanoseconds
        }

        func elapsedSeconds() -> Double {
            let now = DispatchTime.now().uptimeNanoseconds
            let delta = now >= startedNanos ? now - startedNanos : 0
            return Double(delta) / 1_000_000_000.0
        }

        func isLimitReached() -> Bool {
            if stopReason != .none { return true }
            if processedEntries >= maxEntries {
                stopReason = .maxEntries
                return true
            }
            if elapsedSeconds() >= maxSeconds {
                stopReason = .maxSeconds
                return true
            }
            return false
        }

        func recordChanged(_ path: String) {
            changedCount += 1
            if changedPaths.count < maxStoredPaths {
                changedPaths.append(path)
            } else {
                pathsTruncated = true
            }
        }

        func recordSkippedSymlink(_ path: String) {
            skippedSymlinkCount += 1
            if skippedSymlinks.count < maxStoredPaths {
                skippedSymlinks.append(path)
            } else {
                pathsTruncated = true
            }
        }

        func recordSkippedHardlink(_ path: String) {
            skippedHardlinkCount += 1
            if skippedHardlinks.count < maxStoredPaths {
                skippedHardlinks.append(path)
            } else {
                pathsTruncated = true
            }
        }

        func recordSkippedNonRegular(_ path: String) {
            skippedNonRegularCount += 1
            if skippedNonRegular.count < maxStoredPaths {
                skippedNonRegular.append(path)
            } else {
                pathsTruncated = true
            }
        }

        func recordFailure(_ failure: KeyKeyPermissionStepError) {
            failureCount += 1
            if failures.count < maxStoredFailures {
                failures.append(failure)
            } else {
                pathsTruncated = true
            }
        }

        func recordResidualACL(_ path: String) {
            residualACLCount += 1
            if residualACLPaths.count < maxStoredPaths {
                residualACLPaths.append(path)
            } else {
                pathsTruncated = true
            }
        }

        func build() -> KeyKeyUserDataMigrationReport {
            return KeyKeyUserDataMigrationReport(
                root: root,
                changedPaths: changedPaths,
                changedCount: changedCount,
                skippedSymlinks: skippedSymlinks,
                skippedSymlinkCount: skippedSymlinkCount,
                skippedHardlinks: skippedHardlinks,
                skippedHardlinkCount: skippedHardlinkCount,
                skippedNonRegular: skippedNonRegular,
                skippedNonRegularCount: skippedNonRegularCount,
                failures: failures,
                failureCount: failureCount,
                residualACLPaths: residualACLPaths,
                residualACLCount: residualACLCount,
                incomplete: stopReason != .none,
                stopReason: stopReason,
                processedEntries: processedEntries,
                durationSeconds: elapsedSeconds(),
                pathsTruncated: pathsTruncated
            )
        }
    }
}
