import Darwin
import Foundation

// MARK: - Standalone Milestone-2 Installer Placement & Signing-Class Test Suite
//
// Covers CL-23 (`P-PLACE-01..03`) and CL-24 (`P-SIGN-01`) for the Swift validator,
// `KeyKeyBundleDeployer`, CLI `--deploy-bundle`/`--expect-signing`, build-script
// `--install-user` staging, and expected-signing-class marker honesty.
// Every fixture lives under `KeyKeyTestIsolation.runRoot()` (or an explicitly
// injected app bundle path for real-classifier/CLI checks); no test touches the
// real `/Library`, `~/Library/Input Methods`, or real installed bundles.

private var gPassed = 0
private var gFailed = 0

private func expect(_ condition: Bool, _ message: String) {
    if condition {
        gPassed += 1
        print("[PASS] \(message)")
    } else {
        gFailed += 1
        print("[FAIL] \(message)")
    }
}

private func note(_ message: String) {
    print("[NOTE] \(message)")
}

private let fm = FileManager.default

// MARK: - Fixture Helpers

private func exists(_ path: String) -> Bool {
    var st = stat()
    return Darwin.lstat(path, &st) == 0
}

private func modeOf(_ path: String) -> mode_t? {
    var st = stat()
    guard Darwin.lstat(path, &st) == 0 else { return nil }
    return st.st_mode & 0o7777
}

private func kindOf(_ path: String) -> mode_t? {
    var st = stat()
    guard Darwin.lstat(path, &st) == 0 else { return nil }
    return st.st_mode & S_IFMT
}

private func isExecutableFile(_ path: String) -> Bool {
    guard let kind = kindOf(path), kind == S_IFREG, let mode = modeOf(path) else { return false }
    return (mode & S_IXUSR) != 0
}

private func writeFile(_ path: String, _ text: String, mode: mode_t = 0o644) -> Bool {
    let parent = (path as NSString).deletingLastPathComponent
    if !parent.isEmpty {
        try? fm.createDirectory(atPath: parent, withIntermediateDirectories: true)
    }
    do {
        try Data(text.utf8).write(to: URL(fileURLWithPath: path))
        _ = Darwin.chmod(path, mode)
        return true
    } catch {
        return false
    }
}

private func readText(_ path: String) -> String? {
    return try? String(contentsOfFile: path, encoding: .utf8)
}

private func mkdir(_ path: String, mode: mode_t = 0o755) -> Bool {
    do {
        try fm.createDirectory(atPath: path, withIntermediateDirectories: true)
        _ = Darwin.chmod(path, mode)
        return true
    } catch {
        return false
    }
}

private func makeTestDir(_ prefix: String) -> String {
    let dir = KeyKeyTestIsolation.makeDirectory(prefix: prefix)
    let runRoot = URL(fileURLWithPath: KeyKeyTestIsolation.runRoot()).standardizedFileURL.path
    let std = URL(fileURLWithPath: dir).standardizedFileURL.path
    expect(std.hasPrefix(runRoot + "/"), "P-ISO: \(prefix) fixture lives inside KEYKEY_TEST_ROOT")
    return dir
}

private func makeBundle(
    at bundlePath: String,
    version: String = "1.1.4",
    bundleIdentifier: String = "com.keithli.inputmethod.KeyKey",
    plistExecutable: String = "KeyKey",
    includeInfo: Bool = true,
    includeExecutable: Bool = true,
    executableMode: mode_t = 0o755,
    includePrefs: Bool = true,
    prefsExecutableMode: mode_t = 0o755,
    poisonMarkerPath: String? = nil
) -> Bool {
    let contents = bundlePath + "/Contents"
    let macos = contents + "/MacOS"
    guard mkdir(macos) else { return false }

    if includeInfo {
        let dict: [String: Any] = [
            "CFBundleIdentifier": bundleIdentifier,
            "CFBundleExecutable": plistExecutable,
            "CFBundleShortVersionString": version
        ]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0) else {
            return false
        }
        do {
            try data.write(to: URL(fileURLWithPath: contents + "/Info.plist"))
        } catch {
            return false
        }
    }

    if includeExecutable {
        let poisonLine = poisonMarkerPath.map { "touch '\($0)'\n" } ?? ""
        guard writeFile(macos + "/KeyKey", "#!/bin/sh\n\(poisonLine)exit 99\n", mode: executableMode) else {
            return false
        }
    }

    if includePrefs {
        let prefsApp = contents + "/SharedSupport/KeyKeyPreferences.app"
        let prefsMacos = prefsApp + "/Contents/MacOS"
        guard mkdir(prefsMacos) else { return false }
        let prefsPlist: [String: Any] = [
            "CFBundleIdentifier": "com.keithli.inputmethod.KeyKey.Preferences",
            "CFBundleExecutable": "KeyKeyPreferences",
            "CFBundleShortVersionString": version
        ]
        guard let plistData = try? PropertyListSerialization.data(fromPropertyList: prefsPlist, format: .xml, options: 0) else {
            return false
        }
        do {
            try plistData.write(to: URL(fileURLWithPath: prefsApp + "/Contents/Info.plist"))
        } catch {
            return false
        }
        guard writeFile(prefsMacos + "/KeyKeyPreferences", "#!/bin/sh\nexit 99\n", mode: prefsExecutableMode) else {
            return false
        }
    }

    return writeFile(contents + "/Resources/marker.txt", version, mode: 0o644)
}

private func signAdHocBundle(_ bundlePath: String) -> Bool {
    let prefs = bundlePath + "/Contents/SharedSupport/KeyKeyPreferences.app"
    if exists(prefs) {
        if runProcess("/usr/bin/codesign", ["--force", "--sign", "-", prefs]).status != 0 {
            return false
        }
    }
    return runProcess("/usr/bin/codesign", ["--force", "--sign", "-", bundlePath]).status == 0
}

private func runProcess(
    _ executable: String,
    _ arguments: [String],
    environment: [String: String]? = nil
) -> (status: Int32, output: String) {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: executable)
    proc.arguments = arguments
    if let environment = environment {
        proc.environment = environment
    }
    let pipe = Pipe()
    proc.standardOutput = pipe
    proc.standardError = pipe
    do {
        try proc.run()
        proc.waitUntilExit()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return (proc.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    } catch {
        return (-1, "\(error)")
    }
}

private func treeSnapshot(_ root: String) -> [String] {
    var entries: [String] = []
    func record(_ path: String) {
        var st = stat()
        guard Darwin.lstat(path, &st) == 0 else { return }
        let rel = path == root ? "." : String(path.dropFirst(root.count))
        let kind = st.st_mode & S_IFMT
        let mode = st.st_mode & 0o7777
        if kind == S_IFREG {
            let data = (try? Data(contentsOf: URL(fileURLWithPath: path))) ?? Data()
            entries.append("\(rel)|reg|\(mode)|\(data.base64EncodedString())")
        } else if kind == S_IFDIR {
            entries.append("\(rel)|dir|\(mode)")
            if let names = try? fm.contentsOfDirectory(atPath: path) {
                for name in names.sorted() {
                    record(path + "/" + name)
                }
            }
        } else if kind == S_IFLNK {
            let dest = (try? fm.destinationOfSymbolicLink(atPath: path)) ?? ""
            entries.append("\(rel)|lnk|\(dest)")
        } else {
            entries.append("\(rel)|other|\(kind)")
        }
    }
    record(root)
    return entries
}

