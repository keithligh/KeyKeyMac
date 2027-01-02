import Foundation
#if canImport(KeyKeyEngineFFI)
import KeyKeyEngineFFI
#endif

// MARK: - Little-Endian Binary Wire Reader for Rust `KkBytes`

/// Structural caps applied before allocation/indexing so malformed or hostile wire payloads cannot
/// trigger unbounded memory or work. Payloads exceeding these limits are rejected as malformed
/// (empty/default results) instead of partially committing bogus state. The valid wire format is
/// unchanged.
private enum KeyKeyWireLimits {
    static let maxStringBytes = 4 * 1024 * 1024
    static let maxHighlightRanges = 65_536
    static let maxCandidates = 65_536
    static let maxAllCandidates = 262_144
    static let maxAnnotations = 65_536
    static let maxInputMethods = 4_096
    static let maxSymbolCategories = 8_192
}

public final class KeyKeyWireReader {
    private let raw: KkBytes
    private var pos: Int = 0

    public init(_ bytes: KkBytes) {
        self.raw = bytes
    }

    deinit {
        // `kk_bytes_free` is an independent FFI helper (allowlisted): it carries no shared
        // handle state and needs no runtime lock. The reader takes ownership of the buffer copy
        // it was initialized with and frees it exactly once here.
        kk_bytes_free(raw)
    }

    /// Validated readable byte count; forged or inconsistent `KkBytes` metadata yields zero so
    /// reads fail closed instead of dereferencing an invalid span.
    private var validByteCount: Int {
        guard raw.ptr != nil, raw.len > 0, raw.cap > 0, raw.len <= raw.cap else { return 0 }
        return raw.len
    }

    fileprivate var hasRemainingBytes: Bool {
        return pos >= 0 && pos < validByteCount
    }

    fileprivate var remainingBytes: Int {
        let count = validByteCount
        guard pos >= 0, pos < count else { return 0 }
        return count - pos
    }

    public func readU8() -> UInt8? {
        let count = validByteCount
        guard let ptr = raw.ptr, pos >= 0, pos < count else { return nil }
        let val = ptr[pos]
        pos += 1
        return val
    }

    public func readBool() -> Bool? {
        guard let v = readU8() else { return nil }
        return v != 0
    }

    public func readU32() -> UInt32? {
        let count = validByteCount
        guard let ptr = raw.ptr, pos >= 0, pos <= count, count - pos >= 4 else { return nil }
        let b0 = UInt32(ptr[pos])
        let b1 = UInt32(ptr[pos + 1]) << 8
        let b2 = UInt32(ptr[pos + 2]) << 16
        let b3 = UInt32(ptr[pos + 3]) << 24
        pos += 4
        return b0 | b1 | b2 | b3
    }

    public func readI32() -> Int32? {
        guard let u = readU32() else { return nil }
        return Int32(bitPattern: u)
    }

    public func readString(maxBytes: Int? = nil) -> String? {
        guard let byteLenU32 = readU32() else { return nil }
        let byteLen = Int(byteLenU32)
        let limit = maxBytes ?? KeyKeyWireLimits.maxStringBytes
        guard byteLen <= limit else { return nil }
        let count = validByteCount
        guard pos >= 0, pos <= count, count - pos >= byteLen else { return nil }
        if byteLen == 0 {
            return ""
        }
        guard let ptr = raw.ptr else { return nil }
        let buf = UnsafeBufferPointer(start: ptr.advanced(by: pos), count: byteLen)
        guard let decoded = String(bytes: Array(buf), encoding: .utf8) else { return nil }
        pos += byteLen
        return decoded
    }
}

public func kkConsumeBytesToString(_ raw: KkBytes) -> String {
    // `kk_bytes_free` is an independent FFI helper (allowlisted): it is safe for null/zero and
    // invalid structs and does not require a runtime lock. Free the owned buffer exactly once.
    defer { kk_bytes_free(raw) }
    guard let ptr = raw.ptr, raw.len > 0, raw.cap > 0, raw.len <= raw.cap else { return "" }
    guard raw.len <= KeyKeyWireLimits.maxStringBytes else { return "" }
    let buf = UnsafeBufferPointer(start: ptr, count: raw.len)
    return String(bytes: Array(buf), encoding: .utf8) ?? ""
}

// MARK: - Decoded FFI Models

