import AppKit
import Carbon.HIToolbox
import Darwin
import Foundation

// MARK: - Platform Diagnostics
//
// Injectable degradation/diagnostic sink for guarded macOS integrations. Production
// call sites use the default `NSLog("[KeyKeyMac] ...")` sink; tests inject a capture
// closure so asserted fallbacks also prove a clear diagnostic was emitted.

public struct KeyKeyPlatformDiagnostics {
    public var logSink: (String) -> Void

    public init(logSink: @escaping (String) -> Void = { message in
        NSLog("[KeyKeyMac] %@", message)
    }) {
        self.logSink = logSink
    }

    public func record(_ message: String) {
        logSink(message)
    }

    public func record(contentsOf messages: [String]) {
        for message in messages {
            logSink(message)
        }
    }
}

// MARK: - Safe TIS Property Accessors
//
// Carbon's `TISGetInputSourceProperty` returns an opaque raw pointer whose concrete
// CFType depends on the requested property key and can change across macOS releases.
// The accessors below check `CFGetTypeID` before bridging and never force-cast.

public enum KeyKeyTISPropertyResult<Value> {
    case value(Value)
    case missing
    case malformed(String)
}

public enum KeyKeyTISPropertyAccessor {
    public static func stringResult(
        from raw: UnsafeMutableRawPointer?,
        propertyName: String = "property"
    ) -> KeyKeyTISPropertyResult<String> {
        guard let raw = raw else { return .missing }
        let object = Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue()
        guard CFGetTypeID(object) == CFStringGetTypeID() else {
            return .malformed("\(propertyName): expected CFString, got CFTypeID \(CFGetTypeID(object))")
        }
        guard let value = object as? String else {
            return .malformed("\(propertyName): CFString could not bridge to String")
        }
        return .value(value)
    }

    public static func boolResult(
        from raw: UnsafeMutableRawPointer?,
        propertyName: String = "property"
    ) -> KeyKeyTISPropertyResult<Bool> {
        guard let raw = raw else { return .missing }
        let object = Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue()
        guard CFGetTypeID(object) == CFBooleanGetTypeID() else {
            return .malformed("\(propertyName): expected CFBoolean, got CFTypeID \(CFGetTypeID(object))")
        }
        guard let value = object as? Bool else {
            return .malformed("\(propertyName): CFBoolean could not bridge to Bool")
        }
        return .value(value)
    }

    public static func urlResult(
        from raw: UnsafeMutableRawPointer?,
        propertyName: String = "property"
    ) -> KeyKeyTISPropertyResult<URL> {
        guard let raw = raw else { return .missing }
        let object = Unmanaged<CFTypeRef>.fromOpaque(raw).takeUnretainedValue()
        guard CFGetTypeID(object) == CFURLGetTypeID() else {
            return .malformed("\(propertyName): expected CFURL, got CFTypeID \(CFGetTypeID(object))")
        }
        guard let value = object as? URL else {
            return .malformed("\(propertyName): CFURL could not bridge to URL")
        }
        return .value(value)
    }

    public static func string(
        from raw: UnsafeMutableRawPointer?,
        propertyName: String = "property",
        diagnostics: KeyKeyPlatformDiagnostics? = nil
    ) -> String? {
        switch stringResult(from: raw, propertyName: propertyName) {
        case .value(let value):
            return value
        case .missing:
            return nil
        case .malformed(let reason):
            diagnostics?.record("TIS \(reason); using nil fallback")
            return nil
        }
    }

    public static func bool(
        from raw: UnsafeMutableRawPointer?,
        propertyName: String = "property",
        diagnostics: KeyKeyPlatformDiagnostics? = nil
    ) -> Bool {
        switch boolResult(from: raw, propertyName: propertyName) {
        case .value(let value):
            return value
        case .missing:
            return false
        case .malformed(let reason):
            diagnostics?.record("TIS \(reason); using false fallback")
            return false
        }
    }

    public static func url(
        from raw: UnsafeMutableRawPointer?,
        propertyName: String = "property",
        diagnostics: KeyKeyPlatformDiagnostics? = nil
    ) -> URL? {
        switch urlResult(from: raw, propertyName: propertyName) {
        case .value(let value):
            return value
        case .missing:
            return nil
        case .malformed(let reason):
            diagnostics?.record("TIS \(reason); using nil fallback")
            return nil
        }
    }
}

// MARK: - TIS Preferences Parser
//
// Pure, tolerant parser for the raw `CFPreferencesCopyAppValue` shapes stored in
// `com.apple.inputsources` (`AppleEnabledThirdPartyInputSources`) and
// `com.apple.HIToolbox` (`AppleEnabledInputSources`).

public enum KeyKeyTISPreferencesDecision: Equatable {
    case enabled
    case disabled
    case malformed(String)

