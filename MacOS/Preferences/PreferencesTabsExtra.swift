import SwiftUI
import AppKit

// MARK: - 2-Widget Candidate Color Picker Row (Preset Dropdown + Native NSColorPanel Swatch)

struct CandidateColorPickerRow: View {
    let store: PreferencesStore
    let label: String
    let keyPath: ReferenceWritableKeyPath<PreferencesStore, String>
    let fallbackColor: NSColor

    var body: some View {
        let selection = store[keyPath: keyPath]
        let presets = KeyKeyLocalization.candidateColorPresets(lang: store.uiLang)
        let normalized = KeyKeyThemePalette.normalizeStoredCandidateColor(selection)
        let matchedPresetKey = presets.first(where: {
            !$0.key.isEmpty && $0.key.caseInsensitiveCompare(normalized) == .orderedSame
        })?.key
        let parsedColor = KeyKeyThemePalette.parseHexColor(selection)
        let pickerSelection: String = {
            if normalized.isEmpty { return "" }
            if let preset = matchedPresetKey { return preset }
            return "__custom_active__"
        }()

        HStack(spacing: 8) {
            Picker(label, selection: Binding(
                get: { pickerSelection },
                set: { newVal in
                    guard newVal != "__custom_active__" else { return }
                    store.deferViewAction { st in
                        guard st[keyPath: keyPath] != newVal else { return }
                        st[keyPath: keyPath] = newVal
                        st.markDirty()
                    }
                }
            )) {
                ForEach(presets, id: \.key) { opt in
                    Text(opt.label).tag(opt.key)
                }
                if pickerSelection == "__custom_active__" {
                    Text("\(store.t("自訂", "自定义", "Custom")) (\(normalized))").tag("__custom_active__")
                }
            }

            ColorPicker(
                "",
                selection: Binding<Color>(
                    get: { Color(nsColor: parsedColor ?? fallbackColor) },
                    set: { newColor in
                        guard let hex = KeyKeyThemePalette.formatHexColor(NSColor(newColor)) else { return }
                        store.deferViewAction { st in
                            guard st[keyPath: keyPath] != hex else { return }
                            st[keyPath: keyPath] = hex
                            st.markDirty()
                        }
                    }
                ),
                supportsOpacity: false
            )
            .labelsHidden()
        }
    }
}

// MARK: - Tab 7: Appearance & Feedback (Side-by-Side Sticky Live Preview)

struct AppearanceTabView: View {
    @ObservedObject var store: PreferencesStore