public struct KeyKeyAppearanceSettings: Equatable {
    public var horizontalCandidatePanel: Bool = false
    public var themeMode: String = "Auto" // "Auto", "Light", "Dark", "Classic"
    public var candidateFontSize: Int = 14
    public var showNotifyWindow: Bool = false
    public var ignoreShiftToggle: Bool = true
    public var capsLockAlphanumeric: Bool = false
    public var initialInputMode: String = "Chinese"
    public var chineseConverterToggleKey: String = ""
    public var uiLanguage: String = "zh-HK"
    public var toggleInputMethodWithCtrlBackslash: Bool = true
    public var repeatLastCommitTextKey: String = ""
    public var oneKeyTrigger: String = ""
    public var playSoundOnTypingError: Bool = true
    public var showFloatingBar: Bool = true
    public var floatingBarMiniMode: Bool = false
    public var floatingBarPosX: Int = -1
    public var floatingBarPosY: Int = -1
    public var transparentStatusBar: Bool = false
    public var useFloatingInputBuffer: Bool = false
    public var keyboardFollowCursor: Bool = true
    public var highlightColor: String = ""
    public var backgroundColor: String = ""
    public var textColor: String = ""
    public var lastSymbolTablePage: Int = 0
    public var commitRawAsciiOnShiftToggle: Bool = false
    public var toggleFullWidthWithShiftSpace: Bool = false

    public init() {}

    /// Transactional decode: any truncated field, invalid UTF-8, oversized string, or trailing
    /// garbage rejects the whole payload and returns default settings. Clean EOF at an optional
    /// trailing-field boundary keeps the defaults for the not-yet-present fields (shorter
    /// payloads remain readable).
    public static func decode(_ raw: KkBytes) -> KeyKeyAppearanceSettings {
        let r = KeyKeyWireReader(raw)
        guard
            let horiz = r.readBool(),
            let theme = r.readString(),
            let fontSize = r.readU32(),
            let showNotify = r.readBool(),
            let ignoreShift = r.readBool(),
            let capsAlpha = r.readBool(),
            let initMode = r.readString(),
            let scToggle = r.readString(),
            let uiLang = r.readString()
        else {
            return KeyKeyAppearanceSettings()
        }
        var app = KeyKeyAppearanceSettings()
        app.horizontalCandidatePanel = horiz
        app.themeMode = theme
        app.candidateFontSize = Int(fontSize)
        app.showNotifyWindow = showNotify
        app.ignoreShiftToggle = ignoreShift
        app.capsLockAlphanumeric = capsAlpha
        app.initialInputMode = initMode
        app.chineseConverterToggleKey = scToggle
        app.uiLanguage = uiLang

        if r.hasRemainingBytes {
            guard let v = r.readBool() else { return KeyKeyAppearanceSettings() }
            app.toggleInputMethodWithCtrlBackslash = v
        }
        if r.hasRemainingBytes {
            guard let v = r.readString() else { return KeyKeyAppearanceSettings() }
            app.repeatLastCommitTextKey = v
        }
        if r.hasRemainingBytes {
            guard let v = r.readString() else { return KeyKeyAppearanceSettings() }
            app.oneKeyTrigger = v
        }
        if r.hasRemainingBytes {
            guard let v = r.readBool() else { return KeyKeyAppearanceSettings() }
            app.playSoundOnTypingError = v
        }
        if r.hasRemainingBytes {
            guard let v = r.readBool() else { return KeyKeyAppearanceSettings() }
            app.showFloatingBar = v
        }
        if r.hasRemainingBytes {
            guard let v = r.readBool() else { return KeyKeyAppearanceSettings() }
            app.floatingBarMiniMode = v
        }
        if r.hasRemainingBytes {
            guard let x = r.readI32(), let y = r.readI32() else { return KeyKeyAppearanceSettings() }
            app.floatingBarPosX = Int(x)
            app.floatingBarPosY = Int(y)
        }
        if r.hasRemainingBytes {
            guard let v = r.readBool() else { return KeyKeyAppearanceSettings() }
            app.transparentStatusBar = v
        }
        if r.hasRemainingBytes {
            guard let v = r.readBool() else { return KeyKeyAppearanceSettings() }
            app.useFloatingInputBuffer = v
        }
        if r.hasRemainingBytes {
            guard let v = r.readBool() else { return KeyKeyAppearanceSettings() }
            app.keyboardFollowCursor = v
        }
        if r.hasRemainingBytes {
            guard let v = r.readString() else { return KeyKeyAppearanceSettings() }
            app.highlightColor = v
        }
        if r.hasRemainingBytes {
            guard let v = r.readString() else { return KeyKeyAppearanceSettings() }
            app.backgroundColor = v
        }
        if r.hasRemainingBytes {
            guard let v = r.readString() else { return KeyKeyAppearanceSettings() }
            app.textColor = v
        }
        if r.hasRemainingBytes {
            guard let v = r.readI32() else { return KeyKeyAppearanceSettings() }
            app.lastSymbolTablePage = max(0, Int(v))
        }
        if r.hasRemainingBytes {
            guard let v = r.readBool() else { return KeyKeyAppearanceSettings() }
            app.commitRawAsciiOnShiftToggle = v
        }
        if r.hasRemainingBytes {
            guard let v = r.readBool() else { return KeyKeyAppearanceSettings() }
            app.toggleFullWidthWithShiftSpace = v
        }
        if r.hasRemainingBytes {
            return KeyKeyAppearanceSettings()
        }
        return app
    }
}

