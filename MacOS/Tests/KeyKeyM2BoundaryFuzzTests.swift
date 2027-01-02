import Darwin
import Dispatch
import Foundation
#if canImport(KeyKeyEngineFFI)
import KeyKeyEngineFFI
#endif

// MARK: - Standalone Milestone-2 FFI Locking / Boundary Fuzz / Concurrency Suite
//
// Covers CL-14..CL-17 Swift-side checks (`F-LOCK-01..03`, `F-PROP-02/03/04`,
// `F-PROP-05/06` Swift portion, `F-EXIST-01` Swift boundary coverage).
// Deterministic seeded xorshift64* corpus generation, seed/iteration overrides
// (`KK_SWIFT_FUZZ_SEED`, `KK_SWIFT_FUZZ_ITERATIONS`), bounded iterations, offline,
// temp-dir only. All temp fixtures live under `KeyKeyTestIsolation.runRoot()` and
// are removed on success/failure.

private var gPassed = 0
private var gFailed = 0

private let defaultFuzzSeed: UInt64 = 0x4B4B4D3253574946
private let defaultFuzzIterations = 200
private let maxFuzzIterations = 20_000

private func expect(_ condition: Bool, _ message: String) {
    if condition {
        gPassed += 1
        print("[PASS] \(message)")
    } else {
        gFailed += 1
        print("[FAIL] \(message)")
    }
}

private func note(_ message: String) {
    print("[NOTE] \(message)")
}

// MARK: - Deterministic PRNG (xorshift64*)

private struct XorShift64Star {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
    }

    mutating func next() -> UInt64 {
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        return state &* 2685821657736338717
    }

    mutating func nextInt(_ upperBound: Int) -> Int {
        guard upperBound > 1 else { return 0 }
        return Int(next() % UInt64(upperBound))
    }

    mutating func nextBool() -> Bool {
        return (next() & 1) == 0
    }
}

private struct FuzzConfig {
    let seed: UInt64
    let iterations: Int
}

private func parseU64(_ raw: String) -> UInt64? {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    if trimmed.hasPrefix("0x") || trimmed.hasPrefix("0X") {
        return UInt64(trimmed.dropFirst(2), radix: 16)
    }
    return UInt64(trimmed, radix: 10)
}

private func loadFuzzConfig() -> FuzzConfig? {
    let env = ProcessInfo.processInfo.environment
    var seed = defaultFuzzSeed
    if let raw = env["KK_SWIFT_FUZZ_SEED"], !raw.isEmpty {
        guard let parsed = parseU64(raw) else {
            print("[FAIL] F-PROP-05: invalid KK_SWIFT_FUZZ_SEED='\(raw)' (expected decimal or 0x hex)")
            return nil
        }
        seed = parsed
    }
    var iterations = defaultFuzzIterations
    if let raw = env["KK_SWIFT_FUZZ_ITERATIONS"], !raw.isEmpty {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = Int(trimmed), parsed > 0, parsed <= maxFuzzIterations else {
            print("[FAIL] F-PROP-05: invalid KK_SWIFT_FUZZ_ITERATIONS='\(raw)' (expected 1...\(maxFuzzIterations))")
            return nil
        }
        iterations = parsed
    }
    return FuzzConfig(seed: seed, iterations: iterations)
}

// MARK: - Thread-Safe Result Collection

private final class LockedBox<T> {
    private let lock = NSLock()
    private var storage: [T] = []

    func append(_ value: T) {
        lock.lock()
        storage.append(value)
        lock.unlock()
    }

