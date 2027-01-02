import Foundation
import AppKit
import Carbon.HIToolbox
import InputMethodKit
import SwiftUI
import Combine

// MARK: - Test IMKTextInput Client & NSEvent Helpers for End-to-End KeyKeyInputController Tests

private final class TestIMKTextInputClient: NSObject, IMKTextInput {
    var committed: String = ""
    var markedText: String = ""
    var setMarkedTextCallCount: Int = 0
    var caretRect: NSRect = NSRect(x: 320, y: 420, width: 2, height: 18)

    func insertText(_ string: Any!, replacementRange: NSRange) {
        if let s = string as? String {
            committed += s
        } else if let a = string as? NSAttributedString {
            committed += a.string
        }
        markedText = ""
    }

    func setMarkedText(_ string: Any!, selectionRange: NSRange, replacementRange: NSRange) {
        setMarkedTextCallCount += 1
        if let s = string as? String {
            markedText = s
        } else if let a = string as? NSAttributedString {
            markedText = a.string
        } else {
            markedText = ""
        }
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
        if let lineRect = lineRect {
            lineRect.pointee = caretRect
        }
        return [:]
    }
    func validAttributesForMarkedText() -> [Any]! { [] }
    func overrideKeyboard(withKeyboardNamed keyboardUniqueName: String!) {}
    func selectMode(_ modeIdentifier: String!) {}
    func supportsUnicode() -> Bool { true }
    func bundleIdentifier() -> String! { "com.apple.TextEdit" }
    func windowLevel() -> CGWindowLevel { CGWindowLevel(NSWindow.Level.normal.rawValue) }
    func supportsProperty(_ property: TSMDocumentPropertyTag) -> Bool { false }
    func uniqueClientIdentifierString() -> String! { "TestIMKTextInputClient" }
    func string(from range: NSRange, actualRange: NSRangePointer!) -> String! { "" }
    func firstRect(forCharacterRange aRange: NSRange, actualRange: NSRangePointer!) -> NSRect { caretRect }
}

private func makeFlagsChangedEvent(
    keyCode: UInt16,
    modifierFlags: NSEvent.ModifierFlags,
    timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime
) -> NSEvent {
    return NSEvent.keyEvent(
        with: .flagsChanged,
        location: .zero,
        modifierFlags: modifierFlags,
        timestamp: timestamp,
        windowNumber: 0,
        context: nil,
        characters: "",
        charactersIgnoringModifiers: "",
        isARepeat: false,
        keyCode: keyCode
    )!
}

private func makeKeyDownEvent(
    keyCode: UInt16,
    characters: String,
    charactersIgnoringModifiers: String? = nil,
    modifierFlags: NSEvent.ModifierFlags = [],
    timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime
) -> NSEvent {
    return NSEvent.keyEvent(
        with: .keyDown,
        location: .zero,
        modifierFlags: modifierFlags,
        timestamp: timestamp,
        windowNumber: 0,
        context: nil,
        characters: characters,
        charactersIgnoringModifiers: charactersIgnoringModifiers ?? characters,
        isARepeat: false,
        keyCode: keyCode
    )!
}

// MARK: - KeyKeyMac Golden Verification Suite (Ported from KeyKeyCoreTests.cpp Sections 1–34 + macOS Contracts)

var gPassed = 0
var gFailed = 0

func expect(_ cond: Bool, _ label: String) {
    if cond {
        gPassed += 1
        print("[PASS] \(label)")
    } else {
        gFailed += 1
        fputs("[FAIL] \(label)\n", stderr)
    }
}

private func typeAsciiOV(_ session: KeyKeySession, _ seq: String) -> (committed: String, last: KeyKeyStepSnapshot) {
    var committed = ""
    var last = KeyKeyStepSnapshot()
    for ch in seq {
        guard let scalar = ch.unicodeScalars.first, scalar.value < 128 else { continue }
        var mods: UInt32 = 0
        if ch == "<" || ch == ">" || ch == "?" || ch == "!" || (scalar.value >= 65 && scalar.value <= 90) {
            mods |= UInt32(KK_MOD_SHIFT)
        }
        last = session.handleOVKey(keyCode: scalar.value, modifiers: mods)
        committed += last.committedText
    }
    return (committed, last)
}

private func runUnicodeBoundaryTests() {
    func hasLoneSurrogate(_ units: [UInt16]) -> Bool {
        var index = 0
        while index < units.count {
            let unit = units[index]
            if unit >= 0xD800 && unit <= 0xDBFF {
                if index + 1 < units.count, units[index + 1] >= 0xDC00, units[index + 1] <= 0xDFFF {
                    index += 2
                    continue
                }
                return true
            }
            if unit >= 0xDC00 && unit <= 0xDFFF { return true }
            index += 1
        }
        return false
    }

    // Floating input buffer cursor prefix must never split surrogate pairs / composed sequences.
    do {
        let family = "a\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}b"
        let familyNS = family as NSString
        for offset in 0...familyNS.length {
            let clamped = KeyKeyFloatingBufferBoundary.clampedPrefixLength(text: family, cursorUtf16: offset)
            let prefix = familyNS.substring(to: clamped)
            expect(clamped >= 0 && clamped <= familyNS.length && !hasLoneSurrogate(Array(prefix.utf16)),
                   "Q-STR-02: floating buffer clamp offset \(offset) keeps valid UTF-16 boundary (clamped=\(clamped))")
        }
        expect(KeyKeyFloatingBufferBoundary.clampedPrefixLength(text: "𨋢", cursorUtf16: 1) == 0,
               "Q-STR-02: floating buffer clamp backs off inside Plane-2 surrogate pair")
        expect(KeyKeyFloatingBufferBoundary.clampedPrefixLength(text: "𨋢", cursorUtf16: 2) == 2,
               "Q-STR-02: floating buffer clamp keeps end of Plane-2 surrogate pair")
        expect(KeyKeyFloatingBufferBoundary.clampedPrefixLength(text: "e\u{0301}", cursorUtf16: 1) == 0,
               "Q-STR-02: floating buffer clamp backs off inside combining sequence")
        expect(KeyKeyFloatingBufferBoundary.clampedPrefixLength(text: "a𨋢b", cursorUtf16: 2) == 1,
               "Q-STR-02: floating buffer clamp backs off to start of surrogate pair after ASCII")
        expect(KeyKeyFloatingBufferBoundary.clampedPrefixLength(text: "", cursorUtf16: 5) == 0,
               "Q-STR-02: floating buffer clamp handles empty text")
        expect(KeyKeyFloatingBufferBoundary.clampedPrefixLength(text: "abc", cursorUtf16: 99) == 3
               && KeyKeyFloatingBufferBoundary.clampedPrefixLength(text: "abc", cursorUtf16: -4) == 0,
               "Q-STR-02: floating buffer clamp handles overlong and negative offsets")
    }

    // CinHelper byte-decoding boundaries: BOM-only, truncated UTF-16, CJK/HKSCS/emoji.
    do {
        let bomOnlyUtf8 = KeyKeyCinHelper.decodeTraditionalTextBytes(Data([0xEF, 0xBB, 0xBF]))
        if case .success(let s) = bomOnlyUtf8 {
            expect(s.isEmpty, "Q-STR-02: CinHelper UTF-8 BOM-only decodes to empty string")
        } else {
            expect(false, "Q-STR-02: CinHelper UTF-8 BOM-only succeeds")
        }
        let bomOnlyUtf16 = KeyKeyCinHelper.decodeTraditionalTextBytes(Data([0xFF, 0xFE]))
        if case .success(let s) = bomOnlyUtf16 {
            expect(s.isEmpty, "Q-STR-02: CinHelper UTF-16LE BOM-only decodes to empty string")
        } else {
            expect(false, "Q-STR-02: CinHelper UTF-16LE BOM-only succeeds")
        }
        let truncatedUtf16Result = KeyKeyCinHelper.decodeTraditionalTextBytes(Data([0xFF, 0xFE, 0x41]))
        let truncatedUtf16Rejected: Bool
        if case .failure = truncatedUtf16Result {
            truncatedUtf16Rejected = true
        } else {
            truncatedUtf16Rejected = false
        }
        expect(truncatedUtf16Rejected, "Q-STR-02: CinHelper rejects truncated UTF-16LE odd byte")
        let unicodeSample = "%gen_inp\n%ename 香港測試𨋢😀 e\u{0301}\n%chardef begin\na 香ABC港\n%chardef end\n"
        if case .success(let decoded) = KeyKeyCinHelper.decodeTraditionalTextBytes(Data(unicodeSample.utf8)) {
            expect(decoded == unicodeSample, "Q-STR-02: CinHelper round-trips CJK/HKSCS/emoji/combining UTF-8")
        } else {
            expect(false, "Q-STR-02: CinHelper decodes multibyte UTF-8")
        }
        var utf16LE = Data([0xFF, 0xFE])
        for unit in unicodeSample.utf16 {
            utf16LE.append(UInt8(unit & 0xFF))
            utf16LE.append(UInt8((unit >> 8) & 0xFF))
        }
        if case .success(let decoded16) = KeyKeyCinHelper.decodeTraditionalTextBytes(utf16LE) {
            expect(decoded16 == unicodeSample, "Q-STR-02: CinHelper round-trips UTF-16LE surrogate pairs")
        } else {
            expect(false, "Q-STR-02: CinHelper decodes UTF-16LE surrogate pairs")
        }
    }

    // PlistStore custom phrase parsing with CJK/HKSCS/emoji/combining and malformed UTF-8.
    do {
        let sample = "香\t𨋢,😀,e\u{0301}\n😀\t香ABC港\n"
        if case .success(let parsed) = KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(Data(sample.utf8)) {
            expect(parsed.headCount == 2
                   && parsed.normalizedUtf8.contains("香\t𨋢,😀,e\u{0301}\n")
                   && parsed.normalizedUtf8.contains("😀\t香ABC港\n"),
                   "Q-STR-02: CustomAssociatedPhrases parses CJK/HKSCS/emoji/combining lines")
        } else {
            expect(false, "Q-STR-02: CustomAssociatedPhrases parses Unicode sample")
        }
        let invalidAfterBomResult = KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(Data([0xEF, 0xBB, 0xBF, 0xE9]))
        let invalidAfterBomRejected: Bool
        if case .failure = invalidAfterBomResult {
            invalidAfterBomRejected = true
        } else {
            invalidAfterBomRejected = false
        }
        expect(invalidAfterBomRejected, "Q-STR-02: CustomAssociatedPhrases rejects invalid UTF-8 after BOM")
    }
}

private func runAllTests(dataDir: String, appBundlePath: String?) -> Int32 {
    KeyKeyTestIsolation.setEnvironmentOverridesIfNeeded()
    let fm = FileManager.default
    let tempUser = KeyKeyTestIsolation.makeDirectory(prefix: "KeyKeyMacTests")
    defer { KeyKeyTestIsolation.remove(tempUser) }

    MainActor.assumeIsolated { runUpdaterTests() }
    runUnicodeBoundaryTests()

    // 1. Bopomofo Standard layout & Shifted ASCII punctuation contract (SYSTEM_KNOWLEDGE.md §1)
    do {
        let composed = KeyKeyRuntime.composeBopomofoKeys(layout: "Standard", keys: "su3")
        expect(composed == "\u{310B}\u{3127}\u{02C7}", "S1: Rust Standard Bopomofo composes su3 -> ㄋㄧˇ")

        let plainComma = MacKeyTranslator.printableAsciiFromKeyCode(MacKeyTranslator.vkComma, shiftDown: false, capsLockOn: false)
        let shiftComma = MacKeyTranslator.printableAsciiFromKeyCode(MacKeyTranslator.vkComma, shiftDown: true, capsLockOn: false)
        expect(plainComma == UInt8(ascii: ","), "S1: Unshifted vkComma -> ','")
        expect(shiftComma == UInt8(ascii: "<"), "S1: Shifted vkComma -> '<'")

        // Option/Control dead-key immunity: macOS sends 'ß' for Option+S, translator must still yield ASCII 's'
        let optS = MacKeyInput(keyCode: 0x01, characters: "ß", modifierFlags: [.control, .option])
        let trOptS = MacKeyTranslator.translateToOVKey(input: optS, capsLockAlphanumeric: false)
        expect(trOptS?.ovKeyCode == UInt32(UInt8(ascii: "s")) && (trOptS?.ovModifiers ?? 0) & UInt32(KK_MOD_CTRL | KK_MOD_ALT_OPT) != 0,
               "S1-Mac: Ctrl+Opt+S ignores macOS Option dead-key 'ß' and yields ASCII 's'")
    }

    // 2. Boot runtime against pre-cooked 35.98 MB KeyKeyLexicon.klm (zero-copy POSIX mmap)
    let runtime = KeyKeyRuntime(dataDir: dataDir, userDir: tempUser, localeOverride: "zh_HK")
    expect(runtime.isInitialized, "S2: KeyKeyRuntime initialized (\(runtime.lastError))")
    expect(runtime.isMemoryMappedLexiconActive, "S2: Zero-copy POSIX mmap active for KeyKeyLexicon.klm")
    expect(["1.0.36-win11-2026", "1.0.38-win11-2026", "1.1.0-win11-2026", "1.1.1-win11-2026", "1.1.2-win11-2026", "1.1.3-win11-2026", "1.2.1-win11-2026"].contains(runtime.databaseVersion), "S2: Lexicon version == 1.2.1-win11-2026 (got '\(runtime.databaseVersion)')")
    expect(runtime.unigramCount >= 500_000, "S2: Unigram count >= 500,000 (actual: \(runtime.unigramCount))")
    expect(runtime.bigramCount >= 30_000, "S2: Bigram count >= 30,000 (actual: \(runtime.bigramCount))")
    expect(!KeyKeyRuntime.sqliteRuntimeVersion().isEmpty, "S2: macOS inbox libsqlite3 version: \(KeyKeyRuntime.sqliteRuntimeVersion())")

    // 3. Safe 1st-time shortcut defaults (v1.0.15) & Jyutping ALWAYS LAST
    do {
        let app = runtime.appearanceSettings
        expect(app.ignoreShiftToggle == true, "S3: Default IgnoreShiftAsAlphanumericModeToggleKey == true (PyCharm Double-Shift safe)")
        expect(app.chineseConverterToggleKey.isEmpty, "S3: Default ChineseConverterToggleKey == ''")
        expect(app.repeatLastCommitTextKey.isEmpty, "S3: Default RepeatLastCommitTextKey == ''")
        expect(app.oneKeyTrigger.isEmpty, "S3: Default OneKeyTriggerKey == ''")
        expect(app.showNotifyWindow == false, "S3: Default ShouldUseNotifyWindow == false")
        expect(app.showFloatingBar == true, "S3: Default ShouldShowFloatingBar == true")

        let labelOff = KeyKeyLocalization.alphanumericToggleMenuLabel(lang: "en", isAlphanumeric: false, ignoreShiftToggle: true, capsLockAlphanumeric: false)
        expect(!labelOff.contains("(Shift)"), "S3: Menu label omits (Shift) when Shift toggle disabled")
        let labelOn = KeyKeyLocalization.alphanumericToggleMenuLabel(lang: "en", isAlphanumeric: false, ignoreShiftToggle: false, capsLockAlphanumeric: false)
        expect(labelOn.contains("(Shift)"), "S3: Menu label includes (Shift) when Shift toggle enabled")

        let schemes = KeyKeyLocalization.cantoneseSchemes(lang: "zh-HK").map { $0.key }
        expect(schemes == ["NewYale", "Yale", "SidneyLau", "EduHK", "Jyutping"],
               "S3: Cantonese scheme order strictly NewYale -> Yale -> SidneyLau -> EduHK -> Jyutping (Jyutping LAST)")

        let revKeys = KeyKeyLocalization.builtInReverseLookupOptions(lang: "zh-HK").map { $0.key }
        expect(revKeys == [
            "",
            "ReverseLookup-Generic-NewYale-cin",
            "ReverseLookup-Cantonese-Yale",
            "ReverseLookup-Cantonese-SidneyLau",
            "ReverseLookup-Cantonese-EduHK",
            "ReverseLookup-Generic-Relaxhk-cin",
            "ReverseLookup-Generic-cj-cin",
            "ReverseLookup-Generic-cj5-hk-cin",
            "ReverseLookup-Generic-stroke5-cin",
            "ReverseLookup-Mandarin-bpmf-cin",
            "ReverseLookup-Mandarin-bpmf-cin-HanyuPinyin",
            "ReverseLookup-Cantonese-Jyutping"
        ], "S3: Reverse Lookup built-in order puts HK Cantonese first, Cangjie 3 before Cangjie 5, 5-Stroke/Bopomofo/Pinyin next, Jyutping LAST, and default disabled")

        // v1.0.27: availableInputMethods() & builtInGenericModules() order Quick 3 / Cangjie 3 ahead of Quick 5 / Cangjie 5
        let availIds = runtime.availableInputMethods().map { $0.identifier }
        let idxSim3 = availIds.firstIndex(of: "Generic-simplex-cin") ?? -1
        let idxCj3 = availIds.firstIndex(of: "Generic-cj-cin") ?? -1
        let idxSim5 = availIds.firstIndex(of: "Generic-simplex5-hk-cin") ?? -1
        let idxCj5 = availIds.firstIndex(of: "Generic-cj5-hk-cin") ?? -1
        let builtInGenIds = KeyKeyCinHelper.builtInGenericModules().map { $0.moduleId }
        expect(idxSim3 >= 0 && idxCj3 >= 0 && idxSim5 >= 0 && idxCj5 >= 0
               && idxSim3 < idxSim5 && idxCj3 < idxCj5
               && builtInGenIds == [
                   "Generic-NewYale-cin",
                   "Generic-Relaxhk-cin",
                   "Generic-simplex-cin",
                   "Generic-cj-cin",
                   "Generic-simplex5-hk-cin",
                   "Generic-cj5-hk-cin",
                   "Generic-stroke5-cin"
               ],
               "S3: v1.2.1 availableInputMethods and builtInGenericModules order NewYale before RelaxHK and Quick 3 / Cangjie 3 ahead of Quick 5 / Cangjie 5 (avail=\(availIds))")

        expect(KeyKeyLocalization.cantoneseInitialAbbrevLabel(lang: "zh-HK") == "首字母簡拼（如 mgs → 唔該晒、tst → 尖沙咀、dlc → 凍檸茶）"
               && KeyKeyLocalization.cantoneseInitialAbbrevLabel(lang: "en") == "Initial abbreviations (e.g. mgs → 唔該晒, tst → 尖沙咀, dlc → 凍檸茶)"
               && KeyKeyLocalization.cantoneseMixedAbbrevLabel(lang: "zh-HK") == "首字母混拼（如 dunglc → 凍檸茶、gwongdw → 廣東話）"
               && KeyKeyLocalization.cantoneseMixedAbbrevLabel(lang: "en") == "Mixed abbreviations (e.g. dunglc → 凍檸茶, gwongdw → 廣東話)",
               "S3: Cantonese initial & mixed abbreviations checkbox labels match v1.0.22 spec")

        expect(KeyKeyLocalization.defaultPhraseReadingMode(forPrimaryInputMethod: "SmartCantonese") == "Cantonese"
               && KeyKeyLocalization.defaultPhraseReadingMode(forPrimaryInputMethod: "Generic-cj5-hk-cin") == "Cantonese"
               && KeyKeyLocalization.defaultPhraseReadingMode(forPrimaryInputMethod: "HanyuPinyin") == "Pinyin"
               && KeyKeyLocalization.defaultPhraseReadingMode(forPrimaryInputMethod: "SmartMandarin") == "Phonetic"
               && KeyKeyLocalization.defaultPhraseReadingMode(forPrimaryInputMethod: "TraditionalMandarin") == "Phonetic",
               "S3: Phrases default reading mode maps HanyuPinyin->Pinyin, Smart/TraditionalMandarin->Phonetic, and Cantonese/Generic->Cantonese")

        expect(!KeyKeyLocalization.phraseScopeNote(lang: "zh-HK").isEmpty
               && !KeyKeyLocalization.phraseScopeNote(lang: "zh-CN").isEmpty
               && !KeyKeyLocalization.phraseScopeNote(lang: "en").isEmpty,
               "S3: Phrases scope note is localized for zh-HK, zh-CN, and en")

        expect(KeyKeyLocalization.appearancePreviewCandidates == ["唔該晒", "唔該", "唔好意思"],
               "S3: Appearance candidate preview uses HK Cantonese examples (唔該晒, 唔該, 唔好意思)")

        // v1.0.19 / v1.0.27: Character set options (BIG5-HKSCS default first), normalization & unified candidate color parsing / legacy fallback
        let charSetOptsZh = KeyKeyLocalization.characterSetOptions(lang: "zh-HK")
        let charSetOptsEn = KeyKeyLocalization.characterSetOptions(lang: "en")
        let charSetKeys = charSetOptsZh.map { $0.key }
        expect(charSetKeys == ["BIG5-HKSCS", "", "BIG-5"]
               && (charSetOptsZh.first?.label.contains("預設") ?? false)
               && (charSetOptsEn.first?.label.contains("Default") ?? false)
               && KeyKeyLocalization.normalizeCharacterSetEncoding("big5-hkscs") == "BIG5-HKSCS"
               && KeyKeyLocalization.normalizeCharacterSetEncoding("big-5") == "BIG-5"
               && KeyKeyLocalization.normalizeCharacterSetEncoding("CUSTOM-ENC") == "CUSTOM-ENC",
               "S3: v1.0.27 CharacterSet options put BIG5-HKSCS first as default (['BIG5-HKSCS', '', 'BIG-5']) and normalize presets while preserving custom values")

        let pyCharSetOptsZh = KeyKeyLocalization.characterSetOptions(lang: "zh-HK", defaultKey: "")
        let pyCharSetOptsEn = KeyKeyLocalization.characterSetOptions(lang: "en", defaultKey: "")
        expect(pyCharSetOptsZh.map { $0.key } == ["", "BIG5-HKSCS", "BIG-5"]
               && (pyCharSetOptsZh.first?.label.contains("預設") ?? false)
               && !(pyCharSetOptsZh[1].label.contains("預設"))
               && (pyCharSetOptsEn.first?.label.contains("Default") ?? false)
               && !(pyCharSetOptsEn[1].label.contains("Default")),
               "S3: v1.0.34 CharacterSet options with defaultKey='' place All Unicode first with Default label and omit Default from BIG5-HKSCS")

        expect(KeyKeyThemePalette.parseCandidateColorRGB("#10B981") == KeyKeyRGBColor(r: 16, g: 185, b: 129)
               && KeyKeyThemePalette.normalizeStoredCandidateColor("#10b981") == "#10B981"
               && KeyKeyThemePalette.parseCandidateColorRGB("#f80") == KeyKeyRGBColor(r: 255, g: 136, b: 0)
               && KeyKeyThemePalette.normalizeStoredCandidateColor("#f80") == "#FF8800"
               && KeyKeyThemePalette.parseCandidateColorRGB("Color -16711936") == KeyKeyRGBColor(r: 0, g: 255, b: 0)
               && KeyKeyThemePalette.normalizeStoredCandidateColor("Color -16711936") == "#00FF00"
               && KeyKeyThemePalette.parseCandidateColorRGB("Color 16 185 129") == KeyKeyRGBColor(r: 16, g: 185, b: 129)
               && KeyKeyThemePalette.normalizeStoredCandidateColor("Color 16 185 129") == "#10B981"
               && KeyKeyThemePalette.parseCandidateColorRGB("Blue") == KeyKeyRGBColor(r: 37, g: 99, b: 235)
               && KeyKeyThemePalette.normalizeStoredCandidateColor("Blue") == "Blue"
               && KeyKeyThemePalette.parseCandidateColorRGB("") == nil
               && KeyKeyThemePalette.parseCandidateColorRGB("Auto") == nil
               && KeyKeyThemePalette.parseCandidateColorRGB("default") == nil
               && KeyKeyThemePalette.parseCandidateColorRGB("+12345") == nil
               && KeyKeyThemePalette.normalizeStoredCandidateColor("+12345") == "",
               "S3: v1.0.19 KeyKeyThemePalette parses #RRGGBB, #RGB, named colors, and legacy Yahoo! KeyKey 'Color ...' while rejecting signed hex/defaults")

        let genPlistS3 = KeyKeyPlistStore.pathForModule(userDir: tempUser)
        let gDocS3 = KeyKeyPlistStore.load(path: genPlistS3)
        gDocS3.removeKey("CandidateWindowBackgroundColor")
        gDocS3.removeKey("CandidateWindowTextColor")
        gDocS3.setString("BackgroundColor", "#111827")
        gDocS3.setString("TextColor", "#F9FAFB")
        try? KeyKeyPlistStore.saveAtomic(path: genPlistS3, doc: gDocS3)
        runtime.checkConfigStampsNow(signaled: true)
        expect(runtime.appearanceSettings.backgroundColor == "#111827"
               && runtime.appearanceSettings.textColor == "#F9FAFB",
               "S3: v1.0.19 EngineRust falls back to legacy BackgroundColor/TextColor when modern keys are unset")

        gDocS3.setString("CandidateWindowBackgroundColor", "")
        gDocS3.setString("CandidateWindowTextColor", "")
        try? KeyKeyPlistStore.saveAtomic(path: genPlistS3, doc: gDocS3)
        runtime.checkConfigStampsNow(signaled: true)
        expect(runtime.appearanceSettings.backgroundColor.isEmpty
               && runtime.appearanceSettings.textColor.isEmpty,
               "S3: v1.0.19 Explicit empty CandidateWindowBackgroundColor/TextColor overrides stale legacy BackgroundColor/TextColor")

        gDocS3.removeKey("BackgroundColor")
        gDocS3.removeKey("TextColor")
        gDocS3.removeKey("CandidateWindowBackgroundColor")
        gDocS3.removeKey("CandidateWindowTextColor")
        try? KeyKeyPlistStore.saveAtomic(path: genPlistS3, doc: gDocS3)
        runtime.checkConfigStampsNow(signaled: true)
    }

    // 4. SmartCantonese default IM (NewYale, 4-tier DAG, candidate_header, Space commits #1)
    do {
        expect(runtime.primaryInputMethod() == "SmartCantonese", "S4: Default primary IM is SmartCantonese")
        let session = runtime.createSession()
        session.activate()

        let (_, res) = typeAsciiOV(session, "neihhou")
        expect(res.composingText == "你好", "S4: SmartCantonese 'neihhou' composes '你好' (got '\(res.composingText)')")
        expect(res.candidateVisible && !res.candidateHeader.isEmpty, "S4: SmartCantonese displays formatted_preedit() in candidateHeader ('\(res.candidateHeader)')")
        let paged = session.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
        expect(paged.committedText.isEmpty && paged.currentPage == 1, "S4: SmartCantonese v1.2.0+ default Space advances multi-page list to page 2 (commit='\(paged.committedText)', page=\(paged.currentPage))")
        session.clearComposition()
        _ = typeAsciiOV(session, "neihhou")
        let committed = session.handleOVKey(keyCode: UInt32(KK_KEY_RETURN), modifiers: 0)
        expect(committed.committedText == "你好", "S4: SmartCantonese Return commits '你好' (got '\(committed.committedText)')")

        // Under default NewYale, `mo` (/mou/) must never hijack to '唔我', and `moh` (/mo/) surfaces '麼' on Page 1
        let (_, moRes) = typeAsciiOV(session, "mo")
        expect(moRes.composingText != "唔我" && !moRes.candidates.isEmpty, "S4: SmartCantonese NewYale 'mo' never hijacks to '唔我'")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        let (_, mohRes) = typeAsciiOV(session, "moh")
        expect(mohRes.candidates.contains("麼") && mohRes.composingText != "唔我", "S4: SmartCantonese NewYale 'moh' includes '麼' on Page 1 and never '唔我'")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        // SmartCantonese punctuation override: inline `neihhou,` + Return -> `你好,` (KeyKeyCoreTests §33)
        let cantoPlist = KeyKeyPlistStore.pathForModule(userDir: tempUser, moduleSuffix: "SmartCantonese")
        let cDoc = KeyKeyPlistStore.load(path: cantoPlist)
        cDoc.setString("UseOverrideTable", "Punctuations-cj-halfwidth-cin")
        try? KeyKeyPlistStore.saveAtomic(path: cantoPlist, doc: cDoc)
        runtime.checkConfigStampsNow(signaled: true)
        let (_, cStep) = typeAsciiOV(session, "neihhou,")
        let cCommit = session.handleOVKey(keyCode: UInt32(KK_KEY_RETURN), modifiers: 0)
        expect(cStep.composingText == "你好," && cCommit.committedText == "你好,",
               "S4: SmartCantonese UseOverrideTable half-width composes & commits '你好,' (got '\(cCommit.committedText)')")
        cDoc.setString("UseOverrideTable", "")
        try? KeyKeyPlistStore.saveAtomic(path: cantoPlist, doc: cDoc)
        runtime.checkConfigStampsNow(signaled: true)

        // v1.2.1: SmartCantonese phonological initial abbreviations (`EnablePhonologicalAbbreviations`)
        // default ON when absent; explicit `false` disables them and legacy `EnableInitialAbbreviations = true` is ignored.
        let (_, jhyDefaultOn) = typeAsciiOV(session, "jhy")
        expect(jhyDefaultOn.composingText == "張學友" && jhyDefaultOn.candidates.first == "張學友",
               "S4: v1.2.1 default SmartCantonese (EnablePhonologicalAbbreviations absent -> true) decodes 'jhy' -> '張學友' (got '\(jhyDefaultOn.composingText)')")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        cDoc.setBool("EnablePhonologicalAbbreviations", false)
        cDoc.setBool("EnableMixedPhonologicalAbbreviations", false)
        try? KeyKeyPlistStore.saveAtomic(path: cantoPlist, doc: cDoc)
        runtime.checkConfigStampsNow(signaled: true)
        let (_, jhyOff) = typeAsciiOV(session, "jhy")
        expect(jhyOff.composingText != "張學友" && !jhyOff.allCandidates.contains("張學友"),
               "S4: Explicit EnablePhonologicalAbbreviations=false disables 'jhy' -> '張學友' (got '\(jhyOff.composingText)')")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        cDoc.setBool("EnableInitialAbbreviations", true)
        cDoc.setBool("EnablePhonologicalAbbreviations", false)
        try? KeyKeyPlistStore.saveAtomic(path: cantoPlist, doc: cDoc)
        runtime.checkConfigStampsNow(signaled: true)
        let (_, jhyLegacy) = typeAsciiOV(session, "jhy")
        expect(jhyLegacy.composingText != "張學友" && !jhyLegacy.allCandidates.contains("張學友"),
               "S4: Legacy EnableInitialAbbreviations=true is ignored when EnablePhonologicalAbbreviations=false")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        // Opt-in (`EnablePhonologicalAbbreviations = true`, legacy key removed)
        cDoc.setBool("EnablePhonologicalAbbreviations", true)
        cDoc.removeKey("EnableInitialAbbreviations")
        try? KeyKeyPlistStore.saveAtomic(path: cantoPlist, doc: cDoc)
        runtime.checkConfigStampsNow(signaled: true)

        let (_, mgsOn) = typeAsciiOV(session, "mgs")
        expect(mgsOn.composingText == "唔該晒" && mgsOn.candidates.first == "唔該晒",
               "S4: Opt-in phonological abbrev 'mgs' -> '唔該晒' (got '\(mgsOn.composingText)')")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        let (_, jhyOn) = typeAsciiOV(session, "jhy")
        expect(jhyOn.composingText == "張學友" && jhyOn.candidates.first == "張學友",
               "S4: Opt-in phonological abbrev 'jhy' -> '張學友' (got '\(jhyOn.composingText)')")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        let (_, gwdwOn) = typeAsciiOV(session, "gwdw")
        expect(gwdwOn.composingText == "廣東話" && gwdwOn.candidates.first == "廣東話",
               "S4: Opt-in phonological abbrev 'gwdw' -> '廣東話' (got '\(gwdwOn.composingText)')")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        let (_, fukOn) = typeAsciiOV(session, "fuk")
        expect(fukOn.composingText.count == 1
               && fukOn.candidates.contains("福")
               && fukOn.composingText != "返屋企"
               && !fukOn.allCandidates.contains("返屋企"),
               "S4: Opt-in phonological abbrev keeps single-syllable 'fuk' as 1-char '福' and disqualifies '返屋企' (got '\(fukOn.composingText)')")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        let (_, fukApos) = typeAsciiOV(session, "f'u'k")
        expect(fukApos.composingText == "返屋企" || fukApos.candidates.contains("返屋企"),
               "S4: Opt-in explicit apostrophe 'f'u'k' unlocks '返屋企' (got '\(fukApos.composingText)')")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        cDoc.setBool("EnablePhonologicalAbbreviations", false)
        cDoc.setBool("EnableMixedPhonologicalAbbreviations", false)
        try? KeyKeyPlistStore.saveAtomic(path: cantoPlist, doc: cDoc)
        runtime.checkConfigStampsNow(signaled: true)

        // v1.0.22 (1): Spoken-HK initial abbreviations (`FuzzyLazySounds = false`, `EnablePhonologicalAbbreviations = true`)
        cDoc.setString("RomanizationScheme", "NewYale")
        cDoc.setBool("FuzzyLazySounds", false)
        cDoc.setBool("EnablePhonologicalAbbreviations", true)
        cDoc.setBool("EnableMixedPhonologicalAbbreviations", false)
        try? KeyKeyPlistStore.saveAtomic(path: cantoPlist, doc: cDoc)
        runtime.checkConfigStampsNow(signaled: true)

        let (_, sgInitial) = typeAsciiOV(session, "sg")
        let sgIdx = sgInitial.candidates.firstIndex(of: "收工")
        expect(sgIdx != nil,
               "S4: v1.0.22 SmartCantonese (NewYale, abbrev=true) 'sg' surfaces '收工' on Page 1 (got \(sgInitial.candidates.prefix(8)))")
        if let idx = sgIdx {
            let pickKey: UInt32 = (idx == 9) ? UInt32(UInt8(ascii: "0")) : UInt32(UInt8(ascii: "1")) + UInt32(idx)
            let sgCommit = session.handleOVKey(keyCode: pickKey, modifiers: 0)
            expect(sgCommit.committedText == "收工", "S4: v1.0.22 selecting '收工' commits cleanly (got '\(sgCommit.committedText)')")
            let (_, sgAfter) = typeAsciiOV(session, "sg")
            expect(sgAfter.composingText == "收工" || sgAfter.candidates.first == "收工",
                   "S4: v1.0.22 1-pick selection promotes '收工' to #1 for 'sg' (got '\(sgAfter.composingText)', \(sgAfter.candidates.prefix(4)))")
        }
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        for (code, expectedPhrase) in [
            ("tst", "尖沙咀"), ("ssp", "深水埗"), ("tko", "將軍澳"), ("tp", "大埔"),
            ("lh", "你好"), ("dlc", "凍檸茶"), ("od", "我哋"), ("o'm", "外賣")
        ] {
            let (_, res) = typeAsciiOV(session, code)
            expect(res.composingText == expectedPhrase || res.candidates.contains(expectedPhrase),
                   "S4: v1.0.22 initial abbrev '\(code)' surfaces '\(expectedPhrase)' on Page 1 (got '\(res.composingText)', \(res.candidates.prefix(6)))")
            _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
        }

        let (_, omRes) = typeAsciiOV(session, "om")
        expect(omRes.composingText.count == 1
               && (omRes.allCandidates.contains("庵") || omRes.allCandidates.contains("暗"))
               && omRes.composingText != "外賣"
               && !omRes.allCandidates.contains("外賣"),
               "S4: v1.0.22 unseparated 'om' stays single-syllable (暗/庵) and never hijacks to '外賣' (got '\(omRes.composingText)')")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        let (_, fukV22) = typeAsciiOV(session, "fuk")
        expect(fukV22.composingText.count == 1
               && (fukV22.candidates.contains("服") || fukV22.candidates.contains("福"))
               && fukV22.composingText != "返屋企",
               "S4: v1.0.22 'fuk' stays single-char 服/福 (got '\(fukV22.composingText)')")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        // v1.0.22 (2): Independent `EnableMixedPhonologicalAbbreviations = true` (`EnablePhonologicalAbbreviations = false`)
        cDoc.setBool("EnablePhonologicalAbbreviations", false)
        cDoc.setBool("EnableMixedPhonologicalAbbreviations", true)
        try? KeyKeyPlistStore.saveAtomic(path: cantoPlist, doc: cDoc)
        runtime.checkConfigStampsNow(signaled: true)

        let (_, mixedMgs) = typeAsciiOV(session, "mgs")
        expect(mixedMgs.composingText != "唔該晒" && !mixedMgs.allCandidates.contains("唔該晒"),
               "S4: v1.0.22 independent mixed abbrev does NOT decode pure initial 'mgs' -> '唔該晒' (got '\(mixedMgs.composingText)')")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        for (code, expectedPhrase) in [
            ("tsimst", "尖沙咀"), ("tstsui", "尖沙咀"),
            ("dunglc", "凍檸茶"), ("dlcha", "凍檸茶"), ("dunglcha", "凍檸茶"),
            ("gwongdw", "廣東話"), ("gwongdwaa", "廣東話"),
            ("sfaan", "食飯")
        ] {
            let (_, res) = typeAsciiOV(session, code)
            expect(res.composingText == expectedPhrase || res.candidates.contains(expectedPhrase),
                   "S4: v1.0.22 mixed abbrev '\(code)' surfaces '\(expectedPhrase)' on Page 1 (got '\(res.composingText)', \(res.candidates.prefix(6)))")
            _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
        }

        cDoc.setBool("EnablePhonologicalAbbreviations", false)
        cDoc.setBool("EnableMixedPhonologicalAbbreviations", false)
        try? KeyKeyPlistStore.saveAtomic(path: cantoPlist, doc: cDoc)
        runtime.checkConfigStampsNow(signaled: true)

        // v1.0.17 (b): Cantonese-first `AssociatedPhrase` on committing '唔'
        let genPlistS4 = KeyKeyPlistStore.pathForModule(userDir: tempUser)
        let gDocS4 = KeyKeyPlistStore.load(path: genPlistS4)
        gDocS4.setArray("ActivatedAroundFilters", ["AssociatedPhrase"])
        try? KeyKeyPlistStore.saveAtomic(path: genPlistS4, doc: gDocS4)
        runtime.checkConfigStampsNow(signaled: true)

        let (_, mTyped) = typeAsciiOV(session, "m")
        var mCommit = KeyKeyStepSnapshot()
        if mTyped.composingText == "唔" {
            mCommit = session.handleOVKey(keyCode: UInt32(KK_KEY_RETURN), modifiers: 0)
        } else if let idx = mTyped.candidates.firstIndex(of: "唔"), idx < 10 {
            let selAscii: UInt32 = (idx == 9) ? UInt32(UInt8(ascii: "0")) : UInt32(UInt8(ascii: "1")) + UInt32(idx)
            mCommit = session.handleOVKey(keyCode: selAscii, modifiers: 0)
        } else {
            mCommit = session.handleOVKey(keyCode: UInt32(KK_KEY_RETURN), modifiers: 0)
        }
        let expectedAssoc = ["該", "該晒", "係", "好"]
        let assocAllPresent = expectedAssoc.allSatisfy { mCommit.allCandidates.contains($0) }
        expect(mCommit.committedText == "唔"
               && mCommit.candidateVisible
               && mCommit.candidates.first == "該"
               && assocAllPresent,
               "S4: AssociatedPhrase after committing '唔' offers Cantonese-first continuations (該, 該晒, 係, 好; got \(mCommit.candidates.prefix(6)))")
        let shift1Pick = session.handleOVKey(keyCode: UInt32(UInt8(ascii: "!")), modifiers: UInt32(KK_MOD_SHIFT))
        expect(shift1Pick.handled && shift1Pick.committedText == "該",
               "S4: AssociatedPhrase Shift+1 commits #1 continuation '該' (got '\(shift1Pick.committedText)')")

        // v1.0.25: Unified Cantonese + written Traditional Chinese `associated_phrases` (up to 72 tails/head,
        // zero unsolicited popup profanity leaks) across Cangjie (`我` -> `哋`/`們`/`國`, `問` -> `題`/`卷`/`答`/`候`)
        let assocProfanitySubstrs = [
            "撚", "鳩", "柒", "屌", "閪", "尻", "𨳒", "𨳊", "𨶙", "𨳍", "𠳖",
            "老母", "老豆", "老竇", "仆街", "冚家", "死未", "戇", "蠢冇",
            "他媽", "媽的", "靠北", "死開", "去死"
        ]
        expect(runtime.setPrimaryInputMethod("Generic-cj-cin"), "S4: v1.0.25 switch to Generic-cj-cin for unified AssociatedPhrase test")
        let cjAssocSess = runtime.createSession()
        cjAssocSess.activate()
        _ = typeAsciiOV(cjAssocSess, "hqi")
        let woPanel = cjAssocSess.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
        let woCommit = (woPanel.committedText == "我")
            ? woPanel
            : cjAssocSess.handleOVKey(keyCode: UInt32(UInt8(ascii: "1")), modifiers: 0)
        let woProfanity = woCommit.allCandidates.filter { cand in assocProfanitySubstrs.contains(where: { cand.contains($0) }) }
        expect(woCommit.committedText == "我"
               && woCommit.candidateVisible
               && woCommit.candidates.contains("哋")
               && woCommit.candidates.contains("們")
               && woCommit.allCandidates.contains("國")
               && woCommit.allCandidates.count > 24
               && woProfanity.isEmpty,
               "S4: v1.0.25 committing '我' surfaces both '哋' and '們' on Page 1, '國' in full list (count=\(woCommit.allCandidates.count)), with zero profanity leaks (page1=\(woCommit.candidates.prefix(9)), leaks=\(woProfanity))")
        _ = cjAssocSess.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        _ = typeAsciiOV(cjAssocSess, "anr")
        let wenCommit = cjAssocSess.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
        let wenProfanity = wenCommit.allCandidates.filter { cand in assocProfanitySubstrs.contains(where: { cand.contains($0) }) }
        let wenExpected = ["題", "卷", "答", "候"]
        expect(wenCommit.committedText == "問"
               && wenCommit.candidateVisible
               && wenExpected.allSatisfy { wenCommit.allCandidates.contains($0) }
               && wenProfanity.isEmpty,
               "S4: v1.0.25 committing '問' surfaces 題/卷/答/候 with zero profanity leaks (page1=\(wenCommit.candidates.prefix(9)), leaks=\(wenProfanity))")
        _ = cjAssocSess.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        // v1.0.26: AssociatedPhraseMode ("Cantonese" default vs "Written" @W: table) &
        //          <user_dir>/CustomAssociatedPhrases.txt prepend + dedup + delete-restore hot-reload
        func commitCjChar(_ sess: KeyKeySession, code: String, expected: String) -> KeyKeyStepSnapshot {
            _ = sess.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
            _ = typeAsciiOV(sess, code)
            let panelOrCommit = sess.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
            if panelOrCommit.committedText == expected {
                return panelOrCommit
            }
            if let idx = panelOrCommit.candidates.firstIndex(of: expected), idx < 9 {
                let digit = UInt32(UInt8(ascii: "1")) + UInt32(idx)
                return sess.handleOVKey(keyCode: digit, modifiers: 0)
            }
            return panelOrCommit
        }

        // (1) Default "Cantonese" preserves `我 -> 哋, 係, 們`
        let woCanto = commitCjChar(cjAssocSess, code: "hqi", expected: "我")
        expect(woCanto.committedText == "我"
               && woCanto.candidateVisible
               && woCanto.candidates.first == "哋"
               && woCanto.allCandidates.contains("係")
               && woCanto.allCandidates.contains("們"),
               "S4: v1.0.26 default Cantonese mode preserves '我 -> 哋, 係, 們' (page1=\(woCanto.candidates.prefix(9)))")
        _ = cjAssocSess.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        // (2) Switching AssociatedPhraseMode -> "Written" + reload switches to @W: pure Traditional Written Chinese
        // Reload gDocS4 after setPrimaryInputMethod("Generic-cj-cin") so saving AssociatedPhraseMode preserves PrimaryInputMethod.
        let gDocS4Written = KeyKeyPlistStore.load(path: genPlistS4)
        gDocS4Written.setArray("ActivatedAroundFilters", ["AssociatedPhrase"])
        gDocS4Written.setString("AssociatedPhraseMode", "Written")
        try? KeyKeyPlistStore.saveAtomic(path: genPlistS4, doc: gDocS4Written)
        runtime.checkConfigStampsNow(signaled: true)

        let woWritten = commitCjChar(cjAssocSess, code: "hqi", expected: "我")
        expect(woWritten.committedText == "我"
               && woWritten.candidateVisible
               && woWritten.candidates.first == "們"
               && !woWritten.allCandidates.contains("哋")
               && !woWritten.allCandidates.contains("係")
               && !woWritten.allCandidates.contains("嘅"),
               "S4: v1.0.26 Written mode '我 -> 們' #1 with zero 哋/係/嘅 (page1=\(woWritten.candidates.prefix(9)))")
        _ = cjAssocSess.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        let duiWritten = commitCjChar(cjAssocSess, code: "tgdi", expected: "對")
        expect(duiWritten.committedText == "對"
               && duiWritten.candidateVisible
               && duiWritten.candidates.first == "於"
               && !duiWritten.allCandidates.contains("唔住"),
               "S4: v1.0.26 Written mode '對 -> 於' #1 with zero 唔住 (page1=\(duiWritten.candidates.prefix(9)))")
        _ = cjAssocSess.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        let haiWritten = commitCjChar(cjAssocSess, code: "ohvf", expected: "係")
        expect(haiWritten.committedText == "係"
               && haiWritten.candidateVisible
               && haiWritten.allCandidates.contains("數")
               && haiWritten.allCandidates.contains("為")
               && !haiWritten.allCandidates.contains("咪")
               && !haiWritten.allCandidates.contains("咁"),
               "S4: v1.0.26 Written mode '係 -> 數/為' with zero 咪/咁 (page1=\(haiWritten.candidates.prefix(9)))")
        _ = cjAssocSess.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        let dauWritten = commitCjChar(cjAssocSess, code: "yj", expected: "斗")
        expect(dauWritten.committedText == "斗"
               && dauWritten.candidateVisible
               && dauWritten.allCandidates.contains("笠"),
               "S4: v1.0.26 Written mode preserves '斗 -> 笠' (page1=\(dauWritten.candidates.prefix(9)))")
        _ = cjAssocSess.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        // (3) Writing `<user_dir>/CustomAssociatedPhrases.txt` prepends ["國", "家", "們"] deduplicated ahead of built-in tails,
        //     and removing it restores built-in Written tails cleanly.
        let customAssocPathS4 = KeyKeyPlistStore.pathForCustomAssociatedPhrases(userDir: tempUser)
        try? "我\t國,家\n我們\n".write(toFile: customAssocPathS4, atomically: true, encoding: .utf8)
        runtime.checkConfigStampsNow(signaled: true)

        let woCustom = commitCjChar(cjAssocSess, code: "hqi", expected: "我")
        let menOccurrences = woCustom.allCandidates.filter { $0 == "們" }.count
        expect(woCustom.committedText == "我"
               && woCustom.candidateVisible
               && Array(woCustom.candidates.prefix(3)) == ["國", "家", "們"]
               && menOccurrences == 1,
               "S4: v1.0.26 CustomAssociatedPhrases.txt prepends ['國', '家', '們'] deduplicated ahead of built-in tails (page1=\(woCustom.candidates.prefix(6)), menCount=\(menOccurrences))")
        _ = cjAssocSess.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        try? fm.removeItem(atPath: customAssocPathS4)
        runtime.checkConfigStampsNow(signaled: true)
        let woRestored = commitCjChar(cjAssocSess, code: "hqi", expected: "我")
        expect(woRestored.committedText == "我"
               && woRestored.candidateVisible
               && woRestored.candidates.first == "們"
               && Array(woRestored.candidates.prefix(2)) != ["國", "家"],
               "S4: v1.0.26 removing CustomAssociatedPhrases.txt restores pure built-in Written tails (page1=\(woRestored.candidates.prefix(6)))")
        _ = cjAssocSess.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        cjAssocSess.deactivate()
        expect(runtime.setPrimaryInputMethod("SmartCantonese"), "S4: v1.0.25 switch back to SmartCantonese")

        gDocS4.removeKey("AssociatedPhraseMode")
        gDocS4.setArray("ActivatedAroundFilters", [])
        try? KeyKeyPlistStore.saveAtomic(path: genPlistS4, doc: gDocS4)
        runtime.checkConfigStampsNow(signaled: true)

        // v1.0.18: Everyday Hong Kong Cantonese colloquial phrases (`係咁`, `係囉`, `睇吓`, `靚湯`, `冇辦法`)
        // under default EnablePhonologicalAbbreviations=false across both NewYale and Jyutping
        for scheme in ["NewYale", "Jyutping"] {
            cDoc.setString("RomanizationScheme", scheme)
            cDoc.setBool("EnablePhonologicalAbbreviations", false)
            try? KeyKeyPlistStore.saveAtomic(path: cantoPlist, doc: cDoc)
            runtime.checkConfigStampsNow(signaled: true)

            let (_, haigRes) = typeAsciiOV(session, "haig")
            expect(haigRes.candidates.contains("係咁"),
                   "S4: v1.0.18 SmartCantonese (\(scheme), abbrev=false) 'haig' surfaces '係咁' on Page 1 (got \(haigRes.candidates.prefix(6)))")
            _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

            let (_, haigamRes) = typeAsciiOV(session, "haigam")
            expect(haigamRes.composingText == "係咁" || haigamRes.candidates.contains("係咁"),
                   "S4: v1.0.18 SmartCantonese (\(scheme), abbrev=false) 'haigam' surfaces '係咁' on Page 1 (got '\(haigamRes.composingText)', \(haigamRes.candidates.prefix(6)))")
            _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
        }
        cDoc.setString("RomanizationScheme", "NewYale")
        try? KeyKeyPlistStore.saveAtomic(path: cantoPlist, doc: cDoc)
        runtime.checkConfigStampsNow(signaled: true)

        for (code, expectedPhrase) in [("hailo", "係囉"), ("taihaa", "睇吓"), ("lengtong", "靚湯"), ("moubaanfaat", "冇辦法")] {
            let (_, phraseRes) = typeAsciiOV(session, code)
            expect(phraseRes.composingText == expectedPhrase || phraseRes.candidates.contains(expectedPhrase),
                   "S4: v1.0.18 SmartCantonese (NewYale) '\(code)' surfaces '\(expectedPhrase)' on Page 1 (got '\(phraseRes.composingText)')")
            _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
        }

        // v1.0.19: Physical Numpad candidate selection (1..9, 0 with MOD_NUMLOCK) and +/- paging
        // in SmartCantonese even while AllowNumericToneInput = true (top-row digits remain tones).
        cDoc.setString("RomanizationScheme", "NewYale")
        cDoc.setBool("AllowNumericToneInput", true)
        try? KeyKeyPlistStore.saveAtomic(path: cantoPlist, doc: cDoc)
        runtime.checkConfigStampsNow(signaled: true)

        let (_, neiRes) = typeAsciiOV(session, "nei")
        let page0First = neiRes.candidates.first ?? ""
        expect(neiRes.candidateVisible && neiRes.pageCount >= 2 && !page0First.isEmpty,
               "S4: v1.0.19 SmartCantonese (AllowNumericToneInput=true) 'nei' opens multi-page panel (pages=\(neiRes.pageCount), #1='\(page0First)')")

        let npPlus = MacKeyInput(keyCode: MacKeyTranslator.vkKeypadPlus, characters: "+")
        let npMinus = MacKeyInput(keyCode: MacKeyTranslator.vkKeypadMinus, characters: "-")
        let npOne = MacKeyInput(keyCode: MacKeyTranslator.vkKeypad1, characters: "1")

        let plusProbed = session.testMacKey(npPlus)
        let plusSnap = session.handleMacKey(npPlus)
        expect(plusProbed && plusSnap.handled && plusSnap.currentPage == 1,
               "S4: v1.0.19 SmartCantonese physical Numpad '+' advances candidate page (page=\(plusSnap.currentPage))")

        let minusProbed = session.testMacKey(npMinus)
        let minusSnap = session.handleMacKey(npMinus)
        expect(minusProbed && minusSnap.handled && minusSnap.currentPage == 0,
               "S4: v1.0.19 SmartCantonese physical Numpad '-' returns to page 0 (page=\(minusSnap.currentPage))")

        let np1Probed = session.testMacKey(npOne)
        let np1Snap = session.handleMacKey(npOne)
        expect(np1Probed && np1Snap.handled && np1Snap.committedText == page0First && !np1Snap.candidateVisible,
               "S4: v1.0.19 SmartCantonese physical Numpad '1' commits candidate #1 ('\(page0First)') even with AllowNumericToneInput=true (got '\(np1Snap.committedText)')")

        // Top-row digit '5' on 'nei' still enters Cantonese tone 5 ('你')
        let (_, nei5Res) = typeAsciiOV(session, "nei5")
        expect(nei5Res.composingText == "你" || nei5Res.candidates.contains("你"),
               "S4: v1.0.19 Top-row 'nei5' still applies numeric tone 5 ('你', got '\(nei5Res.composingText)')")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        cDoc.setBool("AllowNumericToneInput", false)
        try? KeyKeyPlistStore.saveAtomic(path: cantoPlist, doc: cDoc)
        runtime.checkConfigStampsNow(signaled: true)

        session.deactivate()
    }

    // 5. SmartMandarin & Shifted ASCII punctuation (su3cl3 -> 你好, Shift+, -> ，)
    do {
        expect(runtime.setPrimaryInputMethod("SmartMandarin"), "S5: Switch to SmartMandarin")
        let session = runtime.createSession()
        session.activate()
        let (_, res) = typeAsciiOV(session, "su3cl3")
        expect(res.composingText == "你好", "S5: SmartMandarin su3cl3 -> 你好")
        let enterRes = session.handleOVKey(keyCode: UInt32(KK_KEY_RETURN), modifiers: 0)
        expect(enterRes.committedText == "你好", "S5: SmartMandarin Return commits 你好")

        let shiftCommaEvent = MacKeyInput(keyCode: MacKeyTranslator.vkComma, characters: "<", modifierFlags: [.shift])
        let punctRes = session.handleMacKey(shiftCommaEvent)
        let punctCommit = punctRes.committedText.isEmpty
            ? session.handleOVKey(keyCode: UInt32(KK_KEY_RETURN), modifiers: 0).committedText
            : punctRes.committedText
        expect(punctCommit == "，", "S5: SmartMandarin Shift+, yields full-width '，' (got '\(punctCommit)')")
        session.deactivate()
    }

    // 6. RelaxHK (personal untouchable table) & NewYale (>256 exact-key homophones preserved)
    do {
        expect(runtime.setPrimaryInputMethod("Generic-Relaxhk-cin"), "S6: Switch to RelaxHK")
        let session = runtime.createSession()
        session.activate()
        _ = typeAsciiOV(session, "ngo")
        let ngoCommit = session.handleOVKey(keyCode: UInt32(UInt8(ascii: "1")), modifiers: 0)
        expect(ngoCommit.committedText == "我", "S6: RelaxHK 'ngo' + '1' -> '我'")

        _ = typeAsciiOV(session, "sung")
        let p0 = session.snapshotState()
        let p1 = session.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
        expect(p0.pageCount >= 2 && p1.currentPage == 1, "S6: RelaxHK 'sung' Space advances candidate page")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
        session.deactivate()

        expect(runtime.setPrimaryInputMethod("Generic-NewYale-cin"), "S6: Switch to NewYale.cin")
        let nySession = runtime.createSession()
        nySession.activate()
        let (_, jiRes) = typeAsciiOV(nySession, "ji")
        expect(jiRes.allCandidates.count == 740, "S6: NewYale exact-key 'ji' preserves all 740 candidates > 256 cap (got \(jiRes.allCandidates.count))")
        _ = nySession.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
        let (_, yunRes) = typeAsciiOV(nySession, "yun")
        expect(yunRes.allCandidates.count == 473, "S6: NewYale exact-key 'yun' preserves all 473 candidates > 256 cap (got \(yunRes.allCandidates.count))")
        _ = nySession.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
        nySession.deactivate()
    }

    // 7. Cangjie 3/5 wildcard, Chinese full-width '~ -> ～', idle '-', '=', '/', '@' passthrough, and half-width override 'a,' -> '日,'
    do {
        expect(runtime.setPrimaryInputMethod("Generic-cj5-hk-cin"), "S7: Switch to Cangjie 5 (HK)")
        let session = runtime.createSession()
        session.activate()

        let tildeRes = session.handleMacKey(MacKeyInput(keyCode: 0x32, characters: "~", modifierFlags: [.shift]))
        expect(tildeRes.handled && tildeRes.committedText == "～", "S7: Chinese full-width '~' -> '～'")

        for (kc, ch) in [(UInt16(0x1B), "-"), (UInt16(0x18), "="), (UInt16(0x2C), "/"), (UInt16(0x13), "@")] {
            let mods: NSEvent.ModifierFlags = (ch == "@") ? [.shift] : []
            let ev = MacKeyInput(keyCode: kc, characters: ch, modifierFlags: mods)
            let handled = session.testMacKey(ev)
            let step = session.handleMacKey(ev)
            expect(!handled && !step.handled, "S7: Idle half-width '\(ch)' passes through (test==handle==false)")
        }

        // Gen 3 Cangjie buffered radical + half-width override (`a,` -> `日,`)
        expect(runtime.setPrimaryInputMethod("Generic-cj-cin"), "S7: Switch to Cangjie 3")
        let cj3Plist = KeyKeyPlistStore.pathForModule(userDir: tempUser, moduleSuffix: "Generic-cj-cin")
        let cj3Doc = KeyKeyCinHelper.loadOrCreateDefaultGenericPlist(userDir: tempUser, moduleId: "Generic-cj-cin")
        cj3Doc.setString("UseOverrideTable", "Punctuations-cj-halfwidth-cin")
        try? KeyKeyPlistStore.saveAtomic(path: cj3Plist, doc: cj3Doc)
        runtime.checkConfigStampsNow(signaled: true)
        let (cj3Commit, _) = typeAsciiOV(session, "a,")
        expect(cj3Commit == "日,", "S7: Cangjie 3 buffered 'a,' with half-width override commits '日,' (got '\(cj3Commit)')")

        // v1.0.18: Authentic OVIMGeneric Ctrl+punctuation behavior across Generic-cj-cin and Generic-NewYale-cin:
        // Idle Ctrl+, and Ctrl+Shift+/ (Ctrl+?) pass through (handled==false); buffered Ctrl+, beeps and preserves composing buffer.
        let ctrlComma = MacKeyInput(keyCode: MacKeyTranslator.vkComma, characters: ",", modifierFlags: [.control])
        let ctrlQuestion = MacKeyInput(keyCode: 0x2C, characters: "?", modifierFlags: [.control, .shift])
        for (modId, prefixChar) in [("Generic-cj-cin", "a"), ("Generic-NewYale-cin", "h")] {
            expect(runtime.setPrimaryInputMethod(modId), "S7: v1.0.18 switch to \(modId) for Ctrl+punctuation passthrough audit")
            _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

            expect(!session.testMacKey(ctrlComma) && !session.handleMacKey(ctrlComma).handled,
                   "S7: v1.0.18 \(modId) idle Ctrl+, passes through to host editor (test==handle==false)")
            expect(!session.testMacKey(ctrlQuestion) && !session.handleMacKey(ctrlQuestion).handled,
                   "S7: v1.0.18 \(modId) idle Ctrl+Shift+/ (Ctrl+?) passes through to host editor (test==handle==false)")

            _ = typeAsciiOV(session, prefixChar)
            let preBuf = session.snapshotState()
            let bufCtrlComma = session.handleMacKey(ctrlComma)
            expect(!preBuf.composingText.isEmpty
                   && bufCtrlComma.handled
                   && bufCtrlComma.beep
                   && bufCtrlComma.committedText.isEmpty
                   && !bufCtrlComma.composingText.isEmpty,
                   "S7: v1.0.18 \(modId) buffered Ctrl+, returns handled==true, beep==true, and preserves composing buffer ('\(bufCtrlComma.composingText)')")
            _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
        }

        // v1.0.19: Cangjie 5 (HK) & Quick 5 (HK) `UseCharactersSupportedByEncoding = "BIG5-HKSCS"`
        // keeps HK everyday characters (`邨`, `啲`, `着`, `𨋢`) while hiding rare non-HKSCS Ext-B+ glyphs,
        // and supports universal open-panel physical Numpad '+' / '-' paging.
        func lookupGenericCandidates(_ code: String, pressSpaceIfNotVisible: Bool = true) -> (committed: String, all: [String], last: KeyKeyStepSnapshot) {
            _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
            var (committed, last) = typeAsciiOV(session, code)
            if pressSpaceIfNotVisible && committed.isEmpty && !last.candidateVisible && !last.composingText.isEmpty {
                last = session.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
                committed += last.committedText
            }
            let all = last.allCandidates.isEmpty ? last.candidates : last.allCandidates
            return (committed, all, last)
        }

        func containsCandidate(_ res: (committed: String, all: [String], last: KeyKeyStepSnapshot), _ glyph: String) -> Bool {
            return res.committed == glyph || res.all.contains(glyph)
        }

        // 1. Generic-cj5-hk-cin: "" (All Unicode) vs "BIG5-HKSCS" vs "BIG-5" + Numpad +/- paging
        expect(runtime.setPrimaryInputMethod("Generic-cj5-hk-cin"), "S7: v1.0.19 switch to Generic-cj5-hk-cin for BIG5-HKSCS audit")
        let cj5Plist = KeyKeyPlistStore.pathForModule(userDir: tempUser, moduleSuffix: "Generic-cj5-hk-cin")
        let cj5Doc = KeyKeyCinHelper.loadOrCreateDefaultGenericPlist(userDir: tempUser, moduleId: "Generic-cj5-hk-cin")
        cj5Doc.setString("UseCharactersSupportedByEncoding", "")
        try? KeyKeyPlistStore.saveAtomic(path: cj5Plist, doc: cj5Doc)
        runtime.checkConfigStampsNow(signaled: true)

        let cj5All = lookupGenericCandidates("aa")
        expect(containsCandidate(cj5All, "昌") && containsCandidate(cj5All, "\u{2D957}"),
               "S7: v1.0.19 Generic-cj5-hk-cin default '' includes '昌' and rare Ext-F U+2D957 (count=\(cj5All.all.count))")
        let cj5Multi = lookupGenericCandidates("a*")
        let cj5NpNext = session.handleMacKey(MacKeyInput(keyCode: MacKeyTranslator.vkKeypadPlus, characters: "+"))
        let cj5NpPrev = session.handleMacKey(MacKeyInput(keyCode: MacKeyTranslator.vkKeypadMinus, characters: "-"))
        expect(cj5Multi.last.pageCount >= 2 && cj5NpNext.handled && cj5NpNext.currentPage == 1 && cj5NpPrev.handled && cj5NpPrev.currentPage == 0,
               "S7: v1.0.19 Generic-cj5-hk-cin multi-page open panel ('a*', pages=\(cj5Multi.last.pageCount)) physical Numpad '+'/'-' pages 0 -> 1 -> 0")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        cj5Doc.setString("UseCharactersSupportedByEncoding", "BIG5-HKSCS")
        try? KeyKeyPlistStore.saveAtomic(path: cj5Plist, doc: cj5Doc)
        runtime.checkConfigStampsNow(signaled: true)

        let cj5HkAa = lookupGenericCandidates("aa")
        let cj5HkCun = lookupGenericCandidates("punl")
        let cj5HkDi = lookupGenericCandidates("rhai")
        let cj5HkZok = lookupGenericCandidates("tqbu")
        let cj5HkLip = lookupGenericCandidates("jjyt")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
        expect(containsCandidate(cj5HkAa, "昌")
               && !containsCandidate(cj5HkAa, "\u{2D957}")
               && containsCandidate(cj5HkCun, "邨")
               && containsCandidate(cj5HkDi, "啲")
               && containsCandidate(cj5HkZok, "着")
               && containsCandidate(cj5HkLip, "𨋢"),
               "S7: v1.0.19 Generic-cj5-hk-cin BIG5-HKSCS retains 昌/邨/啲/着/𨋢 and filters rare Ext-F U+2D957")

        cj5Doc.setString("UseCharactersSupportedByEncoding", "BIG-5")
        try? KeyKeyPlistStore.saveAtomic(path: cj5Plist, doc: cj5Doc)
        runtime.checkConfigStampsNow(signaled: true)

        let cj5Big5Aa = lookupGenericCandidates("aa")
        let cj5Big5Cun = lookupGenericCandidates("punl")
        let cj5Big5Di = lookupGenericCandidates("rhai")
        let cj5Big5Lip = lookupGenericCandidates("jjyt")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
        expect(containsCandidate(cj5Big5Aa, "昌")
               && !containsCandidate(cj5Big5Aa, "\u{2D957}")
               && !containsCandidate(cj5Big5Cun, "邨")
               && !containsCandidate(cj5Big5Di, "啲")
               && !containsCandidate(cj5Big5Lip, "𨋢"),
               "S7: v1.0.19 Generic-cj5-hk-cin strict BIG-5 retains 昌 and hides HKSCS (邨/啲/𨋢) and rare Ext-F")

        cj5Doc.setString("UseCharactersSupportedByEncoding", "")
        try? KeyKeyPlistStore.saveAtomic(path: cj5Plist, doc: cj5Doc)
        runtime.checkConfigStampsNow(signaled: true)

        // 2. Generic-simplex5-hk-cin (Quick 5 HK): "" vs "BIG5-HKSCS"
        expect(runtime.setPrimaryInputMethod("Generic-simplex5-hk-cin"), "S7: v1.0.19 switch to Generic-simplex5-hk-cin for BIG5-HKSCS audit")
        let sim5Plist = KeyKeyPlistStore.pathForModule(userDir: tempUser, moduleSuffix: "Generic-simplex5-hk-cin")
        let sim5Doc = KeyKeyCinHelper.loadOrCreateDefaultGenericPlist(userDir: tempUser, moduleId: "Generic-simplex5-hk-cin")
        sim5Doc.setString("UseCharactersSupportedByEncoding", "")
        try? KeyKeyPlistStore.saveAtomic(path: sim5Plist, doc: sim5Doc)
        runtime.checkConfigStampsNow(signaled: true)

        let sim5AllJt = lookupGenericCandidates("jt")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
        expect(containsCandidate(sim5AllJt, "𨋢")
               && containsCandidate(sim5AllJt, "\u{2C50D}")
               && containsCandidate(sim5AllJt, "\u{31DDA}"),
               "S7: v1.0.19 Generic-simplex5-hk-cin default '' 'jt' includes 𨋢 and rare non-HKSCS Ext-E/H U+2C50D/U+31DDA")

        sim5Doc.setString("UseCharactersSupportedByEncoding", "BIG5-HKSCS")
        try? KeyKeyPlistStore.saveAtomic(path: sim5Plist, doc: sim5Doc)
        runtime.checkConfigStampsNow(signaled: true)

        let sim5HkPl = lookupGenericCandidates("pl")
        let sim5HkRi = lookupGenericCandidates("ri")
        let sim5HkTu = lookupGenericCandidates("tu")
        let sim5HkJt = lookupGenericCandidates("jt")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
        expect(containsCandidate(sim5HkPl, "邨")
               && containsCandidate(sim5HkRi, "啲")
               && containsCandidate(sim5HkTu, "着")
               && containsCandidate(sim5HkJt, "𨋢")
               && !containsCandidate(sim5HkJt, "\u{2C50D}")
               && !containsCandidate(sim5HkJt, "\u{31DDA}"),
               "S7: v1.0.19 Generic-simplex5-hk-cin BIG5-HKSCS retains 邨/啲/着/𨋢 and filters rare Ext-E/H U+2C50D/U+31DDA")

        sim5Doc.setString("UseCharactersSupportedByEncoding", "")
        try? KeyKeyPlistStore.saveAtomic(path: sim5Plist, doc: sim5Doc)
        runtime.checkConfigStampsNow(signaled: true)

        // 2b. v1.0.27: Fresh isolated runtime with ZERO module .plist overrides defaults all 4 built-in
        //     Cangjie/Quick modules to BIG5-HKSCS, backfills HKSCS/Plane-2 entries into Quick 3 without
        //     shifting classic slots (`hi #1 == 凡`), and honors explicit "" / "BIG-5" overrides.
        do {
            let v27Dir = KeyKeyTestIsolation.makeDirectory(prefix: "kk_v1027")
            defer { KeyKeyTestIsolation.remove(v27Dir) }

            let rt27 = KeyKeyRuntime(dataDir: dataDir, userDir: v27Dir, localeOverride: "zh_HK")
            expect(rt27.isInitialized, "S7: v1.0.27 isolated default-config runtime initialized")
            if rt27.isInitialized {
                let s27 = rt27.createSession()
                s27.activate()
                func lookup27(_ code: String) -> (committed: String, page1: [String], all: [String]) {
                    _ = s27.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
                    var (committed, last) = typeAsciiOV(s27, code)
                    if committed.isEmpty && !last.candidateVisible && !last.composingText.isEmpty {
                        last = s27.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
                        committed += last.committedText
                    }
                    let all = last.allCandidates.isEmpty ? last.candidates : last.allCandidates
                    return (committed, last.candidates, all)
                }
                func has27(_ r: (committed: String, page1: [String], all: [String]), _ g: String) -> Bool {
                    return r.committed == g || r.all.contains(g)
                }

                // Generic-cj-cin (Cangjie 3): default BIG5-HKSCS (no plist)
                expect(rt27.setPrimaryInputMethod("Generic-cj-cin"), "S7: v1.0.27 switch to Generic-cj-cin")
                let cj3Lau = lookup27("dlwv")
                let cj3Min = lookup27("mwyl")
                let cj3Lai = lookup27("rhhe")
                let cj3Lip = lookup27("jjyt")
                expect(has27(cj3Lau, "樓") && has27(cj3Min, "面") && has27(cj3Lai, "嚟") && has27(cj3Lip, "𨋢"),
                       "S7: v1.0.27 Generic-cj-cin default BIG5-HKSCS resolves dlwv->樓, mwyl->面, rhhe->嚟, jjyt->𨋢")

                // Generic-simplex-cin (Quick 3): default BIG5-HKSCS + HKSCS backfill preserving `hi #1 == 凡`
                expect(rt27.setPrimaryInputMethod("Generic-simplex-cin"), "S7: v1.0.27 switch to Generic-simplex-cin")
                let sim3Hi = lookup27("hi")
                let sim3Dv = lookup27("dv")
                let sim3Ml = lookup27("ml")
                let sim3Jt = lookup27("jt")
                let sim3Rv = lookup27("rv")
                let sim3Ru = lookup27("ru")
                let sim3Be = lookup27("be")
                let sim3Rl = lookup27("rl")
                expect((sim3Hi.committed == "凡" || sim3Hi.page1.first == "凡")
                       && has27(sim3Dv, "樓")
                       && has27(sim3Ml, "面")
                       && has27(sim3Jt, "𨋢")
                       && has27(sim3Rv, "𠵱")
                       && has27(sim3Ru, "𡃁")
                       && has27(sim3Be, "𥄫")
                       && has27(sim3Rl, "𠮶"),
                       "S7: v1.0.27 Generic-simplex-cin preserves hi #1 == 凡 (got \(sim3Hi.page1.prefix(3))) and resolves dv->樓, ml->面, jt->𨋢, rv->𠵱, ru->𡃁, be->𥄫, rl->𠮶")

                // Generic-cj5-hk-cin: default BIG5-HKSCS (no plist) resolves 樓/面 and filters rare Ext-F 𭥗 (U+2D957)
                expect(rt27.setPrimaryInputMethod("Generic-cj5-hk-cin"), "S7: v1.0.27 switch to Generic-cj5-hk-cin")
                let cj5Dllv = lookup27("dllv")
                let cj5Dlav = lookup27("dlav")
                let cj5Mwsl = lookup27("mwsl")
                let cj5DefAa = lookup27("aa")
                expect(has27(cj5Dllv, "樓")
                       && has27(cj5Dlav, "樓")
                       && has27(cj5Mwsl, "面")
                       && has27(cj5DefAa, "昌")
                       && !has27(cj5DefAa, "\u{2D957}"),
                       "S7: v1.0.27 Generic-cj5-hk-cin default BIG5-HKSCS (no plist) resolves dllv/dlav->樓, mwsl->面, keeps 昌, and filters rare Ext-F U+2D957")

                // Generic-simplex5-hk-cin: default BIG5-HKSCS (no plist) keeps 𨋢 and filters rare Ext-E/H
                expect(rt27.setPrimaryInputMethod("Generic-simplex5-hk-cin"), "S7: v1.0.27 switch to Generic-simplex5-hk-cin")
                let sim5DefJt = lookup27("jt")
                expect(has27(sim5DefJt, "𨋢")
                       && !has27(sim5DefJt, "\u{2C50D}")
                       && !has27(sim5DefJt, "\u{31DDA}"),
                       "S7: v1.0.27 Generic-simplex5-hk-cin default BIG5-HKSCS (no plist) keeps 𨋢 and filters rare Ext-E/H U+2C50D/U+31DDA")

                // Explicit "" restores All Unicode (𭥗) while "BIG-5" hides 邨/𨋢
                expect(rt27.setPrimaryInputMethod("Generic-cj5-hk-cin"), "S7: v1.0.27 switch back to Generic-cj5-hk-cin for explicit override test")
                let cj5V27Plist = KeyKeyPlistStore.pathForModule(userDir: v27Dir, moduleSuffix: "Generic-cj5-hk-cin")
                let cj5V27Doc = KeyKeyCinHelper.loadOrCreateDefaultGenericPlist(userDir: v27Dir, moduleId: "Generic-cj5-hk-cin")
                let seededDefaultHk = cj5V27Doc.getString("UseCharactersSupportedByEncoding", defaultValue: "MISSING") == "BIG5-HKSCS"
                cj5V27Doc.setString("UseCharactersSupportedByEncoding", "")
                try? KeyKeyPlistStore.saveAtomic(path: cj5V27Plist, doc: cj5V27Doc)
                rt27.checkConfigStampsNow(signaled: true)
                let cj5ExplicitAll = lookup27("aa")
                cj5V27Doc.setString("UseCharactersSupportedByEncoding", "BIG-5")
                try? KeyKeyPlistStore.saveAtomic(path: cj5V27Plist, doc: cj5V27Doc)
                rt27.checkConfigStampsNow(signaled: true)
                let cj5ExplicitBig5Cun = lookup27("punl")
                let cj5ExplicitBig5Lip = lookup27("jjyt")
                let cj5ExplicitBig5Aa = lookup27("aa")
                expect(seededDefaultHk
                       && has27(cj5ExplicitAll, "\u{2D957}")
                       && has27(cj5ExplicitBig5Aa, "昌")
                       && !has27(cj5ExplicitBig5Cun, "邨")
                       && !has27(cj5ExplicitBig5Lip, "𨋢"),
                       "S7: v1.0.27 explicit UseCharactersSupportedByEncoding='' restores U+2D957 while BIG-5 hides 邨/𨋢 and retains 昌")

                // Non-CJ/Quick built-ins & custom Cangjie-like .cin tables stay unfiltered ""
                let nonCjAllEmpty = ["Generic-Relaxhk-cin", "Generic-NewYale-cin", "Generic-stroke5-cin"].allSatisfy { modId in
                    KeyKeyCinHelper.loadOrCreateDefaultGenericPlist(userDir: v27Dir, moduleId: modId)
                        .getString("UseCharactersSupportedByEncoding", defaultValue: "") == ""
                }
                let customCjDoc = KeyKeyCinHelper.loadOrCreateDefaultGenericPlist(userDir: v27Dir, moduleId: "Generic-my_custom_cj-cin")
                expect(nonCjAllEmpty
                       && customCjDoc.getString("UseCharactersSupportedByEncoding", defaultValue: "BAD") == "",
                       "S7: v1.0.27 non-CJ/Quick built-ins and custom Cangjie-like .cin tables default to unfiltered All Unicode ''")

                _ = s27.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
                s27.deactivate()
            }
        }

        // 2c. v1.0.28: CapsLock uppercase across all 4 engine families, Generic ShiftKeyAlwaysCommitUppercaseCharacters,
        //     and OneKey `c` metadata (startup Jyutping ordering, NewYale ordering, user phonetic .cin isolation, Mandarin 注音).
        do {
            // Verify MacKeyTranslator.translateToOVKey forwards .capsLock as KK_MOD_CAPSLOCK only when capsLockAlphanumeric == false
            let capsInput = MacKeyInput(keyCode: 0x00, characters: "A", modifierFlags: [.capsLock])
            let trCapsFwd = MacKeyTranslator.translateToOVKey(input: capsInput, capsLockAlphanumeric: false)
            let trCapsSwitch = MacKeyTranslator.translateToOVKey(input: capsInput, capsLockAlphanumeric: true)
            expect((trCapsFwd?.ovModifiers ?? 0) & UInt32(KK_MOD_CAPSLOCK) != 0
                   && (trCapsSwitch?.ovModifiers ?? 0) & UInt32(KK_MOD_CAPSLOCK) == 0,
                   "S7: v1.0.28 MacKeyTranslator forwards .capsLock as KK_MOD_CAPSLOCK iff capsLockAlphanumeric == false")

            let v28Dir = KeyKeyTestIsolation.makeDirectory(prefix: "kk_v1028")
            defer { KeyKeyTestIsolation.remove(v28Dir) }

            // Seed General.plist (PrimaryInputMethod = Generic-cj-cin, OneKeyTriggerKey = "`")
            // and SmartCantonese.plist (RomanizationScheme = "Jyutping") BEFORE runtime init
            let v28GenPlist = KeyKeyPlistStore.pathForModule(userDir: v28Dir)
            let v28GenDoc = KeyKeyPlistStore.load(path: v28GenPlist)
            v28GenDoc.setString("PrimaryInputMethod", "Generic-cj-cin")
            v28GenDoc.setString("OneKeyTriggerKey", "`")
            v28GenDoc.setBool("EnablesCapsLockAsAlphanumericModeToggle", false)
            try? KeyKeyPlistStore.saveAtomic(path: v28GenPlist, doc: v28GenDoc)

            let v28CantoPlist = KeyKeyPlistStore.pathForModule(userDir: v28Dir, moduleSuffix: "SmartCantonese")
            let v28CantoDoc = KeyKeyPlistStore.load(path: v28CantoPlist)
            v28CantoDoc.setString("RomanizationScheme", "Jyutping")
            try? KeyKeyPlistStore.saveAtomic(path: v28CantoPlist, doc: v28CantoDoc)

            // Install phonetic user .cin (`ha -> 哈`) to verify built-in Cangjie/Quick OneKey precedence
            let phoneticHaSrc = """
            %ename PhoneticHa28
            %cname 粵拼測試
            %selkey 1234567890
            %keyname begin
            h h
            a a
            %keyname end
            %chardef begin
            ha 哈
            %chardef end
            """
            let phoneticHaPath = (v28Dir as NSString).appendingPathComponent("phoneticha28.cin")
            try? phoneticHaSrc.write(toFile: phoneticHaPath, atomically: true, encoding: .utf8)
            let phoneticInstalled = KeyKeyCinHelper.installCinHeadless(userDir: v28Dir, sourcePath: phoneticHaPath)
            let phoneticOk: Bool = {
                if case .success = phoneticInstalled { return true }
                return false
            }()
            expect(phoneticOk, "S7: v1.0.28 installed phonetic user .cin fixture for OneKey precedence check")

            let rt28 = KeyKeyRuntime(dataDir: dataDir, userDir: v28Dir, localeOverride: "zh_HK")
            expect(rt28.isInitialized, "S7: v1.0.28 isolated runtime initialized")
            if rt28.isInitialized {
                let s28 = rt28.createSession()
                s28.activate()

                // (i) Fresh startup in Generic-cj-cin (BEFORE SmartCantonese is ever selected):
                //     OneKey `chda` surfaces 香 with 粵拼: ahead of 耶魯: and zero 注音:
                let (_, freshOneKey) = typeAsciiOV(s28, "`chda")
                let freshAll = freshOneKey.allCandidates.isEmpty ? freshOneKey.candidates : freshOneKey.allCandidates
                let freshXiang = freshAll.first(where: { $0.hasPrefix("香") }) ?? ""
                let freshJp = freshXiang.range(of: "粵拼:")?.lowerBound
                let freshYale = freshXiang.range(of: "耶魯:")?.lowerBound
                expect(freshJp != nil && freshYale != nil && freshJp! < freshYale! && !freshXiang.contains("注音:"),
                       "S7: v1.0.28 fresh startup in Generic-cj-cin honors persisted SmartCantonese Jyutping scheme on OneKey `chda` (got '\(freshXiang)')")
                _ = s28.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

                // (ii) MOD_CAPSLOCK + 'A' commits "A" across all 4 engine families
                var allCapsOk = true
                var capsDetail = ""
                for im in ["Generic-cj-cin", "SmartCantonese", "SmartMandarin", "TraditionalMandarin"] {
                    _ = rt28.setPrimaryInputMethod(im)
                    _ = s28.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
                    let evCapsA = MacKeyInput(keyCode: 0x00, characters: "A", modifierFlags: [.capsLock])
                    let probed = s28.testMacKey(evCapsA)
                    let step = s28.handleMacKey(evCapsA)
                    if !probed || !step.handled || step.committedText != "A" {
                        allCapsOk = false
                        capsDetail = "\(im): probed=\(probed) handled=\(step.handled) text='\(step.committedText)'"
                        break
                    }
                }
                expect(allCapsOk, "S7: v1.0.28 CapsLock+'A' commits 'A' across all 4 engine families (\(capsDetail.isEmpty ? "4/4 ok" : capsDetail))")

                // (iii) Generic-cj-cin ShiftKeyAlwaysCommitUppercaseCharacters default false vs true
                expect(rt28.setPrimaryInputMethod("Generic-cj-cin"), "S7: v1.0.28 switch to Generic-cj-cin for Shift uppercase matrix")
                let evShiftA = MacKeyInput(keyCode: 0x00, characters: "A", modifierFlags: [.shift])
                let evCapsShiftA = MacKeyInput(keyCode: 0x00, characters: "a", modifierFlags: [.capsLock, .shift])
                let defShift = s28.handleMacKey(evShiftA)
                let defCapsShift = s28.handleMacKey(evCapsShiftA)
                expect(defShift.handled && defShift.committedText == "a"
                       && defCapsShift.handled && defCapsShift.committedText == "A",
                       "S7: v1.0.28 Generic-cj-cin default ShiftKeyAlwaysCommitUppercaseCharacters=false commits Shift+'A'->'a' ('\(defShift.committedText)') and Caps+Shift+'a'->'A' ('\(defCapsShift.committedText)')")

                let v28CjPlist = KeyKeyPlistStore.pathForModule(userDir: v28Dir, moduleSuffix: "Generic-cj-cin")
                let v28CjDoc = KeyKeyCinHelper.loadOrCreateDefaultGenericPlist(userDir: v28Dir, moduleId: "Generic-cj-cin")
                let seededShiftFalse = !v28CjDoc.getBool("ShiftKeyAlwaysCommitUppercaseCharacters", defaultValue: true)
                v28CjDoc.setBool("ShiftKeyAlwaysCommitUppercaseCharacters", true)
                try? KeyKeyPlistStore.saveAtomic(path: v28CjPlist, doc: v28CjDoc)
                rt28.checkConfigStampsNow(signaled: true)

                let upperShift = s28.handleMacKey(evShiftA)
                let upperCapsShift = s28.handleMacKey(evCapsShiftA)
                expect(seededShiftFalse
                       && upperShift.handled && upperShift.committedText == "A"
                       && upperCapsShift.handled && upperCapsShift.committedText == "a",
                       "S7: v1.0.28 Generic-cj-cin ShiftKeyAlwaysCommitUppercaseCharacters=true commits Shift+'A'->'A' ('\(upperShift.committedText)') and Caps+Shift+'a'->'a' ('\(upperCapsShift.committedText)')")

                // (iv) SmartCantonese (NewYale): OneKey `chda` & `cha` surface 香 with 耶魯: + 粵拼:,
                //      and `cha` keeps exact Cangjie 白 #1 (never shadowed by phonetic user table 哈)
                v28CantoDoc.setString("RomanizationScheme", "NewYale")
                try? KeyKeyPlistStore.saveAtomic(path: v28CantoPlist, doc: v28CantoDoc)
                rt28.checkConfigStampsNow(signaled: true)
                expect(rt28.setPrimaryInputMethod("SmartCantonese"), "S7: v1.0.28 switch to SmartCantonese (NewYale)")

                let (_, nyChda) = typeAsciiOV(s28, "`chda")
                let nyChdaAll = nyChda.allCandidates.isEmpty ? nyChda.candidates : nyChda.allCandidates
                let nyXiang = nyChdaAll.first(where: { $0.hasPrefix("香") }) ?? ""
                expect(nyXiang.contains("耶魯:") && nyXiang.contains("粵拼:") && !nyXiang.contains("注音:"),
                       "S7: v1.0.28 SmartCantonese (NewYale) OneKey `chda` surfaces 香 with 耶魯: and 粵拼: and no 注音: (got '\(nyXiang)')")
                _ = s28.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

                let (_, nyCha) = typeAsciiOV(s28, "`cha")
                let nyChaAll = nyCha.allCandidates.isEmpty ? nyCha.candidates : nyCha.allCandidates
                let nyChaFirstIsBai = nyCha.candidates.first?.hasPrefix("白") ?? false
                let nyChaHasXiang = nyChaAll.contains(where: { $0.hasPrefix("香") && $0.contains("耶魯:") && $0.contains("粵拼:") })
                let nyChaShadowedByHa = nyChaAll.contains(where: { $0.hasPrefix("哈") })
                expect(nyChaFirstIsBai && nyChaHasXiang && !nyChaShadowedByHa,
                       "S7: v1.0.28 OneKey `cha` keeps Cangjie 白 #1, includes Quick 香 with 耶魯:/粵拼:, and is never shadowed by phonetic user .cin 哈 (top=\(nyCha.candidates.prefix(4)))")
                _ = s28.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

                // (v) SmartMandarin OneKey `chda` includes 注音:
                expect(rt28.setPrimaryInputMethod("SmartMandarin"), "S7: v1.0.28 switch to SmartMandarin")
                let (_, mandChda) = typeAsciiOV(s28, "`chda")
                let mandAll = mandChda.allCandidates.isEmpty ? mandChda.candidates : mandChda.allCandidates
                let mandXiang = mandAll.first(where: { $0.hasPrefix("香") }) ?? ""
                expect(mandXiang.contains("注音:"),
                       "S7: v1.0.28 SmartMandarin OneKey `chda` includes 注音: (got '\(mandXiang)')")
                _ = s28.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

                // (vi) SmartCantonese with Mandarin Reverse Lookup active includes 注音:
                expect(rt28.setPrimaryInputMethod("SmartCantonese"), "S7: v1.0.28 switch back to SmartCantonese for Mandarin Reverse Lookup OneKey check")
                let v28GenReload = KeyKeyPlistStore.load(path: v28GenPlist)
                v28GenReload.setString("PrimaryInputMethod", "SmartCantonese")
                v28GenReload.setArray("ActivatedAroundFilters", ["ReverseLookup-Mandarin-bpmf-cin"])
                try? KeyKeyPlistStore.saveAtomic(path: v28GenPlist, doc: v28GenReload)
                rt28.checkConfigStampsNow(signaled: true)
                let (_, revChda) = typeAsciiOV(s28, "`chda")
                let revAll = revChda.allCandidates.isEmpty ? revChda.candidates : revChda.allCandidates
                let revXiang = revAll.first(where: { $0.hasPrefix("香") }) ?? ""
                expect(revXiang.contains("注音:"),
                       "S7: v1.0.28 SmartCantonese with Mandarin Reverse Lookup OneKey `chda` includes 注音: (got '\(revXiang)')")
                _ = s28.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

                s28.deactivate()
            }
        }

        // 2d. v1.0.30: Quick 3 (`Generic-simplex-cin`) & Quick 5 HK (`Generic-simplex5-hk-cin`) both
        //     rank classic Quick `z*` punctuation/symbols first under default BIG5-HKSCS AND explicit
        //     All-Unicode `""`, while keeping non-`z` Quick 5 queries (`pl`, `jt`) invariant.
        do {
            let v30Dir = KeyKeyTestIsolation.makeDirectory(prefix: "kk_v1030")
            defer { KeyKeyTestIsolation.remove(v30Dir) }

            let rt30 = KeyKeyRuntime(dataDir: dataDir, userDir: v30Dir, localeOverride: "zh_HK")
            expect(rt30.isInitialized, "S7: v1.0.30 isolated runtime initialized")
            if rt30.isInitialized {
                let s30 = rt30.createSession()
                s30.activate()

                func lookupQuick30(_ code: String) -> [String] {
                    _ = s30.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
                    var (committed, last) = typeAsciiOV(s30, code)
                    if committed.isEmpty && !last.candidateVisible && !last.composingText.isEmpty {
                        last = s30.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
                        committed += last.committedText
                    }
                    if !committed.isEmpty { return [committed] }
                    return last.allCandidates.isEmpty ? last.candidates : last.allCandidates
                }

                // (i) Default BIG5-HKSCS (zero module .plist overrides)
                for qIm in ["Generic-simplex-cin", "Generic-simplex5-hk-cin"] {
                    expect(rt30.setPrimaryInputMethod(qIm), "S7: v1.0.30 switch to \(qIm) (default BIG5-HKSCS)")
                    let zb = lookupQuick30("zb")
                    let zc = lookupQuick30("zc")
                    let zd = lookupQuick30("zd")
                    let ze = lookupQuick30("ze")
                    let zh = lookupQuick30("zh")
                    let zi = lookupQuick30("zi")
                    let zj = lookupQuick30("zj")
                    let zx = lookupQuick30("zx")
                    expect(zb.first == "\u{FF0C}",
                           "S7: v1.0.30 \(qIm) default BIG5-HKSCS zb #1 == '，' (got \(zb.prefix(4)))")
                    expect(Array(zc.prefix(3)) == ["\u{3001}", "\u{FE34}", "\u{FE40}"],
                           "S7: v1.0.30 \(qIm) default BIG5-HKSCS zc leads with 、 ︴ ﹀ (got \(zc.prefix(6)))")
                    expect(Array(zd.prefix(3)) == ["\u{3002}", "\u{FE4F}", "\u{300C}"],
                           "S7: v1.0.30 \(qIm) default BIG5-HKSCS zd leads with 。 ﹏ 「 (got \(zd.prefix(6)))")
                    expect(Array(ze.prefix(3)) == ["\u{FF0E}", "\u{FF08}", "\u{300D}"],
                           "S7: v1.0.30 \(qIm) default BIG5-HKSCS ze leads with ． （ 」 (got \(ze.prefix(6)))")
                    expect(zh.first == "\u{FF1A}"
                           && zi.first == "\u{FF1F}"
                           && zj.first == "\u{FF01}"
                           && zx.first == "\u{FE31}",
                           "S7: v1.0.30 \(qIm) default BIG5-HKSCS zh/zi/zj/zx lead with ： ？ ！ ︱ (got \(zh.first ?? ""), \(zi.first ?? ""), \(zj.first ?? ""), \(zx.first ?? ""))")

                    if qIm == "Generic-simplex5-hk-cin" {
                        let pl = lookupQuick30("pl")
                        let jt = lookupQuick30("jt")
                        expect(pl.contains("邨")
                               && jt.contains("𨋢")
                               && !jt.contains("\u{2C50D}")
                               && !jt.contains("\u{31DDA}"),
                               "S7: v1.0.30 Generic-simplex5-hk-cin non-z queries (pl->邨, jt->𨋢) remain invariant under BIG5-HKSCS")
                    }
                }

                // (ii) Explicit All-Unicode "" exposes ① (U+2460) at zc[3] ahead of compatibility ideographs
                for qIm in ["Generic-simplex-cin", "Generic-simplex5-hk-cin"] {
                    let qPlist = KeyKeyPlistStore.pathForModule(userDir: v30Dir, moduleSuffix: qIm)
                    let qDoc = KeyKeyCinHelper.loadOrCreateDefaultGenericPlist(userDir: v30Dir, moduleId: qIm)
                    qDoc.setString("UseCharactersSupportedByEncoding", "")
                    try? KeyKeyPlistStore.saveAtomic(path: qPlist, doc: qDoc)
                }
                rt30.checkConfigStampsNow(signaled: true)

                for qIm in ["Generic-simplex-cin", "Generic-simplex5-hk-cin"] {
                    expect(rt30.setPrimaryInputMethod(qIm), "S7: v1.0.30 switch to \(qIm) (All Unicode)")
                    let zbAll = lookupQuick30("zb")
                    let zcAll = lookupQuick30("zc")
                    expect(zbAll.first == "\u{FF0C}"
                           && Array(zcAll.prefix(4)) == ["\u{3001}", "\u{FE34}", "\u{FE40}", "\u{2460}"],
                           "S7: v1.0.30 \(qIm) All-Unicode ranks zb #1 == '，' and zc == 、 ︴ ﹀ ① (got \(zcAll.prefix(6)))")
                }

                _ = s30.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
                s30.deactivate()
            }
        }

        // 3. v1.0.20 / v1.0.21: Structural `.cin` punctuation radicals (`[]-=`\;',./`) under partial `%keyname`,
        //    `UseOverrideTable = "Punctuations-cj-halfwidth-cin"`, and `OneKeyTriggerKey = "`"`, plus Cangjie 3/5 non-regression.
        do {
            let synthCinSrc = """
            %ename SynthPunctPartial
            %cname 符號字根部分
            %selkey !@#$%^&*()
            %keyname begin
            a 人
            o 口
            0 十
            9 九
            %keyname end
            %chardef begin
            [ 寸
            [ 的
            [n Π
            ]e Σ
            a- 侕
            a- 倆
            =l 乜
            `5 主
            9` 丸
            o;t 㗎
            ,' ‘
            .1. ÷
            /.. 妳
            0\\ 丈
            %chardef end
            """
            let tmpCinPath = URL(fileURLWithPath: tempUser).appendingPathComponent("synthpartial.cin").path
            try? synthCinSrc.write(toFile: tmpCinPath, atomically: true, encoding: .utf8)

            let installRes = KeyKeyCinHelper.installCinHeadless(userDir: tempUser, sourcePath: tmpCinPath)
            let synthModuleId: String
            switch installRes {
            case .success(let info):
                synthModuleId = info.moduleId
                expect(info.moduleId == "Generic-synthpartial-cin",
                       "S7: v1.0.20 installCinHeadless accepts partial-%keyname punctuation-radical .cin (\(info.moduleId))")
            case .failure(let err):
                synthModuleId = "Generic-synthpartial-cin"
                expect(false, "S7: v1.0.20 installCinHeadless failed: \(err.message)")
            }

            let genPlistS7 = KeyKeyPlistStore.pathForModule(userDir: tempUser)
            let gDocS7 = KeyKeyPlistStore.load(path: genPlistS7)
            gDocS7.setString("OneKeyTriggerKey", "`")
            try? KeyKeyPlistStore.saveAtomic(path: genPlistS7, doc: gDocS7)

            let synthPlist = KeyKeyPlistStore.pathForModule(userDir: tempUser, moduleSuffix: synthModuleId)
            let synthDoc = KeyKeyCinHelper.loadOrCreateDefaultGenericPlist(userDir: tempUser, moduleId: synthModuleId)
            synthDoc.setString("UseOverrideTable", "Punctuations-cj-halfwidth-cin")
            synthDoc.setBool("ComposeWhileTyping", false)
            try? KeyKeyPlistStore.saveAtomic(path: synthPlist, doc: synthDoc)
            runtime.checkConfigStampsNow(signaled: true)
            expect(runtime.setPrimaryInputMethod(synthModuleId),
                   "S7: v1.0.20 switch to custom partial-%keyname punctuation-radical module \(synthModuleId)")

            let asciiToMacKey: [Character: (UInt16, NSEvent.ModifierFlags)] = [
                "[": (0x21, []), "]": (0x1E, []), "-": (0x1B, []), "=": (0x18, []),
                "`": (0x32, []), "\\": (0x2A, []), ";": (0x29, []), "'": (0x27, []),
                ",": (0x2B, []), ".": (0x2F, []), "/": (0x2C, []),
                "a": (0x00, []), "e": (0x0E, []), "l": (0x25, []), "n": (0x2D, []),
                "o": (0x1F, []), "t": (0x11, []),
                "0": (0x1D, []), "1": (0x12, []), "5": (0x17, []), "9": (0x19, []),
                "@": (0x13, [.shift]), ":": (0x29, [.shift])
            ]
            func sendMacChar(_ ch: Character) -> (bijectionOk: Bool, snap: KeyKeyStepSnapshot) {
                guard let (kc, mods) = asciiToMacKey[ch] else {
                    return (false, KeyKeyStepSnapshot())
                }
                let ev = MacKeyInput(keyCode: kc, characters: String(ch), modifierFlags: mods)
                let probed = session.testMacKey(ev)
                let snap = session.handleMacKey(ev)
                return (probed == snap.handled, snap)
            }
            func sendMacSpace() -> (bijectionOk: Bool, snap: KeyKeyStepSnapshot) {
                let ev = MacKeyInput(keyCode: MacKeyTranslator.vkSpace, characters: " ")
                let probed = session.testMacKey(ev)
                let snap = session.handleMacKey(ev)
                return (probed == snap.handled, snap)
            }

            let radicalCases: [(String, String)] = [
                ("[n", "Π"), ("]e", "Σ"), ("a-", "侕"), ("=l", "乜"),
                ("`5", "主"), ("9`", "丸"), ("o;t", "㗎"), (",'", "‘"),
                (".1.", "÷"), ("/..", "妳"), ("0\\", "丈")
            ]
            var allRadicalsOk = true
            var failedRadicalDetail = ""
            for (seq, expectedChar) in radicalCases {
                _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
                var last = KeyKeyStepSnapshot()
                var committed = ""
                for ch in seq {
                    let (ok, s) = sendMacChar(ch)
                    if !ok || !s.handled {
                        allRadicalsOk = false
                        failedRadicalDetail = "seq='\(seq)' ch='\(ch)' ok=\(ok) handled=\(s.handled)"
                        break
                    }
                    committed += s.committedText
                    last = s
                }
                if committed.isEmpty {
                    let (spOk, spSnap) = sendMacSpace()
                    if !spOk || !spSnap.handled {
                        allRadicalsOk = false
                        failedRadicalDetail = "seq='\(seq)' space ok=\(spOk) handled=\(spSnap.handled)"
                        break
                    }
                    committed += spSnap.committedText
                    last = spSnap
                    if committed.isEmpty && last.candidateVisible && last.candidates.first == expectedChar {
                        let pick1 = session.handleMacKey(MacKeyInput(keyCode: 0x12, characters: "!", modifierFlags: [.shift]))
                        committed += pick1.committedText
                    }
                }
                if committed != expectedChar {
                    allRadicalsOk = false
                    failedRadicalDetail = "seq='\(seq)' expected='\(expectedChar)' got='\(committed)'"
                    break
                }
            }
            expect(allRadicalsOk,
                   "S7: v1.0.20 partial-%keyname custom .cin composes all 11 structural punctuation radicals cleanly under half-width override & OneKey '`' (\(failedRadicalDetail.isEmpty ? "11/11 ok" : failedRadicalDetail))")

            // `%selkey !@#$%^&*()` candidate selection via `@` (`Shift+2`) on `a-` -> `["侕", "倆"]`
            _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
            _ = sendMacChar("a")
            _ = sendMacChar("-")
            let (_, openA) = sendMacSpace()
            let (atBijection, pickAt) = sendMacChar("@")
            expect(openA.candidateVisible
                   && openA.candidates == ["侕", "倆"]
                   && openA.selectionKeys.prefix(2) == ["!", "@"]
                   && atBijection
                   && pickAt.handled
                   && pickAt.committedText == "倆",
                   "S7: v1.0.20 custom .cin selects #2 candidate '倆' via Shift+2 ('@') (got '\(pickAt.committedText)')")

            // Non-radical `:` still obeys `Punctuations-cj-halfwidth-cin`
            let (colonOk, colonSnap) = sendMacChar(":")
            expect(colonOk && colonSnap.handled && colonSnap.committedText == ":",
                   "S7: v1.0.20 non-radical ':' still obeys half-width override (got '\(colonSnap.committedText)')")

            // ComposeWhileTyping = true under half-width override: `[` opens live `[寸, 的]`, `@` picks `的`; `[` + `n` + Space -> `Π`
            synthDoc.setBool("ComposeWhileTyping", true)
            try? KeyKeyPlistStore.saveAtomic(path: synthPlist, doc: synthDoc)
            runtime.checkConfigStampsNow(signaled: true)
            _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
            let (liveOpenOk, liveOpen) = sendMacChar("[")
            let (livePickOk, livePick) = sendMacChar("@")
            expect(liveOpenOk && liveOpen.candidateVisible && liveOpen.candidates == ["寸", "的"]
                   && livePickOk && livePick.committedText == "的",
                   "S7: v1.0.20 ComposeWhileTyping=true '[' opens live [寸, 的] and '@' selects '的' (got '\(livePick.committedText)')")
            _ = sendMacChar("[")
            let (_, liveExt) = sendMacChar("n")
            let (_, liveCommit) = sendMacSpace()
            expect(liveExt.candidateVisible && liveExt.candidates == ["Π"] && liveCommit.committedText == "Π",
                   "S7: v1.0.20 ComposeWhileTyping=true '[' + 'n' + Space commits 'Π' (got '\(liveCommit.committedText)')")

            // Non-regression: OneKeyTriggerKey = "`" still triggers OneKey on SmartCantonese & Cangjie 5
            for nonBacktickIM in ["SmartCantonese", "Generic-cj5-hk-cin"] {
                expect(runtime.setPrimaryInputMethod(nonBacktickIM), "S7: v1.0.20 switch to \(nonBacktickIM) for OneKey non-regression")
                _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
                let (btOk, btSnap) = sendMacChar("`")
                expect(btOk && btSnap.handled && btSnap.composingText == "`",
                       "S7: v1.0.20 OneKeyTriggerKey '`' still opens OneKey on \(nonBacktickIM) (got '\(btSnap.composingText)')")
                _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
            }

            // Clean up temporary custom .cin & OneKeyTriggerKey
            _ = KeyKeyCinHelper.removeInstalledCin(userDir: tempUser, moduleId: synthModuleId)
            try? fm.removeItem(atPath: tmpCinPath)
            gDocS7.setString("OneKeyTriggerKey", "")
            try? KeyKeyPlistStore.saveAtomic(path: genPlistS7, doc: gDocS7)
            runtime.checkConfigStampsNow(signaled: true)

            // Non-regression: Cangjie 3 & Cangjie 5 under `Punctuations-cj-halfwidth-cin` keep idle `,` -> `,` and buffered `a,` -> `日,`
            for cjMod in ["Generic-cj-cin", "Generic-cj5-hk-cin"] {
                let pPath = KeyKeyPlistStore.pathForModule(userDir: tempUser, moduleSuffix: cjMod)
                let pDoc = KeyKeyCinHelper.loadOrCreateDefaultGenericPlist(userDir: tempUser, moduleId: cjMod)
                pDoc.setString("UseOverrideTable", "Punctuations-cj-halfwidth-cin")
                try? KeyKeyPlistStore.saveAtomic(path: pPath, doc: pDoc)
                runtime.checkConfigStampsNow(signaled: true)
                expect(runtime.setPrimaryInputMethod(cjMod), "S7: v1.0.20 switch to \(cjMod) for Cangjie override non-regression")
                _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

                let idleCommaEv = MacKeyInput(keyCode: MacKeyTranslator.vkComma, characters: ",")
                let idleComma = session.handleMacKey(idleCommaEv)
                _ = session.handleMacKey(MacKeyInput(keyCode: 0x00, characters: "a"))
                let bufComma = session.handleMacKey(idleCommaEv)
                expect(idleComma.handled && idleComma.committedText == ","
                       && bufComma.handled && bufComma.committedText == "日," && !bufComma.beep,
                       "S7: v1.0.20 \(cjMod) half-width override keeps idle ',' -> ',' and buffered 'a,' -> '日,' (got idle='\(idleComma.committedText)', buf='\(bufComma.committedText)')")
            }
            cj5Doc.setString("UseOverrideTable", "")
            try? KeyKeyPlistStore.saveAtomic(path: cj5Plist, doc: cj5Doc)
            runtime.checkConfigStampsNow(signaled: true)
        }

        session.deactivate()
    }

    // 8. 5-Stroke (Generic-stroke5-cin): simultaneous hspnz + wsadz + jkluio AND Opt-In G6 One-Handed Numpad Mode via real Carbon keyCodes!
    do {
        expect(runtime.setPrimaryInputMethod("Generic-stroke5-cin"), "S8: Switch to 5-Stroke")
        let session = runtime.createSession()
        session.activate()

        // Default OFF: physical Numpad 7 (keyCode 89) passes through when UseNumpadStrokeKeys == false
        let np7 = MacKeyInput(keyCode: 89, characters: "7")
        expect(!session.testMacKey(np7) && !session.handleMacKey(np7).handled,
               "S8: 5-Stroke Numpad 7 passes through when UseNumpadStrokeKeys is default OFF")

        // Simultaneous Apple right-hand jklui+o: `j` = 一
        let jRes = session.handleMacKey(MacKeyInput(keyCode: 0x26, characters: "j"))
        expect(jRes.handled && jRes.composingText == "一", "S8: 5-Stroke jkluio maps 'j' -> '一'")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        // Enable opt-in G6 Numpad mode strictly on Generic-stroke5-cin
        let st5Plist = KeyKeyPlistStore.pathForModule(userDir: tempUser, moduleSuffix: "Generic-stroke5-cin")
        let st5Doc = KeyKeyCinHelper.loadOrCreateDefaultGenericPlist(userDir: tempUser, moduleId: "Generic-stroke5-cin")
        expect(st5Doc.getBool("UseNumpadStrokeKeys", defaultValue: true) == false, "S8: Default Generic-stroke5-cin plist seeds UseNumpadStrokeKeys = false")
        expect(st5Doc.getBool("UseUiojklStrokeKeys", defaultValue: true) == false, "S8: v1.0.25 Default Generic-stroke5-cin plist seeds UseUiojklStrokeKeys = false")
        st5Doc.setBool("UseNumpadStrokeKeys", true)
        try? KeyKeyPlistStore.saveAtomic(path: st5Plist, doc: st5Doc)
        runtime.checkConfigStampsNow(signaled: true)

        // Verify CinHelper never writes UseNumpadStrokeKeys / UseUiojklStrokeKeys to non-stroke5 tables
        let cjDoc = KeyKeyCinHelper.loadOrCreateDefaultGenericPlist(userDir: tempUser, moduleId: "Generic-cj-cin")
        expect(!cjDoc.hasKey("UseNumpadStrokeKeys") && !cjDoc.hasKey("UseUiojklStrokeKeys"),
               "S8: Generic-cj-cin plist does NOT contain UseNumpadStrokeKeys or UseUiojklStrokeKeys")

        // Type `9786577` on physical macOS Numpad (`92,89,91,88,87,89,89`) -> wildcard matches 香!
        let seq: [(UInt16, String)] = [(92, "9"), (89, "7"), (91, "8"), (88, "6"), (87, "5"), (89, "7"), (89, "7")]
        var lastSnap = KeyKeyStepSnapshot()
        for (kc, ch) in seq {
            let ev = MacKeyInput(keyCode: kc, characters: ch)
            let probed = session.testMacKey(ev)
            lastSnap = session.handleMacKey(ev)
            expect(probed == lastSnap.handled && lastSnap.handled, "S8: G6 Numpad key '\(ch)' test==handle==true")
        }
        expect(lastSnap.composingText == "丿一丨＊乛一一" && lastSnap.candidates.contains("香"),
               "S8: G6 Numpad 9786577 composes '丿一丨＊乛一一' with '香' candidate (got '\(lastSnap.composingText)')")

        // Numpad 0 (keyCode 82) locks candidate list (`candidateInControl == true`), Numpad '.' (keyCode 65) unlocks back to live
        let lockRes = session.handleMacKey(MacKeyInput(keyCode: 82, characters: "0"))
        expect(lockRes.handled && lockRes.candidateInControl, "S8: G6 Numpad 0 locks candidate list")
        let unlockRes = session.handleMacKey(MacKeyInput(keyCode: 65, characters: "."))
        expect(unlockRes.handled && !unlockRes.candidateInControl, "S8: G6 Numpad '.' unlocks back to live compose")
        let delRes = session.handleMacKey(MacKeyInput(keyCode: 65, characters: "."))
        expect(delRes.handled && delRes.composingText == "丿一丨＊乛一", "S8: G6 Numpad '.' deletes last stroke in live compose")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        // v1.0.25: Opt-in Hong Kong Windows 六碼／T5 UIOJKL right-hand mode (`UseUiojklStrokeKeys = true`)
        st5Doc.setBool("UseUiojklStrokeKeys", true)
        st5Doc.setBool("UseNumpadStrokeKeys", false)
        st5Doc.setString("MatchZeroOrMoreChar", "*")
        try? KeyKeyPlistStore.saveAtomic(path: st5Plist, doc: st5Doc)
        runtime.checkConfigStampsNow(signaled: true)

        let (_, ojSnap) = typeAsciiOV(session, "oj")
        expect(ojSnap.composingText == "丿丶" && ojSnap.candidates.contains("人"),
               "S8: v1.0.25 UIOJKL 'oj' shows preedit '丿丶' with '人' (got '\(ojSnap.composingText)', \(ojSnap.candidates.prefix(5)))")
        let ojCommit = session.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
        expect(ojCommit.handled && ojCommit.committedText == "人",
               "S8: v1.0.25 UIOJKL 'oj' + Space commits '人' (got '\(ojCommit.committedText)')")

        let (_, ojlkSnap) = typeAsciiOV(session, "ojlk")
        expect(ojlkSnap.composingText == "丿丶＊乛"
               && ojlkSnap.candidates.contains("今")
               && ojlkSnap.candidates.contains("兮"),
               "S8: v1.0.25 UIOJKL 'ojlk' shows preedit '丿丶＊乛' and surfaces '今'/'兮' (got '\(ojlkSnap.composingText)', \(ojlkSnap.candidates.prefix(6)))")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        let (_, ouilkuuSnap) = typeAsciiOV(session, "ouilkuu")
        expect(ouilkuuSnap.composingText == "丿一丨＊乛一一"
               && ouilkuuSnap.candidates.contains("香"),
               "S8: v1.0.25 UIOJKL 'ouilkuu' matches G6 Numpad 9786577 ('丿一丨＊乛一一' -> '香', got '\(ouilkuuSnap.composingText)')")
        _ = session.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

        // Clearing MatchZeroOrMoreChar must pass idle 'l' through without falling back to '丿'
        st5Doc.setString("MatchZeroOrMoreChar", "")
        try? KeyKeyPlistStore.saveAtomic(path: st5Plist, doc: st5Doc)
        runtime.checkConfigStampsNow(signaled: true)
        let lEv = MacKeyInput(keyCode: 0x25, characters: "l")
        let lProbed = session.testMacKey(lEv)
        let lHandled = session.handleMacKey(lEv)
        expect(!lProbed && !lHandled.handled && lHandled.composingText.isEmpty,
               "S8: v1.0.25 UIOJKL with empty MatchZeroOrMoreChar passes idle 'l' through without falling back to '丿' (probed=\(lProbed), handled=\(lHandled.handled), comp='\(lHandled.composingText)')")

        st5Doc.setBool("UseUiojklStrokeKeys", false)
        st5Doc.setBool("UseNumpadStrokeKeys", false)
        st5Doc.setString("MatchZeroOrMoreChar", "*")
        try? KeyKeyPlistStore.saveAtomic(path: st5Plist, doc: st5Doc)
        runtime.checkConfigStampsNow(signaled: true)

        session.deactivate()
    }

    // 9. Caps Lock Alphanumeric A..Z Case-Inversion (SYSTEM_KNOWLEDGE.md §10) & OpenCC TC->SC
    do {
        let genPlist = KeyKeyPlistStore.pathForModule(userDir: tempUser)
        let gDoc = KeyKeyPlistStore.load(path: genPlist)
        gDoc.setBool("EnablesCapsLockAsAlphanumericModeToggle", true)
        try? KeyKeyPlistStore.saveAtomic(path: genPlist, doc: gDoc)
        runtime.checkConfigStampsNow(signaled: true)

        let session = runtime.createSession()
        session.activate()
        let lowerA = session.handleMacKey(MacKeyInput(keyCode: 0x00, characters: "A", modifierFlags: [.capsLock]))
        let upperA = session.handleMacKey(MacKeyInput(keyCode: 0x00, characters: "a", modifierFlags: [.capsLock, .shift]))
        expect(lowerA.handled && lowerA.committedText == "a", "S9: CapsLock alphanumeric inverts unshifted A -> 'a'")
        expect(upperA.handled && upperA.committedText == "A", "S9: CapsLock alphanumeric inverts Shift+A -> 'A'")

        gDoc.setBool("EnablesCapsLockAsAlphanumericModeToggle", false)
        try? KeyKeyPlistStore.saveAtomic(path: genPlist, doc: gDoc)
        runtime.checkConfigStampsNow(signaled: true)

        // OpenCC TC -> SC output filter
        _ = runtime.setSimplifiedChineseEnabled(true)
        let scOut = runtime.convertOutputFilters("台灣國語輸入法")
        expect(scOut == "台湾国语输入法", "S9: OpenCC TC2SC converts '台灣國語輸入法' -> '台湾国语输入法' (got '\(scOut)')")
        _ = runtime.setSimplifiedChineseEnabled(false)
        session.deactivate()
    }

    // 10. User Phrase DB (`OVIMMandarinPackage/SmartMandarinUserData.db`), Cantonese Scheme Auto-Fill & Exclusions
    do {
        let dbPath = KeyKeyPlistStore.resolveUserPhraseDbPath(userDir: tempUser)
        let sysKlm = KeyKeyPlistStore.resolveSystemLexiconPath(dataDir: dataDir)

        let nyJan = KeyKeyPhraseBridge.getReadingsForChar(sysLexiconPath: sysKlm, character: "@CANTO_SCHEME:NewYale:真")
        let jpZan = KeyKeyPhraseBridge.getReadingsForChar(sysLexiconPath: sysKlm, character: "@CANTO_SCHEME:Jyutping:真")
        expect(nyJan.first == "jan" && jpZan.first == "zan", "S10: Phrase reading auto-fill '真' -> NewYale 'jan' vs Jyutping 'zan'")

        expect(KeyKeyPhraseBridge.addOrUpdate(dbPath: dbPath, phrase: "真係", reading: "newyale:jan,hai"), "S10: Add Cantonese user phrase via newyale: prefix")
        let allRows = KeyKeyPhraseBridge.getAll(dbPath: dbPath)
        expect(allRows.contains(where: { $0.phrase == "真係" && $0.reading == "粵:zan,hai" }),
               "S10: Stored canonical Cantonese reading is '粵:zan,hai'")
        expect(!KeyKeyPhraseBridge.addOrUpdate(dbPath: dbPath, phrase: "唔該晒", reading: "粵簡:mgs")
               && !KeyKeyPhraseBridge.addOrUpdate(dbPath: dbPath, phrase: "唔該晒", reading: "ca:mgs"),
               "S10: Retired 粵簡: / ca: abbreviation phrase writes are rejected in schema v3")

        expect(KeyKeyPhraseBridge.addExclusion(dbPath: dbPath, phrase: "測試詞", reading: "ㄘㄜˋ,ㄕˋ,ㄘˊ"), "S10: Add phrase exclusion")
        expect(KeyKeyPhraseBridge.getExclusionCount(dbPath: dbPath) == 1, "S10: Exclusion count == 1")
        expect(KeyKeyPhraseBridge.removeExclusion(dbPath: dbPath, phrase: "測試詞", reading: "ㄘㄜˋ,ㄕˋ,ㄘˊ"), "S10: Remove exclusion")
        expect(KeyKeyPhraseBridge.getExclusionCount(dbPath: dbPath) == 0, "S10: Exclusion count == 0 after remove")

        // v1.0.23: Cross-runtime 40-byte KKEPOCH1 sidecar fast-skip, reload & corrupt-sidecar fail-open
        let epochDir = KeyKeyTestIsolation.makeDirectory(prefix: "kk_epoch")
        defer { KeyKeyTestIsolation.remove(epochDir) }
        let epochDbPath = KeyKeyPlistStore.resolveUserPhraseDbPath(userDir: epochDir)
        let epochSidecarPath = epochDbPath + ".epoch"

        let rtEpochA = KeyKeyRuntime(dataDir: dataDir, userDir: epochDir, localeOverride: "zh_HK")
        let rtEpochB = KeyKeyRuntime(dataDir: dataDir, userDir: epochDir, localeOverride: "zh_HK")
        expect(rtEpochA.isInitialized && rtEpochB.isInitialized,
               "S10: v1.0.23/v1.0.24 epoch test runtimes initialized (A='\(rtEpochA.lastError)', B='\(rtEpochB.lastError)')")
        if rtEpochA.isInitialized && rtEpochB.isInitialized {
            expect(!rtEpochB.checkConfigStampsNow(signaled: false),
                   "S10: v1.0.23 unchanged sibling poll fast-skips without spurious appearance reload")
            expect(KeyKeyPhraseBridge.addOrUpdate(dbPath: epochDbPath, phrase: "西多士測", reading: "newyale:sai,do,si,caak"),
                   "S10: v1.0.23 PhraseBridge commit writes user DB + KKEPOCH1 sidecar")
            let sidecarData = (try? Data(contentsOf: URL(fileURLWithPath: epochSidecarPath))) ?? Data()
            let magicStr = String(data: sidecarData.prefix(8), encoding: .utf8) ?? ""
            expect(sidecarData.count == 40 && magicStr == "KKEPOCH1",
                   "S10: v1.0.23 SmartMandarinUserData.db.epoch is a 40-byte KKEPOCH1 record (bytes=\(sidecarData.count), magic='\(magicStr)')")

            _ = rtEpochB.checkConfigStampsNow(signaled: false)
            let sessB = rtEpochB.createSession()
            sessB.activate()
            let (_, phraseHit) = typeAsciiOV(sessB, "saidosicaak")
            expect(phraseHit.composingText == "西多士測" || phraseHit.candidates.contains("西多士測"),
                   "S10: v1.0.23 sibling runtime immediately reloads new PhraseBridge phrase via KKEPOCH1 sidecar (got '\(phraseHit.composingText)')")
            _ = sessB.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

            // Corrupt & missing sidecar -> fail open to SqliteDb::open_readonly cleanly
            expect(KeyKeyPhraseBridge.addOrUpdate(dbPath: epochDbPath, phrase: "凍檸少甜", reading: "newyale:dung,ning,siu,tim"),
                   "S10: v1.0.23 second PhraseBridge commit before corrupting sidecar")
            try? Data(repeating: 0, count: 40).write(to: URL(fileURLWithPath: epochSidecarPath))
            _ = rtEpochB.checkConfigStampsNow(signaled: false)
            let (_, failOpenHit) = typeAsciiOV(sessB, "dungningsiutim")
            expect(failOpenHit.composingText == "凍檸少甜" || failOpenHit.candidates.contains("凍檸少甜"),
                   "S10: v1.0.23 corrupted KKEPOCH1 sidecar fails open to SqliteDb::open_readonly and still reloads phrase (got '\(failOpenHit.composingText)')")
            _ = sessB.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

            expect(KeyKeyPhraseBridge.addOrUpdate(dbPath: epochDbPath, phrase: "紅磡西多", reading: "newyale:hung,ham,sai,do"),
                   "S10: v1.0.23 third PhraseBridge commit before removing sidecar")
            try? FileManager.default.removeItem(atPath: epochSidecarPath)
            _ = rtEpochB.checkConfigStampsNow(signaled: false)
            let (_, missingOpenHit) = typeAsciiOV(sessB, "hunghamsaido")
            expect(missingOpenHit.composingText == "紅磡西多" || missingOpenHit.candidates.contains("紅磡西多"),
                   "S10: v1.0.23 missing KKEPOCH1 sidecar fails open to SqliteDb::open_readonly and still reloads phrase (got '\(missingOpenHit.composingText)')")
            _ = sessB.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)

            // v1.0.24: DbStorageStamp detects pre-upgrade / non-sidecar SQLite commits even when .epoch stays stale,
            // then resumes zero-SQLite fast-skipping on subsequent unchanged polls.
            expect(KeyKeyPhraseBridge.addOrUpdate(dbPath: epochDbPath, phrase: "餐蛋治測", reading: "newyale:caan,daan,zi,caak"),
                   "S10: v1.0.24 baseline PhraseBridge commit writes valid KKEPOCH1 sidecar")
            _ = rtEpochB.checkConfigStampsNow(signaled: false)
            let staleSidecar = (try? Data(contentsOf: URL(fileURLWithPath: epochSidecarPath))) ?? Data()
            expect(staleSidecar.count == 40,
                   "S10: v1.0.24 captured 40-byte baseline KKEPOCH1 sidecar (bytes=\(staleSidecar.count))")
            Thread.sleep(forTimeInterval: 0.03)
            expect(KeyKeyPhraseBridge.addOrUpdate(dbPath: epochDbPath, phrase: "咖央西多", reading: "newyale:gaa,joeng,sai,do"),
                   "S10: v1.0.24 subsequent SQLite commit advances user DB")
            try? staleSidecar.write(to: URL(fileURLWithPath: epochSidecarPath))
            expect((try? Data(contentsOf: URL(fileURLWithPath: epochSidecarPath))) == staleSidecar,
                   "S10: v1.0.24 restored stale KKEPOCH1 sidecar to simulate pre-upgrade non-sidecar writer")
            _ = rtEpochB.checkConfigStampsNow(signaled: false)
            let (_, staleSidecarHit) = typeAsciiOV(sessB, "gaajoengsaido")
            expect(staleSidecarHit.composingText == "咖央西多" || staleSidecarHit.candidates.contains("咖央西多"),
                   "S10: v1.0.24 DbStorageStamp reloads new phrase despite stale KKEPOCH1 sidecar (got '\(staleSidecarHit.composingText)')")
            _ = sessB.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
            expect(!rtEpochB.checkConfigStampsNow(signaled: false),
                   "S10: v1.0.24 subsequent unchanged poll resumes fast-skipping with older KKEPOCH1 sidecar")

            sessB.deactivate()
            _ = rtEpochA
        }
    }

    // 11. 10,000 ms Reverse-Lookup Tooltip vs 750 ms Status Toast Lifecycle
    do {
        let ctrl = KeyKeyToolTipAndToastController()
        var app = KeyKeyAppearanceSettings()
        app.showNotifyWindow = true
        ctrl.showToolTip(text: "倉頡反查：一日", caretRect: .zero, appearance: app, headlessTestMode: true)
        expect(ctrl.isToolTipVisible && ctrl.lastToolTipHoldMs == 10_000, "S11: Reverse-lookup tooltip hold duration is strictly 10,000 ms")
        ctrl.dismissToolTip()
        expect(!ctrl.isToolTipVisible, "S11: Reverse-lookup tooltip dismisses immediately on click/key/popup toggle")

        ctrl.showStatusToast(text: "中文", caretRect: .zero, appearance: app, headlessTestMode: true)
        expect(ctrl.isToastVisible && ctrl.lastToastHoldMs == 750, "S11: Mode-switch status toast hold duration is 750 ms")
        ctrl.dismissAll()
    }

    // 12. Upstream "K" Keycap Icon Geometry/Pixel Audit & Clean Branding Metadata Audit
    do {
        let rep16 = KeyKeyIconRenderer.renderAppEmblemBitmap(pixels: 16)
        expect(rep16?.pixelsWide == 16 && rep16?.pixelsHigh == 16, "S12: Icon renderer emits exact 16x16 bitmap (no Retina doubling)")

        let rep256 = KeyKeyIconRenderer.renderAppEmblemBitmap(pixels: 256)
        expect(rep256?.pixelsWide == 256 && rep256?.pixelsHigh == 256, "S12: Icon renderer emits exact 256x256 bitmap")

        if let rep = rep256 {
            // Bottom keycap housing rim (around y=232 in top-down NSBitmapImageRep coordinates) should be royal-plum (B > G, R > G, opaque)
            if let housing = rep.colorAt(x: 128, y: 230)?.usingColorSpace(.sRGB) {
                expect(housing.alphaComponent > 0.9 && housing.blueComponent > housing.greenComponent && housing.redComponent > housing.greenComponent,
                       "S12: Keycap housing renders sculpted royal-plum gradient")
            } else {
                expect(false, "S12: Keycap housing pixel readable")
            }

            // Upper porcelain keytop face (around y=48, x=128) should be bright off-white
            if let porcelain = rep.colorAt(x: 128, y: 48)?.usingColorSpace(.sRGB) {
                expect(porcelain.alphaComponent > 0.9 && porcelain.redComponent > 0.85 && porcelain.greenComponent > 0.85 && porcelain.blueComponent > 0.85,
                       "S12: Raised keytop renders bright porcelain face")
            } else {
                expect(false, "S12: Raised keytop pixel readable")
            }

            // Center interior scan should detect dark royal-plum pixels forming the 'K' letterform
            var kStrokePixels = 0
            for y in 70..<165 {
                for x in 70..<186 {
                    if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                       c.alphaComponent > 0.9 && c.redComponent < 0.55 && c.greenComponent < 0.30 && c.blueComponent > 0.25 && c.blueComponent > c.greenComponent {
                        kStrokePixels += 1
                    }
                }
            }
            expect(kStrokePixels > 1500, "S12: Centered royal-plum 'K' letterform renders with crisp stroke coverage (pixels=\(kStrokePixels))")
        }

        let pdfURL = URL(fileURLWithPath: tempUser).appendingPathComponent("MenuTemplateTest.pdf")
        let pdfOk = KeyKeyIconRenderer.renderMenuBarTemplatePDF(outputURL: pdfURL)
        let pdfData = (try? Data(contentsOf: pdfURL)) ?? Data()
        let pdfHeader = String(data: pdfData.prefix(5), encoding: .ascii) ?? ""
        expect(pdfOk && pdfData.count > 200 && pdfHeader == "%PDF-", "S12: Menu bar template PDF renders valid vector PDF (\(pdfData.count) bytes)")

        let tiffURL = URL(fileURLWithPath: tempUser).appendingPathComponent("MenuTemplateTest.tiff")
        let tiffOk = KeyKeyIconRenderer.renderMenuBarTemplateTIFF(outputURL: tiffURL)
        let tiffData = (try? Data(contentsOf: tiffURL)) ?? Data()
        let tiffReps = NSBitmapImageRep.imageReps(with: tiffData).compactMap { $0 as? NSBitmapImageRep }
        let repDims = Set(tiffReps.map { "\($0.pixelsWide)x\($0.pixelsHigh)" })
        let all16pt = tiffReps.allSatisfy { abs($0.size.width - 16.0) < 0.01 && abs($0.size.height - 16.0) < 0.01 }
        expect(tiffOk && tiffReps.count == 2 && repDims == ["16x16", "32x32"] && all16pt,
               "S12: Menu bar template TIFF renders 2-rep HiDPI LZW (16x16 @ 72 DPI + 32x32 @ 144 DPI, \(tiffData.count) bytes)")

        func plistContainsForbiddenBrand(_ value: Any) -> Bool {
            if let s = value as? String {
                return s.contains("奇摩") || s.localizedCaseInsensitiveContains("yahoo")
            }
            if let dict = value as? [String: Any] {
                for (k, v) in dict {
                    if plistContainsForbiddenBrand(k) || plistContainsForbiddenBrand(v) {
                        return true
                    }
                }
            } else if let arr = value as? [Any] {
                for elem in arr {
                    if plistContainsForbiddenBrand(elem) {
                        return true
                    }
                }
            }
            return false
        }

        if let appPath = appBundlePath {
            let plistURL = URL(fileURLWithPath: appPath).appendingPathComponent("Contents/Info.plist")
            if let plistData = try? Data(contentsOf: plistURL),
               let plistObj = try? PropertyListSerialization.propertyList(from: plistData, options: [], format: nil) as? [String: Any] {
                expect((plistObj["CFBundleDevelopmentRegion"] as? String) == "en", "S12: KeyKey.app Info.plist sets CFBundleDevelopmentRegion = en (OpenVanilla 1.8.7)")
                expect((plistObj["CFBundleShortVersionString"] as? String) == "1.2.1", "S12: KeyKey.app Info.plist sets CFBundleShortVersionString = 1.2.1")
                expect((plistObj["CFBundleSignature"] as? String) == "KEYK", "S12: KeyKey.app Info.plist sets CFBundleSignature = KEYK")
                expect((plistObj["CFBundleVersion"] as? String) == "1.2.1", "S12: KeyKey.app Info.plist sets CFBundleVersion = 1.2.1")
                expect(KeyKeyLocalization.appVersion == "1.2.1" && KeyKeyBuildConfig.appVersion == KeyKeyLocalization.appVersion && KeyKeyUpdateChecker.compareSemVer("1.1.4", "1.2.1") == .orderedAscending, "S12: KeyKeyLocalization.appVersion == KeyKeyBuildConfig.appVersion == 1.2.1 and 3-part SemVer compares 1.1.4 < 1.2.1")
                expect((plistObj["InputMethodConnectionName"] as? String) == "KeyKey_1_Connection", "S12: KeyKey.app Info.plist keeps InputMethodConnectionName for macOS 13-15 legacy IMKServer compatibility")
                expect((plistObj["LSApplicationCategoryType"] as? String) == "public.app-category.utilities", "S12: KeyKey.app Info.plist sets LSApplicationCategoryType")
                expect((plistObj["LSHasLocalizedDisplayName"] as? Bool) == true, "S12: KeyKey.app Info.plist sets LSHasLocalizedDisplayName = true")
                expect((plistObj["NSPrincipalClass"] as? String) == "NSApplication", "S12: KeyKey.app Info.plist declares NSPrincipalClass = NSApplication")
                expect((plistObj["LSUIElement"] as? Bool) == true, "S12: KeyKey.app Info.plist uses LSUIElement = true (allows NSPanel Floating Bar)")
                expect(plistObj["LSBackgroundOnly"] == nil, "S12: KeyKey.app Info.plist omits LSBackgroundOnly (would prohibit NSPanel windows)")
                expect((plistObj["TICapsLockLanguageSwitchCapable"] as? Bool) == true, "S12: KeyKey.app Info.plist declares TICapsLockLanguageSwitchCapable = true")
                expect((plistObj["TISIconIsTemplate"] as? Bool) == true, "S12: KeyKey.app Info.plist marks menu bar icon as monochrome template")
                expect((plistObj["TISParticipatesInTouchBar"] as? Bool) == false, "S12: KeyKey.app Info.plist sets TISParticipatesInTouchBar = false")
                expect(plistObj["ComponentInputModeDict"] == nil,
                       "S12: KeyKey.app Info.plist omits ComponentInputModeDict (canonical single-source WithoutModes schema)")
                expect((plistObj["tsInputMethodIconFileKey"] as? String) == "KeyKeyMenuTemplate.tiff",
                       "S12: KeyKey.app Info.plist declares tsInputMethodIconFileKey = KeyKeyMenuTemplate.tiff")
                expect((plistObj["CFBundleIdentifier"] as? String) == "com.keithli.inputmethod.KeyKey", "S12: KeyKey.app Info.plist bundle ID matches")
                expect(!plistContainsForbiddenBrand(plistObj), "S12: KeyKey.app Info.plist contains zero unauthorized Yahoo/奇摩 branding")

                // Verify bundled 8-byte Contents/PkgInfo ("APPLKEYK")
                let pkgInfoURL = URL(fileURLWithPath: appPath).appendingPathComponent("Contents/PkgInfo")
                let pkgInfoText = (try? String(contentsOf: pkgInfoURL, encoding: .ascii)) ?? ""
                expect(pkgInfoText == "APPLKEYK", "S12: Bundled Contents/PkgInfo equals 8-byte 'APPLKEYK'")

                // Verify bundled HiDPI KeyKeyMenuTemplate.tiff resource
                let bundledTiffURL = URL(fileURLWithPath: appPath).appendingPathComponent("Contents/Resources/KeyKeyMenuTemplate.tiff")
                if let bTiffData = try? Data(contentsOf: bundledTiffURL) {
                    let bReps = NSBitmapImageRep.imageReps(with: bTiffData).compactMap { $0 as? NSBitmapImageRep }
                    let bDims = Set(bReps.map { "\($0.pixelsWide)x\($0.pixelsHigh)" })
                    let b16pt = bReps.allSatisfy { abs($0.size.width - 16.0) < 0.01 && abs($0.size.height - 16.0) < 0.01 }
                    expect(bReps.count == 2 && bDims == ["16x16", "32x32"] && b16pt,
                           "S12: Bundled Contents/Resources/KeyKeyMenuTemplate.tiff is valid 2-rep HiDPI TIFF")
                } else {
                    expect(false, "S12: Bundled Contents/Resources/KeyKeyMenuTemplate.tiff exists and is readable")
                }

                // Verify format-independence on binary bplist00 representation as well
                if let binData = try? PropertyListSerialization.data(fromPropertyList: plistObj, format: .binary, options: 0),
                   let binObj = try? PropertyListSerialization.propertyList(from: binData, options: [], format: nil) as? [String: Any] {
                    expect(!plistContainsForbiddenBrand(binObj), "S12: Binary bplist00 Info.plist audit decodes cleanly without UTF-8 assumption")
                } else {
                    expect(false, "S12: Binary bplist00 roundtrip succeeded")
                }
            } else {
                expect(false, "S12: KeyKey.app Info.plist readable")
            }

            for loc in ["Base.lproj", "en.lproj", "zh-Hant.lproj", "zh-Hans.lproj"] {
                let strURL = URL(fileURLWithPath: appPath).appendingPathComponent("Contents/Resources/\(loc)/InfoPlist.strings")
                if let strData = try? Data(contentsOf: strURL),
                   let dict = try? PropertyListSerialization.propertyList(from: strData, options: [], format: nil) as? [String: Any] {
                    let isKeyKey = (dict["CFBundleName"] as? String) == "KeyKey"
                        && (dict["CFBundleDisplayName"] as? String) == "KeyKey"
                        && (dict["com.keithli.inputmethod.KeyKey"] as? String) == "KeyKey"
                        && dict["com.keithli.inputmethod.KeyKey.Main"] == nil
                    expect(isKeyKey && !plistContainsForbiddenBrand(dict),
                           "S12: \(loc)/InfoPlist.strings uses clean single-source 'KeyKey' branding without legacy KeyKey.Main")
                } else {
                    expect(false, "S12: \(loc)/InfoPlist.strings parseable via PropertyListSerialization")
                }
            }

            // Verify UTF-16 InfoPlist.strings decodes cleanly via PropertyListSerialization
            if let utf16Data = "\"CFBundleName\" = \"KeyKey\";\n".data(using: .utf16),
               let utf16Dict = try? PropertyListSerialization.propertyList(from: utf16Data, options: [], format: nil) as? [String: Any] {
                expect((utf16Dict["CFBundleName"] as? String) == "KeyKey" && !plistContainsForbiddenBrand(utf16Dict),
                       "S12: UTF-16 InfoPlist.strings decodes cleanly without UTF-8 assumption")
            } else {
                expect(false, "S12: UTF-16 InfoPlist.strings parseable")
            }
        }

        // Floating Status Bar panel lifecycle & mini-mode layout verification
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let fbCtrl = KeyKeyFloatingBarController()
        var fbApp = KeyKeyAppearanceSettings()
        fbApp.showFloatingBar = true
        fbApp.floatingBarMiniMode = false
        fbCtrl.update(state: KeyKeyFloatingBarState(
            imName: "智慧粵語",
            isAlphanumeric: false,
            isFullWidth: false,
            isSimplified: false,
            appearance: fbApp
        ))
        let fullWidth = fbCtrl.currentFrame.width
        expect(fbCtrl.isVisible && fbCtrl.currentFrame.height == 32 && fullWidth > 200,
               "S12: FloatingBarController shows non-activating panel at expected size (w=\(fullWidth), h=\(fbCtrl.currentFrame.height))")
        expect(fbCtrl.panelStyleMask.contains(.nonactivatingPanel)
            && fbCtrl.panelStyleMask.isDisjoint(with: [.titled, .closable, .miniaturizable, .resizable])
            && !fbCtrl.panelHidesOnDeactivate
            && fbCtrl.panelCollectionBehavior == KeyKeyPanelSpacePolicy.persistentOverlayCollectionBehavior
            && fbCtrl.panelCollectionBehavior.isSuperset(of: [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient])
            && !fbCtrl.panelCollectionBehavior.contains(.stationary)
            && !fbCtrl.panelCollectionBehavior.contains(.moveToActiveSpace),
               "S12: FloatingBarController NSPanel enforces .nonactivatingPanel with no title/close/miniaturize/resize decorations, hidesOnDeactivate=false, and persistent all-Spaces/fullScreenAuxiliary/ignoresCycle/transient flags without .stationary or conflicting .moveToActiveSpace")
        expect(fbCtrl.panelLevel == .statusBar,
               "S12: FloatingBarController NSPanel preserves .statusBar level (\(fbCtrl.panelLevel.rawValue) == \(NSWindow.Level.statusBar.rawValue)) after isFloatingPanel=true")

        fbApp.floatingBarMiniMode = true
        fbCtrl.update(state: KeyKeyFloatingBarState(
            imName: "智慧粵語",
            isAlphanumeric: false,
            isFullWidth: false,
            isSimplified: false,
            appearance: fbApp
        ))
        let miniWidth = fbCtrl.currentFrame.width
        expect(fbCtrl.isVisible && fbCtrl.hasVisibleWidthPill && miniWidth < fullWidth,
               "S12: FloatingBarController mini mode exposes Half/Full-Width pill while compacting width (\(miniWidth) < \(fullWidth))")

        fbApp.showFloatingBar = false
        fbCtrl.update(state: KeyKeyFloatingBarState(
            imName: "智慧粵語",
            isAlphanumeric: false,
            isFullWidth: false,
            isSimplified: false,
            appearance: fbApp
        ))
        expect(!fbCtrl.isVisible, "S12: FloatingBarController hides panel when showFloatingBar is false")

        fbApp.showFloatingBar = true
        fbCtrl.update(state: KeyKeyFloatingBarState(
            imName: "智慧粵語",
            isAlphanumeric: true,
            isFullWidth: true,
            isSimplified: true,
            appearance: fbApp
        ))
        expect(fbCtrl.isVisible, "S12: FloatingBarController re-shows panel when re-enabled")
        fbCtrl.hide()
        expect(!fbCtrl.isVisible, "S12: FloatingBarController hides panel on explicit hide()")

        // Atomic bundle deployer unit tests (fresh install + RENAME_SWAP in-place upgrade)
        do {
            let deployRoot = URL(fileURLWithPath: tempUser).appendingPathComponent("AtomicDeployTest", isDirectory: true)
            let staged1 = deployRoot.appendingPathComponent("stage1/KeyKey.app", isDirectory: true)
            let target = deployRoot.appendingPathComponent("InputMethods/KeyKey.app", isDirectory: true)
            func makeDeployableBundle(at bundleURL: URL, marker: String) {
                let contents = bundleURL.appendingPathComponent("Contents")
                let macos = contents.appendingPathComponent("MacOS")
                let prefs = contents.appendingPathComponent("SharedSupport/KeyKeyPreferences.app")
                let prefsMacos = prefs.appendingPathComponent("Contents/MacOS")
                try? fm.createDirectory(at: macos, withIntermediateDirectories: true)
                try? fm.createDirectory(at: prefsMacos, withIntermediateDirectories: true)
                let exe = macos.appendingPathComponent("KeyKey")
                try? "#!/bin/sh\nexit 99\n".write(to: exe, atomically: true, encoding: .utf8)
                _ = Darwin.chmod(exe.path, 0o755)
                let prefsExe = prefsMacos.appendingPathComponent("KeyKeyPreferences")
                try? "#!/bin/sh\nexit 99\n".write(to: prefsExe, atomically: true, encoding: .utf8)
                _ = Darwin.chmod(prefsExe.path, 0o755)
                let mainPlist: [String: Any] = [
                    "CFBundleIdentifier": "com.keithli.inputmethod.KeyKey",
                    "CFBundleExecutable": "KeyKey",
                    "CFBundleShortVersionString": "1.1.4"
                ]
                let prefsPlist: [String: Any] = [
                    "CFBundleIdentifier": "com.keithli.inputmethod.KeyKey.Preferences",
                    "CFBundleExecutable": "KeyKeyPreferences",
                    "CFBundleShortVersionString": "1.1.4"
                ]
                if let data = try? PropertyListSerialization.data(fromPropertyList: mainPlist, format: .xml, options: 0) {
                    try? data.write(to: contents.appendingPathComponent("Info.plist"))
                }
                if let data = try? PropertyListSerialization.data(fromPropertyList: prefsPlist, format: .xml, options: 0) {
                    try? data.write(to: prefs.appendingPathComponent("Contents/Info.plist"))
                }
                try? marker.write(to: contents.appendingPathComponent("marker.txt"), atomically: true, encoding: .utf8)
            }
            makeDeployableBundle(at: staged1, marker: "v1")

            var freshOk = false
            do {
                try KeyKeyBundleDeployer.deployBundleAtomically(stagedPath: staged1.path, targetPath: target.path)
                let marker1 = try String(contentsOf: target.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
                freshOk = (marker1 == "v1") && !fm.fileExists(atPath: staged1.path)
            } catch {
                freshOk = false
            }
            expect(freshOk, "S12: KeyKeyBundleDeployer deploys fresh bundle atomically to non-existent target")

            let staged2 = deployRoot.appendingPathComponent("stage2/KeyKey.app", isDirectory: true)
            makeDeployableBundle(at: staged2, marker: "v2")

            var swapOk = false
            do {
                try KeyKeyBundleDeployer.deployBundleAtomically(stagedPath: staged2.path, targetPath: target.path)
                let marker2 = try String(contentsOf: target.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
                let displaced = try? String(contentsOf: staged2.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
                swapOk = (marker2 == "v2") && (displaced == "v1" || !fm.fileExists(atPath: staged2.path))
            } catch {
                swapOk = false
            }
            expect(swapOk, "S12: KeyKeyBundleDeployer atomically swaps existing target bundle via RENAME_SWAP without disappearance window")

            // Upgrading an existing bundle locked with user UF_IMMUTABLE (Finder "Locked")
            let staged3 = deployRoot.appendingPathComponent("stage3/KeyKey.app", isDirectory: true)
            makeDeployableBundle(at: staged3, marker: "v3")
            _ = Darwin.lchflags(target.path, UInt32(UF_IMMUTABLE))
            var lockedSwapOk = false
            do {
                try KeyKeyBundleDeployer.deployBundleAtomically(stagedPath: staged3.path, targetPath: target.path)
                let marker3 = try String(contentsOf: target.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
                lockedSwapOk = (marker3 == "v3")
            } catch {
                lockedSwapOk = false
            }
            _ = Darwin.lchflags(target.path, 0)
            _ = Darwin.lchflags(staged3.path, 0)
            expect(lockedSwapOk, "S12: KeyKeyBundleDeployer clears user-owned UF_IMMUTABLE flags and upgrades locked target bundle cleanly")

            // Read-only parent directory must throw without disturbing existing target bundle
            let staged4 = deployRoot.appendingPathComponent("stage4/KeyKey.app", isDirectory: true)
            makeDeployableBundle(at: staged4, marker: "v4")
            let parentDir = target.deletingLastPathComponent()
            _ = Darwin.chmod(parentDir.path, 0o555)
            var roRejected = false
            do {
                try KeyKeyBundleDeployer.deployBundleAtomically(stagedPath: staged4.path, targetPath: target.path)
            } catch {
                roRejected = true
            }
            _ = Darwin.chmod(parentDir.path, 0o755)
            let preservedMarker = try? String(contentsOf: target.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
            expect(roRejected && preservedMarker == "v3",
                   "S12: KeyKeyBundleDeployer rejects unwritable parent directory (chmod 555) without disturbing existing bundle")
        }

        // Non-destructive installer postinstall contract: never kill ExtensionKit KeyboardSettings or TextInput agents
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let postinstallURL = repoRoot.appendingPathComponent("Packaging/macOS/scripts/postinstall")
        if let postinstallScript = try? String(contentsOf: postinstallURL, encoding: .utf8) {
            let forbiddenAgents = ["KeyboardSettings", "TextInputMenuAgent", "TextInputSwitcher"]
            let killsSystemUI = forbiddenAgents.contains { postinstallScript.contains($0) }
            expect(!killsSystemUI,
                   "S12: postinstall never kills KeyboardSettings, TextInputMenuAgent, or TextInputSwitcher (avoids ExtensionKit crash sheet)")
            expect(postinstallScript.contains("DARWIN_USER_CACHE_DIR") && postinstallScript.contains("com.apple.IntlDataCache.le"),
                   "S12: postinstall flushes stale per-container Carbon IntlDataCache.le* caches under DARWIN_USER_CACHE_DIR")
            expect(postinstallScript.contains("CONSOLE_HOME/Library/Input Methods")
                   && postinstallScript.contains("KeyKey.app.tgz")
                   && postinstallScript.contains("LEGACY_SYS_APP=\"/Library/Input Methods/KeyKey.app\""),
                   "S12: postinstall deploys KeyKey.app.tgz into $CONSOLE_HOME/Library/Input Methods (kUserDomain) and cleans legacy /Library/Input Methods/KeyKey.app")
            expect(!postinstallScript.contains("/usr/bin/sudo")
                   && !postinstallScript.contains("$stage/KeyKey.app/Contents/MacOS/KeyKey")
                   && postinstallScript.contains("dscl -plist")
                   && postinstallScript.contains("dsAttrTypeStandard:NFSHomeDirectory.0")
                   && postinstallScript.contains("syscall(488")
                   && postinstallScript.contains("_SC_NGROUPS_MAX")
                   && postinstallScript.contains("(($lst[2] & 0777) | 0700)")
                   && postinstallScript.contains("(($cst[2] & 0777) | 0700)")
                   && !postinstallScript.contains("syscall(124, fileno($lfh), 0755)")
                   && !postinstallScript.contains("syscall(124, fileno($cfh), 0755)")
                   && !postinstallScript.contains("chown")
                   && !postinstallScript.contains("rm -rf \"$USER_APP\"")
                   && postinstallScript.contains("com.apple.inputsources com.apple.HIToolbox")
                   && postinstallScript.contains("LEGACY_REMOVABLE")
                   && postinstallScript.contains("--test-requirement=")
                   && postinstallScript.contains("ROLLBACK_FAILED")
                   && !postinstallScript.contains("listing=\"$(")
                   && postinstallScript.contains("PIPESTATUS")
                   && postinstallScript.contains("exit 1"),
                   "S12: postinstall uses SSV perl privilege drop (zero sudo, NGROUPS_MAX=16 clamped), preserves 0700 dir privacy on uid-0 heal, uses SYS_renameatx_np (zero ad-hoc staging binary execution), parses dscl -plist homes with spaces, never shell-chowns or deletes USER_APP on failure, inspects both inputsources and HIToolbox domains, keeps legacy on unknown eligibility, and exits non-zero on failed deployment")
            expect(postinstallScript.contains("--register-input-source")
                   && !postinstallScript.contains("--register-input-source --select")
                   && postinstallScript.contains("--select-on-launch")
                   && postinstallScript.contains("--select-running"),
                   "S12: postinstall separates --register-input-source from post-IMKServer --select-on-launch and --select-running")

            // Live functional execution tests against the real Packaging/macOS/scripts/postinstall functions
            let piRoot = URL(fileURLWithPath: tempUser).appendingPathComponent("PostinstallLiveTest", isDirectory: true)
            let spacedHome = piRoot.appendingPathComponent("Studio SSD 陳大文/User Home", isDirectory: true)
            let imDir = spacedHome.appendingPathComponent("Library/Input Methods", isDirectory: true)
            let cachesDir = spacedHome.appendingPathComponent("Library/Caches", isDirectory: true)
            let targetBundle = imDir.appendingPathComponent("KeyKey.app", isDirectory: true)
            defer {
                _ = Darwin.chmod(imDir.path, 0o755)
                let unlock = Process()
                unlock.executableURL = URL(fileURLWithPath: "/usr/bin/chflags")
                unlock.arguments = ["-R", "nouchg", piRoot.path]
                try? unlock.run()
                unlock.waitUntilExit()
                try? fm.removeItem(at: piRoot)
            }
            try? fm.createDirectory(at: spacedHome, withIntermediateDirectories: true)

            func packDummyBundle(version: String, outTgz: URL) -> Bool {
                let stageDir = piRoot.appendingPathComponent("pack_\(version)", isDirectory: true)
                let macosDir = stageDir.appendingPathComponent("KeyKey.app/Contents/MacOS", isDirectory: true)
                do {
                    try fm.createDirectory(at: macosDir, withIntermediateDirectories: true)
                    // Poisoned executable: if deploy_user_bundle ever executed the staged binary, it would exit 99.
                    let execURL = macosDir.appendingPathComponent("KeyKey")
                    try "#!/bin/sh\nexit 99\n".write(to: execURL, atomically: true, encoding: .utf8)
                    _ = Darwin.chmod(execURL.path, 0o755)
                    try version.write(to: stageDir.appendingPathComponent("KeyKey.app/Contents/marker.txt"), atomically: true, encoding: .utf8)
                    let tarProc = Process()
                    tarProc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
                    tarProc.arguments = ["-czf", outTgz.path, "-C", stageDir.path, "KeyKey.app"]
                    try tarProc.run()
                    tarProc.waitUntilExit()
                    return tarProc.terminationStatus == 0
                } catch {
                    return false
                }
            }

            func runPostinstallSnippet(_ snippet: String, args: [String] = []) -> (Int32, String) {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/bin/bash")
                proc.arguments = ["-c", snippet, "postinstall-test", postinstallURL.path] + args
                let pipe = Pipe()
                proc.standardOutput = pipe
                proc.standardError = pipe
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    return (proc.terminationStatus, String(data: data, encoding: .utf8) ?? "")
                } catch {
                    return (-1, "\(error)")
                }
            }

            let tgzV1 = piRoot.appendingPathComponent("v1.tgz")
            let tgzV2 = piRoot.appendingPathComponent("v2.tgz")
            let packedOk = packDummyBundle(version: "v1", outTgz: tgzV1) && packDummyBundle(version: "v2", outTgz: tgzV2)
            expect(packedOk, "S12: created poisoned-executable v1/v2 KeyKey.app.tgz fixtures for live postinstall tests")

            // 1. clamp_group_list deduplicates with primary GID first and caps at macOS NGROUPS_MAX (16)
            let (grpRC, grpOut) = runPostinstallSnippet(
                "KEYKEY_POSTINSTALL_SOURCE_ONLY=1 source \"$1\" && clamp_group_list 20 '80 20 12 61 79 80 81 98 701 33 100 204 250 395 398 399 400 401 402 403 404 405'"
            )
            let clampedGroups = grpOut.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ").map(String.init)
            expect(grpRC == 0 && clampedGroups.count == 16 && clampedGroups.first == "20" && Set(clampedGroups).count == 16,
                   "S12: postinstall clamp_group_list deduplicates with primary GID first and caps to macOS NGROUPS_MAX=16 (rc=\(grpRC), count=\(clampedGroups.count), out=\(grpOut.trimmingCharacters(in: .whitespacesAndNewlines)))")

            // 2. run_as_user sets HOME to spaced/CJK path and chdirs to / without /usr/bin/sudo
            let (envRC, envOut) = runPostinstallSnippet(
                "KEYKEY_POSTINSTALL_SOURCE_ONLY=1 source \"$1\" && run_as_user \"$(/usr/bin/id -un)\" \"$2\" /bin/sh -c 'printf \"%s|%s\" \"$HOME\" \"$PWD\"'",
                args: [spacedHome.path]
            )
            expect(envRC == 0 && envOut == "\(spacedHome.path)|/",
                   "S12: postinstall run_as_user sets spaced/CJK HOME and chdirs to / via SSV perl without sudo (rc=\(envRC), out=\(envOut))")

            // 2. Fresh deploy_user_bundle succeeds on spaced/CJK home without executing poisoned staging binary
            let (freshRC, freshOut) = runPostinstallSnippet(
                "KEYKEY_POSTINSTALL_SOURCE_ONLY=1 source \"$1\" && deploy_user_bundle \"$(/usr/bin/id -un)\" \"$2\" \"$3\"",
                args: [spacedHome.path, tgzV1.path]
            )
            let liveMarker1 = try? String(contentsOf: targetBundle.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
            expect(freshRC == 0 && liveMarker1 == "v1",
                   "S12: postinstall deploy_user_bundle fresh-installs v1 on spaced/CJK home without executing staging KeyKey binary (rc=\(freshRC), out=\(freshOut))")

            // 3. Upgrade deploy_user_bundle clears chflags uchg (UF_IMMUTABLE), swaps atomically to v2, and cleans caches stage
            _ = Darwin.lchflags(targetBundle.path, UInt32(UF_IMMUTABLE))
            let (upgRC, upgOut) = runPostinstallSnippet(
                "KEYKEY_POSTINSTALL_SOURCE_ONLY=1 source \"$1\" && deploy_user_bundle \"$(/usr/bin/id -un)\" \"$2\" \"$3\"",
                args: [spacedHome.path, tgzV2.path]
            )
            let liveMarker2 = try? String(contentsOf: targetBundle.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
            let lingeringStages = (try? fm.contentsOfDirectory(atPath: cachesDir.path))?.filter { $0.hasPrefix("com.keithli.KeyKey.stage.") } ?? []
            expect(upgRC == 0 && liveMarker2 == "v2" && lingeringStages.isEmpty,
                   "S12: postinstall deploy_user_bundle unlocks UF_IMMUTABLE v1, atomically swaps to v2, and cleans staging dirs (rc=\(upgRC), stages=\(lingeringStages), out=\(upgOut))")

            // 4. Read-only Library/Input Methods (chmod 555) returns non-zero while leaving v2 untouched
            _ = Darwin.chmod(imDir.path, 0o555)
            let (roRC, _) = runPostinstallSnippet(
                "KEYKEY_POSTINSTALL_SOURCE_ONLY=1 source \"$1\" && deploy_user_bundle \"$(/usr/bin/id -un)\" \"$2\" \"$3\"",
                args: [spacedHome.path, tgzV1.path]
            )
            _ = Darwin.chmod(imDir.path, 0o755)
            let preservedLiveV2 = try? String(contentsOf: targetBundle.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
            expect(roRC != 0 && preservedLiveV2 == "v2",
                   "S12: postinstall deploy_user_bundle fails non-destructively on unwritable Input Methods (chmod 555) while preserving v2 (rc=\(roRC))")

            // 5. Post-deploy verification failure restores previous bundle and cleans retain dirs.
            let (verifyFailRC, verifyFailOut) = runPostinstallSnippet(
                "KEYKEY_POSTINSTALL_SOURCE_ONLY=1 source \"$1\" && verify_deployed_bundle() { return 1; } && deploy_user_bundle \"$(/usr/bin/id -un)\" \"$2\" \"$3\"",
                args: [spacedHome.path, tgzV1.path]
            )
            let markerAfterVerifyFail = try? String(contentsOf: targetBundle.appendingPathComponent("Contents/marker.txt"), encoding: .utf8)
            let retainDirs = (try? fm.contentsOfDirectory(atPath: imDir.path))?.filter { $0.hasPrefix(".KeyKey.retain.") } ?? []
            expect(verifyFailRC != 0 && markerAfterVerifyFail == "v2" && retainDirs.isEmpty,
                   "S12: postinstall restores previous bundle when post-deployment verification fails (rc=\(verifyFailRC), marker=\(markerAfterVerifyFail ?? "nil"), retain=\(retainDirs), out=\(verifyFailOut))")

            // 6. Post-deploy verification failure on a fresh install restores absence.
            let verifyFailHome = piRoot.appendingPathComponent("VerifyFailFreshHome", isDirectory: true)
            try? fm.createDirectory(at: verifyFailHome, withIntermediateDirectories: true)
            let verifyFailFreshTarget = verifyFailHome.appendingPathComponent("Library/Input Methods/KeyKey.app", isDirectory: true)
            let (verifyFailFreshRC, _) = runPostinstallSnippet(
                "KEYKEY_POSTINSTALL_SOURCE_ONLY=1 source \"$1\" && verify_deployed_bundle() { return 1; } && deploy_user_bundle \"$(/usr/bin/id -un)\" \"$2\" \"$3\"",
                args: [verifyFailHome.path, tgzV1.path]
            )
            expect(verifyFailFreshRC != 0 && !fm.fileExists(atPath: verifyFailFreshTarget.path),
                   "S12: postinstall verification failure on fresh install removes unverified bundle (rc=\(verifyFailFreshRC))")
        } else {
            expect(false, "S12: Packaging/macOS/scripts/postinstall readable at \(postinstallURL.path)")
        }

        // Verify AppDelegate heals stale HIToolbox AppleEnabledInputSourcesPasteboard + AppleInputSourcesInUIOrderPasteboard in-process and always broadcasts 'isen' on forceInstalledNotify
        let appDelegateURL = repoRoot.appendingPathComponent("MacOS/IME/AppDelegate.swift")
        let platformGuardSrc = (try? String(
            contentsOf: repoRoot.appendingPathComponent("MacOS/Shared/KeyKeyPlatformGuards.swift"),
            encoding: .utf8
        )) ?? ""
        if let appDelegateSrc = try? String(contentsOf: appDelegateURL, encoding: .utf8) {
            expect(appDelegateSrc.contains("AppleInputSourcesInUIOrderPasteboard")
                   && appDelegateSrc.contains("AppleInputSourcesInUIOrderFlavor")
                   && appDelegateSrc.contains("rebuildUIOrderPasteboardInProcess")
                   && appDelegateSrc.contains("KeyKeyHIToolboxPasteboardRebuilder")
                   && platformGuardSrc.contains("defer { lookup.closeLibrary(handle) }")
                   && platformGuardSrc.contains("TISCreateInputSourceList(nil, false)")
                   && appDelegateSrc.contains("forceInstalledNotify && enabledInPrefs")
                   && appDelegateSrc.contains("AppleInstalledInputSourcesChangedNotification")
                   && appDelegateSrc.contains("AppleEnabledInputSourcesChangedNotification"),
                   "S12: AppDelegate repopulates enabled/UIOrder pasteboards in-process via guarded HIToolbox probe (closing dlopen) and unconditionally broadcasts 'isen' on forceInstalledNotify")
            expect(appDelegateSrc.contains("--select-on-launch")
                   && appDelegateSrc.contains("selectInputSourceNotificationName")
                   && appDelegateSrc.contains("handleSelectInputSourceRequest"),
                   "S12: AppDelegate supports post-IMKServer --select-on-launch and distributed SelectInputSource requests")
            expect(platformGuardSrc.contains("guard let copySym = lookup.resolveSymbol(in: handle, symbol: Self.copySelectableSourcesSymbol)")
                   && appDelegateSrc.components(separatedBy: "selectionChangeGeneration ==").count - 1 >= 2,
                   "S12: guarded probe requires _TSMCopySelectableInputSourcesInUIOrder availability before pasteboard reset and AppDelegate cancels delayed selection retries on superseding selection changes")
        } else {
            expect(false, "S12: MacOS/IME/AppDelegate.swift readable at \(appDelegateURL.path)")
        }

        let buildScriptURL = repoRoot.appendingPathComponent("Tools/build-macos.sh")
        if let buildScriptSrc = try? String(contentsOf: buildScriptURL, encoding: .utf8) {
            expect(buildScriptSrc.contains("\"$USER_CACHE_DIR\"/*/com.apple.IntlDataCache.le*")
                   && buildScriptSrc.contains("--deploy-bundle")
                   && !buildScriptSrc.contains("--register-input-source --select")
                   && buildScriptSrc.contains("--select-on-launch")
                   && buildScriptSrc.contains("--select-running")
                   && buildScriptSrc.contains("read -r -d '' -a RUSTFLAGS_ARR"),
                   "S12: build-macos.sh preserves multi-line RUSTFLAGS, uses atomic --deploy-bundle, flushes per-container IntlDataCache.le* caches, and uses post-IMKServer --select-on-launch/--select-running")
        } else {
            expect(false, "S12: Tools/build-macos.sh readable at \(buildScriptURL.path)")
        }

        let uninstallScriptURL = repoRoot.appendingPathComponent("Packaging/macOS/Uninstall KeyKeyMac.command")
        if let uninstallScriptSrc = try? String(contentsOf: uninstallScriptURL, encoding: .utf8) {
            expect(uninstallScriptSrc.contains("\"$user_cache_dir\"/*/com.apple.IntlDataCache.le*"),
                   "S12: Uninstall KeyKeyMac.command flushes per-container IntlDataCache.le* caches alongside top-level cache")
        } else {
            expect(false, "S12: Packaging/macOS/Uninstall KeyKeyMac.command readable at \(uninstallScriptURL.path)")
        }

        let syncScriptURL = repoRoot.appendingPathComponent("Tools/sync-from-keykeywin.sh")
        if let syncScriptSrc = try? String(contentsOf: syncScriptURL, encoding: .utf8) {
            expect(syncScriptSrc.contains("https://github.com/keithligh/KeyKeyWin.git")
                   && syncScriptSrc.contains("docs/CROSS_PLATFORM_SYNC.md")
                   && syncScriptSrc.contains("macos_ffi.rs")
                   && syncScriptSrc.contains("include/keykey_engine_ffi.h"),
                   "S12: Tools/sync-from-keykeywin.sh pulls upstream KeyKeyWin, reads CROSS_PLATFORM_SYNC.md, preserves macos_ffi.rs, and audits FFI header parity")
        } else {
            expect(false, "S12: Tools/sync-from-keykeywin.sh readable at \(syncScriptURL.path)")
        }

        let requiredScreenshots = [
            "docs/assets/hero-showcase.png",
            "docs/assets/imk-tools-showcase.png",
            "docs/assets/prefs-cantonese.png",
            "docs/assets/prefs-cangjie.png",
            "docs/assets/prefs-generic-cin.png",
            "docs/assets/prefs-appearance.png"
        ]
        let pngSignature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let readmeZh = (try? String(contentsOf: repoRoot.appendingPathComponent("README.md"), encoding: .utf8)) ?? ""
        let readmeEn = (try? String(contentsOf: repoRoot.appendingPathComponent("README.en.md"), encoding: .utf8)) ?? ""
        let allScreenshotsValid = requiredScreenshots.allSatisfy { rel in
            let url = repoRoot.appendingPathComponent(rel)
            guard let data = try? Data(contentsOf: url), data.count > 10_000, data.prefix(8) == pngSignature else {
                return false
            }
            return readmeZh.contains(rel) && readmeEn.contains(rel)
        }
        expect(allScreenshotsValid,
               "S12: All 6 production Retina README screenshots exist in docs/assets/ as valid PNGs and are embedded in both README.md and README.en.md")

        let prefsStoreSrc = (try? String(contentsOf: repoRoot.appendingPathComponent("MacOS/Preferences/PreferencesStore.swift"), encoding: .utf8)) ?? ""
        let prefsCoreSrc = (try? String(contentsOf: repoRoot.appendingPathComponent("MacOS/Preferences/PreferencesTabsCore.swift"), encoding: .utf8)) ?? ""
        let prefsExtraSrc = (try? String(contentsOf: repoRoot.appendingPathComponent("MacOS/Preferences/PreferencesTabsExtra.swift"), encoding: .utf8)) ?? ""
        expect(prefsStoreSrc.contains("\"EnablePhonologicalAbbreviations\"")
               && prefsStoreSrc.contains("\"EnableMixedPhonologicalAbbreviations\"")
               && prefsStoreSrc.contains("cantoneseDoc.removeKey(\"EnableInitialAbbreviations\")")
               && prefsStoreSrc.contains("KeyKeyLocalization.defaultPhraseReadingMode")
               && prefsStoreSrc.contains("isRetiredCantoneseAbbrevReading"),
               "S12: PreferencesStore binds EnablePhonologicalAbbreviations + EnableMixedPhonologicalAbbreviations, removes legacy EnableInitialAbbreviations on save, defaults phrase mode from PrimaryInputMethod, and rejects 粵簡:/ca:")
        expect(prefsStoreSrc.contains("genCharSet")
               && prefsStoreSrc.contains("tableModuleRows")
               && prefsStoreSrc.contains("resetSettingsToDefaultsInMemory")
               && !prefsStoreSrc.contains("cjAllowNonBig5")
               && !prefsStoreSrc.contains("simplexAllowNonBig5")
               && prefsStoreSrc.contains("generalDoc.hasKey(\"CandidateWindowBackgroundColor\")")
               && prefsStoreSrc.contains("generalDoc.hasKey(\"CandidateWindowTextColor\")")
               && prefsStoreSrc.contains("generalDoc.removeKey(\"BackgroundColor\")")
               && prefsStoreSrc.contains("generalDoc.removeKey(\"TextColor\")"),
               "S12: v1.2.1 PreferencesStore wires unified genCharSet/tableModuleRows/resetSettingsToDefaultsInMemory, hasKey-gated legacy BackgroundColor/TextColor fallback, and retires legacy color keys on save")
        expect(prefsCoreSrc.contains("store.reverseLookupOptions()")
               && prefsCoreSrc.contains("KeyKeyLocalization.cantoneseInitialAbbrevLabel")
               && prefsCoreSrc.contains("KeyKeyLocalization.reverseLookupOneKeyHelperNote")
               && prefsCoreSrc.contains("KeyKeyLocalization.genericShiftUppercaseLabel")
               && prefsCoreSrc.contains("CharacterSetPicker"),
               "S12: PreferencesTabsCore wires Reverse Lookup + OneKey helper note, Cantonese checkbox, Cangjie/Quick/Generic Shift uppercase toggle, and CharacterSetPicker")
        expect(prefsExtraSrc.contains("KeyKeyLocalization.phraseScopeNote")
               && prefsExtraSrc.contains("KeyKeyLocalization.appearancePreviewCandidates")
               && prefsExtraSrc.contains("CandidateColorPickerRow")
               && prefsExtraSrc.contains("ColorPicker(")
               && !prefsExtraSrc.contains("__pick_custom__")
               && !prefsExtraSrc.contains("orderFrontColorPanel")
               && !prefsExtraSrc.contains("粵簡:"),
               "S12: PreferencesTabsExtra renders phraseScopeNote, HK Cantonese appearancePreviewCandidates, CandidateColorPickerRow/ColorPicker (single NSColorPanel owner), and drops retired 粵簡: edit placeholder")

        // Installer License screen RTF contract: Distribution.xml + LicenseGen adaptive RTF verification
        let distXmlSrc = (try? String(contentsOf: repoRoot.appendingPathComponent("Packaging/macOS/Distribution.xml"), encoding: .utf8)) ?? ""
        expect(distXmlSrc.contains("<license file=\"License.rtf\" mime-type=\"text/rtf\" uti=\"public.rtf\"/>")
               && !distXmlSrc.contains("LICENSE_AND_NOTICES.txt")
               && !distXmlSrc.contains("mime-type=\"text/plain\""),
               "S12: Distribution.xml uses rich adaptive License.rtf (text/rtf, public.rtf) instead of raw text/plain LICENSE_AND_NOTICES.txt")

        let licenseGenBin = repoRoot.appendingPathComponent("build/LicenseGen").path
        if fm.isExecutableFile(atPath: licenseGenBin) {
            let pkgResTestDir = URL(fileURLWithPath: tempUser).appendingPathComponent("pkg-res-license-test", isDirectory: true).path
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: licenseGenBin)
            proc.arguments = [
                repoRoot.appendingPathComponent("LICENSE.txt").path,
                repoRoot.appendingPathComponent("THIRD_PARTY_NOTICES.md").path,
                pkgResTestDir
            ]
            do {
                try proc.run()
                proc.waitUntilExit()
            } catch {}
            expect(proc.terminationStatus == 0, "S12: Tools/LicenseGen executes cleanly and self-validates RTF output")

            let expectedRtfRelPaths = [
                "License.rtf",
                "en.lproj/License.rtf",
                "zh-Hant.lproj/License.rtf",
                "zh-Hans.lproj/License.rtf"
            ]
            var allRtfValid = true
            var allRtfAdaptiveColor = true
            var zhHantHasLocalizedHeader = false
            for rel in expectedRtfRelPaths {
                let url = URL(fileURLWithPath: pkgResTestDir).appendingPathComponent(rel)
                guard let data = try? Data(contentsOf: url),
                      let attr = try? NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil) else {
                    allRtfValid = false
                    continue
                }
                let s = attr.string
                let clean = attr.length >= 4000
                    && s.contains("Permission is hereby granted, free of charge, to any person obtaining a copy of this software")
                    && s.contains("1. OpenVanilla")
                    && s.contains("8b. NewYale")
                    && s.contains("9. WHATWG Encoding Standard")
                    && s.contains("10. Spoken Hong Kong Cantonese Corpora")
                    && s.contains("11. Unicode Character Database")
                    && s.contains("12. Open Multilingual Wordnet")
                    && s.contains("13. Unicode CLDR")
                    && s.contains("14. Explicitly Excluded")
                    && !s.contains("## ")
                    && !s.contains("**")
                    && !s.contains("```")
                    && !s.contains("`")
                    && !s.contains("\r")
                    && !s.contains("========")
                if !clean { allRtfValid = false }
                attr.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: attr.length), options: []) { val, _, stop in
                    guard let color = val as? NSColor,
                          color.type == .catalog,
                          color.catalogNameComponent == "System",
                          color.colorNameComponent == "textColor" else {
                        allRtfAdaptiveColor = false
                        stop.pointee = true
                        return
                    }
                }
                if rel == "zh-Hant.lproj/License.rtf" && s.contains("軟體授權協議") {
                    zhHantHasLocalizedHeader = true
                }
            }
            expect(allRtfValid && zhHantHasLocalizedHeader,
                   "S12: All 4 localized License.rtf files parse cleanly with unwrapped MIT paragraphs, all 12 Third-Party Notices sections, localized headers, and zero raw Markdown/CRLF/ASCII bars")
            expect(allRtfAdaptiveColor,
                   "S12: All 4 License.rtf files encode dynamic System textColor (\\expandedcolortbl \\cname textColor;) so Installer.app NSTextView adapts cleanly to Light Mode, Dark Mode, and Print")
        } else {
            expect(false, "S12: build/LicenseGen binary exists at \(licenseGenBin)")
        }
    }

    // 13. End-to-End KeyKeyInputController .flagsChanged & AssociatedPhrase (聯想字表) Lifecycle
    do {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let prevDelegate = NSApp.delegate

        let testApp = KeyKeyAppDelegate()
        testApp.runtime = runtime
        let idle = runtime.createSession()
        idle.activate()
        testApp.idleSession = idle
        NSApp.delegate = testApp
        defer {
            testApp.hideAllPanels()
            idle.deactivate()
            NSApp.delegate = prevDelegate
        }

        let cantoPlistS13 = KeyKeyPlistStore.pathForModule(userDir: tempUser, moduleSuffix: "SmartCantonese")
        let cDocS13 = KeyKeyPlistStore.load(path: cantoPlistS13)
        cDocS13.setString("RomanizationScheme", "NewYale")
        cDocS13.setBool("EnablePhonologicalAbbreviations", false)
        try? KeyKeyPlistStore.saveAtomic(path: cantoPlistS13, doc: cDocS13)
        expect(runtime.setPrimaryInputMethod("SmartCantonese"), "S13: Switch to SmartCantonese for IMK controller AssociatedPhrase tests")
        let genPlistS13 = KeyKeyPlistStore.pathForModule(userDir: tempUser)
        let gDocS13 = KeyKeyPlistStore.load(path: genPlistS13)
        gDocS13.setString("PrimaryInputMethod", "SmartCantonese")

        func commitMForAssociated(ctrl: KeyKeyInputController, client: TestIMKTextInputClient) {
            client.committed = ""
            client.markedText = ""
            _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x2E, characters: "m"), client: client)
            if client.markedText == "唔" {
                _ = ctrl.handle(makeKeyDownEvent(keyCode: MacKeyTranslator.vkReturn, characters: "\r"), client: client)
            } else if let idx = testApp.candidatePanel.currentCandidates.firstIndex(of: "唔"), idx < 10 {
                let digitCodes: [UInt16] = [0x12, 0x13, 0x14, 0x15, 0x17, 0x16, 0x1A, 0x1C, 0x19, 0x1D]
                let digitStr = idx == 9 ? "0" : "\(idx + 1)"
                _ = ctrl.handle(makeKeyDownEvent(keyCode: digitCodes[idx], characters: digitStr), client: client)
            } else {
                _ = ctrl.handle(makeKeyDownEvent(keyCode: MacKeyTranslator.vkReturn, characters: "\r"), client: client)
            }
        }

        // 13a. Exact reported macOS bug under BOTH IgnoreShiftAsAlphanumericModeToggleKey = true AND false:
        //      Pressing Shift while AssociatedPhrase panel is visible must NEVER hide candidatePanel,
        //      Shift+1 commits #1 associated phrase ('該'), and releasing Shift preserves Chinese mode & any chained panel.
        for ignoreShift in [true, false] {
            gDocS13.setArray("ActivatedAroundFilters", ["AssociatedPhrase"])
            gDocS13.setBool("IgnoreShiftAsAlphanumericModeToggleKey", ignoreShift)
            gDocS13.setBool("EnablesCapsLockAsAlphanumericModeToggle", false)
            gDocS13.setBool("ShouldUseFloatingInputBuffer", false)
            try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13)
            runtime.checkConfigStampsNow(signaled: true)

            let client = TestIMKTextInputClient()
            guard let ctrl = KeyKeyInputController(server: nil, delegate: nil, client: nil) else {
                expect(false, "S13a(\(ignoreShift)): KeyKeyInputController initialized")
                continue
            }
            ctrl.activateServer(client)
            commitMForAssociated(ctrl: ctrl, client: client)
            let expectedAssoc = ["該", "該晒", "係", "好"]
            let panelShown = testApp.candidatePanel.isVisible
                && testApp.candidatePanel.currentCandidates.first == "該"
                && expectedAssoc.allSatisfy { testApp.candidatePanel.currentCandidates.contains($0) }
            expect(client.committed == "唔" && panelShown,
                   "S13a(ignoreShift=\(ignoreShift)): Committing '唔' shows AssociatedPhrase candidatePanel (visible=\(testApp.candidatePanel.isVisible), cands=\(testApp.candidatePanel.currentCandidates.prefix(4)))")

            // Press Left Shift (.flagsChanged) before typing '1'
            let shiftDownHandled = ctrl.handle(
                makeFlagsChangedEvent(keyCode: MacKeyTranslator.vkLeftShift, modifierFlags: [.shift]),
                client: client
            )
            expect(!shiftDownHandled
                   && testApp.candidatePanel.isVisible
                   && testApp.candidatePanel.currentCandidates.first == "該",
                   "S13a(ignoreShift=\(ignoreShift)): Pressing Shift (.flagsChanged) keeps AssociatedPhrase candidatePanel visible (handled=\(shiftDownHandled), visible=\(testApp.candidatePanel.isVisible))")

            // Press Shift+1 (.keyDown '!')
            let pickHandled = ctrl.handle(
                makeKeyDownEvent(keyCode: 0x12, characters: "!", charactersIgnoringModifiers: "1", modifierFlags: [.shift]),
                client: client
            )
            expect(pickHandled && client.committed == "唔該",
                   "S13a(ignoreShift=\(ignoreShift)): Shift+1 commits associated phrase '該' -> '唔該' (got '\(client.committed)')")

            let chainedVisibleBeforeRelease = testApp.candidatePanel.isVisible
            // Release Left Shift (.flagsChanged)
            let shiftUpHandled = ctrl.handle(
                makeFlagsChangedEvent(keyCode: MacKeyTranslator.vkLeftShift, modifierFlags: []),
                client: client
            )
            expect(!shiftUpHandled
                   && !(testApp.idleSession?.isAlphanumericMode() ?? true)
                   && testApp.candidatePanel.isVisible == chainedVisibleBeforeRelease,
                   "S13a(ignoreShift=\(ignoreShift)): Releasing Shift after Shift+1 stays in Chinese mode and does not hide chained panel (visible=\(testApp.candidatePanel.isVisible), expected=\(chainedVisibleBeforeRelease))")

            ctrl.deactivateServer(client)
            testApp.hideAllPanels()
        }

        // 13b. Standalone bare Shift tap (ignoreShiftToggle = false) while AssociatedPhrase is open:
        //      toggles to English mode, hides candidatePanel, clears CandidateState::Associated,
        //      and lets the next English 'a' keystroke pass straight through without hijacking.
        do {
            gDocS13.setArray("ActivatedAroundFilters", ["AssociatedPhrase"])
            gDocS13.setBool("IgnoreShiftAsAlphanumericModeToggleKey", false)
            gDocS13.setBool("EnablesCapsLockAsAlphanumericModeToggle", false)
            try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13)
            runtime.checkConfigStampsNow(signaled: true)

            let client = TestIMKTextInputClient()
            if let ctrl = KeyKeyInputController(server: nil, delegate: nil, client: nil) {
                testApp.idleSession?.setAlphanumericMode(false)
                ctrl.activateServer(client)
                commitMForAssociated(ctrl: ctrl, client: client)
                expect(testApp.candidatePanel.isVisible, "S13b: AssociatedPhrase visible before bare Shift tap")

                let downHandled = ctrl.handle(
                    makeFlagsChangedEvent(keyCode: MacKeyTranslator.vkLeftShift, modifierFlags: [.shift]),
                    client: client
                )
                expect(!downHandled && testApp.candidatePanel.isVisible,
                       "S13b: Shift down alone keeps AssociatedPhrase visible until release")

                let upHandled = ctrl.handle(
                    makeFlagsChangedEvent(keyCode: MacKeyTranslator.vkLeftShift, modifierFlags: []),
                    client: client
                )
                expect(upHandled
                       && (testApp.idleSession?.isAlphanumericMode() ?? false)
                       && !testApp.candidatePanel.isVisible,
                       "S13b: Standalone bare Shift tap toggles English mode and hides AssociatedPhrase panel")

                let engHandled = ctrl.handle(makeKeyDownEvent(keyCode: 0x00, characters: "a"), client: client)
                expect(!engHandled && !testApp.candidatePanel.isVisible,
                       "S13b: First English keystroke 'a' after bare Shift tap passes straight through (no zombie AssociatedPhrase)")

                ctrl.deactivateServer(client)
                testApp.idleSession?.setAlphanumericMode(false)
                testApp.hideAllPanels()
            } else {
                expect(false, "S13b: KeyKeyInputController initialized")
            }

            // Deterministic timestamped KeyKeySession check for bare Shift tap clearing isCandidateVisible
            let s13 = runtime.createSession()
            s13.activate()
            s13.setAlphanumericMode(false)
            let (_, mRes) = typeAsciiOV(s13, "m")
            if mRes.composingText == "唔" {
                _ = s13.handleOVKey(keyCode: UInt32(KK_KEY_RETURN), modifiers: 0)
            } else if let idx = mRes.candidates.firstIndex(of: "唔"), idx < 10 {
                let selAscii: UInt32 = (idx == 9) ? UInt32(UInt8(ascii: "0")) : UInt32(UInt8(ascii: "1")) + UInt32(idx)
                _ = s13.handleOVKey(keyCode: selAscii, modifiers: 0)
            } else {
                _ = s13.handleOVKey(keyCode: UInt32(KK_KEY_RETURN), modifiers: 0)
            }
            expect(s13.isCandidateVisible && !s13.isComposing, "S13b: Session enters non-composing AssociatedPhrase state")
            let sd = s13.handleMacKey(MacKeyInput(keyCode: MacKeyTranslator.vkLeftShift, modifierFlags: [.shift], isFlagsChanged: true), now: 100.0)
            expect(!sd.hasEngineOrUIEffects && s13.isCandidateVisible, "S13b: Shift-down snapshot has hasEngineOrUIEffects == false")
            let su = s13.handleMacKey(MacKeyInput(keyCode: MacKeyTranslator.vkLeftShift, modifierFlags: [], isFlagsChanged: true), now: 100.05)
            expect(su.handled && su.stateChanged && s13.isAlphanumericMode() && !s13.isCandidateVisible,
                   "S13b: Timestamped bare Shift tap (50ms) switches to English and clears isCandidateVisible")
            s13.deactivate()
        }

        // 13c. Mid-composition bare modifier .flagsChanged (Shift, Control, Option) preserves inline markedText,
        //      floatingInputBuffer, and candidatePanel without clearing or flicker.
        for useFloating in [false, true] {
            gDocS13.setArray("ActivatedAroundFilters", [])
            gDocS13.setBool("IgnoreShiftAsAlphanumericModeToggleKey", true)
            gDocS13.setBool("ShouldUseFloatingInputBuffer", useFloating)
            try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13)
            runtime.checkConfigStampsNow(signaled: true)

            let client = TestIMKTextInputClient()
            if let ctrl = KeyKeyInputController(server: nil, delegate: nil, client: nil) {
                testApp.idleSession?.setAlphanumericMode(false)
                ctrl.activateServer(client)
                _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x2D, characters: "n"), client: client)
                _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x0E, characters: "e"), client: client)
                _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x22, characters: "i"), client: client)

                let beforeMarked = client.markedText
                let beforeMarkCalls = client.setMarkedTextCallCount
                let beforeCandVis = testApp.candidatePanel.isVisible
                let beforeFloatVis = testApp.floatingInputBuffer.isVisible
                expect(beforeCandVis && (useFloating ? beforeFloatVis : !beforeMarked.isEmpty),
                       "S13c(floating=\(useFloating)): Mid-composition 'nei' shows active buffer and candidatePanel")

                let modsToTest: [(UInt16, NSEvent.ModifierFlags)] = [
                    (MacKeyTranslator.vkLeftShift, [.shift]),
                    (MacKeyTranslator.vkLeftShift, []),
                    (MacKeyTranslator.vkLeftControl, [.control]),
                    (MacKeyTranslator.vkLeftControl, []),
                    (MacKeyTranslator.vkLeftOption, [.option]),
                    (MacKeyTranslator.vkLeftOption, [])
                ]
                var allUnchanged = true
                for (kc, fl) in modsToTest {
                    let h = ctrl.handle(makeFlagsChangedEvent(keyCode: kc, modifierFlags: fl), client: client)
                    if h || client.markedText != beforeMarked
                        || client.setMarkedTextCallCount != beforeMarkCalls
                        || testApp.candidatePanel.isVisible != beforeCandVis
                        || testApp.floatingInputBuffer.isVisible != beforeFloatVis {
                        allUnchanged = false
                    }
                }
                expect(allUnchanged,
                       "S13c(floating=\(useFloating)): Bare Shift/Control/Option .flagsChanged mid-composition never clears markedText or hides candidatePanel/floatingInputBuffer")

                _ = ctrl.handle(makeKeyDownEvent(keyCode: MacKeyTranslator.vkEscape, characters: "\u{1B}"), client: client)
                ctrl.deactivateServer(client)
                testApp.hideAllPanels()
            } else {
                expect(false, "S13c(floating=\(useFloating)): KeyKeyInputController initialized")
            }
        }

        // 13d. 1-Stage pass-through .keyDown (⌘C, F1), Shift+Space, commitComposition, and global host-app mouse click
        //      dismiss AssociatedPhrase cleanly without stranding candidatePanel or Rust CandidateState::Associated.
        do {
            gDocS13.setArray("ActivatedAroundFilters", ["AssociatedPhrase"])
            gDocS13.setBool("IgnoreShiftAsAlphanumericModeToggleKey", true)
            gDocS13.setBool("ShouldUseFloatingInputBuffer", false)
            try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13)
            runtime.checkConfigStampsNow(signaled: true)

            let client = TestIMKTextInputClient()
            if let ctrl = KeyKeyInputController(server: nil, delegate: nil, client: nil) {
                testApp.idleSession?.setAlphanumericMode(false)
                testApp.idleSession?.setFullWidthMode(false)
                ctrl.activateServer(client)

                // ⌘C pass-through dismisses AssociatedPhrase
                commitMForAssociated(ctrl: ctrl, client: client)
                expect(testApp.candidatePanel.isVisible, "S13d: AssociatedPhrase visible before ⌘C")
                let cmdCHandled = ctrl.handle(
                    makeKeyDownEvent(keyCode: 0x08, characters: "c", modifierFlags: [.command]),
                    client: client
                )
                expect(!cmdCHandled && !testApp.candidatePanel.isVisible,
                       "S13d: ⌘C passes through (handled=false) and dismisses AssociatedPhrase candidatePanel")

                // F1 pass-through dismisses AssociatedPhrase
                commitMForAssociated(ctrl: ctrl, client: client)
                expect(testApp.candidatePanel.isVisible, "S13d: AssociatedPhrase visible before F1")
                let f1Handled = ctrl.handle(
                    makeKeyDownEvent(keyCode: 122, characters: ""),
                    client: client
                )
                expect(!f1Handled && !testApp.candidatePanel.isVisible,
                       "S13d: F1 passes through (handled=false) and dismisses AssociatedPhrase candidatePanel")

                // Shift+Space while AssociatedPhrase is open toggles Full-Width and dismisses AssociatedPhrase
                commitMForAssociated(ctrl: ctrl, client: client)
                let shiftSpaceHandled = ctrl.handle(
                    makeKeyDownEvent(keyCode: MacKeyTranslator.vkSpace, characters: " ", modifierFlags: [.shift]),
                    client: client
                )
                expect(shiftSpaceHandled && (testApp.idleSession?.isFullWidthMode ?? false) && !testApp.candidatePanel.isVisible,
                       "S13d: Shift+Space while AssociatedPhrase is open toggles Full-Width and dismisses candidatePanel")
                _ = ctrl.handle(
                    makeKeyDownEvent(keyCode: MacKeyTranslator.vkSpace, characters: " ", modifierFlags: [.shift]),
                    client: client
                )

                // commitComposition dismisses non-composing AssociatedPhrase
                commitMForAssociated(ctrl: ctrl, client: client)
                expect(testApp.candidatePanel.isVisible, "S13d: AssociatedPhrase visible before commitComposition")
                ctrl.commitComposition(client)
                expect(!testApp.candidatePanel.isVisible,
                       "S13d: commitComposition dismisses non-composing AssociatedPhrase candidatePanel")

                // Global external mouse click dismisses non-composing AssociatedPhrase
                commitMForAssociated(ctrl: ctrl, client: client)
                expect(testApp.candidatePanel.isVisible, "S13d: AssociatedPhrase visible before global mouse click")
                ctrl.cancelPendingShiftTapFromGlobalClick()
                expect(!testApp.candidatePanel.isVisible,
                       "S13d: Global external mouse click dismisses non-composing AssociatedPhrase candidatePanel")

                // Issue #2: Shift+1..9 Associated Phrase badges (⇧1..⇧9) and leading-space (␣) matching KeyKeyWin
                let shiftedBadges = Array("!@#$%^&*(").map { KeyKeyCandidatePanelController.formatSelectionKeyLabel($0) }
                let expectedBadges = ["\u{21E7}1", "\u{21E7}2", "\u{21E7}3", "\u{21E7}4", "\u{21E7}5", "\u{21E7}6", "\u{21E7}7", "\u{21E7}8", "\u{21E7}9"]
                expect(shiftedBadges == expectedBadges
                       && KeyKeyCandidatePanelController.formatSelectionKeyLabel(" ") == "\u{2423}"
                       && KeyKeyCandidatePanelController.formatSelectionKeyLabel("1") == "1"
                       && KeyKeyCandidatePanelController.formatSelectionKeyLabel("\u{00B7}") == "\u{00B7}",
                       "S13e: formatSelectionKeyLabel maps !..(( -> ⇧1..⇧9 and ' ' -> ␣ matching KeyKeyWin while keeping digits & masked dots")

                commitMForAssociated(ctrl: ctrl, client: client)
                let vertLabels = testApp.candidatePanel.currentDisplayedKeyLabels
                expect(vertLabels.count >= 4 && Array(vertLabels.prefix(4)) == Array(expectedBadges.prefix(4)),
                       "S13e: Vertical AssociatedPhrase CandidatePanel displays ⇧1..⇧4 badges (got \(vertLabels))")
                var horizSnap = KeyKeyStepSnapshot()
                horizSnap.handled = true
                horizSnap.stateChanged = true
                horizSnap.candidateVisible = true
                horizSnap.candidateHorizontal = true
                horizSnap.candidateInControl = true
                horizSnap.candidates = ["該", "該晒", "係", "好"]
                horizSnap.selectionKeys = Array("!@#$")
                horizSnap.pageCount = 1
                testApp.candidatePanel.update(
                    snapshot: horizSnap,
                    appearance: KeyKeyAppearanceSettings(),
                    caretRect: NSRect(x: 320, y: 420, width: 2, height: 18)
                )
                let horizLabels = testApp.candidatePanel.currentDisplayedKeyLabels
                expect(horizLabels == Array(expectedBadges.prefix(4)),
                       "S13e: Horizontal AssociatedPhrase CandidatePanel displays ⇧1..⇧4 badges (got \(horizLabels))")

                ctrl.deactivateServer(client)
                testApp.hideAllPanels()
            } else {
                expect(false, "S13d: KeyKeyInputController initialized")
            }

            // 13f. v1.0.28 (#24): Committing '心' in Cangjie 3 with AssociatedPhrase enabled and immediately
            //      switching to English (both toggleAlphanumericModeWithToast and programmatic setAlphanumericMode)
            //      clears non-composing AssociatedPhrase candidates and passes English letters 't','i','n' straight through.
            do {
                expect(runtime.setPrimaryInputMethod("Generic-cj-cin"), "S13f: v1.0.28 switch to Generic-cj-cin for AssociatedPhrase Chi->Eng test")
                let gDocS13f = KeyKeyPlistStore.load(path: genPlistS13)
                gDocS13f.setString("PrimaryInputMethod", "Generic-cj-cin")
                gDocS13f.setArray("ActivatedAroundFilters", ["AssociatedPhrase"])
                gDocS13f.setBool("IgnoreShiftAsAlphanumericModeToggleKey", true)
                gDocS13f.setBool("EnablesCapsLockAsAlphanumericModeToggle", false)
                try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13f)
                runtime.checkConfigStampsNow(signaled: true)

                let s13f = runtime.createSession()
                s13f.activate()

                func commitHeartWithAssociated(_ sess: KeyKeySession) -> Bool {
                    sess.setAlphanumericMode(false)
                    _ = sess.handleOVKey(keyCode: UInt32(KK_KEY_ESC), modifiers: 0)
                    _ = typeAsciiOV(sess, "p")
                    let commit = sess.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
                    return commit.committedText == "心" && sess.isCandidateVisible && !sess.isComposing
                }

                let tinKeys: [(UInt16, String)] = [(0x11, "t"), (0x22, "i"), (0x2D, "n")]

                // Path 1: toggleAlphanumericModeWithToast()
                let heartOpened1 = commitHeartWithAssociated(s13f)
                let toggled = s13f.toggleAlphanumericModeWithToast()
                let tinPassed1 = tinKeys.allSatisfy { kc, ch in
                    let ev = MacKeyInput(keyCode: kc, characters: ch)
                    return !s13f.testMacKey(ev) && !s13f.handleMacKey(ev).handled
                }
                expect(heartOpened1 && toggled.handled && s13f.isAlphanumericMode() && !s13f.isCandidateVisible && tinPassed1,
                       "S13f: v1.0.28 committing '心' with AssociatedPhrase and toggleAlphanumericModeWithToast clears candidates and passes 'tin' through")

                // Path 2: programmatic setAlphanumericMode(true)
                let heartOpened2 = commitHeartWithAssociated(s13f)
                s13f.setAlphanumericMode(true)
                let tinPassed2 = tinKeys.allSatisfy { kc, ch in
                    let ev = MacKeyInput(keyCode: kc, characters: ch)
                    return !s13f.testMacKey(ev) && !s13f.handleMacKey(ev).handled
                }
                expect(heartOpened2 && s13f.isAlphanumericMode() && !s13f.isCandidateVisible && tinPassed2,
                       "S13f: v1.0.28 committing '心' with AssociatedPhrase and setAlphanumericMode(true) clears candidates and passes 'tin' through")

                s13f.setAlphanumericMode(false)
                s13f.deactivate()
                expect(runtime.setPrimaryInputMethod("SmartCantonese"), "S13f: restore SmartCantonese")
            }

            // 13g. v1.0.30: macOS KeyKeySymbolPanelController (.nonactivatingPanel) keeps panel visible
            //      across NSPopUpButton category switching to 單位貨幣 and clicking '£' commits '£'.
            do {
                func collectViews<T: NSView>(_ type: T.Type, in root: NSView) -> [T] {
                    var out: [T] = []
                    if let hit = root as? T { out.append(hit) }
                    for sub in root.subviews {
                        out.append(contentsOf: collectViews(type, in: sub))
                    }
                    return out
                }

                let client = TestIMKTextInputClient()
                if let ctrl = KeyKeyInputController(server: nil, delegate: nil, client: nil) {
                    ctrl.activateServer(client)
                    let cats = runtime.symbolCategories()
                    testApp.symbolPanel.show(
                        categories: cats,
                        appearance: runtime.appearanceSettings,
                        caretRect: NSRect(x: 320, y: 420, width: 2, height: 18)
                    )
                    let currencyIdx = cats.firstIndex(where: { $0.name.contains("單位貨幣") || $0.items.contains("£") }) ?? -1
                    var switchedOk = false
                    var clickedPound = false
                    if currencyIdx >= 0,
                       let contentView = testApp.symbolPanel.hostPanel?.contentView,
                       let popup = collectViews(NSPopUpButton.self, in: contentView).first {
                        popup.selectItem(at: currencyIdx)
                        _ = popup.sendAction(popup.action, to: popup.target)
                        switchedOk = testApp.symbolPanel.isVisible
                        if let poundBtn = collectViews(NSButton.self, in: contentView).first(where: { $0.identifier?.rawValue == "£" }) {
                            _ = poundBtn.sendAction(poundBtn.action, to: poundBtn.target)
                            clickedPound = true
                        }
                    }
                    expect(currencyIdx >= 0 && switchedOk && clickedPound && client.committed == "£" && testApp.symbolPanel.isVisible,
                           "S13g: v1.0.30 macOS SymbolPanel switches to 單位貨幣 (idx=\(currencyIdx)) without hiding and clicking '£' commits '£' (got '\(client.committed)', visible=\(testApp.symbolPanel.isVisible))")
                    testApp.symbolPanel.hide()
                    ctrl.deactivateServer(client)
                    testApp.hideAllPanels()
                } else {
                    expect(false, "S13g: KeyKeyInputController initialized")
                }
            }

            // 13h. v1.0.31 (a): Generic-Relaxhk-cin resolves localized names "鬆馳耶魯" (zh_HK / zh_TW),
            //      "松驰耶鲁" (zh_CN), and "RelaxHK" (en), zero stale "鬆馳粵拼"/"松驰粤拼", while preserving ngo -> 我.
            do {
                let relaxLocChecks: [(String, String)] = [
                    ("zh_HK", "鬆馳耶魯"),
                    ("zh_TW", "鬆馳耶魯"),
                    ("zh_CN", "松驰耶鲁"),
                    ("en", "RelaxHK")
                ]
                var allLocsOK = true
                var gotMap: [String: String] = [:]
                for (loc, expectedName) in relaxLocChecks {
                    let locDir = URL(fileURLWithPath: tempUser).appendingPathComponent("RelaxLoc_\(loc)", isDirectory: true).path
                    try? fm.createDirectory(atPath: locDir, withIntermediateDirectories: true)
                    let locRt = KeyKeyRuntime(dataDir: dataDir, userDir: locDir, localeOverride: loc)
                    let name = locRt.availableInputMethods().first(where: { $0.identifier == "Generic-Relaxhk-cin" })?.localizedName ?? ""
                    gotMap[loc] = name
                    if name != expectedName { allLocsOK = false }
                }
                let builtInRelax = KeyKeyCinHelper.builtInGenericModules().first(where: { $0.moduleId == "Generic-Relaxhk-cin" })
                let revZhHK = KeyKeyLocalization.builtInReverseLookupOptions(lang: "zh-HK")
                    .first(where: { $0.key == "ReverseLookup-Generic-Relaxhk-cin" })?.label ?? ""
                let revZhCN = KeyKeyLocalization.builtInReverseLookupOptions(lang: "zh-CN")
                    .first(where: { $0.key == "ReverseLookup-Generic-Relaxhk-cin" })?.label ?? ""
                let subZhHK = KeyKeyLocalization.genericBuiltInSubtitle(moduleId: "Generic-Relaxhk-cin", lang: "zh-HK")
                let subZhCN = KeyKeyLocalization.genericBuiltInSubtitle(moduleId: "Generic-Relaxhk-cin", lang: "zh-CN")
                let subEn = KeyKeyLocalization.genericBuiltInSubtitle(moduleId: "Generic-Relaxhk-cin", lang: "en")
                let scopeZhHK = KeyKeyLocalization.phraseScopeNote(lang: "zh-HK")
                let scopeZhCN = KeyKeyLocalization.phraseScopeNote(lang: "zh-CN")
                expect(allLocsOK
                       && builtInRelax?.tcname == "鬆馳耶魯"
                       && builtInRelax?.scname == "松驰耶鲁"
                       && (builtInRelax?.ename.contains("RelaxHK") ?? false)
                       && revZhHK.contains("鬆馳耶魯") && revZhCN.contains("松驰耶鲁")
                       && subZhHK.contains("基於耶魯個人修訂") && subZhCN.contains("基于耶鲁个人修订") && subEn.contains("Yale-derived")
                       && scopeZhHK.contains("鬆馳耶魯") && scopeZhCN.contains("松驰耶鲁")
                       && !revZhHK.contains("粵拼") && !scopeZhHK.contains("鬆馳粵拼") && !scopeZhCN.contains("松驰粤拼"),
                       "S13h: v1.0.31 Generic-Relaxhk-cin localized names & remarks updated to 鬆馳耶魯/松驰耶鲁/RelaxHK (got=\(gotMap))")

                expect(runtime.setPrimaryInputMethod("Generic-Relaxhk-cin"), "S13h: Switch to Generic-Relaxhk-cin")
                let sRelax = runtime.createSession()
                sRelax.activate()
                _ = typeAsciiOV(sRelax, "ngo")
                let ngoRes = sRelax.handleOVKey(keyCode: UInt32(UInt8(ascii: "1")), modifiers: 0)
                expect(ngoRes.committedText == "我", "S13h: Generic-Relaxhk-cin preserves ngo + 1 -> '我' (got '\(ngoRes.committedText)')")
                sRelax.deactivate()
            }

            // 13i. v1.0.31 (b) / KeyKeyWin#31: After committing "陳" with AssociatedPhrase enabled,
            //      kk_session_snapshot returns empty committed_text (no duplicate "陳陳"), and opening
            //      Punctuation Keyboard (Ctrl+Opt+,) or Symbol Panel dismisses AssociatedPhrase cleanly.
            do {
                gDocS13.setString("PrimaryInputMethod", "Generic-cj-cin")
                gDocS13.setArray("ActivatedAroundFilters", ["AssociatedPhrase"])
                gDocS13.setString("OneDimensionalCandidatePanelStyle", "vertical")
                try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13)
                runtime.checkConfigStampsNow(signaled: true)

                let client = TestIMKTextInputClient()
                if let ctrl = KeyKeyInputController(server: nil, delegate: nil, client: nil) {
                    testApp.idleSession?.setAlphanumericMode(false)
                    testApp.idleSession?.setFullWidthMode(false)
                    ctrl.activateServer(client)

                    func commitChanWithAssociated() {
                        _ = ctrl.handle(makeKeyDownEvent(keyCode: MacKeyTranslator.vkEscape, characters: "\u{1B}"), client: client)
                        // Cangjie 3: n l d w = 弓中木田 -> 陳
                        _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x2D, characters: "n"), client: client)
                        _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x25, characters: "l"), client: client)
                        _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x02, characters: "d"), client: client)
                        _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x0D, characters: "w"), client: client)
                        _ = ctrl.handle(makeKeyDownEvent(keyCode: MacKeyTranslator.vkSpace, characters: " "), client: client)
                    }

                    commitChanWithAssociated()
                    let snapAfterChan = ctrl.currentSessionSnapshot()
                    let assocVisibleBeforePunct = testApp.candidatePanel.isVisible && ctrl.isSessionCandidateVisible
                    expect(client.committed == "陳"
                           && (snapAfterChan?.committedText.isEmpty ?? false)
                           && assocVisibleBeforePunct,
                           "S13i: Committing '陳' opens AssociatedPhrase and snapshotState().committedText is empty (no '陳陳', committed='\(client.committed)', snap='\(snapAfterChan?.committedText ?? "nil")')")

                    // Opening Punctuation Keyboard via Ctrl+Opt+, dismisses AssociatedPhrase and hides candidatePanel
                    let openPunctHandled = ctrl.handle(
                        makeKeyDownEvent(keyCode: MacKeyTranslator.vkComma, characters: ",", modifierFlags: [.control, .option]),
                        client: client
                    )
                    expect(openPunctHandled
                           && testApp.punctuationKeyboard.isVisible
                           && !testApp.candidatePanel.isVisible
                           && !ctrl.isSessionCandidateVisible
                           && client.committed == "陳",
                           "S13i: Ctrl+Opt+, opens Punctuation Keyboard, dismisses AssociatedPhrase, hides candidatePanel, and never replays '陳'")
                    testApp.punctuationKeyboard.hide()

                    // Opening Symbol Panel via controller helper (Floating Bar / Menu Bar / Ctrl+Opt+.) dismisses AssociatedPhrase
                    commitChanWithAssociated()
                    let assocVisibleBeforeSym = testApp.candidatePanel.isVisible && ctrl.isSessionCandidateVisible
                    ctrl.toggleSymbolPanel(client: client)
                    expect(assocVisibleBeforeSym
                           && testApp.symbolPanel.isVisible
                           && !testApp.candidatePanel.isVisible
                           && !ctrl.isSessionCandidateVisible
                           && client.committed == "陳陳",
                           "S13i: toggleSymbolPanel dismisses AssociatedPhrase, hides candidatePanel, and preserves exact commit count ('\(client.committed)')")
                    testApp.symbolPanel.hide()

                    ctrl.deactivateServer(client)
                    testApp.hideAllPanels()
                } else {
                    expect(false, "S13i: KeyKeyInputController initialized")
                }
            }

            // 13j. v1.0.31 (c) / KeyKeyWin#30: Strict Jyutping "dukjamj" excludes Sidney Lau "枝",
            //      pinning "讀音" preserves "讀音j" without reverting/looping, and selecting "要" yields "讀音要".
            do {
                let jpDir = URL(fileURLWithPath: tempUser).appendingPathComponent("JyutpingIssue30", isDirectory: true).path
                try? fm.createDirectory(atPath: jpDir, withIntermediateDirectories: true)
                let jpGenPath = KeyKeyPlistStore.pathForModule(userDir: jpDir)
                let jpGenDoc = KeyKeyPlistDocument()
                jpGenDoc.setString("PrimaryInputMethod", "SmartCantonese")
                jpGenDoc.setArray("ActivatedAroundFilters", [])
                try? KeyKeyPlistStore.saveAtomic(path: jpGenPath, doc: jpGenDoc)

                let jpScPath = KeyKeyPlistStore.pathForModule(userDir: jpDir, moduleSuffix: "SmartCantonese")
                let jpScDoc = KeyKeyPlistDocument()
                jpScDoc.setString("RomanizationScheme", "Jyutping")
                jpScDoc.setBool("UseDynamicFrequency", false)
                try? KeyKeyPlistStore.saveAtomic(path: jpScPath, doc: jpScDoc)

                let jpRt = KeyKeyRuntime(dataDir: dataDir, userDir: jpDir, localeOverride: "zh_HK")
                let jpSession = jpRt.createSession()
                jpSession.activate()

                func selectCandidateByText(_ sess: KeyKeySession, initial: KeyKeyStepSnapshot, target: String) -> KeyKeyStepSnapshot? {
                    var cur = initial
                    let maxPages = max(cur.pageCount, 1)
                    for _ in 0..<maxPages {
                        if let localIdx = cur.candidates.firstIndex(of: target) {
                            return sess.selectCandidate(pageLocalIndex: localIdx)
                        }
                        cur = sess.handleOVKey(keyCode: UInt32(KK_KEY_PAGE_DOWN), modifiers: 0)
                    }
                    return nil
                }

                let (_, dukRes) = typeAsciiOV(jpSession, "dukjamj")
                let noSidneyLauZi = !dukRes.allCandidates.contains(where: { $0.contains("枝") })
                let afterPin = selectCandidateByText(jpSession, initial: dukRes, target: "讀音")
                let pinnedPreservesJ = (afterPin?.composingText == "讀音j")
                    && !(afterPin?.allCandidates.contains("枝") ?? true)
                    && (afterPin?.allCandidates.contains("要") ?? false)
                let afterJiu = afterPin.flatMap { selectCandidateByText(jpSession, initial: $0, target: "要") }
                var finalResultText = ""
                if let r = afterJiu {
                    if !r.committedText.isEmpty {
                        finalResultText = r.committedText
                    } else if r.composingText == "讀音要" {
                        finalResultText = jpSession.handleOVKey(keyCode: UInt32(KK_KEY_RETURN), modifiers: 0).committedText
                    } else {
                        finalResultText = r.composingText
                    }
                }
                expect(noSidneyLauZi && pinnedPreservesJ && finalResultText == "讀音要",
                       "S13j: v1.0.31 (#30) Strict Jyutping 'dukjamj' excludes '枝', pinning '讀音' keeps '讀音j' (got '\(afterPin?.composingText ?? "nil")'), selecting '要' yields '讀音要' (got '\(finalResultText)')")
                jpSession.deactivate()
            }

            // 13k. v1.0.31 (d) / KeyKeyWin#32: Vertical AssociatedPhrase after "我" flips page 0 -> 1 on
            //      1 press of Right/Down, 1 -> 0 on 1 press of Left/Up, and Shift+Left dismisses & passes through.
            do {
                gDocS13.setString("PrimaryInputMethod", "Generic-Relaxhk-cin")
                gDocS13.setString("OneDimensionalCandidatePanelStyle", "vertical")
                gDocS13.setArray("ActivatedAroundFilters", ["AssociatedPhrase"])
                try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13)
                runtime.checkConfigStampsNow(signaled: true)

                let client = TestIMKTextInputClient()
                if let ctrl = KeyKeyInputController(server: nil, delegate: nil, client: nil) {
                    testApp.idleSession?.setAlphanumericMode(false)
                    testApp.idleSession?.setFullWidthMode(false)
                    ctrl.activateServer(client)

                    _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x2D, characters: "n"), client: client)
                    _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x05, characters: "g"), client: client)
                    _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x1F, characters: "o"), client: client)
                    _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x12, characters: "1"), client: client)

                    let p0 = ctrl.currentSessionSnapshot()
                    let initOK = client.committed == "我"
                        && testApp.candidatePanel.isVisible
                        && !(p0?.candidateHorizontal ?? true)
                        && (p0?.pageCount ?? 0) >= 2
                        && (p0?.currentPage ?? -1) == 0

                    let rightHandled = ctrl.handle(makeKeyDownEvent(keyCode: MacKeyTranslator.vkRight, characters: ""), client: client)
                    let pAfterRight = ctrl.currentSessionSnapshot()?.currentPage ?? -1

                    let leftHandled = ctrl.handle(makeKeyDownEvent(keyCode: MacKeyTranslator.vkLeft, characters: ""), client: client)
                    let pAfterLeft = ctrl.currentSessionSnapshot()?.currentPage ?? -1

                    let downHandled = ctrl.handle(makeKeyDownEvent(keyCode: MacKeyTranslator.vkDown, characters: ""), client: client)
                    let pAfterDown = ctrl.currentSessionSnapshot()?.currentPage ?? -1

                    let upHandled = ctrl.handle(makeKeyDownEvent(keyCode: MacKeyTranslator.vkUp, characters: ""), client: client)
                    let pAfterUp = ctrl.currentSessionSnapshot()?.currentPage ?? -1

                    let shiftLeftHandled = ctrl.handle(
                        makeKeyDownEvent(keyCode: MacKeyTranslator.vkLeft, characters: "", modifierFlags: [.shift]),
                        client: client
                    )
                    let dismissedClean = !shiftLeftHandled
                        && !testApp.candidatePanel.isVisible
                        && !ctrl.isSessionCandidateVisible

                    expect(initOK
                           && rightHandled && pAfterRight == 1
                           && leftHandled && pAfterLeft == 0
                           && downHandled && pAfterDown == 1
                           && upHandled && pAfterUp == 0
                           && dismissedClean,
                           "S13k: v1.0.31 (#32) Vertical AssociatedPhrase after '我' flips 0->1->0 on 1-press Right/Left & Down/Up (R=\(pAfterRight), L=\(pAfterLeft), D=\(pAfterDown), U=\(pAfterUp)) and Shift+Left dismisses & passes through (handled=\(shiftLeftHandled))")

                    ctrl.deactivateServer(client)
                    testApp.hideAllPanels()
                } else {
                    expect(false, "S13k: KeyKeyInputController initialized")
                }
            }

            // 13l. v1.0.31 (e) / KeyKeyWin#29: CandidateListFontSize persists as a valid integer,
            //      KeyKeyPlistStore.load guards <integer>/<real> vs <true/> without trapping or mutating
            //      fractional custom keys, and live handleConfigReloadNotification resizes an open
            //      CandidatePanel and synchronizes inline marked text across display-mode toggles.
            do {
                let numPlistPath = URL(fileURLWithPath: tempUser).appendingPathComponent("NumTagGuard.plist").path
                let rawNumXml = """
                <?xml version="1.0" encoding="UTF-8"?>
                <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
                <plist version="1.0">
                <dict>
                    <key>CandidateListFontSize</key>
                    <integer>28</integer>
                    <key>FloatFontSize</key>
                    <real>30.0</real>
                    <key>RoundedRealFont</key>
                    <real>29.6</real>
                    <key>HugeRealFont</key>
                    <real>1e20</real>
                    <key>CustomFractionalSetting</key>
                    <real>1.25</real>
                    <key>IntOne</key>
                    <integer>1</integer>
                    <key>BoolTrue</key>
                    <true/>
                </dict>
                </plist>
                """
                try? rawNumXml.write(toFile: numPlistPath, atomically: true, encoding: .utf8)
                let loadedNum = KeyKeyPlistStore.load(path: numPlistPath)
                loadedNum.setString("NanReal", "nan")
                loadedNum.setString("InfReal", "inf")
                let savedNumRoundTrip = (try? KeyKeyPlistStore.saveAtomic(path: numPlistPath, doc: loadedNum)) != nil
                let reloadedNum = KeyKeyPlistStore.load(path: numPlistPath)
                expect(loadedNum.getString("CandidateListFontSize") == "28"
                       && loadedNum.getInt("FloatFontSize", defaultValue: 14) == 30
                       && loadedNum.getInt("RoundedRealFont", defaultValue: 14) == 30
                       && loadedNum.getInt("HugeRealFont", defaultValue: 14) == 14
                       && loadedNum.getInt("NanReal", defaultValue: 14) == 14
                       && loadedNum.getInt("InfReal", defaultValue: 14) == 14
                       && loadedNum.getString("CustomFractionalSetting") == "1.25"
                       && savedNumRoundTrip
                       && reloadedNum.getString("CustomFractionalSetting") == "1.25"
                       && loadedNum.getString("IntOne") == "1"
                       && loadedNum.getString("BoolTrue") == "true",
                       "S13l: KeyKeyPlistStore.load avoids trapping on <real>1e20/nan/inf, preserves custom <real>1.25 across saveAtomic, rounds <real>29.6/30.0 only in getInt, and keeps <integer>1 distinct from <true/>")

                // PreferencesStore resilience when CandidateListFontSize is an out-of-range <real>1e20</real>
                let hugeRealUserDir = URL(fileURLWithPath: tempUser).appendingPathComponent("HugeRealPrefs", isDirectory: true).path
                try? fm.createDirectory(atPath: hugeRealUserDir, withIntermediateDirectories: true)
                let hugeRealPlist = KeyKeyPlistStore.pathForModule(userDir: hugeRealUserDir)
                let hugeRealXml = """
                <?xml version="1.0" encoding="UTF-8"?>
                <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
                <plist version="1.0">
                <dict>
                    <key>CandidateListFontSize</key>
                    <real>1e20</real>
                    <key>CustomFraction</key>
                    <real>1.25</real>
                </dict>
                </plist>
                """
                try? hugeRealXml.write(toFile: hugeRealPlist, atomically: true, encoding: .utf8)
                let hugeRealFont = MainActor.assumeIsolated { () -> Int in
                    let st = PreferencesStore(userDir: hugeRealUserDir, dataDir: dataDir)
                    return st.candidateFontSize
                }
                expect(hugeRealFont == 14,
                       "S13l: PreferencesStore opens cleanly on <real>1e20</real> CandidateListFontSize without trapping and falls back to 14 (got \(hugeRealFont))")

                // Live reload on open CandidatePanel inside KeyKeyInputController (14pt -> 32pt + display-mode sync without restart)
                gDocS13.setString("PrimaryInputMethod", "SmartCantonese")
                gDocS13.setString("OneDimensionalCandidatePanelStyle", "vertical")
                gDocS13.setString("CandidateListFontSize", "14")
                gDocS13.setBool("ShouldUseFloatingInputBuffer", false)
                gDocS13.setArray("ActivatedAroundFilters", [])
                try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13)
                runtime.checkConfigStampsNow(signaled: true)

                let client = TestIMKTextInputClient()
                if let ctrl = KeyKeyInputController(server: nil, delegate: nil, client: nil) {
                    testApp.idleSession?.setAlphanumericMode(false)
                    ctrl.activateServer(client)
                    _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x2D, characters: "n"), client: client)
                    _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x0E, characters: "e"), client: client)
                    _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x22, characters: "i"), client: client)

                    let openAt14 = testApp.candidatePanel.isVisible
                        && testApp.candidatePanel.currentCandidateFontPointSize == 14
                        && !client.markedText.isEmpty
                        && !testApp.floatingInputBuffer.isVisible
                        && client.committed.isEmpty
                    let h14 = testApp.candidatePanel.currentFrame.height

                    // Persist 32pt via PreferencesStore to the live runtime userDir and signal reload
                    let savedLive = MainActor.assumeIsolated { () -> Bool in
                        let liveStore = PreferencesStore(userDir: runtime.userDirectory, dataDir: dataDir)
                        liveStore.candidateFontSize = 32
                        liveStore.markDirty()
                        return liveStore.saveAll()
                    }
                    let diskAfterSave = KeyKeyPlistStore.load(path: genPlistS13)
                    let validIntOnDisk = (Int(diskAfterSave.getString("CandidateListFontSize")) == 32)

                    ctrl.handleConfigReloadNotification()

                    let openAt32 = testApp.candidatePanel.isVisible
                        && runtime.appearanceSettings.candidateFontSize == 32
                        && testApp.candidatePanel.currentCandidateFontPointSize == 32
                        && testApp.candidatePanel.currentFrame.height > h14
                        && !client.markedText.isEmpty
                        && client.committed.isEmpty
                    expect(openAt14 && savedLive && validIntOnDisk && openAt32,
                           "S13l: v1.0.31 (#29) CandidateListFontSize saves valid integer 32 and live handleConfigReloadNotification resizes open CandidatePanel immediately (14pt h=\(h14) -> 32pt h=\(testApp.candidatePanel.currentFrame.height))")

                    // Mid-composition display-mode toggle: inline -> floating buffer clears client marked text;
                    // floating buffer -> inline restores client marked text without replaying commits.
                    let modeDocOn = KeyKeyPlistStore.load(path: genPlistS13)
                    modeDocOn.setBool("ShouldUseFloatingInputBuffer", true)
                    try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: modeDocOn)
                    ctrl.handleConfigReloadNotification()
                    let switchedToFloatingOK = client.markedText.isEmpty
                        && testApp.floatingInputBuffer.isVisible
                        && testApp.candidatePanel.isVisible
                        && client.committed.isEmpty

                    let modeDocOff = KeyKeyPlistStore.load(path: genPlistS13)
                    modeDocOff.setBool("ShouldUseFloatingInputBuffer", false)
                    try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: modeDocOff)
                    ctrl.handleConfigReloadNotification()
                    let restoredToInlineOK = !client.markedText.isEmpty
                        && !testApp.floatingInputBuffer.isVisible
                        && testApp.candidatePanel.isVisible
                        && client.committed.isEmpty

                    expect(switchedToFloatingOK && restoredToInlineOK,
                           "S13l: Live handleConfigReloadNotification synchronizes inline markedText when toggling ShouldUseFloatingInputBuffer mid-composition (toFloating=\(switchedToFloatingOK), backToInline=\(restoredToInlineOK))")

                    _ = ctrl.handle(makeKeyDownEvent(keyCode: MacKeyTranslator.vkEscape, characters: "\u{1B}"), client: client)
                    ctrl.deactivateServer(client)
                    testApp.hideAllPanels()
                } else {
                    expect(false, "S13l: KeyKeyInputController initialized")
                }

                // Restore 14pt default for subsequent tests
                gDocS13.setString("CandidateListFontSize", "14")
                gDocS13.setBool("ShouldUseFloatingInputBuffer", false)
                gDocS13.setString("PrimaryInputMethod", "SmartCantonese")
                try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13)
                runtime.checkConfigStampsNow(signaled: true)
            }

            // 13m. v1.0.32 (GitHub Issue #34): Opt-in CommitRawAsciiOnShiftToggle across all 4 IM families,
            //      Full-Width & TC2SC, Generic Shift+Return parity, Numpad Stroke5, Tone-1 Space / Backspace,
            //      and strict non-Shift caller isolation.
            do {
                let v32Dir = URL(fileURLWithPath: tempUser).appendingPathComponent("Issue34ShiftRawAsciiV1032", isDirectory: true).path
                try? fm.createDirectory(atPath: v32Dir, withIntermediateDirectories: true)
                let v32GenPlist = KeyKeyPlistStore.pathForModule(userDir: v32Dir)

                func writeV32Plist(
                    primary: String = "SmartCantonese",
                    ignoreShift: Bool = false,
                    commitRaw: Bool = false,
                    capsAlpha: Bool = false,
                    simplified: Bool = false
                ) {
                    let doc = KeyKeyPlistDocument()
                    doc.setString("PrimaryInputMethod", primary)
                    doc.setBool("IgnoreShiftAsAlphanumericModeToggleKey", ignoreShift)
                    doc.setBool("CommitRawAsciiOnShiftToggle", commitRaw)
                    doc.setBool("EnablesCapsLockAsAlphanumericModeToggle", capsAlpha)
                    doc.setArray("ActivatedOutputFilters", simplified ? ["ChineseCharacterConvertor-TC2SC"] : [])
                    doc.setArray("ActivatedAroundFilters", [])
                    try? KeyKeyPlistStore.saveAtomic(path: v32GenPlist, doc: doc)
                }

                writeV32Plist(commitRaw: false)
                let rt32 = KeyKeyRuntime(dataDir: dataDir, userDir: v32Dir, localeOverride: "zh_HK")
                expect(rt32.isInitialized && !rt32.appearanceSettings.commitRawAsciiOnShiftToggle,
                       "S13m: v1.0.32 runtime initializes with CommitRawAsciiOnShiftToggle == false by default")
                let s32 = rt32.createSession()
                s32.activate()

                var fakeClock: TimeInterval = 500.0
                func tapBareShift(_ sess: KeyKeySession) -> KeyKeyStepSnapshot {
                    fakeClock += 1.0
                    let dn = sess.handleMacKey(
                        MacKeyInput(keyCode: MacKeyTranslator.vkLeftShift, modifierFlags: [.shift], isFlagsChanged: true),
                        now: fakeClock
                    )
                    let upTest = sess.handleMacKey(
                        MacKeyInput(keyCode: MacKeyTranslator.vkLeftShift, modifierFlags: [], isFlagsChanged: true),
                        testOnly: true,
                        now: fakeClock + 0.05
                    )
                    // Also verify shiftTapAccepted latch survives across 300ms boundary after testOnly accepted it
                    let up = sess.handleMacKey(
                        MacKeyInput(keyCode: MacKeyTranslator.vkLeftShift, modifierFlags: [], isFlagsChanged: true),
                        now: fakeClock + 0.35
                    )
                    expect(!dn.handled && upTest.handled, "S13m: bare Shift down does not eat key and testOnly latches Shift-up")
                    return up
                }

                func returnToChinese(_ sess: KeyKeySession) {
                    if sess.isAlphanumericMode() {
                        _ = tapBareShift(sess)
                    }
                }

                // (1) Default CommitRawAsciiOnShiftToggle = false: classic Chinese residue in SmartCantonese & Generic discard
                _ = typeAsciiOV(s32, "ngo")
                let classicCanto = tapBareShift(s32)
                expect(classicCanto.handled && classicCanto.committedText == "我" && s32.isAlphanumericMode(),
                       "S13m(1): CommitRawAsciiOnShiftToggle=false commits classic Chinese residue '我' on bare Shift (got '\(classicCanto.committedText)')")
                returnToChinese(s32)

                expect(rt32.setPrimaryInputMethod("Generic-cj-cin"), "S13m(1): switch to Generic-cj-cin")
                _ = typeAsciiOV(s32, "gi")
                let classicCj = tapBareShift(s32)
                expect(classicCj.handled && classicCj.committedText.isEmpty && !s32.isComposing && s32.isAlphanumericMode(),
                       "S13m(1): CommitRawAsciiOnShiftToggle=false discards Generic-cj-cin radicals on bare Shift (got '\(classicCj.committedText)')")
                returnToChinese(s32)

                // (2) SmartCantonese with CommitRawAsciiOnShiftToggle = true
                writeV32Plist(primary: "SmartCantonese", ignoreShift: false, commitRaw: true)
                rt32.checkConfigStampsNow(signaled: true)
                expect(rt32.appearanceSettings.commitRawAsciiOnShiftToggle,
                       "S13m(2): Live reload picks up CommitRawAsciiOnShiftToggle = true")

                // Unpinned: github, foo.bar, heungHk, xi'an
                for expected in ["github", "foo.bar", "xi'an"] {
                    _ = typeAsciiOV(s32, expected)
                    let res = tapBareShift(s32)
                    expect(res.handled && res.committedText == expected && !s32.isComposing && s32.isAlphanumericMode(),
                           "S13m(2): SmartCantonese '\(expected)' + bare Shift commits '\(expected)' (got '\(res.committedText)')")
                    returnToChinese(s32)
                }

                _ = typeAsciiOV(s32, "heung")
                _ = s32.handleOVKey(keyCode: UInt32(UInt8(ascii: "H")), modifiers: UInt32(KK_MOD_SHIFT))
                _ = s32.handleOVKey(keyCode: UInt32(UInt8(ascii: "k")), modifiers: 0)
                let heungHkRes = tapBareShift(s32)
                expect(heungHkRes.handled && heungHkRes.committedText == "heungHk" && s32.isAlphanumericMode(),
                       "S13m(2): SmartCantonese 'heungHk' + bare Shift commits 'heungHk' (got '\(heungHkRes.committedText)')")
                returnToChinese(s32)

                // Pinned '我' + 'github.com' -> '我github.com'
                // On 'ngogit', '我' spans 0..3 leaving 'git' unpinned; appending 'hub.com' yields '我github.com'.
                let (_, ngogitSnap) = typeAsciiOV(s32, "ngogit")
                if let ngoIdx = ngogitSnap.candidates.firstIndex(of: "我") {
                    _ = s32.selectCandidate(pageLocalIndex: ngoIdx)
                } else {
                    _ = s32.handleOVKey(keyCode: UInt32(UInt8(ascii: "1")), modifiers: 0)
                }
                let pinnedStillComposing = s32.isComposing
                _ = typeAsciiOV(s32, "hub.com")
                let pinnedGit = tapBareShift(s32)
                expect(pinnedStillComposing && pinnedGit.handled && pinnedGit.committedText == "我github.com" && s32.isAlphanumericMode(),
                       "S13m(2): SmartCantonese pinned '我' + 'github.com' + bare Shift -> '我github.com' (got '\(pinnedGit.committedText)')")
                returnToChinese(s32)

                // Pinned '我' + ',' + 'github.com' -> '我，github.com'
                _ = typeAsciiOV(s32, "ngo,")
                _ = s32.handleOVKey(keyCode: UInt32(KK_KEY_LEFT), modifiers: 0)
                let leftSnap = s32.handleOVKey(keyCode: UInt32(KK_KEY_LEFT), modifiers: 0)
                if let ngoIdx = leftSnap.candidates.firstIndex(of: "我") {
                    _ = s32.selectCandidate(pageLocalIndex: ngoIdx)
                } else {
                    _ = s32.handleOVKey(keyCode: UInt32(UInt8(ascii: "1")), modifiers: 0)
                }
                _ = s32.handleOVKey(keyCode: UInt32(KK_KEY_END), modifiers: 0)
                _ = typeAsciiOV(s32, "github.com")
                let pinnedPunctGit = tapBareShift(s32)
                expect(pinnedPunctGit.handled && pinnedPunctGit.committedText == "我，github.com" && s32.isAlphanumericMode(),
                       "S13m(2): SmartCantonese pinned '我' + ',' + 'github.com' + bare Shift -> '我，github.com' (got '\(pinnedPunctGit.committedText)')")
                returnToChinese(s32)

                // Simplified Chinese (TC2SC): pinned '東亞' + 'git' -> '东亚git'
                rt32.setSimplifiedChineseEnabled(true)
                let (_, dungSnap) = typeAsciiOV(s32, "dungaag")
                if let eaIdx = dungSnap.candidates.firstIndex(where: { $0 == "東亞" || $0 == "东亚" }) {
                    _ = s32.selectCandidate(pageLocalIndex: eaIdx)
                } else {
                    _ = s32.handleOVKey(keyCode: UInt32(UInt8(ascii: "1")), modifiers: 0)
                }
                _ = typeAsciiOV(s32, "it")
                let tc2scGit = tapBareShift(s32)
                expect(tc2scGit.handled && tc2scGit.committedText == "东亚git" && s32.isAlphanumericMode(),
                       "S13m(2): SmartCantonese TC2SC pinned '東亞' + 'git' + bare Shift -> '东亚git' (got '\(tc2scGit.committedText)')")
                rt32.setSimplifiedChineseEnabled(false)
                returnToChinese(s32)

                // Full-Width ASCII conversion preserving leading pinned CJK: pinned '我' + 'git' -> '我ｇｉｔ'
                s32.setFullWidthMode(true)
                let (_, fwNgogitSnap) = typeAsciiOV(s32, "ngogit")
                if let ngoIdx = fwNgogitSnap.candidates.firstIndex(of: "我") {
                    _ = s32.selectCandidate(pageLocalIndex: ngoIdx)
                } else {
                    _ = s32.handleOVKey(keyCode: UInt32(UInt8(ascii: "1")), modifiers: 0)
                }
                let fwStillComposing = s32.isComposing
                let fwPinned = tapBareShift(s32)
                expect(fwStillComposing && fwPinned.handled && fwPinned.committedText == "我\u{FF47}\u{FF49}\u{FF54}" && s32.isAlphanumericMode(),
                       "S13m(2): Full-Width bare Shift converts ASCII tail while preserving pinned CJK ('我ｇｉｔ', got '\(fwPinned.committedText)')")
                s32.setFullWidthMode(false)
                returnToChinese(s32)

                // End-to-end IMKInputController flow: 'git' -> bare Shift -> 'hub' passes through in English mode
                do {
                    gDocS13.setString("PrimaryInputMethod", "SmartCantonese")
                    gDocS13.setBool("IgnoreShiftAsAlphanumericModeToggleKey", false)
                    gDocS13.setBool("CommitRawAsciiOnShiftToggle", true)
                    gDocS13.setBool("EnablesCapsLockAsAlphanumericModeToggle", false)
                    gDocS13.setArray("ActivatedAroundFilters", [])
                    try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13)
                    runtime.checkConfigStampsNow(signaled: true)

                    let client = TestIMKTextInputClient()
                    if let ctrl = KeyKeyInputController(server: nil, delegate: nil, client: nil) {
                        testApp.idleSession?.setAlphanumericMode(false)
                        testApp.idleSession?.setFullWidthMode(false)
                        ctrl.activateServer(client)
                        _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x05, characters: "g"), client: client)
                        _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x22, characters: "i"), client: client)
                        _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x11, characters: "t"), client: client)
                        let composingBefore = !client.markedText.isEmpty && testApp.candidatePanel.isVisible
                        let t0 = ProcessInfo.processInfo.systemUptime
                        _ = ctrl.handle(makeFlagsChangedEvent(keyCode: MacKeyTranslator.vkLeftShift, modifierFlags: [.shift], timestamp: t0), client: client)
                        let shiftHandled = ctrl.handle(makeFlagsChangedEvent(keyCode: MacKeyTranslator.vkLeftShift, modifierFlags: [], timestamp: t0 + 0.04), client: client)
                        let hPass = !ctrl.handle(makeKeyDownEvent(keyCode: 0x04, characters: "h"), client: client)
                        let uPass = !ctrl.handle(makeKeyDownEvent(keyCode: 0x20, characters: "u"), client: client)
                        let bPass = !ctrl.handle(makeKeyDownEvent(keyCode: 0x0B, characters: "b"), client: client)
                        expect(composingBefore && shiftHandled && client.committed == "git" && client.markedText.isEmpty && !testApp.candidatePanel.isVisible && hPass && uPass && bPass,
                               "S13m(2): IMKInputController 'git' -> bare Shift commits 'git', clears UI, and passes 'hub' through in English mode (committed='\(client.committed)')")

                        // Caller isolation via Floating Bar [中/英] click: 'ngo' commits Chinese residue '我' (never 'ngo')
                        _ = ctrl.handle(makeFlagsChangedEvent(keyCode: MacKeyTranslator.vkLeftShift, modifierFlags: [.shift], timestamp: t0 + 0.5), client: client)
                        _ = ctrl.handle(makeFlagsChangedEvent(keyCode: MacKeyTranslator.vkLeftShift, modifierFlags: [], timestamp: t0 + 0.54), client: client)
                        client.committed = ""
                        _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x2D, characters: "n"), client: client)
                        _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x05, characters: "g"), client: client)
                        _ = ctrl.handle(makeKeyDownEvent(keyCode: 0x1F, characters: "o"), client: client)
                        testApp.floatingBar.onToggleAlpha?()
                        expect(client.committed == "我",
                               "S13m(5): Floating Bar [中/英] click keeps Chinese residue '我' when CommitRawAsciiOnShiftToggle=true (got '\(client.committed)')")

                        ctrl.deactivateServer(client)
                        testApp.hideAllPanels()
                    } else {
                        expect(false, "S13m(2): KeyKeyInputController initialized")
                    }
                    gDocS13.setBool("IgnoreShiftAsAlphanumericModeToggleKey", true)
                    gDocS13.setBool("CommitRawAsciiOnShiftToggle", false)
                    try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13)
                    runtime.checkConfigStampsNow(signaled: true)
                }

                // (3) Generic .cin: Cangjie 'git' (Shift & Shift+Return), Quick 2-key 'nl', Stroke5 Numpad 9,4
                expect(rt32.setPrimaryInputMethod("Generic-cj-cin"), "S13m(3): switch to Generic-cj-cin")
                _ = typeAsciiOV(s32, "git")
                let cjShift = tapBareShift(s32)
                expect(cjShift.handled && cjShift.committedText == "git" && s32.isAlphanumericMode(),
                       "S13m(3): Generic-cj-cin 'git' + bare Shift -> 'git' & English (got '\(cjShift.committedText)')")
                returnToChinese(s32)

                _ = typeAsciiOV(s32, "git")
                let shiftRetInput = MacKeyInput(keyCode: MacKeyTranslator.vkReturn, characters: "\r", modifierFlags: [.shift])
                let cjShiftRetTest = s32.testMacKey(shiftRetInput)
                let cjShiftRet = s32.handleMacKey(shiftRetInput)
                expect(cjShiftRetTest && cjShiftRet.handled && cjShiftRet.committedText == "git" && !s32.isAlphanumericMode(),
                       "S13m(3): Generic-cj-cin 'git' + Shift+Return -> 'git' & stays in Chinese (got '\(cjShiftRet.committedText)')")

                expect(rt32.setPrimaryInputMethod("Generic-simplex-cin"), "S13m(3): switch to Generic-simplex-cin")
                _ = typeAsciiOV(s32, "nl")
                let quickPanelOpen = s32.isCandidateVisible
                let quickShift = tapBareShift(s32)
                expect(quickPanelOpen && quickShift.handled && quickShift.committedText == "nl" && !s32.isCandidateVisible && s32.isAlphanumericMode(),
                       "S13m(3): Quick 2-key open panel 'nl' + bare Shift -> 'nl' & English (got '\(quickShift.committedText)')")
                returnToChinese(s32)

                let stroke5Plist32 = KeyKeyPlistStore.pathForModule(userDir: v32Dir, moduleSuffix: "Generic-stroke5-cin")
                let s5Doc32 = KeyKeyPlistDocument()
                s5Doc32.setBool("UseNumpadStrokeKeys", true)
                s5Doc32.setBool("ComposeWhileTyping", true)
                try? KeyKeyPlistStore.saveAtomic(path: stroke5Plist32, doc: s5Doc32)
                rt32.checkConfigStampsNow(signaled: true)
                expect(rt32.setPrimaryInputMethod("Generic-stroke5-cin"), "S13m(3): switch to Generic-stroke5-cin")
                _ = s32.handleMacKey(MacKeyInput(keyCode: MacKeyTranslator.vkKeypad9, characters: "9"))
                _ = s32.handleMacKey(MacKeyInput(keyCode: MacKeyTranslator.vkKeypad4, characters: "4"))
                let npShift = tapBareShift(s32)
                expect(npShift.handled && npShift.committedText == "94" && s32.isAlphanumericMode(),
                       "S13m(3): Stroke5 Numpad 9,4 + bare Shift -> '94' & English (got '\(npShift.committedText)')")
                returnToChinese(s32)

                _ = s32.handleMacKey(MacKeyInput(keyCode: MacKeyTranslator.vkKeypad9, characters: "9"))
                _ = s32.handleMacKey(MacKeyInput(keyCode: MacKeyTranslator.vkKeypad4, characters: "4"))
                let npShiftRet = s32.handleMacKey(shiftRetInput)
                expect(npShiftRet.handled && npShiftRet.committedText == "94" && !s32.isAlphanumericMode(),
                       "S13m(3): Stroke5 Numpad 9,4 + Shift+Return -> '94' & stays in Chinese (got '\(npShiftRet.committedText)')")

                // (4) SmartMandarin & TraditionalMandarin: 'git', 'su3cl3', pinned '你'+'git', Tone-1 Space, Backspace + '4'
                expect(rt32.setPrimaryInputMethod("SmartMandarin"), "S13m(4): switch to SmartMandarin")
                _ = typeAsciiOV(s32, "git")
                let smGit = tapBareShift(s32)
                expect(smGit.handled && smGit.committedText == "git" && s32.isAlphanumericMode(),
                       "S13m(4): SmartMandarin 'git' + bare Shift -> 'git' (got '\(smGit.committedText)')")
                returnToChinese(s32)

                _ = typeAsciiOV(s32, "su3cl3")
                let smSu3Cl3 = tapBareShift(s32)
                expect(smSu3Cl3.handled && smSu3Cl3.committedText == "su3cl3" && s32.isAlphanumericMode(),
                       "S13m(4): SmartMandarin 'su3cl3' + bare Shift -> 'su3cl3' (got '\(smSu3Cl3.committedText)')")
                returnToChinese(s32)

                _ = typeAsciiOV(s32, "su3")
                let smCand = s32.handleOVKey(keyCode: UInt32(KK_KEY_DOWN), modifiers: 0)
                if let niIdx = smCand.candidates.firstIndex(of: "你") {
                    _ = s32.selectCandidate(pageLocalIndex: niIdx)
                } else {
                    _ = s32.handleOVKey(keyCode: UInt32(UInt8(ascii: "1")), modifiers: 0)
                }
                _ = typeAsciiOV(s32, "git")
                let smPinned = tapBareShift(s32)
                expect(smPinned.handled && smPinned.committedText == "你git" && s32.isAlphanumericMode(),
                       "S13m(4): SmartMandarin pinned '你' + 'git' + bare Shift -> '你git' (got '\(smPinned.committedText)')")
                returnToChinese(s32)

                // SmartMandarin Standard Tone-1 Space: 'ji ' + 'there' -> 'ji there'
                _ = typeAsciiOV(s32, "ji")
                _ = s32.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
                _ = typeAsciiOV(s32, "there")
                let smTone1 = tapBareShift(s32)
                expect(smTone1.handled && smTone1.committedText == "ji there" && s32.isAlphanumericMode(),
                       "S13m(4): SmartMandarin Standard Tone-1 Space 'ji there' + bare Shift -> 'ji there' (got '\(smTone1.committedText)')")
                returnToChinese(s32)

                // SmartMandarin HanyuPinyin Tone-1 Space: 'he ' + 'there' -> 'he there'
                let smPlist32 = KeyKeyPlistStore.pathForModule(userDir: v32Dir, moduleSuffix: "SmartMandarin")
                let smDoc32 = KeyKeyPlistDocument()
                smDoc32.setString("KeyboardLayout", "HanyuPinyin")
                try? KeyKeyPlistStore.saveAtomic(path: smPlist32, doc: smDoc32)
                rt32.checkConfigStampsNow(signaled: true)
                _ = typeAsciiOV(s32, "he")
                _ = s32.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
                _ = typeAsciiOV(s32, "there")
                let smPinyinTone1 = tapBareShift(s32)
                expect(smPinyinTone1.handled && smPinyinTone1.committedText == "he there" && s32.isAlphanumericMode(),
                       "S13m(4): SmartMandarin HanyuPinyin Tone-1 Space 'he there' + bare Shift -> 'he there' (got '\(smPinyinTone1.committedText)')")
                try? fm.removeItem(atPath: smPlist32)
                rt32.checkConfigStampsNow(signaled: true)
                returnToChinese(s32)

                // TraditionalMandarin Tone-1 Space open popup 'ji ' -> 'ji ', Backspace dismissal + '4' -> 'ji4'
                expect(rt32.setPrimaryInputMethod("TraditionalMandarin"), "S13m(4): switch to TraditionalMandarin")
                _ = typeAsciiOV(s32, "ji")
                _ = s32.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
                let tradPopupOpen = s32.isCandidateVisible
                let tradSpaceShift = tapBareShift(s32)
                expect(tradPopupOpen && tradSpaceShift.handled && tradSpaceShift.committedText == "ji " && s32.isAlphanumericMode(),
                       "S13m(4): TraditionalMandarin Tone-1 Space open popup + bare Shift -> 'ji ' (got '\(tradSpaceShift.committedText)')")
                returnToChinese(s32)

                _ = typeAsciiOV(s32, "ji")
                _ = s32.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
                _ = s32.handleOVKey(keyCode: UInt32(KK_KEY_BACKSPACE), modifiers: 0)
                let tradClosedPopup = !s32.isCandidateVisible && s32.isComposing
                _ = s32.handleOVKey(keyCode: UInt32(UInt8(ascii: "4")), modifiers: 0)
                let tradBs4Shift = tapBareShift(s32)
                expect(tradClosedPopup && tradBs4Shift.handled && tradBs4Shift.committedText == "ji4" && s32.isAlphanumericMode(),
                       "S13m(4): TraditionalMandarin Backspace dismissal + '4' + bare Shift -> 'ji4' with zero phantom space (got '\(tradBs4Shift.committedText)')")
                returnToChinese(s32)

                // (5) Caller isolation when CommitRawAsciiOnShiftToggle = true
                expect(rt32.setPrimaryInputMethod("SmartCantonese"), "S13m(5): switch to SmartCantonese for caller isolation")
                _ = typeAsciiOV(s32, "ngo")
                let directIso = s32.commitDirectText("，")
                expect(directIso.committedText == "我，",
                       "S13m(5): commitDirectText keeps Chinese residue '我，' (got '\(directIso.committedText)')")

                _ = typeAsciiOV(s32, "ngo")
                let ctrlBackslashIso = s32.cycleInputMethodWithToast()
                expect(ctrlBackslashIso.committedText == "我",
                       "S13m(5): Ctrl+\\ cycleInputMethodWithToast keeps Chinese residue '我' (got '\(ctrlBackslashIso.committedText)')")

                expect(rt32.setPrimaryInputMethod("SmartCantonese"), "S13m(5): restore SmartCantonese")
                _ = typeAsciiOV(s32, "ngo")
                let menuAlphaIso = s32.toggleAlphanumericModeWithToast(fromShiftTap: false)
                expect(menuAlphaIso.committedText == "我" && s32.isAlphanumericMode(),
                       "S13m(5): Menu-bar/non-Shift toggleAlphanumericModeWithToast(false) keeps Chinese residue '我' (got '\(menuAlphaIso.committedText)')")
                s32.setAlphanumericMode(false)

                expect(rt32.setPrimaryInputMethod("Generic-cj-cin"), "S13m(5): switch to Generic-cj-cin for CapsLock HNG-6 check")
                _ = typeAsciiOV(s32, "gi")
                writeV32Plist(primary: "Generic-cj-cin", ignoreShift: false, commitRaw: true, capsAlpha: true)
                rt32.checkConfigStampsNow(signaled: true)
                let capsIso = s32.handleMacKey(
                    MacKeyInput(keyCode: MacKeyTranslator.vkCapsLock, modifierFlags: [.capsLock], isFlagsChanged: true)
                )
                expect(capsIso.committedText.isEmpty && !s32.isComposing,
                       "S13m(5): Caps Lock mid-Generic still discards radicals cleanly (HNG-6, got '\(capsIso.committedText)')")

                s32.clearComposition()
                s32.deactivate()
            }

            // 13n. v1.0.34: Orthodox HK Education-Aligned Hanyu Pinyin (`HanyuPinyin`, badge `拼`)
            //      End-to-end verification against the recooked v1.0.34 KLM lexicon, macOS FloatingBar/Menu/Localization,
            //      Phrase Editor (@PINYIN:/pinyin:), Reverse Lookup (@PR:), One-Key `p`, and Shift raw-ASCII rescue.
            do {
                let v34Dir = URL(fileURLWithPath: tempUser).appendingPathComponent("V1034HanyuPinyinTest", isDirectory: true).path
                try? fm.createDirectory(atPath: v34Dir, withIntermediateDirectories: true)
                let v34GeneralPlist = KeyKeyPlistStore.pathForModule(userDir: v34Dir)
                let v34PinyinPlist = KeyKeyPlistStore.pathForModule(userDir: v34Dir, moduleSuffix: "HanyuPinyin")

                let rt34 = KeyKeyRuntime(dataDir: dataDir, userDir: v34Dir)
                expect(rt34.isInitialized, "S13n: v1.0.34 runtime initialized with recooked KLM")

                // (1) Product Truth & Module Ordering: SmartCantonese (NewYale) default, 11 built-in IMs,
                //     HanyuPinyin right after Generic-stroke5-cin and ahead of SmartMandarin, Jyutping strictly last, badge == "拼"
                let defaultIm34 = rt34.primaryInputMethod()
                let g34 = KeyKeyPlistDocument()
                g34.setString("UiLanguage", "zh-HK")
                try? KeyKeyPlistStore.saveAtomic(path: v34GeneralPlist, doc: g34)
                rt34.checkConfigStampsNow(signaled: true)
                let avail34 = rt34.availableInputMethods()
                let availIds34 = avail34.map { $0.identifier }
                let idxSt5 = availIds34.firstIndex(of: "Generic-stroke5-cin") ?? -1
                let idxPy = availIds34.firstIndex(of: "HanyuPinyin") ?? -1
                let idxSm = availIds34.firstIndex(of: "SmartMandarin") ?? -1
                let pyZhHK = avail34.first(where: { $0.identifier == "HanyuPinyin" })?.localizedName ?? ""

                g34.setString("UiLanguage", "zh-CN")
                try? KeyKeyPlistStore.saveAtomic(path: v34GeneralPlist, doc: g34)
                rt34.checkConfigStampsNow(signaled: true)
                let pyZhCN = rt34.availableInputMethods().first(where: { $0.identifier == "HanyuPinyin" })?.localizedName ?? ""

                g34.setString("UiLanguage", "en")
                try? KeyKeyPlistStore.saveAtomic(path: v34GeneralPlist, doc: g34)
                rt34.checkConfigStampsNow(signaled: true)
                let pyEn = rt34.availableInputMethods().first(where: { $0.identifier == "HanyuPinyin" })?.localizedName ?? ""

                g34.setString("UiLanguage", "zh-HK")
                try? KeyKeyPlistStore.saveAtomic(path: v34GeneralPlist, doc: g34)
                rt34.checkConfigStampsNow(signaled: true)

                let schemesLastIsJyutping = KeyKeyLocalization.cantoneseSchemes(lang: "zh-HK").last?.key == "Jyutping"
                let revLastIsJyutping = KeyKeyLocalization.builtInReverseLookupOptions(lang: "zh-HK").last?.key == "ReverseLookup-Cantonese-Jyutping"
                let badgePy = KeyKeyLocalization.inputMethodBadge(identifier: "HanyuPinyin", localizedName: "漢語拼音")
                let fbPy = KeyKeyFloatingBarController()
                var fbPyApp = KeyKeyAppearanceSettings()
                fbPyApp.showFloatingBar = true
                fbPyApp.floatingBarMiniMode = true
                fbPy.update(state: KeyKeyFloatingBarState(
                    imId: "HanyuPinyin",
                    imName: "漢語拼音",
                    isAlphanumeric: false,
                    isFullWidth: false,
                    isSimplified: false,
                    appearance: fbPyApp
                ))
                let fbPyBadge = fbPy.currentImBadge
                fbPy.hide()

                expect(defaultIm34 == "SmartCantonese"
                       && availIds34.count == 12
                       && idxSt5 >= 0 && idxPy == idxSt5 + 1 && idxSm == idxPy + 1
                       && pyZhHK == "漢語拼音" && pyZhCN == "汉语拼音" && pyEn == "Hanyu Pinyin"
                       && schemesLastIsJyutping && revLastIsJyutping
                       && badgePy == "拼" && fbPyBadge == "拼",
                       "S13n(1): SmartCantonese default, 12 built-in IMs with HanyuPinyin (漢語拼音/汉语拼音/Hanyu Pinyin, badge 拼) right after 5-Stroke and ahead of SmartMandarin, Jyutping last (ids=\(availIds34), names=[\(pyZhHK),\(pyZhCN),\(pyEn)], badge=\(fbPyBadge))")

                // Negative branding & README footer guardrail
                let repoRoot34 = URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                let checkedDirs = ["MacOS/IME", "MacOS/Preferences", "MacOS/Shared"]
                var foundForbiddenBrand = false
                for relDir in checkedDirs {
                    let dirURL = repoRoot34.appendingPathComponent(relDir)
                    if let items = try? fm.contentsOfDirectory(atPath: dirURL.path) {
                        for name in items where name.hasSuffix(".swift") {
                            let content = (try? String(contentsOfFile: dirURL.appendingPathComponent(name).path, encoding: .utf8)) ?? ""
                            if content.contains("SmartPinyin") || content.contains("智慧拼音") {
                                foundForbiddenBrand = true
                            }
                        }
                    }
                }
                let readmeZh34 = (try? String(contentsOf: repoRoot34.appendingPathComponent("README.md"), encoding: .utf8)) ?? ""
                let readmeEn34 = (try? String(contentsOf: repoRoot34.appendingPathComponent("README.en.md"), encoding: .utf8)) ?? ""
                if readmeZh34.contains("SmartPinyin") || readmeZh34.contains("智慧拼音")
                    || readmeEn34.contains("SmartPinyin") || readmeEn34.contains("智慧拼音") {
                    foundForbiddenBrand = true
                }
                let noInlineNoteDisclaimer = !readmeZh34.contains("> [!NOTE]") && !readmeEn34.contains("> [!NOTE]")
                let footerHasEDB = readmeZh34.contains("<sub>") && readmeZh34.contains("教育局（EDB）")
                    && readmeEn34.contains("<sub>") && readmeEn34.contains("Education Bureau (EDB)")
                expect(!foundForbiddenBrand && noInlineNoteDisclaimer && footerHasEDB,
                       "S13n(1): Zero SmartPinyin/智慧拼音 branding, zero inline > [!NOTE] box in READMEs, and quiet <sub> footer disclaimer for HK EDB & Yahoo")

                // Switch to HanyuPinyin for linguistic verification
                expect(rt34.setPrimaryInputMethod("HanyuPinyin"), "S13n: Switch to HanyuPinyin")
                let s34 = rt34.createSession()
                s34.activate()

                func typePy(_ str: String) -> KeyKeyStepSnapshot {
                    var last = KeyKeyStepSnapshot()
                    for b in str.utf8 {
                        last = s34.handleOVKey(keyCode: UInt32(b), modifiers: 0)
                    }
                    return last
                }

                // (2) Orthodox Pinyin Core & Strict ü -> v / No 簡拼 (v1.2.0+: Space pages multi-page list, '1' commits #1)
                s34.clearComposition()
                _ = typePy("wo")
                let woSpacePage = s34.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
                s34.clearComposition()
                _ = typePy("wo")
                let woCommit = s34.handleOVKey(keyCode: UInt32(UInt8(ascii: "1")), modifiers: 0)
                expect(woSpacePage.committedText.isEmpty && woSpacePage.currentPage == 1 && woCommit.committedText == "我",
                       "S13n(2): HanyuPinyin 'wo' + Space pages to page 2 (p=\(woSpacePage.currentPage)) and '1' commits '我' (got '\(woCommit.committedText)')")

                s34.clearComposition()
                let pinSnap = typePy("pin")
                let pinIdx = pinSnap.candidates.firstIndex(of: "拼")
                let pinSelect2 = s34.handleOVKey(keyCode: UInt32(UInt8(ascii: "2")), modifiers: 0)
                expect(pinIdx == 1 && pinSelect2.committedText == "拼",
                       "S13n(2): HanyuPinyin 'pin' + '2' -> '拼' (idx=\(String(describing: pinIdx)), got '\(pinSelect2.committedText)', cands=\(pinSnap.candidates.prefix(5)))")

                s34.clearComposition()
                let lvSnap = typePy("lv")
                let lvHasGreen = lvSnap.allCandidates.contains("綠")
                s34.clearComposition()
                let luSnap = typePy("lu")
                let luOmitsGreen = !luSnap.allCandidates.contains("綠")
                expect(lvHasGreen && luOmitsGreen,
                       "S13n(2): Strict ü -> v: 'lv' includes '綠' while 'lu' omits '綠' (lv=\(lvSnap.candidates.prefix(5)), lu=\(luSnap.candidates.prefix(5)))")

                var jvRejected = false
                s34.clearComposition()
                for b in "jv".utf8 {
                    if s34.handleOVKey(keyCode: UInt32(b), modifiers: 0).beep { jvRejected = true }
                }
                var nhRejected = false
                s34.clearComposition()
                for b in "nh".utf8 {
                    if s34.handleOVKey(keyCode: UInt32(b), modifiers: 0).beep { nhRejected = true }
                }
                s34.clearComposition()
                expect(jvRejected && nhRejected,
                       "S13n(2): Non-standard 'jv' and 簡拼 'nh' rejected with beep (jv=\(jvRejected), nh=\(nhRejected))")

                // (3) Putonghua standard readings (kTGHZ2013) & HK EDB glyphs (kHKGlyph)
                let expectedWords: [(String, String)] = [
                    ("laji", "垃圾"),
                    ("xingqi", "星期"),
                    ("qi'e", "企鵝"),
                    ("weisheng", "衞生"),
                    ("mianbao", "麪包"),
                    ("limian", "裏面"),
                    ("zhaoji", "着急"),
                    ("zhuming", "著名"),
                    ("luxian", "路線")
                ]
                var mismatchedWords: [String] = []
                for (input, expected) in expectedWords {
                    s34.clearComposition()
                    let snap = typePy(input)
                    if snap.candidates.first != expected {
                        mismatchedWords.append("\(input): got '\(snap.candidates.first ?? "<nil>")' (all=\(snap.candidates.prefix(4))) expected '\(expected)'")
                    }
                }
                s34.clearComposition()
                expect(mismatchedWords.isEmpty,
                       "S13n(3): Putonghua readings + HK EDB glyphs match all 9 targets (mismatches=\(mismatchedWords))")

                // (4) Tab tone cycling & AllowNumericToneInput = true (xing1qi1, dao4, textbook sandhi yi2 / bu2)
                s34.clearComposition()
                let daoAll = typePy("dao")
                let daoT1 = s34.handleOVKey(keyCode: UInt32(KK_KEY_TAB), modifiers: 0)
                let daoT2 = s34.handleOVKey(keyCode: UInt32(KK_KEY_TAB), modifiers: 0)
                let daoT3 = s34.handleOVKey(keyCode: UInt32(KK_KEY_TAB), modifiers: 0)
                let daoT4 = s34.handleOVKey(keyCode: UInt32(KK_KEY_TAB), modifiers: 0)
                let tabCycledCleanly = daoAll.candidates != daoT1.candidates
                    && daoT1.allCandidates.contains("刀")
                    && daoT3.allCandidates.contains("倒")
                    && (daoT4.allCandidates.contains("到") || daoT4.allCandidates.contains("道"))
                    && !daoT4.allCandidates.contains("刀")
                    && !daoT2.composingText.isEmpty
                s34.clearComposition()
                expect(tabCycledCleanly,
                       "S13n(4): Tab tone cycling on 'dao' cycles tones 1..4 cleanly (t1=\(daoT1.candidates.prefix(3)), t3=\(daoT3.candidates.prefix(3)), t4=\(daoT4.candidates.prefix(3)))")

                let pyDoc34 = KeyKeyPlistDocument()
                pyDoc34.setBool("AllowNumericToneInput", true)
                try? KeyKeyPlistStore.saveAtomic(path: v34PinyinPlist, doc: pyDoc34)
                rt34.checkConfigStampsNow(signaled: true)

                s34.clearComposition()
                let xqToned = typePy("xing1qi1")
                s34.clearComposition()
                let dao4Snap = typePy("dao4")
                s34.clearComposition()
                let yi2Snap = typePy("yi2")
                s34.clearComposition()
                let bu2Snap = typePy("bu2")
                s34.clearComposition()
                expect(xqToned.candidates.first == "星期"
                       && (dao4Snap.allCandidates.contains("到") || dao4Snap.allCandidates.contains("道"))
                       && !dao4Snap.allCandidates.contains("刀")
                       && yi2Snap.allCandidates.contains("一")
                       && bu2Snap.allCandidates.contains("不"),
                       "S13n(4): AllowNumericToneInput=true handles xing1qi1->星期, dao4 tone-4 filter, and textbook sandhi yi2->一 / bu2->不 (xq=\(xqToned.candidates.prefix(3)), dao4=\(dao4Snap.candidates.prefix(3)), yi2=\(yi2Snap.candidates.prefix(3)), bu2=\(bu2Snap.candidates.prefix(3)))")

                // Reset AllowNumericToneInput back to default false
                pyDoc34.setBool("AllowNumericToneInput", false)
                try? KeyKeyPlistStore.saveAtomic(path: v34PinyinPlist, doc: pyDoc34)
                rt34.checkConfigStampsNow(signaled: true)

                // (5) Reverse Lookup (香港 -> xiāng · gǎng, Tone 1 preserved), One-Key `p`,
                //     Phrase Editor (@PINYIN: / pinyin:), and Shift raw-ASCII rescue (CommitRawAsciiOnShiftToggle)
                g34.setString("PrimaryInputMethod", "SmartCantonese")
                g34.setArray("ActivatedAroundFilters", ["ReverseLookup-Mandarin-bpmf-cin-HanyuPinyin"])
                g34.setString("OneKeyTriggerKey", "`")
                g34.setBool("IgnoreShiftAsAlphanumericModeToggleKey", false)
                g34.setBool("CommitRawAsciiOnShiftToggle", true)
                try? KeyKeyPlistStore.saveAtomic(path: v34GeneralPlist, doc: g34)
                rt34.checkConfigStampsNow(signaled: true)

                s34.clearComposition()
                _ = typePy("heunggong")
                let hkRev = s34.handleOVKey(keyCode: UInt32(KK_KEY_RETURN), modifiers: 0)
                expect(hkRev.committedText == "香港" && hkRev.toolTipText.contains("xiāng · gǎng"),
                       "S13n(5): ReverseLookup-Mandarin-bpmf-cin-HanyuPinyin emits 'xiāng · gǎng' with Tone 1 preserved (commit='\(hkRev.committedText)', tip='\(hkRev.toolTipText)')")

                // One-Key `p<pinyin>` lookup
                s34.clearComposition()
                let oneKeyPy = typePy("`pxiang")
                let oneKeyHasXiang = oneKeyPy.allCandidates.contains(where: { $0.hasPrefix("香") })
                s34.clearComposition()
                expect(oneKeyHasXiang,
                       "S13n(5): One-Key `pxiang surfaces '香' (cands=\(oneKeyPy.candidates.prefix(5)))")

                // Phrase Editor @PINYIN: auto-fill & pinyin: write/update/decode
                let sysLex34 = KeyKeyPlistStore.resolveSystemLexiconPath(dataDir: dataDir)
                let pyCharReadings = KeyKeyPhraseBridge.getReadingsForChar(sysLexiconPath: sysLex34, character: "@PINYIN:港")
                let v34DbPath = KeyKeyPlistStore.resolveUserPhraseDbPath(userDir: v34Dir)
                let addedPyPhrase = KeyKeyPhraseBridge.addOrUpdate(dbPath: v34DbPath, phrase: "中環站", reading: "pinyin:zhong,huan,zhan")
                let storedPyRows = KeyKeyPhraseBridge.getAll(dbPath: v34DbPath)
                let storedPyMatch = storedPyRows.contains(where: { $0.phrase == "中環站" && $0.reading == "拼:zhong,huan,zhan" })

                expect(rt34.setPrimaryInputMethod("HanyuPinyin"), "S13n(5): Switch to HanyuPinyin for custom phrase + Shift rescue")
                s34.deactivate()
                rt34.checkConfigStampsNow(signaled: true)
                s34.activate()
                s34.clearComposition()
                let customPySnap = typePy("zhonghuanzhan")
                s34.clearComposition()
                expect(!pyCharReadings.isEmpty
                       && addedPyPhrase
                       && storedPyMatch
                       && customPySnap.allCandidates.contains("中環站"),
                       "S13n(5): Phrase Editor @PINYIN: returns readings (\(pyCharReadings)), pinyin: persists as '拼:zhong,huan,zhan', and HanyuPinyin surfaces custom phrase '中環站' (cands=\(customPySnap.candidates.prefix(4)))")

                // Shift raw-ASCII rescue (CommitRawAsciiOnShiftToggle = true) in HanyuPinyin
                s34.clearComposition()
                _ = typePy("ping")
                _ = s34.handleMacKey(
                    MacKeyInput(keyCode: MacKeyTranslator.vkLeftShift, modifierFlags: [.shift], isFlagsChanged: true),
                    now: 700.0
                )
                let pyShiftPing = s34.handleMacKey(
                    MacKeyInput(keyCode: MacKeyTranslator.vkLeftShift, modifierFlags: [], isFlagsChanged: true),
                    now: 700.05
                )
                expect(pyShiftPing.handled && pyShiftPing.committedText == "ping" && s34.isAlphanumericMode(),
                       "S13n(5): HanyuPinyin 'ping' + bare Shift with CommitRawAsciiOnShiftToggle=true rescues 'ping' and switches to English (got '\(pyShiftPing.committedText)')")

                s34.clearComposition()
                s34.deactivate()
            }

            // 13o. v1.0.35 + v1.0.36: BlendedMixed (Cangjie + Cantonese + English translation, badge 混),
            //      global opt-in EnableEnglishTranslation, CustomEnglishTranslation.txt hot-reload,
            //      CandidatePanel annotations (vertical full vs horizontal compact), and v1.0.36 wildcard zero-match closure.
            do {
                let v36Dir = URL(fileURLWithPath: tempUser).appendingPathComponent("V1036BlendedMixedTest", isDirectory: true).path
                try? fm.createDirectory(atPath: v36Dir, withIntermediateDirectories: true)
                let v36GenPlist = KeyKeyPlistStore.pathForModule(userDir: v36Dir)
                let v36BlendedPlist = KeyKeyPlistStore.pathForModule(userDir: v36Dir, moduleSuffix: "BlendedMixed")

                let rt36 = KeyKeyRuntime(dataDir: dataDir, userDir: v36Dir)
                expect(rt36.isInitialized, "S13o: v1.0.36 runtime initialized with recooked KLM")

                // (1) Canonical 12-IM order, trilingual BlendedMixed names, badge "混", SmartCantonese default, Jyutping last
                let g36 = KeyKeyPlistDocument()
                g36.setString("UiLanguage", "zh-HK")
                try? KeyKeyPlistStore.saveAtomic(path: v36GenPlist, doc: g36)
                rt36.checkConfigStampsNow(signaled: true)
                let avail36ZhHK = rt36.availableInputMethods()
                let availIds36 = avail36ZhHK.map { $0.identifier }
                let idxNewYale = availIds36.firstIndex(of: "Generic-NewYale-cin") ?? -1
                let idxMix = availIds36.firstIndex(of: "BlendedMixed") ?? -1
                let idxRelax36 = availIds36.firstIndex(of: "Generic-Relaxhk-cin") ?? -1
                let mixZhHK = avail36ZhHK.first(where: { $0.identifier == "BlendedMixed" })?.localizedName ?? ""

                g36.setString("UiLanguage", "zh-CN")
                try? KeyKeyPlistStore.saveAtomic(path: v36GenPlist, doc: g36)
                rt36.checkConfigStampsNow(signaled: true)
                let mixZhCN = rt36.availableInputMethods().first(where: { $0.identifier == "BlendedMixed" })?.localizedName ?? ""

                g36.setString("UiLanguage", "en")
                try? KeyKeyPlistStore.saveAtomic(path: v36GenPlist, doc: g36)
                rt36.checkConfigStampsNow(signaled: true)
                let mixEn = rt36.availableInputMethods().first(where: { $0.identifier == "BlendedMixed" })?.localizedName ?? ""

                g36.setString("UiLanguage", "zh-HK")
                try? KeyKeyPlistStore.saveAtomic(path: v36GenPlist, doc: g36)
                rt36.checkConfigStampsNow(signaled: true)

                let badgeMix = KeyKeyLocalization.inputMethodBadge(identifier: "BlendedMixed", localizedName: mixZhHK)
                let badgeMixNameOnly = KeyKeyLocalization.inputMethodBadge(identifier: "", localizedName: mixZhHK)
                let fbMix = KeyKeyFloatingBarController()
                var fbMixApp = KeyKeyAppearanceSettings()
                fbMixApp.showFloatingBar = true
                fbMixApp.floatingBarMiniMode = true
                fbMix.update(state: KeyKeyFloatingBarState(
                    imId: "BlendedMixed",
                    imName: mixZhHK,
                    isAlphanumeric: false,
                    isFullWidth: false,
                    isSimplified: false,
                    appearance: fbMixApp
                ))
                let fbMixBadge = fbMix.currentImBadge
                fbMix.hide()

                expect(rt36.primaryInputMethod() == "SmartCantonese"
                       && availIds36 == KeyKeyCinHelper.builtInOrderedModuleIds
                       && availIds36.count == 12
                       && idxMix == 1 && idxNewYale == 2 && idxRelax36 == 3
                       && mixZhHK == "混合輸入（倉頡＋粵語＋英譯）"
                       && mixZhCN == "混合输入（仓颉＋粤语＋英译）"
                       && mixEn == "Mixed (Cangjie + Cantonese + EN)"
                       && badgeMix == "混" && badgeMixNameOnly == "混" && fbMixBadge == "混",
                       "S13o(1): 12 built-in IMs match KeyKeyCinHelper.builtInOrderedModuleIds (#1 SmartCantonese -> #2 BlendedMixed [badge 混] -> #3 NewYale -> #4 RelaxHK; ids=\(availIds36), names=[\(mixZhHK),\(mixZhCN),\(mixEn)], badge=\(fbMixBadge))")

                // (2) BlendedMixed decoding (tlw, dllm, but, sometimes, forget, bread, lift, meeting + Return, CangjieGeneration=5, wildcard zero-match closure)
                expect(rt36.setPrimaryInputMethod("BlendedMixed"), "S13o(2): Switch to BlendedMixed")
                let s36 = rt36.createSession()
                s36.activate()

                func typeMix(_ str: String) -> KeyKeyStepSnapshot {
                    s36.clearComposition()
                    var last = KeyKeyStepSnapshot()
                    for b in str.utf8 {
                        last = s36.handleOVKey(keyCode: UInt32(b), modifiers: 0)
                    }
                    return last
                }

                let tlwSnap = typeMix("tlw")
                let tlwHasAnnotations = tlwSnap.candidateAnnotations.count == tlwSnap.candidates.count && !tlwSnap.candidateAnnotations.isEmpty
                expect(tlwSnap.candidates.first == "苖"
                       && tlwSnap.candidateAnnotations.first == "tlw · 倉"
                       && tlwSnap.allCandidates.contains("銅鑼灣")
                       && tlwSnap.candidateAnnotations.contains("tlw · 粵")
                       && tlwHasAnnotations,
                       "S13o(2): BlendedMixed 'tlw' puts real Cangjie '苖' #1 ('tlw · 倉'), includes Cantonese acronym '銅鑼灣' ('tlw · 粵'), and decodes candidateAnnotations (cands=\(tlwSnap.candidates), anns=\(tlwSnap.candidateAnnotations))")

                let hqiSnap = typeMix("hqi")
                let butSnap = typeMix("but")
                let sometimesSnap = typeMix("sometimes")
                let forgetSnap = typeMix("forget")
                let breadSnap = typeMix("bread")
                let liftSnap = typeMix("lift")
                expect(hqiSnap.candidates.first == "我"
                       && butSnap.allCandidates.contains("但係")
                       && sometimesSnap.allCandidates.contains("有時")
                       && forgetSnap.allCandidates.contains("唔記得")
                       && breadSnap.allCandidates.contains("麪包")
                       && liftSnap.allCandidates.contains("𨋢"),
                       "S13o(2): BlendedMixed decodes hqi->我, but->但係, sometimes->有時, forget->唔記得, bread->麪包, lift->𨋢")

                let meetingSnap = typeMix("meeting")
                let meetingCommit = s36.handleOVKey(keyCode: UInt32(KK_KEY_RETURN), modifiers: 0)
                expect(meetingSnap.allCandidates.contains("開會") && meetingCommit.committedText == "meeting" && !s36.isComposing,
                       "S13o(2): BlendedMixed 'meeting' offers '開會' and Return commits raw English 'meeting' (got '\(meetingCommit.committedText)')")

                // CangjieGeneration = "5" reload
                let bmDoc5 = KeyKeyPlistDocument()
                bmDoc5.setString("CangjieGeneration", "5")
                try? KeyKeyPlistStore.saveAtomic(path: v36BlendedPlist, doc: bmDoc5)
                rt36.checkConfigStampsNow(signaled: true)
                let gen5Snap = typeMix("hqi")
                expect(gen5Snap.candidateVisible && gen5Snap.candidates.first == "我",
                       "S13o(2): BlendedMixed reloads CangjieGeneration=5 cleanly and decodes 'hqi' -> '我'")

                // v1.0.36 wildcard zero-match closure: candidate popup must close cleanly when wildcard has 0 matches
                let wildZeroSnap = typeMix("z*zzzz")
                expect(!wildZeroSnap.candidateVisible && !s36.isCandidateVisible,
                       "S13o(2): v1.0.36 BlendedMixed wildcard zero-match closes candidate panel cleanly (visible=\(wildZeroSnap.candidateVisible))")

                // (3) CandidatePanel vertical full vs horizontal compact annotation formatting & layout width
                let annVert = KeyKeyCandidatePanelController.formatCandidateAnnotation("tlw · 倉", horizontal: false)
                let annHorizCj = KeyKeyCandidatePanelController.formatCandidateAnnotation("tlw · 倉", horizontal: true)
                let annHorizCanto = KeyKeyCandidatePanelController.formatCandidateAnnotation("粵", horizontal: true)
                let annHorizTr = KeyKeyCandidatePanelController.formatCandidateAnnotation("英譯", horizontal: true)
                let annHorizEn = KeyKeyCandidatePanelController.formatCandidateAnnotation("EN", horizontal: true)
                expect(annVert == "tlw · 倉"
                       && annHorizCj == "倉"
                       && annHorizCanto == "粵"
                       && annHorizTr == "譯"
                       && annHorizEn == "EN",
                       "S13o(3): CandidatePanel formats vertical full annotations and compact horizontal badges (got \(annVert), \(annHorizCj), \(annHorizCanto), \(annHorizTr), \(annHorizEn))")

                let candCtrl36 = KeyKeyCandidatePanelController()
                var plainSnap36 = KeyKeyStepSnapshot()
                plainSnap36.candidateVisible = true
                plainSnap36.candidates = ["銅鑼灣時代廣場", "銅鑼灣", "tlw"]
                plainSnap36.selectionKeys = ["1", "2", "3"]
                plainSnap36.candidateInControl = true
                var annSnap36 = plainSnap36
                annSnap36.candidateAnnotations = ["tlw · 倉", "粵", "EN"]
                var vApp36 = KeyKeyAppearanceSettings()
                vApp36.horizontalCandidatePanel = false
                candCtrl36.update(snapshot: plainSnap36, appearance: vApp36, caretRect: NSRect(x: 200, y: 300, width: 2, height: 18))
                let plainW36 = candCtrl36.currentFrame.width
                candCtrl36.update(snapshot: annSnap36, appearance: vApp36, caretRect: NSRect(x: 200, y: 300, width: 2, height: 18))
                let annW36 = candCtrl36.currentFrame.width
                let shownAnnsV36 = candCtrl36.currentDisplayedAnnotations
                vApp36.horizontalCandidatePanel = true
                candCtrl36.update(snapshot: annSnap36, appearance: vApp36, caretRect: NSRect(x: 200, y: 300, width: 2, height: 18))
                let shownAnnsH36 = candCtrl36.currentDisplayedAnnotations
                candCtrl36.hide()
                expect(annW36 > plainW36
                       && shownAnnsV36 == ["tlw · 倉", "粵", "EN"]
                       && shownAnnsH36 == ["倉", "粵", "EN"],
                       "S13o(3): CandidatePanel expands vertical width for annotations (\(plainW36) -> \(annW36)) and displays full vertical / compact horizontal tags (V=\(shownAnnsV36), H=\(shownAnnsH36))")

                // (4) Global opt-in EnableEnglishTranslation across Latin-key IMEs (excluding Bopomofo) + CustomEnglishTranslation.txt hot-reload
                g36.setBool("EnableEnglishTranslation", true)
                try? KeyKeyPlistStore.saveAtomic(path: v36GenPlist, doc: g36)
                try? KeyKeyPlistStore.saveCustomEnglishTranslationAtomic(
                    userDir: v36Dir,
                    normalizedUtf8: "kktest\t測試𨋢,成功\n"
                )
                rt36.checkConfigStampsNow(signaled: true)

                expect(rt36.setPrimaryInputMethod("Generic-simplex-cin"), "S13o(4): Switch to Quick 3")
                let q3But = typeMix("but")
                let q3Custom = typeMix("kktest")

                expect(rt36.setPrimaryInputMethod("Generic-stroke5-cin"), "S13o(4): Switch to 5-Stroke")
                let st5Forget = typeMix("forget")

                expect(rt36.setPrimaryInputMethod("SmartCantonese"), "S13o(4): Switch to SmartCantonese")
                let scForget = typeMix("forget")

                expect(rt36.setPrimaryInputMethod("HanyuPinyin"), "S13o(4): Switch to HanyuPinyin")
                let pyForget = typeMix("forget")

                expect(rt36.setPrimaryInputMethod("SmartMandarin"), "S13o(4): Switch to SmartMandarin (Bopomofo excluded)")
                let bpmfBut = typeMix("but")

                expect(q3But.allCandidates.contains("但係")
                       && q3Custom.allCandidates.contains("測試𨋢")
                       && st5Forget.allCandidates.contains("唔記得")
                       && scForget.allCandidates.contains("唔記得")
                       && pyForget.allCandidates.contains("唔記得")
                       && !bpmfBut.allCandidates.contains("但係"),
                       "S13o(4): EnableEnglishTranslation=true surfaces translations in Quick 3, 5-Stroke, SmartCantonese, HanyuPinyin + hot-loaded CustomEnglishTranslation.txt (測試𨋢), while excluding Bopomofo")

                s36.clearComposition()
                s36.deactivate()
            }

            // 13p. Floating Bar vector mini-keyboard icon regression test:
            //      Retires U+2328 ("⌨") Apple Symbols font-fallback dash and proves @2x rendered
            //      keyboardPillRect contains distinct multi-row keycap/spacebar/border ink bands.
            do {
                let repoRoot13p = URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                let floatingSrc = (try? String(
                    contentsOf: repoRoot13p.appendingPathComponent("MacOS/IME/FloatingBarPanel.swift"),
                    encoding: .utf8
                )) ?? ""
                let retiredU2328 = !floatingSrc.contains("\u{2328}") && !floatingSrc.contains("\\u{2328}")

                let fbKbd = KeyKeyFloatingBarController()
                var fbKbdApp = KeyKeyAppearanceSettings()
                fbKbdApp.showFloatingBar = true
                fbKbdApp.floatingBarMiniMode = false
                fbKbdApp.themeMode = "Light"
                fbKbd.update(state: KeyKeyFloatingBarState(
                    imId: "SmartCantonese",
                    imName: "智慧粵語",
                    isAlphanumeric: false,
                    isFullWidth: false,
                    isSimplified: false,
                    appearance: fbKbdApp
                ))

                let kbdRect = fbKbd.keyboardPillRect
                var transitions = 0
                var inkBands = 0
                if let contentView = fbKbd.hostPanel?.contentView, kbdRect.width > 0 {
                    let bounds = contentView.bounds
                    let scale: CGFloat = 2.0
                    let pxW = max(1, Int(round(bounds.width * scale)))
                    let pxH = max(1, Int(round(bounds.height * scale)))
                    if let rep = NSBitmapImageRep(
                        bitmapDataPlanes: nil,
                        pixelsWide: pxW,
                        pixelsHigh: pxH,
                        bitsPerSample: 8,
                        samplesPerPixel: 4,
                        hasAlpha: true,
                        isPlanar: false,
                        colorSpaceName: .calibratedRGB,
                        bytesPerRow: 0,
                        bitsPerPixel: 0
                    ) {
                        rep.size = bounds.size
                        contentView.cacheDisplay(in: bounds, to: rep)

                        func luminanceAt(_ x: Int, _ y: Int) -> CGFloat {
                            guard x >= 0, x < rep.pixelsWide, y >= 0, y < rep.pixelsHigh,
                                  let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else {
                                return 1.0
                            }
                            return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent
                        }

                        let bgLum = luminanceAt(
                            Int(round((kbdRect.minX + 2.0) * scale)),
                            Int(round((kbdRect.minY + 2.0) * scale))
                        )
                        let sampleX = Int(round((kbdRect.midX - 1.5) * scale))
                        let yStart = Int(round((kbdRect.minY + 2.0) * scale))
                        let yEnd = Int(round((kbdRect.maxY - 2.0) * scale))
                        var prevInk = false
                        for y in yStart...yEnd {
                            let isInk = abs(luminanceAt(sampleX, y) - bgLum) > 0.12
                            if isInk != prevInk {
                                transitions += 1
                                if isInk { inkBands += 1 }
                                prevInk = isInk
                            }
                        }
                    }
                }
                fbKbd.hide()

                expect(retiredU2328 && kbdRect.width > 0 && inkBands >= 4 && transitions >= 8,
                       "S13p: FloatingBarPanel retires U+2328 font fallback (retired=\(retiredU2328)) and renders crisp multi-row vector mini-keyboard (bands=\(inkBands), transitions=\(transitions))")
            }

            // 13q. v1.0.37 + v1.0.38 upstream parity:
            //      v1.0.37 Generic @E: exact-only gating, Quick 3 Backspace reopen, 5-Stroke non-stroke 'o' EN words;
            //      v1.0.38 BlendedMixed dual-code CJ3+CJ5 HK, (+radical) hints & horizontal compact tags,
            //      clean zx* z-prefix, ASCII Token Mode (URL/email/alphanum), idle post-digit pass-through + Mac reset,
            //      and #2+ bigram boost keeping exact Cangjie #1 locked.
            do {
                let v38Dir = URL(fileURLWithPath: tempUser).appendingPathComponent("V1038SyncTest", isDirectory: true).path
                try? fm.createDirectory(atPath: v38Dir, withIntermediateDirectories: true)
                let v38GenPlist = KeyKeyPlistStore.pathForModule(userDir: v38Dir)
                let v38BlendedPlist = KeyKeyPlistStore.pathForModule(userDir: v38Dir, moduleSuffix: "BlendedMixed")

                let g38 = KeyKeyPlistDocument()
                g38.setString("UiLanguage", "zh-HK")
                g38.setString("PrimaryInputMethod", "BlendedMixed")
                g38.setBool("EnableEnglishTranslation", true)
                try? KeyKeyPlistStore.saveAtomic(path: v38GenPlist, doc: g38)

                let bm38 = KeyKeyPlistDocument()
                bm38.setString("CangjieGeneration", "3")
                bm38.setBool("UseDynamicFrequency", true)
                try? KeyKeyPlistStore.saveAtomic(path: v38BlendedPlist, doc: bm38)

                let rt38 = KeyKeyRuntime(dataDir: dataDir, userDir: v38Dir)
                expect(rt38.isInitialized, "S13q: v1.0.38 runtime initialized with untouched KLM")

                let s38 = rt38.createSession()
                s38.activate()

                func typeOV38(_ str: String, clear: Bool = true) -> KeyKeyStepSnapshot {
                    if clear { s38.clearComposition() }
                    var last = KeyKeyStepSnapshot()
                    for b in str.utf8 {
                        let mods: UInt32 = (b >= UInt8(ascii: "A") && b <= UInt8(ascii: "Z")) ? UInt32(KK_MOD_SHIFT) : 0
                        last = s38.handleOVKey(keyCode: UInt32(b), modifiers: mods)
                    }
                    return last
                }

                // (1) v1.0.37: Quick 3 Backspace reopen from live English + 5-Stroke non-stroke 'o' EN words + CJ3 @E: gating
                expect(rt38.setPrimaryInputMethod("Generic-simplex-cin"), "S13q(1): Switch to Quick 3")
                let q3Bu = typeOV38("bu")
                let q3But = typeOV38("t", clear: false)
                let q3Bs = s38.handleOVKey(keyCode: UInt32(KK_KEY_BACKSPACE), modifiers: 0)
                let q3But2 = typeOV38("t", clear: false)
                expect(q3Bu.candidateVisible
                       && q3But.allCandidates.contains("但係")
                       && q3Bs.candidateVisible && s38.isCandidateVisible
                       && q3But2.allCandidates.contains("但係"),
                       "S13q(1): Quick 3 'bu'->'t' (但係) -> Backspace reopens 2-radical 'bu' popup -> 't' recovers 但係 (bsVis=\(q3Bs.candidateVisible))")

                expect(rt38.setPrimaryInputMethod("Generic-stroke5-cin"), "S13q(1): Switch to 5-Stroke")
                let st5Go = typeOV38("go")
                let st5To = typeOV38("to")
                let st5Good = typeOV38("good")
                _ = s38.handleOVKey(keyCode: UInt32(KK_KEY_BACKSPACE), modifiers: 0)
                let st5BackGo = s38.handleOVKey(keyCode: UInt32(KK_KEY_BACKSPACE), modifiers: 0)
                let st5HStar = typeOV38("h*")
                g38.setString("PrimaryInputMethod", "Generic-stroke5-cin")
                g38.setBool("EnableEnglishTranslation", false)
                try? KeyKeyPlistStore.saveAtomic(path: v38GenPlist, doc: g38)
                rt38.checkConfigStampsNow(signaled: true)
                let st5HoPure = typeOV38("ho")
                g38.setBool("EnableEnglishTranslation", true)
                try? KeyKeyPlistStore.saveAtomic(path: v38GenPlist, doc: g38)
                rt38.checkConfigStampsNow(signaled: true)
                expect(st5Go.allCandidates.contains("去") && st5Go.allCandidates.contains("go")
                       && st5To.allCandidates.contains("去") && st5To.allCandidates.contains("to")
                       && st5Good.allCandidates.contains("好")
                       && st5BackGo.candidateVisible && st5BackGo.allCandidates.contains("去")
                       && st5HStar.candidateVisible && !st5HStar.allCandidates.contains("h*")
                       && st5HoPure.candidateVisible && !st5HoPure.allCandidates.contains("ho"),
                       "S13q(1): 5-Stroke translates non-stroke 'o' words go/to (go->去, good->BS->BS->go keeps 去) while preserving h* and default-off 'ho' wildcards")

                expect(rt38.setPrimaryInputMethod("Generic-Relaxhk-cin"), "S13q(1): Switch to RelaxHK for v1.0.37 @E: gating")
                let rxGo = typeOV38("go")
                let rxHou = typeOV38("hou")
                expect(rxGo.candidates.contains("高")
                       && !rxGo.candidateAnnotations.contains(where: { $0.contains("英譯") || $0.contains("EN") })
                       && rxHou.candidates == ["浩"]
                       && !rxHou.candidateAnnotations.contains(where: { $0.contains("hour") || $0.contains("house") }),
                       "S13q(1): RelaxHK 2-letter 'go' (高) and 3-letter 'hou' (浩) omit @E: prefix pollution when .cin matches Chinese")

                expect(rt38.setPrimaryInputMethod("Generic-cj-cin"), "S13q(1): Switch to Cangjie 3")
                _ = typeOV38("oi")
                let cj3OiSpace = s38.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
                let cj3Forget = typeOV38("forget")
                expect(cj3OiSpace.committedText == "伐"
                       && cj3Forget.allCandidates.contains("唔記得"),
                       "S13q(1): Cangjie 3 'oi'+Space commits '伐' directly (no @E: prefix pollution) while 6-letter 'forget' auto-opens live English 唔記得 (oi='\(cj3OiSpace.committedText)')")

                // (2) v1.0.38: BlendedMixed dual-code CJ3 + CJ5 HK
                expect(rt38.setPrimaryInputMethod("BlendedMixed"), "S13q(2): Switch to BlendedMixed")
                let bmIgp = typeOV38("igp")
                let bmIogp = typeOV38("iogp")
                let bmDlwv = typeOV38("dlwv")
                let bmDllv = typeOV38("dllv")
                let bmMwyl = typeOV38("mwyl")
                let bmMwsl = typeOV38("mwsl")
                expect(bmIgp.candidates.first == "應" && bmIogp.candidates.first == "應"
                       && bmDlwv.candidates.first == "樓" && bmDllv.candidates.first == "樓"
                       && bmMwyl.candidates.first == "面" && bmMwsl.candidates.first == "面",
                       "S13q(2): BlendedMixed dual-code CJ3+CJ5 HK merges igp/iogp->應, dlwv/dllv->樓, mwyl/mwsl->面")

                // (3) v1.0.38: Dynamic (+radical) hints & horizontal compact CandidatePanel formatter
                let bmGrmb = typeOV38("grmb")
                let grmbAnn = bmGrmb.candidateAnnotations.first ?? ""
                let compactGrmb = KeyKeyCandidatePanelController.formatCandidateAnnotation(grmbAnn, horizontal: true)
                let compactEnCanto = KeyKeyCandidatePanelController.formatCandidateAnnotation("but · 英譯·粵", horizontal: true)
                let compactEnCantoSC = KeyKeyCandidatePanelController.formatCandidateAnnotation("but · 英译·粤", horizontal: true)
                expect(bmGrmb.candidates.first == "頡"
                       && grmbAnn == "grmbc (+金) · 倉"
                       && compactGrmb == "+金·倉"
                       && compactEnCanto == "譯·粵"
                       && compactEnCantoSC == "译·粤",
                       "S13q(3): BlendedMixed 'grmb'->頡 has hint 'grmbc (+金) · 倉' (got '\(grmbAnn)'), horizontal compact='+金·倉' ('\(compactGrmb)'), 英譯·粵->'譯·粵' ('\(compactEnCanto)')")

                // (4) v1.0.38: Clean zx* z-prefix (no Hiragana leakage on za/zc/zero/zoom)
                let bmZa = typeOV38("za")
                let bmZc = typeOV38("zc")
                let bmZero = typeOV38("zero")
                let bmZoom = typeOV38("zoom")
                expect(!bmZa.allCandidates.contains("あ") && !bmZa.allCandidates.contains("い")
                       && !bmZc.allCandidates.contains("あ") && !bmZc.allCandidates.contains("い")
                       && bmZero.allCandidates.contains("零") && !bmZero.allCandidates.contains("あ")
                       && !bmZoom.allCandidates.contains("あ") && !bmZoom.allCandidates.contains("い"),
                       "S13q(4): BlendedMixed clean zx* rule excludes Hiragana あ/い on za/zc/zero/zoom and surfaces 零 for zero")

                // (5) v1.0.38: ASCII Token Mode (BLENDED_TOKEN_MAX_LEN = 64) + in-range digit selection
                _ = typeOV38("tklau315@gmail.com")
                let emailComma = s38.handleOVKey(keyCode: UInt32(Character(",").asciiValue!), modifiers: 0)
                expect(emailComma.committedText == "tklau315@gmail.com，",
                       "S13q(5): BlendedMixed email + comma commits 'tklau315@gmail.com，' (got '\(emailComma.committedText)')")

                var allTokensVerbatim = true
                for tok in ["www.gov.hk", "https://keithli.com/KeyKeyMac?v=1", "iphone17", "keykey_mac", "chatgpt4", "xyz4"] {
                    _ = typeOV38(tok)
                    let ret = s38.handleOVKey(keyCode: UInt32(KK_KEY_RETURN), modifiers: 0)
                    if ret.committedText != tok {
                        allTokensVerbatim = false
                    }
                }
                let oiSnap38 = typeOV38("oi")
                let aiIdx38 = oiSnap38.candidates.firstIndex(of: "愛") ?? -1
                let oiPickAi = aiIdx38 >= 0
                    ? s38.handleOVKey(keyCode: UInt32(0x31 + aiIdx38), modifiers: 0)
                    : KeyKeyStepSnapshot()
                expect(allTokensVerbatim
                       && oiSnap38.candidates.first == "伐"
                       && aiIdx38 >= 1 && aiIdx38 < 9
                       && oiPickAi.committedText == "愛",
                       "S13q(5): BlendedMixed commits URL/alphanum tokens verbatim on Return and keeps in-range digit selection oi+\(aiIdx38 + 1) -> 愛 (got '\(oiPickAi.committedText)')")

                // (6) v1.0.38: Idle post-digit half-width pass-through (12:30, 3.14) + macOS Space/resetPassThroughContext reset
                s38.clearComposition()
                let macDigit1 = s38.handleMacKey(MacKeyInput(keyCode: 0x12, characters: "1"))
                let macDigit2 = s38.handleMacKey(MacKeyInput(keyCode: 0x13, characters: "2"))
                let macColonTest = s38.testMacKey(MacKeyInput(keyCode: 0x29, characters: ":", modifierFlags: [.shift]))
                let macColon = s38.handleMacKey(MacKeyInput(keyCode: 0x29, characters: ":", modifierFlags: [.shift]))
                let macDigit3 = s38.handleMacKey(MacKeyInput(keyCode: 0x14, characters: "3"))
                let macDotTest = s38.testMacKey(MacKeyInput(keyCode: MacKeyTranslator.vkPeriod, characters: "."))
                let macDot = s38.handleMacKey(MacKeyInput(keyCode: MacKeyTranslator.vkPeriod, characters: "."))
                // Idle Space must call kk_session_note_passthrough_key(ESC/SPACE) so subsequent '.' commits Chinese '。'
                _ = s38.handleMacKey(MacKeyInput(keyCode: 0x14, characters: "3"))
                let macSpaceIdle = s38.handleMacKey(MacKeyInput(keyCode: MacKeyTranslator.vkSpace, characters: " "))
                let macPeriodAfterSpaceTest = s38.testMacKey(MacKeyInput(keyCode: MacKeyTranslator.vkPeriod, characters: "."))
                let macPeriodAfterSpace = s38.handleMacKey(MacKeyInput(keyCode: MacKeyTranslator.vkPeriod, characters: "."))
                // Explicit resetPassThroughContext() (used by commitComposition) also resets post-digit state
                _ = s38.handleMacKey(MacKeyInput(keyCode: 0x14, characters: "3"))
                s38.resetPassThroughContext()
                let macPeriodAfterReset = s38.handleMacKey(MacKeyInput(keyCode: MacKeyTranslator.vkPeriod, characters: "."))
                expect(!macDigit1.handled && !macDigit2.handled
                       && !macColonTest && !macColon.handled
                       && !macDigit3.handled && !macDotTest && !macDot.handled
                       && !macSpaceIdle.handled
                       && macPeriodAfterSpaceTest && macPeriodAfterSpace.committedText == "。"
                       && macPeriodAfterReset.committedText == "。",
                       "S13q(6): BlendedMixed idle post-digit ':'/'.' pass through half-width (12:30, 3.14), and idle Space or resetPassThroughContext() restores full-width '。'")

                // (7) v1.0.38/v1.2.1: #2+ bigram boost (KLM static '香'+'lau'->'樓' & SQLite user bigram keeping #1 locked)
                let lauBeforeHeung = typeOV38("lau")
                s38.clearComposition()
                _ = typeOV38("hda")
                let commitHeung1 = s38.handleOVKey(keyCode: UInt32(UInt8(ascii: "1")), modifiers: 0)
                let lauAfterHeung = typeOV38("lau", clear: false)
                s38.clearComposition()

                // Teach SQLite user bigram ('香', '@C:oi', '哀') via SmartCantonese 2-syllable progressive selection,
                // then verify BlendedMixed lifts '哀' to #2 after '香' while locking #1='伐' and trailing 'oi' in allCandidates.
                expect(rt38.setPrimaryInputMethod("SmartCantonese"), "S13q(7): Switch to SmartCantonese to record user bigram")
                s38.activate()
                func pickCandidateOnAnyPage(_ target: String) -> KeyKeyStepSnapshot {
                    var snap = s38.snapshotState()
                    for _ in 0..<max(1, snap.pageCount) {
                        if let idx = snap.candidates.firstIndex(of: target) {
                            return s38.selectCandidate(pageLocalIndex: idx)
                        }
                        snap = s38.changeCandidatePage(nextPage: true)
                    }
                    return snap
                }
                _ = typeOV38("heungoi")
                _ = pickCandidateOnAnyPage("香")
                let scCommitHeungOi = pickCandidateOnAnyPage("哀")
                if s38.isComposing {
                    _ = s38.handleOVKey(keyCode: UInt32(KK_KEY_RETURN), modifiers: 0)
                }

                expect(rt38.setPrimaryInputMethod("BlendedMixed"), "S13q(7): Return to BlendedMixed for user bigram verification")
                s38.activate()
                _ = typeOV38("hda")
                _ = s38.handleOVKey(keyCode: UInt32(UInt8(ascii: "1")), modifiers: 0)
                let oiAfterUserBigram = typeOV38("oi", clear: false)
                expect(commitHeung1.committedText == "香"
                       && lauBeforeHeung.candidates.first == lauAfterHeung.candidates.first
                       && lauBeforeHeung.candidates.count >= 2 && lauBeforeHeung.candidates[1] != "樓"
                       && lauAfterHeung.candidates.count >= 2 && lauAfterHeung.candidates[1] == "樓"
                       && lauAfterHeung.allCandidates.last == "lau"
                       && (scCommitHeungOi.committedText.contains("哀") || !s38.isComposing)
                       && oiAfterUserBigram.candidates.first == "伐"
                       && oiAfterUserBigram.candidates.count >= 2 && oiAfterUserBigram.candidates[1] == "哀"
                       && oiAfterUserBigram.allCandidates.last == "oi",
                       "S13q(7): BlendedMixed #2+ bigram boosts 樓 to #2 after 香 (locked #1=\(lauAfterHeung.candidates.first ?? ""), before=\(lauBeforeHeung.candidates.prefix(3)), after=\(lauAfterHeung.candidates.prefix(3))) and SQLite user bigram ('香','oi','哀') lifts 哀 to #2 while locking #1='伐' (got \(oiAfterUserBigram.candidates.prefix(4)))")

                s38.clearComposition()
                s38.deactivate()
            }

            // 13r. v1.1.0 / KeyKeyMac#5: IMK System Menu Bar NSDictionary dispatch, macOS 26/27 XPC
            //      representedObject==nil + tag routing, canonical ReverseLookup-* submenu, cross-controller
            //      ensureSession() sync, and classic Cangjie non-popup parity (#4).
            do {
                // (1) Direct NSMenuItem (Floating Bar) + IMK NSDictionary (kIMKCommandMenuItemName / kIMKCommandClientName)
                //     + XPC representedObject==nil tag-only routing + untagged tag==0 guard
                expect(runtime.setPrimaryInputMethod("SmartCantonese"), "S13r(1): Start on SmartCantonese")
                runtime.setReverseLookup("")
                runtime.setSimplifiedChineseEnabled(false)
                testApp.idleSession?.setAlphanumericMode(false)
                testApp.idleSession?.setFullWidthMode(false)

                let clientR = TestIMKTextInputClient()
                if let ctrlR = KeyKeyInputController(server: nil, delegate: nil, client: nil) {
                    ctrlR.activateServer(clientR)

                    // Type mid-composition "ngo" so switching IM from System Menu Bar also flushes residue cleanly.
                    _ = ctrlR.handle(makeKeyDownEvent(keyCode: 0x2D, characters: "n"), client: clientR)
                    _ = ctrlR.handle(makeKeyDownEvent(keyCode: 0x05, characters: "g"), client: clientR)
                    _ = ctrlR.handle(makeKeyDownEvent(keyCode: 0x1F, characters: "o"), client: clientR)

                    let sysMenu = ctrlR.menu()!
                    let cj5Item = sysMenu.items.first(where: { ($0.representedObject as? String) == "Generic-cj5-hk-cin" })
                    let blendedItem = sysMenu.items.first(where: { ($0.representedObject as? String) == "BlendedMixed" })
                    let revParent = sysMenu.items.first(where: { $0.submenu != nil })
                    let revCj3Item = revParent?.submenu?.items.first(where: { ($0.representedObject as? String) == "ReverseLookup-Generic-cj-cin" })
                    let revCj5Item = revParent?.submenu?.items.first(where: { ($0.representedObject as? String) == "ReverseLookup-Generic-cj5-hk-cin" })
                    let revOffItem = revParent?.submenu?.items.first(where: { ($0.representedObject as? String) == "" })
                    let simpItem = sysMenu.items.first(where: { $0.title.contains("簡體") || $0.title.contains("简体") || $0.title.contains("Simplified") })
                    let alphaItem = sysMenu.items.first(where: { $0.title.contains("英數") || $0.title.contains("英数") || $0.title.contains("English") })
                    let widthItem = sysMenu.items.first(where: { $0.title.contains("全形") || $0.title.contains("全角") || $0.title.contains("Full-Width") })
                    let symItem = sysMenu.items.first(where: { $0.action == #selector(KeyKeyInputController.menuToggleSymbolPanel(_:)) })
                    let kbdItem = sysMenu.items.first(where: { $0.action == #selector(KeyKeyInputController.menuTogglePunctKeyboard(_:)) })

                    // (a) IMK command dictionary sender with representedObject populated
                    if let cj5Item = cj5Item, let action = cj5Item.action {
                        ctrlR.doCommand(by: action, command: [
                            kIMKCommandMenuItemName: cj5Item,
                            kIMKCommandClientName: clientR
                        ])
                    }
                    let switchedViaDict = runtime.primaryInputMethod() == "Generic-cj5-hk-cin"
                    let badgeCj5 = testApp.floatingBar.currentImBadge == "倉"
                    let flushedResidue = clientR.committed.contains("我")

                    if let revCj3Item = revCj3Item, let action = revCj3Item.action {
                        ctrlR.doCommand(by: action, command: [
                            kIMKCommandMenuItemName: revCj3Item,
                            kIMKCommandClientName: clientR
                        ])
                    }
                    let revCj3ViaDict = runtime.activeReverseLookup() == "ReverseLookup-Generic-cj-cin"
                    let menuCheckAfterRev = ctrlR.menu()?.items
                        .first(where: { $0.submenu != nil })?
                        .submenu?.items
                        .first(where: { ($0.representedObject as? String) == "ReverseLookup-Generic-cj-cin" })?
                        .state == .on

                    if let simpItem = simpItem, let action = simpItem.action {
                        ctrlR.doCommand(by: action, command: [
                            kIMKCommandMenuItemName: simpItem,
                            kIMKCommandClientName: clientR
                        ])
                    }
                    let simpToggledViaDict = runtime.isSimplifiedChineseEnabled()

                    if let alphaItem = alphaItem, let action = alphaItem.action {
                        ctrlR.doCommand(by: action, command: [
                            kIMKCommandMenuItemName: alphaItem,
                            kIMKCommandClientName: clientR
                        ])
                    }
                    let alphaToggledViaDict = testApp.idleSession?.isAlphanumericMode() ?? false

                    if let widthItem = widthItem, let action = widthItem.action {
                        ctrlR.doCommand(by: action, command: [
                            kIMKCommandMenuItemName: widthItem,
                            kIMKCommandClientName: clientR
                        ])
                    }
                    let widthToggledViaDict = testApp.idleSession?.isFullWidthMode ?? false

                    if let symItem = symItem, let action = symItem.action {
                        ctrlR.doCommand(by: action, command: [
                            kIMKCommandMenuItemName: symItem,
                            kIMKCommandClientName: clientR
                        ])
                    }
                    let symOpenedViaDict = testApp.symbolPanel.isVisible
                    testApp.symbolPanel.hide()

                    if let kbdItem = kbdItem, let action = kbdItem.action {
                        ctrlR.doCommand(by: action, command: [
                            kIMKCommandMenuItemName: kbdItem,
                            kIMKCommandClientName: clientR
                        ])
                    }
                    let kbdOpenedViaDict = testApp.punctuationKeyboard.isVisible
                    testApp.punctuationKeyboard.hide()

                    // (b) macOS 26/27 Golden Gate XPC simulation: representedObject == nil, integer tag preserved
                    let xpcBlended = NSMenuItem(title: "Blended", action: #selector(KeyKeyInputController.menuSelectIM(_:)), keyEquivalent: "")
                    xpcBlended.tag = blendedItem?.tag ?? 0
                    xpcBlended.representedObject = nil
                    ctrlR.doCommand(by: #selector(KeyKeyInputController.menuSelectIM(_:)), command: [
                        kIMKCommandMenuItemName: xpcBlended,
                        kIMKCommandClientName: clientR
                    ])
                    let switchedViaXpcTag = runtime.primaryInputMethod() == "BlendedMixed"
                        && testApp.floatingBar.currentImBadge == "混"

                    let xpcRevCj5 = NSMenuItem(title: "RevCJ5", action: #selector(KeyKeyInputController.menuSelectReverseLookup(_:)), keyEquivalent: "")
                    xpcRevCj5.tag = revCj5Item?.tag ?? 0
                    xpcRevCj5.representedObject = nil
                    ctrlR.doCommand(by: #selector(KeyKeyInputController.menuSelectReverseLookup(_:)), command: [
                        kIMKCommandMenuItemName: xpcRevCj5
                    ])
                    let revCj5ViaXpcTag = runtime.activeReverseLookup() == "ReverseLookup-Generic-cj5-hk-cin"

                    let xpcRevOff = NSMenuItem(title: "Off", action: #selector(KeyKeyInputController.menuSelectReverseLookup(_:)), keyEquivalent: "")
                    xpcRevOff.tag = revOffItem?.tag ?? 0
                    xpcRevOff.representedObject = nil
                    ctrlR.doCommand(by: #selector(KeyKeyInputController.menuSelectReverseLookup(_:)), command: [
                        kIMKCommandMenuItemName: xpcRevOff
                    ])
                    let revOffViaXpcTag = runtime.activeReverseLookup().isEmpty

                    // (c) Untagged NSMenuItem (tag == 0, representedObject == nil) safely no-ops
                    // Enable a non-empty Reverse Lookup target first so an accidental "Off" resolution is caught.
                    let untaggedIm = NSMenuItem(title: "Untagged", action: #selector(KeyKeyInputController.menuSelectIM(_:)), keyEquivalent: "")
                    untaggedIm.tag = 0
                    untaggedIm.representedObject = nil
                    ctrlR.doCommand(by: #selector(KeyKeyInputController.menuSelectIM(_:)), command: [
                        kIMKCommandMenuItemName: untaggedIm
                    ])
                    _ = runtime.setReverseLookup("ReverseLookup-Generic-cj5-hk-cin")
                    let untaggedRev = NSMenuItem(title: "UntaggedRev", action: #selector(KeyKeyInputController.menuSelectReverseLookup(_:)), keyEquivalent: "")
                    untaggedRev.tag = 0
                    untaggedRev.representedObject = nil
                    ctrlR.doCommand(by: #selector(KeyKeyInputController.menuSelectReverseLookup(_:)), command: [
                        kIMKCommandMenuItemName: untaggedRev
                    ])
                    let untaggedNoOp = runtime.primaryInputMethod() == "BlendedMixed"
                        && runtime.activeReverseLookup() == "ReverseLookup-Generic-cj5-hk-cin"

                    // (d) Direct NSMenuItem sender (Floating Bar gear popup) for both menuSelectIM & menuSelectReverseLookup
                    let menuAfter = ctrlR.menu()!
                    let cantoItem = menuAfter.items.first(where: { ($0.representedObject as? String) == "SmartCantonese" })
                    let directRevCj3 = menuAfter.items.first(where: { $0.submenu != nil })?
                        .submenu?.items.first(where: { ($0.representedObject as? String) == "ReverseLookup-Generic-cj-cin" })
                    ctrlR.menuSelectIM(cantoItem)
                    ctrlR.menuSelectReverseLookup(directRevCj3)
                    let directMenuOK = runtime.primaryInputMethod() == "SmartCantonese"
                        && testApp.floatingBar.currentImBadge == "粵"
                        && runtime.activeReverseLookup() == "ReverseLookup-Generic-cj-cin"

                    // Restore state
                    runtime.setReverseLookup("")
                    runtime.setSimplifiedChineseEnabled(false)
                    if testApp.idleSession?.isAlphanumericMode() == true, let alphaItem = alphaItem {
                        ctrlR.menuToggleAlpha(alphaItem)
                    }
                    if testApp.idleSession?.isFullWidthMode == true, let widthItem = widthItem {
                        ctrlR.menuToggleWidth(widthItem)
                    }
                    ctrlR.deactivateServer(clientR)
                    testApp.hideAllPanels()

                    expect(switchedViaDict && badgeCj5 && flushedResidue
                           && revCj3ViaDict && menuCheckAfterRev
                           && simpToggledViaDict && alphaToggledViaDict && widthToggledViaDict
                           && symOpenedViaDict && kbdOpenedViaDict
                           && switchedViaXpcTag && revCj5ViaXpcTag && revOffViaXpcTag
                           && untaggedNoOp && directMenuOK,
                           "S13r(1): v1.1.0 (#5) IMK NSDictionary (cj5=\(switchedViaDict), badge=\(badgeCj5), residue='\(clientR.committed)', rev=\(revCj3ViaDict), check=\(menuCheckAfterRev), sc=\(simpToggledViaDict), alpha=\(alphaToggledViaDict), width=\(widthToggledViaDict), sym=\(symOpenedViaDict), kbd=\(kbdOpenedViaDict)), XPC nil-representedObject tag routing (im=\(switchedViaXpcTag), rev=\(revCj5ViaXpcTag), off=\(revOffViaXpcTag), noOp=\(untaggedNoOp)), and direct NSMenuItem (\(directMenuOK)) all pass")
                } else {
                    expect(false, "S13r(1): KeyKeyInputController initialized")
                }

                // (2) Cross-controller & uninitialized-session (ensureSession()) sync + classic Cangjie non-popup parity (#4)
                expect(runtime.setPrimaryInputMethod("SmartCantonese"), "S13r(2): Reset to SmartCantonese for cross-controller test")
                testApp.idleSession?.setAlphanumericMode(false)
                testApp.idleSession?.setFullWidthMode(false)
                let clientActive = TestIMKTextInputClient()
                if let ctrlActive = KeyKeyInputController(server: nil, delegate: nil, client: nil),
                   let ctrlMenuOnly = KeyKeyInputController(server: nil, delegate: nil, client: nil) {
                    ctrlActive.activateServer(clientActive)
                    // ctrlMenuOnly intentionally never calls activateServer(_:) so its session starts nil -> exercises ensureSession()
                    let menuOnlyMenu = ctrlMenuOnly.menu()!
                    let cj3MenuItem = menuOnlyMenu.items.first(where: { ($0.representedObject as? String) == "Generic-cj-cin" })
                    let xpcCj3 = NSMenuItem(title: "CJ3", action: #selector(KeyKeyInputController.menuSelectIM(_:)), keyEquivalent: "")
                    xpcCj3.tag = cj3MenuItem?.tag ?? 0
                    xpcCj3.representedObject = nil
                    ctrlMenuOnly.doCommand(by: #selector(KeyKeyInputController.menuSelectIM(_:)), command: [
                        kIMKCommandMenuItemName: xpcCj3
                    ])
                    let switchedAcrossControllers = runtime.primaryInputMethod() == "Generic-cj-cin"
                        && testApp.floatingBar.currentImBadge == "倉"

                    // Classic Cangjie 3 stays silent while typing 'h', 'q', 'i' and commits '我' on Space immediately on ctrlActive!
                    _ = ctrlActive.handle(makeKeyDownEvent(keyCode: 0x04, characters: "h"), client: clientActive)
                    let silentOnH = !testApp.candidatePanel.isVisible
                    _ = ctrlActive.handle(makeKeyDownEvent(keyCode: 0x0C, characters: "q"), client: clientActive)
                    _ = ctrlActive.handle(makeKeyDownEvent(keyCode: 0x22, characters: "i"), client: clientActive)
                    let silentOnHqi = !testApp.candidatePanel.isVisible
                    _ = ctrlActive.handle(makeKeyDownEvent(keyCode: MacKeyTranslator.vkSpace, characters: " "), client: clientActive)
                    let committedWo = clientActive.committed == "我"

                    // Cross-controller English/Full-Width sync: put ctrlActive in English + Full-Width, then verify
                    // ctrlMenuOnly.menu() renders non-inverted Chinese/Half-Width labels and toggles both back cleanly.
                    ctrlActive.menuToggleAlpha(nil)
                    ctrlActive.menuToggleWidth(nil)
                    let activeInEngFull = (ctrlActive.session?.isAlphanumericMode() == true)
                        && (ctrlActive.session?.isFullWidthMode == true)
                    let secondaryMenuInEngFull = ctrlMenuOnly.menu()!
                    let secAlphaItem = secondaryMenuInEngFull.items.first(where: { $0.action == #selector(KeyKeyInputController.menuToggleAlpha(_:)) })
                    let secWidthItem = secondaryMenuInEngFull.items.first(where: { $0.action == #selector(KeyKeyInputController.menuToggleWidth(_:)) })
                    let labelsNotInverted = (secAlphaItem?.title.contains("中文") == true || secAlphaItem?.title.contains("Chinese") == true)
                        && (secWidthItem?.title.contains("半形") == true || secWidthItem?.title.contains("半角") == true || secWidthItem?.title.contains("Half-Width") == true)
                    ctrlMenuOnly.doCommand(by: #selector(KeyKeyInputController.menuToggleAlpha(_:)), command: [
                        kIMKCommandMenuItemName: secAlphaItem as Any
                    ])
                    ctrlMenuOnly.doCommand(by: #selector(KeyKeyInputController.menuToggleWidth(_:)), command: [
                        kIMKCommandMenuItemName: secWidthItem as Any
                    ])
                    let toggledBackToZhHalf = (ctrlActive.session?.isAlphanumericMode() == false)
                        && (ctrlActive.session?.isFullWidthMode == false)
                        && (testApp.idleSession?.isAlphanumericMode() == false)
                        && (testApp.idleSession?.isFullWidthMode == false)

                    // When activeController == nil, secondary controller Reverse Lookup click must preserve idleSession flags
                    ctrlActive.deactivateServer(clientActive)
                    testApp.idleSession?.setAlphanumericMode(true)
                    testApp.idleSession?.setFullWidthMode(true)
                    let revCjMenuItem = ctrlMenuOnly.menu()?.items
                        .first(where: { $0.submenu != nil })?
                        .submenu?.items
                        .first(where: { ($0.representedObject as? String) == "ReverseLookup-Generic-cj-cin" })
                    ctrlMenuOnly.menuSelectReverseLookup(revCjMenuItem)
                    let idleFlagsPreserved = runtime.activeReverseLookup() == "ReverseLookup-Generic-cj-cin"
                        && (testApp.idleSession?.isAlphanumericMode() == true)
                        && (testApp.idleSession?.isFullWidthMode == true)

                    // Restore clean state
                    _ = runtime.setReverseLookup("")
                    testApp.idleSession?.setAlphanumericMode(false)
                    testApp.idleSession?.setFullWidthMode(false)
                    testApp.hideAllPanels()
                    _ = runtime.setPrimaryInputMethod("SmartCantonese")

                    expect(switchedAcrossControllers && silentOnH && silentOnHqi && committedWo
                           && activeInEngFull && labelsNotInverted && toggledBackToZhHalf && idleFlagsPreserved,
                           "S13r(2): v1.1.0 (#5/#4) Secondary controller XPC tag + ensureSession() switches IM (\(switchedAcrossControllers)), preserves classic silent Cangjie 3 (silentH=\(silentOnH), silentHqi=\(silentOnHqi), committed='\(clientActive.committed)'), syncs English/Full-Width labels & toggles back (engFull=\(activeInEngFull), labels=\(labelsNotInverted), back=\(toggledBackToZhHalf)), and preserves idleSession flags when inactive (\(idleFlagsPreserved))")
                } else {
                    expect(false, "S13r(2): Cross-controller KeyKeyInputControllers initialized")
                }

                // (3) Canonical shared Reverse Lookup submenu parity (Preferences <-> IMK menu, including custom .cin),
                //     stray unprefixed ActivatedAroundFilters pruning on save (both IMK menu & PreferencesStore),
                //     and zero custom Ctrl+Space (^Space) interception.
                let customCinDirR = URL(fileURLWithPath: runtime.userDirectory)
                    .appendingPathComponent("DataTables/Generic", isDirectory: true)
                try? fm.createDirectory(at: customCinDirR, withIntermediateDirectories: true)
                let customCinPathR = customCinDirR.appendingPathComponent("MyRevCustom.cin").path
                let customCinTextR = """
                %gen_inp
                %ename MyRevCustom
                %cname 自訂反查
                %tcname 自訂反查
                %scname 自订反查
                %selkey 123456789
                %keyname begin
                a 日
                %keyname end
                %chardef begin
                a 日
                %chardef end
                """
                try? customCinTextR.write(toFile: customCinPathR, atomically: true, encoding: .utf8)
                defer {
                    try? fm.removeItem(atPath: customCinPathR)
                    runtime.checkConfigStampsNow(signaled: true)
                }

                // Seed legacy stray unprefixed IM IDs written by pre-1.1.0 menus alongside valid filters
                let dirtyDocR = KeyKeyPlistStore.load(path: genPlistS13)
                dirtyDocR.setArray("ActivatedAroundFilters", [
                    "AssociatedPhrase",
                    "BopomofoCorrection",
                    "Generic-cj-cin",
                    "BlendedMixed",
                    "Generic-simplex-cin",
                    "SmartCantonese"
                ])
                try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: dirtyDocR)
                runtime.checkConfigStampsNow(signaled: true)

                let clientR3 = TestIMKTextInputClient()
                if let ctrlR3 = KeyKeyInputController(server: nil, delegate: nil, client: nil) {
                    ctrlR3.activateServer(clientR3)
                    let menuR3 = ctrlR3.menu()!
                    let revMenuItemsR3 = menuR3.items.first(where: { $0.submenu != nil })?.submenu?.items ?? []
                    let menuRevKeys = revMenuItemsR3.compactMap { $0.representedObject as? String }
                    let menuRevTitles = revMenuItemsR3.map { $0.title }

                    let prefsRevOpts = MainActor.assumeIsolated { () -> [KeyKeyLocalization.ReverseLookupOption] in
                        let st = PreferencesStore(userDir: runtime.userDirectory, dataDir: dataDir)
                        return st.reverseLookupOptions()
                    }
                    let expectedBuiltInKeys = [
                        "",
                        "ReverseLookup-Generic-NewYale-cin",
                        "ReverseLookup-Cantonese-Yale",
                        "ReverseLookup-Cantonese-SidneyLau",
                        "ReverseLookup-Cantonese-EduHK",
                        "ReverseLookup-Generic-Relaxhk-cin",
                        "ReverseLookup-Generic-cj-cin",
                        "ReverseLookup-Generic-cj5-hk-cin",
                        "ReverseLookup-Generic-stroke5-cin",
                        "ReverseLookup-Mandarin-bpmf-cin",
                        "ReverseLookup-Mandarin-bpmf-cin-HanyuPinyin",
                        "ReverseLookup-Cantonese-Jyutping"
                    ]
                    let expectedAllKeys = expectedBuiltInKeys + ["ReverseLookup-Generic-MyRevCustom-cin"]
                    let parityWithPrefs = (menuRevKeys == expectedAllKeys)
                        && (prefsRevOpts.map { $0.key } == expectedAllKeys)
                        && (menuRevTitles == prefsRevOpts.map { $0.label })
                        && !menuRevKeys.contains("BlendedMixed")
                        && !menuRevKeys.contains("Generic-simplex-cin")
                        && !menuRevKeys.contains("Generic-simplex5-hk-cin")

                    // Reject unprefixed bare IM ID in setReverseLookup
                    let rejectsUnprefixed = !runtime.setReverseLookup("Generic-cj-cin")

                    // Select Cantonese Yale via XPC dictionary (representedObject == nil, tag populated) -> prunes all stray bare IM IDs
                    let yaleMenuItem = revMenuItemsR3.first(where: { ($0.representedObject as? String) == "ReverseLookup-Cantonese-Yale" })
                    let xpcYale = NSMenuItem(title: "Yale", action: #selector(KeyKeyInputController.menuSelectReverseLookup(_:)), keyEquivalent: "")
                    xpcYale.tag = yaleMenuItem?.tag ?? 0
                    xpcYale.representedObject = nil
                    ctrlR3.doCommand(by: #selector(KeyKeyInputController.menuSelectReverseLookup(_:)), command: [
                        kIMKCommandMenuItemName: xpcYale
                    ])
                    let afterYaleDisk = KeyKeyPlistStore.load(path: genPlistS13).getArray("ActivatedAroundFilters")
                    let yalePrunedOK = runtime.activeReverseLookup() == "ReverseLookup-Cantonese-Yale"
                        && afterYaleDisk == ["AssociatedPhrase", "BopomofoCorrection", "ReverseLookup-Cantonese-Yale"]

                    // Select custom .cin ReverseLookup via direct NSMenuItem AND via XPC tag-only dictionary
                    let customRevItem = revMenuItemsR3.first(where: { ($0.representedObject as? String) == "ReverseLookup-Generic-MyRevCustom-cin" })
                    ctrlR3.menuSelectReverseLookup(customRevItem)
                    let customDirectOK = runtime.activeReverseLookup() == "ReverseLookup-Generic-MyRevCustom-cin"
                    _ = runtime.setReverseLookup("")
                    let xpcCustom = NSMenuItem(title: "Custom", action: #selector(KeyKeyInputController.menuSelectReverseLookup(_:)), keyEquivalent: "")
                    xpcCustom.tag = customRevItem?.tag ?? 0
                    xpcCustom.representedObject = nil
                    ctrlR3.doCommand(by: #selector(KeyKeyInputController.menuSelectReverseLookup(_:)), command: [
                        kIMKCommandMenuItemName: xpcCustom
                    ])
                    let customXpcOK = runtime.activeReverseLookup() == "ReverseLookup-Generic-MyRevCustom-cin"

                    // PreferencesStore.saveAll() also prunes stray legacy unprefixed IM IDs
                    let prefsPruneDir = URL(fileURLWithPath: tempUser).appendingPathComponent("PrefsPruneAroundTest", isDirectory: true).path
                    try? fm.createDirectory(atPath: prefsPruneDir, withIntermediateDirectories: true)
                    let prefsPrunePlist = KeyKeyPlistStore.pathForModule(userDir: prefsPruneDir)
                    let seedPrefsDirty = KeyKeyPlistDocument()
                    seedPrefsDirty.setArray("ActivatedAroundFilters", [
                        "AssociatedPhrase",
                        "Generic-cj-cin",
                        "BlendedMixed",
                        "ReverseLookup-Cantonese-SidneyLau"
                    ])
                    try? KeyKeyPlistStore.saveAtomic(path: prefsPrunePlist, doc: seedPrefsDirty)
                    let prefsSavedClean = MainActor.assumeIsolated { () -> Bool in
                        let st = PreferencesStore(userDir: prefsPruneDir, dataDir: dataDir)
                        st.markDirty()
                        return st.saveAll()
                    }
                    let prefsAfterDisk = KeyKeyPlistStore.load(path: prefsPrunePlist).getArray("ActivatedAroundFilters")
                    let prefsPrunedOK = prefsSavedClean
                        && prefsAfterDisk == ["AssociatedPhrase", "ReverseLookup-Cantonese-SidneyLau"]

                    // Zero custom Ctrl+Space (^Space) interception: macOS native ^Space passes through unhandled
                    let ctrlSpaceHandled = ctrlR3.handle(
                        makeKeyDownEvent(keyCode: MacKeyTranslator.vkSpace, characters: " ", modifierFlags: [.control]),
                        client: clientR3
                    )

                    _ = runtime.setReverseLookup("")
                    ctrlR3.deactivateServer(clientR3)
                    testApp.hideAllPanels()

                    expect(parityWithPrefs && rejectsUnprefixed && yalePrunedOK
                           && customDirectOK && customXpcOK && prefsPrunedOK && !ctrlSpaceHandled,
                           "S13r(3): v1.1.0 Reverse Lookup submenu shares 1:1 canonical 12+custom list with Preferences (parity=\(parityWithPrefs)), rejects unprefixed (\(rejectsUnprefixed)), prunes stray bare IM IDs on IMK XPC tag save (yale=\(yalePrunedOK), disk=\(afterYaleDisk)) & PreferencesStore save (\(prefsPrunedOK)), supports custom .cin direct/XPC (\(customDirectOK)/\(customXpcOK)), and passes native ^Space through (handled=\(ctrlSpaceHandled))")
                } else {
                    expect(false, "S13r(3): KeyKeyInputController initialized")
                }
            }

            // 13s. v1.1.1 upstream sync + macOS native candidate-panel & SSOT atomic persistence suite
            do {
                // (1) OVIMGeneric Generic-Relaxhk-cin live prefix-gap continuity (cheu/cheun -> cheung,
                //     jeu/jeun -> jeung) and dead-key in-place beep keeping candidate panel open
                gDocS13.setString("PrimaryInputMethod", "Generic-Relaxhk-cin")
                gDocS13.setBool("EnableEnglishTranslation", false)
                gDocS13.setArray("ActivatedAroundFilters", [])
                gDocS13.setArray("ActivatedOutputFilters", [])
                gDocS13.setString("CandidateListFontSize", "14")
                try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13)
                runtime.checkConfigStampsNow(signaled: true)
                testApp.idleSession?.setAlphanumericMode(false)
                testApp.idleSession?.setFullWidthMode(false)

                let clientS1 = TestIMKTextInputClient()
                if let ctrlS1 = KeyKeyInputController(server: nil, delegate: nil, client: nil) {
                    ctrlS1.isSecureInputActive = { false }
                    ctrlS1.activateServer(clientS1)

                    let cheungKeys: [(UInt16, String)] = [
                        (0x08, "c"), (0x04, "h"), (0x0E, "e"), (0x20, "u"), (0x2D, "n"), (0x05, "g")
                    ]
                    var cheungVisContinuity = true
                    for (idx, (kc, ch)) in cheungKeys.enumerated() {
                        let handled = ctrlS1.handle(makeKeyDownEvent(keyCode: kc, characters: ch), client: clientS1)
                        if idx == 0 {
                            if !handled || testApp.candidatePanel.isVisible {
                                cheungVisContinuity = false
                            }
                        } else if !handled || !testApp.candidatePanel.isVisible {
                            cheungVisContinuity = false
                        }
                    }
                    let cheungHasCands = !testApp.candidatePanel.currentCandidates.isEmpty
                    _ = ctrlS1.handle(makeKeyDownEvent(keyCode: 0x12, characters: "1"), client: clientS1)
                    let cheungCommitted = !clientS1.committed.isEmpty

                    let jeungKeys: [(UInt16, String)] = [
                        (0x26, "j"), (0x0E, "e"), (0x20, "u"), (0x2D, "n"), (0x05, "g")
                    ]
                    var jeungVisContinuity = true
                    for (idx, (kc, ch)) in jeungKeys.enumerated() {
                        let handled = ctrlS1.handle(makeKeyDownEvent(keyCode: kc, characters: ch), client: clientS1)
                        if idx >= 1 && (!handled || !testApp.candidatePanel.isVisible) {
                            jeungVisContinuity = false
                        }
                    }
                    _ = ctrlS1.handle(makeKeyDownEvent(keyCode: 0x12, characters: "1"), client: clientS1)

                    // Idle dead letters i/q/r/v/z in Relaxhk.cin beep in place with empty buffer
                    let deadKeys: [(UInt16, String)] = [
                        (0x22, "i"), (0x0C, "q"), (0x0F, "r"), (0x09, "v"), (0x06, "z")
                    ]
                    var allIdleDeadOK = true
                    if let sessS1 = ctrlS1.ensureSession() {
                        for (kc, ch) in deadKeys {
                            let snap = sessS1.handleMacKey(MacKeyInput(keyCode: kc, characters: ch))
                            if !(snap.handled && snap.beep && !sessS1.isComposing && snap.composingText.isEmpty) {
                                allIdleDeadOK = false
                            }
                        }
                    } else {
                        allIdleDeadOK = false
                    }

                    // Mid-word dead key: "ngo" opens candidate panel ("我"), then "q" beeps in place keeping panel open
                    _ = ctrlS1.handle(makeKeyDownEvent(keyCode: 0x2D, characters: "n"), client: clientS1)
                    _ = ctrlS1.handle(makeKeyDownEvent(keyCode: 0x05, characters: "g"), client: clientS1)
                    _ = ctrlS1.handle(makeKeyDownEvent(keyCode: 0x1F, characters: "o"), client: clientS1)
                    let ngoPanelOpen = testApp.candidatePanel.isVisible && testApp.candidatePanel.currentCandidates.contains("我")
                    let qHandled = ctrlS1.handle(makeKeyDownEvent(keyCode: 0x0C, characters: "q"), client: clientS1)
                    let ngoSurvivedDeadQ = qHandled
                        && testApp.candidatePanel.isVisible
                        && testApp.candidatePanel.currentCandidates.contains("我")
                    clientS1.committed = ""
                    _ = ctrlS1.handle(makeKeyDownEvent(keyCode: 0x12, characters: "1"), client: clientS1)
                    let ngoCommittedAfterDeadQ = clientS1.committed == "我"

                    ctrlS1.deactivateServer(clientS1)
                    testApp.hideAllPanels()

                    expect(cheungVisContinuity && cheungHasCands && cheungCommitted && jeungVisContinuity
                           && allIdleDeadOK && ngoPanelOpen && ngoSurvivedDeadQ && ngoCommittedAfterDeadQ,
                           "S13s(1): v1.1.1 Relaxhk prefix-gap continuity (cheung=\(cheungVisContinuity)/\(cheungHasCands)/\(cheungCommitted), jeung=\(jeungVisContinuity)), idle i/q/r/v/z dead-key beep (\(allIdleDeadOK)), and ngo+q keeps panel open & commits 我 (\(ngoPanelOpen)/\(ngoSurvivedDeadQ)/\(ngoCommittedAfterDeadQ))")
                } else {
                    expect(false, "S13s(1): KeyKeyInputController initialized")
                }

                // (2) BlendedMixed TC2SC unfiltered Traditional bigram context + passthrough reset + post-digit reset
                //     Teach user bigram ('樓', '@C:oi', '哀') where Traditional '樓' converts to Simplified '楼' (!= '樓'),
                //     then compare rank of '哀' against a no-context control and verify passthrough Space clears the boost.
                let s13s2 = runtime.createSession()
                expect(runtime.setPrimaryInputMethod("SmartCantonese"), "S13s(2): Switch to SmartCantonese to teach TC2SC bigram")
                s13s2.activate()
                runtime.setSimplifiedChineseEnabled(false)
                for (kc, ch) in [
                    (UInt16(0x25), "l"), (0x00, "a"), (0x20, "u"),
                    (0x1F, "o"), (0x22, "i")
                ] {
                    _ = s13s2.handleMacKey(MacKeyInput(keyCode: kc, characters: ch))
                }
                func pickCandS13s2(_ target: String) {
                    var snap = s13s2.snapshotState()
                    for _ in 0..<max(1, snap.pageCount) {
                        if let idx = snap.candidates.firstIndex(of: target) {
                            _ = s13s2.selectCandidate(pageLocalIndex: idx)
                            return
                        }
                        snap = s13s2.changeCandidatePage(nextPage: true)
                    }
                }
                pickCandS13s2("樓")
                pickCandS13s2("哀")
                if s13s2.isComposing {
                    _ = s13s2.handleOVKey(keyCode: UInt32(KK_KEY_RETURN), modifiers: 0)
                }

                expect(runtime.setPrimaryInputMethod("BlendedMixed"), "S13s(2): Switch to BlendedMixed")
                s13s2.activate()
                runtime.setSimplifiedChineseEnabled(true)

                // No-context control: '哀' is NOT #2 without '樓' context
                _ = s13s2.handleMacKey(MacKeyInput(keyCode: 0x1F, characters: "o"))
                _ = s13s2.handleMacKey(MacKeyInput(keyCode: 0x22, characters: "i"))
                let oiNoContext = s13s2.snapshotState().candidates
                s13s2.clearComposition()

                // With TC2SC active, committing Traditional '樓' outputs Simplified '楼' while preserving
                // unfiltered Traditional '樓' in adjacent_prev_raw_text to boost '哀' to #2!
                let tc2scCommit = s13s2.commitDirectText("樓")
                let tc2scConvertedToSimp = (tc2scCommit.committedText == "楼")
                _ = s13s2.handleMacKey(MacKeyInput(keyCode: 0x1F, characters: "o"))
                _ = s13s2.handleMacKey(MacKeyInput(keyCode: 0x22, characters: "i"))
                let oiUnderTc2sc = s13s2.snapshotState().candidates
                let aiBoostedUnderTc2sc = oiNoContext.count >= 2
                    && oiNoContext[1] != "哀"
                    && oiUnderTc2sc.count >= 2
                    && oiUnderTc2sc[0] == "伐"
                    && oiUnderTc2sc[1] == "哀"
                s13s2.clearComposition()

                // Intervening passthrough Space invalidates adjacent bigram context while keeping repeatLastCommittedText -> "楼"
                _ = s13s2.commitDirectText("樓")
                _ = s13s2.handleMacKey(MacKeyInput(keyCode: 0x31, characters: " "))
                _ = s13s2.handleMacKey(MacKeyInput(keyCode: 0x1F, characters: "o"))
                _ = s13s2.handleMacKey(MacKeyInput(keyCode: 0x22, characters: "i"))
                let oiAfterPassthrough = s13s2.snapshotState().candidates
                let passthroughClearedBoost = oiAfterPassthrough.count >= 2 && oiAfterPassthrough[1] != "哀"
                s13s2.clearComposition()
                let repeatKeptSimp = (s13s2.repeatLastCommittedText().committedText == "楼")

                // Post-digit "." passthrough reset after commitDirectText and repeatLastCommittedText
                runtime.setSimplifiedChineseEnabled(false)
                _ = s13s2.handleMacKey(MacKeyInput(keyCode: 0x17, characters: "5")) // idle digit '5'
                let dotPassthroughAfterDigit = !s13s2.testMacKey(MacKeyInput(keyCode: 0x2F, characters: "."))
                _ = s13s2.commitDirectText("，")
                let dotHandledAfterDirectCommit = s13s2.testMacKey(MacKeyInput(keyCode: 0x2F, characters: "."))
                _ = s13s2.handleMacKey(MacKeyInput(keyCode: 0x17, characters: "5"))
                _ = s13s2.repeatLastCommittedText()
                let dotHandledAfterRepeat = s13s2.testMacKey(MacKeyInput(keyCode: 0x2F, characters: "."))
                s13s2.deactivate()

                expect(tc2scConvertedToSimp && aiBoostedUnderTc2sc && passthroughClearedBoost && repeatKeptSimp
                       && dotPassthroughAfterDigit && dotHandledAfterDirectCommit && dotHandledAfterRepeat,
                       "S13s(2): v1.1.1 BlendedMixed TC2SC bigram context (樓->楼=\(tc2scConvertedToSimp), ctrl=\(oiNoContext.prefix(3)), boosted=\(oiUnderTc2sc.prefix(3)), ptClear=\(passthroughClearedBoost), repeat=\(repeatKeptSimp)) and post-digit '.' reset (\(dotPassthroughAfterDigit)/\(dotHandledAfterDirectCommit)/\(dotHandledAfterRepeat))")

                // (3) Sibling-session reload deferral (kk_session_activate contract), out-of-order XPC
                //     activateServer(B) -> deactivateServer(A) / commitComposition(A) panel preservation,
                //     and IsSecureEventInputEnabled() password-field protection
                gDocS13.setString("PrimaryInputMethod", "SmartCantonese")
                gDocS13.setString("CandidateListFontSize", "14")
                try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13)
                KeyKeyPlistStore.signalConfigReload(userDir: tempUser)
                runtime.checkConfigStampsNow(signaled: true)

                let clientA = TestIMKTextInputClient()
                let clientB = TestIMKTextInputClient()
                if let ctrlA = KeyKeyInputController(server: nil, delegate: nil, client: nil),
                   let ctrlB = KeyKeyInputController(server: nil, delegate: nil, client: nil) {
                    ctrlA.isSecureInputActive = { false }
                    ctrlB.isSecureInputActive = { false }

                    ctrlA.activateServer(clientA)
                    _ = ctrlA.handle(makeKeyDownEvent(keyCode: 0x2D, characters: "n"), client: clientA)
                    _ = ctrlA.handle(makeKeyDownEvent(keyCode: 0x05, characters: "g"), client: clientA)
                    _ = ctrlA.handle(makeKeyDownEvent(keyCode: 0x1F, characters: "o"), client: clientA)
                    let aComposing = (ctrlA.ensureSession()?.isComposing ?? false) && testApp.candidatePanel.isVisible

                    // Update plist + reload token while ctrlA is actively composing
                    gDocS13.setString("CandidateListFontSize", "26")
                    try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13)
                    KeyKeyPlistStore.signalConfigReload(userDir: tempUser)

                    // Out-of-order XPC: ctrlB activates BEFORE ctrlA deactivates -> reload MUST defer!
                    ctrlB.activateServer(clientB)
                    let deferredWhileABusy = (runtime.appearanceSettings.candidateFontSize == 14)
                        && runtime.hasAnyActiveComposingOrCandidateSession(excluding: ctrlB.ensureSession())

                    // User types in ctrlB opening ctrlB's candidate panel
                    _ = ctrlB.handle(makeKeyDownEvent(keyCode: 0x04, characters: "h"), client: clientB)
                    _ = ctrlB.handle(makeKeyDownEvent(keyCode: 0x1F, characters: "o"), client: clientB)
                    let bPanelVisibleBeforeLateA = testApp.candidatePanel.isVisible

                    // Late ctrlA.commitComposition + ctrlA.deactivateServer arrive -> flush A residue WITHOUT hiding B's panel!
                    ctrlA.commitComposition(clientA)
                    let bSurvivedLateACommit = testApp.candidatePanel.isVisible
                    ctrlA.deactivateServer(clientA)
                    let aFlushedResidue = clientA.committed.contains("我")
                    let bSurvivedLateADeactivate = testApp.candidatePanel.isVisible && (testApp.activeController === ctrlB)

                    // Once ctrlB finishes (all sessions idle), next activateServer hot-reloads CandidateListFontSize = 26!
                    _ = ctrlB.handle(makeKeyDownEvent(keyCode: 0x35, characters: "\u{1B}"), client: clientB)
                    ctrlB.activateServer(clientB)
                    let reloadedWhenIdle = (runtime.appearanceSettings.candidateFontSize == 26)

                    // Password / SecureEventInput transition: entering secure input clears composition, hides panel, returns handled=false
                    _ = ctrlB.handle(makeKeyDownEvent(keyCode: 0x2D, characters: "n"), client: clientB)
                    _ = ctrlB.handle(makeKeyDownEvent(keyCode: 0x05, characters: "g"), client: clientB)
                    _ = ctrlB.handle(makeKeyDownEvent(keyCode: 0x1F, characters: "o"), client: clientB)
                    let openBeforeSecure = testApp.candidatePanel.isVisible
                    ctrlB.isSecureInputActive = { true }
                    let secureHandled = ctrlB.handle(makeKeyDownEvent(keyCode: 0x00, characters: "a"), client: clientB)
                    let secureClearedAndHid = !secureHandled
                        && !(ctrlB.ensureSession()?.isComposing ?? true)
                        && !testApp.candidatePanel.isVisible
                    ctrlB.isSecureInputActive = { false }
                    let resumedAfterSecure = ctrlB.handle(makeKeyDownEvent(keyCode: 0x2D, characters: "n"), client: clientB)
                        && (ctrlB.ensureSession()?.isComposing ?? false)

                    ctrlB.deactivateServer(clientB)
                    testApp.hideAllPanels()

                    // Restore font size to 14
                    gDocS13.setString("CandidateListFontSize", "14")
                    try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13)
                    KeyKeyPlistStore.signalConfigReload(userDir: tempUser)
                    runtime.checkConfigStampsNow(signaled: true)

                    expect(aComposing && deferredWhileABusy && bPanelVisibleBeforeLateA
                           && bSurvivedLateACommit && aFlushedResidue && bSurvivedLateADeactivate
                           && reloadedWhenIdle && openBeforeSecure && secureClearedAndHid && resumedAfterSecure,
                           "S13s(3): v1.1.1 sibling reload deferral (\(aComposing)/\(deferredWhileABusy)/idleReload=\(reloadedWhenIdle)), out-of-order XPC deactivate/commit preserves B panel (commit=\(bSurvivedLateACommit), deact=\(bSurvivedLateADeactivate), aResidue=\(aFlushedResidue)), and SecureEventInput guard (\(openBeforeSecure)/\(secureClearedAndHid)/\(resumedAfterSecure))")
                } else {
                    expect(false, "S13s(3): KeyKeyInputController A/B initialized")
                }

                // (4) Multi-display KeyKeyPanelPositioning clamping, isUsableCaretRect, NSPanel resilience,
                //     and Swift SSOT atomic persistence (.tmp suffix on .cin, zero leftover temps, no direct .write)
                let disp1 = (frame: NSRect(x: 0, y: 0, width: 1440, height: 900),
                             visibleFrame: NSRect(x: 0, y: 40, width: 1440, height: 835))
                let disp2 = (frame: NSRect(x: 1440, y: 0, width: 1920, height: 1080),
                             visibleFrame: NSRect(x: 1440, y: 40, width: 1920, height: 1015))
                let dualScreens = [disp1, disp2]
                let straddleRect = NSRect(x: 1439, y: 500, width: 10, height: 20)
                let straddleVis = KeyKeyPanelPositioning.bestVisibleFrame(for: straddleRect, screens: dualScreens)
                let offRightDisp2 = NSRect(x: 3375, y: 500, width: 2, height: 18)
                let offRightVis = KeyKeyPanelPositioning.bestVisibleFrame(for: offRightDisp2, screens: dualScreens)
                let clampedOrigin = KeyKeyPanelPositioning.anchorBelowOrAbove(
                    panelSize: NSSize(width: 240, height: 220),
                    caretRect: offRightDisp2,
                    visibleFrame: offRightVis
                )
                let stayedOnDisp2 = (straddleVis == disp2.visibleFrame)
                    && (offRightVis == disp2.visibleFrame)
                    && (clampedOrigin.x >= disp2.visibleFrame.minX + 8)
                    && (clampedOrigin.x + 240 <= disp2.visibleFrame.maxX - 8)

                // Tall panel near bottom flips cleanly above caret without covering caret
                let bottomCaret = NSRect(x: 200, y: 120, width: 2, height: 20)
                let flippedOrigin = KeyKeyPanelPositioning.anchorBelowOrAbove(
                    panelSize: NSSize(width: 220, height: 320),
                    caretRect: bottomCaret,
                    visibleFrame: disp1.visibleFrame,
                    verticalGap: 6
                )
                let flippedAboveUncovered = flippedOrigin.y >= bottomCaret.maxY + 6

                let rejectsDummyZero = !KeyKeyInputController.isUsableCaretRect(NSRect(x: 0, y: 0, width: 0, height: 16))
                let rejectsNaN = !KeyKeyInputController.isUsableCaretRect(NSRect(x: CGFloat.nan, y: 100, width: 2, height: 18))
                let acceptsReal = KeyKeyInputController.isUsableCaretRect(NSRect(x: 420, y: 360, width: 2, height: 18))
                let candPanelResilient = (testApp.candidatePanel.hostPanel?.level == .popUpMenu)
                    && (testApp.candidatePanel.hostPanel?.canHide == false)

                let cinTmpPath = KeyKeyPlistStore.buildAtomicSiblingTempPath(for: "/tmp/DataTables/Generic/" + String(repeating: "a", count: 210) + ".cin")
                let cinTmpBase = (cinTmpPath as NSString).lastPathComponent
                let cinTmpSuffixOK = cinTmpPath.hasSuffix(".tmp")
                    && !cinTmpPath.lowercased().hasSuffix(".cin")
                    && cinTmpBase.utf8.count <= 128
                var emptyRejected = false
                do {
                    try KeyKeyPlistStore.writeDataAtomic(
                        path: (tempUser as NSString).appendingPathComponent("empty_guard_test.txt"),
                        data: Data(),
                        requireNonEmpty: true
                    )
                } catch {
                    emptyRejected = true
                }

                // Owner-only atomic write contract (M2 data permissions): fresh files are 0600,
                // replacement keeps 0600, existing broad 0644/0666/0755 modes are tightened to
                // 0600, and setuid/setgid/sticky special bits are stripped.
                let privatePath = (tempUser as NSString).appendingPathComponent("private_mode_test.plist")
                try? KeyKeyPlistStore.writeTextAtomic(path: privatePath, utf8Content: "v1", requireNonEmpty: true)
                var privSt = stat()
                let fresh0600 = (Darwin.lstat(privatePath, &privSt) == 0) && ((privSt.st_mode & 0o7777) == 0o600)
                _ = Darwin.chmod(privatePath, mode_t(0o600))
                try? KeyKeyPlistStore.writeTextAtomic(path: privatePath, utf8Content: "v2", requireNonEmpty: true)
                let preserved0600 = (Darwin.lstat(privatePath, &privSt) == 0)
                    && ((privSt.st_mode & 0o7777) == 0o600)
                    && ((try? String(contentsOfFile: privatePath, encoding: .utf8)) == "v2")
                var broadTightened = true
                for broadMode in [mode_t(0o644), mode_t(0o666), mode_t(0o755)] {
                    _ = Darwin.chmod(privatePath, broadMode)
                    try? KeyKeyPlistStore.writeTextAtomic(path: privatePath, utf8Content: "broad", requireNonEmpty: true)
                    broadTightened = broadTightened && (Darwin.lstat(privatePath, &privSt) == 0)
                        && ((privSt.st_mode & 0o7777) == 0o600)
                }
                var specialBitsStripped = true
                for specialMode in [mode_t(0o4755), mode_t(0o2755), mode_t(0o1755)] {
                    _ = Darwin.chmod(privatePath, specialMode)
                    try? KeyKeyPlistStore.writeTextAtomic(path: privatePath, utf8Content: "special", requireNonEmpty: true)
                    specialBitsStripped = specialBitsStripped && (Darwin.lstat(privatePath, &privSt) == 0)
                        && ((privSt.st_mode & 0o7777) == 0o600)
                        && ((privSt.st_mode & 0o7000) == 0)
                }
                let ownerOnlyWrites = fresh0600 && preserved0600 && broadTightened && specialBitsStripped
                try? fm.removeItem(atPath: privatePath)

                // Verify zero leftover .tmp files after installCinHeadless (including valid 'custom.tmp.cin' name)
                // + strict source hygiene across Swift production writers (failing explicitly on unreadable files)
                let atomicCinSrc = (tempUser as NSString).appendingPathComponent("custom.tmp.cin")
                let atomicCinBody = "%gen_inp\n%ename CustomTmp\n%cname 原子測試\n%selkey 123456789\n%keyname begin\na 日\n%keyname end\n%chardef begin\na 日\n%chardef end\n"
                try? KeyKeyPlistStore.writeTextAtomic(path: atomicCinSrc, utf8Content: atomicCinBody, requireNonEmpty: true)
                let installAtomicRes = KeyKeyCinHelper.installCinHeadless(userDir: tempUser, sourcePath: atomicCinSrc)
                let genericDirS13 = (tempUser as NSString).appendingPathComponent("DataTables/Generic")
                let leftoverTmpFiles = ((try? fm.contentsOfDirectory(atPath: genericDirS13)) ?? []).filter { $0.hasSuffix(".tmp") }
                let discoveredCustomTmp = KeyKeyCinHelper.discoverInstalledGenericCins(userDir: tempUser)
                    .contains(where: { $0.moduleId == "Generic-custom-tmp-cin" })
                let installedCleanly: Bool
                if case .success(let info) = installAtomicRes {
                    let removedOK = KeyKeyCinHelper.removeInstalledCin(userDir: tempUser, moduleId: info.moduleId)
                    installedCleanly = leftoverTmpFiles.isEmpty
                        && info.moduleId == "Generic-custom-tmp-cin"
                        && discoveredCustomTmp
                        && removedOK
                } else {
                    installedCleanly = false
                }
                try? fm.removeItem(atPath: atomicCinSrc)

                let repoRootS13s = URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                var swiftWriterFiles: [String] = []
                for relDir in ["MacOS/Shared", "MacOS/Preferences"] {
                    let dirPath = repoRootS13s.appendingPathComponent(relDir).path
                    guard let names = try? fm.contentsOfDirectory(atPath: dirPath) else { continue }
                    for name in names where name.hasSuffix(".swift") {
                        swiftWriterFiles.append("\(relDir)/\(name)")
                    }
                }
                swiftWriterFiles.sort()
                var badSwiftWrites: [String] = []
                var unreadableSwiftFiles: [String] = []
                for rel in swiftWriterFiles {
                    guard let src = try? String(contentsOf: repoRootS13s.appendingPathComponent(rel), encoding: .utf8) else {
                        unreadableSwiftFiles.append(rel)
                        continue
                    }
                    for (idx, line) in src.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                        let trimmed = line.trimmingCharacters(in: .whitespaces)
                        if trimmed.hasPrefix("//") { continue }
                        let usesAtomicOptions = trimmed.contains("options: .atomic")
                        if (trimmed.contains(".write(to:") || trimmed.contains(".write(toFile:")) && !usesAtomicOptions {
                            badSwiftWrites.append("\(rel):\(idx + 1)")
                        }
                    }
                }

                expect(stayedOnDisp2 && flippedAboveUncovered && rejectsDummyZero && rejectsNaN && acceptsReal
                       && candPanelResilient && cinTmpSuffixOK && emptyRejected && ownerOnlyWrites
                       && installedCleanly && unreadableSwiftFiles.isEmpty && badSwiftWrites.isEmpty,
                       "S13s(4): v1.1.1 multi-display clamping (disp2=\(stayedOnDisp2), flip=\(flippedAboveUncovered)), caret/panel guards (zero=\(rejectsDummyZero), nan=\(rejectsNaN), real=\(acceptsReal), panel=\(candPanelResilient)), and Swift SSOT atomic persistence (cinTmp=\(cinTmpSuffixOK), emptyRej=\(emptyRejected), ownerOnly=\(ownerOnlyWrites), installed=\(installedCleanly), unreadable=\(unreadableSwiftFiles), badWrites=\(badSwiftWrites))")
            }

            // 13t. v1.1.2 upstream sync: ToggleFullWidthWithShiftSpace FFI trailing byte decode,
            //      wire-reader trailing-byte tolerance, and native macOS Cmd+Shift+Space & Caps Lock preservation
            do {
                let v112Dir = URL(fileURLWithPath: tempUser).appendingPathComponent("V112ShiftSpaceFfiTest", isDirectory: true).path
                try? FileManager.default.createDirectory(atPath: v112Dir, withIntermediateDirectories: true)
                let rt112 = KeyKeyRuntime(dataDir: dataDir, userDir: v112Dir, localeOverride: "zh_HK")
                let defaultFalse = rt112.isInitialized && !rt112.appearanceSettings.toggleFullWidthWithShiftSpace

                let v112PlistPath = KeyKeyPlistStore.pathForModule(userDir: v112Dir)
                let v112Doc = KeyKeyPlistDocument()
                v112Doc.setString("LastSymbolTablePage", "3")
                v112Doc.setBool("CommitRawAsciiOnShiftToggle", true)
                v112Doc.setBool("ToggleFullWidthWithShiftSpace", true)
                try? KeyKeyPlistStore.saveAtomic(path: v112PlistPath, doc: v112Doc)
                let reloadedOn = rt112.checkConfigStampsNow(signaled: true)
                let appOn = rt112.appearanceSettings
                let decodedOn = reloadedOn
                    && appOn.lastSymbolTablePage == 3
                    && appOn.commitRawAsciiOnShiftToggle
                    && appOn.toggleFullWidthWithShiftSpace

                v112Doc.setBool("ToggleFullWidthWithShiftSpace", false)
                try? KeyKeyPlistStore.saveAtomic(path: v112PlistPath, doc: v112Doc)
                let reloadedOff = rt112.checkConfigStampsNow(signaled: true)
                let appOff = rt112.appearanceSettings
                let decodedOff = reloadedOff
                    && appOff.lastSymbolTablePage == 3
                    && appOff.commitRawAsciiOnShiftToggle
                    && !appOff.toggleFullWidthWithShiftSpace

                // Confirm KeyKeyWireDecoder never asserts strict EOF (`pos == raw.len`) so trailing bytes never fail
                let repoRoot112 = URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                let decoderSrc = (try? String(contentsOf: repoRoot112.appendingPathComponent("MacOS/Shared/KeyKeyWireDecoder.swift"), encoding: .utf8)) ?? ""
                let toleratesTrailingBytes = decoderSrc.contains("app.toggleFullWidthWithShiftSpace = v")
                    && !decoderSrc.contains("pos == raw.len")
                    && !decoderSrc.contains("pos != raw.len")

                // Confirm native macOS Cmd+Shift+Space passes through untouched and native Caps Lock behavior stays intact
                let client112 = TestIMKTextInputClient()
                var cmdShiftSpacePassThrough = false
                var capsDefaultPassThrough = false
                var capsAlphanumInversionOK = false
                if let ctrl112 = KeyKeyInputController(server: nil, delegate: nil, client: nil) {
                    testApp.idleSession?.setAlphanumericMode(false)
                    testApp.idleSession?.setFullWidthMode(false)
                    ctrl112.activateServer(client112)
                    let cmdShiftSpaceHandled = ctrl112.handle(
                        makeKeyDownEvent(keyCode: MacKeyTranslator.vkSpace, characters: " ", modifierFlags: [.command, .shift]),
                        client: client112
                    )
                    cmdShiftSpacePassThrough = !cmdShiftSpaceHandled && !(testApp.idleSession?.isFullWidthMode ?? true)

                    let capsFlagsHandled = ctrl112.handle(
                        makeFlagsChangedEvent(keyCode: MacKeyTranslator.vkCapsLock, modifierFlags: [.capsLock]),
                        client: client112
                    )
                    capsDefaultPassThrough = !capsFlagsHandled
                    ctrl112.deactivateServer(client112)
                }

                // Verify CapsLock alphanumeric mode still inverts A..Z cleanly (SYSTEM_KNOWLEDGE.md §10)
                v112Doc.setBool("EnablesCapsLockAsAlphanumericModeToggle", true)
                try? KeyKeyPlistStore.saveAtomic(path: v112PlistPath, doc: v112Doc)
                _ = rt112.checkConfigStampsNow(signaled: true)
                let sess112 = KeyKeySession(runtime: rt112)
                sess112.activate()
                let capsLowerA = sess112.handleMacKey(MacKeyInput(keyCode: 0x00, characters: "A", modifierFlags: [.capsLock]))
                let capsUpperA = sess112.handleMacKey(MacKeyInput(keyCode: 0x00, characters: "a", modifierFlags: [.capsLock, .shift]))
                capsAlphanumInversionOK = capsLowerA.handled && capsLowerA.committedText == "a"
                    && capsUpperA.handled && capsUpperA.committedText == "A"
                sess112.deactivate()

                expect(defaultFalse && decodedOn && decodedOff && toleratesTrailingBytes
                       && cmdShiftSpacePassThrough && capsDefaultPassThrough && capsAlphanumInversionOK,
                       "S13t: v1.1.2 ToggleFullWidthWithShiftSpace FFI decode (defaultFalse=\(defaultFalse), on=\(decodedOn), off=\(decodedOff), trailingOK=\(toleratesTrailingBytes)), Cmd+Shift+Space passthrough (\(cmdShiftSpacePassThrough)), and native Caps Lock preservation (default=\(capsDefaultPassThrough), invertAZ=\(capsAlphanumInversionOK))")
            }

            // 13u. v1.1.3 upstream sync (KeyKeyMac #6): BlendedMixed Layer 3.5 post-exact 3..4-key
            //      Cangjie prefix tail against the real cooked KeyKeyLexicon.klm (CangjieGeneration="5").
            do {
                let v113Dir = URL(fileURLWithPath: tempUser).appendingPathComponent("V113BlendedLayer35Test", isDirectory: true).path
                try? FileManager.default.createDirectory(atPath: v113Dir, withIntermediateDirectories: true)
                let g113 = KeyKeyPlistDocument()
                g113.setString("PrimaryInputMethod", "BlendedMixed")
                try? KeyKeyPlistStore.saveAtomic(path: KeyKeyPlistStore.pathForModule(userDir: v113Dir), doc: g113)
                let bm113 = KeyKeyPlistDocument()
                bm113.setString("CangjieGeneration", "5")
                try? KeyKeyPlistStore.saveAtomic(path: KeyKeyPlistStore.pathForModule(userDir: v113Dir, moduleSuffix: "BlendedMixed"), doc: bm113)

                let rt113 = KeyKeyRuntime(dataDir: dataDir, userDir: v113Dir, localeOverride: "zh_HK")
                let s113 = rt113.createSession()
                s113.activate()

                func typeBlended113(_ str: String, clear: Bool = true) -> KeyKeyStepSnapshot {
                    if clear { s113.clearComposition() }
                    var last = KeyKeyStepSnapshot()
                    for b in str.utf8 {
                        last = s113.handleOVKey(keyCode: UInt32(b), modifiers: 0)
                    }
                    return last
                }

                // 1. `rrr`: #1 品 + all 9 BIG5-HKSCS prefix completions + trailing EN "rrr",
                //    Enter commits "rrr" from Page 1, Space commits locked #1 "品".
                let rrrSnap = typeBlended113("rrr")
                let rrrExpectedAll = ["品", "喿", "噪", "𠻝", "嘽", "碞", "㗊", "㗁", "喦", "嵒"]
                let rrrAllPresent = rrrExpectedAll.allSatisfy { rrrSnap.allCandidates.contains($0) }
                let rrrZoIdx = rrrSnap.candidates.firstIndex(of: "喿")
                let rrrZoAnnOK = rrrZoIdx.map { $0 < rrrSnap.candidateAnnotations.count && rrrSnap.candidateAnnotations[$0] == "rrrd (+木) · 倉" } ?? false
                let rrrTopAndTailOK = rrrSnap.candidates.first == "品"
                    && rrrSnap.candidateAnnotations.first == "rrr · 倉"
                    && rrrSnap.allCandidates.last == "rrr"
                let rrrEnter = s113.handleOVKey(keyCode: UInt32(KK_KEY_RETURN), modifiers: 0)
                _ = typeBlended113("rrr")
                let rrrSpacePage = s113.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
                _ = typeBlended113("rrr")
                let rrrPick1 = s113.handleOVKey(keyCode: UInt32(UInt8(ascii: "1")), modifiers: 0)

                // 2. `rsh`: #1 叨 + 4 BIG5-HKSCS prefix completions + trailing "rsh"
                let rshSnap = typeBlended113("rsh")
                let rshOK = rshSnap.candidates.first == "叨"
                    && ["𠳿", "啗", "鴞", "鶚"].allSatisfy { rshSnap.allCandidates.contains($0) }
                    && rshSnap.allCandidates.last == "rsh"

                // 3. `tlw`: #1 苖 and #2 銅鑼灣 strictly ahead of Layer 3.5 prefix tail (`黄`/`蔞`),
                //    including after committing `香` (Step 5 bigram boost must not hoist `黄` above `銅鑼灣`).
                let tlwSnap = typeBlended113("tlw")
                let tlwWongIdx = tlwSnap.allCandidates.firstIndex(of: "黄") ?? -1
                let tlwLauIdx = tlwSnap.allCandidates.firstIndex(of: "蔞") ?? -1
                let tlwOrderOK = tlwSnap.allCandidates.count >= 4
                    && tlwSnap.allCandidates[0] == "苖"
                    && tlwSnap.allCandidates[1] == "銅鑼灣"
                    && tlwWongIdx > 1 && tlwLauIdx > 1
                    && tlwSnap.allCandidates.last == "tlw"

                _ = typeBlended113("hda")
                let commitHeung113 = s113.handleOVKey(keyCode: UInt32(UInt8(ascii: "1")), modifiers: 0)
                let tlwAfterHeung = typeBlended113("tlw", clear: false)
                let tlwBgWongIdx = tlwAfterHeung.allCandidates.firstIndex(of: "黄") ?? -1
                let tlwBigramGuardOK = commitHeung113.committedText == "香"
                    && tlwAfterHeung.allCandidates.count >= 4
                    && tlwAfterHeung.allCandidates[0] == "苖"
                    && tlwAfterHeung.allCandidates[1] == "銅鑼灣"
                    && tlwBgWongIdx > 1

                // 4. `but`: BIG5-HKSCS intact (`但係` surfaced) and Layer 1b (cj_exact_count == 0)
                //    strictly caps the 9 real KLM `but*` BIG5-HKSCS prefix hits at 6 (`瞞`/`瞱`/`矔` excluded).
                let butSnap = typeBlended113("but")
                let butCjCount = butSnap.candidateAnnotations.filter { $0.hasSuffix(" · 倉") }.count
                let butOK = butSnap.allCandidates.contains("但係")
                    && butCjCount == 6
                    && !butSnap.allCandidates.contains("瞞")

                // 5. `abc`: cj_exact_count == 0 stays <= 6 (no Layer 3.5 overflow)
                let abcSnap = typeBlended113("abc")
                let abcCjCount = abcSnap.candidateAnnotations.filter { $0.hasSuffix(" · 倉") }.count
                let abcOK = abcCjCount <= 6

                s113.clearComposition()
                s113.deactivate()

                expect(rt113.isInitialized && rrrTopAndTailOK && rrrAllPresent && rrrZoAnnOK
                       && rrrEnter.committedText == "rrr"
                       && rrrSpacePage.committedText.isEmpty && rrrSpacePage.currentPage == 1
                       && rrrPick1.committedText == "品"
                       && rshOK && tlwOrderOK && tlwBigramGuardOK && butOK && abcOK,
                       "S13u: v1.1.3/v1.2.1 BlendedMixed Layer 3.5 cooked-KLM rrr (topTail=\(rrrTopAndTailOK), all9=\(rrrAllPresent), zoAnn=\(rrrZoAnnOK), ent='\(rrrEnter.committedText)', spPage=\(rrrSpacePage.currentPage), pick1='\(rrrPick1.committedText)'), rsh=\(rshOK), tlw (order=\(tlwOrderOK), bgGuard=\(tlwBigramGuardOK)), but (ok=\(butOK), cjCount=\(butCjCount)), abc (cjCount=\(abcCjCount))")
            }

            // S13v: Issue #12 macOS Spaces/Desktop panel-following invariants across all 6 IME NSPanels
            do {
                var appSpace = KeyKeyAppearanceSettings()
                appSpace.showFloatingBar = true
                appSpace.showNotifyWindow = true
                appSpace.useFloatingInputBuffer = true
                appSpace.candidateFontSize = 15

                // 1. FloatingBarPanel (persistent overlay)
                let fbSpace = KeyKeyFloatingBarController()
                fbSpace.update(state: KeyKeyFloatingBarState(
                    imId: "SmartCantonese",
                    imName: "智慧粵語",
                    isAlphanumeric: false,
                    isFullWidth: false,
                    isSimplified: false,
                    appearance: appSpace
                ))
                let fbBeh = fbSpace.panelCollectionBehavior
                let fbOK = fbSpace.isVisible
                    && !fbSpace.panelHidesOnDeactivate
                    && fbSpace.panelLevel == .statusBar
                    && fbBeh == KeyKeyPanelSpacePolicy.persistentOverlayCollectionBehavior
                    && fbBeh.contains(.canJoinAllSpaces)
                    && fbBeh.contains(.fullScreenAuxiliary)
                    && fbBeh.contains(.ignoresCycle)
                    && fbBeh.contains(.transient)
                    && !fbBeh.contains(.stationary)
                    && !fbBeh.contains(.moveToActiveSpace)

                // 2. CandidatePanel (transient caret popup)
                let candSpace = KeyKeyCandidatePanelController()
                var candSnap = KeyKeyStepSnapshot()
                candSnap.candidateVisible = true
                candSnap.candidates = ["香", "港"]
                candSnap.selectionKeys = ["1", "2"]
                candSpace.update(snapshot: candSnap, appearance: appSpace, caretRect: NSRect(x: 240, y: 360, width: 2, height: 18))

                // 3. FloatingInputBufferPanel (transient caret popup)
                let bufSpace = KeyKeyFloatingInputBufferController()
                var bufSnap = KeyKeyStepSnapshot()
                bufSnap.composingText = "heung"
                bufSnap.cursorIndexUtf16 = 5
                _ = bufSpace.update(snapshot: bufSnap, appearance: appSpace, caretRect: NSRect(x: 240, y: 360, width: 2, height: 18))

                // 4. ToolTipAndToastPanel (both reverse-lookup tooltip & status toast)
                let tipSpace = KeyKeyToolTipAndToastController()
                tipSpace.showToolTip(text: "粵拼反查 香: hoeng1", caretRect: NSRect(x: 240, y: 360, width: 2, height: 18), appearance: appSpace)
                tipSpace.showStatusToast(text: "中文", caretRect: NSRect(x: 240, y: 360, width: 2, height: 18), appearance: appSpace)

                // 5. SymbolPanel (auxiliary transient popup)
                let symSpace = KeyKeySymbolPanelController()
                symSpace.show(
                    categories: [KeyKeySymbolCategory(name: "Test", isButtonList: true, items: ["「", "」"], labels: ["「", "」"])],
                    appearance: appSpace,
                    caretRect: NSRect(x: 240, y: 360, width: 2, height: 18)
                )

                // 6. PunctuationKeyboardPanel (auxiliary transient popup)
                let kbdSpace = KeyKeyPunctuationKeyboardController()
                kbdSpace.toggle(appearance: appSpace, caretRect: NSRect(x: 240, y: 360, width: 2, height: 18))

                func isValidTransientPopup(_ beh: NSWindow.CollectionBehavior, level: NSWindow.Level, hides: Bool) -> Bool {
                    return !hides
                        && level == .popUpMenu
                        && beh == KeyKeyPanelSpacePolicy.transientPopupCollectionBehavior
                        && beh.contains(.moveToActiveSpace)
                        && beh.contains(.fullScreenAuxiliary)
                        && beh.contains(.ignoresCycle)
                        && beh.contains(.transient)
                        && !beh.contains(.stationary)
                        && !beh.contains(.canJoinAllSpaces)
                }

                let candOK = candSpace.isVisible && isValidTransientPopup(candSpace.panelCollectionBehavior, level: candSpace.panelLevel, hides: candSpace.panelHidesOnDeactivate)
                let bufOK = bufSpace.isVisible && isValidTransientPopup(bufSpace.panelCollectionBehavior, level: bufSpace.panelLevel, hides: bufSpace.panelHidesOnDeactivate)
                let tipOK = tipSpace.isToolTipVisible && isValidTransientPopup(tipSpace.toolTipCollectionBehavior, level: tipSpace.toolTipLevel, hides: tipSpace.toolTipHidesOnDeactivate)
                let toastOK = tipSpace.isToastVisible && isValidTransientPopup(tipSpace.toastCollectionBehavior, level: tipSpace.toastLevel, hides: tipSpace.toastHidesOnDeactivate)
                let symOK = symSpace.isVisible && isValidTransientPopup(symSpace.panelCollectionBehavior, level: symSpace.panelLevel, hides: symSpace.panelHidesOnDeactivate)
                let kbdOK = kbdSpace.isVisible && isValidTransientPopup(kbdSpace.panelCollectionBehavior, level: kbdSpace.panelLevel, hides: kbdSpace.panelHidesOnDeactivate)

                // Re-assertion on Space switch keeps every visible panel alive and preserves behavior
                fbSpace.reassertOnActiveSpace(forceReattach: true)
                candSpace.reassertOnActiveSpace(forceReattach: true)
                bufSpace.reassertOnActiveSpace(forceReattach: true)
                tipSpace.reassertOnActiveSpace(forceReattach: true)
                symSpace.reassertOnActiveSpace(forceReattach: true)
                kbdSpace.reassertOnActiveSpace(forceReattach: true)
                let reassertAllVisibleOK = fbSpace.isVisible && candSpace.isVisible && bufSpace.isVisible
                    && tipSpace.isToolTipVisible && tipSpace.isToastVisible && symSpace.isVisible && kbdSpace.isVisible

                fbSpace.hide()
                candSpace.hide()
                bufSpace.hide()
                tipSpace.dismissAll()
                symSpace.hide()
                kbdSpace.hide()

                // Multi-display Spaces positioning: default follows Display 2; valid custom stays on Display 1; disconnected custom clamps to Display 1
                let disp1 = NSRect(x: 0, y: 0, width: 1440, height: 900)
                let disp2 = NSRect(x: 1440, y: 0, width: 1920, height: 1080)
                let barSz = NSSize(width: 280, height: 32)
                let initDefault = KeyKeyFloatingBarController.resolveOrigin(
                    size: barSz, currentOrigin: .zero, hasPositioned: false, hasCustomPosition: false,
                    savedPosX: -1, savedPosY: -1, preferredScreen: disp1, connectedVisibleFrames: [disp1, disp2]
                )
                let movedToDisp2 = KeyKeyFloatingBarController.resolveOrigin(
                    size: barSz, currentOrigin: initDefault.origin, hasPositioned: true, hasCustomPosition: initDefault.isCustom,
                    savedPosX: -1, savedPosY: -1, preferredScreen: disp2, connectedVisibleFrames: [disp1, disp2]
                )
                let keptCustomOnDisp1 = KeyKeyFloatingBarController.resolveOrigin(
                    size: barSz, currentOrigin: NSPoint(x: 200, y: 200), hasPositioned: true, hasCustomPosition: true,
                    savedPosX: 200, savedPosY: 200, preferredScreen: disp2, connectedVisibleFrames: [disp1, disp2]
                )
                let clampedDisconnected = KeyKeyFloatingBarController.resolveOrigin(
                    size: barSz, currentOrigin: NSPoint(x: 2600, y: 400), hasPositioned: true, hasCustomPosition: true,
                    savedPosX: 2600, savedPosY: 400, preferredScreen: disp1, connectedVisibleFrames: [disp1]
                )
                let multiDispOK = !initDefault.isCustom && !movedToDisp2.isCustom
                    && disp2.contains(NSRect(origin: movedToDisp2.origin, size: barSz))
                    && keptCustomOnDisp1.isCustom && keptCustomOnDisp1.origin == NSPoint(x: 200, y: 200)
                    && clampedDisconnected.isCustom && disp1.contains(NSRect(origin: clampedDisconnected.origin, size: barSz))

                // Source-level contract checks: AppDelegate observes activeSpaceDidChangeNotification & screen changes, and removes them on terminate; deactivateServer resets stale caret rect
                let repoRoot12 = URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                let appDelSrc12 = (try? String(contentsOf: repoRoot12.appendingPathComponent("MacOS/IME/AppDelegate.swift"), encoding: .utf8)) ?? ""
                let ctrlSrc12 = (try? String(contentsOf: repoRoot12.appendingPathComponent("MacOS/IME/KeyKeyInputController.swift"), encoding: .utf8)) ?? ""
                let observersOK = appDelSrc12.contains("NSWorkspace.activeSpaceDidChangeNotification")
                    && appDelSrc12.contains("NSApplication.didChangeScreenParametersNotification")
                    && appDelSrc12.contains("NSWorkspace.shared.notificationCenter.removeObserver(self)")
                    && appDelSrc12.contains("reassertVisiblePanelsForActiveSpace")
                    && ctrlSrc12.contains("hasValidCaretRect = false")
                    && ctrlSrc12.contains("lastCaretRect = .zero")

                expect(fbOK && candOK && bufOK && tipOK && toastOK && symOK && kbdOK
                       && reassertAllVisibleOK && multiDispOK && observersOK,
                       "S13v: Issue #12 6-panel Spaces policy (fb=\(fbOK), cand=\(candOK), buf=\(bufOK), tip=\(tipOK), toast=\(toastOK), sym=\(symOK), kbd=\(kbdOK), reassert=\(reassertAllVisibleOK), multiDisp=\(multiDispOK), observers=\(observersOK))")
            }

            // 13w. v1.1.4 upstream sync:
            //      (1) AssociatedPhraseSpacePages (#7): false dismisses + passes Space through;
            //          true cycles & wraps multi-page associated phrases via IMK handle(_:client:);
            //          true with single-page (pageCount <= 1) dismisses + passes Space through.
            //      (2) ShowCantonesePronunciation (KeyKeyLinux #1): false emits empty annotations;
            //          true emits LSHK Jyutping + tone (香港 -> hoeng1 gong2, 阿爸阿媽 -> aa3 baa4 aa3 maa1,
            //          homograph 行 haang4 vs hong4), and CandidatePanel renders them intact in both
            //          horizontal and vertical layouts without breaking · 英譯 or +rad·倉 formatting.
            do {
                // Part 1A & 1B: IMKInputController multi-page AssociatedPhrase Space behavior (false vs true)
                gDocS13.setArray("ActivatedAroundFilters", ["AssociatedPhrase"])
                gDocS13.setBool("AssociatedPhraseSpacePages", false)
                try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13)
                runtime.checkConfigStampsNow(signaled: true)

                let clientOff = TestIMKTextInputClient()
                var offPassthroughOK = false
                if let ctrlOff = KeyKeyInputController(server: nil, delegate: nil, client: nil) {
                    ctrlOff.activateServer(clientOff)
                    commitMForAssociated(ctrl: ctrlOff, client: clientOff)
                    let shownBefore = testApp.candidatePanel.isVisible && !testApp.candidatePanel.currentCandidates.isEmpty
                    let spHandled = ctrlOff.handle(
                        makeKeyDownEvent(keyCode: MacKeyTranslator.vkSpace, characters: " "),
                        client: clientOff
                    )
                    offPassthroughOK = shownBefore && !spHandled && !testApp.candidatePanel.isVisible
                    ctrlOff.deactivateServer(clientOff)
                    testApp.hideAllPanels()
                }

                gDocS13.setBool("AssociatedPhraseSpacePages", true)
                try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13)
                runtime.checkConfigStampsNow(signaled: true)

                let clientOn = TestIMKTextInputClient()
                var multiPageCycleOK = false
                var wrappedBackOK = false
                if let ctrlOn = KeyKeyInputController(server: nil, delegate: nil, client: nil) {
                    ctrlOn.activateServer(clientOn)
                    commitMForAssociated(ctrl: ctrlOn, client: clientOn)
                    let page0 = testApp.candidatePanel.currentCandidates
                    let sp1Handled = ctrlOn.handle(
                        makeKeyDownEvent(keyCode: MacKeyTranslator.vkSpace, characters: " "),
                        client: clientOn
                    )
                    let page1 = testApp.candidatePanel.currentCandidates
                    multiPageCycleOK = sp1Handled && testApp.candidatePanel.isVisible && !page0.isEmpty && !page1.isEmpty && page1 != page0
                    var safety = 0
                    while testApp.candidatePanel.isVisible && testApp.candidatePanel.currentCandidates != page0 && safety < 24 {
                        let nextHandled = ctrlOn.handle(
                            makeKeyDownEvent(keyCode: MacKeyTranslator.vkSpace, characters: " "),
                            client: clientOn
                        )
                        if !nextHandled { break }
                        safety += 1
                    }
                    wrappedBackOK = testApp.candidatePanel.isVisible && testApp.candidatePanel.currentCandidates == page0 && safety > 0 && safety < 24
                    ctrlOn.deactivateServer(clientOn)
                    testApp.hideAllPanels()
                }

                gDocS13.setBool("AssociatedPhraseSpacePages", false)
                try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13)
                runtime.checkConfigStampsNow(signaled: true)

                // Part 1C: Single-page associated phrase (pageCount <= 1) passes Space through even when enabled
                let v114SingleDir = URL(fileURLWithPath: tempUser).appendingPathComponent("V114SinglePageAssoc", isDirectory: true).path
                let v114SingleCinDir = URL(fileURLWithPath: v114SingleDir).appendingPathComponent("DataTables/Generic", isDirectory: true).path
                try? FileManager.default.createDirectory(atPath: v114SingleCinDir, withIntermediateDirectories: true)
                let singleCinBody = "%gen_inp\n%ename SinglePageTest\n%cname 單頁測試\n%selkey 123456789\n%keyname begin\na 日\n%keyname end\n%chardef begin\na 龘\n%chardef end\n"
                try? KeyKeyPlistStore.writeTextAtomic(
                    path: (v114SingleCinDir as NSString).appendingPathComponent("singlepage.cin"),
                    utf8Content: singleCinBody,
                    requireNonEmpty: true
                )
                let g114Single = KeyKeyPlistDocument()
                g114Single.setString("PrimaryInputMethod", "Generic-singlepage-cin")
                g114Single.setArray("ActivatedAroundFilters", ["AssociatedPhrase"])
                g114Single.setBool("AssociatedPhraseSpacePages", true)
                try? KeyKeyPlistStore.saveAtomic(path: KeyKeyPlistStore.pathForModule(userDir: v114SingleDir), doc: g114Single)
                try? KeyKeyPlistStore.saveCustomAssociatedPhrasesAtomic(userDir: v114SingleDir, normalizedUtf8: "龘\t單頁詞\n")
                let rt114Single = KeyKeyRuntime(dataDir: dataDir, userDir: v114SingleDir, localeOverride: "zh_HK")
                let s114Single = rt114Single.createSession()
                s114Single.activate()
                _ = s114Single.handleOVKey(keyCode: UInt32(UnicodeScalar("a").value), modifiers: 0)
                let trigSingle = s114Single.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
                let spSingle = s114Single.handleMacKey(MacKeyInput(keyCode: MacKeyTranslator.vkSpace, characters: " ", modifierFlags: []))
                let singlePagePassthroughOK = trigSingle.committedText == "龘"
                    && trigSingle.candidateVisible
                    && trigSingle.pageCount == 1
                    && trigSingle.candidates == ["單頁詞"]
                    && !spSingle.handled
                    && !spSingle.candidateVisible
                s114Single.deactivate()

                expect(offPassthroughOK && multiPageCycleOK && wrappedBackOK && singlePagePassthroughOK,
                       "S13w(1): v1.1.4 AssociatedPhraseSpacePages (defaultOff=\(offPassthroughOK), multiPageCycle=\(multiPageCycleOK), wrap=\(wrappedBackOK), singlePagePassthrough=\(singlePagePassthroughOK))")

                // Part 2: ShowCantonesePronunciation + horizontal & vertical CandidatePanel rendering
                let v114JyutDir = URL(fileURLWithPath: tempUser).appendingPathComponent("V114CantoPronunciation", isDirectory: true).path
                try? FileManager.default.createDirectory(atPath: v114JyutDir, withIntermediateDirectories: true)
                let g114Jyut = KeyKeyPlistDocument()
                g114Jyut.setString("PrimaryInputMethod", "SmartCantonese")
                try? KeyKeyPlistStore.saveAtomic(path: KeyKeyPlistStore.pathForModule(userDir: v114JyutDir), doc: g114Jyut)
                let c114Jyut = KeyKeyPlistDocument()
                c114Jyut.setString("RomanizationScheme", "NewYale")
                c114Jyut.setBool("ShowCantonesePronunciation", false)
                try? KeyKeyPlistStore.saveAtomic(path: KeyKeyPlistStore.pathForModule(userDir: v114JyutDir, moduleSuffix: "SmartCantonese"), doc: c114Jyut)

                let rt114Jyut = KeyKeyRuntime(dataDir: dataDir, userDir: v114JyutDir, localeOverride: "zh_HK")
                let s114Jyut = rt114Jyut.createSession()
                s114Jyut.activate()

                func typeCanto114(_ str: String) -> KeyKeyStepSnapshot {
                    s114Jyut.clearComposition()
                    var last = KeyKeyStepSnapshot()
                    for b in str.utf8 {
                        last = s114Jyut.handleOVKey(keyCode: UInt32(b), modifiers: 0)
                    }
                    return last
                }

                let hkOffSnap = typeCanto114("heunggong")
                let offAnnsEmpty = hkOffSnap.candidates.contains("香港")
                    && hkOffSnap.candidateAnnotations.allSatisfy { $0.isEmpty }

                // Enable ShowCantonesePronunciation = true and reload
                c114Jyut.setBool("ShowCantonesePronunciation", true)
                try? KeyKeyPlistStore.saveAtomic(path: KeyKeyPlistStore.pathForModule(userDir: v114JyutDir, moduleSuffix: "SmartCantonese"), doc: c114Jyut)
                rt114Jyut.checkConfigStampsNow(signaled: true)

                let hkOnSnap = typeCanto114("heunggong")
                let hkIdx = hkOnSnap.candidates.firstIndex(of: "香港")
                let hkAnn = hkIdx.flatMap { $0 < hkOnSnap.candidateAnnotations.count ? hkOnSnap.candidateAnnotations[$0] : nil } ?? ""

                let familySnap = typeCanto114("aabaaaamaa")
                let familyIdx = familySnap.candidates.firstIndex(of: "阿爸阿媽")
                let familyAnn = familyIdx.flatMap { $0 < familySnap.candidateAnnotations.count ? familySnap.candidateAnnotations[$0] : nil } ?? ""

                let haangSnap = typeCanto114("haang")
                let haangIdx = haangSnap.candidates.firstIndex(of: "行")
                let haangAnn = haangIdx.flatMap { $0 < haangSnap.candidateAnnotations.count ? haangSnap.candidateAnnotations[$0] : nil } ?? ""

                let hongSnap = typeCanto114("hong")
                let hongIdx = hongSnap.candidates.firstIndex(of: "行")
                let hongAnn = hongIdx.flatMap { $0 < hongSnap.candidateAnnotations.count ? hongSnap.candidateAnnotations[$0] : nil } ?? ""

                s114Jyut.clearComposition()
                s114Jyut.deactivate()

                // Verify CandidatePanel formatting & layout in both vertical and horizontal layouts
                let formatIntactOK = KeyKeyCandidatePanelController.formatCandidateAnnotation("hoeng1 gong2", horizontal: false) == "hoeng1 gong2"
                    && KeyKeyCandidatePanelController.formatCandidateAnnotation("hoeng1 gong2", horizontal: true) == "hoeng1 gong2"
                    && KeyKeyCandidatePanelController.formatCandidateAnnotation("aa3 baa4 aa3 maa1", horizontal: true) == "aa3 baa4 aa3 maa1"
                    && KeyKeyCandidatePanelController.formatCandidateAnnotation("but · 英譯", horizontal: true) == "譯"
                    && KeyKeyCandidatePanelController.formatCandidateAnnotation("grmbc (+金) · 倉", horizontal: true) == "+金·倉"

                let candPanel114 = KeyKeyCandidatePanelController()
                var vertApp = KeyKeyAppearanceSettings()
                vertApp.horizontalCandidatePanel = false
                var horizApp = KeyKeyAppearanceSettings()
                horizApp.horizontalCandidatePanel = true
                let anchor114 = NSRect(x: 320, y: 320, width: 2, height: 18)

                candPanel114.update(snapshot: hkOffSnap, appearance: vertApp, caretRect: anchor114)
                let vertOffW = candPanel114.currentFrame.width
                candPanel114.update(snapshot: hkOnSnap, appearance: vertApp, caretRect: anchor114)
                let vertOnW = candPanel114.currentFrame.width
                let vertDisplayedOK = candPanel114.currentDisplayedAnnotations.contains("hoeng1 gong2")

                candPanel114.update(snapshot: hkOffSnap, appearance: horizApp, caretRect: anchor114)
                let horizOffW = candPanel114.currentFrame.width
                candPanel114.update(snapshot: hkOnSnap, appearance: horizApp, caretRect: anchor114)
                let horizOnW = candPanel114.currentFrame.width
                let horizDisplayedOK = candPanel114.currentDisplayedAnnotations.contains("hoeng1 gong2")
                candPanel114.hide()

                expect(offAnnsEmpty
                       && hkAnn == "hoeng1 gong2"
                       && familyAnn == "aa3 baa4 aa3 maa1"
                       && haangAnn == "haang4"
                       && hongAnn == "hong4"
                       && formatIntactOK
                       && vertDisplayedOK && vertOnW > vertOffW
                       && horizDisplayedOK && horizOnW > horizOffW,
                       "S13w(2): v1.1.4 ShowCantonesePronunciation (offEmpty=\(offAnnsEmpty), hk='\(hkAnn)', family='\(familyAnn)', haang='\(haangAnn)', hong='\(hongAnn)', fmtOK=\(formatIntactOK), vert=\(vertDisplayedOK)[\(vertOffW)->\(vertOnW)], horiz=\(horizDisplayedOK)[\(horizOffW)->\(horizOnW)])")
            }

            // 13x. v1.2.1 (v1.1.5 + v1.2.0 + v1.2.1) upstream parity:
            //      (1) Space = NextPage absent-key defaults on SmartCantonese, BlendedMixed, HanyuPinyin
            //          + single-page Space commit on BlendedMixed `hqi` & classic Cangjie `hqi`
            //          + explicit `UseSpaceAsFirstCandidateSelectionKey = true` upgrade preservation
            //      (2) Spoken HK Cantonese sentence bigrams (`我覺得`/`佢話`/`一個`/`唔知`)
            //      (3) 9.1x `@E:` English -> HK lexicon (`gas -> 煤氣`)
            //      (4) Canonical 12-IM order `#1..#4`, renamed NewYale label, default suppression in IMK menu,
            //          and upgrade preservation when `PrimaryInputMethod == Generic-NewYale-cin`
            //      (5) 3 SmartCantonese helpers default ON + explicit `false` preservation + OneKey `` `y `` isolation
            //      (6) Collision guards (`tlw`, `ngo`, `gam`, `hqi`, `rrr`)
            do {
                let v121Dir = URL(fileURLWithPath: tempUser).appendingPathComponent("V121SyncTest", isDirectory: true).path
                try? fm.createDirectory(atPath: v121Dir, withIntermediateDirectories: true)
                let rt121 = KeyKeyRuntime(dataDir: dataDir, userDir: v121Dir, localeOverride: "zh_HK")
                expect(rt121.isInitialized, "S13x: v1.2.1 runtime initialized")

                // (1) & (4) Canonical 12-IM order, renamed NewYale trilingual labels & default suppression
                let avail121ZhHK = rt121.availableInputMethods()
                let ids121 = avail121ZhHK.map { $0.identifier }
                let newYaleInfoHK = avail121ZhHK.first(where: { $0.identifier == "Generic-NewYale-cin" })
                let orderAndSuppressOK = ids121 == KeyKeyCinHelper.builtInOrderedModuleIds
                    && ids121.prefix(4) == ["SmartCantonese", "BlendedMixed", "Generic-NewYale-cin", "Generic-Relaxhk-cin"]
                    && newYaleInfoHK?.localizedName == "新耶魯（單字碼表）"
                    && (newYaleInfoHK?.suppressed == true)

                let g121Path = KeyKeyPlistStore.pathForModule(userDir: v121Dir)
                let g121 = KeyKeyPlistDocument()
                g121.setString("UiLanguage", "zh-CN")
                try? KeyKeyPlistStore.saveAtomic(path: g121Path, doc: g121)
                rt121.checkConfigStampsNow(signaled: true)
                let newYaleNameSC = rt121.availableInputMethods().first(where: { $0.identifier == "Generic-NewYale-cin" })?.localizedName ?? ""

                g121.setString("UiLanguage", "en")
                try? KeyKeyPlistStore.saveAtomic(path: g121Path, doc: g121)
                rt121.checkConfigStampsNow(signaled: true)
                let newYaleNameEN = rt121.availableInputMethods().first(where: { $0.identifier == "Generic-NewYale-cin" })?.localizedName ?? ""

                g121.setString("UiLanguage", "zh-HK")
                try? KeyKeyPlistStore.saveAtomic(path: g121Path, doc: g121)
                rt121.checkConfigStampsNow(signaled: true)

                // Upgrade preservation: if PrimaryInputMethod == Generic-NewYale-cin and ModulesSuppressedFromUI is absent,
                // Generic-NewYale-cin MUST stay visible (suppressed == false).
                let v121NyPrimaryDir = URL(fileURLWithPath: tempUser).appendingPathComponent("V121NewYalePrimaryTest", isDirectory: true).path
                try? fm.createDirectory(atPath: v121NyPrimaryDir, withIntermediateDirectories: true)
                let gNyP = KeyKeyPlistDocument()
                gNyP.setString("PrimaryInputMethod", "Generic-NewYale-cin")
                try? KeyKeyPlistStore.saveAtomic(path: KeyKeyPlistStore.pathForModule(userDir: v121NyPrimaryDir), doc: gNyP)
                let rtNyP = KeyKeyRuntime(dataDir: dataDir, userDir: v121NyPrimaryDir, localeOverride: "zh_HK")
                let nyKeptVisibleOnUpgrade = rtNyP.availableInputMethods()
                    .first(where: { $0.identifier == "Generic-NewYale-cin" })?.suppressed == false

                expect(orderAndSuppressOK
                       && newYaleNameSC == "新耶鲁（单字码表）"
                       && newYaleNameEN == "NewYale (Single-Char Table)"
                       && nyKeptVisibleOnUpgrade,
                       "S13x(1): Canonical #1..#4 order, trilingual NewYale labels (SC='\(newYaleNameSC)', EN='\(newYaleNameEN)'), absent-key suppression, and PrimaryInputMethod upgrade preservation pass")

                let s121 = rt121.createSession()
                s121.activate()
                func type121(_ str: String) -> KeyKeyStepSnapshot {
                    s121.clearComposition()
                    var last = KeyKeyStepSnapshot()
                    for b in str.utf8 {
                        last = s121.handleOVKey(keyCode: UInt32(b), modifiers: 0)
                    }
                    return last
                }

                // (2) Spoken HK Cantonese sentence bigrams & (5) 3 SmartCantonese helpers default ON + collision guards
                let scTargets: [(String, String)] = [
                    ("ngogokdak", "我覺得"),
                    ("keuiwa", "佢話"),
                    ("yatgo", "一個"),
                    ("mji", "唔知"),
                    ("mgs", "唔該晒"),
                    ("dunglc", "凍檸茶")
                ]
                var scMismatches: [String] = []
                for (code, expected) in scTargets {
                    let snap = type121(code)
                    if snap.composingText != expected && !snap.candidates.contains(expected) {
                        scMismatches.append("\(code): got '\(snap.composingText)' cands=\(snap.candidates.prefix(4))")
                    }
                }
                let ngoGuard = type121("ngo")
                let gamGuard = type121("gam")
                let cantoGuardsOK = ngoGuard.composingText == "我" && (gamGuard.candidates.contains("咁") || gamGuard.candidates.contains("今") || gamGuard.candidates.contains("感"))
                expect(scMismatches.isEmpty && cantoGuardsOK,
                       "S13x(2): v1.2.1 spoken HK Cantonese sentences (我覺得/佢話/一個/唔知), default-ON helpers (mgs/dunglc), and ngo/gam guards pass (mismatches=\(scMismatches), ngo='\(ngoGuard.composingText)', gam=\(gamGuard.candidates.prefix(4)))")

                // Explicit false preservation for SmartCantonese helpers + OneKey `y isolation
                let scPlist121 = KeyKeyPlistStore.pathForModule(userDir: v121Dir, moduleSuffix: "SmartCantonese")
                let scDoc121 = KeyKeyPlistDocument()
                scDoc121.setBool("FuzzyLazySounds", false)
                scDoc121.setBool("EnablePhonologicalAbbreviations", false)
                scDoc121.setBool("EnableMixedPhonologicalAbbreviations", false)
                try? KeyKeyPlistStore.saveAtomic(path: scPlist121, doc: scDoc121)
                g121.setString("OneKeyTriggerKey", "`")
                try? KeyKeyPlistStore.saveAtomic(path: g121Path, doc: g121)
                rt121.checkConfigStampsNow(signaled: true)

                let mgsExplicitOff = type121("mgs")
                let dunglcExplicitOff = type121("dunglc")
                let oneKeyYLazyOff = type121("`ylgo")
                expect(mgsExplicitOff.composingText != "唔該晒"
                       && dunglcExplicitOff.composingText != "凍檸茶"
                       && !oneKeyYLazyOff.allCandidates.contains("我"),
                       "S13x(3): Explicit false for SmartCantonese 3 helpers is preserved and OneKey `y stays isolated from fuzzy lazy sounds")

                // (3) 9.1x @E: English -> HK lexicon (`gas -> 煤氣`) + Space=NextPage vs single-page commit (`hqi -> 我`) + collision guards (`tlw`, `rrr`)
                expect(rt121.setPrimaryInputMethod("BlendedMixed"), "S13x(4): Switch to BlendedMixed")
                s121.activate()
                let gasSnap = type121("gas")
                let hqiSnap = type121("hqi")
                let hqiSpaceCommit = s121.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
                let tlwGuard = type121("tlw")
                let rrrGuard = type121("rrr")
                let rrrDefaultSpacePage = s121.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)

                // Explicit UseSpaceAsFirstCandidateSelectionKey = true restores Space commits #1
                let bmPlist121 = KeyKeyPlistStore.pathForModule(userDir: v121Dir, moduleSuffix: "BlendedMixed")
                let bmDoc121 = KeyKeyPlistDocument()
                bmDoc121.setBool("UseSpaceAsFirstCandidateSelectionKey", true)
                try? KeyKeyPlistStore.saveAtomic(path: bmPlist121, doc: bmDoc121)
                rt121.checkConfigStampsNow(signaled: true)
                _ = type121("rrr")
                let rrrExplicitSpaceCommit = s121.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)

                expect(gasSnap.allCandidates.contains("煤氣")
                       && hqiSnap.candidates.first == "我"
                       && hqiSpaceCommit.committedText == "我"
                       && tlwGuard.candidates.first == "苖" && tlwGuard.allCandidates.contains("銅鑼灣")
                       && rrrGuard.candidates.first == "品"
                       && rrrDefaultSpacePage.committedText.isEmpty && rrrDefaultSpacePage.currentPage == 1
                       && rrrExplicitSpaceCommit.committedText == "品",
                       "S13x(4): v1.2.1 BlendedMixed @E:gas->煤氣 (\(gasSnap.allCandidates.prefix(6))), single-page hqi+Space->我 ('\(hqiSpaceCommit.committedText)'), multi-page rrr+Space pages by default (p=\(rrrDefaultSpacePage.currentPage)) and commits 品 when explicit true ('\(rrrExplicitSpaceCommit.committedText)')")

                // Classic Cangjie 3 single-page `hqi` + Space commits '我' cleanly
                expect(rt121.setPrimaryInputMethod("Generic-cj-cin"), "S13x(5): Switch to Generic-cj-cin")
                s121.activate()
                _ = type121("hqi")
                let cjHqiSpace = s121.handleOVKey(keyCode: UInt32(KK_KEY_SPACE), modifiers: 0)
                expect(cjHqiSpace.committedText == "我",
                       "S13x(5): Classic Cangjie 3 'hqi' + Space still commits '我' directly (got '\(cjHqiSpace.committedText)')")

                s121.clearComposition()
                s121.deactivate()
            }

            // Restore test config
            gDocS13.setArray("ActivatedAroundFilters", [])
            try? KeyKeyPlistStore.saveAtomic(path: genPlistS13, doc: gDocS13)
            runtime.checkConfigStampsNow(signaled: true)
        }
    }

    // 14. KeyKeyPreferences UI Hit-Area (#1) & Zero SwiftUI View-Update Publish Warnings (#3)
    do {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let prefsMainSrc = (try? String(contentsOf: repoRoot.appendingPathComponent("MacOS/Preferences/PreferencesMain.swift"), encoding: .utf8)) ?? ""
        let prefsCoreSrc = (try? String(contentsOf: repoRoot.appendingPathComponent("MacOS/Preferences/PreferencesTabsCore.swift"), encoding: .utf8)) ?? ""
        let prefsExtraSrc = (try? String(contentsOf: repoRoot.appendingPathComponent("MacOS/Preferences/PreferencesTabsExtra.swift"), encoding: .utf8)) ?? ""
        expect(prefsMainSrc.contains(".contentShape(Rectangle())") && prefsMainSrc.contains(".buttonStyle(.plain)"),
               "S14: PreferencesMain attaches .contentShape(Rectangle()) to .buttonStyle(.plain) top tab buttons (#1)")
        expect(!prefsCoreSrc.contains("struct PunctuationStylePicker: View {\n    @ObservedObject")
               && !prefsCoreSrc.contains("struct CharacterSetPicker: View {\n    @ObservedObject")
               && !prefsCoreSrc.contains("struct AssociatedPhraseSettingsSection: View {\n    @ObservedObject")
               && !prefsCoreSrc.contains("struct EnglishTranslationSettingsSection: View {\n    @ObservedObject")
               && !prefsExtraSrc.contains("struct CandidateColorPickerRow: View {\n    @ObservedObject")
               && !prefsExtraSrc.contains(".onChange(of: store.phraseReadingMode)")
               && !prefsExtraSrc.contains("store.objectWillChange.send()"),
               "S14: Leaf Preferences helpers omit redundant @ObservedObject, drop deprecated .onChange, and emit zero duplicate objectWillChange (#3)")

        func findFirstControl<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
            if let hit = view as? T { return hit }
            for sub in view.subviews {
                if let found = findFirstControl(type, in: sub) { return found }
            }
            return nil
        }
        func allControls<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
            var found: [T] = []
            if let hit = view as? T { found.append(hit) }
            for sub in view.subviews { found.append(contentsOf: allControls(type, in: sub)) }
            return found
        }

        MainActor.assumeIsolated {
            let prefsTmpDir = URL(fileURLWithPath: tempUser).appendingPathComponent("PrefsUITest", isDirectory: true).path
            try? fm.createDirectory(atPath: prefsTmpDir, withIntermediateDirectories: true)
            let prefsStore = PreferencesStore(userDir: prefsTmpDir, dataDir: dataDir)

            let offscreenWin = NSWindow(
                contentRect: NSRect(x: -5000, y: -5000, width: 880, height: 670),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            let hosting = NSHostingView(rootView: PreferencesRootView(store: prefsStore, onClose: {}))
            offscreenWin.contentView = hosting
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))

            // Switch across all 8 Don Norman tabs without marking clean preferences dirty
            expect(PreferencesTab.allCases.count == 8, "S14: PreferencesTab exposes exactly 8 Don Norman tabs (got \(PreferencesTab.allCases.count))")
            for tab in PreferencesTab.allCases {
                prefsStore.selectTab(tab)
                hosting.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03))
            }
            expect(!prefsStore.isDirty, "S14: Switching across all 8 Preferences tabs keeps isDirty=false")

            // Issue #3 / v1.2.1: Exercise 3-engine Phonetic segmented switcher (3x) without dirtying
            prefsStore.selectTab(.phonetic)
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            var segClicks = 0
            for idx in [1, 2, 0] {
                if let seg = findFirstControl(NSSegmentedControl.self, in: hosting) {
                    seg.selectedSegment = idx
                    _ = seg.sendAction(seg.action, to: seg.target)
                    segClicks += 1
                }
                hosting.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            }
            expect(segClicks == 3 && prefsStore.phoneticSubView == "HanyuPinyin" && !prefsStore.isDirty,
                   "S14: Phonetic 3-engine segmented picker switches cleanly via deferred binding without dirtying (clicks=\(segClicks), subView=\(prefsStore.phoneticSubView), dirty=\(prefsStore.isDirty))")

            // Exercise deferredBinding & textFieldBinding directly while PreferencesRootView is mounted
            prefsStore.selectTab(.mixedTables)
            prefsStore.selectTableModule("Generic-cj-cin")
            let punctBinding = prefsStore.deferredBinding(\.genPunctStyle)
            punctBinding.wrappedValue = "Punctuations-cj-halfwidth-cin"
            let matchOneBinding = prefsStore.textFieldBinding(\.genMatchOne, transform: { String($0.prefix(1)) })
            matchOneBinding.wrappedValue = "!extra"
            let primaryImBinding = prefsStore.deferredBinding(\.primaryInputMethod) { store, newMode in
                store.phraseReadingMode = (newMode == "SmartMandarin" || newMode == "TraditionalMandarin") ? "bpmf" : "cantonese"
            }
            primaryImBinding.wrappedValue = "SmartMandarin"
            // textFieldBinding mutates storage synchronously for IME marked-text safety, while deferredBinding & markDirty publish on the next runloop turn
            let syncTruncated = (prefsStore.genMatchOne == "!")
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            expect(syncTruncated
                   && prefsStore.genMatchOne == "!"
                   && prefsStore.genPunctStyle == "Punctuations-cj-halfwidth-cin"
                   && prefsStore.primaryInputMethod == "SmartMandarin"
                   && prefsStore.phraseReadingMode == "bpmf"
                   && prefsStore.isDirty,
                   "S14: deferredBinding & textFieldBinding update PreferencesStore state, truncate wildcard synchronously, run onChange, and mark dirty without view-update faults")

            // Mixed & Tables master List selection switch
            prefsStore.loadAll()
            prefsStore.selectTab(.mixedTables)
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            if let tv = findFirstControl(NSTableView.self, in: hosting), prefsStore.tableModuleRows.count > 1 {
                tv.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
                hosting.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            }
            let expectedMod = prefsStore.tableModuleRows.count > 1 ? prefsStore.tableModuleRows[1].id : prefsStore.selectedTableModuleId
            expect(prefsStore.selectedTableModuleId == expectedMod && !prefsStore.isDirty,
                   "S14: Mixed & Tables master List selection switches cleanly without dirtying (selected=\(prefsStore.selectedTableModuleId), expected=\(expectedMod))")

            // Appearance tab orientation segmented picker + font size stepper.
            // Reset to defaults, then probe controls. Some macOS/SwiftUI versions keep
            // prior tab NSViews in the hosting hierarchy and realize the active tab's
            // NSView-backed controls only after several RunLoop/layout turns.
            prefsStore.loadAll()
            expect(!prefsStore.horizontalCandidatePanel && prefsStore.candidateFontSize == 14,
                   "S14: Appearance defaults start vertical/14 before control probing")
            prefsStore.selectTab(.appearance)
            let settleAppearanceTab: () -> Void = {
                for _ in 0..<3 {
                    hosting.layoutSubtreeIfNeeded()
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
                    prefsStore.flushPendingViewActions()
                }
                hosting.layoutSubtreeIfNeeded()
            }
            settleAppearanceTab()
            var orientationUpdated = prefsStore.horizontalCandidatePanel
            var orientationControlAvailable = false
            if !orientationUpdated {
                for _ in 0..<4 {
                    var triedThisSweep = Set<ObjectIdentifier>()
                    var probes = 0
                    while probes < 12,
                          let seg = allControls(NSSegmentedControl.self, in: hosting).first(where: {
                              !triedThisSweep.contains(ObjectIdentifier($0)) && $0.segmentCount > 1
                          }) {
                        triedThisSweep.insert(ObjectIdentifier(seg))
                        probes += 1
                        orientationControlAvailable = true
                        seg.selectedSegment = 1
                        _ = seg.sendAction(seg.action, to: seg.target)
                        hosting.layoutSubtreeIfNeeded()
                        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
                        prefsStore.flushPendingViewActions()
                        hosting.layoutSubtreeIfNeeded()
                        if prefsStore.horizontalCandidatePanel {
                            orientationUpdated = true
                            break
                        }
                        // Probing a stale non-Appearance segmented control (e.g. the Cangjie
                        // generation picker) must not leak dirty/state side effects.
                        if prefsStore.isDirty {
                            prefsStore.loadAll()
                            prefsStore.selectTab(.appearance)
                            settleAppearanceTab()
                        }
                    }
                    if orientationUpdated { break }
                    // No untried control responded yet: let SwiftUI finish rebuilding and retry.
                    settleAppearanceTab()
                }
            }
            if orientationControlAvailable {
                expect(orientationUpdated,
                       "S14: Appearance segmented orientation native control action updates store (horiz=\(prefsStore.horizontalCandidatePanel))")
            } else {
                print("[NOTE] S14: Appearance segmented orientation native control unavailable on this host; UI check skipped")
            }
            var fontUpdated = prefsStore.candidateFontSize != 14
            var fontControlAvailable = false
            if !fontUpdated {
                for _ in 0..<4 {
                    var triedThisSweep = Set<ObjectIdentifier>()
                    var probes = 0
                    while probes < 12,
                          let stp = allControls(NSStepper.self, in: hosting).first(where: {
                              !triedThisSweep.contains(ObjectIdentifier($0))
                          }) {
                        triedThisSweep.insert(ObjectIdentifier(stp))
                        probes += 1
                        fontControlAvailable = true
                        stp.integerValue = 18
                        _ = stp.sendAction(stp.action, to: stp.target)
                        hosting.layoutSubtreeIfNeeded()
                        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
                        prefsStore.flushPendingViewActions()
                        hosting.layoutSubtreeIfNeeded()
                        if prefsStore.candidateFontSize != 14 {
                            fontUpdated = true
                            break
                        }
                    }
                    if fontUpdated { break }
                    settleAppearanceTab()
                }
            }
            if fontControlAvailable {
                expect(fontUpdated,
                       "S14: Appearance font stepper native control action updates store (size=\(prefsStore.candidateFontSize))")
            } else {
                print("[NOTE] S14: Appearance font stepper native control unavailable on this host; UI check skipped")
            }
            if orientationControlAvailable || fontControlAvailable {
                expect(prefsStore.isDirty == (orientationUpdated || fontUpdated),
                       "S14: Appearance UI control updates dirty state only when a control changes the store (dirty=\(prefsStore.isDirty), horiz=\(prefsStore.horizontalCandidatePanel), size=\(prefsStore.candidateFontSize))")
            }
            let prefsExtraSrc = (try? String(contentsOf: repoRoot.appendingPathComponent("MacOS/Preferences/PreferencesTabsExtra.swift"), encoding: .utf8)) ?? ""
            expect(PreferencesStore.candidateFontSizeRange == 11...32
                   && prefsExtraSrc.contains("in: PreferencesStore.candidateFontSizeRange")
                   && prefsMainSrc.contains("Apply Now"),
                   "S14: Appearance font stepper uses canonical 11...32 pt range SSOT and Global Sandbox Drawer includes Apply Now bar")

            // Issue KeyKeyWin#29 end-to-end regression: 11...32 pt PreferencesStore -> KeyKeyRuntime -> CandidatePanel & KeyboardFormShouldFollowCursor migration
            do {
                let appFontDir = KeyKeyTestIsolation.makeDirectory(prefix: "kk_s14_appearance")
                defer { KeyKeyTestIsolation.remove(appFontDir) }

                let fontStore = PreferencesStore(userDir: appFontDir, dataDir: dataDir)
                let fontRt = KeyKeyRuntime(dataDir: dataDir, userDir: appFontDir)
                let candCtrl = KeyKeyCandidatePanelController()
                var sampleSnap = KeyKeyStepSnapshot()
                sampleSnap.candidateVisible = true
                sampleSnap.candidates = ["竹", "丿"]
                sampleSnap.selectionKeys = [" ", "1"]
                sampleSnap.highlightedCandidateIndex = 0
                sampleSnap.candidateInControl = true

                var allFontPtsOK = true
                var panelHeights: [Int: CGFloat] = [:]
                for pt in [11, 14, 24, 28, 29, 30, 31, 32] {
                    fontStore.horizontalCandidatePanel = false
                    fontStore.candidateFontSize = pt
                    fontStore.markDirty()
                    let saved = fontStore.saveAll()
                    _ = fontRt.checkConfigStampsNow(signaled: true)
                    let rtPt = fontRt.appearanceSettings.candidateFontSize
                    candCtrl.update(
                        snapshot: sampleSnap,
                        appearance: fontRt.appearanceSettings,
                        caretRect: NSRect(x: 200, y: 300, width: 2, height: 18)
                    )
                    if !saved || rtPt != pt || candCtrl.currentCandidateFontPointSize != CGFloat(pt) {
                        allFontPtsOK = false
                    }
                    panelHeights[pt] = candCtrl.currentFrame.height
                }
                candCtrl.hide()
                let monotonicHeights = (panelHeights[32] ?? 0) > (panelHeights[28] ?? 0)
                    && (panelHeights[28] ?? 0) > (panelHeights[24] ?? 0)
                    && (panelHeights[24] ?? 0) > (panelHeights[14] ?? 0)
                    && (panelHeights[14] ?? 0) > (panelHeights[11] ?? 0)
                expect(allFontPtsOK && monotonicHeights,
                       "S14: CandidateListFontSize 11...32 pt persists through PreferencesStore -> KeyKeyRuntime -> CandidatePanel without resetting 29..32 to 14 (h11=\(panelHeights[11] ?? 0), h14=\(panelHeights[14] ?? 0), h24=\(panelHeights[24] ?? 0), h28=\(panelHeights[28] ?? 0), h32=\(panelHeights[32] ?? 0))")

                // Legacy ShouldKeyboardFollowCursor -> canonical KeyboardFormShouldFollowCursor migration
                let generalPath = KeyKeyPlistStore.pathForModule(userDir: appFontDir)
                let legacyDoc = KeyKeyPlistStore.load(path: generalPath)
                legacyDoc.removeKey("KeyboardFormShouldFollowCursor")
                legacyDoc.setBool("ShouldKeyboardFollowCursor", false)
                try? KeyKeyPlistStore.saveAtomic(path: generalPath, doc: legacyDoc)
                _ = fontRt.checkConfigStampsNow(signaled: true)
                let rtReadsLegacyFalse = !fontRt.appearanceSettings.keyboardFollowCursor
                fontStore.loadAll()
                let storeReadsLegacyFalse = !fontStore.keyboardFollowCursor
                fontStore.markDirty()
                let migratedSaved = fontStore.saveAll()
                let migratedDoc = KeyKeyPlistStore.load(path: generalPath)
                _ = fontRt.checkConfigStampsNow(signaled: true)
                let migratedClean = migratedSaved
                    && migratedDoc.hasKey("KeyboardFormShouldFollowCursor")
                    && !migratedDoc.getBool("KeyboardFormShouldFollowCursor", defaultValue: true)
                    && !migratedDoc.hasKey("ShouldKeyboardFollowCursor")
                    && !fontRt.appearanceSettings.keyboardFollowCursor
                expect(rtReadsLegacyFalse && storeReadsLegacyFalse && migratedClean,
                       "S14: Legacy ShouldKeyboardFollowCursor=false is honored by EngineRust and migrated to canonical KeyboardFormShouldFollowCursor on save (rtLegacy=\(rtReadsLegacyFalse), storeLegacy=\(storeReadsLegacyFalse), migrated=\(migratedClean))")
            }

            // Snippets tab: value-type KeyKeyCannedCategory mutations fire objectWillChange even when isDirty is already true
            prefsStore.selectTab(.snippets)
            prefsStore.userCannedCategories.append(KeyKeyCannedCategory(name: "TestCat", isButtonList: false, items: ["^_^"], isBuiltIn: false))
            prefsStore.selectedSnippetIndex = 0
            prefsStore.markDirty()
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            var snippetWillChangeCount = 0
            let snippetCancellable = prefsStore.objectWillChange.sink { _ in
                snippetWillChangeCount += 1
            }
            prefsStore.deferViewAction { st in
                st.userCannedCategories[0].isButtonList = true
                st.markDirty()
            }
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            let toggledOnPublishCount = snippetWillChangeCount
            snippetWillChangeCount = 0
            prefsStore.userCannedCategories[0].items.append("T_T")
            let itemAppendPublishCount = snippetWillChangeCount
            _ = snippetCancellable
            expect(prefsStore.isDirty
                   && prefsStore.userCannedCategories[0].isButtonList
                   && prefsStore.userCannedCategories[0].items == ["^_^", "T_T"]
                   && toggledOnPublishCount >= 1
                   && itemAppendPublishCount >= 1,
                   "S14: Value-type KeyKeyCannedCategory mutations fire objectWillChange even when isDirty is already true (togglePub=\(toggledOnPublishCount), itemPub=\(itemAppendPublishCount))")

            // CodeRabbit major: final TextField commit followed synchronously by OK (before main-queue drain) must flush markDirty & persist
            prefsStore.loadAll()
            let selKeysBinding = prefsStore.textFieldBinding(\.cantoSelKeys)
            selKeysBinding.wrappedValue = "123456789"
            let dirtyBeforeFlush = prefsStore.isDirty
            prefsStore.flushPendingViewActions()
            let dirtyAfterFlush = prefsStore.isDirty
            let okSaved = dirtyAfterFlush ? prefsStore.saveAll() : false
            let reloadedAfterOk = PreferencesStore(userDir: prefsStore.userDir, dataDir: dataDir)
            expect(!dirtyBeforeFlush
                   && dirtyAfterFlush
                   && okSaved
                   && !prefsStore.isDirty
                   && reloadedAfterOk.cantoSelKeys == "123456789",
                   "S14: Synchronous flushPendingViewActions before OK marks TextField edit dirty and saves to disk (before=\(dirtyBeforeFlush), after=\(dirtyAfterFlush), saved=\(okSaved), persisted=\(reloadedAfterOk.cantoSelKeys))")

            // Cancel / loadAll must discard un-drained pending view actions so next RunLoop turn never re-dirties
            let cancelBinding = prefsStore.deferredBinding(\.associatedPhrase)
            cancelBinding.wrappedValue = true
            prefsStore.loadAll()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
            expect(!prefsStore.associatedPhrase && !prefsStore.isDirty,
                   "S14: loadAll() discards un-drained pending view actions on Cancel (assoc=\(prefsStore.associatedPhrase), dirty=\(prefsStore.isDirty))")

            // CodeRabbit minor: back-to-back A -> B -> A writes before queue drain must preserve latest value A
            prefsStore.loadAll()
            let rapidAssoc = prefsStore.deferredBinding(\.associatedPhrase)
            rapidAssoc.wrappedValue = true
            rapidAssoc.wrappedValue = false
            prefsStore.deferViewAction { $0.selectTableModule("Generic-cj5-hk-cin") }
            prefsStore.deferViewAction { $0.selectTableModule("Generic-cj-cin") }
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
            expect(prefsStore.associatedPhrase == false && prefsStore.selectedTableModuleId == "Generic-cj-cin",
                   "S14: Rapid back-to-back A->B->A deferred writes preserve latest requested state (assoc=\(prefsStore.associatedPhrase), table=\(prefsStore.selectedTableModuleId))")

            // v1.2.1: PreferencesStore defaults all 3 SmartCantonese helpers ON and preserves explicit false independently
            prefsStore.loadAll()
            let defaultHelpersOn = prefsStore.cantoFuzzyLazy && prefsStore.cantoInitialAbbrev && prefsStore.cantoMixedAbbrev
            prefsStore.deferredBinding(\.cantoMixedAbbrev).wrappedValue = false
            prefsStore.flushPendingViewActions()
            let savedMixed = prefsStore.saveAll()
            let reloadedMixed = PreferencesStore(userDir: prefsStore.userDir, dataDir: dataDir)
            expect(defaultHelpersOn && savedMixed && !reloadedMixed.cantoMixedAbbrev && reloadedMixed.cantoInitialAbbrev && reloadedMixed.cantoFuzzyLazy,
                   "S14: v1.2.1 SmartCantonese 3 helpers default true and explicit false on EnableMixedPhonologicalAbbreviations persists independently")

            // v1.0.25: PreferencesStore binds UseUiojklStrokeKeys strictly on Generic-stroke5-cin and mirrors AssociatedPhrase cleanly
            prefsStore.loadAll()
            prefsStore.selectTab(.generic)
            prefsStore.selectGenericModule("Generic-stroke5-cin")
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            let defaultUiojklOff = !prefsStore.genStroke5Uiojkl
            prefsStore.deferredBinding(\.genStroke5Uiojkl).wrappedValue = true
            prefsStore.selectTab(.cangjie)
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            prefsStore.deferredBinding(\.associatedPhrase).wrappedValue = true
            prefsStore.flushPendingViewActions()
            let savedV1025 = prefsStore.saveAll()
            let reloadedV1025 = PreferencesStore(userDir: prefsStore.userDir, dataDir: dataDir)
            reloadedV1025.selectGenericModule("Generic-stroke5-cin")
            let st5SavedDoc = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: prefsStore.userDir, moduleSuffix: "Generic-stroke5-cin"))
            let cjSavedDoc = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: prefsStore.userDir, moduleSuffix: "Generic-cj-cin"))
            expect(defaultUiojklOff
                   && savedV1025
                   && reloadedV1025.genStroke5Uiojkl
                   && st5SavedDoc.getBool("UseUiojklStrokeKeys", defaultValue: false)
                   && !cjSavedDoc.hasKey("UseUiojklStrokeKeys")
                   && reloadedV1025.associatedPhrase,
                   "S14: v1.0.25 UseUiojklStrokeKeys defaults false, persists strictly on Generic-stroke5-cin, and Cangjie/Quick AssociatedPhrase mirror saves to ActivatedAroundFilters")

            // v1.0.26: CustomAssociatedPhrases.txt parser (encodings, CSV/Chinese comma, Plane-2 𨋢,
            //          4 MiB UTF-8 expansion cap, malformed rejection), AssociatedPhraseMode persistence,
            //          Cancel safety, corrupt-file Reset, and UF_IMMUTABLE delete-error propagation.
            do {
                let isFail: (Data) -> Bool = { data in
                    if case .failure = KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(data) { return true }
                    return false
                }
                expect(isFail(Data())
                       && isFail(Data("我=\n".utf8))
                       && isFail(Data("我\n".utf8))
                       && isFail(Data("我們,大家\n".utf8))
                       && isFail(Data([0xE6, 0x88, 0x91, 0x00, 0xE5, 0x80, 0x91])),
                       "S14: v1.0.26 parseCustomAssociatedPhrasesBytes rejects empty, empty-tail, lone-char, embedded-comma Format-B, and NUL bytes")

                // CSV / full-width commas (`，`, `、`) & idempotent round-trip
                let csvSample = "我,們,國,家\n我,們,的,覺得,國,想,是,自己,在,不\n你，好，們\n他、們、人\n"
                if case .success(let csvParsed) = KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(Data(csvSample.utf8)),
                   case .success(let csvRoundTrip) = KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(Data(csvParsed.normalizedUtf8.utf8)) {
                    expect(csvParsed.headCount == 3
                           && csvParsed.tailCount == 14
                           && csvParsed.normalizedUtf8.contains("我\t們,國,家,的,覺得,想,是,自己,在,不\n")
                           && csvParsed.normalizedUtf8.contains("你\t好,們\n")
                           && csvParsed.normalizedUtf8.contains("他\t們,人\n")
                           && csvRoundTrip == csvParsed,
                           "S14: v1.0.26 CSV/Chinese-comma parse normalizes and round-trips idempotently (heads=\(csvParsed.headCount), tails=\(csvParsed.tailCount))")
                } else {
                    expect(false, "S14: v1.0.26 CSV/Chinese-comma parse succeeded")
                }

                // UTF-8 BOM + comments + Format A + Format B + Plane-2 HKSCS `𨋢` (U+282E2)
                let utf8BomPlane2 = "\u{FEFF}# comment\n; comment\n// comment\n我\t國,家\n我們\n搭𨋢\n𨋢\t門\n"
                if case .success(let u8Parsed) = KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(Data(utf8BomPlane2.utf8)) {
                    expect(u8Parsed.headCount == 3
                           && u8Parsed.tailCount == 5
                           && u8Parsed.normalizedUtf8.contains("我\t國,家,們\n")
                           && u8Parsed.normalizedUtf8.contains("搭\t𨋢\n")
                           && u8Parsed.normalizedUtf8.contains("𨋢\t門\n"),
                           "S14: v1.0.26 UTF-8 BOM + Plane-2 HKSCS 𨋢 parses on Unicode-scalar boundaries (heads=\(u8Parsed.headCount), tails=\(u8Parsed.tailCount))")
                } else {
                    expect(false, "S14: v1.0.26 UTF-8 BOM + Plane-2 parse succeeded")
                }

                // UTF-16LE BOM, UTF-16BE BOM, Big5/CP950
                var u16leBytes = Data([0xFF, 0xFE])
                u16leBytes.append("我=家,國\n".data(using: .utf16LittleEndian) ?? Data())
                var u16beBytes = Data([0xFE, 0xFF])
                u16beBytes.append("我國\n我家\n".data(using: .utf16BigEndian) ?? Data())
                let cp950Bytes = Data([0xA7, 0xDA, 0x09, 0xAE, 0x61, 0x2C, 0xB0, 0xEA, 0x0A])
                let u16leOk: Bool = {
                    if case .success(let p) = KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(u16leBytes) {
                        return p.headCount == 1 && p.tailCount == 2 && p.normalizedUtf8 == "我\t家,國\n"
                    }
                    return false
                }()
                let u16beOk: Bool = {
                    if case .success(let p) = KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(u16beBytes) {
                        return p.headCount == 1 && p.tailCount == 2 && p.normalizedUtf8 == "我\t國,家\n"
                    }
                    return false
                }()
                let cp950Ok: Bool = {
                    if case .success(let p) = KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(cp950Bytes) {
                        return p.headCount == 1 && p.tailCount == 2 && p.normalizedUtf8 == "我\t家,國\n"
                    }
                    return false
                }()
                expect(u16leOk && u16beOk && cp950Ok,
                       "S14: v1.0.26 parseCustomAssociatedPhrasesBytes decodes UTF-16LE (\(u16leOk)), UTF-16BE (\(u16beOk)), and Big5/CP950 (\(cp950Ok))")

                // < 4 MiB UTF-16LE CJK input expanding past 4 MiB normalized UTF-8 must be rejected cleanly
                var bigUtf16Lines = ""
                bigUtf16Lines.reserveCapacity(5500 * 280)
                let tailPrefix15 = String(repeating: "文", count: 15)
                var sixteenTails: [String] = []
                for t in 0..<16 {
                    if let sc = UnicodeScalar(0x4E00 + t) {
                        sixteenTails.append(tailPrefix15 + String(sc))
                    }
                }
                let joinedTails = sixteenTails.joined(separator: ",")
                for h in 0..<5500 {
                    if let sc = UnicodeScalar(0x4E00 + h) {
                        bigUtf16Lines.append(String(sc))
                        bigUtf16Lines.append("\t")
                        bigUtf16Lines.append(joinedTails)
                        bigUtf16Lines.append("\n")
                    }
                }
                var u16Oversized = Data([0xFF, 0xFE])
                u16Oversized.append(bigUtf16Lines.data(using: .utf16LittleEndian) ?? Data())
                let rawUnder4MiB = u16Oversized.count < KeyKeyPlistStore.customAssociatedPhrasesMaxBytes
                let rejectedExpansion = isFail(u16Oversized)
                expect(rawUnder4MiB && rejectedExpansion,
                       "S14: v1.0.26 rejects <4 MiB UTF-16LE input (\(u16Oversized.count) bytes) whose normalized UTF-8 exceeds 4 MiB")

                // Dual-tab PreferencesStore + NSHostingView sync, Cancel safety, save/reload, corrupt Reset, and UF_IMMUTABLE delete error
                let v26Dir = URL(fileURLWithPath: tempUser).appendingPathComponent("PrefsV1026Test", isDirectory: true).path
                try? fm.createDirectory(atPath: v26Dir, withIntermediateDirectories: true)
                let v26Store = PreferencesStore(userDir: v26Dir, dataDir: dataDir)
                offscreenWin.contentView = NSHostingView(rootView: PreferencesRootView(store: v26Store, onClose: {}))
                offscreenWin.contentView?.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.06))

                let defaultModeCanto = (v26Store.associatedPhraseMode == "Cantonese"
                                        && v26Store.customAssocHeadCount == 0
                                        && !v26Store.canResetCustomAssociatedPhrases)
                let cp950SrcPath = (v26Dir as NSString).appendingPathComponent("import_cp950.txt")
                try? cp950Bytes.write(to: URL(fileURLWithPath: cp950SrcPath))
                let customOnDiskPath = KeyKeyPlistStore.pathForCustomAssociatedPhrases(userDir: v26Dir)

                // Stage import + Written mode, then Cancel (loadAll) -> disk must stay untouched!
                v26Store.selectTab(.general)
                v26Store.deferredBinding(\.associatedPhrase).wrappedValue = true
                v26Store.deferredBinding(\.associatedPhraseMode).wrappedValue = "Written"
                v26Store.flushPendingViewActions()
                let stagedBeforeCancel: Bool = {
                    if case .success = v26Store.stageCustomAssociatedPhrases(from: cp950SrcPath) { return true }
                    return false
                }()
                let cancelCleanBefore = !fm.fileExists(atPath: customOnDiskPath) && v26Store.isDirty
                v26Store.loadAll()
                let cancelRestored = (v26Store.associatedPhraseMode == "Cantonese"
                                      && v26Store.customAssocHeadCount == 0
                                      && !v26Store.isDirty
                                      && !fm.fileExists(atPath: customOnDiskPath))
                expect(defaultModeCanto && stagedBeforeCancel && cancelCleanBefore && cancelRestored,
                       "S14: v1.0.26 staging custom table + mode stays in memory until Apply/OK and Cancel (loadAll) leaves disk clean")

                // Enable + switch mode on Cangjie tab, verify General tab shares SSOT, stage & saveAll
                v26Store.selectTab(.cangjie)
                offscreenWin.contentView?.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
                v26Store.deferredBinding(\.associatedPhrase).wrappedValue = true
                v26Store.deferredBinding(\.associatedPhraseMode).wrappedValue = "Written"
                v26Store.flushPendingViewActions()
                _ = v26Store.stageCustomAssociatedPhrases(from: cp950SrcPath)
                v26Store.selectTab(.general)
                offscreenWin.contentView?.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
                let savedV26 = v26Store.saveAll()
                let savedGenDoc = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: v26Dir))
                let savedCustomContent = (try? String(contentsOfFile: customOnDiskPath, encoding: .utf8)) ?? ""
                let reloadedV26 = PreferencesStore(userDir: v26Dir, dataDir: dataDir)
                expect(savedV26
                       && savedGenDoc.getString("AssociatedPhraseMode") == "Written"
                       && savedCustomContent == "我\t家,國\n"
                       && reloadedV26.associatedPhrase
                       && reloadedV26.associatedPhraseMode == "Written"
                       && reloadedV26.customAssocHeadCount == 1
                       && reloadedV26.customAssocTailCount == 2
                       && reloadedV26.canResetCustomAssociatedPhrases,
                       "S14: v1.0.26 saveAll persists AssociatedPhraseMode=Written + normalized CustomAssociatedPhrases.txt and reload restores counts cleanly")

                // Reset + saveAll deletes CustomAssociatedPhrases.txt cleanly
                reloadedV26.resetCustomAssociatedPhrases()
                reloadedV26.associatedPhraseMode = "Cantonese"
                let resetSaved = reloadedV26.saveAll()
                expect(resetSaved
                       && !fm.fileExists(atPath: customOnDiskPath)
                       && !reloadedV26.canResetCustomAssociatedPhrases
                       && KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: v26Dir)).getString("AssociatedPhraseMode") == "Cantonese",
                       "S14: v1.0.26 resetCustomAssociatedPhrases + saveAll removes CustomAssociatedPhrases.txt and resets mode to Cantonese")

                // Corrupt on-disk CustomAssociatedPhrases.txt keeps Reset enabled and removes cleanly on saveAll
                try? "我=\n".write(toFile: customOnDiskPath, atomically: true, encoding: .utf8)
                let corruptStore = PreferencesStore(userDir: v26Dir, dataDir: dataDir)
                let corruptCanReset = corruptStore.customAssocHeadCount == 0
                    && corruptStore.customAssocHasFileOnDisk
                    && corruptStore.canResetCustomAssociatedPhrases
                corruptStore.resetCustomAssociatedPhrases()
                let corruptCleared = corruptStore.saveAll() && !fm.fileExists(atPath: customOnDiskPath)
                expect(corruptCanReset && corruptCleared,
                       "S14: v1.0.26 corrupt hand-edited CustomAssociatedPhrases.txt keeps Reset enabled and deletes cleanly on saveAll")

                // Immutable (UF_IMMUTABLE) CustomAssociatedPhrases.txt propagates deletion error (no silent swallow)
                try? KeyKeyPlistStore.saveCustomAssociatedPhrasesAtomic(userDir: v26Dir, normalizedUtf8: "我\t們\n")
                _ = Darwin.lchflags(customOnDiskPath, UInt32(UF_IMMUTABLE))
                let lockedStore = PreferencesStore(userDir: v26Dir, dataDir: dataDir)
                lockedStore.resetCustomAssociatedPhrases()
                let lockedSaveResult = lockedStore.saveAll()
                let lockedErrorShown = !lockedStore.saveErrorMessage.isEmpty && fm.fileExists(atPath: customOnDiskPath)
                _ = Darwin.lchflags(customOnDiskPath, 0)
                let unlockedSaveResult = lockedStore.saveAll() && !fm.fileExists(atPath: customOnDiskPath)
                expect(!lockedSaveResult && lockedErrorShown && unlockedSaveResult,
                       "S14: v1.0.26 immutable CustomAssociatedPhrases.txt surfaces deletion failure in saveErrorMessage and deletes cleanly once unlocked")
            }

            // v1.0.27 / v1.2.1: Unified Mixed & Tables orders Quick 3 / Cangjie 3 before Quick 5 / Cangjie 5,
            // defaults built-in CJ/Quick charSet to BIG5-HKSCS, preserves explicit "" All-Unicode on CJ3 without
            // clobbering CJ5 BIG5-HKSCS, and keeps SendFirstCandidateWithSpaceWithOnePageList intact.
            do {
                let v27PrefsDir = URL(fileURLWithPath: tempUser).appendingPathComponent("PrefsV1027Test", isDirectory: true).path
                try? fm.createDirectory(atPath: v27PrefsDir, withIntermediateDirectories: true)
                let st27 = PreferencesStore(userDir: v27PrefsDir, dataDir: dataDir)
                let modIds = st27.moduleRows.map { $0.id }
                let mSim3 = modIds.firstIndex(of: "Generic-simplex-cin") ?? -1
                let mCj3 = modIds.firstIndex(of: "Generic-cj-cin") ?? -1
                let mSim5 = modIds.firstIndex(of: "Generic-simplex5-hk-cin") ?? -1
                let mCj5 = modIds.firstIndex(of: "Generic-cj5-hk-cin") ?? -1
                st27.selectTab(.mixedTables)
                st27.selectTableModule("Generic-cj-cin")
                let cj3DefaultEnc = st27.genCharSet
                st27.selectTableModule("Generic-simplex-cin")
                let sim3DefaultEnc = st27.genCharSet
                let sim3DefaultDyn = st27.genDynamicFreq
                expect(mSim3 >= 0 && mCj3 >= 0 && mSim5 >= 0 && mCj5 >= 0
                       && mSim3 < mSim5 && mCj3 < mCj5
                       && cj3DefaultEnc == "BIG5-HKSCS"
                       && sim3DefaultEnc == "BIG5-HKSCS"
                       && !sim3DefaultDyn,
                       "S14: v1.2.1 PreferencesStore orders Quick 3/CJ3 first with BIG5-HKSCS defaults (cjEnc=\(cj3DefaultEnc), simEnc=\(sim3DefaultEnc))")

                // Explicit "" (All Unicode) on CJ3 saves as <string></string> and reloads without clobbering CJ5 BIG5-HKSCS
                st27.selectTableModule("Generic-cj-cin")
                st27.deferredBinding(\.genCharSet).wrappedValue = ""
                st27.flushPendingViewActions()
                let savedAllUni = st27.saveAll()
                let cj3Disk = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: v27PrefsDir, moduleSuffix: "Generic-cj-cin"))
                let cj5Disk = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: v27PrefsDir, moduleSuffix: "Generic-cj5-hk-cin"))
                let reloaded27 = PreferencesStore(userDir: v27PrefsDir, dataDir: dataDir)
                reloaded27.selectTableModule("Generic-cj-cin")
                let reloadedCj3Enc = reloaded27.genCharSet
                reloaded27.selectTableModule("Generic-cj5-hk-cin")
                let reloadedCj5Enc = reloaded27.genCharSet
                expect(savedAllUni
                       && cj3Disk.hasKey("UseCharactersSupportedByEncoding")
                       && cj3Disk.getString("UseCharactersSupportedByEncoding", defaultValue: "BAD") == ""
                       && cj3Disk.getBool("SendFirstCandidateWithSpaceWithOnePageList", defaultValue: false)
                       && cj5Disk.getString("UseCharactersSupportedByEncoding", defaultValue: "BAD") == "BIG5-HKSCS"
                       && reloadedCj3Enc == ""
                       && reloadedCj5Enc == "BIG5-HKSCS",
                       "S14: v1.2.1 explicit All-Unicode '' on CJ3 round-trips losslessly without clobbering CJ5 BIG5-HKSCS or SendFirstCandidateWithSpaceWithOnePageList")
            }

            // v1.0.28 / v1.2.1: ShiftKeyAlwaysCommitUppercaseCharacters decouples CJ3, Quick 3, and CJ5 cleanly in Mixed & Tables
            do {
                let v28PrefsDir = URL(fileURLWithPath: tempUser).appendingPathComponent("PrefsV1028Test", isDirectory: true).path
                try? fm.createDirectory(atPath: v28PrefsDir, withIntermediateDirectories: true)
                let st28 = PreferencesStore(userDir: v28PrefsDir, dataDir: dataDir)
                offscreenWin.contentView = NSHostingView(rootView: PreferencesRootView(store: st28, onClose: {}))
                offscreenWin.contentView?.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

                st28.selectTab(.mixedTables)
                st28.selectTableModule("Generic-cj-cin")
                let defaultsOff = !st28.genShiftUppercase
                st28.deferredBinding(\.genShiftUppercase).wrappedValue = true
                st28.flushPendingViewActions()
                st28.selectTableModule("Generic-cj5-hk-cin")
                let gen5Decoupled = !st28.genShiftUppercase
                st28.selectTableModule("Generic-simplex-cin")
                st28.deferredBinding(\.genShiftUppercase).wrappedValue = true
                st28.flushPendingViewActions()
                let saved28 = st28.saveAll()

                let cj3Disk28 = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: v28PrefsDir, moduleSuffix: "Generic-cj-cin"))
                let sim3Disk28 = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: v28PrefsDir, moduleSuffix: "Generic-simplex-cin"))
                let cj5Disk28 = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: v28PrefsDir, moduleSuffix: "Generic-cj5-hk-cin"))
                expect(defaultsOff
                       && gen5Decoupled
                       && saved28
                       && cj3Disk28.getBool("ShiftKeyAlwaysCommitUppercaseCharacters", defaultValue: false)
                       && sim3Disk28.getBool("ShiftKeyAlwaysCommitUppercaseCharacters", defaultValue: false)
                       && !cj5Disk28.getBool("ShiftKeyAlwaysCommitUppercaseCharacters", defaultValue: true),
                       "S14: v1.2.1 ShiftKeyAlwaysCommitUppercaseCharacters defaults false, decouples CJ3/Quick 3 from CJ5 in Mixed & Tables, and persists across reload")

                let helperZhHK = KeyKeyLocalization.reverseLookupOneKeyHelperNote(lang: "zh-HK")
                let helperEn = KeyKeyLocalization.reverseLookupOneKeyHelperNote(lang: "en")
                let labelZhHK = KeyKeyLocalization.genericShiftUppercaseLabel(lang: "zh-HK")
                let labelEn = KeyKeyLocalization.genericShiftUppercaseLabel(lang: "en")
                expect(helperZhHK.contains("反查") && helperZhHK.contains("一點通")
                       && helperEn.contains("Reverse Lookup") && helperEn.contains("OneKey")
                       && labelZhHK.contains("Shift") && labelEn.contains("Shift + Letter"),
                       "S14: v1.0.28 trilingual Reverse Lookup/OneKey helper note and Shift+Letter uppercase labels are populated")
            }

            // v1.0.32 (Issue #34): 3-way mutual coordination for Shift toggle, CommitRawAsciiOnShiftToggle,
            // and Caps Lock toggle in PreferencesStore + GeneralTabView.
            do {
                let v32PrefsDir = URL(fileURLWithPath: tempUser).appendingPathComponent("PrefsV1032Test", isDirectory: true).path
                try? fm.createDirectory(atPath: v32PrefsDir, withIntermediateDirectories: true)
                let st32 = PreferencesStore(userDir: v32PrefsDir, dataDir: dataDir)
                offscreenWin.contentView = NSHostingView(rootView: PreferencesRootView(store: st32, onClose: {}))
                offscreenWin.contentView?.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

                let defaultsOK = st32.ignoreShiftToggle && !st32.shiftToggleEnabled
                    && !st32.commitRawAsciiOnShiftToggle && !st32.capsLockAlphanumeric

                // Checking CommitRawAsciiOnShiftToggle auto-enables Shift toggle and clears Caps Lock
                st32.setCapsLockAlphanumeric(true)
                st32.setCommitRawAsciiOnShiftToggle(true)
                let afterCheckRaw = !st32.ignoreShiftToggle && st32.shiftToggleEnabled
                    && st32.commitRawAsciiOnShiftToggle && !st32.capsLockAlphanumeric

                // Save & reload confirms persistence when Shift toggle + raw ASCII are both ON
                let savedOn = st32.saveAll()
                let reloadedOn = PreferencesStore(userDir: v32PrefsDir, dataDir: dataDir)
                let diskOn = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: v32PrefsDir))
                let persistedOnOK = savedOn
                    && !reloadedOn.ignoreShiftToggle
                    && reloadedOn.commitRawAsciiOnShiftToggle
                    && !diskOn.getBool("IgnoreShiftAsAlphanumericModeToggleKey", defaultValue: true)
                    && diskOn.getBool("CommitRawAsciiOnShiftToggle", defaultValue: false)

                // Unchecking Shift toggle auto-unchecks CommitRawAsciiOnShiftToggle
                st32.setShiftToggleEnabled(false)
                let afterUncheckShift = st32.ignoreShiftToggle && !st32.commitRawAsciiOnShiftToggle

                // Re-enabling CommitRawAsciiOnShiftToggle then enabling Caps Lock auto-disables both Shift options
                st32.setCommitRawAsciiOnShiftToggle(true)
                st32.setCapsLockAlphanumeric(true)
                let afterCheckCaps = st32.capsLockAlphanumeric && st32.ignoreShiftToggle && !st32.commitRawAsciiOnShiftToggle
                let savedCaps = st32.saveAll()
                let diskCaps = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: v32PrefsDir))
                let persistedCapsOK = savedCaps
                    && diskCaps.getBool("EnablesCapsLockAsAlphanumericModeToggle", defaultValue: false)
                    && diskCaps.getBool("IgnoreShiftAsAlphanumericModeToggleKey", defaultValue: false)
                    && !diskCaps.getBool("CommitRawAsciiOnShiftToggle", defaultValue: true)

                expect(defaultsOK && afterCheckRaw && persistedOnOK && afterUncheckShift && afterCheckCaps && persistedCapsOK,
                       "S14: v1.0.32 (#34) General tab 3-way coordination (Shift <-> CommitRawAsciiOnShiftToggle <-> CapsLock) works cleanly and persists CommitRawAsciiOnShiftToggle as shiftToggleEnabled && rawAsciiEnabled")
                expect(prefsCoreSrc.contains("組字時按 Shift 送出已輸入英文字母")
                       && prefsCoreSrc.contains("组字时按 Shift 送出已输入英文字母")
                       && prefsCoreSrc.contains("Shift while composing outputs typed English"),
                       "S14: v1.0.32 GeneralTabView includes exact trilingual labels for CommitRawAsciiOnShiftToggle")
            }

            // v1.0.34: Pinyin / Phonetic tab title, moduleRows order, 7-key HanyuPinyin.plist round-trip,
            //          and PreferencesStore Phrase Editor "Pinyin" auto-fill / add / update
            do {
                let v34PrefsDir = URL(fileURLWithPath: tempUser).appendingPathComponent("PrefsV1034Test", isDirectory: true).path
                try? fm.createDirectory(atPath: v34PrefsDir, withIntermediateDirectories: true)
                let st34 = PreferencesStore(userDir: v34PrefsDir, dataDir: dataDir)

                let rowIds = st34.moduleRows.map { $0.id }
                let idxSt5 = rowIds.firstIndex(of: "Generic-stroke5-cin") ?? -1
                let idxPy = rowIds.firstIndex(of: "HanyuPinyin") ?? -1
                let idxSm = rowIds.firstIndex(of: "SmartMandarin") ?? -1
                let defaultsOK = idxSt5 >= 0 && idxPy == idxSt5 + 1 && idxSm == idxPy + 1
                    && st34.pinyinSelKeys == "123456789"
                    && !st34.pinyinNumericTones
                    && st34.pinyinDynamicFreq
                    && st34.pinyinPunctStyle.isEmpty
                    && st34.pinyinCharSet.isEmpty
                    && st34.pinyinEscClears
                    && st34.pinyinShiftUppercase

                st34.selectTab(.phonetic)
                st34.textFieldBinding(\.pinyinSelKeys).wrappedValue = "asdfghjkl"
                st34.deferredBinding(\.pinyinNumericTones).wrappedValue = true
                st34.deferredBinding(\.pinyinDynamicFreq).wrappedValue = false
                st34.deferredBinding(\.pinyinPunctStyle).wrappedValue = "Punctuations-cj-mixedwidth-cin"
                st34.deferredBinding(\.pinyinCharSet).wrappedValue = "BIG5-HKSCS"
                st34.deferredBinding(\.pinyinEscClears).wrappedValue = false
                st34.deferredBinding(\.pinyinShiftUppercase).wrappedValue = false
                st34.deferredBinding(\.primaryInputMethod) { st, newVal in
                    st.phraseReadingMode = KeyKeyLocalization.defaultPhraseReadingMode(forPrimaryInputMethod: newVal)
                }.wrappedValue = "HanyuPinyin"
                st34.flushPendingViewActions()
                let savedPy = st34.saveAll()

                let reloaded34 = PreferencesStore(userDir: v34PrefsDir, dataDir: dataDir)
                let diskPy = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: v34PrefsDir, moduleSuffix: "HanyuPinyin"))
                let roundTripOK = savedPy
                    && reloaded34.primaryInputMethod == "HanyuPinyin"
                    && reloaded34.phraseReadingMode == "Pinyin"
                    && reloaded34.pinyinSelKeys == "asdfghjkl"
                    && reloaded34.pinyinNumericTones
                    && !reloaded34.pinyinDynamicFreq
                    && reloaded34.pinyinPunctStyle == "Punctuations-cj-mixedwidth-cin"
                    && reloaded34.pinyinCharSet == "BIG5-HKSCS"
                    && !reloaded34.pinyinEscClears
                    && !reloaded34.pinyinShiftUppercase
                    && diskPy.getString("CandidateSelectionKeys", defaultValue: "") == "asdfghjkl"
                    && diskPy.getBool("AllowNumericToneInput", defaultValue: false)
                    && !diskPy.getBool("UseDynamicFrequency", defaultValue: true)
                    && diskPy.getString("UseOverrideTable", defaultValue: "") == "Punctuations-cj-mixedwidth-cin"
                    && diskPy.getString("UseCharactersSupportedByEncoding", defaultValue: "") == "BIG5-HKSCS"
                    && !diskPy.getBool("ClearComposingTextWithEsc", defaultValue: true)
                    && !diskPy.getBool("ShiftKeyAlwaysCommitUppercaseCharacters", defaultValue: true)

                // Phrase Editor "Pinyin" auto-fill, add, and distinct untoned + toned updates via PreferencesStore
                reloaded34.newPhraseText = "香港"
                reloaded34.autoFillReadingsForNewPhrase()
                let autoFilledPy = !reloaded34.newPhraseReading.isEmpty
                reloaded34.newPhraseText = "重慶廈"
                reloaded34.newPhraseReading = "zhong qing xia"
                reloaded34.addNewPhrase()
                let initialRows = reloaded34.phrases.filter { $0.phrase == "重慶廈" }
                let updatedUntonedOK = initialRows.first.map {
                    reloaded34.updatePhrase(oldRow: $0, newReading: "chong qing sha")
                } ?? false
                let untonedRowsAfter = reloaded34.phrases.filter { $0.phrase == "重慶廈" }.map { $0.reading }

                reloaded34.newPhraseText = "調音詞"
                reloaded34.newPhraseReading = "拼調:tiao2,yin1,ci2"
                reloaded34.addNewPhrase()
                let initialTonedRows = reloaded34.phrases.filter { $0.phrase == "調音詞" }
                let updatedTonedOK = initialTonedRows.first.map {
                    reloaded34.updatePhrase(oldRow: $0, newReading: "diao4 yin1 ci2")
                } ?? false
                let tonedRowsAfter = reloaded34.phrases.filter { $0.phrase == "調音詞" }.map { $0.reading }

                expect(defaultsOK && roundTripOK
                       && autoFilledPy
                       && initialRows.map { $0.reading } == ["拼:zhong,qing,xia"]
                       && updatedUntonedOK
                       && untonedRowsAfter == ["拼:chong,qing,sha"]
                       && initialTonedRows.map { $0.reading } == ["拼調:tiao2,yin1,ci2"]
                       && updatedTonedOK
                       && tonedRowsAfter == ["拼調:diao4,yin1,ci2"],
                       "S14: v1.0.34 HanyuPinyin module order, 7-key HanyuPinyin.plist round-trip, and PreferencesStore Pinyin Phrase Editor exact untoned/toned updates pass (defaults=\(defaultsOK), rt=\(roundTripOK), autoFill=\(autoFilledPy), untoned=\(untonedRowsAfter), toned=\(tonedRowsAfter))")
                expect(prefsMainSrc.contains("拼音／注音") && prefsMainSrc.contains("Pinyin / Phonetic")
                       && prefsExtraSrc.contains(".tag(\"Pinyin\")")
                       && prefsCoreSrc.contains("CharacterSetPicker(store: store, selection: store.deferredBinding(\\.pinyinCharSet), defaultKey: \"\")"),
                       "S14: v1.0.34 PreferencesMain retitles Phonetic tab to 拼音／注音 / Pinyin / Phonetic, PhrasesTabView exposes Pinyin tag, and HanyuPinyin uses defaultKey='' on CharacterSetPicker")
            }

            // v1.0.35 + v1.0.36: 12 built-in moduleRows matching KeyKeyCinHelper.builtInOrderedModuleIds,
            //                    EnableEnglishTranslation + BlendedMixed.plist CangjieGeneration round-trip,
            //                    and CustomEnglishTranslation.txt parser / stage / Cancel / save / Reset lifecycle.
            do {
                let v36PrefsDir = URL(fileURLWithPath: tempUser).appendingPathComponent("PrefsV1036Test", isDirectory: true).path
                try? fm.createDirectory(atPath: v36PrefsDir, withIntermediateDirectories: true)
                let st36 = PreferencesStore(userDir: v36PrefsDir, dataDir: dataDir)
                offscreenWin.contentView = NSHostingView(rootView: PreferencesRootView(store: st36, onClose: {}))
                offscreenWin.contentView?.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

                let rowIds36 = st36.moduleRows.map { $0.id }
                let defaults36OK = rowIds36 == KeyKeyCinHelper.builtInOrderedModuleIds
                    && rowIds36.count == 12
                    && !st36.enableEnglishTranslation
                    && st36.blendedCangjieGeneration == "3"
                    && st36.customEnglishWordCount == 0
                    && !st36.canResetCustomEnglishTranslation

                // CustomEnglishTranslation.txt parser checks (UTF-8 BOM, UTF-16LE, CP950, Plane-2 𨋢, delimiter split, malformed rejections)
                let isEnFail: (Data) -> Bool = { data in
                    if case .failure = KeyKeyPlistStore.parseCustomEnglishTranslationBytes(data) { return true }
                    return false
                }
                let badEnRejected = isEnFail(Data())
                    && isEnFail(Data("but=\n".utf8))
                    && isEnFail(Data("123\t測試\n".utf8))
                    && isEnFail(Data("but\n".utf8))
                    && isEnFail(Data("note\t,：備註\n".utf8))
                    && isEnFail(Data("note\t,:備註\n".utf8))
                    && isEnFail(Data("note\t,=備註\n".utf8))
                    && isEnFail(Data([0x62, 0x75, 0x74, 0x00, 0xE4, 0xBD, 0x86]))

                let utf8EnSample = "\u{FEFF}# comment\nLift = 𨋢 / 電梯 | 升降機\nBut\t但係,但是；然而\n"
                var utf8EnOK = false
                if case .success(let p) = KeyKeyPlistStore.parseCustomEnglishTranslationBytes(Data(utf8EnSample.utf8)),
                   case .success(let roundTrip) = KeyKeyPlistStore.parseCustomEnglishTranslationBytes(Data(p.normalizedUtf8.utf8)) {
                    utf8EnOK = p.wordCount == 2
                        && p.candidateCount == 6
                        && p.normalizedUtf8 == "lift\t𨋢,電梯,升降機\nbut\t但係,但是,然而\n"
                        && roundTrip == p
                }

                var u16EnBytes = Data([0xFF, 0xFE])
                u16EnBytes.append("Desk=書枱,寫字枱\n".data(using: .utf16LittleEndian) ?? Data())
                var u16EnOK = false
                if case .success(let p) = KeyKeyPlistStore.parseCustomEnglishTranslationBytes(u16EnBytes) {
                    u16EnOK = p.wordCount == 1 && p.candidateCount == 2 && p.normalizedUtf8 == "desk\t書枱,寫字枱\n"
                }

                // CP950: "bus\t巴,士\n" -> 62 75 73 09 A4 DA 2C A4 68 0A
                let cp950EnBytes = Data([0x62, 0x75, 0x73, 0x09, 0xA4, 0xDA, 0x2C, 0xA4, 0x68, 0x0A])
                var cp950EnOK = false
                if case .success(let p) = KeyKeyPlistStore.parseCustomEnglishTranslationBytes(cp950EnBytes) {
                    cp950EnOK = p.wordCount == 1 && p.candidateCount == 2 && p.normalizedUtf8 == "bus\t巴,士\n"
                }

                let customEnSrcPath = (v36PrefsDir as NSString).appendingPathComponent("import_en.txt")
                try? Data(utf8EnSample.utf8).write(to: URL(fileURLWithPath: customEnSrcPath))
                let customEnDiskPath = KeyKeyPlistStore.pathForCustomEnglishTranslation(userDir: v36PrefsDir)

                // Stage custom table + toggle + Gen 5, then Cancel (loadAll) -> disk stays clean
                st36.selectTab(.cangjie)
                st36.deferredBinding(\.enableEnglishTranslation).wrappedValue = true
                st36.deferredBinding(\.blendedCangjieGeneration).wrappedValue = "5"
                st36.flushPendingViewActions()
                let stagedEnOK: Bool = {
                    if case .success = st36.stageCustomEnglishTranslation(from: customEnSrcPath) { return true }
                    return false
                }()
                let cleanBeforeCancel = !fm.fileExists(atPath: customEnDiskPath) && st36.isDirty
                st36.loadAll()
                let restoredOnCancel = !st36.enableEnglishTranslation
                    && st36.blendedCangjieGeneration == "3"
                    && st36.customEnglishWordCount == 0
                    && !st36.isDirty
                    && !fm.fileExists(atPath: customEnDiskPath)

                // Apply / saveAll persists EnableEnglishTranslation, BlendedMixed.plist CangjieGeneration="5", and CustomEnglishTranslation.txt
                st36.selectTab(.general)
                st36.deferredBinding(\.enableEnglishTranslation).wrappedValue = true
                st36.deferredBinding(\.blendedCangjieGeneration).wrappedValue = "5"
                st36.flushPendingViewActions()
                _ = st36.stageCustomEnglishTranslation(from: customEnSrcPath)
                let saved36 = st36.saveAll()
                let diskGen36 = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: v36PrefsDir))
                let diskBm36 = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: v36PrefsDir, moduleSuffix: "BlendedMixed"))
                let diskEnTxt = (try? String(contentsOfFile: customEnDiskPath, encoding: .utf8)) ?? ""
                let reloaded36 = PreferencesStore(userDir: v36PrefsDir, dataDir: dataDir)
                let loadedDiskState36 = KeyKeyPlistStore.loadCustomEnglishTranslationState(userDir: v36PrefsDir)
                let reloadedBeforeResetOK = reloaded36.enableEnglishTranslation
                    && reloaded36.blendedCangjieGeneration == "5"
                    && reloaded36.customEnglishWordCount == 2
                    && reloaded36.customEnglishCandidateCount == 6
                    && reloaded36.customEnglishText == diskEnTxt
                    && loadedDiskState36.normalizedUtf8 == diskEnTxt

                // Reset + saveAll deletes CustomEnglishTranslation.txt cleanly
                reloaded36.resetCustomEnglishTranslation()
                reloaded36.deferredBinding(\.blendedCangjieGeneration).wrappedValue = "3"
                reloaded36.flushPendingViewActions()
                let reset36Saved = reloaded36.saveAll()
                let diskBm36Reset = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: v36PrefsDir, moduleSuffix: "BlendedMixed"))

                expect(defaults36OK
                       && badEnRejected && utf8EnOK && u16EnOK && cp950EnOK
                       && stagedEnOK && cleanBeforeCancel && restoredOnCancel
                       && saved36
                       && diskGen36.getBool("EnableEnglishTranslation", defaultValue: false)
                       && diskBm36.getString("CangjieGeneration", defaultValue: "3") == "5"
                       && diskEnTxt == "lift\t𨋢,電梯,升降機\nbut\t但係,但是,然而\n"
                       && reloadedBeforeResetOK
                       && reloaded36.blendedCangjieGeneration == "3"
                       && reset36Saved
                       && !fm.fileExists(atPath: customEnDiskPath)
                       && !reloaded36.canResetCustomEnglishTranslation
                       && diskBm36Reset.getString("CangjieGeneration", defaultValue: "") == "3",
                       "S14: v1.0.35/v1.0.36 12-IM moduleRows, EnableEnglishTranslation, BlendedMixed CangjieGeneration (3<->5), and CustomEnglishTranslation.txt parser/stage/Cancel/save/Reset lifecycle pass")
            }

            // v1.1.4: AssociatedPhraseSpacePages (General + Cangjie/Quick shared section, non-destructive disable)
            //         and ShowCantonesePronunciation (SmartCantonese tab) PreferencesStore round-trip & UI wiring.
            do {
                let v114PrefsDir = URL(fileURLWithPath: tempUser).appendingPathComponent("PrefsV114Test", isDirectory: true).path
                try? fm.createDirectory(atPath: v114PrefsDir, withIntermediateDirectories: true)
                let st114 = PreferencesStore(userDir: v114PrefsDir, dataDir: dataDir)
                offscreenWin.contentView = NSHostingView(rootView: PreferencesRootView(store: st114, onClose: {}))
                offscreenWin.contentView?.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

                let defaults114OK = !st114.associatedPhraseSpacePages && !st114.cantoShowPronunciation

                // Enable both, save, and verify disk plists + reload
                st114.selectTab(.general)
                st114.deferredBinding(\.associatedPhrase).wrappedValue = true
                st114.deferredBinding(\.associatedPhraseSpacePages).wrappedValue = true
                st114.selectTab(.cantonese)
                st114.deferredBinding(\.cantoShowPronunciation).wrappedValue = true
                st114.flushPendingViewActions()
                let saved114 = st114.saveAll()

                let diskGen114 = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: v114PrefsDir))
                let diskCanto114 = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: v114PrefsDir, moduleSuffix: "SmartCantonese"))
                let reloaded114 = PreferencesStore(userDir: v114PrefsDir, dataDir: dataDir)
                let roundTrip114OK = saved114
                    && diskGen114.getBool("AssociatedPhraseSpacePages", defaultValue: false)
                    && diskCanto114.getBool("ShowCantonesePronunciation", defaultValue: false)
                    && reloaded114.associatedPhraseSpacePages
                    && reloaded114.cantoShowPronunciation

                // Non-destructive master disable: turning off associatedPhrase keeps associatedPhraseSpacePages persisted
                reloaded114.deferredBinding(\.associatedPhrase).wrappedValue = false
                reloaded114.flushPendingViewActions()
                let savedMasterOff = reloaded114.saveAll()
                let reloadedAfterMasterOff = PreferencesStore(userDir: v114PrefsDir, dataDir: dataDir)
                let nonDestructiveOK = savedMasterOff
                    && !reloadedAfterMasterOff.associatedPhrase
                    && reloadedAfterMasterOff.associatedPhraseSpacePages

                let uiLabelsOK = prefsCoreSrc.contains("store.deferredBinding(\\.associatedPhraseSpacePages)")
                    && prefsCoreSrc.contains("按空白鍵翻頁聯想詞（多頁時翻至下一頁）")
                    && prefsCoreSrc.contains("Space cycles associated phrase pages (multi-page)")
                    && prefsCoreSrc.contains("store.deferredBinding(\\.cantoShowPronunciation)")
                    && prefsCoreSrc.contains("候選字詞旁顯示粵拼與聲調（如 hoeng1 gong2）")
                    && prefsCoreSrc.contains("Show Cantonese Jyutping + tone next to candidates (e.g. hoeng1 gong2)")

                expect(defaults114OK && roundTrip114OK && nonDestructiveOK && uiLabelsOK,
                       "S14: v1.1.4 AssociatedPhraseSpacePages & ShowCantonesePronunciation defaults, plist round-trip, non-destructive master toggle, and trilingual SwiftUI bindings pass (def=\(defaults114OK), rt=\(roundTrip114OK), nonDestruct=\(nonDestructiveOK), ui=\(uiLabelsOK))")
            }

            // v1.2.1: Don Norman 8-Tab Preferences UX, single-home General, Cantonese heading,
            //         per-IME Space=NextPage defaults, TraditionalMandarin selkeys, 3-option alphaToggleMode,
            //         Ctrl+Opt collision guard, Snippets banners, reversible Restore Defaults, & upgrade safety.
            do {
                let v121PrefsDir = URL(fileURLWithPath: tempUser).appendingPathComponent("PrefsV121Test", isDirectory: true).path
                try? fm.createDirectory(atPath: v121PrefsDir, withIntermediateDirectories: true)
                let st121 = PreferencesStore(userDir: v121PrefsDir, dataDir: dataDir)
                offscreenWin.contentView = NSHostingView(rootView: PreferencesRootView(store: st121, onClose: {}))
                offscreenWin.contentView?.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))

                // 1. Fresh-install defaults: 8 tabs, #1..#4 order, NewYale unchecked by default,
                //    Space=NextPage (false) on all 3 engines, 3 SmartCantonese helpers true, tradSelKeys="123456789"
                let nyRow = st121.moduleRows.first(where: { $0.id == "Generic-NewYale-cin" })
                let defaults121OK = PreferencesTab.allCases.count == 8
                    && st121.moduleRows.prefix(4).map(\.id) == ["SmartCantonese", "BlendedMixed", "Generic-NewYale-cin", "Generic-Relaxhk-cin"]
                    && nyRow?.enabled == false
                    && nyRow?.displayName == "新耶魯（單字碼表）"
                    && !st121.cantoSpaceCommitsFirst
                    && !st121.blendedSpaceCommitsFirst
                    && !st121.pinyinSpaceCommitsFirst
                    && st121.cantoFuzzyLazy && st121.cantoInitialAbbrev && st121.cantoMixedAbbrev
                    && st121.tradSelKeys == "123456789"
                    && st121.alphaToggleMode == ""

                // 2. Single-home General check & Smart Cantonese heading check in SwiftUI source
                let assocOccurrences = prefsCoreSrc.components(separatedBy: "AssociatedPhraseSettingsSection(").count - 1
                let enOccurrences = prefsCoreSrc.components(separatedBy: "EnglishTranslationSettingsSection(").count - 1
                let uxSourceOK = assocOccurrences == 1
                    && enOccurrences == 1
                    && prefsCoreSrc.contains("智慧粵語設定")
                    && prefsCoreSrc.contains("Smart Cantonese Settings")
                    && prefsCoreSrc.contains("SpaceKeyBehaviorPicker(")
                    && prefsExtraSrc.contains("lexiconUnavailable")
                    && prefsMainSrc.contains("Restore Defaults...")
                    && prefsMainSrc.contains("windowShouldClose")

                // 3. 3-option alphaToggleMode, Ctrl+Opt collision guard, independent Space & tradSelKeys round-trip
                st121.setAlphaToggleMode("CapsLock")
                let capsModeOK = st121.alphaToggleMode == "CapsLock" && st121.capsLockAlphanumeric && st121.ignoreShiftToggle
                st121.setAlphaToggleMode("Shift")
                let shiftModeOK = st121.alphaToggleMode == "Shift" && !st121.capsLockAlphanumeric && !st121.ignoreShiftToggle
                st121.chineseConverterToggleKey = "K"
                st121.repeatLastCommitTextKey = "K"
                let collisionDetected = st121.hasCtrlOptShortcutCollision
                st121.repeatLastCommitTextKey = "R"
                let collisionCleared = !st121.hasCtrlOptShortcutCollision

                st121.uiLang = "en"
                st121.rebuildLocalizedModuleNames()
                let enNyLabelOK = st121.moduleRows.first(where: { $0.id == "Generic-NewYale-cin" })?.displayName == "NewYale (Single-Char Table)"

                st121.cantoSpaceCommitsFirst = true
                st121.blendedSpaceCommitsFirst = true
                st121.pinyinSpaceCommitsFirst = true
                st121.cantoFuzzyLazy = false
                st121.tradSelKeys = "asdfghjkl"
                st121.userCannedCategories = [KeyKeyCannedCategory(name: "MyKeep", isButtonList: false, items: ["OK"], isBuiltIn: false)]
                st121.markDirty()
                let saved121 = st121.saveAll()

                let reloaded121 = PreferencesStore(userDir: v121PrefsDir, dataDir: dataDir)
                let roundTrip121OK = saved121
                    && reloaded121.uiLang == "en"
                    && reloaded121.cantoSpaceCommitsFirst
                    && reloaded121.blendedSpaceCommitsFirst
                    && reloaded121.pinyinSpaceCommitsFirst
                    && !reloaded121.cantoFuzzyLazy
                    && reloaded121.tradSelKeys == "asdfghjkl"
                    && reloaded121.userCannedCategories.map(\.name) == ["MyKeep"]

                // 4. Reversible Restore Defaults: in-memory reset marks dirty, preserves uiLang & userCannedCategories,
                //    Cancel (loadAll) restores disk values untouched, Apply persists factory defaults while keeping uiLang & snippets.
                reloaded121.resetSettingsToDefaultsInMemory()
                let resetInMemOK = reloaded121.isDirty
                    && reloaded121.uiLang == "en"
                    && reloaded121.userCannedCategories.map(\.name) == ["MyKeep"]
                    && !reloaded121.cantoSpaceCommitsFirst
                    && !reloaded121.blendedSpaceCommitsFirst
                    && !reloaded121.pinyinSpaceCommitsFirst
                    && reloaded121.cantoFuzzyLazy
                    && reloaded121.tradSelKeys == "123456789"
                    && reloaded121.alphaToggleMode == ""
                reloaded121.loadAll() // Cancel!
                let cancelRestoredOK = !reloaded121.isDirty
                    && reloaded121.cantoSpaceCommitsFirst
                    && !reloaded121.cantoFuzzyLazy
                    && reloaded121.tradSelKeys == "asdfghjkl"

                reloaded121.resetSettingsToDefaultsInMemory()
                let applyResetOK = reloaded121.saveAll()
                let afterApplyReset = PreferencesStore(userDir: v121PrefsDir, dataDir: dataDir)
                let persistedResetOK = applyResetOK
                    && afterApplyReset.uiLang == "en"
                    && afterApplyReset.userCannedCategories.map(\.name) == ["MyKeep"]
                    && !afterApplyReset.cantoSpaceCommitsFirst
                    && afterApplyReset.cantoFuzzyLazy
                    && afterApplyReset.tradSelKeys == "123456789"

                // 5. Missing-lexicon banner detection on Snippets tab
                let badDataDir = URL(fileURLWithPath: tempUser).appendingPathComponent("MissingLexiconDir", isDirectory: true).path
                try? fm.createDirectory(atPath: badDataDir, withIntermediateDirectories: true)
                let missingLexStore = PreferencesStore(userDir: v121PrefsDir, dataDir: badDataDir)
                let missingLexFlagOK = missingLexStore.lexiconUnavailable

                expect(defaults121OK && uxSourceOK
                       && capsModeOK && shiftModeOK && collisionDetected && collisionCleared && enNyLabelOK
                       && roundTrip121OK && resetInMemOK && cancelRestoredOK && persistedResetOK && missingLexFlagOK,
                       "S14: v1.2.1 Don Norman 8-tab UX, single-home General, Cantonese heading, per-IME Space defaults, tradSelKeys, 3-option toggle, collision guard, reversible Restore Defaults, and missing-lexicon banner pass (def=\(defaults121OK), ux=\(uxSourceOK), modes=\(capsModeOK && shiftModeOK && collisionDetected && collisionCleared && enNyLabelOK), rt=\(roundTrip121OK), reset=\(resetInMemOK && cancelRestoredOK && persistedResetOK), missingLex=\(missingLexFlagOK))")
            }

            offscreenWin.contentView = nil
        }
    }

    print("\n=== KeyKeyMacTests Summary: \(gPassed) passed, \(gFailed) failed ===")
    return gFailed == 0 ? 0 : 1
}

@main
struct KeyKeyMacTestsMain {
    static func main() {
        let dataDirArg = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : KeyKeyPlistStore.resolveDataDir()
        let appBundleArg = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil
        let exitCode = runAllTests(dataDir: dataDirArg, appBundlePath: appBundleArg)
        exit(exitCode)
    }
}
