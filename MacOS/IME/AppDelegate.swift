import AppKit
import Carbon.HIToolbox
import InputMethodKit

// MARK: - Single Source of Truth for Carbon HIToolbox Input Source Discovery & Control

internal enum KeyKeyTISInputSources {
    static var bundleID: String {
        Bundle.main.bundleIdentifier ?? "com.keithli.inputmethod.KeyKey"
    }

    static var mainModeID: String {
        bundleID + ".Main"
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

    static func isParentSource(_ src: TISInputSource) -> Bool {
        let stype = string(src, kTISPropertyInputSourceType) ?? ""
        return stype == (kTISTypeKeyboardInputMethodModeEnabled as String)
            || stype == (kTISTypeKeyboardInputMethodWithoutModes as String)
    }

    static func findSources(
        preferredBundleURL: URL? = Bundle.main.bundleURL,
        includeAllInstalled: Bool = true
    ) -> [TISInputSource] {
        let targetID = bundleID
        let mainID = mainModeID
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
        appendMatches([kTISPropertyInputSourceID as String: mainID] as CFDictionary)
        return order.compactMap { byKey[$0] }
            .sorted { $0.1 && !$1.1 }
            .map { $0.0 }
    }

    static func pickSelectableTarget(from sources: [TISInputSource]) -> TISInputSource? {
        let mainID = mainModeID
        return sources.first(where: {
            string($0, kTISPropertyInputSourceID) == mainID
                && bool($0, kTISPropertyInputSourceIsSelectCapable)
                && bool($0, kTISPropertyInputSourceIsEnabled)
        }) ?? sources.first(where: {
            bool($0, kTISPropertyInputSourceIsSelectCapable)
                && bool($0, kTISPropertyInputSourceIsEnabled)
        }) ?? sources.first(where: {
            string($0, kTISPropertyInputSourceID) == mainID
                && bool($0, kTISPropertyInputSourceIsSelectCapable)
        }) ?? sources.first(where: {
            bool($0, kTISPropertyInputSourceIsSelectCapable)
        })
    }

    /// Queries ONLY active input menu entries (`includeAllInstalled: false`) per TextInputSources.h.
    /// Immune to macOS 12+ false-positive `kTISPropertyInputSourceIsEnabled == true` from `tsInputModeDefaultStateKey`.
    static func activeSelectableTarget(preferredBundleURL: URL? = Bundle.main.bundleURL) -> TISInputSource? {
        let activeSources = findSources(preferredBundleURL: preferredBundleURL, includeAllInstalled: false)
        let mainID = mainModeID
        return activeSources.first(where: {
            string($0, kTISPropertyInputSourceID) == mainID
                && bool($0, kTISPropertyInputSourceIsSelectCapable)
                && bool($0, kTISPropertyInputSourceIsEnabled)
        }) ?? activeSources.first(where: {
            bool($0, kTISPropertyInputSourceIsSelectCapable)
                && bool($0, kTISPropertyInputSourceIsEnabled)
        })
    }

    static func isParentActiveInList(preferredBundleURL: URL? = Bundle.main.bundleURL) -> Bool {
        let activeSources = findSources(preferredBundleURL: preferredBundleURL, includeAllInstalled: false)
        return activeSources.contains(where: {
            isParentSource($0) && bool($0, kTISPropertyInputSourceIsEnabled)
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
        return activeSelectableTarget(preferredBundleURL: preferredBundleURL) != nil
    }

    @discardableResult
    static func selectIfEnabled(preferredBundleURL: URL? = Bundle.main.bundleURL) -> Bool {
        guard let target = activeSelectableTarget(preferredBundleURL: preferredBundleURL) else {
            return false
        }
        return TISSelectInputSource(target) == noErr
    }

    /// Requests enabling the selectable child mode (`com.keithli.inputmethod.KeyKey.Main`) whenever it is
    /// absent from the user's active input menu (`includeAllInstalled: false`). Never skips the child mode
    /// based on `tsInputModeDefaultStateKey` `IsEnabled == true` from `includeAllInstalled: true`.
    static func requestEnableMainMode(preferredBundleURL: URL? = Bundle.main.bundleURL) -> String {
        if isEnabled(preferredBundleURL: preferredBundleURL) {
            return "already_enabled"
        }

        let modeType = kTISTypeKeyboardInputMode as String
        let installed = findSources(preferredBundleURL: preferredBundleURL, includeAllInstalled: true)
        let installedMode = installed.first(where: {
            string($0, kTISPropertyInputSourceID) == mainModeID
                && (string($0, kTISPropertyInputSourceType) ?? "") == modeType
                && bool($0, kTISPropertyInputSourceIsEnableCapable)
        }) ?? installed.first(where: {
            (string($0, kTISPropertyInputSourceType) ?? "") == modeType
                && bool($0, kTISPropertyInputSourceIsEnableCapable)
        })
        let installedParent = installed.first(where: {
            isParentSource($0) && bool($0, kTISPropertyInputSourceIsEnableCapable)
        })

        let summary: String
        if let mode = installedMode {
            let tid = string(mode, kTISPropertyInputSourceID) ?? mainModeID
            let st = TISEnableInputSource(mode)
            if st != noErr, let parent = installedParent {
                let pSt = TISEnableInputSource(parent)
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
                let refreshed = findSources(preferredBundleURL: preferredBundleURL, includeAllInstalled: true)
                let refreshedMode = refreshed.first(where: {
                    string($0, kTISPropertyInputSourceID) == tid
                        && bool($0, kTISPropertyInputSourceIsEnableCapable)
                }) ?? mode
                let mSt = TISEnableInputSource(refreshedMode)
                summary = "requested_parent(\(pSt))+mode(\(tid))=\(mSt == noErr ? "ok" : "err(\(mSt))")"
            } else {
                summary = "requested(\(tid))=\(st == noErr ? "ok" : "err(\(st))")"
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
            if isEnabled(preferredBundleURL: preferredBundleURL),
               !isParentActiveInList(preferredBundleURL: preferredBundleURL),
               let parent = installedParent {
                _ = TISEnableInputSource(parent)
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
            }
        } else if let parent = installedParent {
            let tid = string(parent, kTISPropertyInputSourceID) ?? bundleID
            let st = TISEnableInputSource(parent)
            summary = "requested(\(tid))=\(st == noErr ? "ok" : "err(\(st))")"
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
        } else {
            summary = "no_enable_capable_source"
        }

        return summary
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

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Accessory policy allows non-activating NSPanel overlays (Floating Bar, Candidate Window,
        // Symbol Picker) without appearing in the Dock or claiming the main menu bar.
        NSApp.setActivationPolicy(.accessory)
        _ = TISRegisterInputSource(Bundle.main.bundleURL as CFURL)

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
        wasKeyKeyEnabled = isKeyKeyEnabledInputSource()

        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            self?.activeController?.cancelPendingShiftTapFromGlobalClick()
            self?.toolTipAndToast.dismissToolTip()
        }

        if isKeyKeySelectedInputSource() {
            refreshFloatingBar()
        }
        // Re-check once after launch settles in case TISSelectInputSource was just invoked by installer
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self = self else { return }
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

    @objc private func handleSelectedInputSourceChanged(_ note: Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if self.isKeyKeySelectedInputSource() {
                self.refreshFloatingBar()
            } else {
                self.hideAllPanels()
            }
        }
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
