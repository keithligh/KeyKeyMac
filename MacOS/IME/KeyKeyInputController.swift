import AppKit
import Carbon.HIToolbox
import InputMethodKit

// MARK: - Native macOS InputMethodKit Controller (Offline IME Process — Zero Network Calls)

@objc(KeyKeyInputController)
public final class KeyKeyInputController: IMKInputController {
    public static let imMenuTagBase: Int = 1000
    public static let reverseLookupMenuTagBase: Int = 2000

    private static let menuTagLock = NSLock()
    private static var lastBuiltIMByTag: [Int: String] = [:]
    private static var lastBuiltReverseLookupByTag: [Int: String] = [:]

    internal var session: KeyKeySession?
    internal weak var currentClient: AnyObject?
    private var wasComposing: Bool = false
    private var isApplyingSnapshot: Bool = false
    private var hasValidCaretRect: Bool = false
    private var lastCaretRect: NSRect = NSRect(x: 300, y: 400, width: 2, height: 18)
    internal var isSecureInputActive: () -> Bool = { IsSecureEventInputEnabled() }
    public var platformDiagnostics = KeyKeyPlatformDiagnostics()
    public var soundBeeping: KeyKeySoundBeeping = KeyKeySystemSoundBeep()
    public var menuBadgeSupport = KeyKeyMenuBadgeSupport()

    private var appDelegate: KeyKeyAppDelegate? {
        return NSApp.delegate as? KeyKeyAppDelegate
    }

    private var ownsSharedTransientUI: Bool {
        guard let app = appDelegate else { return true }
        return app.activeController == nil || app.activeController === self
    }

    internal static func isUsableCaretRect(_ rect: NSRect) -> Bool {
        guard rect.origin.x.isFinite, rect.origin.y.isFinite,
              rect.size.width.isFinite, rect.size.height.isFinite,
              rect.size.width >= 0, rect.size.height >= 0,
              abs(rect.origin.x) < 100_000, abs(rect.origin.y) < 100_000 else {
            return false
        }
        return rect.origin.x != 0 || rect.origin.y != 0
    }

    private func syncSessionFlagsFromLiveState(_ s: KeyKeySession) {
        guard appDelegate?.activeController !== self else { return }
        if let live = appDelegate?.activeController?.session ?? appDelegate?.idleSession {
            s.setAlphanumericMode(live.isAlphanumericMode())
            s.setFullWidthMode(live.isFullWidthMode)
        }
    }

    internal func ensureSession() -> KeyKeySession? {
        if let s = session { return s }
        guard let rt = appDelegate?.runtime else { return nil }
        let s = rt.createSession()
        session = s
        syncSessionFlagsFromLiveState(s)
        return s
    }

    internal static func recordMenuTagTables(
        imByTag: [Int: String]? = nil,
        revByTag: [Int: String]? = nil
    ) {
        menuTagLock.lock()
        if let imMap = imByTag {
            lastBuiltIMByTag = imMap
        }
        if let revMap = revByTag {
            lastBuiltReverseLookupByTag = revMap
        }
        menuTagLock.unlock()
    }

    public static func reverseLookupMenuOptions(
        runtime: KeyKeyRuntime,
        lang: String
    ) -> [KeyKeyLocalization.ReverseLookupOption] {
        return KeyKeyLocalization.reverseLookupOptions(
            lang: lang,
            customModules: runtime.availableInputMethods().map { ($0.identifier, $0.localizedName) }
        )
    }

    public static func resolveInputMethodIdentifier(
        for menuItem: NSMenuItem?,
        runtime: KeyKeyRuntime
    ) -> String? {
        guard let item = menuItem else { return nil }
        if let id = item.representedObject as? String, !id.isEmpty {
            return id
        }
        menuTagLock.lock()
        let mapped = lastBuiltIMByTag[item.tag]
        menuTagLock.unlock()
        if let mapped = mapped, !mapped.isEmpty {
            return mapped
        }
        let idx = item.tag - imMenuTagBase
        if idx >= 0 {
            let all = runtime.availableInputMethods()
            if idx < all.count {
                return all[idx].identifier
            }
        }
        return nil
    }

