import Foundation
import AppKit
import Combine
import SwiftUI

// MARK: - Central State & Plist/Phrase Model for 8-Tab Don Norman KeyKeyPreferences.app

public enum PreferencesTab: String, CaseIterable, Identifiable {
    case general
    case cantonese
    case mixedTables
    case phonetic
    case phrases
    case snippets
    case appearance
    case about

    public var id: String { rawValue }

    /// Compatibility aliases for legacy tab identifiers (`cangjie` / `generic` merged into `mixedTables`).
    public static var cangjie: PreferencesTab { .mixedTables }
    public static var generic: PreferencesTab { .mixedTables }
}

public enum TableModuleKind: Equatable {
    case blendedMixed
    case cantoneseCin
    case cangjie
    case quick
    case stroke5
    case customCin
}

public struct PreferencesModuleRow: Identifiable, Equatable {
    public let id: String
    public var displayName: String
    public var enabled: Bool
}

public struct PreferencesTableModuleRow: Identifiable, Equatable {
    public let id: String
    public var displayName: String
    public let kind: TableModuleKind
    public let isBuiltIn: Bool
}

@MainActor
public final class PreferencesStore: ObservableObject {
    public let userDir: String
    public let dataDir: String
    public let systemLexiconPath: String
    public let userPhraseDbPath: String

    @Published public var activeTab: PreferencesTab = .general
    @Published public var isDirty: Bool = false
    @Published public var uiLang: String = "zh-HK"

    // Tab 1: General
    @Published public var moduleRows: [PreferencesModuleRow] = []
    @Published public var primaryInputMethod: String = KeyKeyPlistStore.defaultPrimaryInputMethod
    @Published public var initialInputMode: String = "Chinese"
    @Published public var ignoreShiftToggle: Bool = true
    @Published public var commitRawAsciiOnShiftToggle: Bool = false
    @Published public var capsLockAlphanumeric: Bool = false
    private var syncingShiftToggle: Bool = false
    @Published public var toggleImCtrlBackslash: Bool = true
    @Published public var simplifiedOutput: Bool = false
    @Published public var associatedPhrase: Bool = false
    @Published public var associatedPhraseSpacePages: Bool = false
    @Published public var associatedPhraseMode: String = "Cantonese"
    @Published public var customAssocText: String = ""
    @Published public var customAssocHeadCount: Int = 0
    @Published public var customAssocTailCount: Int = 0
    @Published public var customAssocHasFileOnDisk: Bool = false
    @Published public var customAssocErrorMessage: String = ""
    @Published public var enableEnglishTranslation: Bool = false
    @Published public var customEnglishText: String = ""
    @Published public var customEnglishWordCount: Int = 0
    @Published public var customEnglishCandidateCount: Int = 0
    @Published public var customEnglishHasFileOnDisk: Bool = false
    @Published public var customEnglishErrorMessage: String = ""
    @Published public var reverseLookupId: String = ""
    @Published public var oneKeyTriggerKey: String = ""
    @Published public var chineseConverterToggleKey: String = ""
    @Published public var repeatLastCommitTextKey: String = ""

    // Tab 2: Smart Cantonese (`SmartCantonese`)
    @Published public var cantoScheme: String = "NewYale"
    @Published public var cantoFuzzyLazy: Bool = KeyKeyPlistStore.defaultSmartCantoneseFuzzyLazySounds
    @Published public var cantoInitialAbbrev: Bool = KeyKeyPlistStore.defaultSmartCantonesePhonologicalAbbrev
    @Published public var cantoMixedAbbrev: Bool = KeyKeyPlistStore.defaultSmartCantoneseMixedAbbrev
    @Published public var cantoSelKeys: String = "1234567890"
    @Published public var cantoSpaceCommitsFirst: Bool = KeyKeyPlistStore.defaultUseSpaceAsFirstCandidate
    @Published public var cantoBufferSize: Int = 15
    @Published public var cantoPunctStyle: String = ""
    @Published public var cantoDynamicFreq: Bool = true
    @Published public var cantoNumericTones: Bool = false
    @Published public var cantoShowPronunciation: Bool = false
    @Published public var cantoEscClears: Bool = true
    @Published public var cantoShiftUppercase: Bool = true
    @Published public var cantoMoveCursor: Bool = true

    // Tab 3: Mixed & Tables (`BlendedMixed` + built-in `.cin` + custom `.cin`)
    @Published public var blendedCangjieGeneration: String = "3" // "3" or "5"
    @Published public var blendedSpaceCommitsFirst: Bool = KeyKeyPlistStore.defaultUseSpaceAsFirstCandidate
    @Published public var genericModules: [KeyKeyCinTableInfo] = []
    @Published public var tableModuleRows: [PreferencesTableModuleRow] = []
    @Published public var selectedTableModuleId: String = "BlendedMixed"
    @Published public var selectedGenericId: String = "Generic-NewYale-cin"
    @Published public var genMaxLen: Int = 20
    @Published public var genPunctStyle: String = ""
    @Published public var genCharSet: String = ""
    @Published public var genCommitAtMax: Bool = false
    @Published public var genDynamicFreq: Bool = true
    @Published public var genClearOnError: Bool = false
    @Published public var genAutoCompose: Bool = true
    @Published public var genSpaceFirst: Bool = false
    @Published public var genShiftUppercase: Bool = false
    @Published public var genWildcardEnabled: Bool = true
    @Published public var genMatchOne: String = "?"
    @Published public var genMatchMore: String = "*"
    @Published public var genStroke5Uiojkl: Bool = false
    @Published public var genStroke5Numpad: Bool = false

    // Tab 4: Pinyin / Phonetic (`HanyuPinyin`, `SmartMandarin`, `TraditionalMandarin`)
    @Published public var phoneticSubView: String = "HanyuPinyin"
    @Published public var pinyinSelKeys: String = "123456789"
    @Published public var pinyinSpaceCommitsFirst: Bool = KeyKeyPlistStore.defaultUseSpaceAsFirstCandidate
    @Published public var pinyinNumericTones: Bool = false
    @Published public var pinyinDynamicFreq: Bool = true
    @Published public var pinyinPunctStyle: String = ""
    @Published public var pinyinCharSet: String = ""
    @Published public var pinyinEscClears: Bool = true
    @Published public var pinyinShiftUppercase: Bool = true

    @Published public var smartBpmfLayout: String = "Standard"
    @Published public var tradBpmfLayout: String = "Standard"
    @Published public var smartSelKeys: String = "123456789"
    @Published public var tradSelKeys: String = "123456789"
    @Published public var smartBufferSize: Int = 15
    @Published public var smartSpaceShowsCand: Bool = true
    @Published public var smartEscClears: Bool = true
    @Published public var smartShiftUppercase: Bool = true
    @Published public var smartMoveCursor: Bool = true
    @Published public var bopomofoCorrection: Bool = false
    @Published public var tradAllowNonBig5: Bool = true

    // Tab 5: User Phrases
    @Published public var phrases: [KeyKeyPhraseRow] = []
    @Published public var exclusions: [KeyKeyPhraseRow] = []
    @Published public var phraseFilter: String = ""
    @Published public var phraseReadingMode: String = "Cantonese" // "Cantonese" | "Pinyin" | "Phonetic"
    @Published public var newPhraseText: String = ""
    @Published public var newPhraseReading: String = ""
    @Published public var phraseStatusMessage: String = ""

    // Tab 6: Symbols & Snippets
    @Published public var userCannedCategories: [KeyKeyCannedCategory] = []
    @Published public var builtInCannedCategories: [KeyKeyCannedCategory] = []
    @Published public var selectedSnippetIndex: Int = 0
    @Published public var lexiconUnavailable: Bool = false

    // Tab 7: Appearance & Feedback
    public static let candidateFontSizeRange: ClosedRange<Int> = 11...32
    @Published public var horizontalCandidatePanel: Bool = false
    @Published public var themeMode: String = "Auto"
    @Published public var candidateFontSize: Int = 14
    @Published public var highlightColor: String = ""
    @Published public var backgroundColor: String = ""
    @Published public var textColor: String = ""
    @Published public var showFloatingBar: Bool = true
    @Published public var transparentStatusBar: Bool = false
    @Published public var useFloatingInputBuffer: Bool = false
    @Published public var keyboardFollowCursor: Bool = true
    @Published public var showNotifyWindow: Bool = false
    @Published public var playSoundOnError: Bool = true

    // Tab 8: About & Updates
    @Published public var updateStatus: KeyKeyUpdateStatus = .idle
    @Published public var diagnosticsSummary: String = ""
    @Published public var thirdPartyNoticesText: String = ""
    @Published public var licenseText: String = ""

    // Footer & view-local UI draft state (hosted on PreferencesStore so CLT builds need zero SwiftUIMacros plugin)
    @Published public var sandboxDrawerExpanded: Bool = false
    @Published public var showAppliedFeedback: Bool = false
    @Published public var saveErrorMessage: String = ""
    /// Localized non-modal warning when startup/load permission migration could not fully
    /// enforce owner-only (0700/0600) access. `nil` when the user data tree is clean.
    @Published public var userDataPermissionWarning: String? = nil
    public private(set) var userDataPermissionReport: KeyKeyUserDataMigrationReport? = nil
    @Published public var genericImportError: String = ""
    @Published public var sandboxText: String = ""
    @Published public var selectedPhrase: KeyKeyPhraseRow? = nil
    @Published public var editingPhraseRow: KeyKeyPhraseRow? = nil
    @Published public var editReadingDraft: String = ""
    @Published public var showExclusionsSheet: Bool = false
    @Published public var newSnippetCategoryName: String = ""
    @Published public var newSnippetItemText: String = ""
    @Published public var selectedSnippetItemIdx: Int? = nil
    @Published public var showNoticesSheet: Bool = false

