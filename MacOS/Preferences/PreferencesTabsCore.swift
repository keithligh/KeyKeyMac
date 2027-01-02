import SwiftUI
import AppKit

// MARK: - Shared Leaf Pickers & Sections (No @ObservedObject per LEARNINGS.md #9)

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

/// Shared Space-key picker for SmartCantonese, BlendedMixed, and HanyuPinyin:
/// Next Candidate Page (`false`) is first and labelled Default per v1.2.0/v1.2.1.
struct SpaceKeyBehaviorPicker: View {
    let store: PreferencesStore
    let selection: Binding<Bool>

    var body: some View {
        Picker(store.t("空白鍵行為：", "空格键行为：", "Space Key Behavior:"), selection: selection) {
            Text(store.t("往下翻頁（多頁候選詞翻頁，預設）", "往下翻页（多页候选词翻页，默认）", "Next Candidate Page (Default)")).tag(false)
            Text(store.t("送出高亮 / 第一個候選字", "送出高亮 / 第一个候选字", "Commit Highlighted / #1 Candidate")).tag(true)
        }
    }
}

/// Single-home leaf controls for AssociatedPhrase toggle, Space paging, lexicon mode, and custom table Import/Reset.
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

            Toggle(
                store.t(
                    "按空白鍵翻頁聯想詞（多頁時翻至下一頁）",
                    "按空格键翻页联想词（多页时翻至下一页）",
                    "Space cycles associated phrase pages (multi-page)"
                ),
                isOn: store.deferredBinding(\.associatedPhraseSpacePages)
            )
            .padding(.leading, 20)
            .disabled(!isEnabled)

            Picker(
                store.t("聯想詞庫模式：", "联想词库模式：", "Assoc. Phrase Mode:"),
                selection: store.deferredBinding(\.associatedPhraseMode)
            ) {
                ForEach(KeyKeyLocalization.associatedPhraseModes(lang: store.uiLang), id: \.key) { opt in
                    Text(opt.label).tag(opt.key)
                }
            }
            .padding(.leading, 20)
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
            .padding(.leading, 20)

            Text(store.t(
                "格式：支援 .txt / .tsv / .csv（UTF-8 / UTF-16 / Big5），每行「字頭<Tab>詞尾1,詞尾2」或直接填寫詞組。",
                "格式：支持 .txt / .tsv / .csv（UTF-8 / UTF-16 / Big5），每行“字头<Tab>词尾1,词尾2”或直接填写词组。",
                "Format: .txt / .tsv / .csv (UTF-8 / UTF-16 / Big5), one 'head<Tab>tail1,tail2' or full phrase per line."
            ))
            .font(.caption2)
            .foregroundColor(.secondary)
            .padding(.leading, 20)

            if !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
        }
    }
}

/// Single-home leaf controls for global English-to-Cantonese/Traditional translation and custom table Import/Reset.
struct EnglishTranslationSettingsSection: View {
    let store: PreferencesStore
    let toggleLabel: String
    let isEnabled: Bool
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
                        "匯入自訂英譯詞表（每行：英文單字 + Tab/= + 逗號分隔譯詞；支援 .txt / .tsv / .csv）",
                        "导入自定义英译词表（每行：英文单词 + Tab/= + 逗号分隔译词；支持 .txt / .tsv / .csv）",
                        "Import Custom English Translation Table (word<Tab or =>cand1,cand2; .txt / .tsv / .csv)"
                    )
                    if panel.runModal() == .OK, let url = panel.url {
                        store.deferViewAction { _ = $0.stageCustomEnglishTranslation(from: url.path) }
                    }
                }
                .disabled(!isEnabled)

                Button(store.t("重設", "重置", "Reset")) {
                    store.deferViewAction { $0.resetCustomEnglishTranslation() }
                }
                .disabled(!isEnabled || !canResetCustom)

                Text(statusText)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(2)
            }
            .padding(.leading, 20)

            Text(store.t(
                "格式：支援 .txt / .tsv / .csv（UTF-8 / UTF-16 / Big5），每行「英文單字<Tab 或 =>譯詞1,譯詞2」。",
                "格式：支持 .txt / .tsv / .csv（UTF-8 / UTF-16 / Big5），每行“英文单词<Tab 或 =>译词1,译词2”。",
                "Format: .txt / .tsv / .csv (UTF-8 / UTF-16 / Big5), one 'word<Tab or =>cand1,cand2' entry per line."
            ))
            .font(.caption2)
            .foregroundColor(.secondary)
            .padding(.leading, 20)

            if !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundColor(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 20)
            }
        }
    }
}

