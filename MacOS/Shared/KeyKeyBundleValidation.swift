import Darwin
import Foundation
import Security

// MARK: - Expected signing class

/// Signing class expectation supplied by a deployment caller or CLI.
public enum KeyKeyExpectedSigningClass: Equatable, CustomStringConvertible {
    /// Accept only a valid signed bundle: ad-hoc or Developer ID (never unsigned/invalid).
    case any
    /// Accept an ad-hoc signed or plain unsigned local build; never claim signed/notarized.
    case adHocOrUnsigned
    /// Accept only a valid non-ad-hoc Developer ID signature (fail closed otherwise).
    case developerID

    /// Alias used by some callers/tests.
    public static var adhoc: KeyKeyExpectedSigningClass { .adHocOrUnsigned }

    /// Parses the CLI/env spelling (`adhoc`, `developer-id`, `any`) with tolerant aliases.
    public init?(cliValue raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed.lowercased() {
        case "adhoc", "ad-hoc", "ad_hoc", "adhocorunsigned", "unsigned":
            self = .adHocOrUnsigned
        case "developer-id", "developerid", "developer_id", "signed":
            self = .developerID
        case "any":
            self = .any
        default:
            return nil
        }
    }

    /// Canonical value written into `expected-signing-class.txt` / CLI help.
    public var markerValue: String {
        switch self {
        case .any: return "any"
        case .adHocOrUnsigned: return "adhoc"
        case .developerID: return "developer-id"
        }
    }

    public var description: String { markerValue }
}

// MARK: - Actual signing class

/// Actual signing class of a staged bundle, derived from the system Security framework.
public enum KeyKeyBundleSigningClass: Equatable, CustomStringConvertible {
    case unsigned
    case adHoc(identifier: String?)
    case developerID(identifier: String?, teamID: String?)
    case invalid(reason: String)

    /// Literal "must be used without signer" flag from Security/CSCommon.h
    /// (`kSecCodeSignatureAdhoc`, which is not directly imported into Swift).
    private static let adHocSignatureFlag: UInt32 = SecCodeSignatureFlags(rawValue: 0x0002).rawValue

    /// Production classifier backed by `SecStaticCodeCreateWithPath`,
    /// `SecCodeCopySigningInformation`, and `SecStaticCodeCheckValidity`.
    /// Never logs or returns certificate material; only safe identifiers/team/status.
    public static func classify(at path: String) -> KeyKeyBundleSigningClass {
        let url = URL(fileURLWithPath: path) as CFURL
        var staticCode: SecStaticCode?
        let createStatus = SecStaticCodeCreateWithPath(url, SecCSFlags(rawValue: 0), &staticCode)
        guard createStatus == errSecSuccess, let code = staticCode else {
            return .invalid(reason: "unable to create static code reference (OSStatus \(createStatus))")
        }

        var infoCF: CFDictionary?
        let infoFlags = SecCSFlags(rawValue: kSecCSSigningInformation)
        let infoStatus = SecCodeCopySigningInformation(code, infoFlags, &infoCF)
        if infoStatus == errSecCSUnsigned {
            return .unsigned
        }
        guard infoStatus == errSecSuccess, let info = infoCF as? [String: Any] else {
            return .invalid(reason: "unable to read signing information (OSStatus \(infoStatus))")
        }

        let flagsNumber = info[kSecCodeInfoFlags as String] as? NSNumber
        let identifier = info[kSecCodeInfoIdentifier as String] as? String
        let teamID = info[kSecCodeInfoTeamIdentifier as String] as? String
        let certificates = info[kSecCodeInfoCertificates as String] as? NSArray
        let certificateCount = certificates?.count ?? 0

        // A plain unsigned directory has no flags/identifier/certificate entries.
        let hasSignatureInfo = flagsNumber != nil || identifier != nil || certificateCount > 0
        if !hasSignatureInfo {
            return .unsigned
        }

        let flags = flagsNumber?.uint32Value ?? 0
        let isAdHoc = (flags & adHocSignatureFlag) != 0
        let validityFlags = SecCSFlags(
            rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate
        )
        let validityStatus = SecStaticCodeCheckValidity(code, validityFlags, nil)

        if isAdHoc {
            guard validityStatus == errSecSuccess else {
                return .invalid(reason: "ad-hoc signature failed validation (OSStatus \(validityStatus))")
            }
            return .adHoc(identifier: identifier)
        }

        guard validityStatus == errSecSuccess else {
            return .invalid(reason: "code signature failed validation (OSStatus \(validityStatus))")
        }
        guard certificateCount > 0 else {
            return .invalid(reason: "signed code has no signing certificates")
        }
        guard let team = teamID, !team.isEmpty else {
            return .invalid(reason: "non-ad-hoc signature lacks a Developer ID team identifier")
        }
        // A certificate-backed signature with a team identifier is not sufficient: an
        // Apple Development certificate also qualifies. Require the Developer ID
        // Application certificate chain before reporting `.developerID`.
        let developerIDRequirementString =
            "anchor apple generic " +
            "and certificate 1[field.1.2.840.113635.100.6.2.6] exists " +
            "and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
        var developerIDRequirement: SecRequirement?
        let requirementStatus = SecRequirementCreateWithString(
            developerIDRequirementString as CFString,
            SecCSFlags(rawValue: 0),
            &developerIDRequirement
        )
        guard requirementStatus == errSecSuccess, let requirement = developerIDRequirement else {
            return .invalid(reason: "unable to build Developer ID requirement (OSStatus \(requirementStatus))")
        }
        let developerIDStatus = SecStaticCodeCheckValidity(code, validityFlags, requirement)
        guard developerIDStatus == errSecSuccess else {
            return .invalid(reason: "signature does not satisfy Developer ID Application certificate requirement (OSStatus \(developerIDStatus))")
        }
        return .developerID(identifier: identifier, teamID: team)
    }

