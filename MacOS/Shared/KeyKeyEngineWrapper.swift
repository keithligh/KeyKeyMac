import Foundation
import AppKit
#if canImport(KeyKeyEngineFFI)
import KeyKeyEngineFFI
#endif

// MARK: - Thread-Safe Swift Facade for Rust `KkRuntime`, `KkSession`, `KkPlist`, and `kk_phrase_*`

private func withUtf8Bytes<R>(_ s: String, _ body: (UnsafePointer<UInt8>?, Int) -> R) -> R {
    if s.isEmpty {
        return body(nil, 0)
    }
    var copy = s
    return copy.withUTF8 { buf in
        body(buf.baseAddress, buf.count)
    }
}

public final class KeyKeyPlistHandle {
    private var raw: OpaquePointer?

    public init?(path: String, readIfExists: Bool = true) {
        let ptr = withUtf8Bytes(path) { p, len in
            kk_plist_open(p, len, readIfExists ? 1 : 0)
        }
        guard let valid = ptr else { return nil }
        self.raw = valid
    }

    deinit {
        if let raw = raw {
            kk_plist_destroy(raw)
        }
    }

    public func setString(_ key: String, _ value: String) {
        guard let raw = raw else { return }
        withUtf8Bytes(key) { kp, kl in
            withUtf8Bytes(value) { vp, vl in
                kk_plist_set_string(raw, kp, kl, vp, vl)
            }
        }
    }

    public func getString(_ key: String) -> String {
        guard let raw = raw else { return "" }
        let bytes = withUtf8Bytes(key) { kp, kl in
            kk_plist_get_string(raw, kp, kl)
        }
        return kkConsumeBytesToString(bytes)
    }

    @discardableResult
    public func write() -> Bool {
        guard let raw = raw else { return false }
        return kk_plist_write(raw) != 0
    }
}

public enum KeyKeyPhraseBridge {
    public static func getCount(dbPath: String) -> Int {
        return Int(withUtf8Bytes(dbPath) { p, l in kk_phrase_get_count(p, l) })
    }

    public static func getRow(dbPath: String, index: Int) -> KeyKeyPhraseRow? {
        let raw = withUtf8Bytes(dbPath) { p, l in kk_phrase_get_row(p, l, Int32(index)) }
        return KeyKeyPhraseRow.decodeSingle(raw)
    }

    public static func getAll(dbPath: String) -> [KeyKeyPhraseRow] {
        let raw = withUtf8Bytes(dbPath) { p, l in kk_phrase_get_all(p, l) }
        return KeyKeyPhraseRow.decodeList(raw)
    }

    public static func getReadingsForChar(sysLexiconPath: String, character: String) -> [String] {
        let raw = withUtf8Bytes(sysLexiconPath) { sp, sl in
            withUtf8Bytes(character) { cp, cl in
                kk_phrase_get_readings_for_char(sp, sl, cp, cl)
            }
        }
        let joined = kkConsumeBytesToString(raw)
        if joined.isEmpty { return [] }
        return joined.split(separator: "|").map(String.init)
    }

    @discardableResult
    public static func addOrUpdate(dbPath: String, phrase: String, reading: String) -> Bool {
        return withUtf8Bytes(dbPath) { dp, dl in
            withUtf8Bytes(phrase) { pp, pl in
                withUtf8Bytes(reading) { rp, rl in
                    kk_phrase_add_or_update(dp, dl, pp, pl, rp, rl)
                }
            }
        } != 0
    }

    @discardableResult
    public static func deleteRow(dbPath: String, index: Int) -> Bool {
        return withUtf8Bytes(dbPath) { dp, dl in
            kk_phrase_delete_row(dp, dl, Int32(index))
        } != 0
    }

    @discardableResult
    public static func deletePhrase(dbPath: String, phrase: String, reading: String) -> Bool {
        return withUtf8Bytes(dbPath) { dp, dl in
            withUtf8Bytes(phrase) { pp, pl in
                withUtf8Bytes(reading) { rp, rl in
                    kk_phrase_delete_phrase(dp, dl, pp, pl, rp, rl)
                }
            }
        } != 0
    }

    public static func importFile(dbPath: String, filePath: String) -> Int {
        return Int(withUtf8Bytes(dbPath) { dp, dl in
            withUtf8Bytes(filePath) { fp, fl in
                kk_phrase_import_file(dp, dl, fp, fl)
            }
        })
    }

    public static func exportFile(dbPath: String, filePath: String) -> Int {
        return Int(withUtf8Bytes(dbPath) { dp, dl in
            withUtf8Bytes(filePath) { fp, fl in
                kk_phrase_export_file(dp, dl, fp, fl)
            }
        })
    }