// MARK: - Tab 1: General (Single Home for Language, Input Methods, Assoc Phrases, EN Translation & Shortcuts)

struct GeneralTabView: View {
    @ObservedObject var store: PreferencesStore

    private let triggerKeys = ["", "`", "A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M", "N", "O", "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z"]
    private let moduleColumns = [
        GridItem(.flexible(minimum: 220), alignment: .leading),
        GridItem(.flexible(minimum: 220), alignment: .leading)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Non-modal, non-fatal owner-only data permission warning (shown only when the
                // bounded startup/load migration found residual/unwritable entries).
                if let permissionWarning = store.userDataPermissionWarning, !permissionWarning.isEmpty {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        Text(permissionWarning)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(8)
                    .background(Color.orange.opacity(0.10))
                    .cornerRadius(6)
                    .accessibilityIdentifier("UserDataPermissionWarning")
                }

                // Promoted above the fold: Interface Language + Primary IM + Initial Mode
                GroupBox(store.t("語言與啟動模式", "语言与启动模式", "Language & Startup Mode")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker(store.t("介面語言：", "界面语言：", "Interface Language:"), selection: store.deferredBinding(\.uiLang) { st, _ in
                            st.rebuildLocalizedModuleNames()
                        }) {
                            Text("繁體中文（香港）").tag("zh-HK")
                            Text("简体中文").tag("zh-CN")
                            Text("English").tag("en")
                        }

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
                        .disabled(store.capsLockAlphanumeric)

                        if store.capsLockAlphanumeric {
                            Text(store.t(
                                "已啟用 Caps Lock 中／英切換，啟動模式會跟隨鍵盤 Caps Lock 燈號（原有預設值已保留）。",
                                "已启用 Caps Lock 中／英切换，启动模式会跟随键盘 Caps Lock 指示灯（原有默认值已保留）。",
                                "Caps Lock toggle is active: startup mode follows the Caps Lock LED (your saved preference is preserved)."
                            ))
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        }

                        Toggle(store.t("簡體中文輸出 (OpenCC)", "简体中文输出 (OpenCC)", "Simplified Chinese Output (OpenCC)"), isOn: store.deferredBinding(\.simplifiedOutput))
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Canonical 12-item built-in IM list (+ custom .cin) in compact 2-column grid
                GroupBox(store.t("啟用的輸入法模組", "启用的输入法模块", "Enabled Input Methods")) {
                    VStack(alignment: .leading, spacing: 6) {
                        LazyVGrid(columns: moduleColumns, alignment: .leading, spacing: 6) {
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
                        Text(store.t(
                            "註：「新耶魯（單字碼表）」於新安裝時預設隱藏，避免與「智慧粵語」混淆；需要逐字打碼時可隨時勾選開啟。",
                            "注：“新耶鲁（单字码表）”于新安装时默认隐藏，避免与“智慧粤语”混淆；需要逐字打码时可随时勾选开启。",
                            "Note: NewYale (Single-Char Table) is hidden by default on fresh installs to avoid confusion with Smart Cantonese. Check it anytime to enable."
                        ))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Single authoritative home for Associated Phrases, English Translation & Reverse Lookup
                GroupBox(store.t("全域輔助功能（聯想詞、英譯與反查）", "全局辅助功能（联想词、英译与反查）", "Global Input Helpers")) {
                    VStack(alignment: .leading, spacing: 10) {
                        AssociatedPhraseSettingsSection(
                            store: store,
                            toggleLabel: store.t("啟用聯想詞 (Shift + 1..9)", "启用联想词 (Shift + 1..9)", "Enable Associated Phrases (Shift + 1..9)"),
                            isEnabled: store.associatedPhrase,
                            canResetCustom: store.canResetCustomAssociatedPhrases,
                            statusText: store.customAssociatedPhrasesStatusText,
                            errorMessage: store.customAssocErrorMessage
                        )

                        Divider()

                        EnglishTranslationSettingsSection(
                            store: store,
                            toggleLabel: KeyKeyLocalization.englishTranslationToggleLabel(lang: store.uiLang),
                            isEnabled: store.enableEnglishTranslation,
                            canResetCustom: store.canResetCustomEnglishTranslation,
                            statusText: store.customEnglishTranslationStatusText,
                            errorMessage: store.customEnglishErrorMessage
                        )

                        Divider()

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
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                // Global Shortcuts: single 3-option Chinese/EN Toggle picker + Ctrl+Opt collision guard
                GroupBox(store.t("全域快速鍵（預設不干擾 IDE 與系統快速鍵）", "全局快捷键（默认不干扰 IDE 与系统快捷键）", "Global Shortcuts (Safe Non-Intrusive Defaults)")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker(store.t("中／英切換鍵：", "中／英切换键：", "Chinese/EN Toggle:"), selection: Binding(
                            get: { store.alphaToggleMode },
                            set: { mode in store.deferViewAction { $0.setAlphaToggleMode(mode) } }
                        )) {
                            Text(store.t("停用（預設，避免干擾 IDE 雙擊 Shift）", "停用（默认，避免干扰 IDE 双击 Shift）", "Disabled (Default, safe for IDE Double-Shift)")).tag("")
                            Text(store.t("按一下 Shift 切換中／英文", "按一下 Shift 切换中／英文", "Single Shift Tap Toggles Chinese / English")).tag("Shift")
                            Text(store.t("使用 Caps Lock 切換中／英文（亮燈為英文）", "使用 Caps Lock 切换中／英文（亮灯为英文）", "Caps Lock Toggles Chinese / English (LED on = EN)")).tag("CapsLock")
                        }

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
                        .disabled(store.alphaToggleMode != "Shift")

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

                        if store.hasCtrlOptShortcutCollision {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.orange)
                                Text(store.t(
                                    "「繁簡切換鍵」與「重複上次輸入」使用了相同的 Ctrl+Opt+\(store.chineseConverterToggleKey)，建議改用不同按鍵以免衝突。",
                                    "“繁简切换键”与“重复上次输入”使用了相同的 Ctrl+Opt+\(store.chineseConverterToggleKey)，建议改用不同按键以免冲突。",
                                    "Traditional/Simplified Toggle and Repeat Last Commit both use Ctrl+Opt+\(store.chineseConverterToggleKey). Choose distinct keys to avoid conflict."
                                ))
                                .font(.caption)
                                .foregroundColor(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        Picker(store.t("一點通符號觸發鍵 (OneKey)：", "一点通符号触发键 (OneKey)：", "OneKey Trigger Key:"), selection: store.deferredBinding(\.oneKeyTriggerKey)) {
                            Text(store.t("停用（預設）", "停用（默认）", "Disabled (Default)")).tag("")
                            Text("` (Backtick)").tag("`")
                        }
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(14)
        }
    }
}

// MARK: - Tab 2: Smart Cantonese (`智慧粵語設定` — NewYale Default, 3 Helpers Default ON, Space = NextPage)

struct CantoneseTabView: View {
    @ObservedObject var store: PreferencesStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                GroupBox(store.t("智慧粵語設定", "智慧粤语设置", "Smart Cantonese Settings")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Picker(store.t("拼音方案：", "拼音方案：", "Romanization Scheme:"), selection: store.deferredBinding(\.cantoScheme)) {
                            ForEach(KeyKeyLocalization.cantoneseSchemes(lang: store.uiLang), id: \.key) { opt in
                                Text(opt.label).tag(opt.key)
                            }
                        }

                        Toggle(store.t("額外寬鬆懶音容錯 (n/l, ng/零聲母, gw/g)", "额外宽松懒音容错 (n/l, ng/零声母, gw/g)", "Extra Fuzzy Lazy-Sound Tolerance (n/l, ng/zero, gw/g)"), isOn: store.deferredBinding(\.cantoFuzzyLazy))

                        Toggle(KeyKeyLocalization.cantoneseInitialAbbrevLabel(lang: store.uiLang), isOn: store.deferredBinding(\.cantoInitialAbbrev))

                        Toggle(KeyKeyLocalization.cantoneseMixedAbbrevLabel(lang: store.uiLang), isOn: store.deferredBinding(\.cantoMixedAbbrev))

                        Toggle(store.t("允許數字 1–6 輸入聲調", "允许数字 1–6 输入声调", "Allow Numeric Tone Input (1–6)"), isOn: store.deferredBinding(\.cantoNumericTones))

                        if store.cantoNumericToneOverlapsSelKeys {
                            HStack(spacing: 6) {
                                Image(systemName: "info.circle.fill")
                                    .foregroundColor(.orange)
                                Text(store.t(
                                    "提示：數字 1–6 目前同時用於選字鍵。組字時鍵入 1–6 會優先作為聲調；如欲以鍵盤選字，可按方向鍵＋Enter 或改用字母選字鍵。",
                                    "提示：数字 1–6 目前同时用于选字键。组字时键入 1–6 会优先作为声调；如欲以键盘选字，可按方向键＋Enter 或改用字母选字键。",
                                    "Tip: Digits 1–6 overlap your selection keys. While typing a syllable, 1–6 enter tones; use Arrow keys + Enter or letter selection keys to pick candidates."
                                ))
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.leading, 20)
                        }

                        Toggle(
                            store.t(
                                "候選字詞旁顯示粵拼與聲調（如 hoeng1 gong2）",
                                "候选字词旁显示粤拼与声调（如 hoeng1 gong2）",
                                "Show Cantonese Jyutping + tone next to candidates (e.g. hoeng1 gong2)"
                            ),
                            isOn: store.deferredBinding(\.cantoShowPronunciation)
                        )
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                GroupBox(store.t("選字與組字行為", "选字与组字行为", "Candidate & Composition Behavior")) {
                    VStack(alignment: .leading, spacing: 8) {
                        SpaceKeyBehaviorPicker(store: store, selection: store.deferredBinding(\.cantoSpaceCommitsFirst))

                        HStack {
                            Text(store.t("選字鍵：", "选字键：", "Selection Keys:"))
                            TextField("1234567890", text: store.textFieldBinding(\.cantoSelKeys))
                                .frame(width: 160)
                        }

                        Stepper(
                            value: store.deferredBinding(\.cantoBufferSize),
                            in: 5...30
                        ) {
                            Text("\(store.t("最長整句組字字數：", "最长整句组字字数：", "Max Sentence Length Before Auto-Commit:")) \(store.cantoBufferSize)")
                        }

                        PunctuationStylePicker(store: store, selection: store.deferredBinding(\.cantoPunctStyle))

                        Toggle(store.t("動態學習詞頻與常用字排序", "动态学习词频与常用字排序", "Use Dynamic Frequency Learning"), isOn: store.deferredBinding(\.cantoDynamicFreq))
                        Toggle(store.t("按 Esc 清除整個組字區", "按 Esc 清除整个组字区", "Clear Composing Text with Esc"), isOn: store.deferredBinding(\.cantoEscClears))
                        Toggle(store.t("按住 Shift 直接輸入大寫英文字母", "按住 Shift 直接输入大写英文字母", "Shift Always Commits Uppercase Letters"), isOn: store.deferredBinding(\.cantoShiftUppercase))
                        Toggle(store.t("句中選字後游標自動跳至下一詞", "句中选字后光标自动跳至下一词", "Advance Cursor to Next Word After Mid-Sentence Selection"), isOn: store.deferredBinding(\.cantoMoveCursor))
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack(spacing: 8) {
                    Image(systemName: "lightbulb")
                        .foregroundColor(.secondary)
                    Text(store.t(
                        "小貼士：按 Enter 送出整句，按 Space 翻頁（或依上方設定送出首選），按 Shift+1..9 選擇聯想詞。",
                        "小贴士：按 Enter 送出整句，按 Space 翻页（或依上方设置送出首选），按 Shift+1..9 选择联想词。",
                        "Tip: Press Enter to commit the sentence, Space to page (or commit #1 above), and Shift+1..9 for Associated Phrases."
                    ))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    Spacer()
                    Button(store.t("前往「一般」設定聯想詞／英譯 →", "前往“一般”设置联想词／英译 →", "Global Helpers in General →")) {
                        store.selectTab(.general)
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
                .padding(.horizontal, 4)
            }
            .padding(14)
        }
    }
}

// MARK: - Tab 3: Mixed & Tables (Unified Lossless Master-Detail for BlendedMixed + Built-In & Custom `.cin`)

struct MixedAndTablesTabView: View {
    @ObservedObject var store: PreferencesStore

    private var selectedRow: PreferencesTableModuleRow? {
        store.tableModuleRows.first(where: { $0.id == store.selectedTableModuleId })
    }

    private var selectedGenericInfo: KeyKeyCinTableInfo? {
        store.genericModules.first(where: { $0.moduleId == store.selectedGenericId })
    }

    var body: some View {
        HStack(spacing: 12) {
            // Master list: BlendedMixed + canonical built-in .cin + installed custom .cin
            VStack(alignment: .leading, spacing: 8) {
                List(store.tableModuleRows, id: \.id, selection: Binding<String?>(
                    get: { store.selectedTableModuleId },
                    set: { id in
                        guard let id else { return }
                        store.deferViewAction { $0.selectTableModule(id) }
                    }
                )) { row in
                    HStack {
                        Text(row.displayName)
                            .lineLimit(1)
                        Spacer()
                        if !row.isBuiltIn {
                            Text(store.t("自訂", "自定义", "Custom"))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                    .tag(row.id)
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
                    .disabled(selectedRow?.isBuiltIn ?? true)
                }
                if !store.genericImportError.isEmpty {
                    Text(store.genericImportError)
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }
            .frame(width: 240)

            // Contextual lossless detail pane
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(selectedRow?.displayName ?? store.selectedTableModuleId)
                        .font(.headline)

                    switch store.activeTableModuleKind {
                    case .blendedMixed:
                        blendedMixedDetail
                    case .cantoneseCin:
                        cantoneseCinDetail
                    case .cangjie:
                        cangjieDetail
                    case .quick:
                        quickDetail
                    case .stroke5:
                        stroke5Detail
                    case .customCin:
                        customCinDetail
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 6)
            }
        }
        .padding(14)
    }

    @ViewBuilder
    private var composeModeRadioPicker: some View {
        Picker(store.t("候選字顯示方式：", "候选字显示方式：", "Candidate Trigger Mode:"), selection: store.deferredBinding(\.genAutoCompose)) {
            Text(store.t("邊打邊顯示候選字（即時組字）", "边打边显示候选字（实时组字）", "Show Candidates While Typing (Live Compose)")).tag(true)
            Text(store.t("輸入完字根按空白鍵組字（經典模式）", "输入完字根按空格键组字（经典模式）", "Compose on Space After Radicals (Classic Mode)")).tag(false)
        }
        .pickerStyle(.radioGroup)
    }

    @ViewBuilder
    private var blendedMixedDetail: some View {
        Text(store.t(
            "「混合輸入」同時支援三代＋五代倉頡字碼（3–4 碼自動顯示 (+字根) 餘碼補完）、粵語（沿用智慧粵語拼音方案）、18,281 詞英譯候選，以及網址／電郵／數字直接輸入（按 Enter 送出英文原文）。",
            "“混合输入”同时支持三代＋五代仓颉字码（3–4 码自动显示 (+字根) 余码补全）、粤语（沿用智慧粤语拼音方案）、18,281 词英译候选，以及网址／电邮／数字直接输入（按 Enter 送出英文原文）。",
            "Mixed mode unites CJ3 + CJ5 dual-code Cangjie (with (+radical) prefix completions), Cantonese (following your Smart Cantonese scheme), 18,281 English translations, and seamless URL/email/number typing (Enter commits raw ASCII)."
        ))
        .font(.caption)
        .foregroundColor(.secondary)
        .fixedSize(horizontal: false, vertical: true)

        GroupBox(store.t("混合輸入設定", "混合输入设置", "Mixed Input Settings")) {
            VStack(alignment: .leading, spacing: 8) {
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

                SpaceKeyBehaviorPicker(store: store, selection: store.deferredBinding(\.blendedSpaceCommitsFirst))
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        GroupBox(store.t("相關全域設定（由「一般」分頁統一管理）", "相关全局设置（由“一般”分页统一管理）", "Global Settings Managed in General")) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(store.t("全域英譯中／粵候選：", "全局英译中／粤候选：", "Global English Translation:"))
                    Text(store.enableEnglishTranslation
                         ? store.t("已開啟", "已开启", "Enabled")
                         : store.t("未開啟（混合輸入本身仍內建英譯）", "未开启（混合输入本身仍内置英译）", "Off (Mixed mode always includes EN translation)"))
                        .foregroundColor(.secondary)
                }
                .font(.caption)

                HStack {
                    Text(store.t("聯想詞：", "联想词：", "Associated Phrases:"))
                    Text(store.associatedPhrase
                         ? store.t("已開啟", "已开启", "Enabled")
                         : store.t("未開啟", "未开启", "Off"))
                        .foregroundColor(.secondary)
                }
                .font(.caption)

                Button(store.t("前往「一般」分頁修改 →", "前往“一般”分页修改 →", "Configure in General Tab →")) {
                    store.selectTab(.general)
                }
                .buttonStyle(.link)
                .font(.caption)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var cantoneseCinDetail: some View {
        let subtitle = KeyKeyLocalization.genericBuiltInSubtitle(moduleId: store.selectedGenericId, lang: store.uiLang)
        if !subtitle.isEmpty {
            Text(subtitle)
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }

        GroupBox(store.t("輸入與選字行為", "输入与选字行为", "Typing & Selection Behavior")) {
            VStack(alignment: .leading, spacing: 8) {
                composeModeRadioPicker
                Divider()
                Toggle(store.t("動態常用字排序 (MRU)", "动态常用字排序 (MRU)", "Use Dynamic Frequency (MRU)"), isOn: store.deferredBinding(\.genDynamicFreq))
                Toggle(store.t("以空白鍵選出第一個候選字", "以空格键选出第一个候选字", "Use Space as First Candidate Selection Key"), isOn: store.deferredBinding(\.genSpaceFirst))
                Toggle(store.t("組字錯誤時清除輸入緩衝區", "组字错误时清除输入缓冲区", "Clear Reading Buffer on Error"), isOn: store.deferredBinding(\.genClearOnError))
                Toggle(KeyKeyLocalization.genericShiftUppercaseLabel(lang: store.uiLang), isOn: store.deferredBinding(\.genShiftUppercase))
                PunctuationStylePicker(store: store, selection: store.deferredBinding(\.genPunctStyle))
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var cangjieDetail: some View {
        GroupBox(store.t("倉頡輸入與組字設定", "仓颉输入与组字设置", "Cangjie Typing & Composition")) {
            VStack(alignment: .leading, spacing: 8) {
                composeModeRadioPicker
                Divider()
                Toggle(store.t("達最大字根數時自動送出", "达最大字根数时自动送出", "Auto-Commit at Maximum Radical Length"), isOn: store.deferredBinding(\.genCommitAtMax))
                Toggle(store.t("動態調整常用字排序", "动态调整常用字排序", "Use Dynamic Frequency"), isOn: store.deferredBinding(\.genDynamicFreq))
                Toggle(store.t("組字錯誤時清除字根", "组字错误时清除字根", "Clear Reading Buffer on Error"), isOn: store.deferredBinding(\.genClearOnError))
                Toggle(store.t("啟用萬用字元查詢 (? 與 *)", "启用通配符查询 (? 与 *)", "Enable Wildcard Matching (? and *)"), isOn: store.deferredBinding(\.genWildcardEnabled))
                Toggle(KeyKeyLocalization.genericShiftUppercaseLabel(lang: store.uiLang), isOn: store.deferredBinding(\.genShiftUppercase))
                PunctuationStylePicker(store: store, selection: store.deferredBinding(\.genPunctStyle))
                CharacterSetPicker(store: store, selection: store.deferredBinding(\.genCharSet), defaultKey: "BIG5-HKSCS")

                Text(store.t(
                    "註：經典倉頡在單頁候選字時維持按空白鍵直接送出，並保留原有單頁組字手感。",
                    "注：经典仓颉在单页候选字时维持按空格键直接送出，并保留原有单页组字手感。",
                    "Note: Classic Cangjie preserves single-page Space commit so traditional radical typing stays uninterrupted."
                ))
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var quickDetail: some View {
        GroupBox(store.t("速成輸入與選字設定", "速成输入与选字设置", "Quick Typing & Selection")) {
            VStack(alignment: .leading, spacing: 8) {
                composeModeRadioPicker
                Divider()
                Toggle(store.t("動態調整常用字排序", "动态调整常用字排序", "Use Dynamic Frequency"), isOn: store.deferredBinding(\.genDynamicFreq))
                Toggle(store.t("以空白鍵選出第一個候選字", "以空格键选出第一个候选字", "Use Space as First Candidate Selection Key"), isOn: store.deferredBinding(\.genSpaceFirst))
                Toggle(store.t("組字錯誤時清除字根", "组字错误时清除字根", "Clear Reading Buffer on Error"), isOn: store.deferredBinding(\.genClearOnError))
                Toggle(KeyKeyLocalization.genericShiftUppercaseLabel(lang: store.uiLang), isOn: store.deferredBinding(\.genShiftUppercase))
                PunctuationStylePicker(store: store, selection: store.deferredBinding(\.genPunctStyle))
                CharacterSetPicker(store: store, selection: store.deferredBinding(\.genCharSet), defaultKey: "BIG5-HKSCS")

                HStack {
                    Text(store.t("聯想詞設定已整合至「一般」分頁。", "联想词设置已整合至“一般”分页。", "Associated Phrases settings live in the General tab."))
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button(store.t("前往「一般」→", "前往“一般”→", "Open General →")) {
                        store.selectTab(.general)
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }
            .padding(6)
        }
    }

    @ViewBuilder
    private var stroke5Detail: some View {
        Text(store.t(
            "內建香港五筆畫表格，支援標準 hspnz、粵語順手 wsadz，以及右側字母鍵 macOS jklui（預設）或六碼／T5 uiojkl 模式與數字小鍵盤單手模式。",
            "内置香港五笔画码表，支持标准 hspnz、粤语顺手 wsadz，以及右侧字母键 macOS jklui（默认）或六码／T5 uiojkl 模式与数字小键盘单手模式。",
            "Built-in Hong Kong 5-Stroke table supporting hspnz, Cantonese wsadz, right-hand macOS jklui (default) or G6/T5 uiojkl mode, plus G6 one-handed Numpad mode below."
        ))
        .font(.caption)
        .foregroundColor(.secondary)
        .fixedSize(horizontal: false, vertical: true)

        // STRICTLY SCOPED TO `Generic-stroke5-cin` ONLY — Placed ABOVE THE FOLD!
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
                    "鍵位：7=一  8=丨  9=丿  4=丶  5=乛  6=＊萬用字元  .=刪除/解鎖  0=鎖定候選（再按 1–9 選字）  +/*=下頁  -/÷=上頁  Enter=送出。",
                    "键位：7=一  8=丨  9=丿  4=丶  5=乛  6=＊通配符  .=删除/解锁  0=锁定候选（再按 1–9 选字）  +/*=下页  -/÷=上页  Enter=送出。",
                    "Keys: 7=一  8=丨  9=丿  4=丶  5=乛  6=＊ wildcard  .=Delete/Unlock  0=Lock list for 1–9  +/*=Next  -/÷=Prev  Enter=Commit."
                ))
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
        }

        GroupBox(store.t("輸入與選字行為", "输入与选字行为", "Typing Behavior")) {
            VStack(alignment: .leading, spacing: 8) {
                composeModeRadioPicker
                Divider()
                Toggle(store.t("動態常用字排序 (MRU)", "动态常用字排序 (MRU)", "Use Dynamic Frequency (MRU)"), isOn: store.deferredBinding(\.genDynamicFreq))
                Toggle(store.t("以空白鍵選出第一個候選字", "以空格键选出第一个候选字", "Use Space as First Candidate Selection Key"), isOn: store.deferredBinding(\.genSpaceFirst))
                Toggle(store.t("組字錯誤時清除輸入緩衝區", "组字错误时清除输入缓冲区", "Clear Reading Buffer on Error"), isOn: store.deferredBinding(\.genClearOnError))
                Toggle(KeyKeyLocalization.genericShiftUppercaseLabel(lang: store.uiLang), isOn: store.deferredBinding(\.genShiftUppercase))
                PunctuationStylePicker(store: store, selection: store.deferredBinding(\.genPunctStyle))
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var customCinDetail: some View {
        if let info = selectedGenericInfo, !info.fileName.isEmpty {
            Text("\(store.t("檔案：", "文件：", "File:")) \(info.fileName) · \(info.entryCount) \(store.t("筆字碼", "条字码", "entries"))")
                .font(.caption)
                .foregroundColor(.secondary)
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
                CharacterSetPicker(store: store, selection: store.deferredBinding(\.genCharSet), defaultKey: "")
            }
            .padding(6)
        }

        GroupBox(store.t("輸入與選字行為", "输入与选字行为", "Typing Behavior")) {
            VStack(alignment: .leading, spacing: 7) {
                composeModeRadioPicker
                Divider()
                Toggle(store.t("達最大字根數時自動送出", "达最大字根数时自动送出", "Auto-Commit at Maximum Radical Length"), isOn: store.deferredBinding(\.genCommitAtMax))
                Toggle(store.t("動態常用字排序 (MRU)", "动态常用字排序 (MRU)", "Use Dynamic Frequency (MRU)"), isOn: store.deferredBinding(\.genDynamicFreq))
                Toggle(store.t("組字錯誤時清除輸入緩衝區", "组字错误时清除输入缓冲区", "Clear Reading Buffer on Error"), isOn: store.deferredBinding(\.genClearOnError))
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
                Spacer()
            }
            .padding(6)
        }
    }
}

// MARK: - Tab 4: Pinyin / Phonetic (3-Engine Segmented Switcher — Zero Scroll Clipping)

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
                Picker("", selection: store.deferredBinding(\.phoneticSubView, marksDirty: false)) {
                    Text(store.t("漢語拼音", "汉语拼音", "Hanyu Pinyin")).tag("HanyuPinyin")
                    Text(store.t("好打注音", "好打注音", "Smart Phonetic")).tag("SmartMandarin")
                    Text(store.t("傳統注音", "传统注音", "Traditional Phonetic")).tag("TraditionalMandarin")
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                switch store.phoneticSubView {
                case "SmartMandarin":
                    smartMandarinSection
                case "TraditionalMandarin":
                    traditionalMandarinSection
                default:
                    hanyuPinyinSection
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var hanyuPinyinSection: some View {
        GroupBox(store.t("漢語拼音（普通話繁體）", "汉语拼音（普通话繁体）", "Hanyu Pinyin (Traditional)")) {
            VStack(alignment: .leading, spacing: 8) {
                SpaceKeyBehaviorPicker(store: store, selection: store.deferredBinding(\.pinyinSpaceCommitsFirst))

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
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var smartMandarinSection: some View {
        GroupBox(store.t("好打注音設定", "好打注音设置", "Smart Phonetic Settings")) {
            VStack(alignment: .leading, spacing: 8) {
                Picker(store.t("注音鍵盤排列：", "注音键盘排列：", "Keyboard Layout:"), selection: store.deferredBinding(\.smartBpmfLayout)) {
                    ForEach(layouts, id: \.0) { l in Text(l.1).tag(l.0) }
                }

                HStack {
                    Text(store.t("選字鍵：", "选字键：", "Selection Keys:"))
                    TextField("123456789", text: store.textFieldBinding(\.smartSelKeys))
                        .frame(width: 160)
                }

                Stepper(
                    value: store.deferredBinding(\.smartBufferSize),
                    in: 5...30
                ) {
                    Text("\(store.t("最長整句組字字數：", "最长整句组字字数：", "Max Sentence Length Before Auto-Commit:")) \(store.smartBufferSize)")
                }

                Toggle(store.t("按空白鍵開啟候選字視窗", "按空格键开启候选字窗口", "Show Candidate List with Space"), isOn: store.deferredBinding(\.smartSpaceShowsCand))
                Toggle(store.t("按 Esc 清除組字區", "按 Esc 清除组字区", "Clear Composing Text with Esc"), isOn: store.deferredBinding(\.smartEscClears))
                Toggle(store.t("Shift 直接輸入大寫字母", "Shift 直接输入大写字母", "Shift Always Commits Uppercase"), isOn: store.deferredBinding(\.smartShiftUppercase))
                Toggle(store.t("句中選字後游標自動跳至下一詞", "句中选字后光标自动跳至下一词", "Advance Cursor After Mid-Sentence Selection"), isOn: store.deferredBinding(\.smartMoveCursor))
                Toggle(store.t("啟用注音文自動校正", "启用注音文自动校正", "Enable Bopomofo Correction"), isOn: store.deferredBinding(\.bopomofoCorrection))
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var traditionalMandarinSection: some View {
        GroupBox(store.t("傳統注音設定", "传统注音设置", "Traditional Phonetic Settings")) {
            VStack(alignment: .leading, spacing: 8) {
                Picker(store.t("注音鍵盤排列：", "注音键盘排列：", "Keyboard Layout:"), selection: store.deferredBinding(\.tradBpmfLayout)) {
                    ForEach(layouts, id: \.0) { l in Text(l.1).tag(l.0) }
                }

                HStack {
                    Text(store.t("選字鍵：", "选字键：", "Selection Keys:"))
                    TextField("123456789", text: store.textFieldBinding(\.tradSelKeys))
                        .frame(width: 160)
                }

                Toggle(store.t("允許非 Big-5 擴展字集 (Unicode)", "允许非 Big-5 扩展字集 (Unicode)", "Allow Non-Big5 Extended Unicode Characters"), isOn: store.deferredBinding(\.tradAllowNonBig5))
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