    private var previewAppearance: KeyKeyAppearanceSettings {
        var a = KeyKeyAppearanceSettings()
        a.horizontalCandidatePanel = store.horizontalCandidatePanel
        a.themeMode = store.themeMode
        a.candidateFontSize = store.candidateFontSize
        a.highlightColor = store.highlightColor
        a.backgroundColor = store.backgroundColor
        a.textColor = store.textColor
        return a
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            // Left scrollable controls
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    GroupBox(store.t("候選字視窗與主題", "候选字窗口与主题", "Candidate Window & Theme")) {
                        VStack(alignment: .leading, spacing: 8) {
                            Picker(store.t("排列方向：", "排列方向：", "Orientation:"), selection: store.deferredBinding(\.horizontalCandidatePanel)) {
                                Text(store.t("直式候選窗 (經典 KeyKey)", "竖式候选窗 (经典 KeyKey)", "Vertical (Classic KeyKey)")).tag(false)
                                Text(store.t("橫式候選窗 (現代 macOS)", "横式候选窗 (现代 macOS)", "Horizontal (Modern macOS)")).tag(true)
                            }
                            .pickerStyle(.segmented)

                            Picker(store.t("佈景主題：", "主题模式：", "Theme Mode:"), selection: store.deferredBinding(\.themeMode)) {
                                Text(store.t("跟隨 macOS 系統主題", "跟随 macOS 系统主题", "Follow macOS System Theme")).tag("Auto")
                                Text(store.t("淺色主題 (Light)", "浅色主题 (Light)", "Light")).tag("Light")
                                Text(store.t("深色主題 (Dark)", "深色主题 (Dark)", "Dark")).tag("Dark")
                                Text(store.t("經典 KeyKey 紫黑主題", "经典 KeyKey 紫黑主题", "Classic KeyKey Purple Dark")).tag("Classic")
                            }

                            Stepper(
                                value: store.deferredBinding(\.candidateFontSize),
                                in: PreferencesStore.candidateFontSizeRange
                            ) {
                                Text("\(store.t("候選字體大小：", "候选字体大小：", "Candidate Font Size:")) \(store.candidateFontSize) pt")
                            }

                            let currentPal = KeyKeyThemePalette.resolve(appearance: previewAppearance)
                            VStack(alignment: .leading, spacing: 6) {
                                CandidateColorPickerRow(
                                    store: store,
                                    label: store.t("選取反白色彩：", "选中高亮色彩：", "Text Highlight:"),
                                    keyPath: \.highlightColor,
                                    fallbackColor: currentPal.highlightBackground
                                )
                                CandidateColorPickerRow(
                                    store: store,
                                    label: store.t("候選窗背景色彩：", "候选窗背景色彩：", "Background:"),
                                    keyPath: \.backgroundColor,
                                    fallbackColor: currentPal.background
                                )
                                CandidateColorPickerRow(
                                    store: store,
                                    label: store.t("候選字文字色彩：", "候选字文字色彩：", "Text Color:"),
                                    keyPath: \.textColor,
                                    fallbackColor: currentPal.primaryText
                                )
                            }
                        }
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    GroupBox(store.t("浮動視窗與提示回饋", "浮动窗口与提示反馈", "Floating Windows & Feedback")) {
                        VStack(alignment: .leading, spacing: 7) {
                            Toggle(store.t("顯示浮動狀態列", "显示浮动状态栏", "Show Floating Status Bar"), isOn: store.deferredBinding(\.showFloatingBar))
                            Toggle(store.t("半透明浮動狀態列", "半透明浮动状态栏", "Transparent Floating Status Bar"), isOn: store.deferredBinding(\.transparentStatusBar))
                                .padding(.leading, 20)
                                .disabled(!store.showFloatingBar)
                            Toggle(store.t("使用浮動組字視窗（取代行內底線組字）", "使用浮动组字窗口（取代行内下划线组字）", "Use Floating Input Buffer Window"), isOn: store.deferredBinding(\.useFloatingInputBuffer))
                            Toggle(store.t("標點符號鍵盤跟隨游標位置", "标点符号键盘跟随光标位置", "Punctuation Keyboard Follows Cursor"), isOn: store.deferredBinding(\.keyboardFollowCursor))
                            Toggle(store.t("切換模式時顯示短暫提示視窗 (750 ms)", "切换模式时显示短暂提示窗口 (750 ms)", "Show Brief Mode-Switch Toast (750 ms)"), isOn: store.deferredBinding(\.showNotifyWindow))
                            Toggle(store.t("輸入錯誤時播放提示音", "输入错误时播放提示音", "Play Sound on Typing Error"), isOn: store.deferredBinding(\.playSoundOnError))
                        }
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.trailing, 4)
            }
            .frame(maxWidth: .infinity)

            // Right sticky Live Preview pane (always visible without scrolling)
            VStack(alignment: .leading, spacing: 10) {
                GroupBox(store.t("即時預覽", "实时预览", "Live Preview")) {
                    let pal = KeyKeyThemePalette.resolve(appearance: previewAppearance)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(KeyKeyLocalization.appearancePreviewReading)
                            .font(.system(size: CGFloat(max(11, min(22, store.candidateFontSize - 1))), weight: .medium))
                            .foregroundColor(Color(nsColor: pal.headerText))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(nsColor: pal.headerBackground))
                            .cornerRadius(6)

                        let items = KeyKeyLocalization.appearancePreviewCandidates.enumerated().map { ("\($0.offset + 1)", $0.element) }
                        if store.horizontalCandidatePanel {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(Array(items.enumerated()), id: \.offset) { idx, pair in
                                        HStack(spacing: 3) {
                                            Text(pair.0).font(.system(size: CGFloat(max(10, min(20, store.candidateFontSize - 2))), weight: .semibold))
                                            Text(pair.1).font(.system(size: CGFloat(min(22, store.candidateFontSize))))
                                        }
                                        .padding(.horizontal, 6).padding(.vertical, 3)
                                        .background(idx == 0 ? Color(nsColor: pal.highlightBackground) : Color.clear)
                                        .foregroundColor(idx == 0 ? Color(nsColor: pal.highlightText) : Color(nsColor: pal.primaryText))
                                        .cornerRadius(5)
                                    }
                                }
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(Array(items.enumerated()), id: \.offset) { idx, pair in
                                    HStack(spacing: 6) {
                                        Text(pair.0).font(.system(size: CGFloat(max(10, min(20, store.candidateFontSize - 2))), weight: .semibold))
                                        Text(pair.1).font(.system(size: CGFloat(min(24, store.candidateFontSize))))
                                        Spacer()
                                    }
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(idx == 0 ? Color(nsColor: pal.highlightBackground) : Color.clear)
                                    .foregroundColor(idx == 0 ? Color(nsColor: pal.highlightText) : Color(nsColor: pal.primaryText))
                                    .cornerRadius(5)
                                }
                            }
                        }
                    }
                    .padding(10)
                    .background(Color(nsColor: pal.background))
                    .cornerRadius(8)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: pal.border), lineWidth: 1))
                    .padding(4)
                }

                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "keyboard")
                        .foregroundColor(.secondary)
                    Text(store.t(
                        "提示：點按視窗左下角的「試打區」即可在任何分頁即時測試輸入法外觀與行為。",
                        "提示：点击窗口左下角的“试打区”即可在任何分页实时测试输入法外观与行为。",
                        "Tip: Click Sandbox in the bottom bar anytime to test live typing from any tab."
                    ))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 2)

                Spacer()
            }
            .frame(width: 268)
        }
        .padding(14)
    }
}

