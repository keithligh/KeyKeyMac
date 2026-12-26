import SwiftUI
import AppKit

// MARK: - Helper Punctuation Picker (Preserving Custom Non-Preset `UseOverrideTable` Values)

struct PunctuationStylePicker: View {
    let store: PreferencesStore
    let selection: Binding<String>

    var body: some View {
        let current = selection.wrappedValue
        let presets = KeyKeyLocalization.punctuationStyles(lang: store.uiLang)
        let isCustom = !presets.contains(where: { $0.key == current })
        Picker(store.t("標點符號寬度：", "标点符号宽度：", "Punctuation Style:"), selection: selection) {
            ForEach(presets, id: \.key) { opt in
                Text(opt.label).tag(opt.key)
            }
            if isCustom {
                Text("\(store.t("自訂", "自定义", "Custom")): \(current)").tag(current)
            }
        }
    }
}

struct CharacterSetPicker: View {
    let store: PreferencesStore
    let selection: Binding<String>
    var defaultKey: String = "BIG5-HKSCS"

    var body: some View {
        let current = selection.wrappedValue
        let presets = KeyKeyLocalization.characterSetOptions(lang: store.uiLang, defaultKey: defaultKey)
        let isCustom = !presets.contains(where: { $0.key == current })
        Picker(store.t("輸出字元集範圍：", "输出字符集范围：", "Character Set:"), selection: selection) {
            ForEach(presets, id: \.key) { opt in
                Text(opt.label).tag(opt.key)
            }
            if isCustom {
                Text("\(store.t("自訂", "自定义", "Custom")): \(current)").tag(current)
            }
        }
    }
}

/// Shared leaf controls for AssociatedPhrase toggle, lexicon mode selector, and custom table Import/Reset.
/// Omits `@ObservedObject` per LEARNINGS.md #9 so parent tabs remain the single SwiftUI subscription owner.
struct AssociatedPhraseSettingsSection: View {
    let store: PreferencesStore
    let toggleLabel: String
    let isEnabled: Bool
    let canResetCustom: Bool
    let statusText: String
    let errorMessage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(toggleLabel, isOn: store.deferredBinding(\.associatedPhrase))

            Picker(
                store.t("聯想詞庫模式：", "联想词库模式：", "Assoc. Phrase Mode:"),
                selection: store.deferredBinding(\.associatedPhraseMode)
            ) {
                ForEach(KeyKeyLocalization.associatedPhraseModes(lang: store.uiLang), id: \.key) { opt in
                    Text(opt.label).tag(opt.key)
                }
            }
            .disabled(!isEnabled)

            HStack(spacing: 8) {
                Text(store.t("自訂聯想詞表：", "自定义联想词表：", "Custom Phrase Table:"))
                Button(store.t("匯入詞表...", "导入词表...", "Import...")) {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = []
                    panel.allowsMultipleSelection = false
                    panel.canChooseDirectories = false
                    panel.message = store.t(
                        "匯入自訂聯想詞表（支援 .txt / .tsv / .csv，UTF-8 / UTF-16 / Big5）",
                        "导入自定义联想词表（支持 .txt / .tsv / .csv，UTF-8 / UTF-16 / Big5）",
                        "Import Custom Associated Phrases Table (.txt / .tsv / .csv, UTF-8 / UTF-16 / Big5)"
                    )
                    if panel.runModal() == .OK, let url = panel.url {
                        store.deferViewAction { _ = $0.stageCustomAssociatedPhrases(from: url.path) }
                    }
                }
                .disabled(!isEnabled)

                Button(store.t("重設", "重置", "Reset")) {
                    store.deferViewAction { $0.resetCustomAssociatedPhrases() }
                }
                .disabled(!isEnabled || !canResetCustom)

                Text(statusText)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }

            if !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Shared leaf controls for global English-to-Cantonese/Traditional translation and custom table Import/Reset.
/// Omits `@ObservedObject` per LEARNINGS.md #9 so parent tabs remain the single SwiftUI subscription owner.
struct EnglishTranslationSettingsSection: View {
    let store: PreferencesStore
    let toggleLabel: String
    let canResetCustom: Bool
    let statusText: String
    let errorMessage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(toggleLabel, isOn: store.deferredBinding(\.enableEnglishTranslation))