    public static func resolveReverseLookupIdentifier(
        for menuItem: NSMenuItem?,
        runtime: KeyKeyRuntime
    ) -> String? {
        guard let item = menuItem else { return nil }
        if let id = item.representedObject as? String {
            return id
        }
        menuTagLock.lock()
        let mapped = lastBuiltReverseLookupByTag[item.tag]
        menuTagLock.unlock()
        if let mapped = mapped {
            return mapped
        }
        let idx = item.tag - reverseLookupMenuTagBase
        if idx >= 0 {
            let opts = reverseLookupMenuOptions(runtime: runtime, lang: runtime.appearanceSettings.uiLanguage)
            if idx < opts.count {
                return opts[idx].key
            }
        }
        return nil
    }

    public var isSessionCandidateVisible: Bool {
        return session?.isCandidateVisible ?? false
    }

    public func currentSessionSnapshot() -> KeyKeyStepSnapshot? {
        return session?.snapshotState()
    }

    public override func recognizedEvents(_ sender: Any!) -> Int {
        return Int(NSEvent.EventTypeMask([.keyDown, .flagsChanged]).rawValue)
    }

    public override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        currentClient = sender as AnyObject?
        guard let s = ensureSession() else { return }
        s.activate()
        if !s.isComposing && !s.isCandidateVisible, let idle = appDelegate?.idleSession {
            s.setAlphanumericMode(idle.isAlphanumericMode())
            s.setFullWidthMode(idle.isFullWidthMode)
        }
        appDelegate?.activeController = self
        wirePanelCallbacks()
        if isSecureInputActive() {
            if s.isComposing || s.isCandidateVisible {
                s.clearComposition()
            }
            if wasComposing {
                clearMarkedText(client: sender)
                wasComposing = false
            }
            appDelegate?.hideTransientPanels()
        } else if let app = appDelegate, s.isComposing || s.isCandidateVisible {
            let snap = s.snapshotState()
            let appearance = s.runtime.appearanceSettings
            var anchorRect = resolveCaretRect(client: sender)
            if appearance.useFloatingInputBuffer && !snap.composingText.isEmpty {
                anchorRect = app.floatingInputBuffer.update(snapshot: snap, appearance: appearance, caretRect: anchorRect)
            } else {
                app.floatingInputBuffer.hide()
            }
            if snap.candidateVisible && !snap.candidates.isEmpty {
                app.candidatePanel.update(snapshot: snap, appearance: appearance, caretRect: anchorRect)
            } else {
                app.candidatePanel.hide()
            }
        } else {
            appDelegate?.hideTransientPanels()
        }
        refreshFloatingBar()
    }

    public override func deactivateServer(_ sender: Any!) {
        currentClient = sender as AnyObject?
        if let s = session, s.isComposing {
            let residue = s.flushResidueTextAndClear()
            if !residue.isEmpty {
                insertCommittedText(residue, client: sender)
            } else if wasComposing {
                clearMarkedText(client: sender)
            }
        } else {
            if let s = session, s.isCandidateVisible {
                s.clearComposition()
            }
            if wasComposing {
                clearMarkedText(client: sender)
            }
        }
        wasComposing = false
        hasValidCaretRect = false
        lastCaretRect = .zero
        let wasActiveOwner = (appDelegate?.activeController === self)
        let ownsUI = ownsSharedTransientUI
        if ownsUI {
            syncStateToIdleSession()
        }
        // CRITICAL: Flushes dirty UserLearningCache bigrams & MRU to OVIMMandarinPackage/SmartMandarinUserData.db
        session?.deactivate()
        if ownsUI {
            appDelegate?.hideTransientPanels()
        }
        if wasActiveOwner {
            appDelegate?.activeController = nil
            appDelegate?.restoreIdleFloatingBarCallbacks()
            appDelegate?.scheduleDeactivateCleanup()
        }
        currentClient = nil
        super.deactivateServer(sender)
    }

    public override func commitComposition(_ sender: Any!) {
        if isApplyingSnapshot { return }
        currentClient = sender as AnyObject?
        guard let s = session else { return }
        s.resetPassThroughContext()
        let ownsUI = ownsSharedTransientUI
        if s.isComposing || wasComposing {
            let residue = s.flushResidueTextAndClear()
            if !residue.isEmpty {
                insertCommittedText(residue, client: sender)
            } else {
                clearMarkedText(client: sender)
            }
            wasComposing = false
            if ownsUI {
                appDelegate?.candidatePanel.hide()
                appDelegate?.floatingInputBuffer.hide()
            }
        } else if s.isCandidateVisible {
            s.clearComposition()
            if ownsUI {
                appDelegate?.candidatePanel.hide()
            }
        }
    }

    public override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event = event else { return false }
        currentClient = sender as AnyObject?
        guard let s = ensureSession() else { return false }

        if event.type == .keyUp {
            return false
        }

        if isSecureInputActive() {
            if s.isComposing || s.isCandidateVisible {
                s.clearComposition()
            }
            if wasComposing {
                clearMarkedText(client: sender)
                wasComposing = false
            }
            if ownsSharedTransientUI {
                appDelegate?.hideTransientPanels()
            }
            return false
        }

        let input = MacKeyInput(event: event)
        let isPureMod = input.isFlagsChanged && MacKeyTranslator.isPureModifierKeyCode(input.keyCode)

        // Reverse-lookup tooltip (10s) survives bare modifier presses but dismisses immediately on any non-modifier keystroke
        if !isPureMod {
            appDelegate?.toolTipAndToast.dismissToolTip()
        }

        let snap = s.handleMacKey(input)

        // Also dismiss active tooltip on handled standalone Shift-tap toggle
        if isPureMod && snap.handled {
            appDelegate?.toolTipAndToast.dismissToolTip()
        }

        if snap.openSymbolWindow {
            toggleSymbolPanel(client: sender)
            return true
        }

        if snap.openPunctuationKeyboard {
            togglePunctuationKeyboard(client: sender)
            return true
        }

        if snap.hasEngineOrUIEffects {
            applySnapshot(snap, client: sender)
        }
        return snap.handled
    }

    public func cancelPendingShiftTapFromGlobalClick() {
        guard let s = session else { return }
        s.cancelPendingShiftTap()
        if !s.isComposing && s.isCandidateVisible {
            s.clearComposition()
            if ownsSharedTransientUI {
                appDelegate?.candidatePanel.hide()
            }
        }
    }

    public func handleConfigReloadNotification() {
        guard let s = session else { return }
        s.runtime.checkConfigStampsNow(signaled: true)
        if let app = appDelegate, s.isComposing || s.isCandidateVisible {
            isApplyingSnapshot = true
            defer { isApplyingSnapshot = false }
            let snap = s.snapshotState()
            let appearance = s.runtime.appearanceSettings
            synchronizeMarkedTextForDisplayMode(snap, appearance: appearance, client: currentClient)
            var anchorRect = resolveCaretRect(client: currentClient)
            if appearance.useFloatingInputBuffer && !snap.composingText.isEmpty {
                anchorRect = app.floatingInputBuffer.update(snapshot: snap, appearance: appearance, caretRect: anchorRect)
            } else {
                app.floatingInputBuffer.hide()
            }
            if snap.candidateVisible && !snap.candidates.isEmpty {
                app.candidatePanel.update(snapshot: snap, appearance: appearance, caretRect: anchorRect)
            }
        }
        refreshFloatingBar()
    }

    private func wirePanelCallbacks() {
        guard let app = appDelegate else { return }
        app.candidatePanel.onSelectPageIndex = { [weak self] idx in
            guard let self = self, let s = self.session else { return }
            let snap = s.selectCandidate(pageLocalIndex: idx)
            self.applySnapshot(snap, client: self.currentClient)
        }
        app.candidatePanel.onChangePage = { [weak self] next in
            guard let self = self, let s = self.session else { return }
            let snap = s.changeCandidatePage(nextPage: next)
            self.applySnapshot(snap, client: self.currentClient)
        }
        app.symbolPanel.onSelectSymbolText = { [weak self] text in
            guard let self = self, let s = self.session else { return }
            let snap = s.commitDirectText(text)
            self.applySnapshot(snap, client: self.currentClient)
        }
        app.symbolPanel.onPersistPage = { [weak self] page in
            guard let self = self, let s = self.session else { return }
            let plistPath = KeyKeyPlistStore.pathForModule(userDir: s.runtime.userDirectory)
            if let handle = KeyKeyPlistHandle(path: plistPath, readIfExists: true) {
                handle.setString("LastSymbolTablePage", "\(page)")
                handle.write()
            }
        }
        app.punctuationKeyboard.onSelectText = { [weak self] text in
            guard let self = self, let s = self.session else { return }
            let snap = s.commitDirectText(text)
            self.applySnapshot(snap, client: self.currentClient)
        }
        app.floatingBar.onCycleIM = { [weak self] in
            guard let self = self, let s = self.session else { return }
            let snap = s.cycleInputMethodWithToast()
            self.applySnapshot(snap, client: self.currentClient)
        }
        app.floatingBar.onToggleAlpha = { [weak self] in
            guard let self = self, let s = self.session else { return }
            let snap = s.toggleAlphanumericModeWithToast()
            self.applySnapshot(snap, client: self.currentClient)
        }
        app.floatingBar.onToggleFullWidth = { [weak self] in
            guard let self = self, let s = self.session else { return }
            let snap = s.toggleFullWidthModeWithToast()
            self.applySnapshot(snap, client: self.currentClient)
        }
        app.floatingBar.onToggleSimplified = { [weak self] in
            guard let self = self, let s = self.session else { return }
            let snap = s.toggleSimplifiedChineseWithToast()
            self.applySnapshot(snap, client: self.currentClient)
        }
        app.floatingBar.onToggleSymbols = { [weak self] in
            guard let self = self else { return }
            self.toggleSymbolPanel(client: self.currentClient)
        }
        app.floatingBar.onToggleKeyboard = { [weak self] in
            guard let self = self else { return }
            self.togglePunctuationKeyboard(client: self.currentClient)
        }
        app.floatingBar.onBuildMenu = { [weak self] in
            return self?.menu() ?? NSMenu()
        }
        app.floatingBar.onPersistPosition = { [weak self] x, y in
            guard let self = self, let s = self.session else { return }
            let plistPath = KeyKeyPlistStore.pathForModule(userDir: s.runtime.userDirectory)
            if let handle = KeyKeyPlistHandle(path: plistPath, readIfExists: true) {
                handle.setString("FloatingBarPosX", "\(x)")
                handle.setString("FloatingBarPosY", "\(y)")
                handle.write()
            }
        }
    }

    private func applySnapshot(_ snap: KeyKeyStepSnapshot, client sender: Any?) {
        guard let s = session, let app = appDelegate else { return }
        isApplyingSnapshot = true
        defer { isApplyingSnapshot = false }
        let appearance = s.runtime.appearanceSettings

        if !snap.committedText.isEmpty {
            insertCommittedText(snap.committedText, client: sender)
        }

        synchronizeMarkedTextForDisplayMode(snap, appearance: appearance, client: sender)

        var anchorRect = resolveCaretRect(client: sender)
        if appearance.useFloatingInputBuffer && !snap.composingText.isEmpty {
            anchorRect = app.floatingInputBuffer.update(snapshot: snap, appearance: appearance, caretRect: anchorRect)
        } else {
            app.floatingInputBuffer.hide()
        }

        if snap.candidateVisible && !snap.candidates.isEmpty {
            app.candidatePanel.update(snapshot: snap, appearance: appearance, caretRect: anchorRect)
        } else {
            app.candidatePanel.hide()
        }

        if !snap.toolTipText.isEmpty {
            app.toolTipAndToast.showToolTip(text: snap.toolTipText, caretRect: anchorRect, appearance: appearance)
        }
        if !snap.statusToastBody.isEmpty {
            app.toolTipAndToast.showStatusToast(text: snap.statusToastBody, caretRect: anchorRect, appearance: appearance)
        }

        performErrorBeepIfNeeded(snapshotBeep: snap.beep, appearance: appearance)
        refreshFloatingBar()
    }

    internal func performErrorBeepIfNeeded(
        snapshotBeep: Bool,
        appearance: KeyKeyAppearanceSettings
    ) {
        guard snapshotBeep && appearance.playSoundOnTypingError else { return }
        if !soundBeeping.beep() {
            platformDiagnostics.record("Typing error beep unavailable; continuing without sound")
        }
    }

    private func synchronizeMarkedTextForDisplayMode(
        _ snap: KeyKeyStepSnapshot,
        appearance: KeyKeyAppearanceSettings,
        client sender: Any?
    ) {
        if !snap.composingText.isEmpty {
            if appearance.useFloatingInputBuffer {
                if wasComposing {
                    clearMarkedText(client: sender)
                    wasComposing = false
                }
            } else {
                setInlineMarkedText(snap, client: sender)
                wasComposing = true
            }
        } else if wasComposing {
            if snap.committedText.isEmpty {
                clearMarkedText(client: sender)
            }
            wasComposing = false
        }
    }

    private func insertCommittedText(_ text: String, client sender: Any?) {
        guard let inputClient = sender as? IMKTextInput else { return }
        inputClient.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    private func clearMarkedText(client sender: Any?) {
        guard let inputClient = sender as? IMKTextInput else { return }
        inputClient.setMarkedText(
            "",
            selectionRange: NSRange(location: 0, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
    }

    private func setInlineMarkedText(_ snap: KeyKeyStepSnapshot, client sender: Any?) {
        guard let inputClient = sender as? IMKTextInput else { return }
        let nsLen = (snap.composingText as NSString).length
        let attr = NSMutableAttributedString(string: snap.composingText)
        let fullRange = NSRange(location: 0, length: nsLen)
        attr.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: fullRange)

        for hl in snap.solidHighlightRanges {
            let st = max(0, min(hl.startUtf16, nsLen))
            let ln = max(0, min(hl.lengthUtf16, nsLen - st))
            if ln > 0 {
                let r = NSRange(location: st, length: ln)
                if let styleAttrs = mark(forStyle: Int(kTSMHiliteSelectedConvertedText), at: r) as? [NSAttributedString.Key: Any] {
                    attr.addAttributes(styleAttrs, range: r)
                }
                attr.addAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue, range: r)
            }
        }

        if snap.readingRangeUtf16.lengthUtf16 > 0 {
            let st = max(0, min(snap.readingRangeUtf16.startUtf16, nsLen))
            let ln = max(0, min(snap.readingRangeUtf16.lengthUtf16, nsLen - st))
            if ln > 0 {
                let r = NSRange(location: st, length: ln)
                attr.addAttribute(.underlineStyle, value: NSUnderlineStyle.thick.rawValue, range: r)
            }
        }

        let cursor = max(0, min(snap.cursorIndexUtf16, nsLen))
        inputClient.setMarkedText(
            attr,
            selectionRange: NSRange(location: cursor, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
    }

    private func resolveCaretRect(client sender: Any?) -> NSRect {
        if let inputClient = sender as? IMKTextInput {
            var lineRect = NSRect.zero
            _ = inputClient.attributes(forCharacterIndex: 0, lineHeightRectangle: &lineRect)
            if Self.isUsableCaretRect(lineRect) {
                lastCaretRect = lineRect
                hasValidCaretRect = true
                return lineRect
            }
            var actualRange = NSRange(location: NSNotFound, length: 0)
            let rect = inputClient.firstRect(forCharacterRange: NSRange(location: 0, length: 0), actualRange: &actualRange)
            if Self.isUsableCaretRect(rect) {
                lastCaretRect = rect
                hasValidCaretRect = true
                return rect
            }
        }
        if hasValidCaretRect {
            return lastCaretRect
        }
        let visible = KeyKeyPanelPositioning.screenFrame(containing: NSEvent.mouseLocation)
        return NSRect(x: visible.minX + 120, y: visible.midY, width: 2, height: 18)
    }

    private func syncStateToIdleSession() {
        guard let s = session, let idle = appDelegate?.idleSession else { return }
        idle.setAlphanumericMode(s.isAlphanumericMode())
        idle.setFullWidthMode(s.isFullWidthMode)
    }

    public func activeScreenVisibleFrame() -> NSRect {
        if hasValidCaretRect {
            return KeyKeyPanelPositioning.screenFrame(for: lastCaretRect)
        }
        return KeyKeyPanelPositioning.screenFrame(containing: NSEvent.mouseLocation)
    }

    public func refreshFloatingBar() {
        guard let s = session, let app = appDelegate else { return }
        syncStateToIdleSession()
        let state = KeyKeyFloatingBarState(
            imId: s.runtime.primaryInputMethod(),
            imName: s.runtime.primaryInputMethodLocalizedName(),
            isAlphanumeric: s.isAlphanumericMode(),
            isFullWidth: s.isFullWidthMode,
            isSimplified: s.runtime.isSimplifiedChineseEnabled(),
            appearance: s.runtime.appearanceSettings
        )
        app.floatingBar.update(state: state, preferredScreenFrame: activeScreenVisibleFrame())
    }

    // MARK: - Native macOS Input Method Menu Bar Menu

    public override func menu() -> NSMenu! {
        let m = NSMenu(title: "KeyKey")
        guard let s = ensureSession() else { return m }
        syncSessionFlagsFromLiveState(s)
        let cfg = s.runtime.appearanceSettings
        let lang = cfg.uiLanguage
        let primary = s.runtime.primaryInputMethod()

        // Unsuppressed input methods (deterministic positive tags survive macOS 26/27 XPC serialization)
        let allIMs = s.runtime.availableInputMethods()
        var imTagMap: [Int: String] = [:]
        for (idx, im) in allIMs.enumerated() {
            let tag = Self.imMenuTagBase + idx
            imTagMap[tag] = im.identifier
            guard !im.suppressed else { continue }
            let item = NSMenuItem(title: im.localizedName, action: #selector(menuSelectIM(_:)), keyEquivalent: "")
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

        m.addItem(.separator())

        // Chinese / English Mode (omitting `(Shift)` dynamically when Shift toggle is disabled)
        if !cfg.capsLockAlphanumeric {
            let alphaTitle = KeyKeyLocalization.alphanumericToggleMenuLabel(
                lang: lang,
                isAlphanumeric: s.isAlphanumericMode(),
                ignoreShiftToggle: cfg.ignoreShiftToggle,
                capsLockAlphanumeric: cfg.capsLockAlphanumeric
            )
            let alphaItem = NSMenuItem(title: alphaTitle, action: #selector(menuToggleAlpha(_:)), keyEquivalent: "")
            alphaItem.target = self
            m.addItem(alphaItem)
        }

        let widthTitle = KeyKeyLocalization.t(
            lang,
            zhHK: s.isFullWidthMode ? "切換至半形模式 (Shift+Space)" : "切換至全形模式 (Shift+Space)",
            zhCN: s.isFullWidthMode ? "切换至半角模式 (Shift+Space)" : "切换至全角模式 (Shift+Space)",
            en: s.isFullWidthMode ? "Switch to Half-Width (Shift+Space)" : "Switch to Full-Width (Shift+Space)"
        )
        let widthItem = NSMenuItem(title: widthTitle, action: #selector(menuToggleWidth(_:)), keyEquivalent: "")
        widthItem.target = self
        m.addItem(widthItem)

        let simpItem = NSMenuItem(
            title: KeyKeyLocalization.t(lang, zhHK: "簡體中文輸出", zhCN: "简体中文输出", en: "Simplified Chinese Output"),
            action: #selector(menuToggleSimplified(_:)),
            keyEquivalent: ""
        )
        simpItem.target = self
        simpItem.state = s.runtime.isSimplifiedChineseEnabled() ? .on : .off
        m.addItem(simpItem)

        m.addItem(.separator())

        let symItem = NSMenuItem(
            title: KeyKeyLocalization.t(lang, zhHK: "符號與罐頭訊息表 (Ctrl+Opt+.)", zhCN: "符号与罐头讯息表 (Ctrl+Opt+.)", en: "Symbols & Snippets (Ctrl+Opt+.)"),
            action: #selector(menuToggleSymbolPanel(_:)),
            keyEquivalent: ""
        )
        symItem.target = self
        m.addItem(symItem)

        let kbdItem = NSMenuItem(
            title: KeyKeyLocalization.t(lang, zhHK: "標點符號鍵盤 (Ctrl+Opt+,)", zhCN: "标点符号键盘 (Ctrl+Opt+,)", en: "Punctuation Keyboard (Ctrl+Opt+,)"),
            action: #selector(menuTogglePunctKeyboard(_:)),
            keyEquivalent: ""
        )
        kbdItem.target = self
        m.addItem(kbdItem)

        // Reverse Lookup submenu (1:1 canonical ReverseLookup-* options with KeyKeyPreferences + XPC tags)
        let revSubmenu = NSMenu()
        let activeRev = s.runtime.activeReverseLookup()
        let revOpts = Self.reverseLookupMenuOptions(runtime: s.runtime, lang: lang)
        var revTagMap: [Int: String] = [:]
        for (idx, opt) in revOpts.enumerated() {
            let tag = Self.reverseLookupMenuTagBase + idx
            revTagMap[tag] = opt.key
            let ri = NSMenuItem(title: opt.label, action: #selector(menuSelectReverseLookup(_:)), keyEquivalent: "")
            ri.target = self
            ri.tag = tag
            ri.representedObject = opt.key
            ri.state = (activeRev == opt.key) ? .on : .off
            revSubmenu.addItem(ri)
        }
        Self.recordMenuTagTables(imByTag: imTagMap, revByTag: revTagMap)

        let revParent = NSMenuItem(
            title: KeyKeyLocalization.t(lang, zhHK: "反查編碼", zhCN: "反查编码", en: "Reverse Lookup"),
            action: nil,
            keyEquivalent: ""
        )
        revParent.submenu = revSubmenu
        m.addItem(revParent)

        let floatItem = NSMenuItem(
            title: KeyKeyLocalization.t(lang, zhHK: "顯示浮動狀態列", zhCN: "显示浮动状态栏", en: "Show Floating Status Bar"),
            action: #selector(menuToggleFloatingBar(_:)),
            keyEquivalent: ""
        )
        floatItem.target = self
        floatItem.state = cfg.showFloatingBar ? .on : .off
        m.addItem(floatItem)

        m.addItem(.separator())

        let updateItem = NSMenuItem(
            title: KeyKeyLocalization.t(lang, zhHK: "檢查更新...", zhCN: "检查更新...", en: "Check for Updates..."),
            action: #selector(menuOpenUpdates(_:)),
            keyEquivalent: ""
        )
        updateItem.target = self
        m.addItem(updateItem)

        let prefsItem = NSMenuItem(
            title: KeyKeyLocalization.t(lang, zhHK: "偏好設定...", zhCN: "偏好设置...", en: "Preferences..."),
            action: #selector(menuOpenPreferences(_:)),
            keyEquivalent: ""
        )
        prefsItem.target = self
        m.addItem(prefsItem)

        return m
    }

    internal func unpackMenuSender(_ sender: Any?) -> (menuItem: NSMenuItem?, client: Any?) {
        if let item = sender as? NSMenuItem {
            return (item, currentClient)
        }
        if let dict = sender as? [AnyHashable: Any] {
            let item = (dict[kIMKCommandMenuItemName] as? NSMenuItem)
                ?? (dict["IMKCommandMenuItem"] as? NSMenuItem)
            let cli = dict[kIMKCommandClientName]
                ?? dict["IMKCommandClient"]
                ?? currentClient
            return (item, cli)
        }
        return (nil, currentClient)
    }

    @objc public func menuSelectIM(_ sender: Any?) {
        let (item, client) = unpackMenuSender(sender)
        guard let s = ensureSession(),
              let id = Self.resolveInputMethodIdentifier(for: item, runtime: s.runtime) else { return }
        syncSessionFlagsFromLiveState(s)
        appDelegate?.toolTipAndToast.dismissToolTip()
        if let active = appDelegate?.activeController, active !== self {
            active.commitComposition(active.currentClient)
        }
        let snap = s.selectInputMethodWithToast(id)
        s.runtime.checkConfigStampsNow(signaled: true)
        applySnapshot(snap, client: client)
        if let active = appDelegate?.activeController, active !== self {
            active.ensureSession()?.setAlphanumericMode(false)
            active.refreshFloatingBar()
        }
    }

    @objc public func menuToggleAlpha(_ sender: Any?) {
        let (_, client) = unpackMenuSender(sender)
        guard let s = ensureSession() else { return }
        syncSessionFlagsFromLiveState(s)
        appDelegate?.toolTipAndToast.dismissToolTip()
        if let active = appDelegate?.activeController, active !== self, !s.isAlphanumericMode() {
            active.commitComposition(active.currentClient)
        }
        let snap = s.toggleAlphanumericModeWithToast()
        applySnapshot(snap, client: client)
        if let active = appDelegate?.activeController, active !== self {
            active.ensureSession()?.setAlphanumericMode(s.isAlphanumericMode())
            active.refreshFloatingBar()
        }
    }

    @objc public func menuToggleWidth(_ sender: Any?) {
        let (_, client) = unpackMenuSender(sender)
        guard let s = ensureSession() else { return }
        syncSessionFlagsFromLiveState(s)
        appDelegate?.toolTipAndToast.dismissToolTip()
        let snap = s.toggleFullWidthModeWithToast()
        applySnapshot(snap, client: client)
        if let active = appDelegate?.activeController, active !== self {
            active.ensureSession()?.setFullWidthMode(s.isFullWidthMode)
            active.refreshFloatingBar()
        }
    }

    @objc public func menuToggleSimplified(_ sender: Any?) {
        let (_, client) = unpackMenuSender(sender)
        guard let s = ensureSession() else { return }
        syncSessionFlagsFromLiveState(s)
        appDelegate?.toolTipAndToast.dismissToolTip()
        let snap = s.toggleSimplifiedChineseWithToast()
        s.runtime.checkConfigStampsNow(signaled: true)
        applySnapshot(snap, client: client)
        if let active = appDelegate?.activeController, active !== self {
            active.refreshFloatingBar()
        }
    }

    public func toggleSymbolPanel(client sender: Any?) {
        guard let s = ensureSession() else { return }
        appDelegate?.toolTipAndToast.dismissToolTip()
        let dismissed = s.dismissAssociatedPhrasesIfAny()
        if dismissed != nil || (!s.isComposing && (appDelegate?.candidatePanel.isVisible ?? false)) {
            appDelegate?.candidatePanel.hide()
        }
        let rect = resolveCaretRect(client: sender)
        appDelegate?.symbolPanel.toggle(
            categories: s.runtime.symbolCategories(),
            appearance: s.runtime.appearanceSettings,
            caretRect: rect
        )
    }

    public func togglePunctuationKeyboard(client sender: Any?) {
        guard let s = ensureSession() else { return }
        appDelegate?.toolTipAndToast.dismissToolTip()
        let dismissed = s.dismissAssociatedPhrasesIfAny()
        if dismissed != nil || (!s.isComposing && (appDelegate?.candidatePanel.isVisible ?? false)) {
            appDelegate?.candidatePanel.hide()
        }
        let rect = resolveCaretRect(client: sender)
        appDelegate?.punctuationKeyboard.toggle(
            appearance: s.runtime.appearanceSettings,
            caretRect: rect
        )
    }

    @objc public func menuToggleSymbolPanel(_ sender: Any?) {
        let (_, client) = unpackMenuSender(sender)
        toggleSymbolPanel(client: client)
    }

    @objc public func menuTogglePunctKeyboard(_ sender: Any?) {
        let (_, client) = unpackMenuSender(sender)
        togglePunctuationKeyboard(client: client)
    }

    @objc public func menuSelectReverseLookup(_ sender: Any?) {
        let (item, _) = unpackMenuSender(sender)
        guard let s = ensureSession(),
              let id = Self.resolveReverseLookupIdentifier(for: item, runtime: s.runtime) else { return }
        syncSessionFlagsFromLiveState(s)
        appDelegate?.toolTipAndToast.dismissToolTip()
        guard s.runtime.setReverseLookup(id) else { return }
        s.runtime.checkConfigStampsNow(signaled: true)
        if let active = appDelegate?.activeController, active !== self {
            active.refreshFloatingBar()
        } else {
            refreshFloatingBar()
        }
    }

    @objc public func menuToggleFloatingBar(_ sender: Any?) {
        guard let s = ensureSession() else { return }
        syncSessionFlagsFromLiveState(s)
        let nextShow = !s.runtime.appearanceSettings.showFloatingBar
        let plistPath = KeyKeyPlistStore.pathForModule(userDir: s.runtime.userDirectory)
        if let handle = KeyKeyPlistHandle(path: plistPath, readIfExists: true) {
            handle.setString("ShouldShowFloatingBar", nextShow ? "true" : "false")
            handle.write()
        }
        s.runtime.checkConfigStampsNow(signaled: true)
        if let active = appDelegate?.activeController, active !== self {
            active.refreshFloatingBar()
        } else {
            refreshFloatingBar()
        }
    }

    @objc public func menuOpenPreferences(_ sender: Any?) {
        appDelegate?.toolTipAndToast.dismissToolTip()
        appDelegate?.launchPreferencesApp(tab: nil)
    }

    @objc public func menuOpenUpdates(_ sender: Any?) {
        appDelegate?.toolTipAndToast.dismissToolTip()
        appDelegate?.launchPreferencesApp(tab: "update")
    }
}