    func snapshot() -> [T] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

// MARK: - Fixture Helpers

private func makeTestDir(_ prefix: String) -> String {
    let dir = KeyKeyTestIsolation.makeDirectory(prefix: prefix)
    let root = URL(fileURLWithPath: KeyKeyTestIsolation.runRoot()).standardizedFileURL.path
    let std = URL(fileURLWithPath: dir).standardizedFileURL.path
    expect(std.hasPrefix(root + "/"), "F-PROP-06: \(prefix) fixture is inside KEYKEY_TEST_ROOT")
    return dir
}

// MARK: - Wire Encoding Helpers (matches EngineRust/src/ffi.rs encoder)

private func pushU8(_ arr: inout [UInt8], _ v: UInt8) {
    arr.append(v)
}

private func pushBool(_ arr: inout [UInt8], _ v: Bool) {
    arr.append(v ? 1 : 0)
}

private func pushU32(_ arr: inout [UInt8], _ v: UInt32) {
    arr.append(UInt8(v & 0xFF))
    arr.append(UInt8((v >> 8) & 0xFF))
    arr.append(UInt8((v >> 16) & 0xFF))
    arr.append(UInt8((v >> 24) & 0xFF))
}

private func pushI32(_ arr: inout [UInt8], _ v: Int32) {
    pushU32(&arr, UInt32(bitPattern: v))
}

private func pushString(_ arr: inout [UInt8], _ s: String) {
    let bytes = Array(s.utf8)
    pushU32(&arr, UInt32(bytes.count))
    arr.append(contentsOf: bytes)
}

private func validAppearanceBytes(toggleFullWidth: Bool = true) -> [UInt8] {
    var b: [UInt8] = []
    pushBool(&b, true)
    pushString(&b, "Dark")
    pushU32(&b, 18)
    pushBool(&b, true)
    pushBool(&b, false)
    pushBool(&b, false)
    pushString(&b, "Chinese")
    pushString(&b, "Z")
    pushString(&b, "zh-HK")
    pushBool(&b, false)
    pushString(&b, "R")
    pushString(&b, "Q")
    pushBool(&b, false)
    pushBool(&b, true)
    pushBool(&b, true)
    pushI32(&b, 120)
    pushI32(&b, 240)
    pushBool(&b, true)
    pushBool(&b, true)
    pushBool(&b, false)
    pushString(&b, "#FFAA00")
    pushString(&b, "#101010")
    pushString(&b, "#F0F0F0")
    pushI32(&b, 2)
    pushBool(&b, true)
    pushBool(&b, toggleFullWidth)
    return b
}

private func expectedAppearance(toggleFullWidth: Bool = true) -> KeyKeyAppearanceSettings {
    var app = KeyKeyAppearanceSettings()
    app.horizontalCandidatePanel = true
    app.themeMode = "Dark"
    app.candidateFontSize = 18
    app.showNotifyWindow = true
    app.ignoreShiftToggle = false
    app.capsLockAlphanumeric = false
    app.initialInputMode = "Chinese"
    app.chineseConverterToggleKey = "Z"
    app.uiLanguage = "zh-HK"
    app.toggleInputMethodWithCtrlBackslash = false
    app.repeatLastCommitTextKey = "R"
    app.oneKeyTrigger = "Q"
    app.playSoundOnTypingError = false
    app.showFloatingBar = true
    app.floatingBarMiniMode = true
    app.floatingBarPosX = 120
    app.floatingBarPosY = 240
    app.transparentStatusBar = true
    app.useFloatingInputBuffer = true
    app.keyboardFollowCursor = false
    app.highlightColor = "#FFAA00"
    app.backgroundColor = "#101010"
    app.textColor = "#F0F0F0"
    app.lastSymbolTablePage = 2
    app.commitRawAsciiOnShiftToggle = true
    app.toggleFullWidthWithShiftSpace = toggleFullWidth
    return app
}

private func validSnapshotBytes(
    handled: Bool = true,
    committed: String = "香港😀",
    composing: String = "nei",
    candidates: [String] = ["你", "呢"],
    allCandidates: [String] = ["你", "呢", "𨋢"],
    annotations: [String] = ["A", "B"]
) -> [UInt8] {
    var b: [UInt8] = []
    pushBool(&b, handled)
    pushBool(&b, true)
    pushBool(&b, false)
    pushString(&b, committed)
    pushString(&b, composing)
    pushU32(&b, 3)
    pushU32(&b, 1)
    pushU32(&b, 0)
    pushU32(&b, 3)
    pushBool(&b, true)
    pushBool(&b, false)
    pushU32(&b, 1)
    pushU32(&b, 1)
    pushU32(&b, 1)
    pushU32(&b, 10)
    pushU32(&b, UInt32(candidates.count))
    for c in candidates { pushString(&b, c) }
    pushU32(&b, UInt32(allCandidates.count))
    for c in allCandidates { pushString(&b, c) }
    pushString(&b, "12")
    pushString(&b, "提示")
    pushU32(&b, 0)
    pushU32(&b, 3)
    pushBool(&b, true)
    pushString(&b, "nei")
    pushU32(&b, UInt32(annotations.count))
    for a in annotations { pushString(&b, a) }
    return b
}

private func expectedSnapshotPrefix(
    selectionKeys: [Character] = [],
    toolTipText: String = "",
    readingRange: KeyKeyHighlightRange = KeyKeyHighlightRange(startUtf16: 0, lengthUtf16: 0),
    candidateInControl: Bool = true,
    candidateHeader: String = "",
    candidateAnnotations: [String] = []
) -> KeyKeyStepSnapshot {
    var s = KeyKeyStepSnapshot()
    s.handled = true
    s.stateChanged = true
    s.beep = false
    s.committedText = "香港😀"
    s.composingText = "nei"
    s.cursorIndexUtf16 = 3
    s.solidHighlightRanges = [KeyKeyHighlightRange(startUtf16: 0, lengthUtf16: 3)]
    s.candidateVisible = true
    s.candidateHorizontal = false
    s.highlightedCandidateIndex = 1
    s.currentPage = 1
    s.pageCount = 1
    s.candidatesPerPage = 10
    s.candidates = ["你", "呢"]
    s.allCandidates = ["你", "呢", "𨋢"]
    s.selectionKeys = selectionKeys
    s.toolTipText = toolTipText
    s.readingRangeUtf16 = readingRange
    s.candidateInControl = candidateInControl
    s.candidateHeader = candidateHeader
    s.candidateAnnotations = candidateAnnotations
    return s
}

private func validIMListBytes() -> [UInt8] {
    var b: [UInt8] = []
    pushU32(&b, 2)
    pushString(&b, "SmartCantonese")
    pushString(&b, "智慧粵語")
    pushBool(&b, false)
    pushString(&b, "Jyutping")
    pushString(&b, "粵拼")
    pushBool(&b, true)
    return b
}

private func validSymbolCategoriesBytes() -> [UInt8] {
    var b: [UInt8] = []
    pushU32(&b, 1)
    pushString(&b, "符號")
    pushBool(&b, false)
    pushU32(&b, 2)
    pushString(&b, "，")
    pushString(&b, "逗號")
    pushString(&b, "。")
    pushString(&b, "句號")
    return b
}

private func validPhraseRowBytes() -> [UInt8] {
    var b: [UInt8] = []
    pushString(&b, "香江")
    pushString(&b, "hoeng,gong")
    return b
}

private func validPhraseListBytes() -> [UInt8] {
    var b: [UInt8] = []
    pushU32(&b, 2)
    pushString(&b, "香江")
    pushString(&b, "hoeng,gong")
    pushString(&b, "粵語")
    pushString(&b, "jyut,jyu")
    return b
}

// MARK: - Synthetic KkBytes Bridge

private func withSyntheticKkBytes<R>(_ bytes: [UInt8], _ body: (KkBytes) -> R) -> R {
    if bytes.isEmpty {
        return body(KkBytes(ptr: nil, len: 0, cap: 0))
    }
    // Decode helpers wrap the buffer in `KeyKeyWireReader`, which takes ownership
    // and frees it through `kk_bytes_free` (Rust `Vec::from_raw_parts`). Allocate with
    // the system allocator (Rust's global allocator on macOS) and transfer ownership
    // instead of deallocating in Swift, which would double-free against the shared FFI.
    guard let buffer = malloc(bytes.count)?.assumingMemoryBound(to: UInt8.self) else {
        fatalError("withSyntheticKkBytes: malloc failed")
    }
    buffer.initialize(from: bytes, count: bytes.count)
    let raw = KkBytes(ptr: buffer, len: bytes.count, cap: bytes.count)
    return body(raw)
}

private func decodeSnapshot(_ bytes: [UInt8]) -> KeyKeyStepSnapshot {
    return withSyntheticKkBytes(bytes) { KeyKeyStepSnapshot.decode($0) }
}

private func decodeAppearance(_ bytes: [UInt8]) -> KeyKeyAppearanceSettings {
    return withSyntheticKkBytes(bytes) { KeyKeyAppearanceSettings.decode($0) }
}

private func decodeIMList(_ bytes: [UInt8]) -> [KeyKeyInputMethodInfo] {
    return withSyntheticKkBytes(bytes) { KeyKeyInputMethodInfo.decodeList($0) }
}

private func decodeSymbolCategories(_ bytes: [UInt8]) -> [KeyKeySymbolCategory] {
    return withSyntheticKkBytes(bytes) { KeyKeySymbolCategory.decodeList($0) }
}

private func decodePhraseRow(_ bytes: [UInt8]) -> KeyKeyPhraseRow? {
    return withSyntheticKkBytes(bytes) { KeyKeyPhraseRow.decodeSingle($0) }
}

private func decodePhraseList(_ bytes: [UInt8]) -> [KeyKeyPhraseRow] {
    return withSyntheticKkBytes(bytes) { KeyKeyPhraseRow.decodeList($0) }
}

private func resultSummary<T>(_ result: Result<T, KeyKeyCinError>) -> String {
    switch result {
    case .success(let value):
        return "success:\(String(describing: value))"
    case .failure(let err):
        return "failure:\(err.message)"
    }
}

private func isFailure<T>(_ result: Result<T, KeyKeyCinError>) -> Bool {
    if case .failure = result { return true }
    return false
}

// MARK: - Fuzz Corpus and Mutation Strategy

private struct FuzzCorpus {
    let textBases: [(String, [UInt8])]
    let wireBases: [(String, [UInt8])]
    let allBases: [(String, [UInt8])]
}

private func buildCorpus() -> FuzzCorpus {
    let longString = [UInt8](repeating: UInt8(ascii: "a"), count: 64 * 1024)
    let text: [(String, [UInt8])] = [
        ("empty", []),
        ("ascii", Array("abc XYZ 123 \t\r\n".utf8)),
        ("cjk", Array("香港粵語輸入法".utf8)),
        ("hkscs_plane2", Array("𨋢𠝹嘅".utf8)),
        ("emoji_surrogate", Array("😀👩‍👩‍👧‍👦".utf8)),
        ("combining_marks", Array("e\u{0301}a\u{0308}".utf8)),
        ("embedded_nul", Array("abc\0def".utf8)),
        ("invalid_utf8_ff", [0xFF, 0xFE, 0xFF]),
        ("overlong_utf8", [0xC0, 0xAF, 0xE0, 0x80, 0xAF]),
        ("truncated_utf8", [0xE4, 0xB8]),
        ("long_string_64k", longString),
        ("path_spaces_cjk_emoji_dotdot", Array("../path with spaces/香港/😀/.../file.txt".utf8)),
        ("utf16le_bom_truncated", [0xFF, 0xFE, 0x41]),
        ("utf8_bom_invalid", [0xEF, 0xBB, 0xBF, 0xC0, 0xAF]),
        ("custom_phrase_valid", Array("香\t香江,香港\n".utf8)),
        ("custom_phrase_hkscs", Array("𨋢\t的士,升降機\n".utf8)),
        ("custom_english_valid", Array("hello\t你好,哈囉\n".utf8)),
        ("custom_control", Array("a\tb\u{0001}\n".utf8)),
        ("custom_long_tail", Array(("a\t" + String(repeating: "b", count: 17) + "\n").utf8))
    ]
    let validSnapshot = validSnapshotBytes()
    let wire: [(String, [UInt8])] = [
        ("wire_empty", []),
        ("wire_appearance", validAppearanceBytes()),
        ("wire_snapshot", validSnapshot),
        ("wire_snapshot_prefix_mid", Array(validSnapshot.prefix(validSnapshot.count / 2))),
        ("wire_im_list", validIMListBytes()),
        ("wire_symbol_categories", validSymbolCategoriesBytes()),
        ("wire_phrase_row", validPhraseRowBytes()),
        ("wire_phrase_list", validPhraseListBytes())
    ]
    return FuzzCorpus(textBases: text, wireBases: wire, allBases: text + wire)
}

private let boundaryU32Values: [UInt32] = [
    0, 1, 0x7F, 0x80, 0xFF, 0xFFFF, 0x7FFFFFFF, 0x80000000, 0xFFFFFFFF
]

private func generateMutatedCase(
    rng: inout XorShift64Star,
    corpus: FuzzCorpus,
    iteration: Int
) -> (name: String, bytes: [UInt8]) {
    let baseIndex = rng.nextInt(corpus.allBases.count)
    let (baseName, baseBytes) = corpus.allBases[baseIndex]
    var out = baseBytes
    let opIndex = rng.nextInt(8)
    var opName = "noop"
    switch opIndex {
    case 0:
        opName = "bitflip"
        if !out.isEmpty {
            let idx = rng.nextInt(out.count)
            let bit = UInt8(1 << rng.nextInt(8))
            out[idx] ^= bit
        }
    case 1:
        opName = "splice"
        let (_, other) = corpus.allBases[rng.nextInt(corpus.allBases.count)]
        let cut = out.isEmpty ? 0 : rng.nextInt(out.count + 1)
        let otherCut = other.isEmpty ? 0 : rng.nextInt(other.count)
        var combined = Array(out.prefix(cut))
        combined.append(contentsOf: other.dropFirst(otherCut))
        out = combined
    case 2:
        opName = "length_field_corruption"
        let value = boundaryU32Values[rng.nextInt(boundaryU32Values.count)]
        if out.count >= 4 {
            let offset = rng.nextInt(out.count - 3)
            var bytes = [UInt8]()
            pushU32(&bytes, value)
            for i in 0..<4 { out[offset + i] = bytes[i] }
        } else {
            pushU32(&out, value)
        }
    case 3:
        opName = "truncate"
        if !out.isEmpty {
            let keep = rng.nextInt(out.count)
            out = Array(out.prefix(keep))
        }
    case 4:
        opName = "duplicate_slice"
        if !out.isEmpty {
            let start = rng.nextInt(out.count)
            let len = rng.nextInt(out.count - start + 1)
            let slice = Array(out[start..<start + len])
            let insertAt = rng.nextInt(out.count + 1)
            out.insert(contentsOf: slice, at: insertAt)
        }
    case 5:
        opName = "trailing_garbage"
        let extraCount = 1 + rng.nextInt(16)
        for _ in 0..<extraCount {
            out.append(UInt8(truncatingIfNeeded: rng.next()))
        }
    case 6:
        opName = "invalid_utf8_insert"
        let invalid: [[UInt8]] = [[0xFF], [0xC0, 0xAF], [0xE0, 0x80, 0xAF], [0x00]]
        let seq = invalid[rng.nextInt(invalid.count)]
        let idx = out.isEmpty ? 0 : rng.nextInt(out.count + 1)
        out.insert(contentsOf: seq, at: idx)
    default:
        opName = "boundary_overwrite"
        let value = boundaryU32Values[rng.nextInt(boundaryU32Values.count)]
        if out.count >= 4 {
            let offset = rng.nextInt(out.count - 3)
            var bytes = [UInt8]()
            pushU32(&bytes, value)
            for i in 0..<4 { out[offset + i] = bytes[i] }
        } else {
            pushU32(&out, value)
        }
    }
    return ("\(baseName)/\(opName)/\(iteration)", out)
}

private func fuzzDigestForCase(_ bytes: [UInt8]) -> UInt64 {
    var hash: UInt64 = 0xCBF29CE484222325
    func mix(_ value: UInt64) {
        hash ^= value
        hash = hash &* 0x100000001B3
    }
    func mixString(_ s: String) {
        for b in s.utf8 { mix(UInt64(b)) }
        mix(0x1F)
    }
    for b in bytes { mix(UInt64(b)) }
    let snap = decodeSnapshot(bytes)
    mix(snap == KeyKeyStepSnapshot() ? 0 : 1)
    mixString(snap.committedText)
    mixString(snap.composingText)
    mix(UInt64(snap.candidates.count))
    let app = decodeAppearance(bytes)
    mixString(app.themeMode)
    mixString(app.uiLanguage)
    mix(UInt64(app.lastSymbolTablePage))
    mix(UInt64(decodeIMList(bytes).count))
    mix(UInt64(decodeSymbolCategories(bytes).count))
    mix(UInt64(decodePhraseList(bytes).count))
    mix(decodePhraseRow(bytes) == nil ? 0 : 1)
    mixString(resultSummary(KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(Data(bytes))))
    mixString(resultSummary(KeyKeyPlistStore.parseCustomEnglishTranslationBytes(Data(bytes))))
    return hash
}

// MARK: - F-PROP-02: Wire Valid Round-Trip

private func runWireValidRoundTrip() {
    let expectedApp = expectedAppearance()
    let decodedApp = decodeAppearance(validAppearanceBytes())
    expect(decodedApp == expectedApp,
           "F-PROP-02: valid appearance payload decodes exactly (theme=\(decodedApp.themeMode))")

    let snapshot = decodeSnapshot(validSnapshotBytes())
    let expectedSnapshot = {
        var s = KeyKeyStepSnapshot()
        s.handled = true
        s.stateChanged = true
        s.beep = false
        s.committedText = "香港😀"
        s.composingText = "nei"
        s.cursorIndexUtf16 = 3
        s.solidHighlightRanges = [KeyKeyHighlightRange(startUtf16: 0, lengthUtf16: 3)]
        s.candidateVisible = true
        s.candidateHorizontal = false
        s.highlightedCandidateIndex = 1
        s.currentPage = 1
        s.pageCount = 1
        s.candidatesPerPage = 10
        s.candidates = ["你", "呢"]
        s.allCandidates = ["你", "呢", "𨋢"]
        s.selectionKeys = ["1", "2"]
        s.toolTipText = "提示"
        s.readingRangeUtf16 = KeyKeyHighlightRange(startUtf16: 0, lengthUtf16: 3)
        s.candidateInControl = true
        s.candidateHeader = "nei"
        s.candidateAnnotations = ["A", "B"]
        return s
    }()
    expect(snapshot == expectedSnapshot, "F-PROP-02: valid snapshot payload decodes exactly")
    expect(snapshot.hasEngineOrUIEffects, "F-PROP-02: valid handled snapshot reports UI effects")

    let ims = decodeIMList(validIMListBytes())
    expect(ims.count == 2 && ims[0].identifier == "SmartCantonese" && ims[1].suppressed,
           "F-PROP-02: valid IM list decodes exactly")

    let cats = decodeSymbolCategories(validSymbolCategoriesBytes())
    expect(cats.count == 1 && cats[0].name == "符號" && cats[0].items == ["，", "。"]
           && cats[0].labels == ["逗號", "句號"],
           "F-PROP-02: valid symbol-category payload decodes exactly")

    let row = decodePhraseRow(validPhraseRowBytes())
    expect(row == KeyKeyPhraseRow(phrase: "香江", reading: "hoeng,gong"),
           "F-PROP-02: valid single phrase row decodes exactly")

    let rows = decodePhraseList(validPhraseListBytes())
    expect(rows == [
        KeyKeyPhraseRow(phrase: "香江", reading: "hoeng,gong"),
        KeyKeyPhraseRow(phrase: "粵語", reading: "jyut,jyu")
    ], "F-PROP-02: valid phrase list decodes exactly")

    // Empty buffers decode to documented empty/default values (never crash).
    expect(KeyKeyStepSnapshot.decode(KkBytes(ptr: nil, len: 0, cap: 0)) == KeyKeyStepSnapshot(),
           "F-PROP-02: empty snapshot buffer returns default no-effects snapshot")
    expect(KeyKeyAppearanceSettings.decode(KkBytes(ptr: nil, len: 0, cap: 0)) == KeyKeyAppearanceSettings(),
           "F-PROP-02: empty appearance buffer returns default settings")
    expect(KeyKeyInputMethodInfo.decodeList(KkBytes(ptr: nil, len: 0, cap: 0)).isEmpty
           && KeyKeySymbolCategory.decodeList(KkBytes(ptr: nil, len: 0, cap: 0)).isEmpty
           && KeyKeyPhraseRow.decodeList(KkBytes(ptr: nil, len: 0, cap: 0)).isEmpty
           && KeyKeyPhraseRow.decodeSingle(KkBytes(ptr: nil, len: 0, cap: 0)) == nil,
           "F-PROP-02: empty list/row buffers return empty/nil")
}

// MARK: - F-PROP-02/04: Malformed Wire Payload Matrix

private func runWireMalformedMatrix() {
    let validSnapshot = validSnapshotBytes()
    let fullSnapshotLen = validSnapshot.count

    // Record EOF offsets that end at valid optional-field boundaries; every other truncated
    // prefix must reject to the default snapshot, and valid boundaries must decode to the exact
    // snapshot carrying all fields present at that boundary.
    let selectionKeysLen = 4 + "12".utf8.count
    let toolTipLen = 4 + "提示".utf8.count
    let readingRangeLen = 4 + 4
    let candidateInControlLen = 1
    let candidateHeaderLen = 4 + "nei".utf8.count
    let annotationsLen = 4 + (4 + "A".utf8.count) + (4 + "B".utf8.count)
    let optionalTotal = selectionKeysLen + toolTipLen + readingRangeLen
        + candidateInControlLen + candidateHeaderLen + annotationsLen
    let mandatoryLen = fullSnapshotLen - optionalTotal
    var validBoundaries: [Int: KeyKeyStepSnapshot] = [:]
    validBoundaries[mandatoryLen] = expectedSnapshotPrefix()
    let afterSelection = mandatoryLen + selectionKeysLen
    validBoundaries[afterSelection] = expectedSnapshotPrefix(selectionKeys: ["1", "2"])
    let afterToolTip = afterSelection + toolTipLen
    validBoundaries[afterToolTip] = expectedSnapshotPrefix(
        selectionKeys: ["1", "2"],
        toolTipText: "提示"
    )
    let afterReadingRange = afterToolTip + readingRangeLen
    validBoundaries[afterReadingRange] = expectedSnapshotPrefix(
        selectionKeys: ["1", "2"],
        toolTipText: "提示",
        readingRange: KeyKeyHighlightRange(startUtf16: 0, lengthUtf16: 3)
    )
    let afterCandidateInControl = afterReadingRange + candidateInControlLen
    validBoundaries[afterCandidateInControl] = expectedSnapshotPrefix(
        selectionKeys: ["1", "2"],
        toolTipText: "提示",
        readingRange: KeyKeyHighlightRange(startUtf16: 0, lengthUtf16: 3),
        candidateInControl: true
    )
    let afterHeader = afterCandidateInControl + candidateHeaderLen
    validBoundaries[afterHeader] = expectedSnapshotPrefix(
        selectionKeys: ["1", "2"],
        toolTipText: "提示",
        readingRange: KeyKeyHighlightRange(startUtf16: 0, lengthUtf16: 3),
        candidateInControl: true,
        candidateHeader: "nei"
    )
    validBoundaries[fullSnapshotLen] = expectedSnapshotPrefix(
        selectionKeys: ["1", "2"],
        toolTipText: "提示",
        readingRange: KeyKeyHighlightRange(startUtf16: 0, lengthUtf16: 3),
        candidateInControl: true,
        candidateHeader: "nei",
        candidateAnnotations: ["A", "B"]
    )

    var truncationFailures = 0
    for keep in 0..<fullSnapshotLen {
        let decoded = decodeSnapshot(Array(validSnapshot.prefix(keep)))
        if let expected = validBoundaries[keep] {
            if decoded != expected {
                truncationFailures += 1
                print("[NOTE] F-PROP-02 valid optional boundary keep=\(keep) decoded mismatch")
            }
        } else if decoded != KeyKeyStepSnapshot() {
            truncationFailures += 1
            print("[NOTE] F-PROP-02 truncated snapshot prefix keep=\(keep) did not reject to default")
        }
    }
    expect(truncationFailures == 0,
           "F-PROP-02: snapshot truncations reject to default except exact optional-field boundaries (failures=\(truncationFailures))")

    // Huge counts/lengths must be rejected before allocation, with no UI effects.
    var hugeCountPayload: [UInt8] = []
    pushBool(&hugeCountPayload, true)
    pushBool(&hugeCountPayload, false)
    pushBool(&hugeCountPayload, true)
    pushString(&hugeCountPayload, "bogus")
    pushString(&hugeCountPayload, "bogus")
    pushU32(&hugeCountPayload, 0)
    pushU32(&hugeCountPayload, 0xFFFFFFFF)
    let hugeCountSnap = decodeSnapshot(hugeCountPayload)
    expect(hugeCountSnap == KeyKeyStepSnapshot() && !hugeCountSnap.hasEngineOrUIEffects,
           "F-PROP-04: huge highlight-range count rejects to default without effects")

    var hugeCandPayload: [UInt8] = []
    pushBool(&hugeCandPayload, true)
    pushBool(&hugeCandPayload, true)
    pushBool(&hugeCandPayload, true)
    pushString(&hugeCandPayload, "bogus")
    pushString(&hugeCandPayload, "bogus")
    pushU32(&hugeCandPayload, 0)
    pushU32(&hugeCandPayload, 0)
    pushBool(&hugeCandPayload, true)
    pushBool(&hugeCandPayload, true)
    pushU32(&hugeCandPayload, 0)
    pushU32(&hugeCandPayload, 0)
    pushU32(&hugeCandPayload, 1)
    pushU32(&hugeCandPayload, 10)
    pushU32(&hugeCandPayload, 0xFFFFFFFF)
    let hugeCandSnap = decodeSnapshot(hugeCandPayload)
    expect(hugeCandSnap == KeyKeyStepSnapshot() && !hugeCandSnap.hasEngineOrUIEffects,
           "F-PROP-04: huge candidate count rejects to default without effects")

    var hugeAllCandPayload = hugeCandPayload
    // Replace candidate count with 0 and allCount with 0xFFFFFFFF.
    hugeAllCandPayload.removeLast(4)
    pushU32(&hugeAllCandPayload, 0)
    pushU32(&hugeAllCandPayload, 0xFFFFFFFF)
    let hugeAllSnap = decodeSnapshot(hugeAllCandPayload)
    expect(hugeAllSnap == KeyKeyStepSnapshot() && !hugeAllSnap.hasEngineOrUIEffects,
           "F-PROP-04: huge all-candidate count rejects to default without effects")

    // Count declared larger than remaining bytes (no large allocation).
    var shortCandPayload = Array(hugeCandPayload.dropLast(4))
    pushU32(&shortCandPayload, 100)
    shortCandPayload.append(contentsOf: [0, 0, 0, 0])
    let shortCandSnap = decodeSnapshot(shortCandPayload)
    expect(shortCandSnap == KeyKeyStepSnapshot() && !shortCandSnap.hasEngineOrUIEffects,
           "F-PROP-04: candidate count larger than remaining bytes rejects to default")

    // Invalid UTF-8 inside a complete valid snapshot must reject the whole snapshot; the
    // uncorrupted control must decode successfully through the same decoder.
    let utf8ControlSnapshotBytes = validSnapshotBytes(committed: "AB")
    let utf8ControlSnap = decodeSnapshot(utf8ControlSnapshotBytes)
    expect(utf8ControlSnap.committedText == "AB" && utf8ControlSnap.handled
           && utf8ControlSnap != KeyKeyStepSnapshot(),
           "F-PROP-02: complete snapshot control decodes before UTF-8 corruption")
    var invalidUTF8SnapshotBytes = utf8ControlSnapshotBytes
    // Layout: 3 bools + committed string u32 length + 2-byte "AB" payload.
    invalidUTF8SnapshotBytes[7] = 0xFF
    invalidUTF8SnapshotBytes[8] = 0xFE
    let invalidUTF8Snap = decodeSnapshot(invalidUTF8SnapshotBytes)
    expect(invalidUTF8Snap == KeyKeyStepSnapshot() && !invalidUTF8Snap.hasEngineOrUIEffects,
           "F-PROP-02: invalid UTF-8 in complete snapshot committed text rejects snapshot to default")

    // Trailing garbage after a complete snapshot must reject (never commit partial/bogus state).
    var trailingSnapshot = validSnapshot
    trailingSnapshot.append(contentsOf: [0xDE, 0xAD, 0xBE, 0xEF])
    let trailingSnap = decodeSnapshot(trailingSnapshot)
    expect(trailingSnap == KeyKeyStepSnapshot() && !trailingSnap.hasEngineOrUIEffects,
           "F-PROP-02: trailing garbage after snapshot rejects to default no-effects snapshot")

    // Huge string length with tiny remaining payload rejects safely.
    var hugeStringLen: [UInt8] = []
    pushBool(&hugeStringLen, true)
    pushBool(&hugeStringLen, true)
    pushBool(&hugeStringLen, true)
    pushU32(&hugeStringLen, 0xFFFFFFFF)
    hugeStringLen.append(contentsOf: [0x41, 0x42])
    let hugeStringSnap = decodeSnapshot(hugeStringLen)
    expect(hugeStringSnap == KeyKeyStepSnapshot() && !hugeStringSnap.hasEngineOrUIEffects,
           "F-PROP-04: huge string length rejects snapshot to default")

    // Appearance: mandatory truncation, huge string length, invalid UTF-8, and trailing garbage.
    let validAppearance = validAppearanceBytes()
    var appearanceEarlyFailures = 0
    for keep in 0..<min(20, validAppearance.count) {
        if decodeAppearance(Array(validAppearance.prefix(keep))) != KeyKeyAppearanceSettings() {
            appearanceEarlyFailures += 1
        }
    }
    expect(appearanceEarlyFailures == 0,
           "F-PROP-02: appearance payload truncated in mandatory fields rejects to default")

    var trailingAppearance = validAppearance
    trailingAppearance.append(contentsOf: [0xAA, 0xBB])
    expect(decodeAppearance(trailingAppearance) == KeyKeyAppearanceSettings(),
           "F-PROP-02: trailing garbage after appearance rejects to default settings")

    let appearanceControl = decodeAppearance(validAppearance)
    expect(appearanceControl == expectedAppearance(),
           "F-PROP-02: complete appearance control decodes before UTF-8 corruption")
    var invalidUTF8Appearance = validAppearance
    // Layout: horizontalCandidatePanel bool + themeMode u32 length + 4-byte "Dark" payload.
    invalidUTF8Appearance[5] = 0xFF
    invalidUTF8Appearance[6] = 0xFE
    invalidUTF8Appearance[7] = 0xFF
    invalidUTF8Appearance[8] = 0xFE
    expect(decodeAppearance(invalidUTF8Appearance) == KeyKeyAppearanceSettings(),
           "F-PROP-02: invalid UTF-8 in complete appearance theme rejects to default settings")

    var hugeStringAppearance: [UInt8] = []
    pushBool(&hugeStringAppearance, false)
    pushU32(&hugeStringAppearance, 0xFFFFFFFF)
    expect(decodeAppearance(hugeStringAppearance) == KeyKeyAppearanceSettings(),
           "F-PROP-04: huge appearance string length rejects to default settings")

    // List decoders: every prefix except the full payload fails closed to empty/nil.
    for (label, validBytes) in [
        ("IM list", validIMListBytes()),
        ("symbol categories", validSymbolCategoriesBytes()),
        ("phrase list", validPhraseListBytes())
    ] {
        var prefixFailures = 0
        let decodeList: ([UInt8]) -> Int = { bytes in
            if label == "IM list" { return decodeIMList(bytes).count }
            if label == "symbol categories" { return decodeSymbolCategories(bytes).count }
            return decodePhraseList(bytes).count
        }
        for keep in 0..<(validBytes.count - 1) {
            if decodeList(Array(validBytes.prefix(keep))) != 0 {
                prefixFailures += 1
            }
        }
        expect(prefixFailures == 0, "F-PROP-02: truncated \(label) prefixes return empty")
        var trailing = validBytes
        trailing.append(0xCC)
        expect(decodeList(trailing) == 0, "F-PROP-02: trailing garbage in \(label) returns empty")
    }

    var singleRowFailures = 0
    let validRow = validPhraseRowBytes()
    for keep in 0..<(validRow.count - 1) {
        if decodePhraseRow(Array(validRow.prefix(keep))) != nil {
            singleRowFailures += 1
        }
    }
    expect(singleRowFailures == 0, "F-PROP-02: truncated phrase row prefixes return nil")
    var trailingRow = validRow
    trailingRow.append(0xEE)
    expect(decodePhraseRow(trailingRow) == nil, "F-PROP-02: trailing garbage in phrase row returns nil")

    // Huge list counts reject before allocation.
    var hugeIMCount: [UInt8] = []
    pushU32(&hugeIMCount, 0xFFFFFFFF)
    expect(decodeIMList(hugeIMCount).isEmpty, "F-PROP-04: huge IM list count rejects to empty")
    var hugeCatCount: [UInt8] = []
    pushU32(&hugeCatCount, 0xFFFFFFFF)
    expect(decodeSymbolCategories(hugeCatCount).isEmpty, "F-PROP-04: huge symbol-category count rejects to empty")
    var hugePhraseCount: [UInt8] = []
    pushU32(&hugePhraseCount, 0xFFFFFFFF)
    expect(decodePhraseList(hugePhraseCount).isEmpty, "F-PROP-04: huge phrase list count rejects to empty")

    // A valid producer phrase DB above the old 262,144-row cap must not appear empty.
    let largePhraseRowCount = 262_145
    var largePhrasePayload: [UInt8] = []
    largePhrasePayload.reserveCapacity(4 + largePhraseRowCount * 8)
    pushU32(&largePhrasePayload, UInt32(largePhraseRowCount))
    for _ in 0..<largePhraseRowCount {
        pushString(&largePhrasePayload, "")
        pushString(&largePhrasePayload, "")
    }
    let largePhraseRows = decodePhraseList(largePhrasePayload)
    expect(largePhraseRows.count == largePhraseRowCount,
           "F-PROP-02: valid large phrase DB with 262,145 rows decodes instead of returning empty")

    // A single unusually long phrase (>4 MiB) must not hide the whole phrase list.
    let oversizedPhrase = String(repeating: "a", count: 4 * 1024 * 1024 + 16)
    var oversizedPhraseList: [UInt8] = []
    pushU32(&oversizedPhraseList, 1)
    pushString(&oversizedPhraseList, oversizedPhrase)
    pushString(&oversizedPhraseList, "reading")
    let oversizedRows = decodePhraseList(oversizedPhraseList)
    expect(oversizedRows.count == 1
           && oversizedRows.first?.phrase.utf8.count == oversizedPhrase.utf8.count
           && oversizedRows.first?.reading == "reading",
           "F-PROP-02: oversized phrase row decodes instead of hiding the whole phrase list")
    var oversizedPhraseSingle: [UInt8] = []
    pushString(&oversizedPhraseSingle, oversizedPhrase)
    pushString(&oversizedPhraseSingle, "reading")
    expect(decodePhraseRow(oversizedPhraseSingle)?.reading == "reading",
           "F-PROP-02: oversized single phrase row decodes")
    var oversizedTrailing = oversizedPhraseList
    oversizedTrailing.append(0xCC)
    expect(decodePhraseList(oversizedTrailing).isEmpty,
           "F-PROP-02: trailing garbage after oversized phrase list still rejects")

    // A valid custom symbol category above the old 65,536-item cap must remain accessible.
    let largeSymbolItemCount = 65_537
    var largeSymbolPayload: [UInt8] = []
    pushU32(&largeSymbolPayload, 1)
    pushString(&largeSymbolPayload, "CustomSymbols")
    pushBool(&largeSymbolPayload, false)
    pushU32(&largeSymbolPayload, UInt32(largeSymbolItemCount))
    for _ in 0..<largeSymbolItemCount {
        pushString(&largeSymbolPayload, "")
        pushString(&largeSymbolPayload, "")
    }
    let largeSymbolCategories = decodeSymbolCategories(largeSymbolPayload)
    expect(largeSymbolCategories.count == 1
           && largeSymbolCategories.first?.name == "CustomSymbols"
           && largeSymbolCategories.first?.items.count == largeSymbolItemCount
           && largeSymbolCategories.first?.labels.count == largeSymbolItemCount,
           "F-PROP-02: symbol category with 65,537 items decodes instead of hiding all categories")
}

// MARK: - F-PROP-02: App-Side Parser Tests

private func runParserValidAndMalformed() {
    // CIN / traditional text decoder.
    expect(isFailure(KeyKeyCinHelper.decodeTraditionalTextBytes(Data())),
           "F-PROP-02: CIN decoder rejects empty input")
    expect(isFailure(KeyKeyCinHelper.decodeTraditionalTextBytes(Data([0x61, 0x00, 0x62]))),
           "F-PROP-02: CIN decoder rejects raw NUL bytes")
    expect(isFailure(KeyKeyCinHelper.decodeTraditionalTextBytes(Data([0xFF, 0xFE, 0x41]))),
           "F-PROP-02: CIN decoder rejects truncated UTF-16LE BOM payload")
    expect(isFailure(KeyKeyCinHelper.decodeTraditionalTextBytes(Data([0xFE, 0xFF, 0x00]))),
           "F-PROP-02: CIN decoder rejects truncated UTF-16BE BOM payload")
    expect(isFailure(KeyKeyCinHelper.decodeTraditionalTextBytes(Data([0xEF, 0xBB, 0xBF, 0xC0, 0xAF]))),
           "F-PROP-02: CIN decoder rejects invalid UTF-8 after BOM")
    expect(isFailure(KeyKeyCinHelper.decodeTraditionalTextBytes(Data([0xFF, 0xFE, 0x00, 0x00]))),
           "F-PROP-02: CIN decoder rejects UTF-16LE NUL code unit")
    if case .success(let s) = KeyKeyCinHelper.decodeTraditionalTextBytes(Data("香港".utf8)) {
        expect(s == "香港", "F-PROP-02: CIN decoder accepts valid UTF-8")
    } else {
        expect(false, "F-PROP-02: CIN decoder accepts valid UTF-8")
    }
    if case .success(let s) = KeyKeyCinHelper.decodeTraditionalTextBytes(Data([0xFF, 0xFE, 0x2D, 0x4E])) {
        expect(s == "中", "F-PROP-02: CIN decoder accepts valid UTF-16LE with BOM")
    } else {
        expect(false, "F-PROP-02: CIN decoder accepts valid UTF-16LE with BOM")
    }

    // Custom associated phrases parser.
    if case .success(let parsed) = KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(Data("香\t香江,香港\n".utf8)) {
        expect(parsed.normalizedUtf8 == "香\t香江,香港\n" && parsed.headCount == 1 && parsed.tailCount == 2,
               "F-PROP-02: custom associated phrases parses valid UTF-8 input")
    } else {
        expect(false, "F-PROP-02: custom associated phrases parses valid UTF-8 input")
    }
    if case .success(let parsed) = KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(Data("𨋢\t的士,升降機\n".utf8)) {
        expect(parsed.headCount == 1 && parsed.tailCount == 2 && parsed.normalizedUtf8.contains("𨋢"),
               "F-PROP-02: custom associated phrases preserves HKSCS Plane-2 scalars")
    } else {
        expect(false, "F-PROP-02: custom associated phrases preserves HKSCS Plane-2 scalars")
    }
    expect(isFailure(KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(Data())),
           "F-PROP-02: custom associated phrases rejects empty file")
    expect(isFailure(KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(Data("# only comments\n".utf8))),
           "F-PROP-02: custom associated phrases rejects comment-only file")
    expect(isFailure(KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(Data("a\t\n".utf8))),
           "F-PROP-02: custom associated phrases rejects delimiter without tails")
    expect(isFailure(KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(Data("a\tb\u{0001}\n".utf8))),
           "F-PROP-02: custom associated phrases rejects control characters")
    expect(isFailure(KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(
        Data(("a\t" + String(repeating: "b", count: 17) + "\n").utf8)
    )), "F-PROP-02: custom associated phrases rejects overly long tail")
    expect(isFailure(KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(Data([0x61, 0x00, 0x62]))),
           "F-PROP-02: custom associated phrases rejects embedded NUL")
    let oversizedAssoc = Data(repeating: UInt8(ascii: "a"), count: KeyKeyPlistStore.customAssociatedPhrasesMaxBytes + 1)
    expect(isFailure(KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(oversizedAssoc)),
           "F-PROP-02: custom associated phrases rejects >4 MiB input before parsing")

    // Custom English translation parser.
    if case .success(let parsed) = KeyKeyPlistStore.parseCustomEnglishTranslationBytes(Data("hello\t你好,哈囉\n".utf8)) {
        expect(parsed.normalizedUtf8 == "hello\t你好,哈囉\n" && parsed.wordCount == 1 && parsed.candidateCount == 2,
               "F-PROP-02: custom English translation parses valid UTF-8 input")
    } else {
        expect(false, "F-PROP-02: custom English translation parses valid UTF-8 input")
    }
    expect(isFailure(KeyKeyPlistStore.parseCustomEnglishTranslationBytes(Data())),
           "F-PROP-02: custom English translation rejects empty file")
    expect(isFailure(KeyKeyPlistStore.parseCustomEnglishTranslationBytes(Data("hello".utf8))),
           "F-PROP-02: custom English translation rejects line without delimiter")
    expect(isFailure(KeyKeyPlistStore.parseCustomEnglishTranslationBytes(Data("hello\t\n".utf8))),
           "F-PROP-02: custom English translation rejects key without translations")
    expect(isFailure(KeyKeyPlistStore.parseCustomEnglishTranslationBytes(Data("123\t你好\n".utf8))),
           "F-PROP-02: custom English translation rejects non-letter key")
    expect(isFailure(KeyKeyPlistStore.parseCustomEnglishTranslationBytes(Data("hello\tfoo,=bad\n".utf8))),
           "F-PROP-02: custom English translation rejects candidate starting with '='")
    expect(isFailure(KeyKeyPlistStore.parseCustomEnglishTranslationBytes(
        Data(("a\t" + String(repeating: "b", count: 25) + "\n").utf8)
    )), "F-PROP-02: custom English translation rejects overly long candidate")
    expect(isFailure(KeyKeyPlistStore.parseCustomEnglishTranslationBytes(Data([0x61, 0x00, 0x62]))),
           "F-PROP-02: custom English translation rejects embedded NUL")
    let oversizedEnglish = Data(repeating: UInt8(ascii: "a"), count: KeyKeyPlistStore.customEnglishTranslationMaxBytes + 1)
    expect(isFailure(KeyKeyPlistStore.parseCustomEnglishTranslationBytes(oversizedEnglish)),
           "F-PROP-02: custom English translation rejects >4 MiB input before parsing")

    // Disk-state loader never commits malformed on-disk content.
    KeyKeyTestIsolation.withTestTempDirectory(prefix: "F-PROP-02-custom-state") { userDir in
        let assocPath = KeyKeyPlistStore.pathForCustomAssociatedPhrases(userDir: userDir)
        let englishPath = KeyKeyPlistStore.pathForCustomEnglishTranslation(userDir: userDir)
        try? Data("a\t\n".utf8).write(to: URL(fileURLWithPath: assocPath))
        try? Data("123\tbad\n".utf8).write(to: URL(fileURLWithPath: englishPath))
        let assocState = KeyKeyPlistStore.loadCustomAssociatedPhrasesState(userDir: userDir)
        let englishState = KeyKeyPlistStore.loadCustomEnglishTranslationState(userDir: userDir)
        expect(assocState.fileExistsOnDisk && assocState.normalizedUtf8.isEmpty
               && assocState.headCount == 0 && assocState.tailCount == 0,
               "F-PROP-02: malformed custom associated phrases file loads as empty state")
        expect(englishState.fileExistsOnDisk && englishState.normalizedUtf8.isEmpty
               && englishState.wordCount == 0 && englishState.candidateCount == 0,
               "F-PROP-02: malformed custom English file loads as empty state")
    }
}

// MARK: - F-PROP-02/05/06: Seeded Mutation Fuzz + Reproducibility

private func runFuzzCorpus(config: FuzzConfig) -> (passed: Bool, digest: UInt64) {
    let corpus = buildCorpus()
    var rng = XorShift64Star(seed: config.seed)
    var digest: UInt64 = 0xCBF29CE484222325
    var failures = 0

    func fail(_ iteration: Int, _ caseName: String, _ detail: String) {
        failures += 1
        print("[FAIL] F-PROP-05 seed=0x\(String(config.seed, radix: 16)) iter=\(iteration) case=\(caseName): \(detail)")
    }

    for i in 0..<config.iterations {
        let generated = generateMutatedCase(rng: &rng, corpus: corpus, iteration: i)
        let bytes = generated.bytes
        let name = generated.name
        let data = Data(bytes)

        // Decoders must be deterministic for identical bytes and never crash.
        let snapA = decodeSnapshot(bytes)
        let snapB = decodeSnapshot(bytes)
        if snapA != snapB {
            fail(i, name, "snapshot decode is not deterministic")
        }
        if snapA.candidates.count > bytes.count / 4 + 1
            || snapA.allCandidates.count > bytes.count / 4 + 1
            || snapA.candidateAnnotations.count > bytes.count / 4 + 1
            || snapA.solidHighlightRanges.count > bytes.count / 8 + 1
            || snapA.committedText.utf8.count > KeyKeyPlistStore.customAssociatedPhrasesMaxBytes {
            fail(i, name, "snapshot decode returned out-of-bounds field counts")
        }
        let appA = decodeAppearance(bytes)
        let appB = decodeAppearance(bytes)
        if appA != appB {
            fail(i, name, "appearance decode is not deterministic")
        }
        if decodeIMList(bytes) != decodeIMList(bytes)
            || decodeSymbolCategories(bytes) != decodeSymbolCategories(bytes)
            || decodePhraseList(bytes) != decodePhraseList(bytes) {
            fail(i, name, "list decode is not deterministic")
        }

        // App-side text/parser boundaries must accept or fail closed deterministically.
        let cinA = resultSummary(KeyKeyCinHelper.decodeTraditionalTextBytes(data))
        let cinB = resultSummary(KeyKeyCinHelper.decodeTraditionalTextBytes(data))
        if cinA != cinB {
            fail(i, name, "CIN decode is not deterministic")
        }
        if case .success(let text) = KeyKeyCinHelper.decodeTraditionalTextBytes(data) {
            if text.contains("\0") || text.utf8.count > data.count * 4 + 16 {
                fail(i, name, "CIN decode returned NUL or oversized output")
            }
        }
        let assocA = resultSummary(KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(data))
        let assocB = resultSummary(KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(data))
        if assocA != assocB {
            fail(i, name, "custom associated phrases parse is not deterministic")
        }
        if case .success(let parsed) = KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(data) {
            if parsed.normalizedUtf8.isEmpty
                || parsed.normalizedUtf8.contains("\0")
                || parsed.headCount <= 0
                || parsed.tailCount <= 0
                || parsed.normalizedUtf8.utf8.count > KeyKeyPlistStore.customAssociatedPhrasesMaxBytes {
                fail(i, name, "custom associated phrases returned bogus successful content")
            }
        }
        let englishA = resultSummary(KeyKeyPlistStore.parseCustomEnglishTranslationBytes(data))
        let englishB = resultSummary(KeyKeyPlistStore.parseCustomEnglishTranslationBytes(data))
        if englishA != englishB {
            fail(i, name, "custom English translation parse is not deterministic")
        }
        if case .success(let parsed) = KeyKeyPlistStore.parseCustomEnglishTranslationBytes(data) {
            if parsed.normalizedUtf8.isEmpty
                || parsed.normalizedUtf8.contains("\0")
                || parsed.wordCount <= 0
                || parsed.candidateCount <= 0
                || parsed.normalizedUtf8.utf8.count > KeyKeyPlistStore.customEnglishTranslationMaxBytes {
                fail(i, name, "custom English translation returned bogus successful content")
            }
        }

        let caseDigest = fuzzDigestForCase(bytes)
        digest ^= caseDigest
        digest = digest &* 0x100000001B3
        digest ^= UInt64(bytes.count)
    }

    expect(failures == 0,
           "F-PROP-02/05: \(config.iterations) seeded mutated cases decoded/parsed deterministically (seed=0x\(String(config.seed, radix: 16)), failures=\(failures))")
    return (failures == 0, digest)
}

private func runFuzzReproducibility(config: FuzzConfig) {
    let corpus = buildCorpus()
    let repeatCount = min(config.iterations, 50)
    var rngA = XorShift64Star(seed: config.seed)
    var rngB = XorShift64Star(seed: config.seed)
    var byteMismatches = 0
    var digestMismatches = 0
    for i in 0..<repeatCount {
        let a = generateMutatedCase(rng: &rngA, corpus: corpus, iteration: i)
        let b = generateMutatedCase(rng: &rngB, corpus: corpus, iteration: i)
        if a.name != b.name || a.bytes != b.bytes {
            byteMismatches += 1
        }
        if fuzzDigestForCase(a.bytes) != fuzzDigestForCase(b.bytes) {
            digestMismatches += 1
        }
    }
    expect(byteMismatches == 0 && digestMismatches == 0,
           "F-PROP-05: same seed 0x\(String(config.seed, radix: 16)) produces identical sequence/results over \(repeatCount) cases")

    // Full-corpus double run with identical seed must produce the same aggregate digest.
    let first = runFuzzCorpus(config: config)
    let second = runFuzzCorpus(config: config)
    expect(first.digest == second.digest && first.passed && second.passed,
           "F-PROP-05: full fuzz corpus digest is reproducible for seed 0x\(String(config.seed, radix: 16))")

    // Documented fixed regression cases (malformed discovered-shape seeds), each routed to
    // its matching decoder with a complete valid payload corrupted in one string field.
    var corruptedSnapshotRegression = validSnapshotBytes(committed: "AB")
    corruptedSnapshotRegression[7] = 0xFF
    corruptedSnapshotRegression[8] = 0xFE
    var corruptedAppearanceRegression = validAppearanceBytes()
    corruptedAppearanceRegression[5] = 0xFF
    corruptedAppearanceRegression[6] = 0xFE
    corruptedAppearanceRegression[7] = 0xFF
    corruptedAppearanceRegression[8] = 0xFE
    let regressionCases: [(String, [UInt8], ([UInt8]) -> Bool)] = [
        ("F-REG-01-truncated-snapshot", Array(validSnapshotBytes().prefix(10)), {
            let snap = decodeSnapshot($0)
            return snap == KeyKeyStepSnapshot() && !snap.hasEngineOrUIEffects
        }),
        ("F-REG-02-trailing-snapshot", validSnapshotBytes() + [0xDE, 0xAD], {
            let snap = decodeSnapshot($0)
            return snap == KeyKeyStepSnapshot() && !snap.hasEngineOrUIEffects
        }),
        ("F-REG-03-huge-count", {
            var b: [UInt8] = []
            pushBool(&b, true)
            pushBool(&b, true)
            pushBool(&b, true)
            pushString(&b, "x")
            pushString(&b, "y")
            pushU32(&b, 0)
            pushU32(&b, 0xFFFFFFFF)
            return b
        }(), {
            let snap = decodeSnapshot($0)
            return snap == KeyKeyStepSnapshot() && !snap.hasEngineOrUIEffects
        }),
        ("F-REG-04-invalid-utf-8-appearance", corruptedAppearanceRegression, {
            decodeAppearance($0) == KeyKeyAppearanceSettings()
        }),
        ("F-REG-05-invalid-utf-8-snapshot", corruptedSnapshotRegression, {
            let snap = decodeSnapshot($0)
            return snap == KeyKeyStepSnapshot() && !snap.hasEngineOrUIEffects
        })
    ]
    var regressionFailures = 0
    for (name, bytes, rejects) in regressionCases {
        if !rejects(bytes) {
            regressionFailures += 1
            print("[FAIL] F-PROP-05 regression case=\(name) did not reject to expected default")
        }
    }
    expect(regressionFailures == 0, "F-PROP-05: fixed regression corpus cases reject to default via matching decoders")

    // Invalid env bounds must be rejected loudly (documented behavior).
    expect(parseU64("not-a-number") == nil && parseU64("0x4B") == 0x4B && parseU64("42") == 42,
           "F-PROP-05: seed parser accepts decimal/0x hex and rejects invalid text")
    expect(loadFuzzConfig() != nil, "F-PROP-05: active fuzz config is valid")
}

// MARK: - F-LOCK-02: Concurrency

private func runSharedRuntimeConcurrency(dataDir: String) {
    let userDir = makeTestDir("F-LOCK-02-shared")
    defer { KeyKeyTestIsolation.remove(userDir) }
    let failures = LockedBox<String>()
    var initialized = false
    var finalNotComposing = false
    var finalNotCandidate = false
    do {
        let runtime = KeyKeyRuntime(dataDir: dataDir, userDir: userDir, localeOverride: "zh_HK")
        initialized = runtime.isInitialized
        let session = KeyKeySession(runtime: runtime)
        let threads = 6
        DispatchQueue.concurrentPerform(iterations: threads) { threadIndex in
            for round in 0..<25 {
                switch (threadIndex + round) % 7 {
                case 0:
                    session.activate()
                case 1:
                    let snap = session.snapshotState()
                    if !snap.committedText.isEmpty && snap.committedText.utf8.count > 4096 {
                        failures.append("snapshot committed text unexpectedly huge")
                    }
                case 2:
                    _ = session.handleMacKey(
                        MacKeyInput(keyCode: 0x00, characters: "a", modifierFlags: []),
                        testOnly: true
                    )
                case 3:
                    session.clearComposition()
                case 4:
                    _ = runtime.convertOutputFilters("abc")
                case 5:
                    _ = session.isComposing
                    _ = session.isCandidateVisible
                    _ = session.isAlphanumericMode()
                default:
                    _ = session.snapshotState().hasEngineOrUIEffects
                    _ = runtime.primaryInputMethod()
                }
            }
        }
        session.clearComposition()
        session.deactivate()
        finalNotComposing = !session.isComposing
        finalNotCandidate = !session.isCandidateVisible
        expect(runtime.isInitialized, "F-LOCK-02: shared runtime remains initialized after concurrent serialized access")
    }
    expect(initialized, "F-LOCK-02: shared runtime initialized in isolated user dir")
    expect(finalNotComposing && finalNotCandidate,
           "F-LOCK-02: shared session has deterministic idle state after concurrent access")
    expect(failures.snapshot().isEmpty,
           "F-LOCK-02: shared runtime concurrent calls produced no errors (\(failures.snapshot().first ?? "none"))")
}

private func runIndependentRuntimeConcurrency(dataDir: String) {
    let baselineDir = makeTestDir("F-LOCK-02-baseline")
    var baselineSnap = KeyKeyStepSnapshot()
    var baselineOK = false
    do {
        let baselineRuntime = KeyKeyRuntime(dataDir: dataDir, userDir: baselineDir, localeOverride: "zh_HK")
        baselineOK = baselineRuntime.isInitialized
        let baselineSession = KeyKeySession(runtime: baselineRuntime)
        baselineSession.activate()
        _ = baselineSession.handleMacKey(MacKeyInput(keyCode: 0x00, characters: "a", modifierFlags: []))
        baselineSnap = baselineSession.snapshotState()
        baselineSession.deactivate()
    }
    KeyKeyTestIsolation.remove(baselineDir)

    let count = 4
    let dirs = (0..<count).map { makeTestDir("F-LOCK-02-independent-\($0)") }
    defer { for d in dirs { KeyKeyTestIsolation.remove(d) } }
    let failures = LockedBox<String>()
    let results = LockedBox<(Int, Bool, KeyKeyStepSnapshot)>()
    DispatchQueue.concurrentPerform(iterations: count) { index in
        let runtime = KeyKeyRuntime(dataDir: dataDir, userDir: dirs[index], localeOverride: "zh_HK")
        let initialized = runtime.isInitialized
        let session = KeyKeySession(runtime: runtime)
        session.activate()
        _ = session.handleMacKey(MacKeyInput(keyCode: 0x00, characters: "a", modifierFlags: []))
        let snap = session.snapshotState()
        session.deactivate()
        results.append((index, initialized, snap))
        if !initialized { failures.append("runtime \(index) failed to initialize") }
    }
    let observed = results.snapshot()
    let allInitialized = observed.count == count && observed.allSatisfy { $0.1 }
    let allSame = observed.allSatisfy { $0.2 == baselineSnap }
    expect(baselineOK && allInitialized,
           "F-LOCK-02: \(count) independent runtimes/sessions initialize and run in parallel")
    expect(allSame,
           "F-LOCK-02: independent parallel runtimes produce deterministic identical snapshot results")
    expect(failures.snapshot().isEmpty,
           "F-LOCK-02: independent runtime concurrency had no failures")
}

private func runPlistConcurrency() {
    let dir = makeTestDir("F-LOCK-02-plist")
    defer { KeyKeyTestIsolation.remove(dir) }
    let count = 6
    let paths = (0..<count).map { (dir as NSString).appendingPathComponent("handle_\($0).plist") }
    let failures = LockedBox<String>()

    // Distinct handles: fully parallel, each independent.
    DispatchQueue.concurrentPerform(iterations: count) { index in
        guard let handle = KeyKeyPlistHandle(path: paths[index], readIfExists: false) else {
            failures.append("handle \(index) open returned nil")
            return
        }
        handle.setString("Key", "Value\(index)")
        let wrote = handle.write()
        let value = handle.getString("Key")
        handle.close()
        if !wrote || value != "Value\(index)" {
            failures.append("handle \(index) read/write mismatch wrote=\(wrote) value=\(value)")
        }
    }
    var persistedFailures = 0
    for index in 0..<count {
        guard let reader = KeyKeyPlistHandle(path: paths[index], readIfExists: true) else {
            persistedFailures += 1
            continue
        }
        let value = reader.getString("Key")
        reader.close()
        if value != "Value\(index)" { persistedFailures += 1 }
    }
    expect(failures.snapshot().isEmpty,
           "F-LOCK-02: distinct plist handles operate concurrently without errors (\(failures.snapshot().first ?? "none"))")
    expect(persistedFailures == 0, "F-LOCK-02: distinct plist handles persisted deterministic values")
    let fm = FileManager.default
    let broadModePaths = paths.filter { path in
        let mode = ((try? fm.attributesOfItem(atPath: path)[.posixPermissions]) as? NSNumber)?.intValue ?? 0
        return (mode & 0o777) != 0o600
    }
    expect(broadModePaths.isEmpty,
           "F-LOCK-02: FFI plist writes preserve owner-only 0600 permissions (broad=\(broadModePaths.count))")

    // Same handle: per-handle lock serializes set/get/write; no lost keys across concurrent writers.
    let sharedPath = (dir as NSString).appendingPathComponent("shared.plist")
    guard let shared = KeyKeyPlistHandle(path: sharedPath, readIfExists: false) else {
        expect(false, "F-LOCK-02: shared plist handle opens")
        return
    }
    DispatchQueue.concurrentPerform(iterations: count) { index in
        shared.setString("Key\(index)", "Val\(index)")
        let readBack = shared.getString("Key\(index)")
        if readBack != "Val\(index)" {
            failures.append("shared handle key \(index) read-back mismatch '\(readBack)'")
        }
        if !shared.write() {
            failures.append("shared handle write \(index) failed")
        }
    }
    var sharedMissing = 0
    for index in 0..<count where shared.getString("Key\(index)") != "Val\(index)" {
        sharedMissing += 1
    }
    shared.close()
    expect(failures.snapshot().isEmpty,
           "F-LOCK-02: shared plist handle concurrent operations produced no errors")
    expect(sharedMissing == 0, "F-LOCK-02: shared plist handle preserves all concurrently written keys")

    // Repeated/concurrent close and concurrent misuse after close are safe no-ops.
    shared.close()
    shared.setString("AfterClose", "x")
    expect(shared.getString("AfterClose") == "" && shared.write() == false && shared.getString("Key0") == "",
           "F-LOCK-03: plist handle get/write/set after close are safe empty/false/no-op")
    let racePath = (dir as NSString).appendingPathComponent("race.plist")
    if let race = KeyKeyPlistHandle(path: racePath, readIfExists: false) {
        DispatchQueue.concurrentPerform(iterations: 8) { index in
            if index % 2 == 0 {
                race.close()
            } else {
                race.setString("X", "\(index)")
                _ = race.write()
                _ = race.getString("X")
            }
        }
        race.close()
        expect(race.getString("X") == "" && race.write() == false,
               "F-LOCK-03: concurrent close/use on plist handle is safe and idempotent")
    } else {
        expect(false, "F-LOCK-03: race plist handle opens")
    }
}

private func runPhraseConcurrency() {
    let dir = makeTestDir("F-LOCK-02-phrase")
    defer { KeyKeyTestIsolation.remove(dir) }
    let dbA = (dir as NSString).appendingPathComponent("phraseA.db")
    let dbB = (dir as NSString).appendingPathComponent("phraseB.db")
    let pairs: [(String, String)] = [
        ("測試", "newyale:jan,hai"),
        ("香江", "newyale:hoeng,gong"),
        ("粵語", "newyale:jyut,jyu"),
        ("輸入", "newyale:syu,jap")
    ]
    let outcomes = LockedBox<(Int, Bool)>()
    let callErrors = LockedBox<String>()
    DispatchQueue.concurrentPerform(iterations: 8) { index in
        let phraseIndex = (index / 2) % pairs.count
        let path = (index % 2 == 0) ? dbA : dbB
        let (phrase, reading) = pairs[phraseIndex]
        let added = KeyKeyPhraseBridge.addOrUpdate(dbPath: path, phrase: phrase, reading: reading)
        outcomes.append((index, added))
        _ = KeyKeyPhraseBridge.getCount(dbPath: path)
        _ = KeyKeyPhraseBridge.getAll(dbPath: path)
        _ = KeyKeyPhraseBridge.getExclusionCount(dbPath: path)
        if !added {
            callErrors.append("addOrUpdate failed path=\(path) phrase=\(phrase)")
        }
    }
    let observed = outcomes.snapshot()
    expect(observed.count == 8 && observed.allSatisfy { $0.1 },
           "F-LOCK-02: concurrent KeyKeyPhraseBridge mutations all succeed (\(callErrors.snapshot().first ?? "none"))")
    let countA = KeyKeyPhraseBridge.getCount(dbPath: dbA)
    let countB = KeyKeyPhraseBridge.getCount(dbPath: dbB)
    let rowsA = KeyKeyPhraseBridge.getAll(dbPath: dbA)
    let rowsB = KeyKeyPhraseBridge.getAll(dbPath: dbB)
    expect(countA == 4 && countB == 4 && rowsA.count == 4 && rowsB.count == 4,
           "F-LOCK-02: concurrent phrase bridge calls leave deterministic DB rows (A=\(countA)/\(rowsA.count), B=\(countB)/\(rowsB.count))")
    let expectedPhrases = Set(pairs.map { $0.0 })
    expect(Set(rowsA.map { $0.phrase }) == expectedPhrases && Set(rowsB.map { $0.phrase }) == expectedPhrases,
           "F-LOCK-02: phrase bridge concurrency produced complete unique phrase sets")
    expect(callErrors.snapshot().isEmpty, "F-LOCK-02: phrase bridge concurrency produced no errors")
}

// MARK: - F-LOCK-03: Misuse Tests

private final class WeakRuntimeHolder {
    weak var runtime: KeyKeyRuntime?
}

private struct DestroyRuntimeMisuseResult {
    let runtimeInitialized: Bool
    let checksOK: Bool
    let holder: WeakRuntimeHolder
}

@inline(never)
private func performDestroyedSessionChecks(runtime: KeyKeyRuntime) -> Bool {
    let session = KeyKeySession(runtime: runtime)
    session.activate()
    _ = session.handleMacKey(MacKeyInput(keyCode: 0x00, characters: "a", modifierFlags: []))
    runtime.invalidateRuntimeState()
    let emptySnap = KeyKeyStepSnapshot()
    let checksOK = !runtime.isInitialized
        && session.snapshotState() == emptySnap
        && !session.snapshotState().hasEngineOrUIEffects
        && session.handleMacKey(MacKeyInput(keyCode: 0x00, characters: "a", modifierFlags: [])) == emptySnap
        && session.handleOVKey(keyCode: 61, modifiers: 0) == emptySnap
        && session.commitDirectText("text") == emptySnap
        && session.highlightCandidate(globalIndex: 0) == emptySnap
        && session.selectCandidate(pageLocalIndex: 0) == emptySnap
        && session.changeCandidatePage(nextPage: true) == emptySnap
        && session.cancelCandidates() == emptySnap
        && session.repeatLastCommittedText() == emptySnap
        && session.dismissAssociatedPhrasesIfAny() == nil
        && session.flushResidueTextAndClear() == ""
        && session.toggleAlphanumericModeWithToast() == emptySnap
        && session.toggleFullWidthModeWithToast() == emptySnap
        && session.toggleSimplifiedChineseWithToast() == emptySnap
        && session.cycleInputMethodWithToast() == emptySnap
        && session.selectInputMethodWithToast("SmartCantonese") == emptySnap
        && !session.isComposing
        && !session.isCandidateVisible
    session.activate()
    session.deactivate()
    session.clearComposition()
    return checksOK
}

@inline(never)
private func exerciseDestroyedRuntimeMisuse(dataDir: String, userDir: String) -> DestroyRuntimeMisuseResult {
    let holder = WeakRuntimeHolder()
    var runtimeInitialized = false
    var checksOK = false
    do {
        var runtime: KeyKeyRuntime? = KeyKeyRuntime(dataDir: dataDir, userDir: userDir, localeOverride: "zh_HK")
        holder.runtime = runtime
        runtimeInitialized = runtime?.isInitialized == true
        if let live = runtime {
            checksOK = performDestroyedSessionChecks(runtime: live)
            live.invalidateRuntimeState() // idempotent second destroy
        }
        runtime = nil
    }
    return DestroyRuntimeMisuseResult(
        runtimeInitialized: runtimeInitialized,
        checksOK: checksOK,
        holder: holder
    )
}

private func runMisuseTests(dataDir: String) {
    // 1. Nil/invalid runtime => session never gets a raw handle and every call is a safe no-op.
    let badRoot = makeTestDir("F-LOCK-03-bad-runtime")
    defer { KeyKeyTestIsolation.remove(badRoot) }
    let emptyDataDir = (badRoot as NSString).appendingPathComponent("empty_data")
    try? FileManager.default.createDirectory(atPath: emptyDataDir, withIntermediateDirectories: true)
    let badUserDir = (badRoot as NSString).appendingPathComponent("user")
    var nilSessionOK = false
    do {
        let invalidRuntime = KeyKeyRuntime(dataDir: emptyDataDir, userDir: badUserDir, localeOverride: "zh_HK")
        let session = KeyKeySession(runtime: invalidRuntime)
        let emptySnap = KeyKeyStepSnapshot()
        session.activate()
        let checks: Bool = !invalidRuntime.isInitialized
            && !invalidRuntime.lastError.isEmpty
            && session.snapshotState() == emptySnap
            && session.handleMacKey(MacKeyInput(keyCode: 0x00, characters: "a", modifierFlags: [])) == emptySnap
            && session.handleOVKey(keyCode: 61, modifiers: 0) == emptySnap
            && session.highlightCandidate(globalIndex: 0) == emptySnap
            && session.selectCandidate(pageLocalIndex: 0) == emptySnap
            && session.highlightCandidate(globalIndex: -1) == emptySnap
            && session.selectCandidate(pageLocalIndex: -1) == emptySnap
            && session.changeCandidatePage(nextPage: true) == emptySnap
            && session.cancelCandidates() == emptySnap
            && session.commitDirectText("x") == emptySnap
            && session.repeatLastCommittedText() == emptySnap
            && session.dismissAssociatedPhrasesIfAny() == nil
            && session.flushResidueTextAndClear() == ""
            && session.toggleAlphanumericModeWithToast() == emptySnap
            && session.toggleFullWidthModeWithToast() == emptySnap
            && session.toggleSimplifiedChineseWithToast() == emptySnap
            && session.cycleInputMethodWithToast() == emptySnap
            && session.selectInputMethodWithToast("SmartCantonese") == emptySnap
            && !session.isComposing
            && !session.isCandidateVisible
            && !session.isAlphanumericMode()
            && !session.isFullWidthMode
        session.activate()
        session.deactivate()
        session.clearComposition()
        session.cancelPendingShiftTap()
        session.resetPassThroughContext()
        nilSessionOK = checks
    }
    expect(nilSessionOK, "F-LOCK-03: nil/destroyed KeyKeySession (invalid runtime) returns empty/default no-ops")

    // 2. Runtime destroyed/invalidated while session wrapper lives => later calls are safe no-ops,
    //    repeated invalidation/deinit does not double-destroy, no retain cycle.
    let destroyRoot = makeTestDir("F-LOCK-03-destroy-runtime")
    defer { KeyKeyTestIsolation.remove(destroyRoot) }
    let destroyResult = autoreleasepool {
        exerciseDestroyedRuntimeMisuse(
            dataDir: dataDir,
            userDir: (destroyRoot as NSString).appendingPathComponent("user")
        )
    }
    expect(destroyResult.runtimeInitialized, "F-LOCK-03: misuse test runtime initializes")
    expect(destroyResult.checksOK, "F-LOCK-03: session calls after runtime invalidation return empty/default no-ops")
    expect(destroyResult.holder.runtime == nil,
           "F-LOCK-03: runtime and session release without retain cycle after invalidation")

    // 3. Wrong runtime/session pairing: invalidating one runtime must not affect another session,
    //    and a session created against an invalid runtime never touches a valid runtime.
    let pairRoot = makeTestDir("F-LOCK-03-pairing")
    defer { KeyKeyTestIsolation.remove(pairRoot) }
    var pairingOK = false
    do {
        let rtA = KeyKeyRuntime(
            dataDir: dataDir,
            userDir: (pairRoot as NSString).appendingPathComponent("userA"),
            localeOverride: "zh_HK"
        )
        let rtB = KeyKeyRuntime(
            dataDir: dataDir,
            userDir: (pairRoot as NSString).appendingPathComponent("userB"),
            localeOverride: "zh_HK"
        )
        expect(rtA.isInitialized && rtB.isInitialized, "F-LOCK-03: pairing test runtimes initialize")
        let sessionA = KeyKeySession(runtime: rtA)
        let sessionB = KeyKeySession(runtime: rtB)
        sessionA.activate()
        sessionB.activate()
        let snapA = sessionA.handleMacKey(MacKeyInput(keyCode: 0x00, characters: "a", modifierFlags: []))
        let snapB = sessionB.handleMacKey(MacKeyInput(keyCode: 0x00, characters: "a", modifierFlags: []))
        let bBefore = sessionB.snapshotState()
        rtA.invalidateRuntimeState()
        let aAfter = sessionA.snapshotState()
        let bAfter = sessionB.snapshotState()
        pairingOK = snapA == snapB
            && aAfter == KeyKeyStepSnapshot()
            && rtB.isInitialized
            && bBefore == bAfter
        sessionB.deactivate()
        sessionB.clearComposition()
    }
    expect(pairingOK, "F-LOCK-03: invalidating runtime A does not affect session B and paired session A becomes safe no-op")

    // 4. Raw null-handle C entry points are safe (Swift misuse matrix for all families).
    let nullRuntimeVersion = kk_runtime_database_version(nil)
    expect(nullRuntimeVersion.ptr == nil && nullRuntimeVersion.len == 0,
           "F-LOCK-03: kk_runtime_* null handle returns empty buffer")
    kk_bytes_free(nullRuntimeVersion)
    expect(kk_session_is_composing(nil) == 0 && kk_session_is_candidate_visible(nil) == 0,
           "F-LOCK-03: kk_session_* null handle returns 0")
    kk_session_destroy(nil)
    kk_session_clear(nil)
    kk_plist_set_string(nil, nil, 0, nil, 0)
    let nullPlistString = kk_plist_get_string(nil, nil, 0)
    expect(nullPlistString.ptr == nil && nullPlistString.len == 0 && kk_plist_write(nil) == 0,
           "F-LOCK-03: kk_plist_* null handle returns empty/0 no-op")
    kk_bytes_free(nullPlistString)
    kk_plist_destroy(nil)
    let nullPhraseCount = kk_phrase_get_count(nil, 0)
    expect(nullPhraseCount <= 0 && kk_phrase_get_exclusion_count(nil, 0) <= 0,
           "F-LOCK-03: kk_phrase_* null path returns safe error/empty count")
    let phraseRow = kk_phrase_get_row(nil, 0, -1)
    expect(phraseRow.ptr == nil || phraseRow.len == 0,
           "F-LOCK-03: kk_phrase_get_row invalid input returns empty buffer")
    kk_bytes_free(phraseRow)

    // 5. Duplicate/invalid KkBytes free and duplicate reader ownership are safe no-ops (ASan gate).
    let composedBytes = {
        var layout = "Standard"
        var keys = "su3"
        return layout.withUTF8 { lb in
            keys.withUTF8 { kb in
                kk_compose_bopomofo_keys(lb.baseAddress, lb.count, kb.baseAddress, kb.count)
            }
        }
    }()
    expect(composedBytes.ptr != nil && composedBytes.len > 0,
           "F-LOCK-03: kk_compose_bopomofo_keys returns owned bytes")
    let readerCopy = KeyKeyWireReader(composedBytes)
    _ = readerCopy.readU8()
    // readerCopy deinit frees composedBytes exactly once. Duplicate-free hardening of
    // caller-owned KkBytes values belongs to the shared Rust FFI (KeyKeyWin), so this
    // macOS Swift suite only exercises structural null/invalid-struct no-ops.
    var emptyReaders = 0
    for _ in 0..<32 {
        let reader = KeyKeyWireReader(KkBytes(ptr: nil, len: 0, cap: 0))
        if reader.readU32() == nil { emptyReaders += 1 }
    }
    expect(emptyReaders == 32, "F-LOCK-03: repeated empty KeyKeyWireReader free is safe")
    kk_bytes_free(KkBytes(ptr: nil, len: 0, cap: 0))
    kk_bytes_free(KkBytes(ptr: nil, len: 10, cap: 20))
    kk_bytes_free(KkBytes(ptr: composedBytes.ptr, len: 10, cap: 5))
    expect(kkConsumeBytesToString(KkBytes(ptr: nil, len: 99, cap: 0)).isEmpty,
           "F-LOCK-03: kkConsumeBytesToString rejects null pointer with non-zero length")
    let sqliteVersion = kk_sqlite_runtime_version()
    expect(!kkConsumeBytesToString(sqliteVersion).isEmpty,
           "F-LOCK-03: kk_sqlite_runtime_version independent helper returns version")

    // 6. Repeated plist cleanup/deinit without explicit close is safe.
    let plistRoot = makeTestDir("F-LOCK-03-plist")
    defer { KeyKeyTestIsolation.remove(plistRoot) }
    let cleanupPath = (plistRoot as NSString).appendingPathComponent("cleanup.plist")
    var cleanupOK = false
    do {
        if let handle = KeyKeyPlistHandle(path: cleanupPath, readIfExists: false) {
            handle.setString("A", "B")
            cleanupOK = handle.getString("A") == "B" && handle.write()
        }
    }
    expect(cleanupOK, "F-LOCK-03: plist handle deinit cleans up safely")
}

// MARK: - F-LOCK-02/F-PROP-03: Independent Helpers Concurrency

private func runIndependentHelpersConcurrency() {
    let expectedSQLite = KeyKeyRuntime.sqliteRuntimeVersion()
    let expectedBopomofo = KeyKeyRuntime.composeBopomofoKeys(layout: "Standard", keys: "su3")
    expect(!expectedSQLite.isEmpty && expectedBopomofo == "\u{310B}\u{3127}\u{02C7}",
           "F-LOCK-02: independent helpers return expected baseline values")
    let versions = LockedBox<String>()
    let syllables = LockedBox<String>()
    let directSQLite = LockedBox<String>()
    DispatchQueue.concurrentPerform(iterations: 4) { _ in
        for _ in 0..<20 {
            versions.append(KeyKeyRuntime.sqliteRuntimeVersion())
            syllables.append(KeyKeyRuntime.composeBopomofoKeys(layout: "Standard", keys: "su3"))
            directSQLite.append(kkConsumeBytesToString(kk_sqlite_runtime_version()))
        }
    }
    let v = versions.snapshot()
    let s = syllables.snapshot()
    let d = directSQLite.snapshot()
    expect(v.count == 80 && v.allSatisfy { $0 == expectedSQLite },
           "F-LOCK-02: concurrent kk_sqlite_runtime_version calls are deterministic")
    expect(s.count == 80 && s.allSatisfy { $0 == expectedBopomofo },
           "F-LOCK-02: concurrent kk_compose_bopomofo_keys calls are deterministic")
    expect(d.count == 80 && d.allSatisfy { $0 == expectedSQLite },
           "F-LOCK-02: direct concurrent kk_sqlite_runtime_version calls are deterministic")
}

// MARK: - Main

private func runAllTests(dataDir: String) -> Int32 {
    KeyKeyTestIsolation.setEnvironmentOverridesIfNeeded()
    guard let config = loadFuzzConfig() else {
        print("\n=== KeyKeyM2BoundaryFuzzTests Summary: 0 passed, 1 failed (invalid fuzz env) ===")
        return 1
    }
    print("[NOTE] F-PROP-05: seed=0x\(String(config.seed, radix: 16)) iterations=\(config.iterations)")

    runWireValidRoundTrip()
    runWireMalformedMatrix()
    runParserValidAndMalformed()
    runFuzzReproducibility(config: config)
    runPlistConcurrency()
    runPhraseConcurrency()
    runSharedRuntimeConcurrency(dataDir: dataDir)
    runIndependentRuntimeConcurrency(dataDir: dataDir)
    runMisuseTests(dataDir: dataDir)
    runIndependentHelpersConcurrency()

    print("\n=== KeyKeyM2BoundaryFuzzTests Summary: \(gPassed) passed, \(gFailed) failed ===")
    return gFailed == 0 ? 0 : 1
}

@main
struct KeyKeyM2BoundaryFuzzTestsMain {
    static func main() {
        let dataDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : KeyKeyPlistStore.resolveDataDir()
        exit(runAllTests(dataDir: dataDir))
    }
}
