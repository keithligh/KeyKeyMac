import AppKit
import Carbon.HIToolbox
import Foundation

private func registerAndEnableInputSource(shouldSelect: Bool) -> Int32 {
    let bundleURL = Bundle.main.bundleURL
    guard FileManager.default.fileExists(atPath: bundleURL.path) else {
        fputs("[KeyKey] Bundle path does not exist: \(bundleURL.path)\n", stderr)
        return 1
    }
    let (regStatus, enableSummary) = KeyKeyTISInputSources.registerAndRequestEnable(preferredBundleURL: bundleURL)
    let isEnabledNow = KeyKeyTISInputSources.isEnabled(preferredBundleURL: bundleURL)
    let installedSources = KeyKeyTISInputSources.findSources(preferredBundleURL: bundleURL, includeAllInstalled: true)
    let primary = KeyKeyTISInputSources.primarySource(preferredBundleURL: bundleURL)

    var selectSummary = ""
    if shouldSelect {
        if isEnabledNow, let target = primary {
            let ok = KeyKeyTISInputSources.selectIfEnabled(preferredBundleURL: bundleURL)
            let tid = KeyKeyTISInputSources.string(target, kTISPropertyInputSourceID) ?? KeyKeyTISInputSources.bundleID
            selectSummary = ", select(\(tid))=\(ok ? "ok" : "err")"
        } else if let target = primary, KeyKeyTISInputSources.bool(target, kTISPropertyInputSourceIsSelectCapable) {
            selectSummary = ", select=pending_user_approval_in_system_settings"
        } else {
            let desc = installedSources.map {
                let id = KeyKeyTISInputSources.string($0, kTISPropertyInputSourceID) ?? "?"
                let tp = KeyKeyTISInputSources.string($0, kTISPropertyInputSourceType) ?? "?"
                let sc = KeyKeyTISInputSources.bool($0, kTISPropertyInputSourceIsSelectCapable)
                let en = KeyKeyTISInputSources.bool($0, kTISPropertyInputSourceIsEnabled)
                return "\(id)[type=\(tp),sel=\(sc),en=\(en)]"
            }.joined(separator: "; ")
            selectSummary = ", select=none_capable(\(desc))"
        }
    }

    print("[KeyKey] Registered \(bundleURL.path) (status=\(regStatus)), enable=\(enableSummary), enabledNow=\(isEnabledNow) (sources=\(installedSources.count))\(selectSummary)")
    return regStatus == noErr ? 0 : 1
}

private func unregisterInputSource() -> Int32 {
    let sources = KeyKeyTISInputSources.findSources(preferredBundleURL: nil)
    let modeType = kTISTypeKeyboardInputMode as String
    var disabledCount = 0
    // Disable child modes first, then parent input method
    for src in sources where (KeyKeyTISInputSources.string(src, kTISPropertyInputSourceType) ?? "") == modeType {
        if TISDisableInputSource(src) == noErr {
            disabledCount += 1
        }
    }
    for src in sources where (KeyKeyTISInputSources.string(src, kTISPropertyInputSourceType) ?? "") != modeType {
        if TISDisableInputSource(src) == noErr {
            disabledCount += 1
        }
    }
    print("[KeyKey] Disabled \(disabledCount)/\(sources.count) input source(s) for \(KeyKeyTISInputSources.bundleID)")
    return 0
}

private func selectRunningInputSource() -> Int32 {
    DistributedNotificationCenter.default().postNotificationName(
        KeyKeyTISInputSources.selectInputSourceNotificationName,
        object: nil,
        userInfo: nil,
        deliverImmediately: true
    )
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
    if !KeyKeyTISInputSources.isSelected() {
        _ = KeyKeyTISInputSources.selectIfEnabled(preferredBundleURL: Bundle.main.bundleURL)
    }
    print("[KeyKey] Select-running completed (selectedNow=\(KeyKeyTISInputSources.isSelected()))")
    return 0
}