// MARK: - Tab 5: User Phrases (`OVIMMandarinPackage/SmartMandarinUserData.db`)

struct PhrasesTabView: View {
    @ObservedObject var store: PreferencesStore

    private var filteredPhrases: [KeyKeyPhraseRow] {
        let q = store.phraseFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return store.phrases }
        return store.phrases.filter {
            $0.phrase.localizedCaseInsensitiveContains(q) || $0.reading.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Immediate-save clarity banner + scope note
            HStack(spacing: 8) {
                Image(systemName: "bolt.circle.fill")
                    .foregroundColor(.accentColor)
                Text(store.t(
                    "即時儲存：在此分頁新增、編輯、刪除或匯入的個人詞彙會立即生效，無須再按「套用」或「確定」。",
                    "即时保存：在此分页新增、编辑、删除或导入的个人词汇会立即生效，无须再按“应用”或“确定”。",
                    "Immediate Save: Adding, editing, deleting, or importing phrases takes effect right away without clicking Apply or OK."
                ))
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.accentColor.opacity(0.08))
            .cornerRadius(6)

            Text(KeyKeyLocalization.phraseScopeNote(lang: store.uiLang))
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            // Search + Selection-Aware Top Action Toolbar
            HStack(spacing: 8) {
                TextField(store.t("搜尋詞彙或讀音...", "搜索词汇或读音...", "Filter phrases or readings..."), text: store.textFieldBinding(\.phraseFilter, marksDirty: false))
                Text("\(store.t("共", "共", "Total")) \(filteredPhrases.count)")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Button(store.t("編輯...", "编辑...", "Edit...")) {
                    if let sel = store.selectedPhrase {
                        store.editingPhraseRow = sel
                        store.editReadingDraft = sel.reading
                    }
                }
                .disabled(store.selectedPhrase == nil)

                Button(store.t("刪除", "删除", "Delete")) {
                    if let sel = store.selectedPhrase {
                        store.deletePhrase(sel)
                        store.selectedPhrase = nil
                    }
                }
                .disabled(store.selectedPhrase == nil)

                Button(store.t("已排除 (\(store.exclusions.count))", "已排除 (\(store.exclusions.count))", "Exclusions (\(store.exclusions.count))")) {
                    store.showExclusionsSheet = true
                }

                Button(store.t("匯入...", "导入...", "Import...")) {
                    let panel = NSOpenPanel()
                    if panel.runModal() == .OK, let url = panel.url {
                        let added = KeyKeyPhraseBridge.importFile(dbPath: store.userPhraseDbPath, filePath: url.path)
                        store.phraseStatusMessage = store.t("已匯入 \(added) 筆詞彙", "已导入 \(added) 条词汇", "Imported \(added) phrases")
                        store.refreshPhrases()
                        KeyKeyPlistStore.signalConfigReload(userDir: store.userDir)
                    }
                }

                Button(store.t("匯出...", "导出...", "Export...")) {
                    let panel = NSSavePanel()
                    panel.nameFieldStringValue = "KeyKeyUserPhrases.txt"
                    if panel.runModal() == .OK, let url = panel.url {
                        let exported = KeyKeyPhraseBridge.exportFile(dbPath: store.userPhraseDbPath, filePath: url.path)
                        store.phraseStatusMessage = store.t("已匯出 \(exported) 筆詞彙", "已导出 \(exported) 条词汇", "Exported \(exported) phrases")
                    }
                }
            }

            List(filteredPhrases, selection: Binding(
                get: { store.selectedPhrase?.id },
                set: { id in
                    let snapshot = filteredPhrases
                    store.deferViewAction { st in
                        guard st.selectedPhrase?.id != id else { return }
                        st.selectedPhrase = snapshot.first(where: { $0.id == id })
                    }
                }
            )) { row in
                HStack {
                    Text(row.phrase).fontWeight(.medium).frame(width: 160, alignment: .leading)
                    Text(row.reading).foregroundColor(.secondary)
                    Spacer()
                }
                .tag(row.id)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    store.editingPhraseRow = row
                    store.editReadingDraft = row.reading
                }
            }
            .listStyle(.bordered)

