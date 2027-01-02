import AppKit
import Carbon.HIToolbox
import Darwin
import Foundation
import InputMethodKit

// MARK: - Standalone Milestone-2 Platform Capability Guard Test Suite
//
// Covers CL-22 (`P-GUARD-01..04`) and static guard contracts. Every test injects
// fake symbol resolvers / TIS backends / pasteboard / workspace / sound / tooling
// probes so no live TIS, preferences, pasteboard, or LaunchServices state is mutated.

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

private final class DiagnosticCapture {
    private let lock = NSLock()
    private var storage: [String] = []
    func record(_ message: String) {
        lock.lock()
        storage.append(message)
        lock.unlock()
    }
    var messages: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
    var combined: String { messages.joined(separator: "\n") }
}

private let dummyHandlePointer = UnsafeMutableRawPointer(bitPattern: 0x1000)!
private let dummyCopySymbolPointer = UnsafeMutableRawPointer(bitPattern: 0x2000)!
private let dummyInvalidateSymbolPointer = UnsafeMutableRawPointer(bitPattern: 0x3000)!
private let dummySourcePointer = UnsafeMutableRawPointer(bitPattern: 0x4000)!

private final class FakeSymbolLookup: KeyKeySymbolLookup {
    var openResult: UnsafeMutableRawPointer?
    var symbolResults: [String: UnsafeMutableRawPointer?]
    var openCount = 0
    var closeCount = 0
    var requestedSymbols: [String] = []

    init(openResult: UnsafeMutableRawPointer? = dummyHandlePointer, symbolResults: [String: UnsafeMutableRawPointer?] = [:]) {
        self.openResult = openResult
        self.symbolResults = symbolResults
    }

    func openLibrary(atPath path: String) -> UnsafeMutableRawPointer? {
        openCount += 1
        return openResult
    }

    func resolveSymbol(in handle: UnsafeMutableRawPointer, symbol: String) -> UnsafeMutableRawPointer? {
        requestedSymbols.append(symbol)
        return symbolResults[symbol] ?? nil
    }

    func closeLibrary(_ handle: UnsafeMutableRawPointer) {
        closeCount += 1
    }
}

private final class FakePasteboardBackend: KeyKeyPasteboardBackend {
    var events: [String] = []
    var clearedNames: [String] = []
    var refreshCount = 0
    var invalidateCount = 0
    var copyCount = 0

    func clearPasteboard(named name: CFString) -> Bool {
        let nameString = name as String
        clearedNames.append(nameString)
        events.append("clear:\(nameString)")
        return true
    }

    func refreshInputSourceCaches() {
        refreshCount += 1
        events.append("refresh")
    }

    func invokeInvalidateAllEnabledInputSourceState(_ symbol: UnsafeMutableRawPointer) -> Bool {
        invalidateCount += 1
        events.append("invalidate")
        return true
    }

    func invokeCopySelectableInputSourcesInUIOrder(_ symbol: UnsafeMutableRawPointer) -> CFArray? {
        copyCount += 1
        events.append("copy")
        return nil
    }
}

private final class FakeTISBackend: KeyKeyTISBackend {
    let diagnostics: KeyKeyPlatformDiagnostics
    let capture: DiagnosticCapture

    var listOutcome = KeyKeyTISSourceListOutcome(sources: [], diagnostic: nil)
    var preferenceValues: [String: Any] = [:]
    var preferenceCalls: [String] = []
    var currentSource: KeyKeyTISSourceHandle?
    var registerStatus: KeyKeyTISStatus = .ok
    var enableStatus: KeyKeyTISStatus = .ok
    var selectStatus: KeyKeyTISStatus = .ok
    var disableStatus: KeyKeyTISStatus = .ok
    var deselectStatus: KeyKeyTISStatus = .ok
    var operations: [String] = []

    init(capture: DiagnosticCapture = DiagnosticCapture()) {
        self.capture = capture
        self.diagnostics = KeyKeyPlatformDiagnostics(logSink: { capture.record($0) })
    }

    func createInputSourceList(filter: CFDictionary?, includeAllInstalled: Bool) -> KeyKeyTISSourceListOutcome {
        return listOutcome
    }

    func propertyString(_ source: KeyKeyTISSourceHandle, _ key: CFString) -> String? {
        return nil
    }

    func propertyBool(_ source: KeyKeyTISSourceHandle, _ key: CFString) -> Bool {
        return false
    }

    func propertyURL(_ source: KeyKeyTISSourceHandle, _ key: CFString) -> URL? {
        return nil
    }

    func currentInputSource() -> KeyKeyTISSourceHandle? {
        return currentSource
    }

    func copyPreferenceValue(domain: String, key: String) -> Any? {
        let composite = "\(domain)|\(key)"
        preferenceCalls.append(composite)
        return preferenceValues[composite]
    }

    func registerInputSource(_ url: URL) -> KeyKeyTISStatus {
        operations.append("register")
        return registerStatus
    }

    func enableInputSource(_ source: KeyKeyTISSourceHandle) -> KeyKeyTISStatus {
        operations.append("enable")
        return enableStatus
    }

    func selectInputSource(_ source: KeyKeyTISSourceHandle) -> KeyKeyTISStatus {
        operations.append("select")
        return selectStatus
    }

    func disableInputSource(_ source: KeyKeyTISSourceHandle) -> KeyKeyTISStatus {
        operations.append("disable")
        return disableStatus
    }

    func deselectInputSource(_ source: KeyKeyTISSourceHandle) -> KeyKeyTISStatus {
        operations.append("deselect")
        return deselectStatus
    }
}

private final class FakeWorkspaceOpener: KeyKeyWorkspaceOpening {
    var openedURLs: [URL] = []
    var openedApplications: [URL] = []
    var openResult: Result<Void, Error> = .success(())
    var openApplicationResult: Result<Void, Error> = .success(())

    func open(_ url: URL) -> Result<Void, Error> {
        openedURLs.append(url)
        return openResult
    }

    func openApplication(
        at url: URL,
        configuration: NSWorkspace.OpenConfiguration,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        openedApplications.append(url)
        completion(openApplicationResult)
    }
}

private final class FakeSoundBeep: KeyKeySoundBeeping {
    var succeeds: Bool
    var calls = 0

    init(succeeds: Bool) {
        self.succeeds = succeeds
    }

    func beep() -> Bool {
        calls += 1
        return succeeds
    }
}

private final class FakePanelTarget: KeyKeyPanelLevelTarget {
    var events: [String] = []
    private var floatingValue = false
    private var levelValue: NSWindow.Level = .normal

    var isFloatingPanel: Bool {
        get { floatingValue }
        set {
            floatingValue = newValue
            events.append("isFloatingPanel=\(newValue)")
        }
    }

    var level: NSWindow.Level {
        get { levelValue }
        set {
            levelValue = newValue
            events.append("level=\(newValue.rawValue)")
        }
    }
}

