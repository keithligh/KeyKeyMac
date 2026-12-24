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

    static func string(_ src: TISInputSource, _ key: CFString) -> String? {
        guard let raw = TISGetInputSourceProperty(src, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    static func bool(_ src: TISInputSource, _ key: CFString) -> Bool {
        guard let raw = TISGetInputSourceProperty(src, key) else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(raw).takeUnretainedValue())
    }

    static func iconURL(_ src: TISInputSource) -> URL? {
        guard let raw = TISGetInputSourceProperty(src, kTISPropertyIconImageURL) else { return nil }
        return Unmanaged<CFURL>.fromOpaque(raw).takeUnretainedValue() as URL
    }

    /// Reads both `com.apple.inputsources` (`AppleEnabledThirdPartyInputSources`, macOS 14–27) and
    /// `com.apple.HIToolbox` (`AppleEnabledInputSources`, macOS 13 & first-party) to check whether
    /// the single-source `WithoutModes` bundle entry is present in the user's enabled input sources.
    static func isInEnabledInputSourcePrefs(targetBundleID: String = bundleID) -> Bool {
        let domains: [(CFString, CFString)] = [
            ("com.apple.inputsources" as CFString, "AppleEnabledThirdPartyInputSources" as CFString),
            ("com.apple.HIToolbox" as CFString, "AppleEnabledInputSources" as CFString)
        ]
        for (domain, key) in domains {
            CFPreferencesAppSynchronize(domain)
            if let raw = CFPreferencesCopyAppValue(key, domain),
               let entries = raw as? [[String: Any]],
               entries.contains(where: { entry in
                   (entry["Bundle ID"] as? String) == targetBundleID
                       && (entry["Input Mode"] as? String) == nil
               }) {
                return true
            }
        }
        return false
    }

    static func findSources(
        preferredBundleURL: URL? = Bundle.main.bundleURL,
        includeAllInstalled: Bool = true
    ) -> [TISInputSource] {
        let targetID = bundleID
        let prefPrefix = preferredBundleURL.map { $0.standardizedFileURL.path + "/" }
        var byKey: [String: (TISInputSource, Bool)] = [:]
        var order: [String] = []

        func appendMatches(_ filter: CFDictionary) {
            guard let list = TISCreateInputSourceList(filter, includeAllInstalled)?.takeRetainedValue() as? [TISInputSource] else {
                return
            }
            for src in list {
                let sid = string(src, kTISPropertyInputSourceID) ?? ""
                let stype = string(src, kTISPropertyInputSourceType) ?? ""
                let matchesBundle: Bool = {
                    guard let pref = prefPrefix, let url = iconURL(src) else { return false }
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
        let targetID = bundleID
        let withoutModes = kTISTypeKeyboardInputMethodWithoutModes as String
        let sources = findSources(preferredBundleURL: preferredBundleURL, includeAllInstalled: true)
        return sources.first(where: {
            string($0, kTISPropertyInputSourceID) == targetID
                && (string($0, kTISPropertyInputSourceType) ?? "") == withoutModes
                && bool($0, kTISPropertyInputSourceIsSelectCapable)
        }) ?? sources.first(where: {
            string($0, kTISPropertyInputSourceID) == targetID
                && bool($0, kTISPropertyInputSourceIsSelectCapable)
        }) ?? sources.first(where: {
            bool($0, kTISPropertyInputSourceIsSelectCapable)
        }) ?? sources.first(where: {
            string($0, kTISPropertyInputSourceID) == targetID
        })
    }

    static func isSelected() -> Bool {
        guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return false
        }
        let targetID = bundleID
        if let bid = string(src, kTISPropertyBundleID),
           bid == targetID || bid.hasPrefix(targetID + ".") {
            return true
        }
        if let sid = string(src, kTISPropertyInputSourceID),
           sid == targetID || sid.hasPrefix(targetID + ".") {
            return true
        }
        return false
    }

    static func isEnabled(preferredBundleURL: URL? = Bundle.main.bundleURL) -> Bool {
        if isSelected() {
            return true
        }
        guard isInEnabledInputSourcePrefs() else {
            return false
        }
        let activeInMenu = findSources(preferredBundleURL: preferredBundleURL, includeAllInstalled: false)
            .contains {
                bool($0, kTISPropertyInputSourceIsSelectCapable)
                    && bool($0, kTISPropertyInputSourceIsEnabled)
            }
        if activeInMenu {
            return true
        }
        if let primary = primarySource(preferredBundleURL: preferredBundleURL) {
            return bool(primary, kTISPropertyInputSourceIsSelectCapable)
                && bool(primary, kTISPropertyInputSourceIsEnabled)
        }
        return false
    }

    private static let uiOrderPasteboardName = "AppleInputSourcesInUIOrderPasteboard" as CFString
    private static let uiOrderFlavorType = "AppleInputSourcesInUIOrderFlavor" as CFString
    private static let enabledPasteboardName = "AppleEnabledInputSourcesPasteboard" as CFString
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
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
                  let entries = plist as? [[String: Any]] else {
                continue
            }
            if entries.contains(where: { entry in
                (entry["Bundle ID"] as? String) == targetBundleID
                    && (entry["Input Mode"] as? String) == nil
            }) {
                return true
            }
        }
        return false
    }

    private static func clearPasteboard(named name: CFString) {
        var pb: Pasteboard?
        guard PasteboardCreate(name, &pb) == noErr, let pb = pb else {
            return
        }
        _ = PasteboardSynchronize(pb)
        _ = PasteboardClear(pb)
        _ = PasteboardSynchronize(pb)
    }

    @discardableResult
    private static func rebuildUIOrderPasteboardInProcess() -> Bool {
        let path = "/System/Library/Frameworks/Carbon.framework/Frameworks/HIToolbox.framework/HIToolbox"
        guard let handle = dlopen(path, RTLD_LAZY) else {
            NSLog("[KeyKeyMac] HIToolbox dlopen failed; keeping existing input source pasteboards")
            return false
        }
        defer { dlclose(handle) }
        guard let copySym = dlsym(handle, "_TSMCopySelectableInputSourcesInUIOrder") else {
            NSLog("[KeyKeyMac] _TSMCopySelectableInputSourcesInUIOrder unavailable; keeping existing input source pasteboards")
            return false
        }
        clearPasteboard(named: enabledPasteboardName)
        clearPasteboard(named: uiOrderPasteboardName)
        if let invSym = dlsym(handle, "_InvalidateAllEnabledInputSourceState") {
            typealias InvFn = @convention(c) () -> Void
            let invFn = unsafeBitCast(invSym, to: InvFn.self)
            invFn()
        }
        // Repopulate HIToolbox's IntlDataCache.le.kbdx and AppleEnabledInputSourcesPasteboard
        // synchronously in-process before rebuilding AppleInputSourcesInUIOrderPasteboard.
        _ = TISCreateInputSourceList(nil, false)?.takeRetainedValue()
        typealias CopyFn = @convention(c) () -> Unmanaged<CFArray>?
        let copyFn = unsafeBitCast(copySym, to: CopyFn.self)
        _ = copyFn()?.takeRetainedValue()
        return true
    }

    /// Heals stale session-wide `HIToolbox` `"AppleEnabledInputSourcesPasteboard"` and
    /// `"AppleInputSourcesInUIOrderPasteboard"` entries (only after verifying `HIToolbox`
    /// `_TSMCopySelectableInputSourcesInUIOrder` is resolvable so existing pasteboards are never
    /// wiped without a rebuild) and broadcasts both `'isin'` and `'isen'` invalidation
    /// notifications so already-running apps set `sEnabledInputSourcesInvalidated` and refresh
    /// `sKeyboardInputSourcesArray`.
    /// Loop-safe: runtime callers pass `forceInstalledNotify: false` and return `false`
    /// immediately once `KeyKey` is present in the UI-order pasteboard.
    @discardableResult
    static func synchronizeSessionUIOrderPasteboard(forceInstalledNotify: Bool) -> Bool {
        let enabledInPrefs = isInEnabledInputSourcePrefs()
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
        _ = synchronizeSessionUIOrderPasteboard(forceInstalledNotify: false)
        guard isEnabled(preferredBundleURL: preferredBundleURL),
              let primary = primarySource(preferredBundleURL: preferredBundleURL),
              bool(primary, kTISPropertyInputSourceIsSelectCapable) else {
            return false
        }
        let ok = (TISSelectInputSource(primary) == noErr)
        if ok {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.10))
        }
        return ok
    }

    /// Registers the single-source `WithoutModes` bundle and requests enablement via
    /// `TISEnableInputSource` on `com.keithli.inputmethod.KeyKey` (matching OpenVanilla 1.8.7).
    /// Never invokes `TISDisableInputSource` here (macOS 27 `cfprefsd` System Policy denies
    /// third-party writes to `com.apple.inputsources`, and any existing `WithoutModes` entry in
    /// `AppleEnabledThirdPartyInputSources` is already valid).
    static func registerAndRequestEnable(
        preferredBundleURL: URL = Bundle.main.bundleURL
    ) -> (regStatus: OSStatus, summary: String) {
        let regStatus = TISRegisterInputSource(preferredBundleURL as CFURL)
        let healedUIOrder = synchronizeSessionUIOrderPasteboard(forceInstalledNotify: true)
        let activeInMenu = findSources(preferredBundleURL: preferredBundleURL, includeAllInstalled: false)
            .contains {
                bool($0, kTISPropertyInputSourceIsSelectCapable)
                    && bool($0, kTISPropertyInputSourceIsEnabled)
            }
        if isSelected() || (isInEnabledInputSourcePrefs() && activeInMenu) {
            return (regStatus, healedUIOrder ? "already_enabled_rebuilt_uiorder" : "already_enabled")
        }

        guard let primary = primarySource(preferredBundleURL: preferredBundleURL),
              bool(primary, kTISPropertyInputSourceIsEnableCapable) else {
            return (regStatus, "no_enable_capable_source")
        }

        let tid = string(primary, kTISPropertyInputSourceID) ?? bundleID
        let st = TISEnableInputSource(primary)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
        return (regStatus, "requested(\(tid))=\(st == noErr ? "ok" : "err(\(st))")")
    }
}

