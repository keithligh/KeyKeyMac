import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Darwin
import InputMethodKit

// MARK: - Single Source of Truth for Carbon HIToolbox Input Source Discovery & Control
// Uses the canonical single-source `kTISTypeKeyboardInputMethodWithoutModes` architecture
// (matching OpenVanilla 1.8.7 and KEYKEY_MAC_PORTING_DOSSIER.md §4 — zero ComponentInputModeDict).

internal enum KeyKeyTISInputSources {
    static var bundleID: String {
        Bundle.main.bundleIdentifier ?? "com.keithli.inputmethod.KeyKey"
    }

    static var backend: KeyKeyTISBackend = KeyKeySystemTISBackend()
    static var symbolLookup: KeyKeySymbolLookup = KeyKeySystemSymbolLookup()
    static var pasteboardBackend: KeyKeyPasteboardBackend = KeyKeySystemPasteboardBackend()

    static func string(_ src: TISInputSource, _ key: CFString) -> String? {
        return backend.propertyString(KeyKeyTISSourceHandle(src), key)
    }

    static func bool(_ src: TISInputSource, _ key: CFString) -> Bool {
        return backend.propertyBool(KeyKeyTISSourceHandle(src), key)
    }

    static func iconURL(_ src: TISInputSource) -> URL? {
        return backend.propertyURL(KeyKeyTISSourceHandle(src), kTISPropertyIconImageURL)
    }

    /// Reads both `com.apple.inputsources` (`AppleEnabledThirdPartyInputSources`, macOS 14–27) and
    /// `com.apple.HIToolbox` (`AppleEnabledInputSources`, macOS 13 & first-party) to check whether
    /// the single-source `WithoutModes` bundle entry is present in the user's enabled input sources.
    static func isInEnabledInputSourcePrefs(targetBundleID: String = bundleID) -> Bool {
        return isInEnabledInputSourcePrefs(targetBundleID: targetBundleID, backend: Self.backend)
    }

    static func isInEnabledInputSourcePrefs(
        targetBundleID: String,
        backend: KeyKeyTISBackend
    ) -> Bool {
        let domains: [(String, String)] = [
            (KeyKeyTISPreferencesParser.inputsourcesDomain, KeyKeyTISPreferencesParser.thirdPartyKey),
            (KeyKeyTISPreferencesParser.hitoolboxDomain, KeyKeyTISPreferencesParser.enabledInputSourcesKey)
        ]
        for (domain, key) in domains {
            let raw = backend.copyPreferenceValue(domain: domain, key: key)
            let decision = KeyKeyTISPreferencesParser.parseEnabledEntries(raw, targetBundleID: targetBundleID)
            switch decision {
            case .enabled:
                return true
            case .disabled:
                continue
            case .malformed(let reason):
                backend.diagnostics.record(
                    "TIS preference domain \(domain).\(key) malformed (\(reason)); treating as not enabled"
                )
                continue
            }
        }
        return false
    }

    static func findSources(
        preferredBundleURL: URL? = Bundle.main.bundleURL,
        includeAllInstalled: Bool = true
    ) -> [TISInputSource] {
        return findSources(
            preferredBundleURL: preferredBundleURL,
            includeAllInstalled: includeAllInstalled,
            backend: Self.backend
        )
    }

    static func findSources(
        preferredBundleURL: URL?,
        includeAllInstalled: Bool,
        backend: KeyKeyTISBackend
    ) -> [TISInputSource] {
        let targetID = bundleID
        let prefPrefix = preferredBundleURL.map { $0.standardizedFileURL.path + "/" }
        var byKey: [String: (TISInputSource, Bool)] = [:]
        var order: [String] = []

        func appendMatches(_ filter: CFDictionary) {
            let outcome = backend.createInputSourceList(
                filter: filter,
                includeAllInstalled: includeAllInstalled
            )
            if let diagnostic = outcome.diagnostic {
                backend.diagnostics.record(diagnostic)
            }
            for src in outcome.sources {
                let handle = KeyKeyTISSourceHandle(src)
                let sid = backend.propertyString(handle, kTISPropertyInputSourceID) ?? ""
                let stype = backend.propertyString(handle, kTISPropertyInputSourceType) ?? ""
                let matchesBundle: Bool = {
                    guard let pref = prefPrefix,
                          let url = backend.propertyURL(handle, kTISPropertyIconImageURL) else { return false }
                    return url.standardizedFileURL.path.hasPrefix(pref)
                }()
                let key = "\(sid)|\(stype)"
                if let existing = byKey[key] {
                    if !existing.1 && matchesBundle {
                        byKey[key] = (src, true)
                    }
                } else {
                    byKey[key] = (src, matchesBundle)
                    order.append(key)
                }
            }
        }

        appendMatches([kTISPropertyBundleID as String: targetID] as CFDictionary)
        appendMatches([kTISPropertyInputSourceID as String: targetID] as CFDictionary)
        return order.compactMap { byKey[$0] }
            .sorted { $0.1 && !$1.1 }
            .map { $0.0 }
    }