    /// True only for ad-hoc or plain unsigned builds; never for Developer ID/invalid.
    public var isAdHocOrUnsigned: Bool {
        switch self {
        case .unsigned, .adHoc:
            return true
        case .developerID, .invalid:
            return false
        }
    }

    /// Safe, non-secret diagnostic label.
    public var description: String {
        switch self {
        case .unsigned:
            return "unsigned"
        case .adHoc(let identifier):
            if let identifier = identifier, !identifier.isEmpty {
                return "ad-hoc (\(identifier))"
            }
            return "ad-hoc"
        case .developerID(let identifier, let teamID):
            var parts: [String] = []
            if let identifier = identifier, !identifier.isEmpty { parts.append(identifier) }
            if let teamID = teamID, !teamID.isEmpty { parts.append("team \(teamID)") }
            return parts.isEmpty ? "developer-id" : "developer-id (\(parts.joined(separator: ", ")))"
        case .invalid(let reason):
            return "invalid (\(reason))"
        }
    }
}

// MARK: - Validation errors / result

public enum KeyKeyBundleValidationError: Error, Equatable, LocalizedError, CustomStringConvertible {
    case missing
    case notDirectory
    case symlinkRejected
    case unsafeEntry(path: String)
    case missingExecutable(path: String)
    case notExecutable(path: String)
    case missingInfoPlist
    case invalidInfoPlist(reason: String)
    case identityMismatch(expected: String, actual: String)
    case versionMismatch(expected: String, actual: String)
    case signatureClassMismatch(expected: KeyKeyExpectedSigningClass, actual: KeyKeyBundleSigningClass)
    case tooLarge(reason: String)
    case unreadable(path: String, errno: Int32)
    case targetInvalid(reason: String)

    public var errorDescription: String? { description }

    public var description: String {
        switch self {
        case .missing:
            return "Staged bundle does not exist."
        case .notDirectory:
            return "Staged bundle path is not a directory."
        case .symlinkRejected:
            return "Bundle contains or is a symbolic link; real files/directories are required."
        case .unsafeEntry(let path):
            return "Bundle contains an unsafe entry: \(path)"
        case .missingExecutable(let path):
            return "Bundle is missing required executable: \(path)"
        case .notExecutable(let path):
            return "Bundle executable is not a regular owner-executable file: \(path)"
        case .missingInfoPlist:
            return "Bundle is missing Contents/Info.plist."
        case .invalidInfoPlist(let reason):
            return "Bundle Info.plist is invalid: \(reason)"
        case .identityMismatch(let expected, let actual):
            return "Bundle identity mismatch: expected \(expected), found \(actual)"
        case .versionMismatch(let expected, let actual):
            return "Bundle version mismatch: expected \(expected), found \(actual)"
        case .signatureClassMismatch(let expected, let actual):
            return "Bundle signing class mismatch: expected \(expected.markerValue), found \(actual)"
        case .tooLarge(let reason):
            return "Bundle exceeds safety limits: \(reason)"
        case .unreadable(let path, let err):
            return "Unable to read \(path) (errno \(err))."
        case .targetInvalid(let reason):
            return "Deployment target is invalid: \(reason)"
        }
    }
}