            HStack(spacing: 8) {
                Text(store.t("自訂英譯詞表：", "自定义英译词表：", "Custom EN Table:"))
                Button(store.t("匯入詞表...", "导入词表...", "Import...")) {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = []
                    panel.allowsMultipleSelection = false
                    panel.canChooseDirectories = false
                    panel.message = store.t(
                        "匯入自訂英譯詞表（每行：英文單字 + Tab/= + 逗號分隔譯詞；支援 UTF-8 / UTF-16 / Big5）",
                        "导入自定义英译词表（每行：英文单词 + Tab/= + 逗号分隔译词；支持 UTF-8 / UTF-16 / Big5）",
                        "Import Custom English Translation Table (word<Tab or =>cand1,cand2; UTF-8 / UTF-16 / Big5)"
                    )
                    if panel.runModal() == .OK, let url = panel.url {
                        store.deferViewAction { _ = $0.stageCustomEnglishTranslation(from: url.path) }
                    }
                }

                Button(store.t("重設", "重置", "Reset")) {
                    store.deferViewAction { $0.resetCustomEnglishTranslation() }
                }
                .disabled(!canResetCustom)

                Text(statusText)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }

            if !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Tab 1: General

struct GeneralTabView: View {
    @ObservedObject var store: PreferencesStore

    private let triggerKeys = ["", "`", "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O", "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox(store.t("啟用的輸入法模組", "启用的输入法模块", "Enabled Input Methods")) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(store.moduleRows) { row in
                            Toggle(row.displayName, isOn: Binding(
                                get: { row.enabled },
                                set: { enabled in
                                    let moduleId = row.id
                                    store.deferViewAction { $0.setModuleEnabled(id: moduleId, enabled: enabled) }
                                }
                            ))
                        }
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                GroupBox(store.t("基本與模式設定", "基本与模式设置", "Mode & Language")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker(store.t("主要輸入法：", "主要输入法：", "Primary Input Method:"), selection: store.deferredBinding(\.primaryInputMethod) { st, newVal in
                            if st.newPhraseText.isEmpty && st.newPhraseReading.isEmpty {
                                st.phraseReadingMode = KeyKeyLocalization.defaultPhraseReadingMode(forPrimaryInputMethod: newVal)
                            }
                        }) {
                            ForEach(store.moduleRows.filter { $0.enabled }) { row in
                                Text(row.displayName).tag(row.id)
                            }
                        }

                        Picker(store.t("啟動預設模式：", "启动默认模式：", "Initial Input Mode:"), selection: store.deferredBinding(\.initialInputMode)) {
                            Text(store.t("中文", "中文", "Chinese")).tag("Chinese")
                            Text(store.t("英文", "英文", "English")).tag("English")
                        }

                        Picker(store.t("介面語言：", "界面语言：", "UI Language:"), selection: store.deferredBinding(\.uiLang)) {
                            Text("繁體中文").tag("zh-HK")
                            Text("简体中文").tag("zh-CN")
                            Text("English").tag("en")
                        }

                        Toggle(store.t("簡體中文輸出 (OpenCC)", "简体中文输出 (OpenCC)", "Simplified Chinese Output (OpenCC)"), isOn: store.deferredBinding(\.simplifiedOutput))

                        AssociatedPhraseSettingsSection(
                            store: store,
                            toggleLabel: store.t("啟用聯想詞 (Shift + 1..9)", "启用联想词 (Shift + 1..9)", "Enable Associated Phrases (Shift + 1..9)"),
                            isEnabled: store.associatedPhrase,
                            canResetCustom: store.canResetCustomAssociatedPhrases,
                            statusText: store.customAssociatedPhrasesStatusText,
                            errorMessage: store.customAssocErrorMessage
                        )

                        EnglishTranslationSettingsSection(
                            store: store,
                            toggleLabel: KeyKeyLocalization.englishTranslationToggleLabel(lang: store.uiLang),
                            canResetCustom: store.canResetCustomEnglishTranslation,
                            statusText: store.customEnglishTranslationStatusText,
                            errorMessage: store.customEnglishErrorMessage
                        )

                        let revOptions = store.reverseLookupOptions()
                        let isCustomRev = !store.reverseLookupId.isEmpty && !revOptions.contains(where: { $0.key == store.reverseLookupId })
                        Picker(store.t("反查編碼：", "反查编码：", "Reverse Lookup:"), selection: store.deferredBinding(\.reverseLookupId)) {
                            ForEach(revOptions, id: \.key) { opt in
                                Text(opt.label).tag(opt.key)
                            }
                            if isCustomRev {
                                Text("\(store.t("自訂", "自定义", "Custom")): \(store.reverseLookupId)").tag(store.reverseLookupId)
                            }
                        }

                        Text(KeyKeyLocalization.reverseLookupOneKeyHelperNote(lang: store.uiLang))
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                }