    // Backing PlistDocuments (preserving unknown / custom keys cleanly)
    private var generalDoc = KeyKeyPlistDocument()
    private var cantoneseDoc = KeyKeyPlistDocument()
    private var blendedMixedDoc = KeyKeyPlistDocument()
    private var pinyinDoc = KeyKeyPlistDocument()
    private var smartDoc = KeyKeyPlistDocument()
    private var tradDoc = KeyKeyPlistDocument()
    private var genericDocs: [String: KeyKeyPlistDocument] = [:]
    private var customAssocDirty: Bool = false
    private var customEnglishDirty: Bool = false
    private var suppressDirty = false
    private var pendingViewActions: [@MainActor (PreferencesStore) -> Void] = []
    private var isViewActionFlushScheduled = false
    private let updateCoordinator = KeyKeyUpdateCoordinator()
    private var appliedPulseWorkItem: DispatchWorkItem?

    public init(userDir: String? = nil, dataDir: String? = nil) {
        self.userDir = KeyKeyPlistStore.resolveUserConfigDir(overrideDir: userDir)
        self.dataDir = KeyKeyPlistStore.resolveDataDir(overrideDir: dataDir)
        self.systemLexiconPath = KeyKeyPlistStore.resolveSystemLexiconPath(dataDir: self.dataDir)
        self.userPhraseDbPath = KeyKeyPlistStore.resolveUserPhraseDbPath(userDir: self.userDir)
        loadAll()
        loadDiagnosticsAndDocs()
    }

    public func t(_ zhHK: String, _ zhCN: String, _ en: String) -> String {
        return KeyKeyLocalization.t(uiLang, zhHK: zhHK, zhCN: zhCN, en: en)
    }

    public func markDirty() {
        if !suppressDirty && !isDirty {
            isDirty = true
        }
    }