    public static func getExclusionCount(dbPath: String) -> Int {
        return Int(withUtf8Bytes(dbPath) { dp, dl in kk_phrase_get_exclusion_count(dp, dl) })
    }

    public static func getExclusionRow(dbPath: String, index: Int) -> KeyKeyPhraseRow? {
        let raw = withUtf8Bytes(dbPath) { dp, dl in kk_phrase_get_exclusion_row(dp, dl, Int32(index)) }
        return KeyKeyPhraseRow.decodeSingle(raw)
    }

    @discardableResult
    public static func addExclusion(dbPath: String, phrase: String, reading: String) -> Bool {
        return withUtf8Bytes(dbPath) { dp, dl in
            withUtf8Bytes(phrase) { pp, pl in
                withUtf8Bytes(reading) { rp, rl in
                    kk_phrase_add_exclusion(dp, dl, pp, pl, rp, rl)
                }
            }
        } != 0
    }

    @discardableResult
    public static func removeExclusion(dbPath: String, phrase: String, reading: String) -> Bool {
        return withUtf8Bytes(dbPath) { dp, dl in
            withUtf8Bytes(phrase) { pp, pl in
                withUtf8Bytes(reading) { rp, rl in
                    kk_phrase_remove_exclusion(dp, dl, pp, pl, rp, rl)
                }
            }
        } != 0
    }
}

public final class KeyKeyRuntime {
    fileprivate let lock = NSRecursiveLock()
    fileprivate var rawRuntime: OpaquePointer?

    public let dataDirectory: String
    public let userDirectory: String
    public private(set) var locale: String
    public private(set) var lastError: String = ""
    public private(set) var databaseVersion: String = ""
    private var cachedAppearance = KeyKeyAppearanceSettings()
    private var cachedSymbolCategories: [KeyKeySymbolCategory]? = nil
    private var lastReloadGenToken: String = ""

    public static func sqliteRuntimeVersion() -> String {
        return kkConsumeBytesToString(kk_sqlite_runtime_version())
    }

    public static func composeBopomofoKeys(layout: String, keys: String) -> String {
        let raw = withUtf8Bytes(layout) { lp, ll in
            withUtf8Bytes(keys) { kp, kl in
                kk_compose_bopomofo_keys(lp, ll, kp, kl)
            }
        }
        return kkConsumeBytesToString(raw)
    }

    public static func detectSystemLocale() -> String {
        let preferred = Locale.preferredLanguages.first ?? "zh-HK"
        if KeyKeyLocalization.isSimplifiedChinese(preferred) {
            return "zh_CN"
        }
        return "zh_HK"
    }

    public init(dataDir: String, userDir: String, localeOverride: String = "") {
        self.dataDirectory = dataDir
        self.userDirectory = userDir
        self.locale = localeOverride.isEmpty ? Self.detectSystemLocale() : localeOverride
        self.lastReloadGenToken = KeyKeyPlistStore.readReloadGenToken(userDir: userDir)
        initializeLocked()
    }

    deinit {
        lock.lock()
        if let rt = rawRuntime {
            kk_runtime_destroy(rt)
            rawRuntime = nil
        }
        lock.unlock()
    }

    private func initializeLocked() {
        var errBytes = KkBytes(ptr: nil, len: 0, cap: 0)
        let rt = withUtf8Bytes(dataDirectory) { dp, dl in
            withUtf8Bytes(userDirectory) { up, ul in
                withUtf8Bytes(locale) { lp, ll in
                    kk_runtime_create(dp, dl, up, ul, lp, ll, &errBytes)
                }
            }
        }
        if let valid = rt {
            kk_bytes_free(errBytes)
            self.rawRuntime = valid
            self.databaseVersion = kkConsumeBytesToString(kk_runtime_database_version(valid))
            refreshAppearanceLocked()
            self.cachedSymbolCategories = nil
        } else {
            self.lastError = kkConsumeBytesToString(errBytes)
        }
    }

    public var isInitialized: Bool {
        lock.lock()
        defer { lock.unlock() }
        return rawRuntime != nil
    }