// MARK: - P-GUARD-01: Symbol / Pasteboard Rebuild Guard

private func runGuard01() {
    // 1. dlopen failure -> unavailable, no pasteboard mutation, diagnostic.
    do {
        let capture = DiagnosticCapture()
        let lookup = FakeSymbolLookup(openResult: nil)
        let pasteboard = FakePasteboardBackend()
        let rebuilder = KeyKeyHIToolboxPasteboardRebuilder(
            lookup: lookup,
            pasteboard: pasteboard,
            diagnostics: KeyKeyPlatformDiagnostics(logSink: { capture.record($0) })
        )
        let result = rebuilder.rebuild()
        expect(!result.isAvailable,
               "P-GUARD-01: HIToolbox dlopen failure returns unavailable (reason=\(result.reason ?? "nil"))")
        expect(lookup.openCount == 1 && lookup.closeCount == 0,
               "P-GUARD-01: dlopen failure does not attempt to close a nil handle")
        expect(pasteboard.events.isEmpty && pasteboard.clearedNames.isEmpty && pasteboard.copyCount == 0,
               "P-GUARD-01: dlopen failure never clears or rebuilds existing pasteboards (events=\(pasteboard.events))")
        expect(capture.combined.contains("HIToolbox dlopen failed") && capture.combined.contains("keeping existing input source pasteboards"),
               "P-GUARD-01: dlopen failure records clear preservation diagnostic")
    }

    // 2. Missing copy symbol -> unavailable, no pasteboard mutation, handle closed.
    do {
        let capture = DiagnosticCapture()
        let lookup = FakeSymbolLookup(
            openResult: dummyHandlePointer,
            symbolResults: [
                KeyKeyHIToolboxProbe.copySelectableSourcesSymbol: nil,
                KeyKeyHIToolboxProbe.invalidateEnabledStateSymbol: dummyInvalidateSymbolPointer
            ]
        )
        let pasteboard = FakePasteboardBackend()
        let rebuilder = KeyKeyHIToolboxPasteboardRebuilder(
            lookup: lookup,
            pasteboard: pasteboard,
            diagnostics: KeyKeyPlatformDiagnostics(logSink: { capture.record($0) })
        )
        let result = rebuilder.rebuild()
        expect(!result.isAvailable && lookup.closeCount == 1,
               "P-GUARD-01: missing _TSMCopySelectableInputSourcesInUIOrder returns unavailable and closes handle")
        expect(pasteboard.events.isEmpty && pasteboard.clearedNames.isEmpty,
               "P-GUARD-01: missing copy symbol preserves pasteboards with zero clear/rebuild calls")
        expect(capture.combined.contains("_TSMCopySelectableInputSourcesInUIOrder unavailable")
               && capture.combined.contains("keeping existing input source pasteboards"),
               "P-GUARD-01: missing copy symbol records diagnostic naming the unavailable symbol")
    }

    // 3. Missing invalidation symbol -> unavailable, no pasteboard mutation, handle closed.
    do {
        let capture = DiagnosticCapture()
        let lookup = FakeSymbolLookup(
            openResult: dummyHandlePointer,
            symbolResults: [
                KeyKeyHIToolboxProbe.copySelectableSourcesSymbol: dummyCopySymbolPointer,
                KeyKeyHIToolboxProbe.invalidateEnabledStateSymbol: nil
            ]
        )
        let pasteboard = FakePasteboardBackend()
        let rebuilder = KeyKeyHIToolboxPasteboardRebuilder(
            lookup: lookup,
            pasteboard: pasteboard,
            diagnostics: KeyKeyPlatformDiagnostics(logSink: { capture.record($0) })
        )
        let result = rebuilder.rebuild()
        expect(!result.isAvailable && lookup.closeCount == 1,
               "P-GUARD-01: missing _InvalidateAllEnabledInputSourceState returns unavailable and closes handle")
        expect(pasteboard.events.isEmpty && pasteboard.clearedNames.isEmpty,
               "P-GUARD-01: missing invalidation symbol preserves pasteboards with zero clear/rebuild calls")
        expect(capture.combined.contains("_InvalidateAllEnabledInputSourceState unavailable")
               && capture.combined.contains("keeping existing input source pasteboards"),
               "P-GUARD-01: missing invalidation symbol records diagnostic naming the unavailable symbol")
    }

    // 4. Both symbols available -> ordered clear/invalidate/refresh/copy and handle closed.
    do {
        let capture = DiagnosticCapture()
        let lookup = FakeSymbolLookup(
            openResult: dummyHandlePointer,
            symbolResults: [
                KeyKeyHIToolboxProbe.copySelectableSourcesSymbol: dummyCopySymbolPointer,
                KeyKeyHIToolboxProbe.invalidateEnabledStateSymbol: dummyInvalidateSymbolPointer
            ]
        )
        let pasteboard = FakePasteboardBackend()
        let rebuilder = KeyKeyHIToolboxPasteboardRebuilder(
            lookup: lookup,
            pasteboard: pasteboard,
            diagnostics: KeyKeyPlatformDiagnostics(logSink: { capture.record($0) })
        )
        let result = rebuilder.rebuild()
        let expectedEvents = [
            "clear:AppleEnabledInputSourcesPasteboard",
            "clear:AppleInputSourcesInUIOrderPasteboard",
            "invalidate",
            "refresh",
            "copy"
        ]
        expect(result.isAvailable && lookup.closeCount == 1 && capture.messages.isEmpty,
               "P-GUARD-01: both private symbols resolved rebuilds pasteboards and closes handle")
        expect(pasteboard.events == expectedEvents,
               "P-GUARD-01: rebuild order clears both pasteboards, invalidates, refreshes caches, then copies UI order (events=\(pasteboard.events))")
    }
}

// MARK: - P-GUARD-02: Safe CFType Accessors, Preferences Parser, Discovery Fallback

private func rawPointer(_ object: AnyObject) -> UnsafeMutableRawPointer {
    return Unmanaged.passUnretained(object).toOpaque()
}