    public var isEnabled: Bool {
        if case .enabled = self { return true }
        return false
    }

    public var diagnostic: String? {
        if case .malformed(let reason) = self { return reason }
        return nil
    }
}

public enum KeyKeyTISPreferencesParser {
    public static let inputsourcesDomain = "com.apple.inputsources"
    public static let thirdPartyKey = "AppleEnabledThirdPartyInputSources"
    public static let hitoolboxDomain = "com.apple.HIToolbox"
    public static let enabledInputSourcesKey = "AppleEnabledInputSources"

    /// Parses one preference-domain value. `nil` (missing key) is a normal disabled
    /// state; unexpected top-level or entry shapes return `.malformed` with a
    /// diagnostic and are never treated as enabled.
    public static func parseEnabledEntries(
        _ raw: Any?,
        targetBundleID: String
    ) -> KeyKeyTISPreferencesDecision {
        guard let raw = raw else { return .disabled }
        guard let entries = raw as? [Any] else {
            return .malformed("expected array of dictionaries, got \(type(of: raw))")
        }
        if entries.isEmpty { return .disabled }

        var dictionaries: [[String: Any]] = []
        dictionaries.reserveCapacity(entries.count)
        for (index, entry) in entries.enumerated() {
            guard let dict = entry as? [String: Any] else {
                return .malformed("entry[\(index)] is not a dictionary (\(type(of: entry)))")
            }
            dictionaries.append(dict)
        }

        var isEnabled = false
        for (index, dict) in dictionaries.enumerated() {
            if let bundleIDRaw = dict["Bundle ID"] {
                guard let bundleID = bundleIDRaw as? String else {
                    return .malformed("entry[\(index)] Bundle ID is not a string")
                }
                if let inputModeRaw = dict["Input Mode"], !(inputModeRaw is NSNull) {
                    guard inputModeRaw is String else {
                        return .malformed("entry[\(index)] Input Mode is not a string")
                    }
                    continue
                }
                if bundleID == targetBundleID {
                    isEnabled = true
                }
            }
        }
        return isEnabled ? .enabled : .disabled
    }

    /// Boolean convenience whose safety default is `false` for every malformed shape.
    public static func enabledEntryFound(rawAny: Any?, targetBundleID: String) -> Bool {
        return parseEnabledEntries(rawAny, targetBundleID: targetBundleID).isEnabled
    }
}

// MARK: - TIS Status and Action Mapping

public enum KeyKeyTISStatus: Equatable, CustomStringConvertible {
    case ok
    case notFound
    case notEnableCapable
    case notSelectCapable
    case osStatus(Int32)
    case unavailable

    public init(osStatus: OSStatus) {
        self = osStatus == noErr ? .ok : .osStatus(osStatus)
    }

    public var isSuccess: Bool {
        if case .ok = self { return true }
        return false
    }

    public var rawOSStatus: OSStatus {
        switch self {
        case .ok:
            return noErr
        case .osStatus(let code):
            return code
        case .notFound:
            return -50
        case .notEnableCapable, .notSelectCapable, .unavailable:
            return -1
        }
    }

    public var description: String {
        switch self {
        case .ok:
            return "ok"
        case .notFound:
            return "notFound"
        case .notEnableCapable:
            return "notEnableCapable"
        case .notSelectCapable:
            return "notSelectCapable"
        case .osStatus(let code):
            return "osStatus(\(code))"
        case .unavailable:
            return "unavailable"
        }
    }

    public var diagnosticText: String {
        switch self {
        case .ok:
            return "ok"
        case .notFound:
            return "input source not found"
        case .notEnableCapable:
            return "input source is not enable-capable"
        case .notSelectCapable:
            return "input source is not select-capable"
        case .osStatus(let code):
            return "OSStatus \(code)"
        case .unavailable:
            return "TIS API unavailable"
        }
    }
}

// MARK: - Source Handle & TIS Backend

/// Safe handle for a TIS input source. Production handles retain the real
/// `TISInputSource`; tests can construct pointer-only handles for injectable fakes
/// without fabricating live Carbon objects.
public struct KeyKeyTISSourceHandle {
    private let source: TISInputSource?
    private let rawPointer: UnsafeMutableRawPointer?

    public init(_ source: TISInputSource) {
        self.source = source
        self.rawPointer = nil
    }

    public init(pointer: UnsafeMutableRawPointer?) {
        self.source = nil
        self.rawPointer = pointer
    }

    public func resolvedSource() -> TISInputSource? {
        return source
    }

    public var opaquePointer: UnsafeMutableRawPointer? {
        return rawPointer
    }
}

public struct KeyKeyTISSourceListOutcome {
    public let sources: [TISInputSource]
    public let diagnostic: String?

    public init(sources: [TISInputSource], diagnostic: String? = nil) {
        self.sources = sources
        self.diagnostic = diagnostic
    }
}