    /// Returns the single selectable `com.keithli.inputmethod.KeyKey` input source
    /// (`kTISTypeKeyboardInputMethodWithoutModes`, `IsSelectCapable == true`).
    static func primarySource(preferredBundleURL: URL? = Bundle.main.bundleURL) -> TISInputSource? {
        return primarySource(preferredBundleURL: preferredBundleURL, backend: Self.backend)
    }

    static func primarySource(
        preferredBundleURL: URL?,
        backend: KeyKeyTISBackend
    ) -> TISInputSource? {
        let targetID = bundleID
        let withoutModes = kTISTypeKeyboardInputMethodWithoutModes as String
        let sources = findSources(
            preferredBundleURL: preferredBundleURL,
            includeAllInstalled: true,
            backend: backend
        )
        func id(_ src: TISInputSource) -> String? {
            return backend.propertyString(KeyKeyTISSourceHandle(src), kTISPropertyInputSourceID)
        }
        func type(_ src: TISInputSource) -> String? {
            return backend.propertyString(KeyKeyTISSourceHandle(src), kTISPropertyInputSourceType)
        }
        func isSelectCapable(_ src: TISInputSource) -> Bool {
            return backend.propertyBool(KeyKeyTISSourceHandle(src), kTISPropertyInputSourceIsSelectCapable)
        }
        return sources.first(where: {
            id($0) == targetID
                && (type($0) ?? "") == withoutModes
                && isSelectCapable($0)
        }) ?? sources.first(where: {
            id($0) == targetID
                && isSelectCapable($0)
        }) ?? sources.first(where: {
            isSelectCapable($0)
        }) ?? sources.first(where: {
            id($0) == targetID
        })
    }

    static func isSelected() -> Bool {
        return isSelected(backend: Self.backend)
    }

    static func isSelected(backend: KeyKeyTISBackend) -> Bool {
        guard let src = backend.currentInputSource() else {
            return false
        }
        let targetID = bundleID
        if let bid = backend.propertyString(src, kTISPropertyBundleID),
           bid == targetID || bid.hasPrefix(targetID + ".") {
            return true
        }
        if let sid = backend.propertyString(src, kTISPropertyInputSourceID),
           sid == targetID || sid.hasPrefix(targetID + ".") {
            return true
        }
        return false
    }

    static func isEnabled(preferredBundleURL: URL? = Bundle.main.bundleURL) -> Bool {
        return isEnabled(preferredBundleURL: preferredBundleURL, backend: Self.backend)
    }

    static func isEnabled(preferredBundleURL: URL?, backend: KeyKeyTISBackend) -> Bool {
        if isSelected(backend: backend) {
            return true
        }
        guard isInEnabledInputSourcePrefs(targetBundleID: bundleID, backend: backend) else {
            return false
        }
        let activeInMenu = findSources(
            preferredBundleURL: preferredBundleURL,
            includeAllInstalled: false,
            backend: backend
        ).contains {
            let handle = KeyKeyTISSourceHandle($0)
            return backend.propertyBool(handle, kTISPropertyInputSourceIsSelectCapable)
                && backend.propertyBool(handle, kTISPropertyInputSourceIsEnabled)
        }
        if activeInMenu {
            return true
        }
        if let primary = primarySource(preferredBundleURL: preferredBundleURL, backend: backend) {
            let handle = KeyKeyTISSourceHandle(primary)
            return backend.propertyBool(handle, kTISPropertyInputSourceIsSelectCapable)
                && backend.propertyBool(handle, kTISPropertyInputSourceIsEnabled)
        }
        return false
    }

    private static let uiOrderPasteboardName = "AppleInputSourcesInUIOrderPasteboard" as CFString
    private static let uiOrderFlavorType = "AppleInputSourcesInUIOrderFlavor" as CFString
    static let selectInputSourceNotificationName = NSNotification.Name("com.keithli.KeyKey.SelectInputSource")