    public var isMemoryMappedLexiconActive: Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let rt = rawRuntime else { return false }
        return kk_runtime_is_mmap_active(rt) != 0
    }

    public var unigramCount: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        guard let rt = rawRuntime else { return 0 }
        return kk_runtime_unigram_count(rt)
    }

    public var bigramCount: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        guard let rt = rawRuntime else { return 0 }
        return kk_runtime_bigram_count(rt)
    }

    private func refreshAppearanceLocked() {
        guard let rt = rawRuntime else { return }
        let app = KeyKeyAppearanceSettings.decode(kk_runtime_get_appearance(rt))
        if !app.uiLanguage.isEmpty {
            locale = app.uiLanguage
        }
        cachedAppearance = app
    }

    @discardableResult
    public func checkAndReloadConfigIfNeeded(force: Bool = false, signaled: Bool = false) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let rt = rawRuntime else { return false }
        var effectiveSignaled = signaled
        let curGen = KeyKeyPlistStore.readReloadGenToken(userDir: userDirectory)
        if !curGen.isEmpty && curGen != lastReloadGenToken {
            lastReloadGenToken = curGen
            effectiveSignaled = true
        }
        let changed = kk_runtime_check_reload(rt, force ? 1 : 0, effectiveSignaled ? 1 : 0) != 0
        if changed {
            refreshAppearanceLocked()
            cachedSymbolCategories = nil
        }
        return changed
    }

    @discardableResult
    public func checkConfigStampsNow(signaled: Bool = true) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let rt = rawRuntime else { return false }
        let curGen = KeyKeyPlistStore.readReloadGenToken(userDir: userDirectory)
        var effectiveSignaled = signaled
        if !curGen.isEmpty && curGen != lastReloadGenToken {
            lastReloadGenToken = curGen
            effectiveSignaled = true
        }
        let changed = kk_runtime_check_reload(rt, 2, effectiveSignaled ? 1 : 0) != 0
        if changed {
            refreshAppearanceLocked()
            cachedSymbolCategories = nil
        }
        return changed
    }

    public var appearanceSettings: KeyKeyAppearanceSettings {
        lock.lock()
        defer { lock.unlock() }
        return cachedAppearance
    }

    public func availableInputMethods() -> [KeyKeyInputMethodInfo] {
        lock.lock()
        defer { lock.unlock() }
        guard let rt = rawRuntime else { return [] }
        return KeyKeyInputMethodInfo.decodeList(kk_runtime_available_ims(rt))
    }

    public func primaryInputMethod() -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let rt = rawRuntime else { return "" }
        return kkConsumeBytesToString(kk_runtime_primary_im(rt))
    }

    public func primaryInputMethodLocalizedName() -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let rt = rawRuntime else { return "KeyKey" }
        return kkConsumeBytesToString(kk_runtime_primary_im_localized(rt))
    }

    @discardableResult
    public func setPrimaryInputMethod(_ identifier: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let rt = rawRuntime, !identifier.isEmpty else { return false }
        return withUtf8Bytes(identifier) { p, l in
            kk_runtime_set_primary_im(rt, p, l)
        } != 0
    }

    @discardableResult
    public func cycleNextInputMethod() -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let rt = rawRuntime else { return "" }
        return kkConsumeBytesToString(kk_runtime_cycle_next_im(rt))
    }

    public func isSimplifiedChineseEnabled() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let rt = rawRuntime else { return false }
        return kk_runtime_is_sc_enabled(rt) != 0
    }

    @discardableResult
    public func toggleSimplifiedChinese() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let rt = rawRuntime else { return false }
        return kk_runtime_toggle_sc(rt) != 0
    }

    @discardableResult
    public func setSimplifiedChineseEnabled(_ enabled: Bool) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let rt = rawRuntime else { return false }
        return kk_runtime_set_sc_enabled(rt, enabled ? 1 : 0) != 0
    }

    public func activeReverseLookup() -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let rt = rawRuntime else { return "" }
        return kkConsumeBytesToString(kk_runtime_active_reverse_lookup(rt))
    }

    @discardableResult
    public func setReverseLookup(_ identifier: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let rt = rawRuntime else { return false }
        return withUtf8Bytes(identifier) { p, l in
            kk_runtime_set_reverse_lookup(rt, p, l)
        } != 0
    }

    public func symbolCategories() -> [KeyKeySymbolCategory] {
        lock.lock()
        defer { lock.unlock() }
        if let cached = cachedSymbolCategories {
            return cached
        }
        guard let rt = rawRuntime else { return [] }
        let cats = KeyKeySymbolCategory.decodeList(kk_runtime_symbol_categories(rt))
        cachedSymbolCategories = cats
        return cats
    }

    public func convertOutputFilters(_ text: String) -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let rt = rawRuntime, !text.isEmpty else { return text }
        let raw = withUtf8Bytes(text) { p, l in
            kk_runtime_convert_output_filters(rt, p, l)
        }
        return kkConsumeBytesToString(raw)
    }

    public func createSession() -> KeyKeySession {
        return KeyKeySession(runtime: self)
    }
}

public final class KeyKeySession {
    private static let shiftTapTimeoutSeconds: TimeInterval = 0.300