public protocol KeyKeyTISBackend {
    var diagnostics: KeyKeyPlatformDiagnostics { get }

    func createInputSourceList(filter: CFDictionary?, includeAllInstalled: Bool) -> KeyKeyTISSourceListOutcome
    func propertyString(_ source: KeyKeyTISSourceHandle, _ key: CFString) -> String?
    func propertyBool(_ source: KeyKeyTISSourceHandle, _ key: CFString) -> Bool
    func propertyURL(_ source: KeyKeyTISSourceHandle, _ key: CFString) -> URL?
    func currentInputSource() -> KeyKeyTISSourceHandle?
    func copyPreferenceValue(domain: String, key: String) -> Any?
    func registerInputSource(_ url: URL) -> KeyKeyTISStatus
    func enableInputSource(_ source: KeyKeyTISSourceHandle) -> KeyKeyTISStatus
    func selectInputSource(_ source: KeyKeyTISSourceHandle) -> KeyKeyTISStatus
    func disableInputSource(_ source: KeyKeyTISSourceHandle) -> KeyKeyTISStatus
    func deselectInputSource(_ source: KeyKeyTISSourceHandle) -> KeyKeyTISStatus
}

public struct KeyKeySystemTISBackend: KeyKeyTISBackend {
    public let diagnostics: KeyKeyPlatformDiagnostics

    public init(diagnostics: KeyKeyPlatformDiagnostics = KeyKeyPlatformDiagnostics()) {
        self.diagnostics = diagnostics
    }

    public func createInputSourceList(
        filter: CFDictionary?,
        includeAllInstalled: Bool
    ) -> KeyKeyTISSourceListOutcome {
        guard let list = TISCreateInputSourceList(filter, includeAllInstalled)?
            .takeRetainedValue() as? [TISInputSource] else {
            let reason = "TISCreateInputSourceList returned unavailable list; using empty source list fallback"
            diagnostics.record(reason)
            return KeyKeyTISSourceListOutcome(sources: [], diagnostic: reason)
        }
        if list.isEmpty {
            let reason = "TISCreateInputSourceList returned empty list; using empty source list fallback"
            return KeyKeyTISSourceListOutcome(sources: [], diagnostic: reason)
        }
        return KeyKeyTISSourceListOutcome(sources: list, diagnostic: nil)
    }

    public func propertyString(_ source: KeyKeyTISSourceHandle, _ key: CFString) -> String? {
        guard let src = source.resolvedSource() else {
            diagnostics.record("TIS source handle unavailable; string property treated as nil")
            return nil
        }
        return KeyKeyTISPropertyAccessor.string(
            from: TISGetInputSourceProperty(src, key),
            propertyName: key as String,
            diagnostics: diagnostics
        )
    }

    public func propertyBool(_ source: KeyKeyTISSourceHandle, _ key: CFString) -> Bool {
        guard let src = source.resolvedSource() else {
            diagnostics.record("TIS source handle unavailable; boolean property treated as false")
            return false
        }
        return KeyKeyTISPropertyAccessor.bool(
            from: TISGetInputSourceProperty(src, key),
            propertyName: key as String,
            diagnostics: diagnostics
        )
    }

    public func propertyURL(_ source: KeyKeyTISSourceHandle, _ key: CFString) -> URL? {
        guard let src = source.resolvedSource() else {
            diagnostics.record("TIS source handle unavailable; URL property treated as nil")
            return nil
        }
        return KeyKeyTISPropertyAccessor.url(
            from: TISGetInputSourceProperty(src, key),
            propertyName: key as String,
            diagnostics: diagnostics
        )
    }

    public func currentInputSource() -> KeyKeyTISSourceHandle? {
        guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            diagnostics.record("TISCopyCurrentKeyboardInputSource unavailable; treating as no selected source")
            return nil
        }
        return KeyKeyTISSourceHandle(src)
    }

    public func copyPreferenceValue(domain: String, key: String) -> Any? {
        let cfDomain = domain as CFString
        let cfKey = key as CFString
        CFPreferencesAppSynchronize(cfDomain)
        return CFPreferencesCopyAppValue(cfKey, cfDomain)
    }

    public func registerInputSource(_ url: URL) -> KeyKeyTISStatus {
        return KeyKeyTISStatus(osStatus: TISRegisterInputSource(url as CFURL))
    }

    public func enableInputSource(_ source: KeyKeyTISSourceHandle) -> KeyKeyTISStatus {
        guard let src = source.resolvedSource() else {
            diagnostics.record("TISEnableInputSource skipped: source handle unavailable")
            return .unavailable
        }
        return KeyKeyTISStatus(osStatus: TISEnableInputSource(src))
    }

    public func selectInputSource(_ source: KeyKeyTISSourceHandle) -> KeyKeyTISStatus {
        guard let src = source.resolvedSource() else {
            diagnostics.record("TISSelectInputSource skipped: source handle unavailable")
            return .unavailable
        }
        return KeyKeyTISStatus(osStatus: TISSelectInputSource(src))
    }

    public func disableInputSource(_ source: KeyKeyTISSourceHandle) -> KeyKeyTISStatus {
        guard let src = source.resolvedSource() else {
            diagnostics.record("TISDisableInputSource skipped: source handle unavailable")
            return .unavailable
        }
        return KeyKeyTISStatus(osStatus: TISDisableInputSource(src))
    }

    public func deselectInputSource(_ source: KeyKeyTISSourceHandle) -> KeyKeyTISStatus {
        guard let src = source.resolvedSource() else {
            diagnostics.record("TISDeselectInputSource skipped: source handle unavailable")
            return .unavailable
        }
        return KeyKeyTISStatus(osStatus: TISDeselectInputSource(src))
    }
}