private func runGuard02(dataDir: String) {
    // 1. Safe CFType accessors with wrong/missing types.
    do {
        let capture = DiagnosticCapture()
        let diagnostics = KeyKeyPlatformDiagnostics(logSink: { capture.record($0) })
        let cfString = "com.example.input" as CFString
        let cfBoolTrue = kCFBooleanTrue as CFTypeRef
        let cfURL = URL(fileURLWithPath: "/tmp/KeyKeyTest.app") as CFURL
        let stringPtr = rawPointer(cfString)
        let boolPtr = rawPointer(cfBoolTrue)
        let urlPtr = rawPointer(cfURL)

        if case .value(let value) = KeyKeyTISPropertyAccessor.stringResult(from: stringPtr) {
            expect(value == "com.example.input",
                   "P-GUARD-02: CFString accessor returns valid bridged string")
        } else {
            expect(false, "P-GUARD-02: CFString accessor returns value for CFString")
        }
        let stringAccessorRejectedBool: Bool
        if case .malformed = KeyKeyTISPropertyAccessor.stringResult(from: boolPtr, propertyName: "Bundle ID") {
            stringAccessorRejectedBool = true
        } else {
            stringAccessorRejectedBool = false
        }
        expect(stringAccessorRejectedBool, "P-GUARD-02: string accessor flags CFBoolean as typed malformed")
        let wrongString = KeyKeyTISPropertyAccessor.string(
            from: boolPtr, propertyName: "Bundle ID", diagnostics: diagnostics
        )
        expect(wrongString == nil, "P-GUARD-02: wrong-type string property returns nil without crash")

        let boolAccessorRejectedString: Bool
        if case .malformed = KeyKeyTISPropertyAccessor.boolResult(from: stringPtr, propertyName: "IsEnabled") {
            boolAccessorRejectedString = true
        } else {
            boolAccessorRejectedString = false
        }
        expect(boolAccessorRejectedString, "P-GUARD-02: bool accessor flags CFString as typed malformed")
        expect(KeyKeyTISPropertyAccessor.bool(from: stringPtr, propertyName: "IsEnabled", diagnostics: diagnostics) == false,
               "P-GUARD-02: wrong-type boolean property falls back to false")
        expect(KeyKeyTISPropertyAccessor.bool(from: boolPtr, propertyName: "IsEnabled") == true,
               "P-GUARD-02: valid CFBoolean true bridges correctly")

        if case .value(let value) = KeyKeyTISPropertyAccessor.urlResult(from: urlPtr) {
            expect(value.path == "/tmp/KeyKeyTest.app",
                   "P-GUARD-02: CFURL accessor returns valid bridged URL")
        } else {
            expect(false, "P-GUARD-02: CFURL accessor returns value for CFURL")
        }
        expect(KeyKeyTISPropertyAccessor.url(from: stringPtr, propertyName: "IconURL", diagnostics: diagnostics) == nil,
               "P-GUARD-02: wrong-type URL property returns nil")

        if case .missing = KeyKeyTISPropertyAccessor.stringResult(from: nil),
           case .missing = KeyKeyTISPropertyAccessor.boolResult(from: nil),
           case .missing = KeyKeyTISPropertyAccessor.urlResult(from: nil) {
            expect(KeyKeyTISPropertyAccessor.string(from: nil) == nil
                   && KeyKeyTISPropertyAccessor.bool(from: nil) == false
                   && KeyKeyTISPropertyAccessor.url(from: nil) == nil,
                   "P-GUARD-02: nil raw property pointers return safe nil/false fallbacks")
        } else {
            expect(false, "P-GUARD-02: nil raw property pointers report .missing")
        }

        let emptyString = "" as CFString
        if case .value(let value) = KeyKeyTISPropertyAccessor.stringResult(from: rawPointer(emptyString)) {
            expect(value.isEmpty, "P-GUARD-02: empty CFString bridges to empty string safely")
        } else {
            expect(false, "P-GUARD-02: empty CFString is a valid string value")
        }
        expect(KeyKeyTISPropertyAccessor.bool(from: rawPointer(emptyString), propertyName: "IsSelected") == false,
               "P-GUARD-02: empty CFString passed to boolean accessor returns false")
        expect(capture.combined.contains("expected CFString")
               && capture.combined.contains("expected CFBoolean")
               && capture.combined.contains("expected CFURL")
               && capture.combined.contains("using false fallback"),
               "P-GUARD-02: wrong CFType values record typed malformed diagnostics")
    }

    // 2. Pure preferences parser malformed/valid shapes.
    do {
        let target = "com.keithli.inputmethod.KeyKey"
        let enabledEntry: [String: Any] = ["Bundle ID": target]
        let modeSpecificEntry: [String: Any] = ["Bundle ID": target, "Input Mode": "ABC"]
        let otherEntry: [String: Any] = ["Bundle ID": "com.example.other"]

        expect(KeyKeyTISPreferencesParser.parseEnabledEntries(nil, targetBundleID: target) == .disabled
               && !KeyKeyTISPreferencesParser.enabledEntryFound(rawAny: nil, targetBundleID: target),
               "P-GUARD-02: missing prefs value is safely disabled (not malformed/enabled)")
        expect(KeyKeyTISPreferencesParser.parseEnabledEntries([enabledEntry] as Any, targetBundleID: target) == .enabled,
               "P-GUARD-02: valid enabled dictionary array returns .enabled")
        expect(KeyKeyTISPreferencesParser.parseEnabledEntries([otherEntry] as Any, targetBundleID: target) == .disabled,
               "P-GUARD-02: valid array without target bundle returns .disabled")
        expect(KeyKeyTISPreferencesParser.parseEnabledEntries([modeSpecificEntry] as Any, targetBundleID: target) == .disabled,
               "P-GUARD-02: mode-specific entry with Input Mode is not mistaken for single-source enabled entry")
        let emptyEntryDict: [String: Any] = [:]
        expect(KeyKeyTISPreferencesParser.parseEnabledEntries([emptyEntryDict] as Any, targetBundleID: target) == .disabled
               && KeyKeyTISPreferencesParser.parseEnabledEntries([Any](), targetBundleID: target) == .disabled,
               "P-GUARD-02: empty array/entry dictionary returns disabled without crash")

        let dictRaw: Any = enabledEntry
        let stringRaw: Any = "not-an-array"
        let numberRaw: Any = 42
        let mixedRaw: Any = [enabledEntry, "not-a-dict"]
        let nullEntryRaw: Any = [NSNull()]
        let nonStringBundleRaw: Any = [["Bundle ID": 123]]
        let nonStringModeRaw: Any = [["Bundle ID": target, "Input Mode": 42]]

        let malformedCases: [(String, Any)] = [
            ("top-level dictionary", dictRaw),
            ("top-level string", stringRaw),
            ("top-level number", numberRaw),
            ("mixed dictionary/string array", mixedRaw),
            ("NSNull entry", nullEntryRaw),
            ("non-string Bundle ID", nonStringBundleRaw),
            ("non-string Input Mode", nonStringModeRaw)
        ]
        var allMalformedAndSafe = true
        for (label, raw) in malformedCases {
            let decision = KeyKeyTISPreferencesParser.parseEnabledEntries(raw, targetBundleID: target)
            guard case .malformed(let reason) = decision,
                  !reason.isEmpty,
                  !decision.isEnabled,
                  !KeyKeyTISPreferencesParser.enabledEntryFound(rawAny: raw, targetBundleID: target) else {
                allMalformedAndSafe = false
                print("[NOTE] P-GUARD-02 unexpected decision for \(label): \(decision)")
                continue
            }
        }
        expect(allMalformedAndSafe,
               "P-GUARD-02: nil/dict/string/number/non-dict arrays produce typed .malformed and are treated as not enabled")
    }

    // 3. Malformed preference domain values from injected backend -> false + diagnostic.
    do {
        let fake = FakeTISBackend()
        fake.preferenceValues["com.apple.inputsources|AppleEnabledThirdPartyInputSources"] = "corrupt"
        fake.preferenceValues["com.apple.HIToolbox|AppleEnabledInputSources"] = ["bad-shape"]
        let enabled = KeyKeyTISInputSources.isInEnabledInputSourcePrefs(targetBundleID: "com.test", backend: fake)
        expect(enabled == false, "P-GUARD-02: malformed preference domains return not-enabled from backend")
        expect(fake.capture.combined.contains("malformed") && fake.capture.combined.contains("treating as not enabled"),
               "P-GUARD-02: malformed preference domains record clear diagnostics")
        expect(fake.preferenceCalls.count == 2,
               "P-GUARD-02: enabled-input-source check consults both inputsources and HIToolbox domains")
    }

    // 4. Source discovery empty/unavailable fallback.
    do {
        let fake = FakeTISBackend()
        fake.listOutcome = KeyKeyTISSourceListOutcome(
            sources: [],
            diagnostic: "TISCreateInputSourceList returned unavailable list; using empty source list fallback"
        )
        let sources = KeyKeyTISInputSources.findSources(
            preferredBundleURL: nil,
            includeAllInstalled: true,
            backend: fake
        )
        expect(sources.isEmpty,
               "P-GUARD-02: unavailable TIS input source list falls back to empty array")
        expect(fake.capture.combined.contains("TISCreateInputSourceList returned unavailable list"),
               "P-GUARD-02: unavailable TIS input source list records diagnostic")
    }
    do {
        let fake = FakeTISBackend()
        fake.listOutcome = KeyKeyTISSourceListOutcome(
            sources: [],
            diagnostic: "TISCreateInputSourceList returned empty list; using empty source list fallback"
        )
        let sources = KeyKeyTISInputSources.findSources(
            preferredBundleURL: nil,
            includeAllInstalled: true,
            backend: fake
        )
        expect(sources.isEmpty && fake.capture.combined.contains("returned empty list"),
               "P-GUARD-02: empty TIS input source list falls back to empty array with diagnostic")
    }
}