// Entry point for KeyKey.app InputMethodKit server process (plus TIS installer CLI hooks)
let cliArgs = CommandLine.arguments
if cliArgs.contains("--deploy-bundle") {
    var stagedPath: String?
    var targetPath: String?
    var expectedSigningRaw: String?
    var argIndex = 1
    while argIndex < cliArgs.count {
        let arg = cliArgs[argIndex]
        if arg == "--deploy-bundle" {
            guard argIndex + 2 < cliArgs.count else {
                fputs("[KeyKey] Usage: KeyKey --deploy-bundle <staged_app> <target_app> [--expect-signing <adhoc|developer-id|any>]\n", stderr)
                exit(2)
            }
            stagedPath = cliArgs[argIndex + 1]
            targetPath = cliArgs[argIndex + 2]
            argIndex += 3
        } else if arg == "--expect-signing" {
            guard argIndex + 1 < cliArgs.count else {
                fputs("[KeyKey] Usage: KeyKey --deploy-bundle <staged_app> <target_app> [--expect-signing <adhoc|developer-id|any>]\n", stderr)
                exit(2)
            }
            expectedSigningRaw = cliArgs[argIndex + 1]
            argIndex += 2
        } else {
            argIndex += 1
        }
    }
    guard let staged = stagedPath, let target = targetPath else {
        fputs("[KeyKey] Usage: KeyKey --deploy-bundle <staged_app> <target_app> [--expect-signing <adhoc|developer-id|any>]\n", stderr)
        exit(2)
    }
    let envSigningRaw = ProcessInfo.processInfo.environment["KEYKEY_EXPECT_SIGNING_CLASS"]
    let effectiveSigningRaw = expectedSigningRaw ?? envSigningRaw
    let expectedSigningClass: KeyKeyExpectedSigningClass
    if let raw = effectiveSigningRaw,
       !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        guard let parsed = KeyKeyExpectedSigningClass(cliValue: raw) else {
            fputs("[KeyKey] Invalid expected signing class '\(raw)': expected adhoc, developer-id, or any\n", stderr)
            exit(2)
        }
        expectedSigningClass = parsed
    } else {
        // Default matches local ad-hoc/unsigned development builds; signed release flows pass
        // `developer-id` explicitly via CLI or KEYKEY_EXPECT_SIGNING_CLASS.
        expectedSigningClass = .adHocOrUnsigned
    }
    do {
        try KeyKeyBundleDeployer.deployBundleAtomically(
            stagedPath: staged,
            targetPath: target,
            expectedSigningClass: expectedSigningClass
        )
        exit(0)
    } catch {
        fputs("[KeyKey] Atomic bundle deploy failed: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
}
if cliArgs.contains("--register-input-source") {
    exit(registerAndEnableInputSource(shouldSelect: cliArgs.contains("--select")))
}
if cliArgs.contains("--select-running") {
    exit(selectRunningInputSource())
}
if cliArgs.contains("--unregister-input-source") {
    exit(unregisterInputSource())
}

autoreleasepool {
    // Run bounded, non-destructive owner-only permission migration once early in normal app
    // launch (after all CLI utility modes have returned), then prepare/tighten the phrase DB
    // directory/sidecars. Failures and residuals are logged concisely (no secrets/contents) and
    // never block or abort typing startup.
    let userDataRoot = KeyKeyPlistStore.resolveUserConfigDir()
    let permissionReport = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: userDataRoot)
    NSLog("[KeyKey] User data permission migration: %@", KeyKeyUserDataPermissions.logSummary(for: permissionReport))
    let dbPath = KeyKeyPlistStore.resolveUserPhraseDbPath(userDir: userDataRoot)
    let sqliteReport = KeyKeyUserDataPermissions.tightenSQLiteArtifacts(dbPath: dbPath)
    if !sqliteReport.isClean {
        NSLog("[KeyKey] %@", KeyKeyUserDataPermissions.logSummary(for: sqliteReport))
    }

    let app = NSApplication.shared
    let delegate = KeyKeyAppDelegate()
    app.delegate = delegate
    app.run()
}