public enum KeyKeyTISActionExecutor {
    @discardableResult
    public static func register(url: URL, backend: KeyKeyTISBackend) -> KeyKeyTISStatus {
        return record(backend.registerInputSource(url), operation: "TISRegisterInputSource", backend: backend)
    }

    @discardableResult
    public static func enable(_ source: KeyKeyTISSourceHandle, backend: KeyKeyTISBackend) -> KeyKeyTISStatus {
        return record(backend.enableInputSource(source), operation: "TISEnableInputSource", backend: backend)
    }

    @discardableResult
    public static func select(_ source: KeyKeyTISSourceHandle, backend: KeyKeyTISBackend) -> KeyKeyTISStatus {
        return record(backend.selectInputSource(source), operation: "TISSelectInputSource", backend: backend)
    }

    @discardableResult
    public static func disable(_ source: KeyKeyTISSourceHandle, backend: KeyKeyTISBackend) -> KeyKeyTISStatus {
        return record(backend.disableInputSource(source), operation: "TISDisableInputSource", backend: backend)
    }

    @discardableResult
    public static func deselect(_ source: KeyKeyTISSourceHandle, backend: KeyKeyTISBackend) -> KeyKeyTISStatus {
        return record(backend.deselectInputSource(source), operation: "TISDeselectInputSource", backend: backend)
    }

    @discardableResult
    private static func record(
        _ status: KeyKeyTISStatus,
        operation: String,
        backend: KeyKeyTISBackend
    ) -> KeyKeyTISStatus {
        if !status.isSuccess {
            backend.diagnostics.record("\(operation) failed (\(status.diagnosticText)); continuing with safe fallback")
        }
        return status
    }
}

// MARK: - Private HIToolbox Symbol Probe & Pasteboard Rebuild Guard

public protocol KeyKeySymbolLookup {
    func openLibrary(atPath path: String) -> UnsafeMutableRawPointer?
    func resolveSymbol(in handle: UnsafeMutableRawPointer, symbol: String) -> UnsafeMutableRawPointer?
    func closeLibrary(_ handle: UnsafeMutableRawPointer)
}

public struct KeyKeySystemSymbolLookup: KeyKeySymbolLookup {
    public init() {}

    public func openLibrary(atPath path: String) -> UnsafeMutableRawPointer? {
        return dlopen(path, RTLD_LAZY)
    }

    public func resolveSymbol(in handle: UnsafeMutableRawPointer, symbol: String) -> UnsafeMutableRawPointer? {
        return dlsym(handle, symbol)
    }

    public func closeLibrary(_ handle: UnsafeMutableRawPointer) {
        dlclose(handle)
    }
}

public enum KeyKeyHIToolboxProbeOutcome<Value> {
    case available(Value)
    case unavailable(reason: String)
}

public struct KeyKeyHIToolboxProbe {
    public static let hitoolboxPath =
        "/System/Library/Frameworks/Carbon.framework/Frameworks/HIToolbox.framework/HIToolbox"
    public static let copySelectableSourcesSymbol = "_TSMCopySelectableInputSourcesInUIOrder"
    public static let invalidateEnabledStateSymbol = "_InvalidateAllEnabledInputSourceState"

    public let lookup: KeyKeySymbolLookup
    public let diagnostics: KeyKeyPlatformDiagnostics

    public init(lookup: KeyKeySymbolLookup, diagnostics: KeyKeyPlatformDiagnostics) {
        self.lookup = lookup
        self.diagnostics = diagnostics
    }