// MARK: - P-GUARD-03: TIS Statuses & Cache/Lsregister Tool Guards

private func runGuard03() {
    // 1. Typed status mapping.
    do {
        expect(KeyKeyTISStatus(osStatus: noErr) == .ok
               && KeyKeyTISStatus(osStatus: -50) == .osStatus(-50)
               && KeyKeyTISStatus.ok.rawOSStatus == noErr
               && KeyKeyTISStatus.notFound.rawOSStatus == -50
               && KeyKeyTISStatus.osStatus(-1234).rawOSStatus == -1234
               && KeyKeyTISStatus.unavailable.rawOSStatus == -1,
               "P-GUARD-03: KeyKeyTISStatus maps noErr/non-zero/notFound/unavailable to typed statuses")
        expect(KeyKeyTISStatus.osStatus(-50).description.contains("-50")
               && KeyKeyTISStatus.osStatus(-50).diagnosticText.contains("-50")
               && !KeyKeyTISStatus.notEnableCapable.diagnosticText.isEmpty
               && !KeyKeyTISStatus.notSelectCapable.diagnosticText.isEmpty,
               "P-GUARD-03: typed TIS statuses expose readable diagnostic text")
    }

    // 2. Injected backend non-zero statuses for register/enable/select/unregister/disable/deselect.
    do {
        let fake = FakeTISBackend()
        fake.registerStatus = .osStatus(-50)
        fake.enableStatus = .osStatus(-1)
        fake.selectStatus = .notSelectCapable
        fake.disableStatus = .osStatus(-61)
        fake.deselectStatus = .unavailable
        let handle = KeyKeyTISSourceHandle(pointer: dummySourcePointer)

        let reg = KeyKeyTISActionExecutor.register(url: URL(fileURLWithPath: "/tmp/KeyKeyTest.app"), backend: fake)
        let en = KeyKeyTISActionExecutor.enable(handle, backend: fake)
        let sel = KeyKeyTISActionExecutor.select(handle, backend: fake)
        let dis = KeyKeyTISActionExecutor.disable(handle, backend: fake)
        let des = KeyKeyTISActionExecutor.deselect(handle, backend: fake)

        expect(reg == .osStatus(-50) && en == .osStatus(-1) && sel == .notSelectCapable
               && dis == .osStatus(-61) && des == .unavailable,
               "P-GUARD-03: injected TIS register/enable/select/disable/deselect non-zero statuses surface typed results")
        expect(fake.operations == ["register", "enable", "select", "disable", "deselect"],
               "P-GUARD-03: action executor dispatches each operation exactly once to injected backend")
        let diagnostics = fake.capture.combined
        expect(diagnostics.contains("TISRegisterInputSource failed")
               && diagnostics.contains("TISEnableInputSource failed")
               && diagnostics.contains("TISSelectInputSource failed")
               && diagnostics.contains("TISDisableInputSource failed")
               && diagnostics.contains("TISDeselectInputSource failed"),
               "P-GUARD-03: every TIS status failure records an operation-specific diagnostic")
        expect(fake.capture.messages.count == 5,
               "P-GUARD-03: one diagnostic recorded per failed TIS operation (count=\(fake.capture.messages.count))")
    }

    // 3. Static register/disable wrappers route through backend and surface non-zero status.
    do {
        let fake = FakeTISBackend()
        fake.registerStatus = .osStatus(-50)
        fake.disableStatus = .osStatus(-61)
        let previous = KeyKeyTISInputSources.backend
        KeyKeyTISInputSources.backend = fake
        defer { KeyKeyTISInputSources.backend = previous }
        let registerStatus = KeyKeyTISInputSources.registerInputSource(URL(fileURLWithPath: "/tmp/KeyKeyTest.app"))
        let disableStatus = KeyKeyTISInputSources.disableInputSource(
            KeyKeyTISSourceHandle(pointer: dummySourcePointer),
            backend: fake
        )
        expect(registerStatus == .osStatus(-50) && disableStatus == .osStatus(-61),
               "P-GUARD-03: KeyKeyTISInputSources register/disable wrappers propagate typed non-zero statuses")
        expect(fake.capture.combined.contains("TISRegisterInputSource failed"),
               "P-GUARD-03: register wrapper diagnostic recorded via injected backend")
    }

    // 4. Cache flush guarded path validation and scoped deletion.
    do {
        let capture = DiagnosticCapture()
        var listedPath: String?
        var removedPaths: [String] = []
        let tooling = KeyKeyPlatformTooling(
            cacheDirectoryProvider: { "/tmp/outside-guard" },
            listDirectory: { path in
                listedPath = path
                return ["com.apple.IntlDataCache.le.fake"]
            },
            isDirectory: { _ in false },
            isExecutableFile: { _ in false },
            runTool: { _, _ in 0 },
            removeFile: { path in
                removedPaths.append(path)
                return true
            },
            diagnostics: KeyKeyPlatformDiagnostics(logSink: { capture.record($0) })
        )
        let outcome = tooling.flushIntlDataCache()
        expect(outcome.isSkipped && listedPath == nil && removedPaths.isEmpty,
               "P-GUARD-03: cache path outside /var/folders is skipped with no enumeration or deletion")
        expect(capture.combined.contains("/var/folders guard"),
               "P-GUARD-03: invalid cache path records clear guard diagnostic")

        let traversalTooling = KeyKeyPlatformTooling(
            cacheDirectoryProvider: { "/var/folders/../etc" },
            listDirectory: { _ in ["com.apple.IntlDataCache.le.bad"] },
            isDirectory: { _ in false },
            isExecutableFile: { _ in true },
            runTool: { _, _ in 0 },
            removeFile: { _ in
                removedPaths.append("traversal")
                return true
            },
            diagnostics: KeyKeyPlatformDiagnostics(logSink: { _ in })
        )
        expect(traversalTooling.flushIntlDataCache().isSkipped && removedPaths.isEmpty,
               "P-GUARD-03: traversal-shaped cache path is rejected before any broad delete")

        let nilDirTooling = KeyKeyPlatformTooling(
            cacheDirectoryProvider: { nil },
            listDirectory: { _ in listedPath = "nil-dir"; return [] },
            isDirectory: { _ in false },
            isExecutableFile: { _ in false },
            runTool: { _, _ in 0 },
            removeFile: { _ in removedPaths.append("nil"); return true },
            diagnostics: KeyKeyPlatformDiagnostics(logSink: { capture.record($0) })
        )
        expect(nilDirTooling.flushIntlDataCache().isSkipped && removedPaths.isEmpty,
               "P-GUARD-03: unavailable DARWIN_USER_CACHE_DIR skips cache flush safely")
    }
    do {
        let capture = DiagnosticCapture()
        let cacheDir = "/var/folders/aa/bb/T"
        let containerDir = cacheDir + "/container"
        var removedPaths: [String] = []
        let tooling = KeyKeyPlatformTooling(
            cacheDirectoryProvider: { cacheDir },
            listDirectory: { path in
                if path == cacheDir {
                    return ["com.apple.IntlDataCache.le.top", "otherfile", "container"]
                }
                if path == containerDir {
                    return ["com.apple.IntlDataCache.le.inner", "keep"]
                }
                return nil
            },
            isDirectory: { path in path == containerDir },
            isExecutableFile: { _ in false },
            runTool: { _, _ in 0 },
            removeFile: { path in
                removedPaths.append(path)
                return true
            },
            diagnostics: KeyKeyPlatformDiagnostics(logSink: { capture.record($0) })
        )
        let outcome = tooling.flushIntlDataCache()
        let expectedRemoved = [
            cacheDir + "/com.apple.IntlDataCache.le.top",
            containerDir + "/com.apple.IntlDataCache.le.inner"
        ]
        expect(outcome == .completed(detail: "removed 2 IntlDataCache file(s)") && removedPaths == expectedRemoved,
               "P-GUARD-03: valid /var/folders cache path removes only matching IntlDataCache files (removed=\(removedPaths))")
        expect(!removedPaths.contains(containerDir) && !removedPaths.contains(cacheDir + "/otherfile")
               && !removedPaths.contains(containerDir + "/keep"),
               "P-GUARD-03: cache flush never removes unrelated files or directories")
        expect(capture.messages.isEmpty,
               "P-GUARD-03: successful scoped cache flush emits no degradation diagnostics")
    }

    // 5. lsregister absence/failure and generic tool probe.
    do {
        let capture = DiagnosticCapture()
        var runCalls: [String] = []
        let missingTooling = KeyKeyPlatformTooling(
            cacheDirectoryProvider: { nil },
            listDirectory: { _ in nil },
            isDirectory: { _ in false },
            isExecutableFile: { _ in false },
            runTool: { path, _ in
                runCalls.append(path)
                return 0
            },
            removeFile: { _ in false },
            diagnostics: KeyKeyPlatformDiagnostics(logSink: { capture.record($0) })
        )
        let skipped = missingTooling.registerAppWithLaunchServices(appPath: "/tmp/KeyKey.app")
        expect(skipped.isSkipped && runCalls.isEmpty,
               "P-GUARD-03: missing lsregister skips with notice and never invokes tool")
        expect(capture.combined.contains("lsregister unavailable"),
               "P-GUARD-03: missing lsregister records skip notice naming the tool")

        let failingCapture = DiagnosticCapture()
        var invokeArgs: [[String]] = []
        let failingTooling = KeyKeyPlatformTooling(
            cacheDirectoryProvider: { nil },
            listDirectory: { _ in nil },
            isDirectory: { _ in false },
            isExecutableFile: { _ in true },
            runTool: { _, args in
                invokeArgs.append(args)
                return 1
            },
            removeFile: { _ in false },
            diagnostics: KeyKeyPlatformDiagnostics(logSink: { failingCapture.record($0) })
        )
        let failed = failingTooling.registerAppWithLaunchServices(appPath: "/tmp/KeyKey.app")
        if case .failed(let reason) = failed {
            expect(reason.contains("lsregister registration returned 1"),
                   "P-GUARD-03: failing lsregister reports failure reason")
        } else {
            expect(false, "P-GUARD-03: failing lsregister returns .failed outcome")
        }
        expect(invokeArgs == [["-f", "-R", "-trusted", "/tmp/KeyKey.app"]],
               "P-GUARD-03: lsregister failure still invokes expected registration arguments once")
        expect(failingCapture.combined.contains("lsregister registration returned 1"),
               "P-GUARD-03: lsregister failure records diagnostic and continues")

        let genericSkipped = missingTooling.runToolIfAvailable("/usr/bin/missing-tool", arguments: ["-x"], operation: "Cache probe")
        expect(genericSkipped.isSkipped && runCalls.isEmpty
               && capture.combined.contains("Cache probe: tool unavailable"),
               "P-GUARD-03: generic missing tool probe skips without running tool and records notice")
    }
}