    public let runtime: KeyKeyRuntime
    private var rawSession: OpaquePointer?
    private var activated: Bool = false
    private var alphanumericMode: Bool = false
    private var fullWidthMode: Bool = false
    private var shiftTapPending: Bool = false
    private var shiftTapAccepted: Bool = false
    private var shiftDownTimestamp: TimeInterval = 0
    private var lastKnownCapsLockOn: Bool = false

    public init(runtime: KeyKeyRuntime) {
        self.runtime = runtime
        runtime.lock.lock()
        if runtime.rawRuntime != nil {
            self.rawSession = kk_session_create()
            self.alphanumericMode = (runtime.appearanceSettings.initialInputMode == "English")
        }
        runtime.lock.unlock()
    }

    deinit {
        deactivate()
        runtime.lock.lock()
        if let s = rawSession {
            kk_session_destroy(s)
            rawSession = nil
        }
        runtime.lock.unlock()
    }

    public func activate() {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        guard let s = rawSession, let rt = runtime.rawRuntime, !activated else { return }
        runtime.checkAndReloadConfigIfNeeded(force: false, signaled: false)
        kk_session_activate(s, rt)
        activated = true
    }

    public func deactivate() {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        guard let s = rawSession, let rt = runtime.rawRuntime, activated else { return }
        kk_session_deactivate(s, rt)
        activated = false
    }

    public func clearComposition() {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        if let s = rawSession {
            kk_session_clear(s)
        }
        shiftTapPending = false
        shiftTapAccepted = false
    }

    public func cancelPendingShiftTap() {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        shiftTapPending = false
        shiftTapAccepted = false
        if let s = rawSession {
            kk_session_note_passthrough_key(s, UInt32(KK_KEY_ESC), 0)
        }
    }

    public func resetPassThroughContext() {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        if let s = rawSession {
            kk_session_note_passthrough_key(s, UInt32(KK_KEY_ESC), 0)
        }
    }

    public func isAlphanumericMode(capsLockOn: Bool? = nil) -> Bool {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        if runtime.appearanceSettings.capsLockAlphanumeric {
            return capsLockOn ?? lastKnownCapsLockOn
        }
        return alphanumericMode
    }

    public func setAlphanumericMode(_ value: Bool) {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        if runtime.appearanceSettings.capsLockAlphanumeric {
            return
        }
        shiftTapPending = false
        shiftTapAccepted = false
        if let s = rawSession {
            if value && (kk_session_is_composing(s) != 0 || kk_session_is_candidate_visible(s) != 0) {
                kk_session_clear(s)
            }
            kk_session_note_passthrough_key(s, UInt32(KK_KEY_ESC), 0)
        }
        alphanumericMode = value
    }

    public var isFullWidthMode: Bool {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        return fullWidthMode
    }

    public func setFullWidthMode(_ value: Bool) {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        fullWidthMode = value
    }

    public var isComposing: Bool {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        guard let s = rawSession else { return false }
        return kk_session_is_composing(s) != 0
    }

    public var isCandidateVisible: Bool {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        guard let s = rawSession else { return false }
        return kk_session_is_candidate_visible(s) != 0
    }

    public func flushResidueTextAndClear() -> String {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        guard let s = rawSession, let rt = runtime.rawRuntime else { return "" }
        let residue = kkConsumeBytesToString(kk_session_residue_text(s, rt))
        kk_session_clear(s)
        return residue
    }

    private func populateSnapshotLocked(handled: Bool) -> KeyKeyStepSnapshot {
        guard let s = rawSession, let rt = runtime.rawRuntime else { return KeyKeyStepSnapshot() }
        return KeyKeyStepSnapshot.decode(kk_session_snapshot(s, rt, handled ? 1 : 0))
    }

    private func dismissAssociatedIfAnyLocked() -> KeyKeyStepSnapshot? {
        guard let s = rawSession, let rt = runtime.rawRuntime else { return nil }
        let dismissed = kk_session_dismiss_associated_if_any(s, rt)
        if dismissed.ptr != nil && dismissed.len > 0 {
            return KeyKeyStepSnapshot.decode(dismissed)
        }
        kk_bytes_free(dismissed)
        return nil
    }

    public func snapshotState() -> KeyKeyStepSnapshot {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        return populateSnapshotLocked(handled: false)
    }

    @discardableResult
    public func dismissAssociatedPhrasesIfAny() -> KeyKeyStepSnapshot? {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        return dismissAssociatedIfAnyLocked()
    }

