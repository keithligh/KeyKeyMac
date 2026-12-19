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
if let deployIdx = cliArgs.firstIndex(of: "--deploy-bundle") {
    guard deployIdx + 2 < cliArgs.count else {
        fputs("[KeyKey] Usage: KeyKey --deploy-bundle <staged_app> <target_app>\n", stderr)
        exit(2)
    }
    do {
        try KeyKeyBundleDeployer.deployBundleAtomically(
            stagedPath: cliArgs[deployIdx + 1],
            targetPath: cliArgs[deployIdx + 2]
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
    let app = NSApplication.shared
    let delegate = KeyKeyAppDelegate()
    app.delegate = delegate
    app.run()
}