    /// Opens HIToolbox, resolves both private symbols, invokes `body` while the handle
    /// is open, and always closes it in `defer`. Missing `dlopen` or either symbol
    /// returns `.unavailable` with a diagnostic and never calls `body`.
    public func withResolvedSymbols<Value>(
        _ body: (UnsafeMutableRawPointer, UnsafeMutableRawPointer) -> Value
    ) -> KeyKeyHIToolboxProbeOutcome<Value> {
        guard let handle = lookup.openLibrary(atPath: Self.hitoolboxPath) else {
            let reason = "HIToolbox dlopen failed; keeping existing input source pasteboards"
            diagnostics.record(reason)
            return .unavailable(reason: reason)
        }
        defer { lookup.closeLibrary(handle) }

        guard let copySym = lookup.resolveSymbol(in: handle, symbol: Self.copySelectableSourcesSymbol) else {
            let reason = "\(Self.copySelectableSourcesSymbol) unavailable; keeping existing input source pasteboards"
            diagnostics.record(reason)
            return .unavailable(reason: reason)
        }
        guard let invSym = lookup.resolveSymbol(in: handle, symbol: Self.invalidateEnabledStateSymbol) else {
            let reason = "\(Self.invalidateEnabledStateSymbol) unavailable; keeping existing input source pasteboards"
            diagnostics.record(reason)
            return .unavailable(reason: reason)
        }
        return .available(body(copySym, invSym))
    }
}

public protocol KeyKeyPasteboardBackend {
    @discardableResult
    func clearPasteboard(named name: CFString) -> Bool
    func refreshInputSourceCaches()
    @discardableResult
    func invokeInvalidateAllEnabledInputSourceState(_ symbol: UnsafeMutableRawPointer) -> Bool
    @discardableResult
    func invokeCopySelectableInputSourcesInUIOrder(_ symbol: UnsafeMutableRawPointer) -> CFArray?
}

public struct KeyKeySystemPasteboardBackend: KeyKeyPasteboardBackend {
    public init() {}

    public func clearPasteboard(named name: CFString) -> Bool {
        var pb: Pasteboard?
        guard PasteboardCreate(name, &pb) == noErr, let pb = pb else { return false }
        _ = PasteboardSynchronize(pb)
        let status = PasteboardClear(pb)
        _ = PasteboardSynchronize(pb)
        return status == noErr
    }

    public func refreshInputSourceCaches() {
        _ = TISCreateInputSourceList(nil, false)?.takeRetainedValue()
    }

    public func invokeInvalidateAllEnabledInputSourceState(_ symbol: UnsafeMutableRawPointer) -> Bool {
        typealias InvalidateFn = @convention(c) () -> Void
        let fn = unsafeBitCast(symbol, to: InvalidateFn.self)
        fn()
        return true
    }

    public func invokeCopySelectableInputSourcesInUIOrder(_ symbol: UnsafeMutableRawPointer) -> CFArray? {
        typealias CopyFn = @convention(c) () -> Unmanaged<CFArray>?
        let fn = unsafeBitCast(symbol, to: CopyFn.self)
        return fn()?.takeRetainedValue()
    }
}

public enum KeyKeyPasteboardRebuildOutcome: Equatable {
    case rebuilt
    case unavailable(reason: String)

    public var isAvailable: Bool {
        if case .rebuilt = self { return true }
        return false
    }
}

public struct KeyKeyPasteboardRebuildResult: Equatable {
    public let outcome: KeyKeyPasteboardRebuildOutcome

    public var isAvailable: Bool { outcome.isAvailable }

    public var reason: String? {
        if case .unavailable(let reason) = outcome { return reason }
        return nil
    }
}

public struct KeyKeyHIToolboxPasteboardRebuilder {
    public static let enabledPasteboardName = "AppleEnabledInputSourcesPasteboard" as CFString
    public static let uiOrderPasteboardName = "AppleInputSourcesInUIOrderPasteboard" as CFString

    public let lookup: KeyKeySymbolLookup
    public let pasteboard: KeyKeyPasteboardBackend
    public let diagnostics: KeyKeyPlatformDiagnostics

    public init(
        lookup: KeyKeySymbolLookup = KeyKeySystemSymbolLookup(),
        pasteboard: KeyKeyPasteboardBackend = KeyKeySystemPasteboardBackend(),
        diagnostics: KeyKeyPlatformDiagnostics = KeyKeyPlatformDiagnostics()
    ) {
        self.lookup = lookup
        self.pasteboard = pasteboard
        self.diagnostics = diagnostics
    }

    /// Rebuilds session-wide HIToolbox pasteboards only after both private symbols
    /// resolve. Any probe failure preserves existing pasteboards untouched and logs
    /// a degradation diagnostic.
    public func rebuild() -> KeyKeyPasteboardRebuildResult {
        let probe = KeyKeyHIToolboxProbe(lookup: lookup, diagnostics: diagnostics)
        let outcome = probe.withResolvedSymbols { copySym, invSym in
            pasteboard.clearPasteboard(named: Self.enabledPasteboardName)
            pasteboard.clearPasteboard(named: Self.uiOrderPasteboardName)
            pasteboard.invokeInvalidateAllEnabledInputSourceState(invSym)
            // Repopulate HIToolbox's IntlDataCache.le.kbdx and AppleEnabledInputSourcesPasteboard
            // synchronously in-process before rebuilding AppleInputSourcesInUIOrderPasteboard.
            pasteboard.refreshInputSourceCaches()
            pasteboard.invokeCopySelectableInputSourcesInUIOrder(copySym)
            return KeyKeyPasteboardRebuildResult(outcome: .rebuilt)
        }
        switch outcome {
        case .available(let result):
            return result
        case .unavailable(let reason):
            return KeyKeyPasteboardRebuildResult(outcome: .unavailable(reason: reason))
        }
    }
}