            // Add new phrase bar with live reading auto-fill
            GroupBox(store.t("新增個人詞彙", "新增个人词汇", "Add User Phrase")) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Picker(store.t("讀音模式：", "读音模式：", "Mode:"), selection: store.deferredBinding(\.phraseReadingMode, marksDirty: false) { st, _ in
                            st.autoFillReadingsForNewPhrase()
                        }) {
                            Text(store.t("粵語 (\(store.cantoScheme))", "粤语 (\(store.cantoScheme))", "Cantonese (\(store.cantoScheme))")).tag("Cantonese")
                            Text(store.t("漢語拼音", "汉语拼音", "Hanyu Pinyin")).tag("Pinyin")
                            Text(store.t("注音", "注音", "Phonetic")).tag("Phonetic")
                        }
                        .frame(width: 240)

                        TextField(store.t("詞彙（如：真係）", "词汇（如：真係）", "Phrase (e.g. 真係)"), text: store.textFieldBinding(\.newPhraseText, marksDirty: false) { st, _ in
                            st.autoFillReadingsForNewPhrase()
                        })

                        TextField(store.t("讀音（自動填入或手動修改）", "读音（自动填入或手动修改）", "Reading (auto-filled or edit)"), text: store.textFieldBinding(\.newPhraseReading, marksDirty: false))