private func errCategory(_ error: KeyKeyBundleValidationError?) -> String {
    guard let error = error else { return "nil" }
    switch error {
    case .missing: return "missing"
    case .notDirectory: return "notDirectory"
    case .symlinkRejected: return "symlinkRejected"
    case .unsafeEntry: return "unsafeEntry"
    case .missingExecutable: return "missingExecutable"
    case .notExecutable: return "notExecutable"
    case .missingInfoPlist: return "missingInfoPlist"
    case .invalidInfoPlist: return "invalidInfoPlist"
    case .identityMismatch: return "identityMismatch"
    case .versionMismatch: return "versionMismatch"
    case .signatureClassMismatch: return "signatureClassMismatch"
    case .tooLarge: return "tooLarge"
    case .unreadable: return "unreadable"
    case .targetInvalid: return "targetInvalid"
    }
}

private func failureCategory<T>(_ result: Result<T, KeyKeyBundleValidationError>) -> String {
    if case .failure(let error) = result {
        return errCategory(error)
    }
    return "success"
}

private func makeSymlink(_ path: String, to destination: String) -> Bool {
    do {
        try fm.createSymbolicLink(atPath: path, withDestinationPath: destination)
        return true
    } catch {
        return false
    }
}

private func signingLabel(_ signingClass: KeyKeyBundleSigningClass?) -> String {
    guard let signingClass = signingClass else { return "nil" }
    switch signingClass {
    case .unsigned:
        return "unsigned"
    case .adHoc(let identifier):
        return "adHoc:\(identifier ?? "nil")"
    case .developerID(let identifier, let teamID):
        return "developerID:\(identifier ?? "nil"):\(teamID ?? "nil")"
    case .invalid(let reason):
        return "invalid:\(reason)"
    }
}

private func injectedClassifier(_ signingClass: KeyKeyBundleSigningClass) -> KeyKeyBundleValidator.SigningClassifier {
    return { _ in signingClass }
}

private func validateWithLimits(
    _ path: String,
    expectedSigningClass: KeyKeyExpectedSigningClass = .adHocOrUnsigned,
    limits: KeyKeyBundleWalkLimits,
    requirePreferencesBundle: Bool = true
) -> Result<KeyKeyValidatedBundle, KeyKeyBundleValidationError> {
    return KeyKeyBundleValidator.validateStagedBundle(
        at: path,
        expectedSigningClass: expectedSigningClass,
        expectedBundleIdentifier: KeyKeyBundleValidator.defaultBundleIdentifier,
        expectedExecutable: KeyKeyBundleValidator.defaultExecutableName,
        expectedVersion: nil,
        requirePreferencesBundle: requirePreferencesBundle,
        limits: limits,
        signingClassifier: KeyKeyBundleSigningClass.classify(at:)
    )
}

// MARK: - P-PLACE-01: KeyKeyBundleValidator fixtures

