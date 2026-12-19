import AppKit
import Carbon.HIToolbox
import Foundation

private func registerAndEnableInputSource(shouldSelect: Bool) -> Int32 {
    let bundleURL = Bundle.main.bundleURL
    guard FileManager.default.fileExists(atPath: bundleURL.path) else {
        fputs("[KeyKey] Bundle path does not exist: \(bundleURL.path)\n", stderr)
        return 1
    }
    let regStatus = TISRegisterInputSource(bundleURL as CFURL)
    let modeType = kTISTypeKeyboardInputMode as String
    let bundleID = KeyKeyTISInputSources.bundleID
    let mainModeID = KeyKeyTISInputSources.mainModeID

    // Query sources via shared SSOT helper, preferring entries belonging to this exact bundle path.
    let initialSources = KeyKeyTISInputSources.findSources(preferredBundleURL: bundleURL)
    let initialParent = initialSources.first(where: {
        KeyKeyTISInputSources.isParentSource($0) && KeyKeyTISInputSources.bool($0, kTISPropertyInputSourceIsEnableCapable)
    })
    let initialMode = initialSources.first(where: {
        KeyKeyTISInputSources.string($0, kTISPropertyInputSourceID) == mainModeID
            && (KeyKeyTISInputSources.string($0, kTISPropertyInputSourceType) ?? "") == modeType
            && KeyKeyTISInputSources.bool($0, kTISPropertyInputSourceIsEnableCapable)
    }) ?? initialSources.first(where: {
        (KeyKeyTISInputSources.string($0, kTISPropertyInputSourceType) ?? "") == modeType
            && KeyKeyTISInputSources.bool($0, kTISPropertyInputSourceIsEnableCapable)
    })

    let parentAlreadyEnabled = initialParent.map { KeyKeyTISInputSources.bool($0, kTISPropertyInputSourceIsEnabled) } ?? true
    let modeAlreadyEnabled = initialMode.map { KeyKeyTISInputSources.bool($0, kTISPropertyInputSourceIsEnabled) } ?? false

    var enableSummary = "already_enabled"
    if !(parentAlreadyEnabled && modeAlreadyEnabled) {
        if modeAlreadyEnabled && !parentAlreadyEnabled, let parent = initialParent {
            // Child mode is enabled under a disabled parent — enable the parent so Main becomes selectable.
            let st = TISEnableInputSource(parent)
            enableSummary = "requested_parent=\(st == noErr ? "ok" : "err(\(st))")"
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
        } else if let mode = initialMode {
            // Request enable on the child Input Mode once (modern macOS delegates to a single
            // System Settings confirmation that enables both parent + mode). If the OS synchronously
            // rejects enabling the mode before its parent (st != noErr), enable the parent first.
            let tid = KeyKeyTISInputSources.string(mode, kTISPropertyInputSourceID) ?? mainModeID
            let st = TISEnableInputSource(mode)
            if st != noErr, !parentAlreadyEnabled, let parent = initialParent {
                let pSt = TISEnableInputSource(parent)
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
                let refreshed = KeyKeyTISInputSources.findSources(preferredBundleURL: bundleURL)
                let refreshedMode = refreshed.first(where: {
                    KeyKeyTISInputSources.string($0, kTISPropertyInputSourceID) == tid
                        && KeyKeyTISInputSources.bool($0, kTISPropertyInputSourceIsEnableCapable)
                }) ?? mode
                let mSt = TISEnableInputSource(refreshedMode)
                enableSummary = "requested_parent(\(pSt))+mode(\(tid))=\(mSt == noErr ? "ok" : "err(\(mSt))")"
            } else {
                enableSummary = "requested(\(tid))=\(st == noErr ? "ok" : "err(\(st))")"
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
            // If the child mode enabled synchronously while the parent remained disabled, enable the parent too.
            let midSources = KeyKeyTISInputSources.findSources(preferredBundleURL: bundleURL)
            let midModeEnabled = midSources.contains(where: {
                (KeyKeyTISInputSources.string($0, kTISPropertyInputSourceType) ?? "") == modeType
                    && KeyKeyTISInputSources.bool($0, kTISPropertyInputSourceIsEnabled)
            })
            if midModeEnabled,
               let midParent = midSources.first(where: {
                   KeyKeyTISInputSources.isParentSource($0)
                       && KeyKeyTISInputSources.bool($0, kTISPropertyInputSourceIsEnableCapable)
                       && !KeyKeyTISInputSources.bool($0, kTISPropertyInputSourceIsEnabled)
               }) {
                _ = TISEnableInputSource(midParent)
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
            }
        } else if let parent = initialParent {
            let tid = KeyKeyTISInputSources.string(parent, kTISPropertyInputSourceID) ?? bundleID
            let st = TISEnableInputSource(parent)
            enableSummary = "requested(\(tid))=\(st == noErr ? "ok" : "err(\(st))")"
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
        } else {
            enableSummary = "no_enable_capable_source"
        }
    }

    let afterSources = KeyKeyTISInputSources.findSources(preferredBundleURL: bundleURL)
    let selectableTarget = KeyKeyTISInputSources.pickSelectableTarget(from: afterSources)
    let isEnabledNow = KeyKeyTISInputSources.isParentEnabled(in: afterSources)
        && (selectableTarget.map { KeyKeyTISInputSources.bool($0, kTISPropertyInputSourceIsEnabled) } ?? false)

    var selectSummary = ""
    if shouldSelect {
        if let target = selectableTarget, isEnabledNow {
            let st = TISSelectInputSource(target)
            let tid = KeyKeyTISInputSources.string(target, kTISPropertyInputSourceID) ?? bundleID
            selectSummary = ", select(\(tid))=\(st == noErr ? "ok" : "err(\(st))")"
        } else if selectableTarget != nil {
            selectSummary = ", select=pending_user_approval_in_system_settings"
        } else {
            let desc = afterSources.map {
                let id = KeyKeyTISInputSources.string($0, kTISPropertyInputSourceID) ?? "?"
                let tp = KeyKeyTISInputSources.string($0, kTISPropertyInputSourceType) ?? "?"
                let sc = KeyKeyTISInputSources.bool($0, kTISPropertyInputSourceIsSelectCapable)
                let en = KeyKeyTISInputSources.bool($0, kTISPropertyInputSourceIsEnabled)
                return "\(id)[type=\(tp),sel=\(sc),en=\(en)]"
            }.joined(separator: "; ")
            selectSummary = ", select=none_capable(\(desc))"
        }
    }

    print("[KeyKey] Registered \(bundleURL.path) (status=\(regStatus)), enable=\(enableSummary), enabledNow=\(isEnabledNow) (sources=\(afterSources.count))\(selectSummary)")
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

// Entry point for KeyKey.app InputMethodKit server process (plus TIS installer CLI hooks)
let cliArgs = CommandLine.arguments
if cliArgs.contains("--register-input-source") {
    exit(registerAndEnableInputSource(shouldSelect: cliArgs.contains("--select")))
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