// MARK: - Menu Badge Support Probe

public struct KeyKeyMenuBadgeSupport {
    public typealias Probe = () -> Bool

    public let availabilityCheck: Probe
    public let selectorProbe: Probe

    public init(availabilityCheck: @escaping Probe = KeyKeyMenuBadgeSupport.systemAvailability, selectorProbe: @escaping Probe = KeyKeyMenuBadgeSupport.systemSelectorProbe) {
        self.availabilityCheck = availabilityCheck
        self.selectorProbe = selectorProbe
    }

    public static func systemAvailability() -> Bool {
        if #available(macOS 14.0, *) {
            return true
        }
        return false
    }

    public static func systemSelectorProbe() -> Bool {
        return NSMenuItem.instancesRespond(to: Selector(("badge")))
    }

    /// Pure probe decision: both compile/runtime availability and the actual
    /// `NSMenuItem.badge` selector must be present. Unknown/future combinations fall
    /// back to no badge while leaving the menu item fully functional.
    public static func shouldApplyBadge(availability: Bool, selectorAvailable: Bool) -> Bool {
        return availability && selectorAvailable
    }

    public func isSupported() -> Bool {
        return Self.shouldApplyBadge(
            availability: availabilityCheck(),
            selectorAvailable: selectorProbe()
        )
    }

    @discardableResult
    public func applyBadge(
        _ text: String,
        to item: NSMenuItem,
        diagnostics: KeyKeyPlatformDiagnostics? = nil
    ) -> Bool {
        guard isSupported() else {
            diagnostics?.record("NSMenuItem badge unsupported; omitting badge for '\(item.title)' while keeping menu item functional")
            return false
        }
        if #available(macOS 14.0, *) {
            item.badge = NSMenuItemBadge(string: text)
            return true
        }
        diagnostics?.record("NSMenuItem badge unavailable at runtime; omitting badge for '\(item.title)' while keeping menu item functional")
        return false
    }
}

// MARK: - Workspace Opening & Error Mapping

public enum KeyKeyWorkspaceOpenError: Error, LocalizedError, Equatable {
    case openFailed(url: String)
    case openApplicationFailed(url: String, reason: String)
    case noRunningApplication(url: String)

    public var errorDescription: String? {
        switch self {
        case .openFailed(let url):
            return "NSWorkspace.open returned false for \(url)"
        case .openApplicationFailed(let url, let reason):
            return "NSWorkspace.openApplication failed for \(url): \(reason)"
        case .noRunningApplication(let url):
            return "NSWorkspace.openApplication returned no running application for \(url)"
        }
    }
}

public protocol KeyKeyWorkspaceOpening {
    func open(_ url: URL) -> Result<Void, Error>
    func openApplication(
        at url: URL,
        configuration: NSWorkspace.OpenConfiguration,
        completion: @escaping (Result<Void, Error>) -> Void
    )
}

public struct KeyKeySystemWorkspaceOpener: KeyKeyWorkspaceOpening {
    public init() {}

    public func open(_ url: URL) -> Result<Void, Error> {
        if NSWorkspace.shared.open(url) {
            return .success(())
        }
        return .failure(KeyKeyWorkspaceOpenError.openFailed(url: url.path))
    }

    public func openApplication(
        at url: URL,
        configuration: NSWorkspace.OpenConfiguration,
        completion: @escaping (Result<Void, Error>) -> Void
    ) {
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
            if let error = error {
                completion(.failure(KeyKeyWorkspaceOpenError.openApplicationFailed(
                    url: url.path,
                    reason: error.localizedDescription
                )))
            } else if app == nil {
                completion(.failure(KeyKeyWorkspaceOpenError.noRunningApplication(url: url.path)))
            } else {
                completion(.success(()))
            }
        }
    }
}

// MARK: - Sound Beeping Guard

public protocol KeyKeySoundBeeping {
    @discardableResult
    func beep() -> Bool
}

public struct KeyKeySystemSoundBeep: KeyKeySoundBeeping {
    public init() {}

    @discardableResult
    public func beep() -> Bool {
        NSSound.beep()
        return true
    }
}

// MARK: - Cache / Tool Probes

public enum KeyKeyToolProbeOutcome: Equatable {
    case completed(detail: String)
    case skipped(reason: String)
    case failed(reason: String)