public struct KeyKeyHighlightRange: Equatable {
    public var startUtf16: Int
    public var lengthUtf16: Int

    public init(startUtf16: Int, lengthUtf16: Int) {
        self.startUtf16 = startUtf16
        self.lengthUtf16 = lengthUtf16
    }
}

public struct KeyKeyStepSnapshot: Equatable {
    public var handled: Bool = false
    public var stateChanged: Bool = false
    public var beep: Bool = false

    public var committedText: String = ""
    public var composingText: String = ""
    public var cursorIndexUtf16: Int = 0
    public var solidHighlightRanges: [KeyKeyHighlightRange] = []

    public var candidateVisible: Bool = false
    public var candidateHorizontal: Bool = false
    public var highlightedCandidateIndex: Int = 0
    public var currentPage: Int = 0
    public var pageCount: Int = 0
    public var candidatesPerPage: Int = 10
    public var candidates: [String] = []
    public var allCandidates: [String] = []
    public var selectionKeys: [Character] = []

    public var toolTipText: String = ""
    public var readingRangeUtf16: KeyKeyHighlightRange = KeyKeyHighlightRange(startUtf16: 0, lengthUtf16: 0)
    public var candidateInControl: Bool = true
    public var candidateHeader: String = ""
    public var candidateAnnotations: [String] = []

    // Local macOS UI directives (not part of Rust wire payload)
    public var statusToastBody: String = ""
    public var openSymbolWindow: Bool = false
    public var openPunctuationKeyboard: Bool = false

    /// Returns true when a step produced an engine state transition, text commit, or UI directive
    /// requiring `KeyKeyInputController.applySnapshot` (matching Windows TSF `TextService.cpp`
    /// `applyStepResult` gating so unhandled no-op `.flagsChanged` or pass-through keys never
    /// wipe active `markedText`, `floatingInputBuffer`, or `candidatePanel` state).
    public var hasEngineOrUIEffects: Bool {
        return handled
            || stateChanged
            || !committedText.isEmpty
            || !toolTipText.isEmpty
            || !statusToastBody.isEmpty
            || beep
            || openSymbolWindow
            || openPunctuationKeyboard
    }

    public init() {}