private func runPlace01() {
    let base = makeTestDir("P-PLACE-01")
    defer { KeyKeyTestIsolation.remove(base) }

    let valid = base + "/valid/KeyKey.app"
    expect(makeBundle(at: valid), "P-PLACE-01: created valid unsigned temp bundle fixture")

    let unsignedClass = KeyKeyBundleSigningClass.classify(at: valid)
    expect(signingLabel(unsignedClass) == "unsigned",
           "P-PLACE-01: production Security classifier classifies unsigned bundle as .unsigned (got \(signingLabel(unsignedClass)))")

    let unsignedResult = KeyKeyBundleValidator.validateStagedBundle(
        at: valid,
        expectedSigningClass: .adHocOrUnsigned
    )
    if case .success(let bundle) = unsignedResult {
        expect(bundle.bundleIdentifier == "com.keithli.inputmethod.KeyKey"
               && bundle.version == "1.1.4"
               && bundle.executablePath == valid + "/Contents/MacOS/KeyKey"
               && signingLabel(bundle.signingClass) == "unsigned",
               "P-PLACE-01: valid unsigned bundle passes adHocOrUnsigned validation with identity/version/executable")
    } else {
        expect(false, "P-PLACE-01: valid unsigned bundle failed adHocOrUnsigned validation (\(failureCategory(unsignedResult)))")
    }

    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: valid, expectedSigningClass: .any))
           == "signatureClassMismatch",
           "P-PLACE-01: .any expectation rejects unsigned bundle")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: valid, expectedSigningClass: .developerID))
           == "signatureClassMismatch",
           "P-PLACE-01: .developerID expectation rejects unsigned bundle")

    // Real ad-hoc signed bundle via /usr/bin/codesign (no credentials).
    let signed = base + "/signed/KeyKey.app"
    expect(makeBundle(at: signed), "P-PLACE-01: created valid bundle fixture for ad-hoc signing")
    if signAdHocBundle(signed) {
        expect(signingLabel(KeyKeyBundleSigningClass.classify(at: signed)) == "adHoc:com.keithli.inputmethod.KeyKey",
               "P-PLACE-01: production Security classifier reports ad-hoc signature on signed temp bundle")
        let signedResult = KeyKeyBundleValidator.validateStagedBundle(
            at: signed,
            expectedSigningClass: .any
        )
        if case .success(let bundle) = signedResult {
            expect(signingLabel(bundle.signingClass) == "adHoc:com.keithli.inputmethod.KeyKey",
                   "P-PLACE-01: ad-hoc signed bundle passes .any with .adHoc signing class")
        } else {
            expect(false, "P-PLACE-01: ad-hoc signed bundle failed .any validation (\(failureCategory(signedResult)))")
        }
        expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: signed, expectedSigningClass: .developerID))
               == "signatureClassMismatch",
               "P-PLACE-01: .developerID expectation rejects ad-hoc signed bundle")
        expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: signed, expectedSigningClass: .adHocOrUnsigned))
               == "success",
               "P-PLACE-01: .adHocOrUnsigned accepts ad-hoc signed bundle")
    } else {
        expect(false, "P-PLACE-01: /usr/bin/codesign ad-hoc signing of temp fixture failed")
    }

    // Expected signing class matrix with injected deterministic classifier (no real certs).
    let simulatedDeveloperID = KeyKeyBundleSigningClass.developerID(
        identifier: "com.keithli.inputmethod.KeyKey",
        teamID: "TEAMID1234"
    )
    let devSuccess = KeyKeyBundleValidator.validateStagedBundle(
        at: valid,
        expectedSigningClass: .developerID,
        signingClassifier: injectedClassifier(simulatedDeveloperID)
    )
    if case .success(let bundle) = devSuccess {
        expect(signingLabel(bundle.signingClass) == "developerID:com.keithli.inputmethod.KeyKey:TEAMID1234",
               "P-PLACE-01: injected developer-id classifier passes .developerID expectation")
    } else {
        expect(false, "P-PLACE-01: injected developer-id classifier failed .developerID expectation")
    }
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(
        at: valid,
        expectedSigningClass: .adHocOrUnsigned,
        signingClassifier: injectedClassifier(simulatedDeveloperID)
    )) == "signatureClassMismatch",
           "P-PLACE-01: .adHocOrUnsigned rejects developer-id signed bundle as mode mismatch")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(
        at: valid,
        expectedSigningClass: .developerID,
        signingClassifier: injectedClassifier(.adHoc(identifier: "com.keithli.inputmethod.KeyKey"))
    )) == "signatureClassMismatch",
           "P-PLACE-01: .developerID rejects injected ad-hoc class")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(
        at: valid,
        expectedSigningClass: .any,
        signingClassifier: injectedClassifier(.invalid(reason: "synthetic invalid signature"))
    )) == "signatureClassMismatch",
           "P-PLACE-01: .any rejects injected .invalid signature class")
    expect(signingLabel(KeyKeyBundleSigningClass.classify(at: base + "/does-not-exist"))
           .hasPrefix("invalid:"),
           "P-PLACE-01: production classifier safely returns .invalid for missing path")

    // Path / entry type rejection.
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: base + "/missing/KeyKey.app"))
           == "missing",
           "P-PLACE-01: missing staged path yields .missing")
    let regularFile = base + "/not-a-dir.app"
    _ = writeFile(regularFile, "plain file")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: regularFile))
           == "notDirectory",
           "P-PLACE-01: non-directory staged path yields .notDirectory")
    let symlinkPath = base + "/link.app"
    expect(makeSymlink(symlinkPath, to: valid),
           "P-PLACE-01: created staged-path symlink fixture")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: symlinkPath))
           == "symlinkRejected",
           "P-PLACE-01: symlinked staged path yields .symlinkRejected")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: base + "/valid/../valid/KeyKey.app"))
           == "unsafeEntry",
           "P-PLACE-01: staged path with '..' traversal component is rejected safely")

    let symlinkInside = base + "/symlink-inside/KeyKey.app"
    expect(makeBundle(at: symlinkInside), "P-PLACE-01: created symlink-inside fixture")
    expect(makeSymlink(symlinkInside + "/Contents/escape", to: "/tmp"), "P-PLACE-01: created symlink inside fixture")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: symlinkInside))
           == "symlinkRejected",
           "P-PLACE-01: symlink inside bundle yields .symlinkRejected")

    let fifoBundle = base + "/fifo-bundle/KeyKey.app"
    expect(makeBundle(at: fifoBundle), "P-PLACE-01: created FIFO fixture bundle")
    let fifoPath = fifoBundle + "/Contents/ipc.fifo"
    expect(Darwin.mkfifo(fifoPath, 0o600) == 0, "P-PLACE-01: created FIFO entry inside bundle fixture")
    let fifoResult = KeyKeyBundleValidator.validateStagedBundle(at: fifoBundle)
    if case .failure(let error) = fifoResult {
        expect(errCategory(error) == "unsafeEntry",
               "P-PLACE-01: FIFO/special entry yields .unsafeEntry (got \(errCategory(error)))")
    } else {
        expect(false, "P-PLACE-01: FIFO/special entry unexpectedly passed validation")
    }

    // Required executable / Info.plist structure checks.
    let noExec = base + "/no-exec/KeyKey.app"
    expect(makeBundle(at: noExec, includeExecutable: false), "P-PLACE-01: created missing-executable fixture")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: noExec))
           == "missingExecutable",
           "P-PLACE-01: missing Contents/MacOS/KeyKey yields .missingExecutable")

    let nonExec = base + "/non-exec/KeyKey.app"
    expect(makeBundle(at: nonExec, executableMode: 0o644), "P-PLACE-01: created non-executable fixture")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: nonExec))
           == "notExecutable",
           "P-PLACE-01: non-executable Contents/MacOS/KeyKey yields .notExecutable")

    let execIsDir = base + "/exec-dir/KeyKey.app"
    expect(makeBundle(at: execIsDir, includeExecutable: false)
           && mkdir(execIsDir + "/Contents/MacOS/KeyKey"),
           "P-PLACE-01: created directory-in-place-of-executable fixture")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: execIsDir))
           == "notExecutable",
           "P-PLACE-01: non-regular executable path yields .notExecutable")

    let noPlist = base + "/no-plist/KeyKey.app"
    expect(makeBundle(at: noPlist, includeInfo: false), "P-PLACE-01: created missing Info.plist fixture")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: noPlist))
           == "missingInfoPlist",
           "P-PLACE-01: missing Contents/Info.plist yields .missingInfoPlist")

    let badPlist = base + "/bad-plist/KeyKey.app"
    expect(makeBundle(at: badPlist) && writeFile(badPlist + "/Contents/Info.plist", "not a property list"),
           "P-PLACE-01: created corrupt Info.plist fixture")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: badPlist))
           == "invalidInfoPlist",
           "P-PLACE-01: corrupt Info.plist yields .invalidInfoPlist")

    let arrayPlist = base + "/array-plist/KeyKey.app"
    expect(makeBundle(at: arrayPlist), "P-PLACE-01: created non-dictionary Info.plist fixture")
    if let data = try? PropertyListSerialization.data(fromPropertyList: ["not", "a", "dict"], format: .xml, options: 0) {
        try? data.write(to: URL(fileURLWithPath: arrayPlist + "/Contents/Info.plist"))
    }
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: arrayPlist))
           == "invalidInfoPlist",
           "P-PLACE-01: non-dictionary Info.plist yields .invalidInfoPlist")

    let wrongIdentity = base + "/wrong-id/KeyKey.app"
    expect(makeBundle(at: wrongIdentity, bundleIdentifier: "com.example.Fake"),
           "P-PLACE-01: created wrong-identity fixture")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: wrongIdentity))
           == "identityMismatch",
           "P-PLACE-01: wrong CFBundleIdentifier yields .identityMismatch")

    let wrongExecutable = base + "/wrong-exec/KeyKey.app"
    expect(makeBundle(at: wrongExecutable, plistExecutable: "Other"),
           "P-PLACE-01: created wrong-executable fixture")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: wrongExecutable))
           == "identityMismatch",
           "P-PLACE-01: wrong CFBundleExecutable yields .identityMismatch")

    let badVersion = base + "/bad-version/KeyKey.app"
    expect(makeBundle(at: badVersion, version: "1.1"),
           "P-PLACE-01: created non-semver version fixture")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: badVersion))
           == "invalidInfoPlist",
           "P-PLACE-01: non-semver CFBundleShortVersionString yields .invalidInfoPlist")

    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: valid, expectedVersion: "9.9.9"))
           == "versionMismatch",
           "P-PLACE-01: expected version mismatch yields .versionMismatch")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: valid, expectedVersion: "1.1.4"))
           == "success",
           "P-PLACE-01: matching expected version passes validation")

    // Nested preferences bundle required/present validation.
    let noPrefs = base + "/no-prefs/KeyKey.app"
    expect(makeBundle(at: noPrefs, includePrefs: false),
           "P-PLACE-01: created bundle without nested preferences app")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: noPrefs))
           == "missingExecutable",
           "P-PLACE-01: required nested KeyKeyPreferences executable missing yields .missingExecutable")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(
        at: noPrefs,
        requirePreferencesBundle: false
    )) == "success",
           "P-PLACE-01: nested preferences app optional when explicitly not required")

    let prefsNonExec = base + "/prefs-non-exec/KeyKey.app"
    expect(makeBundle(at: prefsNonExec, prefsExecutableMode: 0o644),
           "P-PLACE-01: created nested preferences non-executable fixture")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: prefsNonExec))
           == "notExecutable",
           "P-PLACE-01: non-executable nested KeyKeyPreferences yields .notExecutable")

    let prefsBadPlist = base + "/prefs-bad-plist/KeyKey.app"
    expect(makeBundle(at: prefsBadPlist)
           && writeFile(prefsBadPlist + "/Contents/SharedSupport/KeyKeyPreferences.app/Contents/Info.plist", "junk"),
           "P-PLACE-01: created corrupt nested preferences Info.plist fixture")
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: prefsBadPlist))
           == "invalidInfoPlist",
           "P-PLACE-01: corrupt nested preferences Info.plist yields .invalidInfoPlist")

    let prefsMissingPlist = base + "/prefs-missing-plist/KeyKey.app"
    let prefsMissingPlistPath = prefsMissingPlist
        + "/Contents/SharedSupport/KeyKeyPreferences.app/Contents/Info.plist"
    if makeBundle(at: prefsMissingPlist) {
        _ = try? fm.removeItem(atPath: prefsMissingPlistPath)
    }
    expect(!exists(prefsMissingPlistPath)
           && failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: prefsMissingPlist))
           == "missingInfoPlist",
           "P-PLACE-01: missing nested preferences Info.plist yields .missingInfoPlist")

    // Bounded walk caps.
    expect(failureCategory(validateWithLimits(valid, limits: KeyKeyBundleWalkLimits(maxEntries: 3, maxDepth: 64, maxTotalBytes: 100_000_000)))
           == "tooLarge",
           "P-PLACE-01: entry count cap yields .tooLarge")
    expect(failureCategory(validateWithLimits(valid, limits: KeyKeyBundleWalkLimits(maxEntries: 50_000, maxDepth: 1, maxTotalBytes: 100_000_000)))
           == "tooLarge",
           "P-PLACE-01: directory depth cap yields .tooLarge")
    expect(failureCategory(validateWithLimits(valid, limits: KeyKeyBundleWalkLimits(maxEntries: 50_000, maxDepth: 64, maxTotalBytes: 1)))
           == "tooLarge",
           "P-PLACE-01: total size cap yields .tooLarge")

    // CLI expected-class parsing aliases.
    expect(KeyKeyExpectedSigningClass(cliValue: "adhoc") == .adHocOrUnsigned
           && KeyKeyExpectedSigningClass(cliValue: "developer-id") == .developerID
           && KeyKeyExpectedSigningClass(cliValue: "any") == .any
           && KeyKeyExpectedSigningClass(cliValue: "bogus") == nil,
           "P-PLACE-01: expected signing class CLI parser accepts adhoc/developer-id/any and rejects unknown")
}