// MARK: - P-GUARD-04: Workspace / Beep / Badge / Panel / Future Availability

private func makeKeyEvent(characters: String, keyCode: UInt16) -> NSEvent {
    return NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: [],
        timestamp: ProcessInfo.processInfo.systemUptime,
        windowNumber: 0,
        context: nil,
        characters: characters,
        charactersIgnoringModifiers: characters,
        isARepeat: false,
        keyCode: keyCode
    )!
}

private final class TestIMKClient: NSObject, IMKTextInput {
    var committed: String = ""
    var markedText: String = ""

    func insertText(_ string: Any!, replacementRange: NSRange) {
        if let s = string as? String { committed += s }
        else if let a = string as? NSAttributedString { committed += a.string }
        markedText = ""
    }

    func setMarkedText(_ string: Any!, selectionRange: NSRange, replacementRange: NSRange) {
        if let s = string as? String { markedText = s }
        else if let a = string as? NSAttributedString { markedText = a.string }
        else { markedText = "" }
    }

    func selectedRange() -> NSRange { NSRange(location: (committed as NSString).length, length: 0) }
    func markedRange() -> NSRange {
        let len = (markedText as NSString).length
        return len > 0 ? NSRange(location: (committed as NSString).length, length: len) : NSRange(location: NSNotFound, length: 0)
    }
    func attributedSubstring(from range: NSRange) -> NSAttributedString! { NSAttributedString(string: "") }
    func length() -> Int { (committed as NSString).length }
    func characterIndex(for point: NSPoint, tracking mappingMode: IMKLocationToOffsetMappingMode, inMarkedRange: UnsafeMutablePointer<ObjCBool>!) -> Int { 0 }
    func attributes(forCharacterIndex index: Int, lineHeightRectangle lineRect: UnsafeMutablePointer<NSRect>!) -> [AnyHashable: Any]! {
        if let lineRect = lineRect { lineRect.pointee = NSRect(x: 320, y: 420, width: 2, height: 18) }
        return [:]
    }
    func validAttributesForMarkedText() -> [Any]! { [] }
    func overrideKeyboard(withKeyboardNamed keyboardUniqueName: String!) {}
    func selectMode(_ modeIdentifier: String!) {}
    func supportsUnicode() -> Bool { true }
    func bundleIdentifier() -> String! { "com.apple.TextEdit" }
    func windowLevel() -> CGWindowLevel { CGWindowLevel(NSWindow.Level.normal.rawValue) }
    func supportsProperty(_ property: TSMDocumentPropertyTag) -> Bool { false }
    func uniqueClientIdentifierString() -> String! { "TestIMKClient" }
    func string(from range: NSRange, actualRange: NSRangePointer!) -> String! { "" }
    func firstRect(forCharacterRange aRange: NSRange, actualRange: NSRangePointer!) -> NSRect {
        return NSRect(x: 320, y: 420, width: 2, height: 18)
    }
}

