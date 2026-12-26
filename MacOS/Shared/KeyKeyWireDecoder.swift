import Foundation
#if canImport(KeyKeyEngineFFI)
import KeyKeyEngineFFI
#endif

// MARK: - Little-Endian Binary Wire Reader for Rust `KkBytes`

public final class KeyKeyWireReader {
    private let raw: KkBytes
    private var pos: Int = 0

    public init(_ bytes: KkBytes) {
        self.raw = bytes
    }

    deinit {
        kk_bytes_free(raw)
    }

    public func readU8() -> UInt8? {
        guard let ptr = raw.ptr, pos < raw.len else { return nil }
        let val = ptr[pos]
        pos += 1
        return val
    }

    public func readBool() -> Bool? {
        guard let v = readU8() else { return nil }
        return v != 0
    }

    public func readU32() -> UInt32? {
        guard let ptr = raw.ptr, pos <= raw.len, raw.len - pos >= 4 else { return nil }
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

    public func readString() -> String? {
        guard let byteLenU32 = readU32() else { return nil }
        let byteLen = Int(byteLenU32)
        guard pos <= raw.len, raw.len - pos >= byteLen else { return nil }
        if byteLen == 0 {
            return ""
        }
        guard let ptr = raw.ptr else { return nil }
        let buf = UnsafeBufferPointer(start: ptr.advanced(by: pos), count: byteLen)
        pos += byteLen
        return String(decoding: buf, as: UTF8.self)
    }
}

public func kkConsumeBytesToString(_ raw: KkBytes) -> String {
    defer { kk_bytes_free(raw) }
    guard let ptr = raw.ptr, raw.len > 0 else { return "" }
    let buf = UnsafeBufferPointer(start: ptr, count: raw.len)
    return String(decoding: buf, as: UTF8.self)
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

    public init() {}

    public static func decode(_ raw: KkBytes) -> KeyKeyAppearanceSettings {
        var app = KeyKeyAppearanceSettings()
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
            return app
        }
        app.horizontalCandidatePanel = horiz
        app.themeMode = theme
        app.candidateFontSize = Int(fontSize)
        app.showNotifyWindow = showNotify
        app.ignoreShiftToggle = ignoreShift
        app.capsLockAlphanumeric = capsAlpha
        app.initialInputMode = initMode
        app.chineseConverterToggleKey = scToggle
        app.uiLanguage = uiLang

        if let v = r.readBool() { app.toggleInputMethodWithCtrlBackslash = v }
        if let v = r.readString() { app.repeatLastCommitTextKey = v }
        if let v = r.readString() { app.oneKeyTrigger = v }
        if let v = r.readBool() { app.playSoundOnTypingError = v }
        if let v = r.readBool() { app.showFloatingBar = v }
        if let v = r.readBool() { app.floatingBarMiniMode = v }
        if let x = r.readI32(), let y = r.readI32() {
            app.floatingBarPosX = Int(x)
            app.floatingBarPosY = Int(y)
        }
        if let v = r.readBool() { app.transparentStatusBar = v }
        if let v = r.readBool() { app.useFloatingInputBuffer = v }
        if let v = r.readBool() { app.keyboardFollowCursor = v }
        if let v = r.readString() { app.highlightColor = v }
        if let v = r.readString() { app.backgroundColor = v }
        if let v = r.readString() { app.textColor = v }
        if let v = r.readI32() { app.lastSymbolTablePage = max(0, Int(v)) }
        if let v = r.readBool() { app.commitRawAsciiOnShiftToggle = v }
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

    public static func decode(_ raw: KkBytes) -> KeyKeyStepSnapshot {
        var s = KeyKeyStepSnapshot()
        let r = KeyKeyWireReader(raw)
        guard
            let handled = r.readBool(),
            let stateChanged = r.readBool(),
            let beep = r.readBool(),
            let committed = r.readString(),
            let composing = r.readString(),
            let cursorU32 = r.readU32(),
            let hlCount = r.readU32()
        else {
            return s
        }
        s.handled = handled
        s.stateChanged = stateChanged
        s.beep = beep
        s.committedText = committed
        s.composingText = composing
        s.cursorIndexUtf16 = Int(cursorU32)

        s.solidHighlightRanges.reserveCapacity(Int(hlCount))
        for _ in 0..<hlCount {
            guard let st = r.readU32(), let ln = r.readU32() else { return s }
            s.solidHighlightRanges.append(KeyKeyHighlightRange(startUtf16: Int(st), lengthUtf16: Int(ln)))
        }

        guard
            let candVis = r.readBool(),
            let candHoriz = r.readBool(),
            let hlIdx = r.readU32(),
            let curPage = r.readU32(),
            let pageCnt = r.readU32(),
            let perPage = r.readU32(),
            let candCount = r.readU32()
        else {
            return s
        }
        s.candidateVisible = candVis
        s.candidateHorizontal = candHoriz
        s.highlightedCandidateIndex = Int(hlIdx)
        s.currentPage = Int(curPage)
        s.pageCount = Int(pageCnt)
        s.candidatesPerPage = perPage > 0 ? Int(perPage) : 10

        s.candidates.reserveCapacity(Int(candCount))
        for _ in 0..<candCount {
            guard let item = r.readString() else { return s }
            s.candidates.append(item)
        }

        guard let allCount = r.readU32() else { return s }
        s.allCandidates.reserveCapacity(Int(allCount))
        for _ in 0..<allCount {
            guard let item = r.readString() else { return s }
            s.allCandidates.append(item)
        }

        if let selKeysStr = r.readString() {
            s.selectionKeys = Array(selKeysStr)
        }
        if let tip = r.readString() {
            s.toolTipText = tip
        }
        if let rStart = r.readU32(), let rLen = r.readU32() {
            s.readingRangeUtf16 = KeyKeyHighlightRange(startUtf16: Int(rStart), lengthUtf16: Int(rLen))
        }
        if let inCtrl = r.readBool() {
            s.candidateInControl = inCtrl
        }
        if let header = r.readString() {
            s.candidateHeader = header
        }
        if let annCount = r.readU32() {
            s.candidateAnnotations.reserveCapacity(Int(annCount))
            for _ in 0..<annCount {
                guard let ann = r.readString() else { break }
                s.candidateAnnotations.append(ann)
            }
        }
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
        guard let count = r.readU32() else { return [] }
        var out: [KeyKeyInputMethodInfo] = []
        out.reserveCapacity(Int(count))
        for _ in 0..<count {
            guard let id = r.readString(), let name = r.readString(), let sup = r.readBool() else {
                break
            }
            out.append(KeyKeyInputMethodInfo(identifier: id, localizedName: name, suppressed: sup))
        }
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
        guard let catCount = r.readU32() else { return [] }
        var out: [KeyKeySymbolCategory] = []
        out.reserveCapacity(Int(catCount))
        for _ in 0..<catCount {
            guard let name = r.readString(), let isBtn = r.readBool(), let itemCount = r.readU32() else {
                break
            }
            var items: [String] = []
            var labels: [String] = []
            items.reserveCapacity(Int(itemCount))
            labels.reserveCapacity(Int(itemCount))
            for _ in 0..<itemCount {
                guard let item = r.readString(), let label = r.readString() else { break }
                items.append(item)
                labels.append(label)
            }
            out.append(KeyKeySymbolCategory(name: name, isButtonList: isBtn, items: items, labels: labels))
        }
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
        guard let phrase = r.readString(), let reading = r.readString() else { return nil }
        return KeyKeyPhraseRow(phrase: phrase, reading: reading)
    }

    public static func decodeList(_ raw: KkBytes) -> [KeyKeyPhraseRow] {
        let r = KeyKeyWireReader(raw)
        guard let count = r.readU32() else { return [] }
        var out: [KeyKeyPhraseRow] = []
        out.reserveCapacity(Int(count))
        for _ in 0..<count {
            guard let p = r.readString(), let rd = r.readString() else { break }
            out.append(KeyKeyPhraseRow(phrase: p, reading: rd))
        }
        return out
    }
}