// MARK: - P-PLACE-02: KeyKeyBundleDeployer integration fixtures

private func runPlace02() {
    let base = makeTestDir("P-PLACE-02")
    defer { KeyKeyTestIsolation.remove(base) }

    // Invalid staged input never creates missing target parents.
    let freshParent = base + "/fresh missing parent 陳家豪/Input Methods"
    let freshTarget = freshParent + "/KeyKey.app"
    let missingStaged = base + "/missing-stage/KeyKey.app"
    expect(failureCategory(KeyKeyBundleValidator.validateStagedBundle(at: missingStaged)) == "missing",
           "P-PLACE-02: sanity-check missing staged fixture fails validation")
    do {
        try KeyKeyBundleDeployer.deployBundleAtomically(stagedPath: missingStaged, targetPath: freshTarget)
        expect(false, "P-PLACE-02: deployer unexpectedly accepted missing staged bundle")
    } catch {
        expect(errCategory(error as? KeyKeyBundleValidationError) == "missing",
               "P-PLACE-02: deployer surfaces typed .missing validation error")
    }
    expect(!exists(freshParent), "P-PLACE-02: invalid staged input never creates target parent directories")

    // Invalid staged input never touches an existing target bundle (contents/mode/immutable flag).
    let preserveTarget = base + "/preserve/Input Methods/KeyKey.app"
    expect(makeBundle(at: preserveTarget, version: "1.0.0"), "P-PLACE-02: created existing target bundle fixture")
    _ = writeFile(preserveTarget + "/Contents/sentinel.txt", "keep-me", mode: 0o644)
    let preserveBefore = treeSnapshot(preserveTarget)
    let preserveModeBefore = modeOf(preserveTarget)
    _ = Darwin.lchflags(preserveTarget, UInt32(UF_IMMUTABLE))
    let badStaged = base + "/bad-stage/KeyKey.app"
    expect(makeBundle(at: badStaged, version: "9.9.9", executableMode: 0o644),
           "P-PLACE-02: created invalid (non-executable) staged fixture")
    do {
        try KeyKeyBundleDeployer.deployBundleAtomically(stagedPath: badStaged, targetPath: preserveTarget)
        expect(false, "P-PLACE-02: deployer unexpectedly accepted invalid staged bundle")
    } catch {
        expect(errCategory(error as? KeyKeyBundleValidationError) == "notExecutable",
               "P-PLACE-02: deployer rejects invalid staged bundle before touching target")
    }
    let preserveAfter = treeSnapshot(preserveTarget)
    var preserveStat = stat()
    _ = Darwin.lstat(preserveTarget, &preserveStat)
    let flagStillSet = (preserveStat.st_flags & UInt32(UF_IMMUTABLE)) != 0
    _ = Darwin.lchflags(preserveTarget, 0)
    expect(preserveBefore == preserveAfter && modeOf(preserveTarget) == preserveModeBefore && flagStillSet,
           "P-PLACE-02: invalid staged bundle preserves existing target contents/mode and never clears immutable flag")
    expect(exists(badStaged), "P-PLACE-02: invalid staged bundle is not moved or removed on validation failure")

    // Target path validation failures (before any target mutation).
    let realParent = base + "/real-parent"
    expect(mkdir(realParent), "P-PLACE-02: created real parent directory fixture")
    let symlinkParent = base + "/symlink-parent"
    expect(makeSymlink(symlinkParent, to: realParent),
           "P-PLACE-02: created symlinked parent path fixture")
    let validStaged = base + "/valid-stage/KeyKey.app"
    expect(makeBundle(at: validStaged, version: "2.0.0"), "P-PLACE-02: created valid staged bundle fixture")
    do {
        try KeyKeyBundleDeployer.deployBundleAtomically(
            stagedPath: validStaged,
            targetPath: symlinkParent + "/KeyKey.app"
        )
        expect(false, "P-PLACE-02: deployer unexpectedly accepted symlinked target parent")
    } catch {
        expect(errCategory(error as? KeyKeyBundleValidationError) == "targetInvalid",
               "P-PLACE-02: symlinked target parent rejected as .targetInvalid")
    }
    expect(!exists(realParent + "/KeyKey.app") && exists(validStaged),
           "P-PLACE-02: symlinked target parent failure leaves real directory and staged input untouched")

    let fileTarget = base + "/file-target"
    _ = writeFile(fileTarget, "target-is-a-file")
    let fileBefore = readText(fileTarget)
    do {
        try KeyKeyBundleDeployer.deployBundleAtomically(stagedPath: validStaged, targetPath: fileTarget)
        expect(false, "P-PLACE-02: deployer unexpectedly accepted regular-file target")
    } catch {
        expect(errCategory(error as? KeyKeyBundleValidationError) == "targetInvalid",
               "P-PLACE-02: regular-file target rejected as .targetInvalid")
    }
    expect(readText(fileTarget) == fileBefore && exists(validStaged),
           "P-PLACE-02: regular-file target preserved untouched on rejection")

    let symlinkTargetDest = base + "/symlink-target-dest"
    expect(mkdir(symlinkTargetDest), "P-PLACE-02: created symlink target destination fixture")
    let symlinkTarget = base + "/symlink-target"
    expect(makeSymlink(symlinkTarget, to: symlinkTargetDest),
           "P-PLACE-02: created symlink target fixture")
    do {
        try KeyKeyBundleDeployer.deployBundleAtomically(stagedPath: validStaged, targetPath: symlinkTarget)
        expect(false, "P-PLACE-02: deployer unexpectedly accepted symlink target")
    } catch {
        expect(errCategory(error as? KeyKeyBundleValidationError) == "targetInvalid",
               "P-PLACE-02: symlink target rejected as .targetInvalid")
    }
    expect((try? fm.destinationOfSymbolicLink(atPath: symlinkTarget)) == symlinkTargetDest
           && (try? fm.contentsOfDirectory(atPath: symlinkTargetDest))?.isEmpty == true,
           "P-PLACE-02: symlink target and its destination remain untouched after rejection")

    do {
        try KeyKeyBundleDeployer.deployBundleAtomically(stagedPath: validStaged, targetPath: validStaged)
        expect(false, "P-PLACE-02: deployer unexpectedly accepted identical staged/target path")
    } catch {
        expect(errCategory(error as? KeyKeyBundleValidationError) == "targetInvalid",
               "P-PLACE-02: identical staged/target path rejected as .targetInvalid")
    }
    expect(exists(validStaged), "P-PLACE-02: identical-path rejection leaves staged bundle intact")

    // Unwritable (read-only) parent directory fails without touching existing target bundle.
    let roParent = base + "/ro-parent/Input Methods"
    let roTarget = roParent + "/KeyKey.app"
    expect(makeBundle(at: roTarget, version: "1.0.0"), "P-PLACE-02: created target for unwritable-parent fixture")
    let roBefore = treeSnapshot(roTarget)
    let roStaged = base + "/ro-stage/KeyKey.app"
    expect(makeBundle(at: roStaged, version: "2.0.0"), "P-PLACE-02: created staged upgrade for unwritable-parent fixture")
    _ = Darwin.chmod(roParent, 0o555)
    var roThrew = false
    do {
        try KeyKeyBundleDeployer.deployBundleAtomically(stagedPath: roStaged, targetPath: roTarget)
    } catch {
        roThrew = true
    }
    _ = Darwin.chmod(roParent, 0o755)
    let roAfter = treeSnapshot(roTarget)
    let roSiblings = ((try? fm.contentsOfDirectory(atPath: roParent)) ?? []).filter { $0.hasPrefix(".KeyKey.") }
    expect(roThrew && roBefore == roAfter && roSiblings.isEmpty && exists(roStaged),
           "P-PLACE-02: unwritable parent fails preserving previous bundle and staging without leftover siblings")

    // Valid fresh deploy into spaced/CJK/emoji paths; staged binary is poison and never executed.
    let spacedRoot = base + "/Studio SSD 陳大文/使用者 🚀"
    let spacedStaged = spacedRoot + "/暫存 Stage/KeyKey.app"
    let spacedTarget = spacedRoot + "/Input Methods/KeyKey.app"
    let poisonFresh = base + "/poison-fresh-ran"
    expect(makeBundle(at: spacedStaged, version: "2.3.4", poisonMarkerPath: poisonFresh),
           "P-PLACE-02: created spaced/CJK fresh-deploy fixture")
    var freshDeployed = false
    do {
        try KeyKeyBundleDeployer.deployBundleAtomically(
            stagedPath: spacedStaged,
            targetPath: spacedTarget,
            expectedSigningClass: .adHocOrUnsigned
        )
        freshDeployed = true
    } catch {
        expect(false, "P-PLACE-02: valid fresh deploy failed (\(errCategory(error as? KeyKeyBundleValidationError)))")
    }
    if freshDeployed {
        expect(isExecutableFile(spacedTarget + "/Contents/MacOS/KeyKey")
               && readText(spacedTarget + "/Contents/Resources/marker.txt") == "2.3.4"
               && readText(spacedTarget + "/Contents/Info.plist")?.contains("2.3.4") == true,
               "P-PLACE-02: valid fresh deploy creates target with executable, marker, and Info.plist identity")
        expect(!exists(spacedStaged), "P-PLACE-02: fresh atomic deploy consumes staged bundle")
        expect(!exists(poisonFresh), "P-PLACE-02: deployer never executes staged poison binary")
        let parentNames = (try? fm.contentsOfDirectory(atPath: spacedRoot + "/Input Methods")) ?? []
        expect(parentNames.filter { $0.hasPrefix(".KeyKey.") }.isEmpty,
               "P-PLACE-02: fresh deploy leaves no .KeyKey.deploy/.backup siblings")
    }

    // Valid atomic swap upgrade; previous displaced bundle and backup siblings cleaned up.
    let poisonedUpgrade = base + "/poison-upgrade-ran"
    let upgradeStaged = spacedRoot + "/升級 Stage/KeyKey.app"
    expect(makeBundle(at: upgradeStaged, version: "3.0.0", poisonMarkerPath: poisonedUpgrade),
           "P-PLACE-02: created upgrade staged bundle fixture")
    var upgradeDeployed = false
    do {
        try KeyKeyBundleDeployer.deployBundleAtomically(
            stagedPath: upgradeStaged,
            targetPath: spacedTarget,
            expectedSigningClass: .adHocOrUnsigned
        )
        upgradeDeployed = true
    } catch {
        expect(false, "P-PLACE-02: valid atomic upgrade failed (\(errCategory(error as? KeyKeyBundleValidationError)))")
    }
    if upgradeDeployed {
        expect(readText(spacedTarget + "/Contents/Resources/marker.txt") == "3.0.0"
               && readText(spacedTarget + "/Contents/Info.plist")?.contains("3.0.0") == true
               && isExecutableFile(spacedTarget + "/Contents/MacOS/KeyKey"),
               "P-PLACE-02: atomic swap replaces target with new executable/Info.plist/marker")
        expect(!exists(upgradeStaged), "P-PLACE-02: atomic swap cleans displaced previous bundle at staging path")
        let siblings = ((try? fm.contentsOfDirectory(atPath: spacedRoot + "/Input Methods")) ?? [])
            .filter { $0.hasPrefix(".KeyKey.") }
        expect(siblings.isEmpty, "P-PLACE-02: atomic swap leaves no .KeyKey.deploy/.backup sibling artifacts")
        expect(!exists(poisonedUpgrade), "P-PLACE-02: atomic swap never executes staged poison binary")
    }

    // Rollback on simulated post-deploy verification failure (fresh and upgrade).
    let rbFreshStaged = base + "/rb-fresh/KeyKey.app"
    let rbFreshTarget = base + "/rb-fresh-target/KeyKey.app"
    expect(makeBundle(at: rbFreshStaged, version: "4.0.0"), "P-PLACE-02: created fresh rollback fixture")
    var rbFreshThrew = false
    do {
        try KeyKeyBundleDeployer.deployBundleAtomically(
            stagedPath: rbFreshStaged,
            targetPath: rbFreshTarget,
            expectedSigningClass: .adHocOrUnsigned,
            deployedBundleVerifier: { _, _ in .targetInvalid(reason: "simulated post-deploy verification failure") }
        )
    } catch {
        rbFreshThrew = true
    }
    expect(rbFreshThrew && !exists(rbFreshTarget) && exists(rbFreshStaged),
           "P-PLACE-02: simulated verify failure on fresh deploy restores absence and staged bundle")

    let rbTarget = base + "/rb-upgrade/Input Methods/KeyKey.app"
    expect(makeBundle(at: rbTarget, version: "1.0.0"), "P-PLACE-02: created upgrade rollback target fixture")
    let rbBefore = treeSnapshot(rbTarget)
    let rbStaged = base + "/rb-upgrade-stage/KeyKey.app"
    expect(makeBundle(at: rbStaged, version: "2.0.0"), "P-PLACE-02: created upgrade rollback staged fixture")
    var rbUpgradeThrew = false
    do {
        try KeyKeyBundleDeployer.deployBundleAtomically(
            stagedPath: rbStaged,
            targetPath: rbTarget,
            expectedSigningClass: .adHocOrUnsigned,
            deployedBundleVerifier: { _, _ in .targetInvalid(reason: "simulated post-deploy verification failure") }
        )
    } catch {
        rbUpgradeThrew = true
    }
    let rbAfter = treeSnapshot(rbTarget)
    let rbSiblings = ((try? fm.contentsOfDirectory(atPath: base + "/rb-upgrade/Input Methods")) ?? [])
        .filter { $0.hasPrefix(".KeyKey.") }
    expect(rbUpgradeThrew && rbBefore == rbAfter && exists(rbStaged) && rbSiblings.isEmpty,
           "P-PLACE-02: simulated verify failure on upgrade restores previous bundle and staged input")

    // EXDEV fallback is exercised dynamically only when two volumes are available.
    var stagedDevStat = stat()
    var tmpDevStat = stat()
    let stagedDev = Darwin.lstat(spacedRoot, &stagedDevStat) == 0 ? stagedDevStat.st_dev : 0
    let tmpDev = Darwin.lstat("/private/tmp", &tmpDevStat) == 0 ? tmpDevStat.st_dev : 0
    if stagedDev != 0 && tmpDev != 0 && stagedDev != tmpDev {
        let crossStagedRoot = "/private/tmp/kk-exdev-\(UUID().uuidString)"
        defer { try? fm.removeItem(atPath: crossStagedRoot) }
        if mkdir(crossStagedRoot) {
            let crossStaged = crossStagedRoot + "/KeyKey.app"
            let crossTarget = base + "/exdev-target/Input Methods/KeyKey.app"
            if makeBundle(at: crossStaged, version: "5.0.0") {
                var crossDeployed = false
                do {
                    try KeyKeyBundleDeployer.deployBundleAtomically(
                        stagedPath: crossStaged,
                        targetPath: crossTarget,
                        expectedSigningClass: .adHocOrUnsigned
                    )
                    crossDeployed = true
                } catch {
                    crossDeployed = false
                }
                expect(crossDeployed
                       && readText(crossTarget + "/Contents/Resources/marker.txt") == "5.0.0"
                       && !exists(crossStaged),
                       "P-PLACE-02: cross-volume EXDEV fresh deploy uses same-volume sibling fallback and cleans staging")
            }
        }
    } else {
        note("P-PLACE-02: EXDEV fallback not dynamically simulatable (staging and /private/tmp share st_dev); rollback path covered by injected verifier")
    }

    // Post-deploy verification helper and target validation helper direct checks.
    let verifyBundle = base + "/verify/KeyKey.app"
    expect(makeBundle(at: verifyBundle, version: "1.2.3"), "P-PLACE-02: created post-deploy verification fixture")
    if case .success(let validated) = KeyKeyBundleValidator.validateStagedBundle(at: verifyBundle) {
        expect(KeyKeyBundleValidator.verifyDeployedBundle(at: verifyBundle, expected: validated) == nil,
               "P-PLACE-02: verifyDeployedBundle accepts valid deployed bundle")
        _ = Darwin.chmod(verifyBundle + "/Contents/MacOS/KeyKey", 0o644)
        expect(errCategory(KeyKeyBundleValidator.verifyDeployedBundle(at: verifyBundle, expected: validated))
               == "notExecutable",
               "P-PLACE-02: verifyDeployedBundle detects deployed executable permission loss")
        _ = Darwin.chmod(verifyBundle + "/Contents/MacOS/KeyKey", 0o755)
        _ = writeFile(verifyBundle + "/Contents/Info.plist", "corrupt")
        expect(errCategory(KeyKeyBundleValidator.verifyDeployedBundle(at: verifyBundle, expected: validated))
               == "invalidInfoPlist",
               "P-PLACE-02: verifyDeployedBundle detects deployed Info.plist corruption")
    } else {
        expect(false, "P-PLACE-02: verification fixture failed initial validation")
    }

    expect(failureCategory(KeyKeyBundleValidator.validateDeploymentTarget(targetPath: "relative/KeyKey.app"))
           == "targetInvalid",
           "P-PLACE-02: relative target path rejected as .targetInvalid")
    expect(failureCategory(KeyKeyBundleValidator.validateDeploymentTarget(targetPath: base + "/a/../b/KeyKey.app"))
           == "targetInvalid",
           "P-PLACE-02: traversal target path rejected as .targetInvalid")
    expect(failureCategory(KeyKeyBundleValidator.validateDeploymentTarget(targetPath: symlinkParent + "/KeyKey.app"))
           == "targetInvalid",
           "P-PLACE-02: pre-validated symlink parent rejected as .targetInvalid")

    // Aliased staged path through a symlinked ancestor resolves to the target inode; deployment
    // must reject before modifying/deleting the installed bundle.
    let aliasRoot = base + "/aliased-deploy"
    let aliasTargetParent = aliasRoot + "/targets/Input Methods"
    let aliasTarget = aliasTargetParent + "/KeyKey.app"
    expect(makeBundle(at: aliasTarget, version: "6.0.0"),
           "P-PLACE-02: created alias target fixture")
    let aliasLink = aliasRoot + "/stage-link"
    expect(mkdir(aliasRoot)
           && (try? fm.createSymbolicLink(atPath: aliasLink, withDestinationPath: aliasTargetParent)) != nil,
           "P-PLACE-02: created symlinked ancestor alias fixture")
    let aliasStaged = aliasLink + "/KeyKey.app"
    expect(failureCategory(KeyKeyBundleValidator.validateDeploymentTarget(
        targetPath: aliasTarget,
        stagedPath: aliasStaged
    )) == "targetInvalid",
           "P-PLACE-02: validateDeploymentTarget rejects aliased staged/target inode as .targetInvalid")
    let aliasBefore = treeSnapshot(aliasTarget)
    var aliasRejected = false
    do {
        try KeyKeyBundleDeployer.deployBundleAtomically(stagedPath: aliasStaged, targetPath: aliasTarget)
    } catch {
        aliasRejected = true
    }
    expect(aliasRejected && treeSnapshot(aliasTarget) == aliasBefore && exists(aliasTarget),
           "P-PLACE-02: aliased staged/target inode rejected before modifying or deleting installed bundle")
}