private func runGuard04(dataDir: String) {
    // 1. Workspace opener failure mapping + caller guidance.
    do {
        let failure = KeyKeyWorkspaceOpenError.openApplicationFailed(url: "/tmp/KeyKeyPreferences.app", reason: "simulated launch denial")
        let capture = DiagnosticCapture()
        let delegate = KeyKeyAppDelegate()
        delegate.platformDiagnostics = KeyKeyPlatformDiagnostics(logSink: { capture.record($0) })
        let fake = FakeWorkspaceOpener()
        fake.openApplicationResult = .failure(failure)
        delegate.workspaceOpener = fake
        delegate.launchPreferencesApp(tab: nil)
        expect(fake.openedApplications.count == 1
               && fake.openedApplications.first?.path.hasSuffix("KeyKeyPreferences.app") == true,
               "P-GUARD-04: AppDelegate routes Preferences launch through injected workspace opener")
        expect(capture.combined.contains("Failed to open KeyKeyPreferences.app")
               && capture.combined.contains("Contents/SharedSupport")
               && capture.combined.contains("simulated launch denial"),
               "P-GUARD-04: failing workspace opener logs actionable user guidance")

        let directCapture = DiagnosticCapture()
        let fakeOpen = FakeWorkspaceOpener()
        fakeOpen.openResult = .failure(KeyKeyWorkspaceOpenError.openFailed(url: "file:///tmp/example"))
        let result = fakeOpen.open(URL(fileURLWithPath: "/tmp/example"))
        if case .failure(let error) = result {
            directCapture.record(error.localizedDescription)
        }
        expect(directCapture.combined.contains("NSWorkspace.open returned false")
               && fakeOpen.openedURLs.map(\.path) == ["/tmp/example"],
               "P-GUARD-04: KeyKeyWorkspaceOpening.open failure returns typed Result failure")
        expect(failure.errorDescription?.contains("simulated launch denial") == true
               && KeyKeyWorkspaceOpenError.noRunningApplication(url: "/tmp/x").errorDescription?.contains("no running application") == true,
               "P-GUARD-04: workspace open errors provide localized descriptions")
    }

    // 2. Sound beep failure diagnostic + typing outcome unchanged.
    do {
        let capture = DiagnosticCapture()
        let controller = KeyKeyInputController(server: nil, delegate: nil, client: nil)!
        controller.platformDiagnostics = KeyKeyPlatformDiagnostics(logSink: { capture.record($0) })
        let failingBeep = FakeSoundBeep(succeeds: false)
        controller.soundBeeping = failingBeep
        controller.performErrorBeepIfNeeded(snapshotBeep: true, appearance: KeyKeyAppearanceSettings())
        expect(failingBeep.calls == 1
               && capture.combined.contains("Typing error beep unavailable")
               && capture.combined.contains("continuing without sound"),
               "P-GUARD-04: failing injected beep records degradation without throwing")

        let silentBeep = FakeSoundBeep(succeeds: false)
        controller.soundBeeping = silentBeep
        controller.performErrorBeepIfNeeded(snapshotBeep: false, appearance: KeyKeyAppearanceSettings())
        expect(silentBeep.calls == 0,
               "P-GUARD-04: beep guard does not call beeper when snapshot requests no beep")

        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let prevDelegate = NSApp.delegate
        let userDir = KeyKeyTestIsolation.makeDirectory(prefix: "KeyKeyM2PlatformGuardUser")
        defer {
            KeyKeyTestIsolation.remove(userDir)
            NSApp.delegate = prevDelegate
        }
        let runtime = KeyKeyRuntime(dataDir: dataDir, userDir: userDir, localeOverride: "zh_HK")
        expect(runtime.isInitialized, "P-GUARD-04: runtime initializes in isolated guard test root")
        expect(runtime.setPrimaryInputMethod("Generic-Relaxhk-cin"),
               "P-GUARD-04: RelaxHK input method selected for beep-producing dead-key fixture")
        let testApp = KeyKeyAppDelegate()
        testApp.runtime = runtime
        let idle = runtime.createSession()
        idle.activate()
        testApp.idleSession = idle
        NSApp.delegate = testApp
        defer { idle.deactivate() }

        let failingController = KeyKeyInputController(server: nil, delegate: nil, client: nil)!
        let controlController = KeyKeyInputController(server: nil, delegate: nil, client: nil)!
        failingController.isSecureInputActive = { false }
        controlController.isSecureInputActive = { false }
        let typingFailingBeep = FakeSoundBeep(succeeds: false)
        let typingControlBeep = FakeSoundBeep(succeeds: true)
        failingController.soundBeeping = typingFailingBeep
        controlController.soundBeeping = typingControlBeep
        let failingClient = TestIMKClient()
        let controlClient = TestIMKClient()
        failingController.activateServer(failingClient)
        controlController.activateServer(controlClient)
        // Idle RelaxHK dead key 'q' produces a snapshot beep on a beep-producing input path.
        let eventA = makeKeyEvent(characters: "q", keyCode: 0x0C)
        let eventB = makeKeyEvent(characters: "q", keyCode: 0x0C)
        let outcomeA = failingController.handle(eventA, client: failingClient)
        let outcomeB = controlController.handle(eventB, client: controlClient)
        expect(typingFailingBeep.calls > 0 && typingControlBeep.calls > 0,
               "P-GUARD-04: beep-producing input records a call on both failing/control beepers (\(typingFailingBeep.calls)/\(typingControlBeep.calls))")
        expect(outcomeA == outcomeB && typingFailingBeep.calls == typingControlBeep.calls
               && failingClient.committed == controlClient.committed
               && failingClient.markedText == controlClient.markedText,
               "P-GUARD-04: typing outcome is unchanged with failing/disabled beep (handled=\(outcomeA)/\(outcomeB), beeps=\(typingFailingBeep.calls)/\(typingControlBeep.calls), committed='\(failingClient.committed)'/'\(controlClient.committed)', marked='\(failingClient.markedText)'/'\(controlClient.markedText)')")

        // 3. Menu badge unsupported -> no badge but menu item remains functional.
        let badgeCapture = DiagnosticCapture()
        failingController.platformDiagnostics = KeyKeyPlatformDiagnostics(logSink: { badgeCapture.record($0) })
        failingController.menuBadgeSupport = KeyKeyMenuBadgeSupport(
            availabilityCheck: { false },
            selectorProbe: { true }
        )
        let menu = failingController.menu() ?? NSMenu()
        let imItems = menu.items.filter { $0.representedObject is String }
        if let first = imItems.first {
            if #available(macOS 14.0, *) {
                expect(first.badge == nil,
                       "P-GUARD-04: unsupported menu badge leaves NSMenuItem.badge unset")
            } else {
                expect(!KeyKeyMenuBadgeSupport.systemAvailability(),
                       "P-GUARD-04: pre-macOS 14 host reports unavailable badge API")
            }
            expect(!first.title.isEmpty && first.action != nil && first.target != nil && first.tag >= KeyKeyInputController.imMenuTagBase,
                   "P-GUARD-04: menu item stays functional (title/action/target/tag) without badge (title='\(first.title)')")
            expect(badgeCapture.combined.contains("NSMenuItem badge unsupported"),
                   "P-GUARD-04: unsupported menu badge records diagnostic")
        } else {
            expect(false, "P-GUARD-04: controller.menu() builds input-method menu items")
        }
        expect(KeyKeyMenuBadgeSupport.shouldApplyBadge(availability: true, selectorAvailable: false) == false
               && KeyKeyMenuBadgeSupport.shouldApplyBadge(availability: false, selectorAvailable: true) == false
               && KeyKeyMenuBadgeSupport.shouldApplyBadge(availability: true, selectorAvailable: true) == true,
               "P-GUARD-04: badge probe requires both runtime availability and selector presence")

        let item = NSMenuItem(title: "Probe", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        let supportedCapture = DiagnosticCapture()
        let unsupportedSupport = KeyKeyMenuBadgeSupport(
            availabilityCheck: { true },
            selectorProbe: { false }
        )
        let applied = unsupportedSupport.applyBadge(
            "拼",
            to: item,
            diagnostics: KeyKeyPlatformDiagnostics(logSink: { supportedCapture.record($0) })
        )
        if #available(macOS 14.0, *) {
            expect(!applied && item.badge == nil && supportedCapture.combined.contains("omitting badge"),
                   "P-GUARD-04: selector-missing probe omits badge while keeping menu item object intact")
        } else {
            expect(!applied && supportedCapture.combined.contains("omitting badge"),
                   "P-GUARD-04: selector-missing probe omits badge on older runtime")
        }
        expect(item.action != nil && item.title == "Probe",
               "P-GUARD-04: badge omission leaves menu item action/title untouched")
    }

    // 4. Panel level ordering & invalid/future level fallback.
    do {
        let capture = DiagnosticCapture()
        let target = FakePanelTarget()
        let result = KeyKeyPanelLevelSupport.apply(
            to: target,
            preferred: .statusBar,
            diagnostics: KeyKeyPlatformDiagnostics(logSink: { capture.record($0) })
        )
        expect(result == .statusBar && target.level == .statusBar,
               "P-GUARD-04: panel helper applies .statusBar when available")
        expect(target.events == ["isFloatingPanel=true", "level=\(NSWindow.Level.statusBar.rawValue)"],
               "P-GUARD-04: panel helper sets isFloatingPanel=true BEFORE assigning level (events=\(target.events))")
        expect(capture.messages.isEmpty,
               "P-GUARD-04: available statusBar level emits no fallback diagnostic")

        let fallbackCapture = DiagnosticCapture()
        let fallbackTarget = FakePanelTarget()
        let fallbackResult = KeyKeyPanelLevelSupport.apply(
            to: fallbackTarget,
            preferred: .statusBar,
            capabilities: KeyKeyPanelLevelCapabilities(
                isFloatingPanelAvailable: true,
                statusBarLevelAvailable: false
            ),
            diagnostics: KeyKeyPlatformDiagnostics(logSink: { fallbackCapture.record($0) })
        )
        expect(fallbackResult == .floating && fallbackTarget.level == .floating,
               "P-GUARD-04: unavailable statusBar level falls back to .floating")
        expect(fallbackTarget.events == ["isFloatingPanel=true", "level=\(NSWindow.Level.floating.rawValue)"],
               "P-GUARD-04: fallback preserves isFloatingPanel-before-level ordering")
        expect(fallbackCapture.combined.contains("falling back to .floating"),
               "P-GUARD-04: panel level fallback records diagnostic")

        expect(KeyKeyPanelLevel.resolve(rawValue: NSWindow.Level.statusBar.rawValue) == .statusBar
               && KeyKeyPanelLevel.resolve(rawValue: nil) == .floating
               && KeyKeyPanelLevel.resolve(rawValue: -1) == .floating
               && KeyKeyPanelLevel.resolve(rawValue: 99_999) == .floating
               && KeyKeyPanelLevel.resolve(rawValue: 0) == .floating,
               "P-GUARD-04: unknown/future/invalid raw panel levels fall back to .floating")

        // Probe-and-fallback with future/unknown OS capability combinations.
        expect(KeyKeyMenuBadgeSupport.shouldApplyBadge(availability: false, selectorAvailable: false) == false
               && KeyKeyPanelLevelSupport.resolve(
                    preferred: .statusBar,
                    capabilities: KeyKeyPanelLevelCapabilities(
                        isFloatingPanelAvailable: false,
                        statusBarLevelAvailable: true
                    )
               ) == .init(level: .floating, usedFallback: true),
               "P-GUARD-04: future/unknown capability probes degrade to safe fallback instead of hard failure")
    }
}