    public func toggleAlphanumericModeWithToast(fromShiftTap: Bool = false) -> KeyKeyStepSnapshot {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        var res = KeyKeyStepSnapshot()
        let cfg = runtime.appearanceSettings
        if cfg.capsLockAlphanumeric {
            return res
        }
        shiftTapPending = false
        shiftTapAccepted = false
        if let s = rawSession, let rt = runtime.rawRuntime,
           (kk_session_is_composing(s) != 0 || kk_session_is_candidate_visible(s) != 0) {
            let useRawOnShift = fromShiftTap
                && !alphanumericMode
                && !cfg.ignoreShiftToggle
                && !cfg.capsLockAlphanumeric
                && cfg.commitRawAsciiOnShiftToggle
            if useRawOnShift {
                let raw = kkConsumeBytesToString(kk_session_shift_toggle_raw_text(s, rt))
                if !raw.isEmpty {
                    res.committedText = fullWidthMode
                        ? MacKeyTranslator.convertAsciiToFullWidth(raw)
                        : raw
                }
            } else if kk_session_is_composing(s) != 0 {
                let residue = kkConsumeBytesToString(kk_session_residue_text(s, rt))
                if !residue.isEmpty {
                    res.committedText = residue
                }
            }
            kk_session_clear(s)
        }
        if let s = rawSession {
            kk_session_note_passthrough_key(s, UInt32(KK_KEY_ESC), 0)
        }
        alphanumericMode.toggle()
        res.handled = true
        res.stateChanged = true
        if cfg.showNotifyWindow {
            let lang = cfg.uiLanguage
            if alphanumericMode {
                res.statusToastBody = fullWidthMode
                    ? KeyKeyLocalization.t(lang, zhHK: "英文（全形）", zhCN: "英文（全角）", en: "English (Full-Width)")
                    : KeyKeyLocalization.t(lang, zhHK: "英文", zhCN: "英文", en: "English")
            } else {
                res.statusToastBody = fullWidthMode
                    ? KeyKeyLocalization.t(lang, zhHK: "中文（全形）", zhCN: "中文（全角）", en: "Chinese (Full-Width)")
                    : KeyKeyLocalization.t(lang, zhHK: "中文", zhCN: "中文", en: "Chinese")
            }
        }
        return res
    }

    public func toggleFullWidthModeWithToast() -> KeyKeyStepSnapshot {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        shiftTapPending = false
        shiftTapAccepted = false
        _ = dismissAssociatedIfAnyLocked()
        var res = populateSnapshotLocked(handled: true)
        fullWidthMode.toggle()
        res.handled = true
        res.stateChanged = true
        let cfg = runtime.appearanceSettings
        if cfg.showNotifyWindow {
            let lang = cfg.uiLanguage
            res.statusToastBody = fullWidthMode
                ? KeyKeyLocalization.t(lang, zhHK: "全形", zhCN: "全角", en: "Full-Width")
                : KeyKeyLocalization.t(lang, zhHK: "半形", zhCN: "半角", en: "Half-Width")
        }
        return res
    }

    public func toggleSimplifiedChineseWithToast() -> KeyKeyStepSnapshot {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        shiftTapPending = false
        shiftTapAccepted = false
        _ = dismissAssociatedIfAnyLocked()
        var res = populateSnapshotLocked(handled: true)
        let enabled = runtime.toggleSimplifiedChinese()
        res.handled = true
        res.stateChanged = true
        let cfg = runtime.appearanceSettings
        if cfg.showNotifyWindow {
            let lang = cfg.uiLanguage
            res.statusToastBody = enabled
                ? KeyKeyLocalization.t(lang, zhHK: "簡體中文", zhCN: "简体中文", en: "Simplified Chinese")
                : KeyKeyLocalization.t(lang, zhHK: "繁體中文", zhCN: "繁体中文", en: "Traditional Chinese")
        }
        return res
    }

    public func cycleInputMethodWithToast() -> KeyKeyStepSnapshot {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        var res = KeyKeyStepSnapshot()
        shiftTapPending = false
        shiftTapAccepted = false
        if isComposing || isCandidateVisible {
            let residue = flushResidueTextAndClear()
            if !residue.isEmpty { res.committedText = residue }
        }
        _ = runtime.cycleNextInputMethod()
        alphanumericMode = false
        res.handled = true
        res.stateChanged = true
        if runtime.appearanceSettings.showNotifyWindow {
            res.statusToastBody = runtime.primaryInputMethodLocalizedName()
        }
        return res
    }

    public func selectInputMethodWithToast(_ identifier: String) -> KeyKeyStepSnapshot {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        var res = KeyKeyStepSnapshot()
        shiftTapPending = false
        shiftTapAccepted = false
        if isComposing || isCandidateVisible {
            let residue = flushResidueTextAndClear()
            if !residue.isEmpty { res.committedText = residue }
        }
        guard runtime.setPrimaryInputMethod(identifier) else { return res }
        alphanumericMode = false
        res.handled = true
        res.stateChanged = true
        if runtime.appearanceSettings.showNotifyWindow {
            res.statusToastBody = runtime.primaryInputMethodLocalizedName()
        }
        return res
    }

