import AppKit
import Carbon.HIToolbox
import Foundation

private let kKeyKeyBundleID = "com.keithli.inputmethod.KeyKey"

private func findKeyKeyInputSources() -> [TISInputSource] {
    let byBundle: CFDictionary = [kTISPropertyBundleID as String: kKeyKeyBundleID] as CFDictionary
    if let list = TISCreateInputSourceList(byBundle, true)?.takeRetainedValue() as? [TISInputSource], !list.isEmpty {
        return list
    }
    let bySourceID: CFDictionary = [kTISPropertyInputSourceID as String: kKeyKeyBundleID] as CFDictionary
    if let list = TISCreateInputSourceList(bySourceID, true)?.takeRetainedValue() as? [TISInputSource] {
        return list
    }
    return []
}

private func registerAndEnableInputSource() -> Int32 {
    let bundleURL = Bundle.main.bundleURL
    guard FileManager.default.fileExists(atPath: bundleURL.path) else {
        fputs("[KeyKey] Bundle path does not exist: \(bundleURL.path)\n", stderr)
        return 1
    }
    let regStatus = TISRegisterInputSource(bundleURL as CFURL)
    let sources = findKeyKeyInputSources()
    var enabledCount = 0
    for src in sources {
        if TISEnableInputSource(src) == noErr {
            enabledCount += 1
        }
    }
    print("[KeyKey] Registered \(bundleURL.path) (status=\(regStatus)), enabled \(enabledCount)/\(sources.count) input source(s) for \(kKeyKeyBundleID)")
    return regStatus == noErr ? 0 : 1
}

private func unregisterInputSource() -> Int32 {
    let sources = findKeyKeyInputSources()
    var disabledCount = 0
    for src in sources {
        if TISDisableInputSource(src) == noErr {
            disabledCount += 1
        }
    }
    print("[KeyKey] Disabled \(disabledCount)/\(sources.count) input source(s) for \(kKeyKeyBundleID)")
    return 0
}

// Entry point for KeyKey.app InputMethodKit server process (plus TIS installer CLI hooks)
let cliArgs = CommandLine.arguments
if cliArgs.contains("--register-input-source") {
    exit(registerAndEnableInputSource())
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