    /// Reads `HIToolbox`'s session-wide `"AppleInputSourcesInUIOrderPasteboard"` to check
    /// whether the single-source `WithoutModes` entry for `KeyKey` is present in the cached
    /// selectable UI-order array read by `TextInputMenuAgent` and `TextInputSwitcher`.
    static func isInUIOrderPasteboard(targetBundleID: String = bundleID) -> Bool {
        var pb: Pasteboard?
        guard PasteboardCreate(uiOrderPasteboardName, &pb) == noErr, let pb = pb else {
            return false
        }
        _ = PasteboardSynchronize(pb)
        var count: CFIndex = 0
        guard PasteboardGetItemCount(pb, &count) == noErr, count >= 1 else {
            return false
        }
        for idx in 1...count {
            var itemID: PasteboardItemID?
            guard PasteboardGetItemIdentifier(pb, idx, &itemID) == noErr, let itemID = itemID else {
                continue
            }
            var dataRef: CFData?
            guard PasteboardCopyItemFlavorData(pb, itemID, uiOrderFlavorType, &dataRef) == noErr,
                  let data = dataRef as Data?,
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) else {
                continue
            }
            let decision = KeyKeyTISPreferencesParser.parseEnabledEntries(
                plist,
                targetBundleID: targetBundleID
            )
            switch decision {
            case .enabled:
                return true
            case .malformed(let reason):
                backend.diagnostics.record(
                    "UI-order pasteboard entries malformed (\(reason)); treating as not present"
                )
                continue
            case .disabled:
                continue
            }
        }
        return false
    }

    @discardableResult
    private static func rebuildUIOrderPasteboardInProcess() -> Bool {
        let rebuilder = KeyKeyHIToolboxPasteboardRebuilder(
            lookup: symbolLookup,
            pasteboard: pasteboardBackend,
            diagnostics: backend.diagnostics
        )
        return rebuilder.rebuild().isAvailable
    }

    /// Heals stale session-wide `HIToolbox` `"AppleEnabledInputSourcesPasteboard"` and
    /// `"AppleInputSourcesInUIOrderPasteboard"` entries (only after the guarded HIToolbox
    /// symbol probe confirms the rebuild symbol is resolvable so existing pasteboards are never
    /// wiped without a rebuild) and broadcasts both `'isin'` and `'isen'` invalidation
    /// notifications so already-running apps set `sEnabledInputSourcesInvalidated` and refresh
    /// `sKeyboardInputSourcesArray`.
    /// Loop-safe: runtime callers pass `forceInstalledNotify: false` and return `false`
    /// immediately once `KeyKey` is present in the UI-order pasteboard.
    @discardableResult
    static func synchronizeSessionUIOrderPasteboard(forceInstalledNotify: Bool) -> Bool {
        return synchronizeSessionUIOrderPasteboard(
            forceInstalledNotify: forceInstalledNotify,
            backend: Self.backend
        )
    }

    @discardableResult
    static func synchronizeSessionUIOrderPasteboard(
        forceInstalledNotify: Bool,
        backend: KeyKeyTISBackend
    ) -> Bool {
        let enabledInPrefs = isInEnabledInputSourcePrefs(targetBundleID: bundleID, backend: backend)
        let missingFromUIOrder = enabledInPrefs && !isInUIOrderPasteboard()
        if !forceInstalledNotify && !missingFromUIOrder {
            return false
        }

        let shouldRebuildAndBroadcastEnabled = missingFromUIOrder || (forceInstalledNotify && enabledInPrefs)
        if shouldRebuildAndBroadcastEnabled {
            rebuildUIOrderPasteboardInProcess()
        }

        let dnc = DistributedNotificationCenter.default()
        if forceInstalledNotify {
            dnc.postNotificationName(
                NSNotification.Name("AppleInstalledInputSourcesChangedNotification"),
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
        }
        if shouldRebuildAndBroadcastEnabled {
            dnc.postNotificationName(
                NSNotification.Name("AppleEnabledInputSourcesChangedNotification"),
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
            dnc.postNotificationName(
                NSNotification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String),
                object: nil,
                userInfo: nil,
                deliverImmediately: true
            )
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
            return isInUIOrderPasteboard()
        }
        return false
    }

    @discardableResult
    static func selectIfEnabled(preferredBundleURL: URL? = Bundle.main.bundleURL) -> Bool {
        return selectIfEnabled(preferredBundleURL: preferredBundleURL, backend: Self.backend)
    }

    @discardableResult
    static func selectIfEnabled(preferredBundleURL: URL?, backend: KeyKeyTISBackend) -> Bool {
        _ = synchronizeSessionUIOrderPasteboard(forceInstalledNotify: false, backend: backend)
        guard isEnabled(preferredBundleURL: preferredBundleURL, backend: backend),
              let primary = primarySource(preferredBundleURL: preferredBundleURL, backend: backend) else {
            return false
        }
        let handle = KeyKeyTISSourceHandle(primary)
        guard backend.propertyBool(handle, kTISPropertyInputSourceIsSelectCapable) else {
            backend.diagnostics.record("TISSelectInputSource skipped: primary source is not select-capable")
            return false
        }
        let status = KeyKeyTISActionExecutor.select(handle, backend: backend)
        let ok = status.isSuccess
        if ok {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.10))
        }
        return ok
    }

    static func registerInputSource(_ url: URL) -> KeyKeyTISStatus {
        return KeyKeyTISActionExecutor.register(url: url, backend: Self.backend)
    }

    @discardableResult
    static func disableInputSource(_ src: TISInputSource) -> KeyKeyTISStatus {
        return disableInputSource(KeyKeyTISSourceHandle(src), backend: Self.backend)
    }

    @discardableResult
    static func disableInputSource(
        _ handle: KeyKeyTISSourceHandle,
        backend: KeyKeyTISBackend
    ) -> KeyKeyTISStatus {
        return KeyKeyTISActionExecutor.disable(handle, backend: backend)
    }

    /// Registers the single-source `WithoutModes` bundle and requests enablement via
    /// `TISEnableInputSource` on `com.keithli.inputmethod.KeyKey` (matching OpenVanilla 1.8.7).
    /// Never invokes `TISDisableInputSource` here (macOS 27 `cfprefsd` System Policy denies
    /// third-party writes to `com.apple.inputsources`, and any existing `WithoutModes` entry in
    /// `AppleEnabledThirdPartyInputSources` is already valid).
    static func registerAndRequestEnable(
        preferredBundleURL: URL = Bundle.main.bundleURL
    ) -> (regStatus: OSStatus, summary: String) {
        return registerAndRequestEnable(preferredBundleURL: preferredBundleURL, backend: Self.backend)
    }

    static func registerAndRequestEnable(
        preferredBundleURL: URL,
        backend: KeyKeyTISBackend
    ) -> (regStatus: OSStatus, summary: String) {
        let regStatus = KeyKeyTISActionExecutor.register(url: preferredBundleURL, backend: backend).rawOSStatus
        let healedUIOrder = synchronizeSessionUIOrderPasteboard(
            forceInstalledNotify: true,
            backend: backend
        )
        let activeInMenu = findSources(
            preferredBundleURL: preferredBundleURL,
            includeAllInstalled: false,
            backend: backend
        ).contains {
            let handle = KeyKeyTISSourceHandle($0)
            return backend.propertyBool(handle, kTISPropertyInputSourceIsSelectCapable)
                && backend.propertyBool(handle, kTISPropertyInputSourceIsEnabled)
        }
        if isSelected(backend: backend)
            || (isInEnabledInputSourcePrefs(targetBundleID: bundleID, backend: backend) && activeInMenu) {
            return (regStatus, healedUIOrder ? "already_enabled_rebuilt_uiorder" : "already_enabled")
        }

        guard let primary = primarySource(preferredBundleURL: preferredBundleURL, backend: backend) else {
            backend.diagnostics.record("No primary input source found for register/enable request")
            return (regStatus, "no_enable_capable_source")
        }
        let handle = KeyKeyTISSourceHandle(primary)
        guard backend.propertyBool(handle, kTISPropertyInputSourceIsEnableCapable) else {
            backend.diagnostics.record("Primary input source is not enable-capable")
            return (regStatus, "no_enable_capable_source")
        }

        let tid = backend.propertyString(handle, kTISPropertyInputSourceID) ?? bundleID
        let st = KeyKeyTISActionExecutor.enable(handle, backend: backend)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
        return (regStatus, "requested(\(tid))=\(st.isSuccess ? "ok" : "err(\(st.rawOSStatus))")")
    }
}