                GroupBox(store.t("全域快速鍵（首次安裝預設不干擾 IDE 與系統快速鍵）", "全局快捷键（首次安装默认不干扰 IDE 与系统快捷键）", "Global Shortcuts (Non-Intrusive Safe Defaults)")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(
                            store.t(
                                "使用 Shift 鍵切換中／英文（預設停用，避免干擾 PyCharm Double-Shift）",
                                "使用 Shift 键切换中／英文（默认停用，避免干扰 PyCharm Double-Shift）",
                                "Shift toggles Chinese / English (Off by default for IDE Double-Shift)"
                            ),
                            isOn: Binding(
                                get: { store.shiftToggleEnabled },
                                set: { enabled in store.deferViewAction { $0.setShiftToggleEnabled(enabled) } }
                            )
                        )

                        Toggle(
                            store.t(
                                "組字時按 Shift 送出已輸入英文字母",
                                "组字时按 Shift 送出已输入英文字母",
                                "Shift while composing outputs typed English"
                            ),
                            isOn: Binding(
                                get: { store.commitRawAsciiOnShiftToggle },
                                set: { enabled in store.deferViewAction { $0.setCommitRawAsciiOnShiftToggle(enabled) } }
                            )
                        )
                        .padding(.leading, 20)

                        Toggle(
                            store.t(
                                "使用 Caps Lock 切換中／英文（亮燈為英文模式）",
                                "使用 Caps Lock 切换中／英文（亮灯为英文模式）",
                                "Caps Lock toggles Chinese / English (LED on = English)"
                            ),
                            isOn: Binding(
                                get: { store.capsLockAlphanumeric },
                                set: { enabled in store.deferViewAction { $0.setCapsLockAlphanumeric(enabled) } }
                            )
                        )

                        Toggle(store.t("使用 Ctrl+\\ 循環切換輸入法", "使用 Ctrl+\\ 循环切换输入法", "Cycle Input Methods with Ctrl+\\"), isOn: store.deferredBinding(\.toggleImCtrlBackslash))

                        Picker(store.t("繁簡切換鍵 (Ctrl+Opt+鍵)：", "繁简切换键 (Ctrl+Opt+键)：", "Traditional/Simplified Toggle (Ctrl+Opt+Key):"), selection: store.deferredBinding(\.chineseConverterToggleKey)) {
                            Text(store.t("停用（預設）", "停用（默认）", "Disabled (Default)")).tag("")
                            ForEach(triggerKeys.filter { $0 != "" && $0 != "`" }, id: \.self) { k in
                                Text("Ctrl+Opt+\(k)").tag(k)
                            }
                        }

                        Picker(store.t("重複上次輸入 (Ctrl+Opt+鍵)：", "重复上次输入 (Ctrl+Opt+键)：", "Repeat Last Commit (Ctrl+Opt+Key):"), selection: store.deferredBinding(\.repeatLastCommitTextKey)) {
                            Text(store.t("停用（預設）", "停用（默认）", "Disabled (Default)")).tag("")
                            ForEach(triggerKeys.filter { $0 != "" && $0 != "`" }, id: \.self) { k in
                                Text("Ctrl+Opt+\(k)").tag(k)
                            }
                        }

                        Picker(store.t("一點通符號觸發鍵 (OneKey)：", "一点通符号触发键 (OneKey)：", "OneKey Trigger Key:"), selection: store.deferredBinding(\.oneKeyTriggerKey)) {
                            Text(store.t("停用（預設）", "停用（默认）", "Disabled (Default)")).tag("")
                            Text("` (Backtick)").tag("`")
                        }
                    }
                    .padding(6)
                }
            }
            .padding(14)
        }
    }
}

// MARK: - Tab 2: Cantonese (SmartCantonese — NewYale Default & Jyutping ALWAYS LAST!)