                        Button(store.t("新增", "新增", "Add")) {
                            store.addNewPhrase()
                        }
                        .disabled(store.newPhraseText.trimmingCharacters(in: .whitespaces).isEmpty)
                    }

                    if !store.phraseStatusMessage.isEmpty {
                        Text(store.phraseStatusMessage).font(.caption).foregroundColor(.secondary)
                    }
                }
                .padding(6)
            }
        }
        .padding(14)
        .sheet(item: $store.editingPhraseRow) { row in
            VStack(alignment: .leading, spacing: 12) {
                Text("\(store.t("編輯詞彙讀音：", "编辑词汇读音：", "Edit Phrase Reading:")) \(row.phrase)")
                    .font(.headline)
                TextField(store.t("讀音（保留 粵: / 粵調: / 粵耶: / 拼: 或注音）", "读音（保留 粵: / 粵调: / 粵耶: / 拼: 或注音）", "Reading (e.g. 粵: / 粵調: / 粵耶: / 拼: or Bopomofo)"), text: store.textFieldBinding(\.editReadingDraft, marksDirty: false))
                    .frame(width: 340)
                HStack {
                    Spacer()
                    Button(store.t("取消", "取消", "Cancel")) { store.editingPhraseRow = nil }
                    Button(store.t("儲存", "保存", "Save")) {
                        if store.updatePhrase(oldRow: row, newReading: store.editReadingDraft) {
                            store.editingPhraseRow = nil
                        }
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(18)
        }
        .sheet(isPresented: $store.showExclusionsSheet) {
            VStack(alignment: .leading, spacing: 10) {
                Text(store.t("已排除的候選詞彙", "已排除的候选词汇", "Excluded Phrases"))
                    .font(.headline)
                List(store.exclusions) { row in
                    HStack {
                        Text(row.phrase).fontWeight(.medium)
                        Text(row.reading).foregroundColor(.secondary)
                        Spacer()
                        Button(store.t("恢復", "恢复", "Restore")) {
                            store.removeExclusion(row)
                        }
                    }
                }
                .frame(width: 440, height: 240)
                HStack {
                    Spacer()
                    Button(store.t("關閉", "关闭", "Close")) { store.showExclusionsSheet = false }
                }
            }
            .padding(16)
        }
    }
}

// MARK: - Tab 6: Custom Symbols & Canned Snippets (`UserCannedMessages.plist`)

struct SnippetsTabView: View {
    @ObservedObject var store: PreferencesStore

    private var allCategories: [KeyKeyCannedCategory] {
        store.userCannedCategories + store.builtInCannedCategories
    }

    private var activeCategory: KeyKeyCannedCategory? {
        guard store.selectedSnippetIndex >= 0 && store.selectedSnippetIndex < allCategories.count else { return nil }
        return allCategories[store.selectedSnippetIndex]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.lexiconUnavailable {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                    Text(store.t(
                        "找不到系統詞庫（KeyKeyLexicon.klm），因此未能載入內建符號分類；您仍可照常建立與編輯下方的自訂分類。",
                        "找不到系统词库（KeyKeyLexicon.klm），因此未能加载内置符号分类；您仍可照常创建与编辑下方的自定义分类。",
                        "System lexicon (KeyKeyLexicon.klm) was not found, so built-in symbol categories are unavailable. You can still create and edit custom categories below."
                    ))
                    .font(.caption)
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.10))
                .cornerRadius(6)
            }

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(store.t("分類清單", "分类清单", "Categories")).font(.headline)
                    List(Array(allCategories.enumerated()), id: \.offset, selection: Binding<Int?>(
                        get: { store.selectedSnippetIndex },
                        set: { v in
                            guard let v else { return }
                            store.deferViewAction { st in
                                guard v != st.selectedSnippetIndex else { return }
                                st.selectedSnippetIndex = v
                                st.selectedSnippetItemIdx = nil
                            }
                        }
                    )) { idx, cat in
                        HStack {
                            Text(cat.name)
                            Spacer()
                            if cat.isBuiltIn {
                                Text(store.t("內建", "内置", "Built-in")).font(.caption2).foregroundColor(.secondary)
                            }
                        }
                        .tag(idx)
                    }
                    .listStyle(.bordered)

                    HStack {
                        TextField(store.t("新增自訂分類...", "新增自定义分类...", "New category..."), text: store.textFieldBinding(\.newSnippetCategoryName, marksDirty: false))
                        Button("+") {
                            let name = store.newSnippetCategoryName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !name.isEmpty else { return }
                            store.userCannedCategories.append(KeyKeyCannedCategory(name: name, isButtonList: false, items: [], isBuiltIn: false))
                            store.selectedSnippetIndex = store.userCannedCategories.count - 1
                            store.newSnippetCategoryName = ""
                            store.markDirty()
                        }
                        Button("-") {
                            guard let cat = activeCategory, !cat.isBuiltIn, store.selectedSnippetIndex < store.userCannedCategories.count else { return }
                            store.userCannedCategories.remove(at: store.selectedSnippetIndex)
                            store.selectedSnippetIndex = max(0, store.selectedSnippetIndex - 1)
                            store.markDirty()
                        }
                        .disabled(activeCategory?.isBuiltIn ?? true)
                    }
                }
                .frame(width: 230)

                VStack(alignment: .leading, spacing: 8) {
                    if let cat = activeCategory {
                        HStack {
                            Text(cat.name).font(.headline)
                            Spacer()
                            Toggle(store.t("符號按鈕格線顯示", "符号按钮网格显示", "Symbol Button Grid"), isOn: Binding(
                                get: { cat.isButtonList },
                                set: { val in
                                    guard !cat.isBuiltIn else { return }
                                    let idx = store.selectedSnippetIndex
                                    store.deferViewAction { st in
                                        guard idx < st.userCannedCategories.count,
                                              st.userCannedCategories[idx].isButtonList != val else { return }
                                        st.userCannedCategories[idx].isButtonList = val
                                        st.markDirty()
                                    }
                                }
                            ))
                            .disabled(cat.isBuiltIn)
                        }

                        if cat.isBuiltIn {
                            HStack(spacing: 6) {
                                Image(systemName: "lock.fill")
                                    .foregroundColor(.secondary)
                                Text(store.t(
                                    "此為內建符號分類（唯讀）。如需新增常用語句或自訂符號，請在左側下方輸入名稱並按「+」建立自訂分類。",
                                    "此为内置符号分类（只读）。如需新增常用语句或自定义符号，请在左侧下方输入名称并按“+”创建自定义分类。",
                                    "Built-in category (read-only). To add your own snippets or symbols, type a name on the bottom-left and click '+' to create a custom category."
                                ))
                                .font(.caption)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(nsColor: .controlBackgroundColor))
                            .cornerRadius(6)
                        }

                        List(Array(cat.items.enumerated()), id: \.offset, selection: store.deferredBinding(\.selectedSnippetItemIdx, marksDirty: false)) { idx, item in
                            Text(item).tag(idx)
                        }
                        .listStyle(.bordered)

                        if !cat.isBuiltIn {
                            HStack {
                                TextField(store.t("新增符號或罐頭訊息...", "新增符号或罐头讯息...", "New symbol or snippet..."), text: store.textFieldBinding(\.newSnippetItemText, marksDirty: false))
                                Button(store.t("加入", "加入", "Add")) {
                                    let txt = store.newSnippetItemText.trimmingCharacters(in: .whitespacesAndNewlines)
                                    guard !txt.isEmpty, store.selectedSnippetIndex < store.userCannedCategories.count else { return }
                                    store.userCannedCategories[store.selectedSnippetIndex].items.append(txt)
                                    store.newSnippetItemText = ""
                                    store.markDirty()
                                }
                                Button(store.t("刪除", "删除", "Delete")) {
                                    guard let idx = store.selectedSnippetItemIdx, store.selectedSnippetIndex < store.userCannedCategories.count,
                                          idx < store.userCannedCategories[store.selectedSnippetIndex].items.count else { return }
                                    store.userCannedCategories[store.selectedSnippetIndex].items.remove(at: idx)
                                    store.selectedSnippetItemIdx = nil
                                    store.markDirty()
                                }
                                .disabled(store.selectedSnippetItemIdx == nil)
                                Button("↑") {
                                    guard let idx = store.selectedSnippetItemIdx, idx > 0, store.selectedSnippetIndex < store.userCannedCategories.count else { return }
                                    store.userCannedCategories[store.selectedSnippetIndex].items.swapAt(idx, idx - 1)
                                    store.selectedSnippetItemIdx = idx - 1
                                    store.markDirty()
                                }
                                .disabled((store.selectedSnippetItemIdx ?? 0) <= 0)
                                Button("↓") {
                                    guard let idx = store.selectedSnippetItemIdx, store.selectedSnippetIndex < store.userCannedCategories.count,
                                          idx + 1 < store.userCannedCategories[store.selectedSnippetIndex].items.count else { return }
                                    store.userCannedCategories[store.selectedSnippetIndex].items.swapAt(idx, idx + 1)
                                    store.selectedSnippetItemIdx = idx + 1
                                    store.markDirty()
                                }
                                .disabled(store.selectedSnippetItemIdx == nil || (store.selectedSnippetItemIdx! + 1 >= cat.items.count))
                            }
                        }
                    } else {
                        Text(store.t(
                            "尚無可顯示的分類。請於左側下方輸入名稱並按「+」建立您的第一個常用文字分類。",
                            "尚无显示的分类。请于左侧下方输入名称并按“+”创建您的第一个常用文字分类。",
                            "No categories available yet. Type a name on the bottom-left and click '+' to create your first custom snippet category."
                        ))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        Spacer()
                    }
                }
            }
        }
        .padding(14)
    }
}