/// Result for a staged bundle that passed all validation checks.
public struct KeyKeyValidatedBundle: Equatable {
    public let path: String
    public let bundleIdentifier: String
    public let version: String
    public let signingClass: KeyKeyBundleSigningClass
    public let executablePath: String

    public init(
        path: String,
        bundleIdentifier: String,
        version: String,
        signingClass: KeyKeyBundleSigningClass,
        executablePath: String
    ) {
        self.path = path
        self.bundleIdentifier = bundleIdentifier
        self.version = version
        self.signingClass = signingClass
        self.executablePath = executablePath
    }
}

/// Bounded walk limits (injectable so tests can exercise caps without huge fixtures).
public struct KeyKeyBundleWalkLimits: Equatable {
    public let maxEntries: Int
    public let maxDepth: Int
    public let maxTotalBytes: Int64

    public init(
        maxEntries: Int = 50_000,
        maxDepth: Int = 64,
        maxTotalBytes: Int64 = 8 * 1024 * 1024 * 1024
    ) {
        self.maxEntries = maxEntries
        self.maxDepth = maxDepth
        self.maxTotalBytes = maxTotalBytes
    }

    public static let `default` = KeyKeyBundleWalkLimits()
}

// MARK: - Validator

public enum KeyKeyBundleValidator {
    public static let defaultBundleIdentifier = "com.keithli.inputmethod.KeyKey"
    public static let defaultExecutableName = "KeyKey"
    public static let defaultPreferencesBundleIdentifier = "com.keithli.inputmethod.KeyKey.Preferences"
    public static let defaultPreferencesExecutableName = "KeyKeyPreferences"
    public static let defaultPreferencesRelativeAppPath = "Contents/SharedSupport/KeyKeyPreferences.app"
    public static let defaultPreferencesRelativeExecutablePath =
        "Contents/SharedSupport/KeyKeyPreferences.app/Contents/MacOS/KeyKeyPreferences"

    public typealias SigningClassifier = (String) -> KeyKeyBundleSigningClass

    private static let executableRelativePath = "Contents/MacOS/KeyKey"
    private static let infoPlistRelativePath = "Contents/Info.plist"
    private static let versionPattern = "^[0-9]+\\.[0-9]+\\.[0-9]+([.-][A-Za-z0-9.-]+)?$"

    /// Validates a staged `.app` bundle completely before any target mutation.
    ///
    /// Checks run in this order:
    /// 1. `lstat` staged path: exists, real directory, not symlink.
    /// 2. Bounded no-follow walk: rejects symlinks, sockets/FIFOs/devices, excess size/depth.
    /// 3. Required structure: executable regular+owner-executable, valid `Info.plist`
    ///    identity/executable/version, and nested `KeyKeyPreferences.app` (when required or present).
    /// 4. Signing class classification (`Security`) and expected-class match.
    public static func validateStagedBundle(
        at stagedPath: String,
        expectedSigningClass: KeyKeyExpectedSigningClass = .adHocOrUnsigned,
        expectedBundleIdentifier: String = KeyKeyBundleValidator.defaultBundleIdentifier,
        expectedExecutable: String = KeyKeyBundleValidator.defaultExecutableName,
        expectedVersion: String? = nil,
        requirePreferencesBundle: Bool = true,
        signingClassifier: @escaping SigningClassifier = KeyKeyBundleSigningClass.classify(at:)
    ) -> Result<KeyKeyValidatedBundle, KeyKeyBundleValidationError> {
        return validateStagedBundle(
            at: stagedPath,
            expectedSigningClass: expectedSigningClass,
            expectedBundleIdentifier: expectedBundleIdentifier,
            expectedExecutable: expectedExecutable,
            expectedVersion: expectedVersion,
            requirePreferencesBundle: requirePreferencesBundle,
            limits: .default,
            signingClassifier: signingClassifier
        )
    }