struct CantoneseTabView: View {
    @ObservedObject var store: PreferencesStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox(store.t("智慧粵語拼音方案", "智慧粤语拼音方案", "Smart Cantonese Romanization")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker(store.t("拼音方案：", "拼音方案：", "Romanization Scheme:"), selection: store.deferredBinding(\.cantoScheme)) {
                            ForEach(KeyKeyLocalization.cantoneseSchemes(lang: store.uiLang), id: \.key) { opt in
                                Text(opt.label).tag(opt.key)
                            }
                        }

                        Toggle(store.t("額外寬鬆懶音容錯 (n/l, ng/零聲母, gw/g)", "额外宽松懒音容错 (n/l, ng/零声母, gw/g)", "Extra Fuzzy Lazy-Sound Tolerance"), isOn: store.deferredBinding(\.cantoFuzzyLazy))

                        Toggle(KeyKeyLocalization.cantoneseInitialAbbrevLabel(lang: store.uiLang), isOn: store.deferredBinding(\.cantoInitialAbbrev))

                        Toggle(KeyKeyLocalization.cantoneseMixedAbbrevLabel(lang: store.uiLang), isOn: store.deferredBinding(\.cantoMixedAbbrev))

                        Toggle(store.t("允許數字 1–6 輸入聲調", "允许数字 1–6 输入声调", "Allow Numeric Tone Input (1–6)"), isOn: store.deferredBinding(\.cantoNumericTones))
                    }
                    .padding(6)
                }

                GroupBox(store.t("選字與組字行為", "选字与组字行为", "Candidate & Composition Behavior")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker(store.t("空白鍵行為：", "空格键行为：", "Space Key Behavior:"), selection: store.deferredBinding(\.cantoSpaceCommitsFirst)) {
                            Text(store.t("送出高亮 / 第一個候選字（推薦）", "送出高亮 / 第一个候选字（推荐）", "Commit Highlighted / #1 Candidate (Default)")).tag(true)
                            Text(store.t("往下翻頁（候選詞下一頁）", "往下翻页（候选词下一页）", "Next Candidate Page")).tag(false)
                        }

                        HStack {
                            Text(store.t("選字鍵：", "选字键：", "Selection Keys:"))
                            TextField("1234567890", text: store.textFieldBinding(\.cantoSelKeys))
                            .frame(width: 160)
                        }

                        Stepper(
                            value: store.deferredBinding(\.cantoBufferSize),
                            in: 5...30
                        ) {
                            Text("\(store.t("組字緩衝區長度：", "组字缓冲区长度：", "Composing Buffer Size:")) \(store.cantoBufferSize)")
                        }

                        PunctuationStylePicker(store: store, selection: store.deferredBinding(\.cantoPunctStyle))

                        Toggle(store.t("動態學習詞頻與常用字排序", "动态学习词频与常用字排序", "Use Dynamic Frequency Learning"), isOn: store.deferredBinding(\.cantoDynamicFreq))
                        Toggle(store.t("按 Esc 清除整個組字區", "按 Esc 清除整个组字区", "Clear Composing Text with Esc"), isOn: store.deferredBinding(\.cantoEscClears))
                        Toggle(store.t("按住 Shift 直接輸入大寫英文字母", "按住 Shift 直接输入大写英文字母", "Shift Always Commits Uppercase Letters"), isOn: store.deferredBinding(\.cantoShiftUppercase))
                        Toggle(store.t("選字後自動移動游標至下一詞", "选字后自动移动光标至下一词", "Move Cursor After Selection"), isOn: store.deferredBinding(\.cantoMoveCursor))
                    }
                    .padding(6)
                }
            }
            .padding(14)
        }
    }
}

// MARK: - Tab 3: Pinyin / Phonetic (HanyuPinyin, SmartMandarin & TraditionalMandarin)

struct PhoneticTabView: View {
    @ObservedObject var store: PreferencesStore

    private var layouts: [(String, String)] {
        [
            ("Standard", store.t("標準注音鍵盤 (大千)", "标准注音键盘 (大千)", "Standard (DaChien)")),
            ("ETen", store.t("倚天鍵盤", "倚天键盘", "ETen")),
            ("Hsu", store.t("許氏鍵盤", "许氏键盘", "Hsu")),
            ("ETen26", store.t("倚天 26 鍵", "倚天 26 键", "ETen 26-Key")),
            ("HanyuPinyin", store.t("漢語拼音", "汉语拼音", "Hanyu Pinyin"))
        ]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox(store.t("漢語拼音（普通話繁體）", "汉语拼音（普通话繁体）", "Hanyu Pinyin (Traditional)")) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(store.t("選字鍵：", "选字键：", "Selection Keys:"))
                            TextField("123456789", text: store.textFieldBinding(\.pinyinSelKeys))
                                .frame(width: 160)
                        }

                        PunctuationStylePicker(store: store, selection: store.deferredBinding(\.pinyinPunctStyle))
                        CharacterSetPicker(store: store, selection: store.deferredBinding(\.pinyinCharSet), defaultKey: "")

                        Toggle(
                            store.t(
                                "以數字鍵 1–5 輸入聲調（啟用後改以箭咀鍵＋Enter／空白鍵選字）",
                                "以数字键 1–5 输入声调（启用后改以方向键＋Enter／空格键选字）",
                                "Use 1–5 as tone keys (select candidates with Arrow keys + Enter/Space)"
                            ),
                            isOn: store.deferredBinding(\.pinyinNumericTones)
                        )
                        Toggle(
                            store.t("動態詞頻調整（常用詞自動排前）", "动态词频调整（常用词自动排前）", "Dynamic Word Frequency Learning"),
                            isOn: store.deferredBinding(\.pinyinDynamicFreq)
                        )
                        Toggle(
                            store.t("按 Esc 清除組字緩衝區", "按 Esc 清除组字缓冲区", "Clear Composing Buffer with Esc"),
                            isOn: store.deferredBinding(\.pinyinEscClears)
                        )
                        Toggle(
                            KeyKeyLocalization.genericShiftUppercaseLabel(lang: store.uiLang),
                            isOn: store.deferredBinding(\.pinyinShiftUppercase)
                        )