    private func shouldPassThroughWhenIdle(
        keyCode: UInt16,
        ctrl: Bool,
        opt: Bool,
        cmd: Bool,
        shift: Bool
    ) -> Bool {
        if cmd { return true }
        if MacKeyTranslator.isFunctionKeyCode(keyCode) { return true }
        if MacKeyTranslator.isNavigationOrEditKeyCode(keyCode) { return true }
        if ctrl && !opt && keyCode == MacKeyTranslator.vkSpace { return true }
        if opt && !ctrl { return true }
        if !ctrl && !opt && !shift && keyCode == MacKeyTranslator.vkSpace && !fullWidthMode { return true }
        return false
    }

    /// Probes whether a key input would be handled (1:1 parity with `handleMacKey` for test verification).
    public func testMacKey(_ input: MacKeyInput) -> Bool {
        return handleMacKey(input, testOnly: true, now: Date().timeIntervalSinceReferenceDate).handled
    }

    /// Primary macOS key event entry point mirroring `KeyKeyEngineSession::handleVirtualKey`.
    public func handleMacKey(
        _ input: MacKeyInput,
        testOnly: Bool = false,
        now: TimeInterval = Date().timeIntervalSinceReferenceDate
    ) -> KeyKeyStepSnapshot {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }

        var res = KeyKeyStepSnapshot()
        guard let s = rawSession, let rt = runtime.rawRuntime else { return res }
        if !activated { activate() }

        let flags = input.modifierFlags
        let shiftDown = flags.contains(.shift)
        let ctrlDown = flags.contains(.control)
        let optDown = flags.contains(.option)
        let cmdDown = flags.contains(.command)
        let capsLockOn = flags.contains(.capsLock)
        lastKnownCapsLockOn = capsLockOn

        // 1. Handle `.flagsChanged` (Shift tap toggle & CapsLock alphanumeric mode)
        if input.isFlagsChanged {
            let cfg = runtime.appearanceSettings
            if MacKeyTranslator.isShiftKeyCode(input.keyCode) {
                if cfg.ignoreShiftToggle || cfg.capsLockAlphanumeric {
                    shiftTapPending = false
                    shiftTapAccepted = false
                    return res
                }
                if shiftDown {
                    if !ctrlDown && !optDown && !cmdDown {
                        if !shiftTapPending {
                            shiftTapPending = true
                            shiftTapAccepted = false
                            shiftDownTimestamp = now
                        }
                    } else {
                        shiftTapPending = false
                        shiftTapAccepted = false
                    }
                    return res
                } else {
                    let withinTimeout = shiftTapAccepted || ((now - shiftDownTimestamp) < Self.shiftTapTimeoutSeconds)
                    if shiftTapPending && !ctrlDown && !optDown && !cmdDown && withinTimeout {
                        if testOnly {
                            shiftTapAccepted = true
                            res.handled = true
                            return res
                        }
                        shiftTapPending = false
                        shiftTapAccepted = false
                        return toggleAlphanumericModeWithToast(fromShiftTap: true)
                    }
                    shiftTapPending = false
                    shiftTapAccepted = false
                    return res
                }
            }

            if input.keyCode == MacKeyTranslator.vkCapsLock {
                shiftTapPending = false
                shiftTapAccepted = false
                if cfg.capsLockAlphanumeric && !testOnly {
                    if isComposing || isCandidateVisible {
                        let residue = flushResidueTextAndClear()
                        if !residue.isEmpty { res.committedText = residue }
                    }
                    res.stateChanged = true
                }
                return res
            }

            shiftTapPending = false
            shiftTapAccepted = false
            return res
        }

        if input.isKeyUp { return res }
        shiftTapPending = false
        shiftTapAccepted = false

        // Always pass through macOS Command shortcuts (⌘C, ⌘V, ⌘Space, etc.)
        if cmdDown {
            if !testOnly {
                kk_session_note_passthrough_key(s, UInt32(KK_KEY_ESC), 0)
            }
            return dismissAssociatedIfAnyLocked() ?? res
        }

        let composingOrCand = isComposing || isCandidateVisible

        // Shift+Space: Full-width / Half-width toggle (consumed no-op mid-composition)
        if input.keyCode == MacKeyTranslator.vkSpace && shiftDown && !ctrlDown && !optDown {
            if isComposing {
                res = populateSnapshotLocked(handled: true)
                res.handled = true
                res.stateChanged = false
                return res
            }
            if testOnly {
                res.handled = true
                return res
            }
            return toggleFullWidthModeWithToast()
        }