// MARK: - P-PLACE-03: build script --install-user / marker packaging static contracts

private func runPlace03() {
    let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .path
    guard let buildScript = readText(repoRoot + "/Tools/build-macos.sh") else {
        expect(false, "P-PLACE-03: Tools/build-macos.sh is readable")
        return
    }
    let directCopyToTarget = "cp -R \"$APP_BUNDLE\" \"$HOME/Library/Input Methods"
    expect(!buildScript.contains(directCopyToTarget)
           && buildScript.contains("cp -R \"$APP_BUNDLE\" \"$INSTALL_STAGE/KeyKey.app\""),
           "P-PLACE-03: --install-user copies only into staging, never directly to the install target")
    expect(buildScript.contains("chmod 700 \"$INSTALL_STAGE\"")
           && buildScript.contains("stat -f '%Lp' \"$INSTALL_STAGE\""),
           "P-PLACE-03: --install-user creates and verifies a private 0700 staging directory")
    expect(buildScript.contains("cleanup_install_stage()")
           && buildScript.contains("trap cleanup_install_stage EXIT")
           && buildScript.contains("rm -rf -- \"$INSTALL_STAGE\""),
           "P-PLACE-03: --install-user installs trap cleanup for staging on success/failure")
    expect(buildScript.contains("EXPECTED_INSTALL_SIGNING_CLASS=\"developer-id\"")
           && buildScript.contains("EXPECTED_INSTALL_SIGNING_CLASS=\"adhoc\"")
           && buildScript.contains("--expect-signing \"$EXPECTED_INSTALL_SIGNING_CLASS\""),
           "P-PLACE-03: --install-user passes --expect-signing matching SIGNED_MODE")
    expect(buildScript.contains("PKG_ROOT=\"$BUILD_DIR/pkg-root\"")
           && buildScript.contains("EXPECTED_SIGNING_CLASS_MARKER=\"$PKG_ROOT/expected-signing-class.txt\"")
           && buildScript.contains("chmod 0644 \"$EXPECTED_SIGNING_CLASS_MARKER\"")
           && buildScript.contains("EXPECTED_MARKER_CLASS=\"developer-id\"")
           && buildScript.contains("EXPECTED_MARKER_CLASS=\"adhoc\"")
           && buildScript.contains("printf '%s\\n' \"$EXPECTED_MARKER_CLASS\" > \"$EXPECTED_SIGNING_CLASS_MARKER\""),
           "P-PLACE-03: package build writes mode-0644 expected-signing-class.txt from SIGNED_MODE")
    expect(buildScript.contains("MARKER_MODE=\"$(stat -f '%Lp' \"$EXPECTED_SIGNING_CLASS_MARKER\"")
           && buildScript.contains("[[ \"$MARKER_MODE\" != \"644\" ]]")
           && buildScript.contains("[[ \"$MARKER_CONTENT\" != \"$EXPECTED_MARKER_CLASS\" ]]"),
           "P-PLACE-03: package build verifies marker mode/content before pkgbuild")
    for frameworkToken in [
        "-framework Security \\\n    -o \"$BUILD_DIR/KeyKey-${ARCH}\"",
        "-framework Security \\\n    -o \"$BUILD_DIR/KeyKeyPreferences-${ARCH}\"",
        "-framework Security \\\n    -o \"$UNIV_DIR/KeyKeyMacTests\"",
        "-framework Security \\\n      -o \"$UNIV_DIR/$M2_SUITE_NAME\""
    ] {
        expect(buildScript.contains(frameworkToken),
               "P-PLACE-03: build-macos.sh links Security framework in compile command ending \(frameworkToken.prefix(6))")
    }
    guard let mainSwift = readText(repoRoot + "/MacOS/IME/main.swift") else {
        expect(false, "P-PLACE-03: MacOS/IME/main.swift is readable")
        return
    }
    expect(mainSwift.contains("--expect-signing")
           && mainSwift.contains("KEYKEY_EXPECT_SIGNING_CLASS")
           && mainSwift.contains("KeyKeyExpectedSigningClass(cliValue:"),
           "P-PLACE-03: --deploy-bundle CLI accepts --expect-signing and KEYKEY_EXPECT_SIGNING_CLASS env")
    expect(mainSwift.contains("expectedSigningClass: expectedSigningClass"),
           "P-PLACE-03: --deploy-bundle CLI forwards validated expected signing class to deployer")
}