                        Text(store.t(
                            "依循《漢語拼音方案》全拼輸入（ü 打 v：nv / lv / nve / lve，隔音符號 '，預設按 Tab 即時切換聲調）。",
                            "依循《汉语拼音方案》全拼输入（ü 打 v：nv / lv / nve / lve，隔音符号 '，默认按 Tab 即时切换声调）。",
                            "Orthodox Scheme of Hanyu Pinyin full-syllable input (type v for ü: nv / lv / nve / lve, ' syllable divider, press Tab to cycle tones)."
                        ))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    }
                    .padding(6)
                }

                GroupBox(store.t("注音鍵盤排列", "注音键盘排列", "Bopomofo Keyboard Layouts")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker(store.t("好打注音鍵盤：", "好打注音键盘：", "Smart Phonetic Layout:"), selection: store.deferredBinding(\.smartBpmfLayout)) {
                            ForEach(layouts, id: \.0) { l in Text(l.1).tag(l.0) }
                        }

                        Picker(store.t("傳統注音鍵盤：", "传统注音键盘：", "Traditional Phonetic Layout:"), selection: store.deferredBinding(\.tradBpmfLayout)) {
                            ForEach(layouts, id: \.0) { l in Text(l.1).tag(l.0) }
                        }
                    }
                    .padding(6)
                }

                GroupBox(store.t("注音選字與行為", "注音选字与行为", "Bopomofo Selection & Behavior")) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(store.t("選字鍵：", "选字键：", "Selection Keys:"))
                            TextField("123456789", text: store.textFieldBinding(\.smartSelKeys))
                            .frame(width: 160)
                        }

                        Stepper(
                            value: store.deferredBinding(\.smartBufferSize),
                            in: 5...30
                        ) {
                            Text("\(store.t("組字緩衝區長度：", "组字缓冲区长度：", "Composing Buffer Size:")) \(store.smartBufferSize)")
                        }

                        Toggle(store.t("按空白鍵開啟候選字視窗", "按空格键开启候选字窗口", "Show Candidate List with Space"), isOn: store.deferredBinding(\.smartSpaceShowsCand))
                        Toggle(store.t("按 Esc 清除組字區", "按 Esc 清除组字区", "Clear Composing Text with Esc"), isOn: store.deferredBinding(\.smartEscClears))
                        Toggle(store.t("Shift 直接輸入大寫字母", "Shift 直接输入大写字母", "Shift Always Commits Uppercase"), isOn: store.deferredBinding(\.smartShiftUppercase))
                        Toggle(store.t("選字後自動移動游標", "选字后自动移动光标", "Move Cursor After Selection"), isOn: store.deferredBinding(\.smartMoveCursor))
                        Toggle(store.t("啟用注音文自動校正", "启用注音文自动校正", "Enable Bopomofo Correction"), isOn: store.deferredBinding(\.bopomofoCorrection))
                        Toggle(store.t("傳統注音允許非 Big-5 擴展字集 (Unicode)", "传统注音允许非 Big-5 扩展字集 (Unicode)", "Allow Non-Big5 Extended Unicode Characters"), isOn: store.deferredBinding(\.tradAllowNonBig5))
                    }
                    .padding(6)
                }
            }
            .padding(14)
        }
    }
}

// MARK: - Tab 4: Cangjie & Quick (Decoupled Gen 5 HK vs Gen 3)

struct CangjieSimplexTabView: View {
    @ObservedObject var store: PreferencesStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Picker(store.t("倉頡 / 速成世代：", "仓颉 / 速成世代：", "Cangjie / Quick Generation:"), selection: Binding(
                    get: { store.cjGeneration },
                    set: { newGen in
                        store.deferViewAction { $0.switchCangjieGeneration(to: newGen) }
                    }
                )) {
                    Text(store.t("第三代（經典標準）", "第三代（经典标准）", "3rd Generation (Classic)")).tag(3)
                    Text(store.t("第五代（香港標準）", "第五代（香港标准）", "5th Generation (Hong Kong)")).tag(5)
                }
                .pickerStyle(.segmented)

                GroupBox(store.cjGeneration == 5
                    ? store.t("倉頡五代（香港）", "仓颉五代（香港）", "Cangjie 5 (HK)")
                    : store.t("倉頡三代", "仓颉三代", "Cangjie 3")
                ) {
                    VStack(alignment: .leading, spacing: 7) {
                        Toggle(store.t("達最大字根數時自動送出", "达最大字根数时自动送出", "Auto-Commit at Maximum Radical Length"), isOn: store.deferredBinding(\.cjCommitAtMax))
                        Toggle(store.t("動態調整常用字排序", "动态调整常用字排序", "Use Dynamic Frequency"), isOn: store.deferredBinding(\.cjDynamicFreq))
                        Toggle(store.t("邊打邊組字（即時顯示候選字）", "边打边组字（实时显示候选字）", "Compose While Typing"), isOn: store.deferredBinding(\.cjAutoCompose))
                        Toggle(store.t("組字錯誤時清除字根", "组字错误时清除字根", "Clear Reading Buffer on Error"), isOn: store.deferredBinding(\.cjClearOnError))
                        Toggle(store.t("啟用萬用字元查詢 (? 與 *)", "启用通配符查询 (? 与 *)", "Enable Wildcard Matching (? and *)"), isOn: store.deferredBinding(\.cjWildcard))
                        Toggle(KeyKeyLocalization.genericShiftUppercaseLabel(lang: store.uiLang), isOn: store.deferredBinding(\.cjShiftUppercase))
                        PunctuationStylePicker(store: store, selection: store.deferredBinding(\.cjPunctStyle))
                        CharacterSetPicker(store: store, selection: store.deferredBinding(\.cjCharSet))
                    }
                    .padding(6)
                }