    public var isSkipped: Bool {
        if case .skipped = self { return true }
        return false
    }
}

public struct KeyKeyPlatformTooling {
    public static let lsregisterPath =
        "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    public static let intlDataCachePrefix = "com.apple.IntlDataCache.le"

    public var cacheDirectoryProvider: () -> String?
    public var listDirectory: (String) -> [String]?
    public var isDirectory: (String) -> Bool
    public var isExecutableFile: (String) -> Bool
    public var runTool: (String, [String]) -> Int32
    public var removeFile: (String) -> Bool
    public let diagnostics: KeyKeyPlatformDiagnostics

    public init(
        cacheDirectoryProvider: @escaping () -> String? = KeyKeyPlatformTooling.systemDarwinUserCacheDir,
        listDirectory: @escaping (String) -> [String]? = { path in
            try? FileManager.default.contentsOfDirectory(atPath: path)
        },
        isDirectory: @escaping (String) -> Bool = KeyKeyPlatformTooling.systemIsRealDirectory,
        isExecutableFile: @escaping (String) -> Bool = { path in
            access(path, X_OK) == 0
        },
        runTool: @escaping (String, [String]) -> Int32 = KeyKeyPlatformTooling.systemRunTool,
        removeFile: @escaping (String) -> Bool = { path in
            do {
                try FileManager.default.removeItem(atPath: path)
                return true
            } catch {
                return false
            }
        },
        diagnostics: KeyKeyPlatformDiagnostics = KeyKeyPlatformDiagnostics()
    ) {
        self.cacheDirectoryProvider = cacheDirectoryProvider
        self.listDirectory = listDirectory
        self.isDirectory = isDirectory
        self.isExecutableFile = isExecutableFile
        self.runTool = runTool
        self.removeFile = removeFile
        self.diagnostics = diagnostics
    }

    public static func systemDarwinUserCacheDir() -> String? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/getconf")
        proc.arguments = ["DARWIN_USER_CACHE_DIR"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return nil
        }
        guard proc.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let value = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? nil : value
    }

    public static func systemIsRealDirectory(_ path: String) -> Bool {
        var st = stat()
        guard lstat(path, &st) == 0 else { return false }
        return (st.st_mode & S_IFMT) == S_IFDIR
    }

    public static func systemRunTool(_ path: String, _ arguments: [String]) -> Int32 {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = arguments
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus
        } catch {
            return -1
        }
    }

    /// Only `/var/folders/*` or `/private/var/folders/*` (no traversal/globs) is
    /// accepted for cache flushing. Anything else is skipped without deletion.
    public static func isGuardedDarwinUserCachePath(_ rawPath: String) -> Bool {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.hasPrefix("/"), !trimmed.contains(".."), !trimmed.contains("*") else {
            return false
        }
        let standardized = URL(fileURLWithPath: trimmed).standardizedFileURL.path
        let allowedPrefixes = ["/var/folders/", "/private/var/folders/"]
        guard allowedPrefixes.contains(where: { standardized.hasPrefix($0) }) else {
            return false
        }
        return standardized.count > "/var/folders/".count
    }

    public func flushIntlDataCache() -> KeyKeyToolProbeOutcome {
        guard let rawDir = cacheDirectoryProvider(), !rawDir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            let reason = "DARWIN_USER_CACHE_DIR unavailable; skipping stale IntlDataCache flush"
            diagnostics.record(reason)
            return .skipped(reason: reason)
        }
        let directory = URL(fileURLWithPath: rawDir).standardizedFileURL.path
        guard Self.isGuardedDarwinUserCachePath(directory) else {
            let reason = "DARWIN_USER_CACHE_DIR '\(rawDir)' outside /var/folders guard; skipping stale IntlDataCache flush"
            diagnostics.record(reason)
            return .skipped(reason: reason)
        }
        guard let entries = listDirectory(directory) else {
            let reason = "Unable to enumerate '\(directory)'; skipping stale IntlDataCache flush"
            diagnostics.record(reason)
            return .skipped(reason: reason)
        }

        var stalePaths: [String] = []
        for name in entries.sorted() {
            let fullPath = (directory as NSString).appendingPathComponent(name)
            if name.hasPrefix(Self.intlDataCachePrefix) {
                stalePaths.append(fullPath)
            } else if isDirectory(fullPath), let children = listDirectory(fullPath) {
                for child in children.sorted() where child.hasPrefix(Self.intlDataCachePrefix) {
                    stalePaths.append((fullPath as NSString).appendingPathComponent(child))
                }
            }
        }

        var removed = 0
        for stalePath in stalePaths {
            if removeFile(stalePath) {
                removed += 1
            } else {
                diagnostics.record("Failed to remove stale IntlDataCache file '\(stalePath)'; continuing")
            }
        }
        return .completed(detail: "removed \(removed) IntlDataCache file(s)")
    }

    public func runToolIfAvailable(
        _ toolPath: String,
        arguments: [String],
        operation: String
    ) -> KeyKeyToolProbeOutcome {
        guard isExecutableFile(toolPath) else {
            let reason = "\(operation): tool unavailable or not executable at \(toolPath); skipping"
            diagnostics.record(reason)
            return .skipped(reason: reason)
        }
        let status = runTool(toolPath, arguments)
        guard status == 0 else {
            let reason = "\(operation): tool exited with status \(status); continuing"
            diagnostics.record(reason)
            return .failed(reason: reason)
        }
        return .completed(detail: "\(operation) completed")
    }

    public func registerAppWithLaunchServices(
        appPath: String,
        legacyUnregisterPath: String? = nil
    ) -> KeyKeyToolProbeOutcome {
        guard isExecutableFile(Self.lsregisterPath) else {
            let reason = "lsregister unavailable at \(Self.lsregisterPath); skipping LaunchServices registration and continuing"
            diagnostics.record(reason)
            return .skipped(reason: reason)
        }
        if let legacy = legacyUnregisterPath, !legacy.isEmpty {
            let unregisterStatus = runTool(Self.lsregisterPath, ["-u", legacy])
            if unregisterStatus != 0 {
                diagnostics.record("lsregister -u returned \(unregisterStatus); continuing")
            }
        }
        let status = runTool(Self.lsregisterPath, ["-f", "-R", "-trusted", appPath])
        guard status == 0 else {
            let reason = "lsregister registration returned \(status); continuing without LaunchServices refresh"
            diagnostics.record(reason)
            return .failed(reason: reason)
        }
        return .completed(detail: "lsregister registered \(appPath)")
    }
}