    /// Internal/public overload with injectable walk limits for deterministic cap tests.
    public static func validateStagedBundle(
        at stagedPath: String,
        expectedSigningClass: KeyKeyExpectedSigningClass,
        expectedBundleIdentifier: String,
        expectedExecutable: String,
        expectedVersion: String?,
        requirePreferencesBundle: Bool,
        limits: KeyKeyBundleWalkLimits,
        signingClassifier: @escaping SigningClassifier
    ) -> Result<KeyKeyValidatedBundle, KeyKeyBundleValidationError> {
        if stagedPath.isEmpty {
            return .failure(.missing)
        }
        if hasTraversalComponent(stagedPath) {
            return .failure(.unsafeEntry(path: stagedPath))
        }

        var rootStat = stat()
        if Darwin.lstat(stagedPath, &rootStat) != 0 {
            let err = errno
            if err == ENOENT { return .failure(.missing) }
            if err == ENOTDIR { return .failure(.notDirectory) }
            return .failure(.unreadable(path: stagedPath, errno: err))
        }
        let rootKind = rootStat.st_mode & S_IFMT
        if rootKind == S_IFLNK {
            return .failure(.symlinkRejected)
        }
        if rootKind != S_IFDIR {
            return .failure(.notDirectory)
        }

        if let walkError = boundedWalk(rootPath: stagedPath, limits: limits) {
            return .failure(walkError)
        }

        let structure: Result<(bundleID: String, version: String), KeyKeyBundleValidationError>
        structure = validateMainBundleStructure(
            at: stagedPath,
            expectedBundleIdentifier: expectedBundleIdentifier,
            expectedExecutable: expectedExecutable,
            expectedVersion: expectedVersion
        )
        let bundleID: String
        let version: String
        switch structure {
        case .success(let parsed):
            bundleID = parsed.bundleID
            version = parsed.version
        case .failure(let error):
            return .failure(error)
        }

        let prefsAppPath = stagedPath + "/" + defaultPreferencesRelativeAppPath
        var prefsStat = stat()
        let prefsLstatStatus = Darwin.lstat(prefsAppPath, &prefsStat)
        if prefsLstatStatus == 0 {
            if let prefsError = validatePreferencesBundle(
                at: prefsAppPath,
                expectedVersion: version
            ) {
                return .failure(prefsError)
            }
        } else {
            let err = errno
            if err == ENOENT {
                if requirePreferencesBundle {
                    return .failure(.missingExecutable(path: defaultPreferencesRelativeExecutablePath))
                }
            } else if err == ENOTDIR {
                if requirePreferencesBundle {
                    return .failure(.notDirectory)
                }
            } else {
                return .failure(.unreadable(path: defaultPreferencesRelativeAppPath, errno: err))
            }
        }

        let signingClass = signingClassifier(stagedPath)
        if let mismatch = expectedClassMismatch(expected: expectedSigningClass, actual: signingClass) {
            return .failure(mismatch)
        }

        return .success(
            KeyKeyValidatedBundle(
                path: stagedPath,
                bundleIdentifier: bundleID,
                version: version,
                signingClass: signingClass,
                executablePath: stagedPath + "/" + executableRelativePath
            )
        )
    }