                GroupBox(store.cjGeneration == 5
                    ? store.t("速成五代（香港）", "速成五代（香港）", "Quick 5 (HK)")
                    : store.t("速成三代", "速成三代", "Quick 3")
                ) {
                    VStack(alignment: .leading, spacing: 7) {
                        Toggle(store.t("動態調整常用字排序", "动态调整常用字排序", "Use Dynamic Frequency"), isOn: store.deferredBinding(\.simplexDynamicFreq))
                        Toggle(store.t("以空白鍵選出第一個候選字", "以空格键选出第一个候选字", "Use Space as First Candidate Selection Key"), isOn: store.deferredBinding(\.simplexSpaceFirst))
                        Toggle(store.t("邊打邊組字", "边打边组字", "Compose While Typing"), isOn: store.deferredBinding(\.simplexAutoCompose))
                        Toggle(store.t("組字錯誤時清除字根", "组字错误时清除字根", "Clear Reading Buffer on Error"), isOn: store.deferredBinding(\.simplexClearOnError))
                        Toggle(KeyKeyLocalization.genericShiftUppercaseLabel(lang: store.uiLang), isOn: store.deferredBinding(\.simplexShiftUppercase))
                        PunctuationStylePicker(store: store, selection: store.deferredBinding(\.simplexPunctStyle))
                        CharacterSetPicker(store: store, selection: store.deferredBinding(\.simplexCharSet))
                        AssociatedPhraseSettingsSection(
                            store: store,
                            toggleLabel: store.t("啟用聯想詞（選字後按 Shift + 1–9 選詞）", "启用联想词（选字后按 Shift + 1–9 选词）", "Enable Associated Phrases (Shift + 1–9)"),
                            isEnabled: store.associatedPhrase,
                            canResetCustom: store.canResetCustomAssociatedPhrases,
                            statusText: store.customAssociatedPhrasesStatusText,
                            errorMessage: store.customAssocErrorMessage
                        )
                    }
                    .padding(6)
                }

                GroupBox(store.t(
                    "混合輸入（倉頡＋粵語＋英譯）",
                    "混合输入（仓颉＋粤语＋英译）",
                    "Mixed (Cangjie + Cantonese + EN)"
                )) {
                    VStack(alignment: .leading, spacing: 7) {
                        Picker(
                            store.t("混合輸入倉頡字碼：", "混合输入仓颉字码：", "Mixed Cangjie Table:"),
                            selection: store.deferredBinding(\.blendedCangjieGeneration)
                        ) {
                            Text(store.t(
                                "三代優先（預設，同時支援三代＋五代字碼）",
                                "三代优先（默认，同时支持三代＋五代字码）",
                                "Cangjie 3 Priority (Default, CJ3 + CJ5 Dual-Code)"
                            )).tag("3")
                            Text(store.t(
                                "五代優先（香港字形，同時支援五代＋三代字碼）",
                                "五代优先（香港字形，同时支持五代＋三代字码）",
                                "Cangjie 5 Priority (HK, CJ5 + CJ3 Dual-Code)"
                            )).tag("5")
                        }

                        Toggle(
                            KeyKeyLocalization.englishTranslationToggleLabel(lang: store.uiLang),
                            isOn: store.deferredBinding(\.enableEnglishTranslation)
                        )

                        Text(store.t(
                            "「混合輸入」同時支援三代＋五代倉頡字碼（附 (+字根) 餘碼提示）、粵語（沿用智慧粵語拼音方案）、英譯候選，以及直接輸入網址、電郵與數字（按 Enter 送出英文原文）；上方開關亦可讓倉頡、速成、五筆畫、智慧粵語及漢語拼音共用英譯候選。",
                            "「混合输入」同时支持三代＋五代仓颉字码（附 (+字根) 余码提示）、粤语（沿用智慧粤语拼音方案）、英译候选，以及直接输入网址、电邮与数字（按 Enter 送出英文原文）；上方开关亦可让仓颉、速成、五笔画、智慧粤语及汉语拼音共用英译候选。",
                            "Mixed mode supports simultaneous CJ3 + CJ5 Cangjie codes (with (+radical) hints), Cantonese (following your Smart Cantonese scheme), English translation, and direct URL/email/number typing (press Enter for raw English). The toggle above also enables English translation across Cangjie, Quick, 5-Stroke, Smart Cantonese, and Hanyu Pinyin."
                        ))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                }
            }
            .padding(14)
        }
    }
}