// MARK: - Panel Level Ordering & Fallback

public enum KeyKeyPanelLevel: String, Equatable {
    case statusBar
    case floating

    public var windowLevel: NSWindow.Level {
        switch self {
        case .statusBar:
            return .statusBar
        case .floating:
            return .floating
        }
    }

    /// Maps a raw level value to a known safe panel level. Unknown/invalid/future
    /// values fall back to `.floating`.
    public static func resolve(rawValue: Int?) -> KeyKeyPanelLevel {
        guard let rawValue = rawValue, rawValue > 0, rawValue <= 10_000 else {
            return .floating
        }
        return rawValue == NSWindow.Level.statusBar.rawValue ? .statusBar : .floating
    }
}

public struct KeyKeyPanelLevelCapabilities: Equatable {
    public var isFloatingPanelAvailable: Bool
    public var statusBarLevelAvailable: Bool

    public init(
        isFloatingPanelAvailable: Bool = true,
        statusBarLevelAvailable: Bool = true
    ) {
        self.isFloatingPanelAvailable = isFloatingPanelAvailable
        self.statusBarLevelAvailable = statusBarLevelAvailable
    }
}

public protocol KeyKeyPanelLevelTarget: AnyObject {
    var isFloatingPanel: Bool { get set }
    var level: NSWindow.Level { get set }
}

extension NSPanel: KeyKeyPanelLevelTarget {}

public enum KeyKeyPanelLevelSupport {
    public struct Decision: Equatable {
        public let level: KeyKeyPanelLevel
        public let usedFallback: Bool
    }

    public static func resolve(
        preferred: KeyKeyPanelLevel,
        capabilities: KeyKeyPanelLevelCapabilities = KeyKeyPanelLevelCapabilities()
    ) -> Decision {
        switch preferred {
        case .statusBar:
            if capabilities.statusBarLevelAvailable && capabilities.isFloatingPanelAvailable {
                return Decision(level: .statusBar, usedFallback: false)
            }
            return Decision(level: .floating, usedFallback: true)
        case .floating:
            return Decision(level: .floating, usedFallback: false)
        }
    }

    /// Enforces `isFloatingPanel = true` BEFORE assigning `level` (SYSTEM_KNOWLEDGE §4
    /// ordering), and falls back to `.floating` with a diagnostic when `.statusBar` is
    /// unavailable/invalid.
    @discardableResult
    public static func apply(
        to target: KeyKeyPanelLevelTarget,
        preferred: KeyKeyPanelLevel = .statusBar,
        capabilities: KeyKeyPanelLevelCapabilities = KeyKeyPanelLevelCapabilities(),
        diagnostics: KeyKeyPlatformDiagnostics? = nil
    ) -> KeyKeyPanelLevel {
        target.isFloatingPanel = true
        let decision = resolve(preferred: preferred, capabilities: capabilities)
        if decision.usedFallback {
            diagnostics?.record("Panel level '\(preferred.rawValue)' unavailable; falling back to .floating")
        }
        target.level = decision.level.windowLevel
        return decision.level
    }
}