        if !composingOrCand {
            runtime.checkAndReloadConfigIfNeeded(force: false, signaled: false)
        }

        let cfg = runtime.appearanceSettings

        // Ctrl+\ : cycle input method
        if input.keyCode == MacKeyTranslator.vkBackslash && ctrlDown && !optDown {
            if !cfg.toggleInputMethodWithCtrlBackslash { return dismissAssociatedIfAnyLocked() ?? res }
            if testOnly { res.handled = true; return res }
            return cycleInputMethodWithToast()
        }

        // Ctrl+Opt+, : open 46-key QWERTY punctuation keyboard
        if input.keyCode == MacKeyTranslator.vkComma && ctrlDown && optDown {
            if testOnly { res.handled = true; return res }
            res = dismissAssociatedIfAnyLocked() ?? populateSnapshotLocked(handled: true)
            res.handled = true
            res.openPunctuationKeyboard = true
            return res
        }

        // Ctrl+Opt+. : toggle persistent Symbol Table window
        if input.keyCode == MacKeyTranslator.vkPeriod && ctrlDown && optDown {
            if testOnly { res.handled = true; return res }
            res = dismissAssociatedIfAnyLocked() ?? populateSnapshotLocked(handled: true)
            res.handled = true
            res.openSymbolWindow = true
            return res
        }

        // Ctrl+Opt+<SimpToggleKey> (disabled by default)
        if ctrlDown && optDown && !cfg.chineseConverterToggleKey.isEmpty,
           let targetScalar = cfg.chineseConverterToggleKey.uppercased().utf8.first,
           let keyLetter = MacKeyTranslator.uppercaseAsciiLetter(for: input.keyCode),
           keyLetter == targetScalar {
            if testOnly { res.handled = true; return res }
            return toggleSimplifiedChineseWithToast()
        }

        // Ctrl+Opt+<RepeatCommitKey> (disabled by default, idle only)
        if ctrlDown && optDown && !cfg.repeatLastCommitTextKey.isEmpty,
           let targetScalar = cfg.repeatLastCommitTextKey.uppercased().utf8.first,
           let keyLetter = MacKeyTranslator.uppercaseAsciiLetter(for: input.keyCode),
           keyLetter == targetScalar,
           !composingOrCand {
            if testOnly { res.handled = true; return res }
            return repeatLastCommittedText()
        }

        let effectiveAlpha = cfg.capsLockAlphanumeric ? capsLockOn : alphanumericMode
        if effectiveAlpha && !composingOrCand {
            if fullWidthMode && !ctrlDown && !optDown {
                if input.keyCode == MacKeyTranslator.vkSpace {
                    res.handled = true
                    if !testOnly { res.committedText = "\u{3000}" }
                    return res
                }
                let effCaps = cfg.capsLockAlphanumeric ? false : capsLockOn
                if let ch = MacKeyTranslator.printableAsciiFromKeyCode(input.keyCode, shiftDown: shiftDown, capsLockOn: effCaps) {
                    res.handled = true
                    if !testOnly { res.committedText = MacKeyTranslator.toFullWidthAscii(ch) }
                    return res
                }
            } else if cfg.capsLockAlphanumeric && capsLockOn && !ctrlDown && !optDown {
                // SYSTEM_KNOWLEDGE.md §10: Invert A..Z case when CapsLock drives alphanumeric mode
                if let upperLetter = MacKeyTranslator.uppercaseAsciiLetter(for: input.keyCode) {
                    res.handled = true
                    if !testOnly {
                        let outByte: UInt8 = shiftDown ? upperLetter : (upperLetter + 32)
                        res.committedText = String(UnicodeScalar(outByte))
                    }
                    return res
                }
            }
            if !testOnly {
                kk_session_note_passthrough_key(s, UInt32(KK_KEY_ESC), 0)
            }
            return res
        }

        if !composingOrCand && shouldPassThroughWhenIdle(keyCode: input.keyCode, ctrl: ctrlDown, opt: optDown, cmd: cmdDown, shift: shiftDown) {
            if !testOnly {
                kk_session_note_passthrough_key(s, UInt32(KK_KEY_ESC), 0)
            }
            return res
        }

        if !composingOrCand && input.keyCode == MacKeyTranslator.vkSpace && !shiftDown && !ctrlDown && !optDown && fullWidthMode {
            res.handled = true
            if !testOnly {
                kk_session_note_passthrough_key(s, UInt32(KK_KEY_SPACE), 0)
                res.committedText = "\u{3000}"
            }
            return res
        }