    /// Validates that a deployment target path is safe before any parent creation or mutation:
    /// absolute, no `..`, existing components real directories (no symlink parents), and an
    /// existing target must be a real directory bundle (not symlink/file/device).
    public static func validateDeploymentTarget(
        targetPath: String,
        stagedPath: String? = nil
    ) -> Result<Void, KeyKeyBundleValidationError> {
        if targetPath.isEmpty || !targetPath.hasPrefix("/") {
            return .failure(.targetInvalid(reason: "target path must be absolute"))
        }
        let components = targetPath.split(separator: "/", omittingEmptySubsequences: true)
        if components.isEmpty {
            return .failure(.targetInvalid(reason: "target path must name a bundle below root"))
        }
        if components.contains(where: { $0 == "." || $0 == ".." }) {
            return .failure(.targetInvalid(reason: "target path must not contain relative components"))
        }

        if let stagedPath = stagedPath {
            let stdStaged = URL(fileURLWithPath: stagedPath).standardizedFileURL.path
            let stdTarget = URL(fileURLWithPath: targetPath).standardizedFileURL.path
            if stdStaged == stdTarget {
                return .failure(.targetInvalid(reason: "staged and target paths are identical"))
            }
            if stdTarget.hasPrefix(stdStaged + "/") {
                return .failure(.targetInvalid(reason: "target path is inside the staged bundle"))
            }
            if stdStaged.hasPrefix(stdTarget + "/") {
                return .failure(.targetInvalid(reason: "staged bundle is inside the target path"))
            }
        }

        var current = ""
        for (index, component) in components.enumerated() {
            current += "/" + component
            let isTarget = index == components.count - 1
            var st = stat()
            if Darwin.lstat(current, &st) != 0 {
                let err = errno
                if err == ENOENT {
                    // Remaining components do not exist yet; deployer will create the parent
                    // only after validation succeeds.
                    break
                }
                return .failure(.targetInvalid(reason: "unable to inspect target path component (errno \(err))"))
            }
            let kind = st.st_mode & S_IFMT
            if kind == S_IFLNK {
                // macOS ships top-level aliases (/var, /tmp, /etc -> /private/...) that
                // are trusted system roots. Any other symlinked component is rejected.
                if index == 0, !isTarget, isTrustedSystemRootAlias(component: String(component), path: current) {
                    continue
                }
                if isTarget {
                    return .failure(.targetInvalid(reason: "target is a symbolic link"))
                }
                return .failure(.targetInvalid(reason: "target parent contains a symbolic link"))
            }
            if isTarget {
                if kind != S_IFDIR {
                    return .failure(.targetInvalid(reason: "target exists and is not a directory bundle"))
                }
            } else if kind != S_IFDIR {
                return .failure(.targetInvalid(reason: "target parent is not a directory"))
            }
        }

        if let stagedPath = stagedPath {
            var targetStat = stat()
            var stagedStat = stat()
            if Darwin.lstat(targetPath, &targetStat) == 0,
               Darwin.lstat(stagedPath, &stagedStat) == 0,
               targetStat.st_dev == stagedStat.st_dev,
               targetStat.st_ino == stagedStat.st_ino {
                return .failure(.targetInvalid(reason: "staged and target resolve to the same bundle"))
            }
        }
        return .success(())
    }

    /// Post-deploy structural verification of the deployed bundle (executable + Info.plist identity).
    public static func verifyDeployedBundle(
        at deployedPath: String,
        expected: KeyKeyValidatedBundle
    ) -> KeyKeyBundleValidationError? {
        var rootStat = stat()
        if Darwin.lstat(deployedPath, &rootStat) != 0 {
            return .missing
        }
        if (rootStat.st_mode & S_IFMT) == S_IFLNK {
            return .symlinkRejected
        }
        if (rootStat.st_mode & S_IFMT) != S_IFDIR {
            return .notDirectory
        }
        let structure = validateMainBundleStructure(
            at: deployedPath,
            expectedBundleIdentifier: expected.bundleIdentifier,
            expectedExecutable: defaultExecutableName,
            expectedVersion: expected.version
        )
        switch structure {
        case .success:
            return nil
        case .failure(let error):
            return error
        }
    }

    // MARK: Structure checks

    private static func validateMainBundleStructure(
        at bundlePath: String,
        expectedBundleIdentifier: String,
        expectedExecutable: String,
        expectedVersion: String?
    ) -> Result<(bundleID: String, version: String), KeyKeyBundleValidationError> {
        let infoResult = validateInfoPlist(
            at: bundlePath + "/" + infoPlistRelativePath,
            relativePath: infoPlistRelativePath,
            expectedBundleIdentifier: expectedBundleIdentifier,
            expectedExecutable: expectedExecutable,
            expectedVersion: expectedVersion
        )
        let bundleID: String
        let version: String
        switch infoResult {
        case .success(let parsed):
            bundleID = parsed.bundleID
            version = parsed.version
        case .failure(let error):
            return .failure(error)
        }

        let execRelative = "Contents/MacOS/\(expectedExecutable)"
        if let execError = validateExecutable(
            at: bundlePath + "/" + execRelative,
            relativePath: execRelative
        ) {
            return .failure(execError)
        }
        return .success((bundleID, version))
    }