    /// Transactional decode: a malformed/truncated/corrupt payload returns the empty default
    /// snapshot (`hasEngineOrUIEffects == false`) and never partially commits text or candidates.
    public static func decode(_ raw: KkBytes) -> KeyKeyStepSnapshot {
        let r = KeyKeyWireReader(raw)
        guard
            let handled = r.readBool(),
            let stateChanged = r.readBool(),
            let beep = r.readBool(),
            let committed = r.readString(),
            let composing = r.readString(),
            let cursorU32 = r.readU32(),
            let hlCountU32 = r.readU32()
        else {
            return KeyKeyStepSnapshot()
        }
        let hlCount = Int(hlCountU32)
        guard hlCount <= KeyKeyWireLimits.maxHighlightRanges, hlCount <= r.remainingBytes / 8 else {
            return KeyKeyStepSnapshot()
        }
        var highlightRanges: [KeyKeyHighlightRange] = []
        highlightRanges.reserveCapacity(hlCount)
        for _ in 0..<hlCount {
            guard let st = r.readU32(), let ln = r.readU32() else { return KeyKeyStepSnapshot() }
            highlightRanges.append(KeyKeyHighlightRange(startUtf16: Int(st), lengthUtf16: Int(ln)))
        }

        guard
            let candVis = r.readBool(),
            let candHoriz = r.readBool(),
            let hlIdx = r.readU32(),
            let curPage = r.readU32(),
            let pageCnt = r.readU32(),
            let perPage = r.readU32(),
            let candCountU32 = r.readU32()
        else {
            return KeyKeyStepSnapshot()
        }
        let candCount = Int(candCountU32)
        guard candCount <= KeyKeyWireLimits.maxCandidates, candCount <= r.remainingBytes / 4 else {
            return KeyKeyStepSnapshot()
        }
        var candidates: [String] = []
        candidates.reserveCapacity(candCount)
        for _ in 0..<candCount {
            guard let item = r.readString() else { return KeyKeyStepSnapshot() }
            candidates.append(item)
        }

        guard let allCountU32 = r.readU32() else { return KeyKeyStepSnapshot() }
        let allCount = Int(allCountU32)
        guard allCount <= KeyKeyWireLimits.maxAllCandidates, allCount <= r.remainingBytes / 4 else {
            return KeyKeyStepSnapshot()
        }
        var allCandidates: [String] = []
        allCandidates.reserveCapacity(allCount)
        for _ in 0..<allCount {
            guard let item = r.readString() else { return KeyKeyStepSnapshot() }
            allCandidates.append(item)
        }

        var selectionKeys: [Character] = []
        if r.hasRemainingBytes {
            guard let selKeysStr = r.readString() else { return KeyKeyStepSnapshot() }
            selectionKeys = Array(selKeysStr)
        }
        var toolTipText = ""
        if r.hasRemainingBytes {
            guard let tip = r.readString() else { return KeyKeyStepSnapshot() }
            toolTipText = tip
        }
        var readingRange = KeyKeyHighlightRange(startUtf16: 0, lengthUtf16: 0)
        if r.hasRemainingBytes {
            guard let rStart = r.readU32(), let rLen = r.readU32() else { return KeyKeyStepSnapshot() }
            readingRange = KeyKeyHighlightRange(startUtf16: Int(rStart), lengthUtf16: Int(rLen))
        }
        var candidateInControl = true
        if r.hasRemainingBytes {
            guard let inCtrl = r.readBool() else { return KeyKeyStepSnapshot() }
            candidateInControl = inCtrl
        }
        var candidateHeader = ""
        if r.hasRemainingBytes {
            guard let header = r.readString() else { return KeyKeyStepSnapshot() }
            candidateHeader = header
        }
        var candidateAnnotations: [String] = []
        if r.hasRemainingBytes {
            guard let annCountU32 = r.readU32() else { return KeyKeyStepSnapshot() }
            let annCount = Int(annCountU32)
            guard annCount <= KeyKeyWireLimits.maxAnnotations, annCount <= r.remainingBytes / 4 else {
                return KeyKeyStepSnapshot()
            }
            candidateAnnotations.reserveCapacity(annCount)
            for _ in 0..<annCount {
                guard let ann = r.readString() else { return KeyKeyStepSnapshot() }
                candidateAnnotations.append(ann)
            }
        }
        if r.hasRemainingBytes {
            return KeyKeyStepSnapshot()
        }

        var s = KeyKeyStepSnapshot()
        s.handled = handled
        s.stateChanged = stateChanged
        s.beep = beep
        s.committedText = committed
        s.composingText = composing
        s.cursorIndexUtf16 = Int(cursorU32)
        s.solidHighlightRanges = highlightRanges
        s.candidateVisible = candVis
        s.candidateHorizontal = candHoriz
        s.highlightedCandidateIndex = Int(hlIdx)
        s.currentPage = Int(curPage)
        s.pageCount = Int(pageCnt)
        s.candidatesPerPage = perPage > 0 ? Int(perPage) : 10
        s.candidates = candidates
        s.allCandidates = allCandidates
        s.selectionKeys = selectionKeys
        s.toolTipText = toolTipText
        s.readingRangeUtf16 = readingRange
        s.candidateInControl = candidateInControl
        s.candidateHeader = candidateHeader
        s.candidateAnnotations = candidateAnnotations
        return s
    }
}

public struct KeyKeyInputMethodInfo: Equatable, Identifiable {
    public var id: String { identifier }
    public var identifier: String
    public var localizedName: String
    public var suppressed: Bool

    public init(identifier: String, localizedName: String, suppressed: Bool) {
        self.identifier = identifier
        self.localizedName = localizedName
        self.suppressed = suppressed
    }