// MARK: - Static Guard Checks

private func runStaticGuardChecks() {
    let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
    func read(_ rel: String) -> String {
        return (try? String(contentsOf: repoRoot.appendingPathComponent(rel), encoding: .utf8)) ?? ""
    }
    let appDelegate = read("MacOS/IME/AppDelegate.swift")
    let inputController = read("MacOS/IME/KeyKeyInputController.swift")
    let floatingPanel = read("MacOS/IME/FloatingBarPanel.swift")
    let guards = read("MacOS/Shared/KeyKeyPlatformGuards.swift")

    expect(!appDelegate.isEmpty && !inputController.isEmpty && !floatingPanel.isEmpty && !guards.isEmpty,
           "P-GUARD-STATIC: all platform guard call-site sources are readable")

    let guardedSourceFiles = [
        ("AppDelegate.swift", appDelegate),
        ("KeyKeyInputController.swift", inputController)
    ]
    var noUnguardedForceCasts = true
    var noInlineSymbolLoading = true
    let typedCFForceCastPatterns = [
        "Unmanaged<CFString>",
        "Unmanaged<CFBoolean>",
        "Unmanaged<CFURL>"
    ]
    for (name, source) in guardedSourceFiles {
        if source.contains("takeUnretainedValue") || source.contains("TISGetInputSourceProperty") {
            noUnguardedForceCasts = false
            print("[NOTE] P-GUARD-STATIC unguarded CF access remains in \(name)")
        }
        for pattern in typedCFForceCastPatterns where source.contains(pattern) {
            noUnguardedForceCasts = false
            print("[NOTE] P-GUARD-STATIC typed CF force cast \(pattern) remains in \(name)")
        }
        if source.contains("dlopen(") || source.contains("dlsym(")
            || source.contains("_TSMCopySelectableInputSourcesInUIOrder")
            || source.contains("_InvalidateAllEnabledInputSourceState") {
            noInlineSymbolLoading = false
            print("[NOTE] P-GUARD-STATIC inline HIToolbox symbol access remains in \(name)")
        }
    }
    expect(noUnguardedForceCasts,
           "P-GUARD-STATIC: AppDelegate/InputController contain no unguarded TIS CF force casts or takeUnretainedValue")
    expect(noInlineSymbolLoading,
           "P-GUARD-STATIC: private HIToolbox symbols and dlopen/dlsym live only in KeyKeyPlatformGuards probe")

    expect(guards.contains("dlopen(") && guards.contains("dlsym(")
           && guards.contains("dlclose(")
           && guards.contains("CFGetTypeID") && guards.contains("CFStringGetTypeID")
           && guards.contains("CFBooleanGetTypeID") && guards.contains("CFURLGetTypeID")
           && !guards.contains("Unmanaged<CFString>")
           && !guards.contains("Unmanaged<CFBoolean>")
           && !guards.contains("Unmanaged<CFURL>"),
           "P-GUARD-STATIC: guard module owns dlopen/dlsym probe and type-checked CFType accessors without typed force casts")

    expect(appDelegate.contains("KeyKeyHIToolboxPasteboardRebuilder")
           && appDelegate.contains("KeyKeyTISPreferencesParser.parseEnabledEntries")
           && appDelegate.contains("KeyKeyTISActionExecutor.register")
           && appDelegate.contains("KeyKeyTISActionExecutor.select")
           && appDelegate.contains("KeyKeyTISActionExecutor.enable")
           && appDelegate.contains("KeyKeyWorkspaceOpening")
           && appDelegate.contains("menuBadgeSupport.applyBadge")
           && appDelegate.contains("workspaceOpener")
           && !appDelegate.contains("NSWorkspace.shared.open(")
           && !appDelegate.contains("NSWorkspace.shared.openApplication(")
           && !appDelegate.contains("NSSound.beep"),
           "P-GUARD-STATIC: AppDelegate routes pasteboard/prefs/TIS/workspace/badge through guarded abstractions")

    expect(inputController.contains("KeyKeySoundBeeping")
           && inputController.contains("soundBeeping.beep()")
           && inputController.contains("menuBadgeSupport.applyBadge")
           && !inputController.contains("NSSound.beep()"),
           "P-GUARD-STATIC: KeyKeyInputController routes beep/badge through injectable guards")

    expect(floatingPanel.contains("KeyKeyPanelLevelSupport.apply")
           && !floatingPanel.contains("p.isFloatingPanel = true")
           && !floatingPanel.contains("p.level = .statusBar"),
           "P-GUARD-STATIC: FloatingBarPanel uses panel-level helper preserving isFloatingPanel-before-level ordering")

    let allGuardSources = appDelegate + "\n" + inputController + "\n" + floatingPanel + "\n" + guards
    let forbiddenSafetyTokens = [
        "spctl --master-disable",
        "--global-disable",
        "/usr/bin/sudo",
        "killall ",
        "pkill "
    ]
    var noUnsafePatterns = true
    for token in forbiddenSafetyTokens where allGuardSources.contains(token) {
        noUnsafePatterns = false
        print("[NOTE] P-GUARD-STATIC forbidden safety token present: \(token)")
    }
    let forbiddenAgentNames = ["KeyboardSettings", "TextInputMenuAgent", "TextInputSwitcher"]
    for line in allGuardSources.split(separator: "\n") {
        let lower = line.lowercased()
        let hasKillVerb = lower.contains("killall") || lower.contains("pkill") || lower.contains("kill(") || lower.contains("kill -")
        if hasKillVerb && forbiddenAgentNames.contains(where: { line.contains($0) }) {
            noUnsafePatterns = false
            print("[NOTE] P-GUARD-STATIC kill command targets ExtensionKit/TextInput agent: \(line)")
        }
    }
    expect(noUnsafePatterns,
           "P-GUARD-STATIC: guarded platform sources contain no Gatekeeper disable, sudo, or ExtensionKit/TextInput agent kills")
}

// MARK: - Main

private func runAllTests(dataDir: String) -> Int32 {
    KeyKeyTestIsolation.setEnvironmentOverridesIfNeeded()
    runStaticGuardChecks()
    runGuard01()
    runGuard02(dataDir: dataDir)
    runGuard03()
    runGuard04(dataDir: dataDir)
    print("\n=== KeyKeyM2PlatformGuardTests Summary: \(gPassed) passed, \(gFailed) failed ===")
    return gFailed == 0 ? 0 : 1
}

@main
struct KeyKeyM2PlatformGuardTestsMain {
    static func main() {
        let dataDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : KeyKeyPlistStore.resolveDataDir()
        exit(runAllTests(dataDir: dataDir))
    }
}