// MARK: - P-SIGN-01: Honest signing-mode labeling

private func runSign01() {
    let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .path
    guard let buildScript = readText(repoRoot + "/Tools/build-macos.sh"),
          let verifyScript = readText(repoRoot + "/Tools/release/verify-signed-artifacts.sh") else {
        expect(false, "P-SIGN-01: build and verify scripts are readable")
        return
    }

    expect(KeyKeyExpectedSigningClass.adHocOrUnsigned.markerValue == "adhoc"
           && KeyKeyExpectedSigningClass.developerID.markerValue == "developer-id"
           && KeyKeyExpectedSigningClass.any.markerValue == "any",
           "P-SIGN-01: expected signing class marker values are adhoc / developer-id / any")
    expect(KeyKeyBundleSigningClass.unsigned.description == "unsigned"
           && KeyKeyBundleSigningClass.adHoc(identifier: "com.keithli.inputmethod.KeyKey").description.hasPrefix("ad-hoc")
           && !KeyKeyBundleSigningClass.adHoc(identifier: "com.keithli.inputmethod.KeyKey").description.contains("notarized")
           && !KeyKeyBundleSigningClass.adHoc(identifier: "com.keithli.inputmethod.KeyKey").description.contains("Developer ID")
           && KeyKeyBundleSigningClass.unsigned.isAdHocOrUnsigned
           && !KeyKeyBundleSigningClass.developerID(identifier: "id", teamID: "TEAM").isAdHocOrUnsigned
           && KeyKeyBundleSigningClass.invalid(reason: "x").description.hasPrefix("invalid"),
           "P-SIGN-01: signing-class diagnostics never label unsigned/ad-hoc as signed/notarized/Developer ID")

    let signedModeWrite = buildScript.range(of: "printf 'signed-notarized\\n' > \"$DIST_DIR/SIGNING_MODE\"")
    let unsignedModeWrite = buildScript.range(of: "printf 'unsigned-unnotarized\\n' > \"$DIST_DIR/SIGNING_MODE\"")
    let signedCallRange = buildScript.range(of: "verify-signed-artifacts.sh\" --mode signed")
    let unsignedCallRange = buildScript.range(of: "verify-signed-artifacts.sh\" --mode unsigned")
    expect(signedCallRange != nil && unsignedCallRange != nil
           && signedModeWrite != nil && unsignedModeWrite != nil
           && verifyScript.contains("--mode signed|unsigned"),
           "P-SIGN-01: verify and build scripts expose both signing modes")
    if let signedCallRange = signedCallRange,
       let unsignedCallRange = unsignedCallRange,
       let signedModeWrite = signedModeWrite,
       let unsignedModeWrite = unsignedModeWrite {
        expect(signedCallRange.lowerBound < signedModeWrite.lowerBound
               && unsignedCallRange.lowerBound < unsignedModeWrite.lowerBound,
               "P-SIGN-01: SIGNING_MODE files are written only after verify-signed-artifacts checks pass")
        expect(buildScript.contains("--expected-signing-class-file \"$EXPECTED_SIGNING_CLASS_MARKER\"")
               && verifyScript.contains("--expected-signing-class-file")
               && verifyScript.contains("REQUIRED_SIGNING_CLASS=\"developer-id\"")
               && verifyScript.contains("REQUIRED_SIGNING_CLASS=\"adhoc\""),
               "P-SIGN-01: verify-signed-artifacts cross-checks marker against selected mode")
    }

    expect(buildScript.contains("[UNSIGNED] Unsigned/unnotarized artifacts packaged")
           && buildScript.contains("[SIGNED] Signed/notarized artifacts verified (pkg + dmg).")
           && buildScript.contains("SIGNING_ENV_COUNT\" -eq 3")
           && buildScript.contains("[ERROR] Partial signing configuration"),
           "P-SIGN-01: build script keeps all-or-nothing signing gates and honest mode notices")

    // Runtime marker honesty checks against verify-signed-artifacts.sh with no credentials.
    let base = makeTestDir("P-SIGN-01")
    defer { KeyKeyTestIsolation.remove(base) }
    let pkg = base + "/dummy.pkg"
    let dmg = base + "/dummy.dmg"
    _ = writeFile(pkg, "dummy-pkg")
    _ = writeFile(dmg, "dummy-dmg")
    let adhocMarker = base + "/marker-adhoc.txt"
    let devMarker = base + "/marker-developer-id.txt"
    _ = writeFile(adhocMarker, "adhoc\n")
    _ = writeFile(devMarker, "developer-id\n")
    let verifyPath = repoRoot + "/Tools/release/verify-signed-artifacts.sh"

    let unsignedPass = runProcess("/bin/bash", [
        verifyPath, "--mode", "unsigned", "--pkg", pkg, "--dmg", dmg,
        "--expected-signing-class-file", adhocMarker
    ])
    expect(unsignedPass.status == 0
           && unsignedPass.output.contains("expected-signing-class marker matches mode (adhoc)")
           && unsignedPass.output.contains("[UNSIGNED] Skipping signature/notarization/stapling/Gatekeeper checks")
           && !unsignedPass.output.contains("[PASS] Signed artifact verification passed"),
           "P-SIGN-01: unsigned mode + adhoc marker passes with honest [UNSIGNED] notice")

    let unsignedMismatch = runProcess("/bin/bash", [
        verifyPath, "--mode", "unsigned", "--pkg", pkg, "--dmg", dmg,
        "--expected-signing-class-file", devMarker
    ])
    expect(unsignedMismatch.status != 0
           && unsignedMismatch.output.contains("[FAIL] Expected signing class marker mismatch")
           && !unsignedMismatch.output.contains("[UNSIGNED]")
           && !unsignedMismatch.output.contains("Signed artifact verification passed"),
           "P-SIGN-01: unsigned mode rejects developer-id marker without unsigned or signed claims")

    let signedMismatch = runProcess("/bin/bash", [
        verifyPath, "--mode", "signed", "--pkg", pkg, "--dmg", dmg,
        "--expected-signing-class-file", adhocMarker
    ])
    expect(signedMismatch.status != 0
           && signedMismatch.output.contains("[FAIL] Expected signing class marker mismatch")
           && !signedMismatch.output.contains("Signed artifact verification passed"),
           "P-SIGN-01: signed mode fails closed on adhoc marker before claiming verification")

    let missingMarker = runProcess("/bin/bash", [
        verifyPath, "--mode", "signed", "--pkg", pkg, "--dmg", dmg,
        "--expected-signing-class-file", base + "/does-not-exist-marker.txt"
    ])
    expect(missingMarker.status != 0
           && missingMarker.output.contains("[FAIL] Expected signing class marker is missing"),
           "P-SIGN-01: missing marker fails closed")

    let symlinkMarker = base + "/marker-symlink.txt"
    expect(makeSymlink(symlinkMarker, to: devMarker),
           "P-SIGN-01: created symlink marker fixture")
    let symlinkMarkerRun = runProcess("/bin/bash", [
        verifyPath, "--mode", "signed", "--pkg", pkg, "--dmg", dmg,
        "--expected-signing-class-file", symlinkMarker
    ])
    expect(symlinkMarkerRun.status != 0
           && symlinkMarkerRun.output.contains("[FAIL] Expected signing class marker is missing, unreadable, or a symlink"),
           "P-SIGN-01: symlink marker rejected fail-closed")

    // Content-free honesty check: unsigned notice mentions no Apple validation claim.
    expect(unsignedPass.output.lowercased().contains("unsigned")
           && !unsignedPass.output.contains("SIGNED & NOTARIZED")
           && !unsignedPass.output.contains("Apple-validated"),
           "P-SIGN-01: unsigned notice never claims Apple signing/notarization validation")
}