    public func triggerAppliedPulse() {
        appliedPulseWorkItem?.cancel()
        showAppliedFeedback = true
        let work = DispatchWorkItem { [weak self] in
            self?.showAppliedFeedback = false
        }
        appliedPulseWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: work)
    }

    /// Enqueues an ObservableObject mutation out of SwiftUI's active view-update transaction so
    /// AppKit-backed controls never emit "Publishing changes from within view updates is not allowed",
    /// while keeping actions FIFO-drainable via `flushPendingViewActions()` before `OK`/`Apply`/`saveAll`.
    public func deferViewAction(_ action: @escaping @MainActor (PreferencesStore) -> Void) {
        pendingViewActions.append(action)
        guard !isViewActionFlushScheduled else { return }
        isViewActionFlushScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.flushPendingViewActions()
        }
    }

    /// Synchronously drains all queued deferred view actions in FIFO order.
    public func flushPendingViewActions() {
        isViewActionFlushScheduled = false
        while !pendingViewActions.isEmpty {
            let batch = pendingViewActions
            pendingViewActions.removeAll()
            for action in batch {
                action(self)
            }
        }
    }

    public func deferredBinding<Value: Equatable>(
        _ keyPath: ReferenceWritableKeyPath<PreferencesStore, Value>,
        marksDirty: Bool = true,
        afterSet: ((PreferencesStore, Value) -> Void)? = nil
    ) -> Binding<Value> {
        Binding(
            get: { self[keyPath: keyPath] },
            set: { [weak self] newValue in
                guard let self else { return }
                self.deferViewAction { st in
                    guard st[keyPath: keyPath] != newValue else { return }
                    st[keyPath: keyPath] = newValue
                    if marksDirty {
                        st.markDirty()
                    }
                    afterSet?(st, newValue)
                }
            }
        )
    }

    /// Keeps NSTextField string storage synchronous (preserving live IME marked-text and caret)
    /// while routing secondary `isDirty` / autofill publishes through `deferViewAction` so
    /// synchronous `OK`/`Apply`/`saveAll` flushes never miss a final text commit.
    public func textFieldBinding(
        _ keyPath: ReferenceWritableKeyPath<PreferencesStore, String>,
        transform: ((String) -> String)? = nil,
        marksDirty: Bool = true,
        afterSetDeferred: ((PreferencesStore, String) -> Void)? = nil
    ) -> Binding<String> {
        Binding(
            get: { self[keyPath: keyPath] },
            set: { [weak self] rawValue in
                guard let self else { return }
                let newValue = transform?(rawValue) ?? rawValue
                guard self[keyPath: keyPath] != newValue else { return }
                self[keyPath: keyPath] = newValue
                if marksDirty || afterSetDeferred != nil {
                    self.deferViewAction { st in
                        if marksDirty {
                            st.markDirty()
                        }
                        afterSetDeferred?(st, newValue)
                    }
                }
            }
        )
    }

    public func tableModuleKind(for moduleId: String) -> TableModuleKind {
        let lower = moduleId.lowercased()
        if lower == "blendedmixed" { return .blendedMixed }
        if lower == "generic-newyale-cin" || lower == "generic-relaxhk-cin" { return .cantoneseCin }
        if lower == "generic-cj-cin" || lower == "generic-cj5-hk-cin" { return .cangjie }
        if lower == "generic-simplex-cin" || lower == "generic-simplex5-hk-cin" { return .quick }
        if lower == "generic-stroke5-cin" { return .stroke5 }
        return .customCin
    }

    public var activeTableModuleKind: TableModuleKind {
        return tableModuleKind(for: selectedTableModuleId)
    }

    public var isSelectedGenericStroke5: Bool {
        return selectedGenericId.caseInsensitiveCompare("Generic-stroke5-cin") == .orderedSame
    }

    public var hasCtrlOptShortcutCollision: Bool {
        return !chineseConverterToggleKey.isEmpty && chineseConverterToggleKey == repeatLastCommitTextKey
    }

    public var cantoNumericToneOverlapsSelKeys: Bool {
        guard cantoNumericTones else { return false }
        return cantoSelKeys.contains(where: { "123456".contains($0) })
    }

    public var canResetCustomAssociatedPhrases: Bool {
        return (customAssocHeadCount > 0 && !customAssocText.isEmpty) || customAssocHasFileOnDisk
    }

    public var canResetCustomEnglishTranslation: Bool {
        return (customEnglishWordCount > 0 && !customEnglishText.isEmpty) || customEnglishHasFileOnDisk
    }

    public var customEnglishTranslationStatusText: String {
        if customEnglishWordCount > 0 && !customEnglishText.isEmpty {
            return t(
                "已載入 \(customEnglishWordCount) 個英文詞（\(customEnglishCandidateCount) 組譯詞，優先套用）",
                "已加载 \(customEnglishWordCount) 个英文词（\(customEnglishCandidateCount) 组译词，优先套用）",
                "\(customEnglishWordCount) words (\(customEnglishCandidateCount) entries, top priority)"
            )
        }
        if customEnglishHasFileOnDisk {
            return t(
                "偵測到格式無效的自訂檔（可重設）",
                "检测到格式无效的自定义文件（可重置）",
                "Invalid custom file on disk (can reset)"
            )
        }
        return t("未設定（使用內建 18,281 詞英譯詞庫）", "未设置（使用内置 18,281 词英译词库）", "None (built-in 18,281-word lexicon)")
    }

    public var customAssociatedPhrasesStatusText: String {
        if customAssocHeadCount > 0 && !customAssocText.isEmpty {
            return t(
                "已載入 \(customAssocHeadCount) 個字頭（\(customAssocTailCount) 組詞尾，優先套用）",
                "已加载 \(customAssocHeadCount) 个字头（\(customAssocTailCount) 组词尾，优先套用）",
                "\(customAssocHeadCount) heads (\(customAssocTailCount) tails, top priority)"
            )
        }
        if customAssocHasFileOnDisk {
            return t(
                "偵測到格式無效的自訂檔（可重設）",
                "检测到格式无效的自定义文件（可重置）",
                "Invalid custom file on disk (can reset)"
            )
        }
        return t("未設定（使用內建詞庫）", "未设置（使用内置词库）", "None (built-in lexicon)")
    }

    public func reverseLookupOptions() -> [KeyKeyLocalization.ReverseLookupOption] {
        return KeyKeyLocalization.reverseLookupOptions(
            lang: uiLang,
            customModules: genericModules.filter { !$0.isBuiltIn }.map { ($0.moduleId, $0.localizedName(uiLang: uiLang)) }
        )
    }

    public func rebuildLocalizedModuleNames() {
        let enabledById = Dictionary(uniqueKeysWithValues: moduleRows.map { ($0.id.lowercased(), $0.enabled) })
        let customById = Dictionary(uniqueKeysWithValues: genericModules.filter { !$0.isBuiltIn }.map { ($0.moduleId.lowercased(), $0) })

        var rows: [PreferencesModuleRow] = []
        for id in KeyKeyCinHelper.builtInOrderedModuleIds {
            rows.append(PreferencesModuleRow(
                id: id,
                displayName: KeyKeyLocalization.builtInModuleDisplayName(moduleId: id, lang: uiLang),
                enabled: enabledById[id.lowercased()] ?? true
            ))
        }
        for m in genericModules where !m.isBuiltIn {
            rows.append(PreferencesModuleRow(
                id: m.moduleId,
                displayName: m.localizedName(uiLang: uiLang),
                enabled: enabledById[m.moduleId.lowercased()] ?? true
            ))
        }
        moduleRows = rows

        var tRows: [PreferencesTableModuleRow] = [
            PreferencesTableModuleRow(
                id: "BlendedMixed",
                displayName: KeyKeyLocalization.builtInModuleDisplayName(moduleId: "BlendedMixed", lang: uiLang),
                kind: .blendedMixed,
                isBuiltIn: true
            )
        ]
        for m in genericModules {
            let name = m.isBuiltIn
                ? KeyKeyLocalization.builtInModuleDisplayName(moduleId: m.moduleId, lang: uiLang)
                : (customById[m.moduleId.lowercased()]?.localizedName(uiLang: uiLang) ?? m.localizedName(uiLang: uiLang))
            tRows.append(PreferencesTableModuleRow(
                id: m.moduleId,
                displayName: name,
                kind: tableModuleKind(for: m.moduleId),
                isBuiltIn: m.isBuiltIn
            ))
        }
        tableModuleRows = tRows
    }

    public func loadAll() {
        pendingViewActions.removeAll()
        isViewActionFlushScheduled = false
        suppressDirty = true
        defer { suppressDirty = false }

        // Idempotent bounded owner-only migration on the app-managed user data root (covers the
        // phrase DB parent directory and sidecars). Non-fatal: failures/residuals only surface as
        // a localized warning and log summary; loading continues so the app stays usable.
        let permissionReport = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: userDir)
        userDataPermissionReport = permissionReport
        if permissionReport.hasIssues {
            NSLog("[KeyKey] %@", KeyKeyUserDataPermissions.logSummary(for: permissionReport))
        }

        generalDoc = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: userDir))
        cantoneseDoc = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: userDir, moduleSuffix: "SmartCantonese"))
        blendedMixedDoc = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: userDir, moduleSuffix: "BlendedMixed"))
        pinyinDoc = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: userDir, moduleSuffix: "HanyuPinyin"))
        smartDoc = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: userDir, moduleSuffix: "SmartMandarin"))
        tradDoc = KeyKeyPlistStore.load(path: KeyKeyPlistStore.pathForModule(userDir: userDir, moduleSuffix: "TraditionalMandarin"))

        uiLang = KeyKeyLocalization.normalizeUiLanguage(generalDoc.getString("UiLanguage", defaultValue: "zh-HK"))
        userDataPermissionWarning = KeyKeyUserDataPermissions.localizedWarning(for: permissionReport, lang: uiLang)
        primaryInputMethod = generalDoc.getString("PrimaryInputMethod", defaultValue: KeyKeyPlistStore.defaultPrimaryInputMethod)
        phraseReadingMode = KeyKeyLocalization.defaultPhraseReadingMode(forPrimaryInputMethod: primaryInputMethod)

        // Generic modules inventory (built-in in canonical v1.2.1 order + user custom .cin)
        var allGen = KeyKeyCinHelper.builtInGenericModules()
        let userCins = KeyKeyCinHelper.discoverInstalledGenericCins(userDir: userDir)
        allGen.append(contentsOf: userCins)
        genericModules = allGen
        genericDocs.removeAll()
        for m in allGen {
            genericDocs[m.moduleId] = KeyKeyCinHelper.loadOrCreateDefaultGenericPlist(
                userDir: userDir,
                moduleId: m.moduleId,
                parsedInfo: m.isBuiltIn ? nil : m
            )
        }

        // Canonical 12-item built-in order; default-suppress Generic-NewYale-cin when key is absent
        // AND PrimaryInputMethod != Generic-NewYale-cin (strictly upgrade-safe!).
        var suppressed: Set<String>
        if generalDoc.hasKey("ModulesSuppressedFromUI") {
            suppressed = Set(generalDoc.getArray("ModulesSuppressedFromUI").map { $0.lowercased() })
        } else {
            suppressed = []
            if primaryInputMethod.caseInsensitiveCompare("Generic-NewYale-cin") != .orderedSame {
                suppressed.insert("generic-newyale-cin")
            }
        }

        var rows: [PreferencesModuleRow] = []
        for id in KeyKeyCinHelper.builtInOrderedModuleIds {
            rows.append(PreferencesModuleRow(
                id: id,
                displayName: KeyKeyLocalization.builtInModuleDisplayName(moduleId: id, lang: uiLang),
                enabled: !suppressed.contains(id.lowercased())
            ))
        }
        for m in allGen where !m.isBuiltIn {
            rows.append(PreferencesModuleRow(
                id: m.moduleId,
                displayName: m.localizedName(uiLang: uiLang),
                enabled: !suppressed.contains(m.moduleId.lowercased())
            ))
        }
        moduleRows = rows
        rebuildLocalizedModuleNames()

        initialInputMode = generalDoc.getString("InitialInputMode", defaultValue: "Chinese")
        ignoreShiftToggle = generalDoc.getBool("IgnoreShiftAsAlphanumericModeToggleKey", defaultValue: true)
        capsLockAlphanumeric = generalDoc.getBool("EnablesCapsLockAsAlphanumericModeToggle", defaultValue: false)
        if capsLockAlphanumeric && !ignoreShiftToggle {
            ignoreShiftToggle = true
        }
        commitRawAsciiOnShiftToggle = !ignoreShiftToggle
            && generalDoc.getBool("CommitRawAsciiOnShiftToggle", defaultValue: false)
        toggleImCtrlBackslash = generalDoc.getBool("ToggleInputMethodWithControlBackslash", defaultValue: true)

        let outFilters = generalDoc.getArray("ActivatedOutputFilters")
        simplifiedOutput = outFilters.contains("ChineseCharacterConvertor-TC2SC")

        let aroundFilters = generalDoc.getArray("ActivatedAroundFilters")
        associatedPhrase = aroundFilters.contains("AssociatedPhrase")
        associatedPhraseSpacePages = generalDoc.getBool("AssociatedPhraseSpacePages", defaultValue: false)
        associatedPhraseMode = KeyKeyLocalization.normalizeAssociatedPhraseMode(
            generalDoc.getString("AssociatedPhraseMode", defaultValue: "Cantonese")
        )
        let customAssocState = KeyKeyPlistStore.loadCustomAssociatedPhrasesState(userDir: userDir)
        customAssocText = customAssocState.normalizedUtf8
        customAssocHeadCount = customAssocState.headCount
        customAssocTailCount = customAssocState.tailCount
        customAssocHasFileOnDisk = customAssocState.fileExistsOnDisk
        customAssocErrorMessage = ""
        customAssocDirty = false

        enableEnglishTranslation = generalDoc.getBool("EnableEnglishTranslation", defaultValue: false)
        let customEnState = KeyKeyPlistStore.loadCustomEnglishTranslationState(userDir: userDir)
        customEnglishText = customEnState.normalizedUtf8
        customEnglishWordCount = customEnState.wordCount
        customEnglishCandidateCount = customEnState.candidateCount
        customEnglishHasFileOnDisk = customEnState.fileExistsOnDisk
        customEnglishErrorMessage = ""
        customEnglishDirty = false

        bopomofoCorrection = aroundFilters.contains("BopomofoCorrection")
        reverseLookupId = aroundFilters.first(where: { $0.hasPrefix("ReverseLookup-") }) ?? ""

        oneKeyTriggerKey = generalDoc.getString("OneKeyTriggerKey", defaultValue: "")
        chineseConverterToggleKey = generalDoc.getString("ChineseConverterToggleKey", defaultValue: "")
        repeatLastCommitTextKey = generalDoc.getString("RepeatLastCommitTextKey", defaultValue: "")

        // SmartCantonese (seed-missing-only defaults: 3 helpers ON, Space = Next Page)
        cantoScheme = cantoneseDoc.getString("RomanizationScheme", defaultValue: "NewYale")
        cantoFuzzyLazy = cantoneseDoc.getBool("FuzzyLazySounds", defaultValue: KeyKeyPlistStore.defaultSmartCantoneseFuzzyLazySounds)
        cantoInitialAbbrev = cantoneseDoc.getBool("EnablePhonologicalAbbreviations", defaultValue: KeyKeyPlistStore.defaultSmartCantonesePhonologicalAbbrev)
        cantoMixedAbbrev = cantoneseDoc.getBool("EnableMixedPhonologicalAbbreviations", defaultValue: KeyKeyPlistStore.defaultSmartCantoneseMixedAbbrev)
        cantoSelKeys = cantoneseDoc.getString("CandidateSelectionKeys", defaultValue: "1234567890")
        cantoSpaceCommitsFirst = cantoneseDoc.getBool("UseSpaceAsFirstCandidateSelectionKey", defaultValue: KeyKeyPlistStore.defaultUseSpaceAsFirstCandidate)
        cantoBufferSize = max(5, min(30, cantoneseDoc.getInt("ComposingTextBufferSize", defaultValue: 15)))
        cantoPunctStyle = cantoneseDoc.getString("UseOverrideTable", defaultValue: "")
        cantoDynamicFreq = cantoneseDoc.getBool("UseDynamicFrequency", defaultValue: true)
        cantoNumericTones = cantoneseDoc.getBool("AllowNumericToneInput", defaultValue: false)
        cantoShowPronunciation = cantoneseDoc.getBool("ShowCantonesePronunciation", defaultValue: false)
        cantoEscClears = cantoneseDoc.getBool("ClearComposingTextWithEsc", defaultValue: true)
        cantoShiftUppercase = cantoneseDoc.getBool("ShiftKeyAlwaysCommitUppercaseCharacters", defaultValue: true)
        cantoMoveCursor = cantoneseDoc.getBool("MoveCursorAfterSelection", defaultValue: true)

        // Mixed & Tables (`BlendedMixed` + `.cin`)
        let rawBlendedGen = blendedMixedDoc.getString("CangjieGeneration", defaultValue: "3").trimmingCharacters(in: .whitespacesAndNewlines)
        blendedCangjieGeneration = (rawBlendedGen == "5") ? "5" : "3"
        blendedSpaceCommitsFirst = blendedMixedDoc.getBool("UseSpaceAsFirstCandidateSelectionKey", defaultValue: KeyKeyPlistStore.defaultUseSpaceAsFirstCandidate)

        if !genericModules.contains(where: { $0.moduleId == selectedGenericId }) {
            selectedGenericId = genericModules.first?.moduleId ?? "Generic-NewYale-cin"
        }
        if selectedTableModuleId != "BlendedMixed" && !genericModules.contains(where: { $0.moduleId == selectedTableModuleId }) {
            selectedTableModuleId = "BlendedMixed"
        }
        if selectedTableModuleId != "BlendedMixed" {
            selectedGenericId = selectedTableModuleId
        }
        loadSelectedGenericPane()

        // Pinyin / Phonetic (`HanyuPinyin`, `SmartMandarin`, `TraditionalMandarin`)
        if primaryInputMethod == "SmartMandarin" || primaryInputMethod == "TraditionalMandarin" {
            phoneticSubView = primaryInputMethod
        } else {
            phoneticSubView = "HanyuPinyin"
        }
        pinyinSelKeys = pinyinDoc.getString("CandidateSelectionKeys", defaultValue: "123456789")
        pinyinSpaceCommitsFirst = pinyinDoc.getBool("UseSpaceAsFirstCandidateSelectionKey", defaultValue: KeyKeyPlistStore.defaultUseSpaceAsFirstCandidate)
        pinyinNumericTones = pinyinDoc.getBool("AllowNumericToneInput", defaultValue: false)
        pinyinDynamicFreq = pinyinDoc.getBool("UseDynamicFrequency", defaultValue: true)
        pinyinPunctStyle = pinyinDoc.getString("UseOverrideTable", defaultValue: "")
        pinyinCharSet = KeyKeyLocalization.normalizeCharacterSetEncoding(
            pinyinDoc.getString("UseCharactersSupportedByEncoding", defaultValue: "")
        )
        pinyinEscClears = pinyinDoc.getBool("ClearComposingTextWithEsc", defaultValue: true)
        pinyinShiftUppercase = pinyinDoc.getBool("ShiftKeyAlwaysCommitUppercaseCharacters", defaultValue: true)

        smartBpmfLayout = smartDoc.getString("KeyboardLayout", defaultValue: "Standard")
        tradBpmfLayout = tradDoc.getString("KeyboardLayout", defaultValue: "Standard")
        smartSelKeys = smartDoc.getString("CandidateSelectionKeys", defaultValue: "123456789")
        tradSelKeys = tradDoc.getString("CandidateSelectionKeys", defaultValue: "123456789")
        smartBufferSize = max(5, min(30, smartDoc.getInt("ComposingTextBufferSize", defaultValue: 15)))
        smartSpaceShowsCand = smartDoc.getBool("ShowCandidateListWithSpace", defaultValue: true)
        smartEscClears = smartDoc.getBool("ClearComposingTextWithEsc", defaultValue: true)
        smartShiftUppercase = smartDoc.getBool("ShiftKeyAlwaysCommitUppercaseCharacters", defaultValue: true)
        smartMoveCursor = smartDoc.getBool("MoveCursorAfterSelection", defaultValue: true)
        tradAllowNonBig5 = tradDoc.getString("UseCharactersSupportedByEncoding", defaultValue: "") != "BIG-5"

        // Appearance
        horizontalCandidatePanel = generalDoc.getString("OneDimensionalCandidatePanelStyle", defaultValue: "vertical").lowercased() == "horizontal"
        themeMode = generalDoc.getString("Win11ThemeMode", defaultValue: "Auto")
        candidateFontSize = max(
            Self.candidateFontSizeRange.lowerBound,
            min(Self.candidateFontSizeRange.upperBound, generalDoc.getInt("CandidateListFontSize", defaultValue: 14))
        )
        let rawHighlightColor = generalDoc.getString("HighlightColor", defaultValue: "")
        let rawCandBgColor = generalDoc.hasKey("CandidateWindowBackgroundColor")
            ? generalDoc.getString("CandidateWindowBackgroundColor", defaultValue: "")
            : generalDoc.getString("BackgroundColor", defaultValue: "")
        let rawCandTextColor = generalDoc.hasKey("CandidateWindowTextColor")
            ? generalDoc.getString("CandidateWindowTextColor", defaultValue: "")
            : generalDoc.getString("TextColor", defaultValue: "")
        highlightColor = KeyKeyThemePalette.normalizeStoredCandidateColor(rawHighlightColor)
        backgroundColor = KeyKeyThemePalette.normalizeStoredCandidateColor(rawCandBgColor)
        textColor = KeyKeyThemePalette.normalizeStoredCandidateColor(rawCandTextColor)
        showFloatingBar = generalDoc.getBool("ShouldShowFloatingBar", defaultValue: true)
        transparentStatusBar = generalDoc.getBool("ShouldUseTransparentStatusBar", defaultValue: false)
        useFloatingInputBuffer = generalDoc.getBool("ShouldUseFloatingInputBuffer", defaultValue: false)
        keyboardFollowCursor = generalDoc.hasKey("KeyboardFormShouldFollowCursor")
            ? generalDoc.getBool("KeyboardFormShouldFollowCursor", defaultValue: true)
            : generalDoc.getBool("ShouldKeyboardFollowCursor", defaultValue: true)
        showNotifyWindow = generalDoc.getBool("ShouldUseNotifyWindow", defaultValue: false)
        playSoundOnError = generalDoc.getBool("ShouldPlaySoundOnTypingError", defaultValue: true)

        // Phrases & Snippets
        refreshPhrases()
        userCannedCategories = KeyKeyPlistStore.loadUserCannedCategories(userDir: userDir)

        isDirty = false
    }

    public func selectTab(_ next: PreferencesTab) {
        flushPendingViewActions()
        if activeTab == .mixedTables && selectedTableModuleId != "BlendedMixed" {
            commitActiveGenericToDoc()
        }
        activeTab = next
        suppressDirty = true
        defer { suppressDirty = false }
        if next == .mixedTables && selectedTableModuleId != "BlendedMixed" {
            loadSelectedGenericPane()
        }
    }

    public func selectTableModule(_ moduleId: String) {
        guard moduleId != selectedTableModuleId else { return }
        if selectedTableModuleId != "BlendedMixed" {
            commitActiveGenericToDoc()
        }
        suppressDirty = true
        selectedTableModuleId = moduleId
        if moduleId != "BlendedMixed" {
            selectedGenericId = moduleId
            loadSelectedGenericPane()
        }
        suppressDirty = false
    }

    public func selectGenericModule(_ moduleId: String) {
        if selectedTableModuleId != "BlendedMixed" && selectedGenericId != moduleId {
            commitActiveGenericToDoc()
        }
        suppressDirty = true
        selectedGenericId = moduleId
        selectedTableModuleId = moduleId
        loadSelectedGenericPane()
        suppressDirty = false
    }

    private func loadSelectedGenericPane() {
        let doc = genericDocs[selectedGenericId] ?? KeyKeyCinHelper.loadOrCreateDefaultGenericPlist(userDir: userDir, moduleId: selectedGenericId)
        genericDocs[selectedGenericId] = doc
        genMaxLen = max(1, min(64, doc.getInt("MaximumRadicalLength", defaultValue: 20)))
        genPunctStyle = doc.getString("UseOverrideTable", defaultValue: "")
        let defEnc = KeyKeyCinHelper.isBuiltInCangjieOrQuickModule(selectedGenericId) ? "BIG5-HKSCS" : ""
        genCharSet = KeyKeyLocalization.normalizeCharacterSetEncoding(
            doc.getString("UseCharactersSupportedByEncoding", defaultValue: defEnc)
        )
        genCommitAtMax = doc.getBool("ShouldCommitAtMaximumRadicalLength", defaultValue: false)
        genDynamicFreq = doc.getBool("UseDynamicFrequency", defaultValue: true)
        genClearOnError = doc.getBool("ClearReadingBufferAtCompositionError", defaultValue: false)
        genAutoCompose = doc.getBool("ComposeWhileTyping", defaultValue: false)
        genSpaceFirst = doc.getBool("UseSpaceAsFirstCandidateSelectionKey", defaultValue: false)
        genShiftUppercase = doc.getBool("ShiftKeyAlwaysCommitUppercaseCharacters", defaultValue: false)
        genMatchOne = doc.getString("MatchOneChar", defaultValue: "?")
        genMatchMore = doc.getString("MatchZeroOrMoreChar", defaultValue: "*")
        genWildcardEnabled = !genMatchMore.isEmpty || !genMatchOne.isEmpty
        genStroke5Uiojkl = isSelectedGenericStroke5 ? doc.getBool("UseUiojklStrokeKeys", defaultValue: false) : false
        genStroke5Numpad = isSelectedGenericStroke5 ? doc.getBool("UseNumpadStrokeKeys", defaultValue: false) : false
    }

    /// Contextually & losslessly writes only the keys belonging to the selected table kind so
    /// switching between built-in tables never clobbers hidden keys such as
    /// `SendFirstCandidateWithSpaceWithOnePageList` on Cangjie 3/5 or `MaximumRadicalLength` on built-ins.
    public func commitActiveGenericToDoc() {
        guard let doc = genericDocs[selectedGenericId] else { return }
        let kind = tableModuleKind(for: selectedGenericId)
        switch kind {
        case .blendedMixed:
            return
        case .cantoneseCin:
            doc.setString("UseOverrideTable", genPunctStyle)
            doc.setBool("UseDynamicFrequency", genDynamicFreq)
            doc.setBool("ClearReadingBufferAtCompositionError", genClearOnError)
            doc.setBool("ComposeWhileTyping", genAutoCompose)
            doc.setBool("UseSpaceAsFirstCandidateSelectionKey", genSpaceFirst)
            doc.setBool("ShiftKeyAlwaysCommitUppercaseCharacters", genShiftUppercase)
            doc.removeKey("UseUiojklStrokeKeys")
            doc.removeKey("UseNumpadStrokeKeys")
        case .cangjie:
            doc.setBool("ShouldCommitAtMaximumRadicalLength", genCommitAtMax)
            doc.setBool("UseDynamicFrequency", genDynamicFreq)
            doc.setBool("ClearReadingBufferAtCompositionError", genClearOnError)
            doc.setBool("ComposeWhileTyping", genAutoCompose)
            doc.setBool("ShiftKeyAlwaysCommitUppercaseCharacters", genShiftUppercase)
            doc.setString("UseOverrideTable", genPunctStyle)
            doc.setString("UseCharactersSupportedByEncoding", KeyKeyLocalization.normalizeCharacterSetEncoding(genCharSet))
            doc.setString("MatchOneChar", genWildcardEnabled ? "?" : "")
            doc.setString("MatchZeroOrMoreChar", genWildcardEnabled ? "*" : "")
            doc.removeKey("UseUiojklStrokeKeys")
            doc.removeKey("UseNumpadStrokeKeys")
        case .quick:
            doc.setBool("UseDynamicFrequency", genDynamicFreq)
            doc.setBool("ClearReadingBufferAtCompositionError", genClearOnError)
            doc.setBool("ComposeWhileTyping", genAutoCompose)
            doc.setBool("UseSpaceAsFirstCandidateSelectionKey", genSpaceFirst)
            doc.setBool("ShiftKeyAlwaysCommitUppercaseCharacters", genShiftUppercase)
            doc.setString("UseOverrideTable", genPunctStyle)
            doc.setString("UseCharactersSupportedByEncoding", KeyKeyLocalization.normalizeCharacterSetEncoding(genCharSet))
            doc.removeKey("UseUiojklStrokeKeys")
            doc.removeKey("UseNumpadStrokeKeys")
        case .stroke5:
            doc.setString("UseOverrideTable", genPunctStyle)
            doc.setBool("UseDynamicFrequency", genDynamicFreq)
            doc.setBool("ClearReadingBufferAtCompositionError", genClearOnError)
            doc.setBool("ComposeWhileTyping", genAutoCompose)
            doc.setBool("UseSpaceAsFirstCandidateSelectionKey", genSpaceFirst)
            doc.setBool("ShiftKeyAlwaysCommitUppercaseCharacters", genShiftUppercase)
            doc.setBool("UseUiojklStrokeKeys", genStroke5Uiojkl)
            doc.setBool("UseNumpadStrokeKeys", genStroke5Numpad)
        case .customCin:
            doc.setString("MaximumRadicalLength", "\(genMaxLen)")
            doc.setString("UseOverrideTable", genPunctStyle)
            doc.setString("UseCharactersSupportedByEncoding", KeyKeyLocalization.normalizeCharacterSetEncoding(genCharSet))
            doc.setBool("ShouldCommitAtMaximumRadicalLength", genCommitAtMax)
            doc.setBool("UseDynamicFrequency", genDynamicFreq)
            doc.setBool("ClearReadingBufferAtCompositionError", genClearOnError)
            doc.setBool("ComposeWhileTyping", genAutoCompose)
            doc.setBool("UseSpaceAsFirstCandidateSelectionKey", genSpaceFirst)
            doc.setBool("ShiftKeyAlwaysCommitUppercaseCharacters", genShiftUppercase)
            doc.setString("MatchOneChar", genMatchOne)
            doc.setString("MatchZeroOrMoreChar", genMatchMore)
            doc.removeKey("UseUiojklStrokeKeys")
            doc.removeKey("UseNumpadStrokeKeys")
        }
    }

    /// Rejects unchecking the last remaining enabled IM without marking dirty.
    public func setModuleEnabled(id: String, enabled: Bool) {
        guard let idx = moduleRows.firstIndex(where: { $0.id == id }) else { return }
        if !enabled {
            let enabledCount = moduleRows.filter { $0.enabled }.count
            if enabledCount <= 1 && moduleRows[idx].enabled {
                return
            }
        }
        guard moduleRows[idx].enabled != enabled else { return }
        moduleRows[idx].enabled = enabled
        if !enabled && primaryInputMethod == id, let firstEnabled = moduleRows.first(where: { $0.enabled }) {
            primaryInputMethod = firstEnabled.id
        }
        markDirty()
    }

    public var alphaToggleMode: String {
        if capsLockAlphanumeric { return "CapsLock" }
        if !ignoreShiftToggle { return "Shift" }
        return ""
    }

    public func setAlphaToggleMode(_ mode: String) {
        switch mode {
        case "Shift":
            setShiftToggleEnabled(true)
        case "CapsLock":
            setCapsLockAlphanumeric(true)
        default:
            if syncingShiftToggle { return }
            syncingShiftToggle = true
            defer { syncingShiftToggle = false }
            let changed = !ignoreShiftToggle || capsLockAlphanumeric || commitRawAsciiOnShiftToggle
            capsLockAlphanumeric = false
            ignoreShiftToggle = true
            commitRawAsciiOnShiftToggle = false
            if changed {
                markDirty()
            }
        }
    }

    public var shiftToggleEnabled: Bool {
        return !ignoreShiftToggle && !capsLockAlphanumeric
    }

    public func setShiftToggleEnabled(_ enabled: Bool) {
        if syncingShiftToggle { return }
        syncingShiftToggle = true
        defer { syncingShiftToggle = false }
        ignoreShiftToggle = !enabled
        if enabled && capsLockAlphanumeric {
            capsLockAlphanumeric = false
        }
        if !enabled && commitRawAsciiOnShiftToggle {
            commitRawAsciiOnShiftToggle = false
        }
        markDirty()
    }

    public func setCommitRawAsciiOnShiftToggle(_ enabled: Bool) {
        if syncingShiftToggle { return }
        syncingShiftToggle = true
        defer { syncingShiftToggle = false }
        commitRawAsciiOnShiftToggle = enabled
        if enabled {
            if capsLockAlphanumeric {
                capsLockAlphanumeric = false
            }
            if ignoreShiftToggle {
                ignoreShiftToggle = false
            }
        }
        markDirty()
    }

    public func setCapsLockAlphanumeric(_ enabled: Bool) {
        if syncingShiftToggle { return }
        syncingShiftToggle = true
        defer { syncingShiftToggle = false }
        capsLockAlphanumeric = enabled
        if enabled {
            if !ignoreShiftToggle {
                ignoreShiftToggle = true
            }
            if commitRawAsciiOnShiftToggle {
                commitRawAsciiOnShiftToggle = false
            }
        }
        markDirty()
    }

    /// Reversibly resets settings in memory to factory v1.2.1 defaults without writing to disk
    /// until the user clicks Apply or OK (so Cancel restores everything cleanly).
    /// Preserves interface language, user phrases/exclusions, snippets, custom tables, and `.cin` files.
    public func resetSettingsToDefaultsInMemory() {
        flushPendingViewActions()
        suppressDirty = true

        // General defaults (preserving uiLang & custom tables)
        primaryInputMethod = KeyKeyPlistStore.defaultPrimaryInputMethod
        initialInputMode = "Chinese"
        ignoreShiftToggle = true
        commitRawAsciiOnShiftToggle = false
        capsLockAlphanumeric = false
        toggleImCtrlBackslash = true
        simplifiedOutput = false
        associatedPhrase = false
        associatedPhraseSpacePages = false
        associatedPhraseMode = "Cantonese"
        enableEnglishTranslation = false
        reverseLookupId = ""
        oneKeyTriggerKey = ""
        chineseConverterToggleKey = ""
        repeatLastCommitTextKey = ""

        for idx in moduleRows.indices {
            let isNewYale = moduleRows[idx].id.caseInsensitiveCompare("Generic-NewYale-cin") == .orderedSame
            moduleRows[idx].enabled = !isNewYale
        }

        // SmartCantonese defaults (v1.2.1: 3 helpers ON, Space = Next Page)
        cantoScheme = "NewYale"
        cantoFuzzyLazy = KeyKeyPlistStore.defaultSmartCantoneseFuzzyLazySounds
        cantoInitialAbbrev = KeyKeyPlistStore.defaultSmartCantonesePhonologicalAbbrev
        cantoMixedAbbrev = KeyKeyPlistStore.defaultSmartCantoneseMixedAbbrev
        cantoSelKeys = "1234567890"
        cantoSpaceCommitsFirst = KeyKeyPlistStore.defaultUseSpaceAsFirstCandidate
        cantoBufferSize = 15
        cantoPunctStyle = ""
        cantoDynamicFreq = true
        cantoNumericTones = false
        cantoShowPronunciation = false
        cantoEscClears = true
        cantoShiftUppercase = true
        cantoMoveCursor = true

        // BlendedMixed & .cin generic defaults (reusing CinHelper SSOT)
        blendedCangjieGeneration = "3"
        blendedSpaceCommitsFirst = KeyKeyPlistStore.defaultUseSpaceAsFirstCandidate
        for m in genericModules {
            genericDocs[m.moduleId] = KeyKeyCinHelper.createDefaultGenericPlist(
                userDir: userDir,
                moduleId: m.moduleId,
                parsedInfo: m.isBuiltIn ? nil : m
            )
        }
        loadSelectedGenericPane()

        // Pinyin / Phonetic defaults
        pinyinSelKeys = "123456789"
        pinyinSpaceCommitsFirst = KeyKeyPlistStore.defaultUseSpaceAsFirstCandidate
        pinyinNumericTones = false
        pinyinDynamicFreq = true
        pinyinPunctStyle = ""
        pinyinCharSet = ""
        pinyinEscClears = true
        pinyinShiftUppercase = true

        smartBpmfLayout = "Standard"
        tradBpmfLayout = "Standard"
        smartSelKeys = "123456789"
        tradSelKeys = "123456789"
        smartBufferSize = 15
        smartSpaceShowsCand = true
        smartEscClears = true
        smartShiftUppercase = true
        smartMoveCursor = true
        bopomofoCorrection = false
        tradAllowNonBig5 = true

        // Appearance defaults
        horizontalCandidatePanel = false
        themeMode = "Auto"
        candidateFontSize = 14
        highlightColor = ""
        backgroundColor = ""
        textColor = ""
        showFloatingBar = true
        transparentStatusBar = false
        useFloatingInputBuffer = false
        keyboardFollowCursor = true
        showNotifyWindow = false
        playSoundOnError = true

        suppressDirty = false
        markDirty()
    }

    @discardableResult
    public func saveAll() -> Bool {
        flushPendingViewActions()
        saveErrorMessage = ""
        if selectedTableModuleId != "BlendedMixed" {
            commitActiveGenericToDoc()
        }

        generalDoc.setString("UiLanguage", uiLang)
        generalDoc.setString("PrimaryInputMethod", primaryInputMethod)
        generalDoc.setString("InitialInputMode", initialInputMode)
        let effectiveShiftEnabled = !ignoreShiftToggle && !capsLockAlphanumeric
        generalDoc.setBool("IgnoreShiftAsAlphanumericModeToggleKey", !effectiveShiftEnabled)
        generalDoc.setBool("CommitRawAsciiOnShiftToggle", effectiveShiftEnabled && commitRawAsciiOnShiftToggle)
        generalDoc.setBool("EnablesCapsLockAsAlphanumericModeToggle", capsLockAlphanumeric)
        generalDoc.setBool("ToggleInputMethodWithControlBackslash", toggleImCtrlBackslash)
        generalDoc.setString("OneKeyTriggerKey", oneKeyTriggerKey)
        generalDoc.setString("ChineseConverterToggleKey", chineseConverterToggleKey)
        generalDoc.setString("RepeatLastCommitTextKey", repeatLastCommitTextKey)
        generalDoc.setBool("EnableEnglishTranslation", enableEnglishTranslation)

        let normBlendedGen = (blendedCangjieGeneration.trimmingCharacters(in: .whitespacesAndNewlines) == "5") ? "5" : "3"
        blendedCangjieGeneration = normBlendedGen
        blendedMixedDoc.setString("CangjieGeneration", normBlendedGen)
        blendedMixedDoc.setBool("UseSpaceAsFirstCandidateSelectionKey", blendedSpaceCommitsFirst)

        let suppressed = moduleRows.filter { !$0.enabled }.map { $0.id }
        generalDoc.setArray("ModulesSuppressedFromUI", suppressed)

        var outFilters = generalDoc.getArray("ActivatedOutputFilters").filter { $0 != "ChineseCharacterConvertor-TC2SC" }
        if simplifiedOutput {
            outFilters.append("ChineseCharacterConvertor-TC2SC")
        }
        generalDoc.setArray("ActivatedOutputFilters", outFilters)

        var around: [String] = []
        if associatedPhrase { around.append("AssociatedPhrase") }
        if bopomofoCorrection { around.append("BopomofoCorrection") }
        let cleanAround = KeyKeyPlistStore.sanitizeActivatedAroundFilters(
            around,
            reverseLookupOverride: reverseLookupId
        )
        generalDoc.setArray("ActivatedAroundFilters", cleanAround)
        generalDoc.setBool("AssociatedPhraseSpacePages", associatedPhraseSpacePages)
        let normAssocMode = KeyKeyLocalization.normalizeAssociatedPhraseMode(associatedPhraseMode)
        generalDoc.setString("AssociatedPhraseMode", normAssocMode)

        generalDoc.setString("OneDimensionalCandidatePanelStyle", horizontalCandidatePanel ? "horizontal" : "vertical")
        generalDoc.setString("Win11ThemeMode", themeMode)
        let clampedFontSize = max(
            Self.candidateFontSizeRange.lowerBound,
            min(Self.candidateFontSizeRange.upperBound, candidateFontSize)
        )
        generalDoc.setString("CandidateListFontSize", "\(clampedFontSize)")
        let normHighlight = KeyKeyThemePalette.normalizeStoredCandidateColor(highlightColor)
        let normBg = KeyKeyThemePalette.normalizeStoredCandidateColor(backgroundColor)
        let normText = KeyKeyThemePalette.normalizeStoredCandidateColor(textColor)
        generalDoc.setString("HighlightColor", normHighlight)
        generalDoc.setString("CandidateWindowBackgroundColor", normBg)
        generalDoc.setString("CandidateWindowTextColor", normText)
        generalDoc.removeKey("BackgroundColor")
        generalDoc.removeKey("TextColor")
        generalDoc.setBool("ShouldShowFloatingBar", showFloatingBar)
        generalDoc.setBool("ShouldUseTransparentStatusBar", transparentStatusBar)
        generalDoc.setBool("ShouldUseFloatingInputBuffer", useFloatingInputBuffer)
        generalDoc.setBool("KeyboardFormShouldFollowCursor", keyboardFollowCursor)
        generalDoc.removeKey("ShouldKeyboardFollowCursor")
        generalDoc.setBool("ShouldUseNotifyWindow", showNotifyWindow)
        generalDoc.setBool("ShouldPlaySoundOnTypingError", playSoundOnError)

        // SmartCantonese
        cantoneseDoc.setString("RomanizationScheme", cantoScheme)
        cantoneseDoc.setBool("FuzzyLazySounds", cantoFuzzyLazy)
        cantoneseDoc.setBool("EnablePhonologicalAbbreviations", cantoInitialAbbrev)
        cantoneseDoc.setBool("EnableMixedPhonologicalAbbreviations", cantoMixedAbbrev)
        cantoneseDoc.removeKey("EnableInitialAbbreviations")
        cantoneseDoc.setString("CandidateSelectionKeys", cantoSelKeys)
        cantoneseDoc.setBool("UseSpaceAsFirstCandidateSelectionKey", cantoSpaceCommitsFirst)
        cantoneseDoc.setString("ComposingTextBufferSize", "\(cantoBufferSize)")
        cantoneseDoc.setString("UseOverrideTable", cantoPunctStyle)
        cantoneseDoc.setBool("UseDynamicFrequency", cantoDynamicFreq)
        cantoneseDoc.setBool("AllowNumericToneInput", cantoNumericTones)
        cantoneseDoc.setBool("ShowCantonesePronunciation", cantoShowPronunciation)
        cantoneseDoc.setBool("ClearComposingTextWithEsc", cantoEscClears)
        cantoneseDoc.setBool("ShiftKeyAlwaysCommitUppercaseCharacters", cantoShiftUppercase)
        cantoneseDoc.setBool("MoveCursorAfterSelection", cantoMoveCursor)

        // HanyuPinyin, SmartMandarin & TraditionalMandarin
        let trimmedPinyinSel = pinyinSelKeys.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPinyinSel = trimmedPinyinSel.count >= 4 ? trimmedPinyinSel : "123456789"
        pinyinSelKeys = cleanPinyinSel
        pinyinDoc.setString("CandidateSelectionKeys", cleanPinyinSel)
        pinyinDoc.setBool("UseSpaceAsFirstCandidateSelectionKey", pinyinSpaceCommitsFirst)
        pinyinDoc.setBool("AllowNumericToneInput", pinyinNumericTones)
        pinyinDoc.setBool("UseDynamicFrequency", pinyinDynamicFreq)
        pinyinDoc.setString("UseOverrideTable", pinyinPunctStyle)
        pinyinDoc.setString("UseCharactersSupportedByEncoding", KeyKeyLocalization.normalizeCharacterSetEncoding(pinyinCharSet))
        pinyinDoc.setBool("ClearComposingTextWithEsc", pinyinEscClears)
        pinyinDoc.setBool("ShiftKeyAlwaysCommitUppercaseCharacters", pinyinShiftUppercase)

        smartDoc.setString("KeyboardLayout", smartBpmfLayout)
        smartDoc.setString("CandidateSelectionKeys", smartSelKeys)
        smartDoc.setString("ComposingTextBufferSize", "\(smartBufferSize)")
        smartDoc.setBool("ShowCandidateListWithSpace", smartSpaceShowsCand)
        smartDoc.setBool("ClearComposingTextWithEsc", smartEscClears)
        smartDoc.setBool("ShiftKeyAlwaysCommitUppercaseCharacters", smartShiftUppercase)
        smartDoc.setBool("MoveCursorAfterSelection", smartMoveCursor)

        let trimmedTradSel = tradSelKeys.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTradSel = trimmedTradSel.count >= 4 ? trimmedTradSel : "123456789"
        tradSelKeys = cleanTradSel
        tradDoc.setString("KeyboardLayout", tradBpmfLayout)
        tradDoc.setString("CandidateSelectionKeys", cleanTradSel)
        tradDoc.setString("UseCharactersSupportedByEncoding", tradAllowNonBig5 ? "" : "BIG-5")

        do {
            try KeyKeyPlistStore.saveAtomic(path: KeyKeyPlistStore.pathForModule(userDir: userDir), doc: generalDoc)
            try KeyKeyPlistStore.saveAtomic(path: KeyKeyPlistStore.pathForModule(userDir: userDir, moduleSuffix: "SmartCantonese"), doc: cantoneseDoc)
            try KeyKeyPlistStore.saveAtomic(path: KeyKeyPlistStore.pathForModule(userDir: userDir, moduleSuffix: "BlendedMixed"), doc: blendedMixedDoc)
            try KeyKeyPlistStore.saveAtomic(path: KeyKeyPlistStore.pathForModule(userDir: userDir, moduleSuffix: "HanyuPinyin"), doc: pinyinDoc)
            try KeyKeyPlistStore.saveAtomic(path: KeyKeyPlistStore.pathForModule(userDir: userDir, moduleSuffix: "SmartMandarin"), doc: smartDoc)
            try KeyKeyPlistStore.saveAtomic(path: KeyKeyPlistStore.pathForModule(userDir: userDir, moduleSuffix: "TraditionalMandarin"), doc: tradDoc)

            for (modId, doc) in genericDocs {
                if modId.caseInsensitiveCompare("Generic-stroke5-cin") != .orderedSame {
                    doc.removeKey("UseUiojklStrokeKeys")
                    doc.removeKey("UseNumpadStrokeKeys")
                }
                try KeyKeyPlistStore.saveAtomic(path: KeyKeyPlistStore.pathForModule(userDir: userDir, moduleSuffix: modId), doc: doc)
            }

            try KeyKeyPlistStore.saveUserCannedCategoriesAtomic(userDir: userDir, categories: userCannedCategories)
            if customAssocDirty {
                try KeyKeyPlistStore.saveCustomAssociatedPhrasesAtomic(
                    userDir: userDir,
                    normalizedUtf8: customAssocText
                )
                customAssocHasFileOnDisk = !customAssocText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                customAssocDirty = false
            }
            if customEnglishDirty {
                try KeyKeyPlistStore.saveCustomEnglishTranslationAtomic(
                    userDir: userDir,
                    normalizedUtf8: customEnglishText
                )
                customEnglishHasFileOnDisk = !customEnglishText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                customEnglishDirty = false
            }
            KeyKeyPlistStore.signalConfigReload(userDir: userDir)
            suppressDirty = true
            candidateFontSize = clampedFontSize
            associatedPhraseMode = normAssocMode
            highlightColor = normHighlight
            backgroundColor = normBg
            textColor = normText
            suppressDirty = false
            isDirty = false
            return true
        } catch {
            saveErrorMessage = t(
                "無法儲存設定：\(error.localizedDescription)",
                "无法保存设置：\(error.localizedDescription)",
                "Failed to save preferences: \(error.localizedDescription)"
            )
            return false
        }
    }

    // MARK: - Custom Associated Phrases Table (`<user_dir>/CustomAssociatedPhrases.txt`, staged until Apply/OK)

    @discardableResult
    public func stageCustomAssociatedPhrases(from sourcePath: String) -> Result<KeyKeyCustomAssociatedPhrasesParsed, KeyKeyCinError> {
        let trimmedPath = sourcePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let fm = FileManager.default
        guard !trimmedPath.isEmpty, fm.fileExists(atPath: trimmedPath) else {
            let msg = t("找不到指定的自訂聯想詞檔案。", "找不到指定的自定义联想词文件。", "Selected custom associated-phrase file was not found.")
            customAssocErrorMessage = msg
            return .failure(KeyKeyCinError(msg))
        }

        if let attrs = try? fm.attributesOfItem(atPath: trimmedPath),
           let fileSize = attrs[.size] as? NSNumber,
           fileSize.int64Value > Int64(KeyKeyPlistStore.customAssociatedPhrasesMaxBytes) {
            let msg = t("檔案超過 4 MiB 上限。", "文件超过 4 MiB 上限。", "File exceeds the 4 MiB size limit.")
            customAssocErrorMessage = t("無法匯入自訂聯想詞表：", "无法导入自定义联想词表：", "Could not import custom associated-phrase table: ") + msg
            return .failure(KeyKeyCinError(msg))
        }

        let rawData: Data
        do {
            rawData = try Data(contentsOf: URL(fileURLWithPath: trimmedPath))
        } catch {
            let msg = error.localizedDescription
            customAssocErrorMessage = t("無法匯入自訂聯想詞表：", "无法导入自定义联想词表：", "Could not import custom associated-phrase table: ") + msg
            return .failure(KeyKeyCinError(msg))
        }

        let parsedResult = KeyKeyPlistStore.parseCustomAssociatedPhrasesBytes(rawData)
        switch parsedResult {
        case .success(let parsed):
            customAssocText = parsed.normalizedUtf8
            customAssocHeadCount = parsed.headCount
            customAssocTailCount = parsed.tailCount
            customAssocErrorMessage = ""
            customAssocDirty = true
            markDirty()
        case .failure(let err):
            customAssocErrorMessage = t("無法匯入自訂聯想詞表：", "无法导入自定义联想词表：", "Could not import custom associated-phrase table: ") + err.message
        }
        return parsedResult
    }

    public func resetCustomAssociatedPhrases() {
        guard canResetCustomAssociatedPhrases else { return }
        customAssocText = ""
        customAssocHeadCount = 0
        customAssocTailCount = 0
        customAssocHasFileOnDisk = false
        customAssocErrorMessage = ""
        customAssocDirty = true
        markDirty()
    }

    // MARK: - Custom English Translation Table (`<user_dir>/CustomEnglishTranslation.txt`, staged until Apply/OK)

    @discardableResult
    public func stageCustomEnglishTranslation(from sourcePath: String) -> Result<KeyKeyCustomEnglishTranslationParsed, KeyKeyCinError> {
        let trimmedPath = sourcePath.trimmingCharacters(in: .whitespacesAndNewlines)
        let fm = FileManager.default
        guard !trimmedPath.isEmpty, fm.fileExists(atPath: trimmedPath) else {
            let msg = t("找不到指定的自訂英譯詞表檔案。", "找不到指定的自定义英译词表文件。", "Selected custom English translation file was not found.")
            customEnglishErrorMessage = msg
            return .failure(KeyKeyCinError(msg))
        }

        if let attrs = try? fm.attributesOfItem(atPath: trimmedPath),
           let fileSize = attrs[.size] as? NSNumber,
           fileSize.int64Value > Int64(KeyKeyPlistStore.customEnglishTranslationMaxBytes) {
            let msg = t("檔案超過 4 MiB 上限。", "文件超过 4 MiB 上限。", "File exceeds the 4 MiB size limit.")
            customEnglishErrorMessage = t("無法匯入自訂英譯詞表：", "无法导入自定义英译词表：", "Could not import custom English translation table: ") + msg
            return .failure(KeyKeyCinError(msg))
        }

        let rawData: Data
        do {
            rawData = try Data(contentsOf: URL(fileURLWithPath: trimmedPath))
        } catch {
            let msg = error.localizedDescription
            customEnglishErrorMessage = t("無法匯入自訂英譯詞表：", "无法导入自定义英译词表：", "Could not import custom English translation table: ") + msg
            return .failure(KeyKeyCinError(msg))
        }

        let parsedResult = KeyKeyPlistStore.parseCustomEnglishTranslationBytes(rawData)
        switch parsedResult {
        case .success(let parsed):
            customEnglishText = parsed.normalizedUtf8
            customEnglishWordCount = parsed.wordCount
            customEnglishCandidateCount = parsed.candidateCount
            customEnglishErrorMessage = ""
            customEnglishDirty = true
            markDirty()
        case .failure(let err):
            customEnglishErrorMessage = t("無法匯入自訂英譯詞表：", "无法导入自定义英译词表：", "Could not import custom English translation table: ") + err.message
        }
        return parsedResult
    }

    public func resetCustomEnglishTranslation() {
        guard canResetCustomEnglishTranslation else { return }
        customEnglishText = ""
        customEnglishWordCount = 0
        customEnglishCandidateCount = 0
        customEnglishHasFileOnDisk = false
        customEnglishErrorMessage = ""
        customEnglishDirty = true
        markDirty()
    }

    // MARK: - Custom .cin Import / Remove (preserves dirty state cleanly)

    public func importCin(from path: String) -> Result<KeyKeyCinTableInfo, KeyKeyCinError> {
        let wasDirty = isDirty
        let res = KeyKeyCinHelper.installCinHeadless(userDir: userDir, sourcePath: path)
        if case .success(let info) = res {
            suppressDirty = true
            var allGen = KeyKeyCinHelper.builtInGenericModules()
            allGen.append(contentsOf: KeyKeyCinHelper.discoverInstalledGenericCins(userDir: userDir))
            genericModules = allGen
            genericDocs[info.moduleId] = KeyKeyCinHelper.loadOrCreateDefaultGenericPlist(userDir: userDir, moduleId: info.moduleId, parsedInfo: info)
            if !moduleRows.contains(where: { $0.id.caseInsensitiveCompare(info.moduleId) == .orderedSame }) {
                moduleRows.append(PreferencesModuleRow(id: info.moduleId, displayName: info.localizedName(uiLang: uiLang), enabled: true))
            } else if let idx = moduleRows.firstIndex(where: { $0.id.caseInsensitiveCompare(info.moduleId) == .orderedSame }) {
                moduleRows[idx].enabled = true
            }
            rebuildLocalizedModuleNames()
            selectedGenericId = info.moduleId
            selectedTableModuleId = info.moduleId
            loadSelectedGenericPane()
            suppressDirty = false
            isDirty = wasDirty
        }
        return res
    }

    public func removeSelectedCustomCin() {
        guard selectedTableModuleId != "BlendedMixed",
              !KeyKeyCinHelper.isBuiltInGenericModule(selectedGenericId) else { return }
        let wasDirty = isDirty
        let targetId = selectedGenericId
        if KeyKeyCinHelper.removeInstalledCin(userDir: userDir, moduleId: targetId) {
            suppressDirty = true
            genericDocs.removeValue(forKey: targetId)
            genericModules.removeAll { $0.moduleId.caseInsensitiveCompare(targetId) == .orderedSame }
            moduleRows.removeAll { $0.id.caseInsensitiveCompare(targetId) == .orderedSame }
            rebuildLocalizedModuleNames()
            selectedGenericId = genericModules.first?.moduleId ?? "Generic-NewYale-cin"
            selectedTableModuleId = "BlendedMixed"
            loadSelectedGenericPane()
            suppressDirty = false
            isDirty = wasDirty
        }
    }

    // MARK: - User Phrases (`OVIMMandarinPackage/SmartMandarinUserData.db`)

    public func refreshPhrases() {
        phrases = KeyKeyPhraseBridge.getAll(dbPath: userPhraseDbPath)
        let exclCount = max(0, KeyKeyPhraseBridge.getExclusionCount(dbPath: userPhraseDbPath))
        var excl: [KeyKeyPhraseRow] = []
        for i in 0..<exclCount {
            if let row = KeyKeyPhraseBridge.getExclusionRow(dbPath: userPhraseDbPath, index: i) {
                excl.append(row)
            }
        }
        exclusions = excl
    }

    public func autoFillReadingsForNewPhrase() {
        let text = newPhraseText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            newPhraseReading = ""
            return
        }
        var parts: [String] = []
        for ch in text {
            let s = String(ch)
            let readings: [String]
            if phraseReadingMode == "Cantonese" {
                let schemeReadings = KeyKeyPhraseBridge.getReadingsForChar(
                    sysLexiconPath: systemLexiconPath,
                    character: "@CANTO_SCHEME:\(cantoScheme):\(s)"
                )
                readings = schemeReadings.isEmpty
                    ? KeyKeyPhraseBridge.getReadingsForChar(sysLexiconPath: systemLexiconPath, character: "@CANTO:\(s)")
                    : schemeReadings
            } else if phraseReadingMode == "Pinyin" {
                readings = KeyKeyPhraseBridge.getReadingsForChar(
                    sysLexiconPath: systemLexiconPath,
                    character: "@PINYIN:\(s)"
                )
            } else {
                readings = KeyKeyPhraseBridge.getReadingsForChar(sysLexiconPath: systemLexiconPath, character: s)
            }
            if let first = readings.first, !first.isEmpty {
                parts.append(first)
            }
        }
        newPhraseReading = parts.joined(separator: " ")
    }

    private static func isRetiredCantoneseAbbrevReading(_ s: String) -> Bool {
        return s.hasPrefix("粵簡:") || s.lowercased().hasPrefix("ca:")
    }

    public func addNewPhrase() {
        let p = newPhraseText.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawReading = newPhraseReading.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty, !rawReading.isEmpty else { return }

        if Self.isRetiredCantoneseAbbrevReading(rawReading) {
            phraseStatusMessage = t("無法新增詞彙，請檢查讀音格式。", "无法新增词汇，请检查读音格式。", "Failed to add phrase. Check reading format.")
            return
        }

        let hasExplicitPrefix = rawReading.contains(":") || rawReading.contains("：")
        let tokens = rawReading.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "，" }).map(String.init)
        let finalReading: String
        if phraseReadingMode == "Cantonese" {
            if hasExplicitPrefix {
                finalReading = rawReading
            } else {
                let schemePrefix = cantoScheme.lowercased()
                finalReading = "\(schemePrefix):\(tokens.joined(separator: ","))"
            }
        } else if phraseReadingMode == "Pinyin" {
            if hasExplicitPrefix {
                finalReading = rawReading
            } else {
                finalReading = "pinyin:\(tokens.joined(separator: ","))"
            }
        } else {
            finalReading = hasExplicitPrefix ? rawReading : tokens.joined(separator: ",")
        }

        if KeyKeyPhraseBridge.addOrUpdate(dbPath: userPhraseDbPath, phrase: p, reading: finalReading) {
            newPhraseText = ""
            newPhraseReading = ""
            phraseStatusMessage = t("已新增詞彙：\(p)", "已新增词汇：\(p)", "Added phrase: \(p)")
            refreshPhrases()
            KeyKeyPlistStore.signalConfigReload(userDir: userDir)
        } else {
            phraseStatusMessage = t("無法新增詞彙，請檢查讀音格式。", "无法新增词汇，请检查读音格式。", "Failed to add phrase. Check reading format.")
        }
    }

    public func deletePhrase(_ row: KeyKeyPhraseRow) {
        if KeyKeyPhraseBridge.deletePhrase(dbPath: userPhraseDbPath, phrase: row.phrase, reading: row.reading) {
            refreshPhrases()
            KeyKeyPlistStore.signalConfigReload(userDir: userDir)
        }
    }

    @discardableResult
    public func updatePhrase(oldRow: KeyKeyPhraseRow, newReading: String) -> Bool {
        let trimmed = newReading.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            phraseStatusMessage = t("讀音不可為空。", "读音不可为空。", "Reading cannot be empty.")
            return false
        }
        if Self.isRetiredCantoneseAbbrevReading(trimmed) {
            phraseStatusMessage = t("無法更新讀音，請檢查格式。", "无法更新读音，请检查格式。", "Failed to update phrase reading. Check format.")
            return false
        }
        let candidateReading: String
        if !trimmed.contains(":") && !trimmed.contains("：") {
            let tokens = trimmed.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "，" }).map(String.init)
            if oldRow.reading.hasPrefix("拼調:") {
                candidateReading = "拼調:\(tokens.joined(separator: ","))"
            } else if oldRow.reading.hasPrefix("拼:") {
                candidateReading = "pinyin:\(tokens.joined(separator: ","))"
            } else if oldRow.reading.hasPrefix("粵") {
                candidateReading = "\(cantoScheme.lowercased()):\(tokens.joined(separator: ","))"
            } else {
                candidateReading = trimmed
            }
        } else {
            candidateReading = trimmed
        }
        let beforeReadings = Set(
            KeyKeyPhraseBridge.getAll(dbPath: userPhraseDbPath)
                .filter { $0.phrase == oldRow.phrase }
                .map { $0.reading }
        )
        // Insert/validate new reading FIRST so a rejected reading never deletes the existing phrase!
        guard KeyKeyPhraseBridge.addOrUpdate(dbPath: userPhraseDbPath, phrase: oldRow.phrase, reading: candidateReading) else {
            phraseStatusMessage = t("無法更新讀音，請檢查格式。", "无法更新读音，请检查格式。", "Failed to update phrase reading. Check format.")
            return false
        }
        let afterReadings = Set(
            KeyKeyPhraseBridge.getAll(dbPath: userPhraseDbPath)
                .filter { $0.phrase == oldRow.phrase }
                .map { $0.reading }
        )
        let addedDistinctRow = afterReadings.count > beforeReadings.count
        if oldRow.reading != candidateReading && (addedDistinctRow || (afterReadings.contains(oldRow.reading) && afterReadings.contains(candidateReading))) {
            _ = KeyKeyPhraseBridge.deletePhrase(dbPath: userPhraseDbPath, phrase: oldRow.phrase, reading: oldRow.reading)
        }
        phraseStatusMessage = t("已更新詞彙：\(oldRow.phrase)", "已更新词汇：\(oldRow.phrase)", "Updated phrase: \(oldRow.phrase)")
        refreshPhrases()
        KeyKeyPlistStore.signalConfigReload(userDir: userDir)
        return true
    }

    public func removeExclusion(_ row: KeyKeyPhraseRow) {
        if KeyKeyPhraseBridge.removeExclusion(dbPath: userPhraseDbPath, phrase: row.phrase, reading: row.reading) {
            refreshPhrases()
            KeyKeyPlistStore.signalConfigReload(userDir: userDir)
        }
    }

    // MARK: - Diagnostics & Manual Update Checker

    private func loadDiagnosticsAndDocs() {
        let rt = KeyKeyRuntime(dataDir: dataDir, userDir: userDir)
        if rt.isInitialized {
            lexiconUnavailable = false
            let mmapStr = rt.isMemoryMappedLexiconActive ? "Zero-Copy mmap Active" : "Fallback Mode"
            diagnosticsSummary = "Lexicon: \(rt.databaseVersion) (\(mmapStr)) | Unigrams: \(rt.unigramCount) | Bigrams: \(rt.bigramCount) | SQLite: \(KeyKeyRuntime.sqliteRuntimeVersion())"
            builtInCannedCategories = rt.symbolCategories().map {
                KeyKeyCannedCategory(name: $0.name, isButtonList: $0.isButtonList, items: $0.items, isBuiltIn: true)
            }
        } else {
            lexiconUnavailable = true
            diagnosticsSummary = "Lexicon unavailable (\(rt.lastError))"
            builtInCannedCategories = []
        }

        let noticesCandidates = [
            (dataDir as NSString).appendingPathComponent("THIRD_PARTY_NOTICES.md"),
            (Bundle.main.resourcePath ?? "") + "/THIRD_PARTY_NOTICES.md"
        ]
        for p in noticesCandidates {
            if let s = try? String(contentsOfFile: p, encoding: .utf8) {
                thirdPartyNoticesText = s
                break
            }
        }
        let licCandidates = [
            (dataDir as NSString).appendingPathComponent("LICENSE.txt"),
            (Bundle.main.resourcePath ?? "") + "/LICENSE.txt"
        ]
        for p in licCandidates {
            if let s = try? String(contentsOfFile: p, encoding: .utf8) {
                licenseText = s
                break
            }
        }
    }

    public func triggerManualUpdateCheck() {
        updateCoordinator.startCheck { [weak self] status in
            self?.updateStatus = status
        }
    }

    public func cancelUpdateOperation() {
        updateStatus = updateCoordinator.cancel()
    }

    public func downloadAndVerifyUpdate(_ candidate: KeyKeyReleaseCandidate) {
        updateCoordinator.startDownload(candidate: candidate) { [weak self] status in
            self?.updateStatus = status
        }
    }

    /// Explicit user action only. Never called automatically after verification,
    /// and refuses unless the current status is a verified-ready installer.
    public func openVerifiedInstaller() {
        guard case .verifiedReady = updateStatus else { return }
        if let failureStatus = updateCoordinator.openVerifiedInstaller() {
            updateStatus = failureStatus
        } else {
            // Successful handoff consumes the ready state so the UI no longer offers
            // Open Installer while the package is retained for the Installer.app grace period.
            updateStatus = .idle
        }
    }

    public func discardVerifiedInstaller() {
        updateStatus = updateCoordinator.cancel()
    }
}