// MARK: - KeyKey.app InputMethodKit Server Delegate (Strict Offline Boundary)

public final class KeyKeyAppDelegate: NSObject, NSApplicationDelegate {
    public var server: IMKServer?
    public var runtime: KeyKeyRuntime?
    public var idleSession: KeyKeySession?
    public weak var activeController: KeyKeyInputController?

    public let candidatePanel = KeyKeyCandidatePanelController()
    public let floatingBar = KeyKeyFloatingBarController()
    public let floatingInputBuffer = KeyKeyFloatingInputBufferController()
    public let toolTipAndToast = KeyKeyToolTipAndToastController()
    public let symbolPanel = KeyKeySymbolPanelController()
    public let punctuationKeyboard = KeyKeyPunctuationKeyboardController()

    private var globalMouseMonitor: Any?
    private var wasKeyKeyEnabled: Bool = false
    private var selectionChangeGeneration: UInt64 = 0

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Accessory policy allows non-activating NSPanel overlays (Floating Bar, Candidate Window,
        // Symbol Picker) without appearing in the Dock or claiming the main menu bar.
        NSApp.setActivationPolicy(.accessory)
        _ = TISRegisterInputSource(Bundle.main.bundleURL as CFURL)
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

    public func refreshFloatingBar() {
        if let ctrl = activeController {
            ctrl.refreshFloatingBar()
            return
        }
        guard let s = idleSession else { return }
        s.runtime.checkAndReloadConfigIfNeeded(force: false, signaled: false)
        let state = KeyKeyFloatingBarState(
            imId: s.runtime.primaryInputMethod(),
            imName: s.runtime.primaryInputMethodLocalizedName(),
            isAlphanumeric: s.isAlphanumericMode(),
            isFullWidth: s.isFullWidthMode,
            isSimplified: s.runtime.isSimplifiedChineseEnabled(),
            appearance: s.runtime.appearanceSettings
        )
        floatingBar.update(state: state)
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

        for im in s.runtime.availableInputMethods() where !im.suppressed {
            let item = NSMenuItem(title: im.localizedName, action: #selector(idleSelectIM(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = im.identifier
            item.state = (im.identifier == primary) ? .on : .off
            if #available(macOS 14.0, *) {
                item.badge = NSMenuItemBadge(string: KeyKeyLocalization.inputMethodBadge(identifier: im.identifier, localizedName: im.localizedName))
            }
            m.addItem(item)
        }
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
        guard let id = sender.representedObject as? String, let s = idleSession else { return }
        _ = s.selectInputMethodWithToast(id)
        refreshFloatingBar()
    }

    @objc private func idleToggleSimplified(_ sender: NSMenuItem) {
        guard let s = idleSession else { return }
        _ = s.toggleSimplifiedChineseWithToast()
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
        NSWorkspace.shared.openApplication(at: appURL, configuration: config) { _, err in
            if let err = err {
                NSLog("[KeyKeyMac] Failed to open KeyKeyPreferences.app: %@", err.localizedDescription)
            }
        }
    }
}