    private static func validatePreferencesBundle(
        at prefsAppPath: String,
        expectedVersion: String
    ) -> KeyKeyBundleValidationError? {
        var st = stat()
        if Darwin.lstat(prefsAppPath, &st) != 0 {
            return .unreadable(path: defaultPreferencesRelativeAppPath, errno: errno)
        }
        let kind = st.st_mode & S_IFMT
        if kind == S_IFLNK { return .symlinkRejected }
        if kind != S_IFDIR { return .notDirectory }

        let prefsPlistRelative = defaultPreferencesRelativeAppPath + "/Contents/Info.plist"
        let plistResult = validateInfoPlist(
            at: prefsAppPath + "/Contents/Info.plist",
            relativePath: prefsPlistRelative,
            expectedBundleIdentifier: defaultPreferencesBundleIdentifier,
            expectedExecutable: defaultPreferencesExecutableName,
            expectedVersion: expectedVersion
        )
        if case .failure(let error) = plistResult {
            return error
        }

        return validateExecutable(
            at: prefsAppPath + "/Contents/MacOS/KeyKeyPreferences",
            relativePath: defaultPreferencesRelativeExecutablePath
        )
    }

    private static func validateInfoPlist(
        at infoPath: String,
        relativePath: String,
        expectedBundleIdentifier: String,
        expectedExecutable: String,
        expectedVersion: String?
    ) -> Result<(bundleID: String, version: String), KeyKeyBundleValidationError> {
        var st = stat()
        if Darwin.lstat(infoPath, &st) != 0 {
            let err = errno
            if err == ENOENT { return .failure(.missingInfoPlist) }
            return .failure(.unreadable(path: relativePath, errno: err))
        }
        let kind = st.st_mode & S_IFMT
        if kind == S_IFLNK { return .failure(.symlinkRejected) }
        if kind != S_IFREG { return .failure(.missingInfoPlist) }

        let data: Data
        do {
            data = try Data(contentsOf: URL(fileURLWithPath: infoPath), options: [.mappedIfSafe])
        } catch {
            return .failure(.invalidInfoPlist(reason: "Info.plist is unreadable"))
        }
        let parsedAny: Any
        do {
            parsedAny = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        } catch {
            return .failure(.invalidInfoPlist(reason: "Info.plist is not a valid property list"))
        }
        guard let dict = parsedAny as? [String: Any] else {
            return .failure(.invalidInfoPlist(reason: "Info.plist root is not a dictionary"))
        }

        guard let bundleID = dict["CFBundleIdentifier"] as? String, !bundleID.isEmpty else {
            return .failure(.identityMismatch(expected: expectedBundleIdentifier, actual: "<missing>"))
        }
        if bundleID != expectedBundleIdentifier {
            return .failure(.identityMismatch(expected: expectedBundleIdentifier, actual: bundleID))
        }

        guard let bundleExecutable = dict["CFBundleExecutable"] as? String,
              !bundleExecutable.isEmpty else {
            return .failure(.identityMismatch(expected: expectedExecutable, actual: "<missing>"))
        }
        if bundleExecutable != expectedExecutable {
            return .failure(.identityMismatch(expected: expectedExecutable, actual: bundleExecutable))
        }

        guard let version = dict["CFBundleShortVersionString"] as? String, !version.isEmpty else {
            return .failure(.invalidInfoPlist(reason: "CFBundleShortVersionString is missing"))
        }
        guard isValidVersion(version) else {
            return .failure(.invalidInfoPlist(reason: "CFBundleShortVersionString is not semantic version-like"))
        }
        if let expectedVersion = expectedVersion, version != expectedVersion {
            return .failure(.versionMismatch(expected: expectedVersion, actual: version))
        }
        return .success((bundleID, version))
    }

    private static func validateExecutable(
        at execPath: String,
        relativePath: String
    ) -> KeyKeyBundleValidationError? {
        var st = stat()
        if Darwin.lstat(execPath, &st) != 0 {
            let err = errno
            if err == ENOENT || err == ENOTDIR {
                return .missingExecutable(path: relativePath)
            }
            return .unreadable(path: relativePath, errno: err)
        }
        let kind = st.st_mode & S_IFMT
        if kind == S_IFLNK { return .symlinkRejected }
        if kind != S_IFREG { return .notExecutable(path: relativePath) }
        if (st.st_mode & S_IXUSR) == 0 {
            return .notExecutable(path: relativePath)
        }
        return nil
    }