// MARK: - Tab 8: About, Third-Party Notices & Manual SHA-256-Verified Updates

struct AboutTabView: View {
    @ObservedObject var store: PreferencesStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 16) {
                    Image(nsImage: KeyKeyIconRenderer.renderAppEmblem(size: 64))
                        .resizable()
                        .frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("KeyKey  \(KeyKeyLocalization.appVersion)")
                            .font(.title2).fontWeight(.bold)
                            .foregroundColor(Color(nsColor: NSColor(name: nil) { appearance in
                                let best = appearance.bestMatch(from: [.darkAqua, .aqua])
                                return best == .darkAqua
                                    ? NSColor(srgbRed: 192.0 / 255.0, green: 132.0 / 255.0, blue: 252.0 / 255.0, alpha: 1.0)
                                    : NSColor(srgbRed: 88.0 / 255.0, green: 28.0 / 255.0, blue: 135.0 / 255.0, alpha: 1.0)
                            }))
                        Text(store.t(
                            "粵語優先、齊備全套繁體中文輸入法，承襲經典 KeyKey 的流暢體驗。",
                            "粤语优先、齐备全套繁体中文输入法，承袭经典 KeyKey 的流畅体验。",
                            "Cantonese-first Traditional Chinese IME suite, carrying forward classic KeyKey."
                        ))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        HStack(spacing: 4) {
                            Text(store.t("KeyKeyMac 由 Keith Li 創作，歡迎於", "KeyKeyMac 由 Keith Li 创作，欢迎在", "KeyKeyMac created by Keith Li, follow me on"))
                                .font(.caption)
                            Link("LinkedIn", destination: URL(string: KeyKeyLocalization.authorLinkedInURL)!)
                                .font(.caption)
                            Text(store.t("或", "或", "or"))
                                .font(.caption)
                            Link("keithli.com", destination: URL(string: KeyKeyLocalization.authorWebsiteURL)!)
                                .font(.caption)
                            if !KeyKeyLocalization.isEnglish(store.uiLang) {
                                Text(store.t("追蹤我", "关注我", ""))
                                    .font(.caption)
                            }
                        }
                        if let channel = KeyKeyUpdateChannel.configured,
                           let releasesURL = channel.pageURL {
                            Link(
                                store.t(
                                    "GitHub 專案首頁與最新版本 (github.com/\(channel.owner)/\(channel.repo)/releases)",
                                    "GitHub 项目主页与最新版本 (github.com/\(channel.owner)/\(channel.repo)/releases)",
                                    "GitHub Project & Latest Releases (github.com/\(channel.owner)/\(channel.repo)/releases)"
                                ),
                                destination: releasesURL
                            )
                            .font(.caption)
                        }
                    }
                }

                GroupBox(store.t("核心引擎狀態（離線零聯網輸入法）", "核心引擎状态（离线零联网输入法）", "Engine Diagnostics (Offline Privacy-First IME)")) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(store.diagnosticsSummary)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                        Text("User Data: \(store.userDir)")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundColor(.secondary)
                            .textSelection(.enabled)
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                GroupBox(store.t("手動檢查更新（專案簽署真實性 + SHA-256 校驗）", "手动检查更新（项目签名真实性 + SHA-256 校验）", "Manual Software Update (Project-Signature Authenticity + SHA-256 Verification)")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(store.t(
                            "輸入法核心程序完全不聯網；僅在您手動操作時，由此偏好設定程式向建置時設定的 GitHub 發佈通道檢查更新。專案簽署模式會先向同一通道下載並以內建 Ed25519 公鑰驗證 KeyKeyMac-UpdateAuth.json，嚴格核對通道、標籤、版本、安裝檔名稱、SHA256SUMS.txt、API 摘要與 SHA-256 後才暫存，並在您明確點擊「開啟安裝檔」前絕不開啟。未設定專案公鑰的版本（unsigned-unkeyed）會誠實拒絕下載與開啟，不會退回只靠校驗碼。",
                            "输入法核心程序完全不联网；仅在您手动操作时，由此偏好设置程序向构建时设定的 GitHub 发布通道检查更新。项目签名模式会先向同一通道下载并以内置 Ed25519 公钥验证 KeyKeyMac-UpdateAuth.json，严格核对通道、标签、版本、安装包名称、SHA256SUMS.txt、API 摘要与 SHA-256 后才暂存，并在您明确点击“打开安装文件”前绝不打开。未设置项目公钥的版本（unsigned-unkeyed）会诚实拒绝下载与打开，不会退回只靠校验码。",
                            "The IME server never connects to the internet. Update checks run only when you click below against the build-time configured GitHub release channel. Project-signed builds first download and verify KeyKeyMac-UpdateAuth.json with the pinned Ed25519 project key and enforce channel, tag, version, installer asset, SHA256SUMS.txt, API digest, and SHA-256 bindings before staging; the installer is never opened until you explicitly click Open Installer. Unsigned/unkeyed builds refuse download and opening honestly instead of falling back to checksum-only trust."
                        ))
                        .font(.caption)
                        .foregroundColor(.secondary)

                        updateStatusView

                        HStack {
                            if case .checking = store.updateStatus {
                                Button(store.t("取消", "取消", "Cancel")) { store.cancelUpdateOperation() }
                            } else if case .downloading = store.updateStatus {
                                Button(store.t("取消下載", "取消下载", "Cancel Download")) { store.cancelUpdateOperation() }
                            } else {
                                Button(store.t("立即檢查更新", "立即检查更新", "Check for Updates")) {
                                    store.triggerManualUpdateCheck()
                                }
                            }

                            if case .updateAvailable(let candidate) = store.updateStatus {
                                Button(store.t("下載並驗證安裝檔", "下载并验证安装包", "Download & Verify Installer")) {
                                    store.downloadAndVerifyUpdate(candidate)
                                }
                                Link(store.t("檢視發佈說明", "查看发布说明", "Release Notes"), destination: candidate.releasePageURL)
                            }
                        }
                    }
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                GroupBox(store.t("開源授權與第三方語料鳴謝 (MIT License)", "开源授权与第三方语料鸣谢 (MIT License)", "Open-Source License & Third-Party Corpus Notices")) {
                    HStack {
                        Text(store.t(
                            "包含 OpenVanilla、McBopomofo、OpenFormosa、YuetYam、Rime Cantonese、HKCanCor、CTCPC、OpenCC、Unicode Unihan、CLDR 49.1、Open Multilingual Wordnet (WordNet 3.0 / CWN / COW)、NewYale 及鬆馳耶魯 (RelaxHK) 共 13 個開源語料授權聲明。",
                            "包含 OpenVanilla、McBopomofo、OpenFormosa、YuetYam、Rime Cantonese、HKCanCor、CTCPC、OpenCC、Unicode Unihan、CLDR 49.1、Open Multilingual Wordnet (WordNet 3.0 / CWN / COW)、NewYale 及松驰耶鲁 (RelaxHK) 共 13 个开源语料授权声明。",
                            "Includes mandatory attributions across 13 permissive open-source datasets: OpenVanilla, McBopomofo, OpenFormosa, YuetYam, Rime Cantonese, HKCanCor, CTCPC, OpenCC, Unicode Unihan, CLDR 49.1, Open Multilingual Wordnet (WordNet 3.0 / CWN / COW), NewYale, and RelaxHK."
                        ))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        Spacer()
                        Button(store.t("檢視授權與鳴謝...", "查看授权与鸣谢...", "View Notices...")) {
                            store.showNoticesSheet = true
                        }
                    }
                    .padding(6)
                }
            }
            .padding(14)
        }
        .sheet(isPresented: $store.showNoticesSheet) {
            VStack(alignment: .leading, spacing: 10) {
                Text("MIT License & Third-Party Notices").font(.headline)
                ScrollView {
                    Text(store.licenseText + "\n\n---\n\n" + store.thirdPartyNoticesText)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(width: 620, height: 420)
                HStack {
                    Spacer()
                    Button(store.t("關閉", "关闭", "Close")) { store.showNoticesSheet = false }
                }
            }
            .padding(16)
        }
    }

    @ViewBuilder
    private var updateStatusView: some View {
        switch store.updateStatus {
        case .idle:
            EmptyView()
        case .checking:
            HStack { ProgressView().scaleEffect(0.6); Text(store.t("正在檢查 GitHub Releases...", "正在检查 GitHub Releases...", "Checking GitHub Releases...")) }
        case .upToDate(let cur):
            Text(store.t("目前已是最新版本 (v\(cur))。", "目前已是最新版本 (v\(cur))。", "You are up to date (v\(cur))."))
                .foregroundColor(.green)
        case .updateAvailable(let candidate):
            VStack(alignment: .leading, spacing: 4) {
                let info = KeyKeyUpdateStrings.updateAvailableText(version: candidate.version, lang: store.uiLang)
                Text("\(info.title)：v\(candidate.version)")
                    .fontWeight(.semibold)
                    .foregroundColor(.accentColor)
                Text(info.guidance)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        case .downloading:
            HStack { ProgressView().scaleEffect(0.6); Text(store.t("正在下載並驗證真實性與 SHA-256...", "正在下载并验证真实性与 SHA-256...", "Downloading and verifying authenticity and SHA-256...")) }
        case .verifiedReady(_, let assetName, let sha256, let authenticity):
            VStack(alignment: .leading, spacing: 6) {
                let info = KeyKeyUpdateStrings.verifiedText(
                    assetName: assetName,
                    sha256: sha256,
                    authenticity: authenticity,
                    lang: store.uiLang
                )
                Text(info.title)
                    .fontWeight(.semibold)
                    .foregroundColor(.green)
                Text(assetName)
                    .font(.caption)
                Text(sha256)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                Text("\(authenticity.algorithm) · \(authenticity.keyProvenance)")
                    .font(.caption)
                    .textSelection(.enabled)
                Text(store.t(
                    "金鑰指紋：\(authenticity.keyFingerprint)（聲明：\(authenticity.statementAssetName)）",
                    "密钥指纹：\(authenticity.keyFingerprint)（声明：\(authenticity.statementAssetName)）",
                    "Key fingerprint: \(authenticity.keyFingerprint) (statement: \(authenticity.statementAssetName))"
                ))
                .font(.system(.caption2, design: .monospaced))
                .foregroundColor(.secondary)
                .textSelection(.enabled)
                Text(info.guidance)
                    .font(.caption)
                    .foregroundColor(.secondary)
                HStack {
                    Button(store.t("開啟安裝檔", "打开安装文件", "Open Installer")) {
                        store.openVerifiedInstaller()
                    }
                    Button(store.t("捨棄", "丢弃", "Discard")) {
                        store.discardVerifiedInstaller()
                    }
                }
            }
        case .failed(let failure):
            VStack(alignment: .leading, spacing: 4) {
                let info = KeyKeyUpdateStrings.failureText(failure, lang: store.uiLang)
                Text(info.title)
                    .fontWeight(.semibold)
                    .foregroundColor(.red)
                Text(info.guidance)
                    .font(.caption)
                if !info.detail.isEmpty {
                    Text(info.detail)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                        .textSelection(.enabled)
                }
            }
        }
    }
}