// MARK: - CLI --deploy-bundle coverage (when built app bundle path is supplied)

private func runCLIChecks(appBundlePath: String?) {
    guard let appBundlePath = appBundlePath, exists(appBundlePath) else {
        note("CLI --deploy-bundle checks skipped: no built app bundle argument supplied")
        return
    }
    let cliBinary = appBundlePath + "/Contents/MacOS/KeyKey"
    guard isExecutableFile(cliBinary) else {
        note("CLI --deploy-bundle checks skipped: built KeyKey executable not found at \(cliBinary)")
        return
    }
    let base = makeTestDir("P-CLI-DEPLOY")
    defer { KeyKeyTestIsolation.remove(base) }
    var baseEnv = ProcessInfo.processInfo.environment
    baseEnv.removeValue(forKey: "KEYKEY_EXPECT_SIGNING_CLASS")

    let staged1 = base + "/stage1/KeyKey.app"
    let target1 = base + "/target1/Input Methods/KeyKey.app"
    let poison1 = base + "/poison-cli-1"
    expect(makeBundle(at: staged1, version: "1.0.0", poisonMarkerPath: poison1),
           "P-CLI-DEPLOY: created staged bundle for CLI deploy fixture")
    let okRun = runProcess(cliBinary, [
        "--deploy-bundle", staged1, target1, "--expect-signing", "adhoc"
    ], environment: baseEnv)
    expect(okRun.status == 0 && isExecutableFile(target1 + "/Contents/MacOS/KeyKey")
           && !exists(staged1) && !exists(poison1),
           "P-CLI-DEPLOY: --deploy-bundle --expect-signing adhoc deploys valid bundle without executing it (rc=\(okRun.status))")

    let staged2 = base + "/stage2/KeyKey.app"
    let target2 = base + "/target2/KeyKey.app"
    expect(makeBundle(at: staged2, version: "1.0.1"),
           "P-CLI-DEPLOY: created staged bundle for default expectation fixture")
    let defaultRun = runProcess(cliBinary, ["--deploy-bundle", staged2, target2], environment: baseEnv)
    expect(defaultRun.status == 0 && exists(target2),
           "P-CLI-DEPLOY: --deploy-bundle without expectation accepts local ad-hoc/unsigned build (rc=\(defaultRun.status))")

    let staged3 = base + "/stage3/KeyKey.app"
    let target3 = base + "/target3/Input Methods/KeyKey.app"
    expect(makeBundle(at: staged3, version: "1.0.2"),
           "P-CLI-DEPLOY: created staged bundle for developer-id mismatch fixture")
    var devEnv = baseEnv
    devEnv["KEYKEY_EXPECT_SIGNING_CLASS"] = "developer-id"
    let devEnvRun = runProcess(cliBinary, ["--deploy-bundle", staged3, target3], environment: devEnv)
    expect(devEnvRun.status != 0
           && devEnvRun.output.contains("Atomic bundle deploy failed")
           && devEnvRun.output.contains("signing class mismatch")
           && !exists(base + "/target3"),
           "P-CLI-DEPLOY: env KEYKEY_EXPECT_SIGNING_CLASS=developer-id rejects unsigned bundle without creating target")

    let devFlagRun = runProcess(cliBinary, [
        "--deploy-bundle", staged3, target3, "--expect-signing", "developer-id"
    ], environment: baseEnv)
    expect(devFlagRun.status != 0
           && devFlagRun.output.contains("signing class mismatch")
           && !exists(base + "/target3"),
           "P-CLI-DEPLOY: --expect-signing developer-id rejects unsigned bundle without creating target")

    let badFlagRun = runProcess(cliBinary, [
        "--deploy-bundle", staged3, target3, "--expect-signing", "bogus-class"
    ], environment: baseEnv)
    expect(badFlagRun.status == 2
           && badFlagRun.output.contains("Invalid expected signing class")
           && !exists(base + "/target3"),
           "P-CLI-DEPLOY: invalid --expect-signing value exits 2 without deploying")

    let usageRun = runProcess(cliBinary, ["--deploy-bundle", staged3], environment: baseEnv)
    expect(usageRun.status == 2 && usageRun.output.contains("Usage: KeyKey --deploy-bundle"),
           "P-CLI-DEPLOY: missing --deploy-bundle operands exits 2 with usage")
}

// MARK: - Main

private func runAllTests() -> Int32 {
    KeyKeyTestIsolation.setEnvironmentOverridesIfNeeded()
    let args = CommandLine.arguments
    let appBundlePath = args.count > 2 ? args[2] : nil

    runPlace01()
    runPlace02()
    runPlace03()
    runSign01()
    runCLIChecks(appBundlePath: appBundlePath)

    print("\n=== KeyKeyM2InstallerPlacementTests Summary: \(gPassed) passed, \(gFailed) failed ===")
    return gFailed == 0 ? 0 : 1
}

@main
struct KeyKeyM2InstallerPlacementTestsMain {
    static func main() {
        exit(runAllTests())
    }
}