// MARK: - KeyKey.app InputMethodKit Server Delegate (Strict Offline Boundary)

public final class KeyKeyAppDelegate: NSObject, NSApplicationDelegate {
    public var server: IMKServer?
    public var runtime: KeyKeyRuntime?
    public var idleSession: KeyKeySession?
    public weak var activeController: KeyKeyInputController?

    public var platformDiagnostics = KeyKeyPlatformDiagnostics()
    public var workspaceOpener: KeyKeyWorkspaceOpening = KeyKeySystemWorkspaceOpener()
    public var menuBadgeSupport = KeyKeyMenuBadgeSupport()

    public let candidatePanel = KeyKeyCandidatePanelController()
    public let floatingBar = KeyKeyFloatingBarController()
    public let floatingInputBuffer = KeyKeyFloatingInputBufferController()
    public let toolTipAndToast = KeyKeyToolTipAndToastController()
    public let symbolPanel = KeyKeySymbolPanelController()
    public let punctuationKeyboard = KeyKeyPunctuationKeyboardController()

    private var globalMouseMonitor: Any?
    private var wasKeyKeyEnabled: Bool = false
    private var selectionChangeGeneration: UInt64 = 0
    private var spaceChangeGeneration: UInt64 = 0

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Accessory policy allows non-activating NSPanel overlays (Floating Bar, Candidate Window,
        // Symbol Picker) without appearing in the Dock or claiming the main menu bar.
        NSApp.setActivationPolicy(.accessory)
        _ = KeyKeyTISInputSources.registerInputSource(Bundle.main.bundleURL)
        _ = KeyKeyTISInputSources.synchronizeSessionUIOrderPasteboard(forceInstalledNotify: false)

        let dataDir = KeyKeyPlistStore.resolveDataDir()
        let userDir = KeyKeyPlistStore.resolveUserConfigDir()
        let rt = KeyKeyRuntime(dataDir: dataDir, userDir: userDir)
        if !rt.isInitialized {
            NSLog("[KeyKeyMac] Engine runtime initialization failed: %@", rt.lastError)
        }
        self.runtime = rt

        let idle = rt.createSession()
        idle.activate()
        self.idleSession = idle
        restoreIdleFloatingBarCallbacks()

        let selectOnLaunch = CommandLine.arguments.contains("--select-on-launch")
        let connName = (Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String)
            ?? "KeyKey_1_Connection"
        let bundleId = Bundle.main.bundleIdentifier ?? "com.keithli.inputmethod.KeyKey"
        self.server = IMKServer(name: connName, bundleIdentifier: bundleId)

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(
            self,
            selector: #selector(handleConfigReload(_:)),
            name: KeyKeyPlistStore.reloadNotificationName,
            object: nil
        )
        dnc.addObserver(
            self,
            selector: #selector(handleSelectedInputSourceChanged(_:)),
            name: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil
        )
        dnc.addObserver(
            self,
            selector: #selector(handleEnabledInputSourcesChanged(_:)),
            name: NSNotification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String),
            object: nil
        )
        dnc.addObserver(
            self,
            selector: #selector(handleSelectInputSourceRequest(_:)),
            name: KeyKeyTISInputSources.selectInputSourceNotificationName,
            object: nil
        )
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(handleActiveSpaceDidChange(_:)),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenParametersChanged(_:)),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        wasKeyKeyEnabled = isKeyKeyEnabledInputSource()

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            self?.activeController?.cancelPendingShiftTapFromGlobalClick()
            self?.toolTipAndToast.dismissToolTip()
        }

        let generationBeforeLaunchSelect = selectionChangeGeneration
        let launchSelected = selectOnLaunch ? selectKeyKeyInputSourceIfEnabled() : false
        if isKeyKeySelectedInputSource() {
            refreshFloatingBar()
        }
        // Retry once only if the launch attempt failed and no newer selection (including the user's own) happened since.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) { [weak self] in
            guard let self = self else { return }
            if selectOnLaunch && !launchSelected
                && self.selectionChangeGeneration == generationBeforeLaunchSelect
                && !self.isKeyKeySelectedInputSource() {
                _ = self.selectKeyKeyInputSourceIfEnabled()
            }
            if self.isKeyKeySelectedInputSource() {
                self.refreshFloatingBar()
            }
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        if let mon = globalMouseMonitor {
            NSEvent.removeMonitor(mon)
            globalMouseMonitor = nil
        }
        idleSession?.deactivate()
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
    }

    public func isKeyKeySelectedInputSource() -> Bool {
        return KeyKeyTISInputSources.isSelected()
    }

    public func isKeyKeyEnabledInputSource() -> Bool {
        return KeyKeyTISInputSources.isEnabled()
    }

    @discardableResult
    public func selectKeyKeyInputSourceIfEnabled() -> Bool {
        return KeyKeyTISInputSources.selectIfEnabled()
    }

    public func hideTransientPanels() {
        candidatePanel.hide()
        floatingInputBuffer.hide()
        toolTipAndToast.dismissToolTip()
    }

    public func hideAllPanels() {
        hideTransientPanels()
        floatingBar.hide()
        symbolPanel.hide()
        punctuationKeyboard.hide()
    }

    public func refreshFloatingBar(preferredScreenFrame: NSRect? = nil) {
        if let ctrl = activeController {
            ctrl.refreshFloatingBar()
            return
        }
        guard let s = idleSession else { return }
        _ = s.runtime.checkAndReloadConfigOnActivationIfIdle(for: s)
        let state = KeyKeyFloatingBarState(
            imId: s.runtime.primaryInputMethod(),
            imName: s.runtime.primaryInputMethodLocalizedName(),
            isAlphanumeric: s.isAlphanumericMode(),
            isFullWidth: s.isFullWidthMode,
            isSimplified: s.runtime.isSimplifiedChineseEnabled(),
            appearance: s.runtime.appearanceSettings
        )
        floatingBar.update(state: state, preferredScreenFrame: preferredScreenFrame)
    }

    /// Re-attaches all visible IME `NSPanel` windows onto the currently active macOS Desktop/Space
    /// (Issue #12) and reconciles screen bounds across multi-display Spaces.
    public func reassertVisiblePanelsForActiveSpace(
        forceReattach: Bool = true,
        preferredScreenFrame: NSRect? = nil
    ) {
        let shouldShow = (activeController != nil) || isKeyKeySelectedInputSource()
        guard shouldShow else {
            hideAllPanels()
            return
        }
        let targetScreen = preferredScreenFrame
            ?? activeController?.activeScreenVisibleFrame()
            ?? KeyKeyPanelPositioning.screenFrame(containing: NSEvent.mouseLocation)

        if floatingBar.isVisible {
            floatingBar.reassertOnActiveSpace(
                preferredScreenFrame: targetScreen,
                forceReattach: forceReattach
            )
        } else {
            refreshFloatingBar(preferredScreenFrame: targetScreen)
        }
        candidatePanel.reassertOnActiveSpace(forceReattach: forceReattach)
        floatingInputBuffer.reassertOnActiveSpace(forceReattach: forceReattach)
        toolTipAndToast.reassertOnActiveSpace(forceReattach: forceReattach)
        symbolPanel.reassertOnActiveSpace(forceReattach: forceReattach)
        punctuationKeyboard.reassertOnActiveSpace(forceReattach: forceReattach)
    }

    @objc private func handleActiveSpaceDidChange(_ note: Notification) {
        spaceChangeGeneration &+= 1
        let gen = spaceChangeGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.spaceChangeGeneration == gen else { return }
            self.reassertVisiblePanelsForActiveSpace(forceReattach: true)
        }
        // Re-assert once more after macOS Spaces/Mission Control slide animation settles.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self = self, self.spaceChangeGeneration == gen else { return }
            self.reassertVisiblePanelsForActiveSpace(forceReattach: true)
        }
    }

    @objc private func handleScreenParametersChanged(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.reassertVisiblePanelsForActiveSpace(forceReattach: false)
        }
    }

    /// Defers hiding persistent panels briefly so app-to-app focus switches stay flicker-free.
    /// Keeps the Floating Bar visible as long as KeyKey remains the selected macOS input source,
    /// hiding it cleanly as soon as the user switches away to ABC or another input source.
    public func scheduleDeactivateCleanup() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self = self, self.activeController == nil else { return }
            if self.isKeyKeySelectedInputSource() {
                self.refreshFloatingBar()
            } else {
                self.hideAllPanels()
            }
        }
    }

    /// Wires Floating Bar actions to operate cleanly even when no editable text field is focused,
    /// and clears stale IMKInputController panel callbacks so idle symbol/keyboard clicks never insert
    /// text into a previously deactivated client.
    public func restoreIdleFloatingBarCallbacks() {
        candidatePanel.onSelectPageIndex = nil
        candidatePanel.onChangePage = nil
        symbolPanel.onSelectSymbolText = nil
        punctuationKeyboard.onSelectText = nil

        floatingBar.onCycleIM = { [weak self] in
            guard let self = self, let s = self.idleSession else { return }
            _ = s.cycleInputMethodWithToast()
            self.refreshFloatingBar()
        }
        floatingBar.onToggleAlpha = { [weak self] in
            guard let self = self, let s = self.idleSession else { return }
            _ = s.toggleAlphanumericModeWithToast()
            self.refreshFloatingBar()
        }
        floatingBar.onToggleFullWidth = { [weak self] in
            guard let self = self, let s = self.idleSession else { return }
            _ = s.toggleFullWidthModeWithToast()
            self.refreshFloatingBar()
        }
        floatingBar.onToggleSimplified = { [weak self] in
            guard let self = self, let s = self.idleSession else { return }
            _ = s.toggleSimplifiedChineseWithToast()
            self.refreshFloatingBar()
        }
        floatingBar.onToggleSymbols = { [weak self] in
            guard let self = self, let s = self.idleSession else { return }
            self.toolTipAndToast.dismissToolTip()
            self.symbolPanel.toggle(
                categories: s.runtime.symbolCategories(),
                appearance: s.runtime.appearanceSettings,
                caretRect: NSRect(x: 320, y: 260, width: 2, height: 18)
            )
        }
        floatingBar.onToggleKeyboard = { [weak self] in
            guard let self = self, let s = self.idleSession else { return }
            self.toolTipAndToast.dismissToolTip()
            self.punctuationKeyboard.toggle(
                appearance: s.runtime.appearanceSettings,
                caretRect: NSRect(x: 320, y: 260, width: 2, height: 18)
            )
        }
        floatingBar.onBuildMenu = { [weak self] in
            if let ctrl = self?.activeController {
                return ctrl.menu() ?? NSMenu()
            }
            return self?.buildIdleMenu() ?? NSMenu()
        }
        floatingBar.onPersistPosition = { [weak self] x, y in
            guard let self = self, let rt = self.runtime else { return }
            let plistPath = KeyKeyPlistStore.pathForModule(userDir: rt.userDirectory)
            if let handle = KeyKeyPlistHandle(path: plistPath, readIfExists: true) {
                handle.setString("FloatingBarPosX", "\(x)")
                handle.setString("FloatingBarPosY", "\(y)")
                handle.write()
            }
        }
    }

    private func buildIdleMenu() -> NSMenu {
        let m = NSMenu(title: "KeyKey")
        guard let s = idleSession else { return m }
        let cfg = s.runtime.appearanceSettings
        let lang = cfg.uiLanguage
        let primary = s.runtime.primaryInputMethod()

        let allIMs = s.runtime.availableInputMethods()
        var imTagMap: [Int: String] = [:]
        for (idx, im) in allIMs.enumerated() {
            let tag = KeyKeyInputController.imMenuTagBase + idx
            imTagMap[tag] = im.identifier
            guard !im.suppressed else { continue }
            let item = NSMenuItem(title: im.localizedName, action: #selector(idleSelectIM(_:)), keyEquivalent: "")
            item.target = self
            item.tag = tag
            item.representedObject = im.identifier
            item.state = (im.identifier == primary) ? .on : .off
            _ = menuBadgeSupport.applyBadge(
                KeyKeyLocalization.inputMethodBadge(identifier: im.identifier, localizedName: im.localizedName),
                to: item,
                diagnostics: platformDiagnostics
            )
            m.addItem(item)
        }
        KeyKeyInputController.recordMenuTagTables(imByTag: imTagMap)
        m.addItem(.separator())

        let simpItem = NSMenuItem(
            title: KeyKeyLocalization.t(lang, zhHK: "簡體中文輸出", zhCN: "简体中文输出", en: "Simplified Chinese Output"),
            action: #selector(idleToggleSimplified(_:)),
            keyEquivalent: ""
        )
        simpItem.target = self
        simpItem.state = s.runtime.isSimplifiedChineseEnabled() ? .on : .off
        m.addItem(simpItem)

        let floatItem = NSMenuItem(
            title: KeyKeyLocalization.t(lang, zhHK: "顯示浮動狀態列", zhCN: "显示浮动状态栏", en: "Show Floating Status Bar"),
            action: #selector(idleToggleFloatingBar(_:)),
            keyEquivalent: ""
        )
        floatItem.target = self
        floatItem.state = cfg.showFloatingBar ? .on : .off
        m.addItem(floatItem)

        m.addItem(.separator())

        let updateItem = NSMenuItem(
            title: KeyKeyLocalization.t(lang, zhHK: "檢查更新...", zhCN: "检查更新...", en: "Check for Updates..."),
            action: #selector(idleOpenUpdates(_:)),
            keyEquivalent: ""
        )
        updateItem.target = self
        m.addItem(updateItem)

        let prefsItem = NSMenuItem(
            title: KeyKeyLocalization.t(lang, zhHK: "偏好設定...", zhCN: "偏好设置...", en: "Preferences..."),
            action: #selector(idleOpenPreferences(_:)),
            keyEquivalent: ""
        )
        prefsItem.target = self
        m.addItem(prefsItem)

        return m
    }

    @objc private func idleSelectIM(_ sender: NSMenuItem) {
        guard let s = idleSession,
              let id = KeyKeyInputController.resolveInputMethodIdentifier(for: sender, runtime: s.runtime) else { return }
        _ = s.selectInputMethodWithToast(id)
        s.runtime.checkConfigStampsNow(signaled: true)
        refreshFloatingBar()
    }

    @objc private func idleToggleSimplified(_ sender: NSMenuItem) {
        guard let s = idleSession else { return }
        _ = s.toggleSimplifiedChineseWithToast()
        s.runtime.checkConfigStampsNow(signaled: true)
        refreshFloatingBar()
    }

    @objc private func idleToggleFloatingBar(_ sender: NSMenuItem) {
        guard let rt = runtime else { return }
        let nextShow = !rt.appearanceSettings.showFloatingBar
        let plistPath = KeyKeyPlistStore.pathForModule(userDir: rt.userDirectory)
        if let handle = KeyKeyPlistHandle(path: plistPath, readIfExists: true) {
            handle.setString("ShouldShowFloatingBar", nextShow ? "true" : "false")
            handle.write()
        }
        rt.checkConfigStampsNow(signaled: true)
        refreshFloatingBar()
    }

    @objc private func idleOpenPreferences(_ sender: NSMenuItem) {
        toolTipAndToast.dismissToolTip()
        launchPreferencesApp(tab: nil)
    }

    @objc private func idleOpenUpdates(_ sender: NSMenuItem) {
        toolTipAndToast.dismissToolTip()
        launchPreferencesApp(tab: "update")
    }

    @objc private func handleSelectInputSourceRequest(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let generationBeforeSelect = self.selectionChangeGeneration
            let selected = self.selectKeyKeyInputSourceIfEnabled()
            if self.isKeyKeySelectedInputSource() {
                self.refreshFloatingBar()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) { [weak self] in
                guard let self = self else { return }
                if !selected
                    && self.selectionChangeGeneration == generationBeforeSelect
                    && !self.isKeyKeySelectedInputSource() {
                    _ = self.selectKeyKeyInputSourceIfEnabled()
                }
                if self.isKeyKeySelectedInputSource() {
                    self.refreshFloatingBar()
                }
            }
        }
    }

    @objc private func handleSelectedInputSourceChanged(_ note: Notification) {
        selectionChangeGeneration &+= 1
        let syncVisibility: () -> Void = { [weak self] in
            guard let self = self else { return }
            if self.isKeyKeySelectedInputSource() {
                self.refreshFloatingBar()
            } else {
                self.hideAllPanels()
            }
        }
        DispatchQueue.main.async(execute: syncVisibility)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: syncVisibility)
    }

    @objc private func handleEnabledInputSourcesChanged(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let nowEnabled = self.isKeyKeyEnabledInputSource()
            let justEnabled = !self.wasKeyKeyEnabled && nowEnabled
            self.wasKeyKeyEnabled = nowEnabled
            if justEnabled {
                if self.selectKeyKeyInputSourceIfEnabled() || self.isKeyKeySelectedInputSource() {
                    self.refreshFloatingBar()
                } else {
                    self.hideAllPanels()
                }
            } else if !nowEnabled {
                self.hideAllPanels()
            } else if self.isKeyKeySelectedInputSource() {
                self.refreshFloatingBar()
            }
        }
    }

    @objc private func handleConfigReload(_ note: Notification) {
        runtime?.checkConfigStampsNow(signaled: true)
        if let ctrl = activeController {
            ctrl.handleConfigReloadNotification()
        } else if isKeyKeySelectedInputSource() {
            refreshFloatingBar()
        }
    }

    /// Launches standalone `KeyKeyPreferences.app` bundled in `Contents/SharedSupport/KeyKeyPreferences.app`.
    public func launchPreferencesApp(tab: String?) {
        let sharedSupport = URL(fileURLWithPath: Bundle.main.bundlePath)
            .appendingPathComponent("Contents/SharedSupport/KeyKeyPreferences.app")
        let fallback = URL(fileURLWithPath: Bundle.main.bundlePath)
            .deletingLastPathComponent()
            .appendingPathComponent("KeyKeyPreferences.app")
        let appURL = FileManager.default.fileExists(atPath: sharedSupport.path) ? sharedSupport : fallback

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        if let tab = tab, !tab.isEmpty {
            config.arguments = ["--tab", tab]
            DistributedNotificationCenter.default().postNotificationName(
                KeyKeyPlistStore.openPreferencesTabNotification,
                object: tab,
                userInfo: nil,
                deliverImmediately: true
            )
        }
        workspaceOpener.openApplication(at: appURL, configuration: config) { [weak self] result in
            if case .failure(let error) = result {
                self?.platformDiagnostics.record(
                    "Failed to open KeyKeyPreferences.app at \(appURL.path): \(error.localizedDescription). "
                        + "Ensure KeyKeyPreferences.app is installed in Contents/SharedSupport."
                )
            }
        }
    }
}