        guard let translated = MacKeyTranslator.translateToOVKey(
            input: input,
            capsLockAlphanumeric: cfg.capsLockAlphanumeric
        ) else {
            if !testOnly {
                kk_session_note_passthrough_key(s, UInt32(KK_KEY_ESC), 0)
            }
            return dismissAssociatedIfAnyLocked() ?? res
        }

        let wantsChineseFullWidthFallback = fullWidthMode && !ctrlDown && !optDown &&
            ((input.keyCode == MacKeyTranslator.vkSpace && !shiftDown) || translated.printableAscii != nil)

        if testOnly {
            let engineHandles = kk_session_test_key(s, rt, translated.ovKeyCode, translated.ovModifiers) != 0
            if engineHandles || wantsChineseFullWidthFallback {
                res.handled = true
                return res
            }
            return dismissAssociatedIfAnyLocked() ?? res
        }

        res = handleOVKey(keyCode: translated.ovKeyCode, modifiers: translated.ovModifiers)
        if !res.handled && wantsChineseFullWidthFallback {
            if input.keyCode == MacKeyTranslator.vkSpace && !shiftDown {
                res.handled = true
                res.stateChanged = true
                res.committedText = "\u{3000}"
            } else if let printable = translated.printableAscii {
                var fwChar = printable
                if cfg.capsLockAlphanumeric && capsLockOn,
                   let unCapped = MacKeyTranslator.printableAsciiFromKeyCode(input.keyCode, shiftDown: shiftDown, capsLockOn: false) {
                    fwChar = unCapped
                }
                res.handled = true
                res.stateChanged = true
                res.committedText = MacKeyTranslator.toFullWidthAscii(fwChar)
            }
        }
        return res
    }

    public func handleOVKey(keyCode: UInt32, modifiers: UInt32, directText: String = "") -> KeyKeyStepSnapshot {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        guard let s = rawSession, let rt = runtime.rawRuntime else { return KeyKeyStepSnapshot() }
        if !activated { activate() }

        var mods = modifiers
        if !directText.isEmpty {
            mods |= UInt32(KK_MOD_DIRECT_TEXT)
        }
        let raw = withUtf8Bytes(directText) { dp, dl in
            kk_session_handle_key(s, rt, keyCode, mods, dp, dl)
        }
        var res = KeyKeyStepSnapshot.decode(raw)
        if fullWidthMode && !res.committedText.isEmpty {
            res.committedText = MacKeyTranslator.convertAsciiToFullWidth(res.committedText)
        }
        return res
    }

    public func highlightCandidate(globalIndex: Int) -> KeyKeyStepSnapshot {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        guard let s = rawSession, let rt = runtime.rawRuntime, globalIndex >= 0 else { return KeyKeyStepSnapshot() }
        return KeyKeyStepSnapshot.decode(kk_session_highlight_candidate(s, rt, globalIndex))
    }

    public func selectCandidate(pageLocalIndex: Int) -> KeyKeyStepSnapshot {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        guard let s = rawSession, let rt = runtime.rawRuntime, pageLocalIndex >= 0 else { return KeyKeyStepSnapshot() }
        return KeyKeyStepSnapshot.decode(kk_session_select_candidate(s, rt, pageLocalIndex))
    }

    public func changeCandidatePage(nextPage: Bool) -> KeyKeyStepSnapshot {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        guard let s = rawSession, let rt = runtime.rawRuntime else { return KeyKeyStepSnapshot() }
        return KeyKeyStepSnapshot.decode(kk_session_change_page(s, rt, nextPage ? 1 : 0))
    }

    public func cancelCandidates() -> KeyKeyStepSnapshot {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        guard let s = rawSession, let rt = runtime.rawRuntime else { return KeyKeyStepSnapshot() }
        return KeyKeyStepSnapshot.decode(kk_session_cancel_candidates(s, rt))
    }

    public func commitDirectText(_ text: String) -> KeyKeyStepSnapshot {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        guard let s = rawSession, let rt = runtime.rawRuntime, !text.isEmpty else { return KeyKeyStepSnapshot() }
        let raw = withUtf8Bytes(text) { tp, tl in
            kk_session_commit_direct(s, rt, tp, tl)
        }
        return KeyKeyStepSnapshot.decode(raw)
    }

    public func repeatLastCommittedText() -> KeyKeyStepSnapshot {
        runtime.lock.lock()
        defer { runtime.lock.unlock() }
        guard let s = rawSession, let rt = runtime.rawRuntime else { return KeyKeyStepSnapshot() }
        if !activated { activate() }
        return KeyKeyStepSnapshot.decode(kk_session_repeat_last_commit(s, rt))
    }
}