    public static func decodeList(_ raw: KkBytes) -> [KeyKeyInputMethodInfo] {
        let r = KeyKeyWireReader(raw)
        guard let countU32 = r.readU32() else { return [] }
        let count = Int(countU32)
        guard count <= KeyKeyWireLimits.maxInputMethods, count <= r.remainingBytes / 9 else { return [] }
        var out: [KeyKeyInputMethodInfo] = []
        out.reserveCapacity(count)
        for _ in 0..<count {
            guard let id = r.readString(), let name = r.readString(), let sup = r.readBool() else {
                return []
            }
            out.append(KeyKeyInputMethodInfo(identifier: id, localizedName: name, suppressed: sup))
        }
        guard !r.hasRemainingBytes else { return [] }
        return out
    }
}

public struct KeyKeySymbolCategory: Equatable {
    public var name: String
    public var isButtonList: Bool
    public var items: [String]
    public var labels: [String]

    public init(name: String, isButtonList: Bool, items: [String], labels: [String]) {
        self.name = name
        self.isButtonList = isButtonList
        self.items = items
        self.labels = labels
    }

    public static func decodeList(_ raw: KkBytes) -> [KeyKeySymbolCategory] {
        let r = KeyKeyWireReader(raw)
        guard let catCountU32 = r.readU32() else { return [] }
        let catCount = Int(catCountU32)
        guard catCount <= KeyKeyWireLimits.maxSymbolCategories, catCount <= r.remainingBytes / 9 else {
            return []
        }
        var out: [KeyKeySymbolCategory] = []
        out.reserveCapacity(catCount)
        for _ in 0..<catCount {
            guard let name = r.readString(), let isBtn = r.readBool(), let itemCountU32 = r.readU32() else {
                return []
            }
            let itemCount = Int(itemCountU32)
            // The producer can emit arbitrarily many nonempty lines for a custom category;
            // bound by available payload bytes instead of a fixed item-count cap that would
            // hide the entire category list.
            guard itemCount <= r.remainingBytes / 8 else {
                return []
            }
            var items: [String] = []
            var labels: [String] = []
            items.reserveCapacity(itemCount)
            labels.reserveCapacity(itemCount)
            for _ in 0..<itemCount {
                guard let item = r.readString(), let label = r.readString() else { return [] }
                items.append(item)
                labels.append(label)
            }
            out.append(KeyKeySymbolCategory(name: name, isButtonList: isBtn, items: items, labels: labels))
        }
        guard !r.hasRemainingBytes else { return [] }
        return out
    }
}

public struct KeyKeyPhraseRow: Equatable, Identifiable {
    public var id: String { "\(phrase)\u{001F}\(reading)" }
    public var phrase: String
    public var reading: String

    public init(phrase: String, reading: String) {
        self.phrase = phrase
        self.reading = reading
    }

    public static func decodeSingle(_ raw: KkBytes) -> KeyKeyPhraseRow? {
        let r = KeyKeyWireReader(raw)
        // Phrase strings are bounded by the remaining payload bytes rather than the generic
        // 4 MiB string cap: one unusual imported phrase must not hide the whole phrase list.
        guard let phrase = r.readString(maxBytes: r.remainingBytes),
              let reading = r.readString(maxBytes: r.remainingBytes) else { return nil }
        guard !r.hasRemainingBytes else { return nil }
        return KeyKeyPhraseRow(phrase: phrase, reading: reading)
    }

    public static func decodeList(_ raw: KkBytes) -> [KeyKeyPhraseRow] {
        let r = KeyKeyWireReader(raw)
        guard let countU32 = r.readU32() else { return [] }
        let count = Int(countU32)
        // No artificial row-count cap: the producer can legitimately store more than
        // 262,144 phrases. The remaining-byte bound still rejects impossible counts before
        // allocation (each row requires two 4-byte string lengths minimum).
        guard count <= r.remainingBytes / 8 else { return [] }
        var out: [KeyKeyPhraseRow] = []
        out.reserveCapacity(count)
        for _ in 0..<count {
            guard let p = r.readString(maxBytes: r.remainingBytes),
                  let rd = r.readString(maxBytes: r.remainingBytes) else { return [] }
            out.append(KeyKeyPhraseRow(phrase: p, reading: rd))
        }
        guard !r.hasRemainingBytes else { return [] }
        return out
    }
}