    private static func isValidVersion(_ version: String) -> Bool {
        if version.contains("\n") || version.contains("\r") { return false }
        return version.range(of: versionPattern, options: .regularExpression) != nil
    }

    private static func hasTraversalComponent(_ path: String) -> Bool {
        return path.split(separator: "/", omittingEmptySubsequences: false).contains("..")
    }

    private static func isTrustedSystemRootAlias(component: String, path: String) -> Bool {
        guard component == "var" || component == "tmp" || component == "etc" else { return false }
        guard let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: path),
              destination == "private/\(component)" || destination == "/private/\(component)" else {
            return false
        }
        var targetStat = stat()
        guard Darwin.lstat("/private/\(component)", &targetStat) == 0 else { return false }
        return (targetStat.st_mode & S_IFMT) == S_IFDIR
    }

    private static func expectedClassMismatch(
        expected: KeyKeyExpectedSigningClass,
        actual: KeyKeyBundleSigningClass
    ) -> KeyKeyBundleValidationError? {
        let accepted: Bool
        switch (expected, actual) {
        case (.any, .adHoc), (.any, .developerID):
            accepted = true
        case (.adHocOrUnsigned, .adHoc), (.adHocOrUnsigned, .unsigned):
            accepted = true
        case (.developerID, .developerID):
            accepted = true
        default:
            accepted = false
        }
        return accepted ? nil : .signatureClassMismatch(expected: expected, actual: actual)
    }

    // MARK: Bounded no-follow walk

    private static func boundedWalk(
        rootPath: String,
        limits: KeyKeyBundleWalkLimits
    ) -> KeyKeyBundleValidationError? {
        var entryCount = 0
        var totalBytes: Int64 = 0
        let rootName = rootPath
        var stack: [(path: String, depth: Int)] = [(rootName, 0)]

        while let frame = stack.popLast() {
            if frame.depth > limits.maxDepth {
                return .tooLarge(reason: "directory depth exceeds \(limits.maxDepth)")
            }
            guard let dir = opendir(frame.path) else {
                return .unreadable(path: frame.path, errno: errno)
            }
            defer { closedir(dir) }

            while true {
                errno = 0
                guard let entry = readdir(dir) else {
                    if errno != 0 {
                        return .unreadable(path: frame.path, errno: errno)
                    }
                    break
                }
                let name = directoryEntryName(entry)
                if name.isEmpty || name == "." || name == ".." { continue }

                entryCount += 1
                if entryCount > limits.maxEntries {
                    return .tooLarge(reason: "bundle contains more than \(limits.maxEntries) entries")
                }
                let childPath = frame.path + "/" + name
                var childStat = stat()
                if Darwin.lstat(childPath, &childStat) != 0 {
                    return .unreadable(path: childPath, errno: errno)
                }
                let kind = childStat.st_mode & S_IFMT
                if kind == S_IFLNK {
                    return .symlinkRejected
                } else if kind == S_IFDIR {
                    let childDepth = frame.depth + 1
                    if childDepth > limits.maxDepth {
                        return .tooLarge(reason: "directory depth exceeds \(limits.maxDepth)")
                    }
                    stack.append((childPath, childDepth))
                } else if kind == S_IFREG {
                    totalBytes += Int64(childStat.st_size)
                    if limits.maxTotalBytes > 0 && totalBytes > limits.maxTotalBytes {
                        return .tooLarge(reason: "bundle size exceeds \(limits.maxTotalBytes) bytes")
                    }
                } else {
                    return .unsafeEntry(path: childPath)
                }
            }
        }
        return nil
    }

    private static func directoryEntryName(_ entry: UnsafeMutablePointer<dirent>) -> String {
        return withUnsafePointer(to: entry.pointee.d_name) { tuplePointer in
            tuplePointer.withMemoryRebound(to: CChar.self, capacity: Int(MAXNAMLEN) + 1) { chars in
                String(cString: chars)
            }
        }
    }
}