// MARK: - Tab 5: Generic `.cin` Tables (Contextual G6 One-Handed Numpad Box ABOVE THE FOLD for 5-Stroke ONLY!)

struct GenericTabView: View {
    @ObservedObject var store: PreferencesStore

    private var selectedInfo: KeyKeyCinTableInfo? {
        store.genericModules.first(where: { $0.moduleId == store.selectedGenericId })
    }

    var body: some View {
        HStack(spacing: 12) {
            // Left list of built-in + custom .cin modules
            VStack(alignment: .leading, spacing: 8) {
                List(store.genericModules, id: \.moduleId, selection: Binding<String?>(
                    get: { store.selectedGenericId },
                    set: { id in
                        guard let id else { return }
                        store.deferViewAction { $0.selectGenericModule(id) }
                    }
                )) { mod in
                    HStack {
                        Text(mod.localizedName(uiLang: store.uiLang))
                        Spacer()
                        if !mod.isBuiltIn {
                            Text(store.t("自訂", "自定义", "Custom"))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                    .tag(mod.moduleId)
                }
                .listStyle(.bordered)

                HStack {
                    Button(store.t("匯入 .cin...", "导入 .cin...", "Import .cin...")) {
                        let panel = NSOpenPanel()
                        panel.allowedContentTypes = []
                        panel.allowsMultipleSelection = false
                        panel.canChooseDirectories = false
                        panel.message = store.t("選擇 OpenVanilla .cin 輸入法表格", "选择 OpenVanilla .cin 输入法表格", "Choose an OpenVanilla .cin table")
                        if panel.runModal() == .OK, let url = panel.url {
                            switch store.importCin(from: url.path) {
                            case .success:
                                store.genericImportError = ""
                            case .failure(let err):
                                store.genericImportError = err.message
                            }
                        }
                    }
                    Button(store.t("移除", "移除", "Remove")) {
                        store.removeSelectedCustomCin()
                    }
                    .disabled(selectedInfo?.isBuiltIn ?? true)
                }
                if !store.genericImportError.isEmpty {
                    Text(store.genericImportError)
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }
            .frame(width: 220)

            // Right settings pane
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(selectedInfo?.localizedName(uiLang: store.uiLang) ?? store.selectedGenericId)
                        .font(.headline)

                    let builtInSubtitle = KeyKeyLocalization.genericBuiltInSubtitle(
                        moduleId: store.selectedGenericId,
                        lang: store.uiLang
                    )
                    if !builtInSubtitle.isEmpty {
                        Text(builtInSubtitle)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    // STRICTLY SCOPED TO `Generic-stroke5-cin` ONLY — Placed ABOVE THE FOLD!
                    if store.isSelectedGenericStroke5 {
                        Text(store.t(
                            "內建香港五筆畫表格，支援標準 hspnz、粵語順手 wsadz，以及右側字母鍵 macOS jklui（預設）或六碼／T5 uiojkl 模式與數字小鍵盤單手模式。",
                            "内置香港五笔画码表，支持标准 hspnz、粤语顺手 wsadz，以及右侧字母键 macOS jklui（默认）或六码／T5 uiojkl 模式与数字小键盘单手模式。",
                            "Built-in Hong Kong 5-Stroke table supporting hspnz, Cantonese wsadz, right-hand macOS jklui (default) or G6/T5 uiojkl mode, plus G6 one-handed Numpad mode below."
                        ))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                        GroupBox(store.t("五筆畫鍵位與小鍵盤模式", "五笔画键位与小键盘模式", "5-Stroke Keymap & Numpad Options")) {
                            VStack(alignment: .leading, spacing: 6) {
                                Toggle(
                                    store.t("右側字母鍵改用 UIOJKL 模式（六碼／T5 筆畫）", "右侧字母键改用 UIOJKL 模式（六码／T5 笔画）", "Use UIOJKL right-hand layout (G6 / T5 style)"),
                                    isOn: store.deferredBinding(\.genStroke5Uiojkl)
                                )
                                .fontWeight(.medium)

                                Text(store.t(
                                    "啟用後：U I O J K = 一 丨 丿 丶 乛 · L = * 萬用（未勾選時預設為 macOS JKLUIO：J K L U I = 一 丨 丿 丶 乛 · O = * 萬用；標準 hspnz 與 wsadz 均維持不變）。",
                                    "启用后：U I O J K = 一 丨 丿 丶 乛 · L = * 万用（未勾选时默认为 macOS JKLUIO：J K L U I = 一 丨 丿 丶 乛 · O = * 万用；标准 hspnz 与 wsadz 均维持不变）。",
                                    "When enabled: U I O J K = 一 丨 丿 丶 乛 · L = * wildcard (default unchecked uses macOS JKLUIO: J K L U I = 一 丨 丿 丶 乛 · O = * wildcard; hspnz & wsadz stay active)."
                                ))
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)

                                Divider()

                                Toggle(store.t("啟用 G6 數字鍵盤單手操作 (NumPad 78945)", "启用 G6 数字键盘单手操作 (NumPad 78945)", "Enable G6 One-Handed Numpad Stroke Keys (NumPad 78945)"), isOn: store.deferredBinding(\.genStroke5Numpad))
                                .fontWeight(.medium)

                                Text(store.t(
                                    "鍵位：7=一  8=丨  9=丿  4=丶  5=乛  6=＊萬用字元  .=刪除/解鎖  0=鎖定候選（再按 1–9 選字）  +/*=下頁  -/÷=上頁  Enter=送出。\n字母區同時支援 hspnz、wsadz，以及預設 macOS jklui+o 或上方六碼／T5 uiojkl。",
                                    "键位：7=一  8=丨  9=丿  4=丶  5=乛  6=＊通配符  .=删除/解锁  0=锁定候选（再按 1–9 选字）  +/*=下页  -/÷=上页  Enter=送出。\n字母区同时支持 hspnz、wsadz，以及默认 macOS jklui+o 或上方六码／T5 uiojkl。",
                                    "Keys: 7=一  8=丨  9=丿  4=丶  5=乛  6=＊ wildcard  .=Delete/Unlock  0=Lock list for 1–9  +/*=Next  -/÷=Prev  Enter=Commit.\nMain keyboard simultaneously supports hspnz, wsadz, and default macOS jklui+o or opt-in G6/T5 uiojkl above."
                                ))
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(6)
                        }
                    }

                    GroupBox(store.t("基本設定", "基本设置", "Basic Settings")) {
                        VStack(alignment: .leading, spacing: 8) {
                            Stepper(
                                value: store.deferredBinding(\.genMaxLen),
                                in: 1...64
                            ) {
                                Text("\(store.t("最大字根長度：", "最大字根长度：", "Maximum Radical Length:")) \(store.genMaxLen)")
                            }
                            PunctuationStylePicker(store: store, selection: store.deferredBinding(\.genPunctStyle))
                        }
                        .padding(6)
                    }

                    GroupBox(store.t("輸入與選字行為", "输入与选字行为", "Typing Behavior")) {
                        VStack(alignment: .leading, spacing: 7) {
                            Toggle(store.t("達最大字根數時自動送出", "达最大字根数时自动送出", "Auto-Commit at Maximum Radical Length"), isOn: store.deferredBinding(\.genCommitAtMax))
                            Toggle(store.t("動態常用字排序 (MRU)", "动态常用字排序 (MRU)", "Use Dynamic Frequency (MRU)"), isOn: store.deferredBinding(\.genDynamicFreq))
                            Toggle(store.t("組字錯誤時清除輸入緩衝區", "组字错误时清除输入缓冲区", "Clear Reading Buffer on Error"), isOn: store.deferredBinding(\.genClearOnError))
                            Toggle(store.t("邊打邊組字 (Compose While Typing)", "边打边组字 (Compose While Typing)", "Compose While Typing"), isOn: store.deferredBinding(\.genAutoCompose))
                            Toggle(store.t("以空白鍵選出第一個候選字", "以空格键选出第一个候选字", "Use Space as First Candidate Selection Key"), isOn: store.deferredBinding(\.genSpaceFirst))
                            Toggle(KeyKeyLocalization.genericShiftUppercaseLabel(lang: store.uiLang), isOn: store.deferredBinding(\.genShiftUppercase))
                        }
                        .padding(6)
                    }

                    GroupBox(store.t("萬用字元", "通配符", "Wildcards")) {
                        HStack(spacing: 16) {
                            HStack {
                                Text(store.t("單字萬用鍵：", "单字通配键：", "Match One:"))
                                TextField("?", text: store.textFieldBinding(\.genMatchOne, transform: { String($0.prefix(1)) }))
                                .frame(width: 44)
                            }
                            HStack {
                                Text(store.t("多字萬用鍵：", "多字通配键：", "Match Zero/More:"))
                                TextField("*", text: store.textFieldBinding(\.genMatchMore, transform: { String($0.prefix(1)) }))
                                .frame(width: 44)
                            }
                        }
                        .padding(6)
                    }
                }
                .padding(.trailing, 8)
            }
        }
        .padding(14)
    }
}
