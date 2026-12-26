import SwiftUI
import AppKit

// MARK: - Helper Candidate Color Picker Row (Presets + Native NSColorPanel ColorPicker + Direct Hex/Legacy Input)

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

            TextField(
                store.t("預設", "默认", "Auto"),
                text: store.textFieldBinding(keyPath)
            )
            .frame(width: 96)
        }
    }
}

// MARK: - Tab 6: Appearance (Live Candidate Preview & Interactive Sandbox)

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
                }

                // Live Preview Card
                GroupBox(store.t("即時預覽", "实时预览", "Live Preview")) {
                    let pal = KeyKeyThemePalette.resolve(appearance: previewAppearance)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(KeyKeyLocalization.appearancePreviewReading)
                            .font(.system(size: CGFloat(max(11, min(28, store.candidateFontSize - 1))), weight: .medium))
                            .foregroundColor(Color(nsColor: pal.headerText))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(nsColor: pal.headerBackground))
                            .cornerRadius(6)

                        let items = KeyKeyLocalization.appearancePreviewCandidates.enumerated().map { ("\($0.offset + 1)", $0.element) }
                        if store.horizontalCandidatePanel {
                            HStack(spacing: 8) {
                                ForEach(Array(items.enumerated()), id: \.offset) { idx, pair in
                                    HStack(spacing: 4) {
                                        Text(pair.0).font(.system(size: CGFloat(max(10, min(28, store.candidateFontSize - 2))), weight: .semibold))
                                        Text(pair.1).font(.system(size: CGFloat(store.candidateFontSize)))
                                    }
                                    .padding(.horizontal, 6).padding(.vertical, 3)
                                    .background(idx == 0 ? Color(nsColor: pal.highlightBackground) : Color.clear)
                                    .foregroundColor(idx == 0 ? Color(nsColor: pal.highlightText) : Color(nsColor: pal.primaryText))
                                    .cornerRadius(5)
                                }
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(Array(items.enumerated()), id: \.offset) { idx, pair in
                                    HStack(spacing: 6) {
                                        Text(pair.0).font(.system(size: CGFloat(max(10, min(28, store.candidateFontSize - 2))), weight: .semibold))
                                        Text(pair.1).font(.system(size: CGFloat(store.candidateFontSize)))
                                        Spacer()
                                    }
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(idx == 0 ? Color(nsColor: pal.highlightBackground) : Color.clear)
                                    .foregroundColor(idx == 0 ? Color(nsColor: pal.highlightText) : Color(nsColor: pal.primaryText))
                                    .cornerRadius(5)
                                }
                            }
                            .frame(width: max(180, CGFloat(store.candidateFontSize) * 7.5))
                        }
                    }
                    .padding(8)
                    .background(Color(nsColor: pal.background))
                    .cornerRadius(8)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color(nsColor: pal.border), lineWidth: 1))
                    .padding(4)
                }

                GroupBox(store.t("輔助視窗與提示", "辅助窗口与提示", "Floating Windows & Feedback")) {
                    VStack(alignment: .leading, spacing: 7) {
                        Toggle(store.t("顯示浮動狀態列", "显示浮动状态栏", "Show Floating Status Bar"), isOn: store.deferredBinding(\.showFloatingBar))
                        Toggle(store.t("半透明浮動狀態列", "半透明浮动状态栏", "Transparent Floating Status Bar"), isOn: store.deferredBinding(\.transparentStatusBar))
                        Toggle(store.t("使用浮動組字視窗（取代行內底線組字）", "使用浮动组字窗口（取代行内下划线组字）", "Use Floating Input Buffer Window"), isOn: store.deferredBinding(\.useFloatingInputBuffer))
                        Toggle(store.t("標點符號鍵盤跟隨游標位置", "标点符号键盘跟随光标位置", "Punctuation Keyboard Follows Cursor"), isOn: store.deferredBinding(\.keyboardFollowCursor))
                        Toggle(store.t("切換模式時顯示短暫提示視窗 (750 ms)", "切换模式时显示短暂提示窗口 (750 ms)", "Show Brief Mode-Switch Toast (750 ms)"), isOn: store.deferredBinding(\.showNotifyWindow))
                        Toggle(store.t("輸入錯誤時播放提示音", "输入错误时播放提示音", "Play Sound on Typing Error"), isOn: store.deferredBinding(\.playSoundOnError))
                    }
                    .padding(6)
                }

                GroupBox(store.t("即時打字測試區", "实时打字测试区", "Live Typing Sandbox")) {
                    VStack(alignment: .leading, spacing: 6) {
                        if store.isDirty {
                            HStack(spacing: 6) {
                                Image(systemName: "info.circle.fill")
                                    .foregroundColor(.orange)
                                Text(store.t(
                                    "尚有未套用的設定變更 — 按「立即套用」即可在下方測試最新設定。",
                                    "尚有未应用的设置更改 — 按“立即应用”即可在下方测试最新设置。",
                                    "Unapplied changes — click Apply Now to test your updated settings below."
                                ))
                                .font(.caption)
                                .foregroundColor(.secondary)
                                Spacer()
                                Button(store.t("立即套用", "立即应用", "Apply Now")) {
                                    store.flushPendingViewActions()
                                    _ = store.saveAll()
                                }
                                .controlSize(.small)
                            }
                        }
                        TextField(store.t("在此處直接切換 KeyKey 測試輸入...", "在此处直接切换 KeyKey 测试输入...", "Type here with KeyKey to test..."), text: store.textFieldBinding(\.sandboxText, marksDirty: false))
                    }
                    .padding(6)
                }
            }
            .padding(14)
        }
    }
}

// MARK: - Tab 7: User Phrases (`OVIMMandarinPackage/SmartMandarinUserData.db`)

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
            Text(KeyKeyLocalization.phraseScopeNote(lang: store.uiLang))
                .font(.caption)
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                TextField(store.t("搜尋詞彙或讀音...", "搜索词汇或读音...", "Filter phrases or readings..."), text: store.textFieldBinding(\.phraseFilter, marksDirty: false))
                Text("\(store.t("共", "共", "Total")) \(filteredPhrases.count)")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Button(store.t("管理已排除詞彙 (\(store.exclusions.count))", "管理已排除词汇 (\(store.exclusions.count))", "Exclusions (\(store.exclusions.count))")) {
                    store.showExclusionsSheet = true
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
            GroupBox(store.t("新增使用者詞彙", "新增用户词汇", "Add User Phrase")) {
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

                        TextField(store.t("詞彙（如：真係）", "词汇（如：真係）", "Phrase"), text: store.textFieldBinding(\.newPhraseText, marksDirty: false) { st, _ in
                            st.autoFillReadingsForNewPhrase()
                        })

                        TextField(store.t("讀音（自動填入或手動修改）", "读音（自动填入或手动修改）", "Reading"), text: store.textFieldBinding(\.newPhraseReading, marksDirty: false))

                        Button(store.t("新增", "新增", "Add")) {
                            store.addNewPhrase()
                        }
                        .disabled(store.newPhraseText.trimmingCharacters(in: .whitespaces).isEmpty)
                    }

                    HStack {
                        Button(store.t("編輯選取詞彙...", "编辑选取词汇...", "Edit Selected...")) {
                            if let sel = store.selectedPhrase {
                                store.editingPhraseRow = sel
                                store.editReadingDraft = sel.reading
                            }
                        }
                        .disabled(store.selectedPhrase == nil)

                        Button(store.t("刪除選取詞彙", "删除选取词汇", "Delete Selected")) {
                            if let sel = store.selectedPhrase {
                                store.deletePhrase(sel)
                                store.selectedPhrase = nil
                            }
                        }
                        .disabled(store.selectedPhrase == nil)

                        Spacer()

                        Button(store.t("匯入詞庫...", "导入词库...", "Import...")) {
                            let panel = NSOpenPanel()
                            if panel.runModal() == .OK, let url = panel.url {
                                let added = KeyKeyPhraseBridge.importFile(dbPath: store.userPhraseDbPath, filePath: url.path)
                                store.phraseStatusMessage = store.t("已匯入 \(added) 筆詞彙", "已导入 \(added) 条词汇", "Imported \(added) phrases")
                                store.refreshPhrases()
                                KeyKeyPlistStore.signalConfigReload(userDir: store.userDir)
                            }
                        }

                        Button(store.t("匯出詞庫...", "导出词库...", "Export...")) {
                            let panel = NSSavePanel()
                            panel.nameFieldStringValue = "KeyKeyUserPhrases.txt"
                            if panel.runModal() == .OK, let url = panel.url {
                                let exported = KeyKeyPhraseBridge.exportFile(dbPath: store.userPhraseDbPath, filePath: url.path)
                                store.phraseStatusMessage = store.t("已匯出 \(exported) 筆詞彙", "已导出 \(exported) 条词汇", "Exported \(exported) phrases")
                            }
                        }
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

// MARK: - Tab 8: Custom Symbols & Canned Snippets (`UserCannedMessages.plist`)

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
                }
            }
        }
        .padding(14)
    }
}

// MARK: - Tab 9: About, Third-Party Notices & Manual SHA-256-Verified Updates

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
                        Link(
                            store.t(
                                "GitHub 專案首頁與最新版本 (github.com/keithligh/KeyKeyMac/releases)",
                                "GitHub 项目主页与最新版本 (github.com/keithligh/KeyKeyMac/releases)",
                                "GitHub Project & Latest Releases (github.com/keithligh/KeyKeyMac/releases)"
                            ),
                            destination: URL(string: KeyKeyLocalization.githubReleasesPageURL)!
                        )
                        .font(.caption)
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

                GroupBox(store.t("手動檢查更新（含強制 SHA-256 校驗）", "手动检查更新（含强制 SHA-256 校验）", "Manual Software Update (Mandatory SHA-256 Verification)")) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(store.t(
                            "輸入法核心程序完全不聯網；僅在您手動點擊下方按鈕時，由此偏好設定程式向 GitHub Releases 檢查更新並驗證 SHA256SUMS.txt。",
                            "输入法核心程序完全不联网；仅在您手动点击下方按钮时，由此偏好设置程序向 GitHub Releases 检查更新并验证 SHA256SUMS.txt。",
                            "The IME server never connects to the internet. Update checks run strictly when you click below, with mandatory SHA256SUMS.txt verification."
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

                            if case .updateAvailable(_, let releaseURL, let pkgURL, let sumsURL, let assetName) = store.updateStatus {
                                if !pkgURL.isEmpty && !sumsURL.isEmpty {
                                    Button(store.t("下載並驗證安裝檔", "下载并验证安装包", "Download & Verify Installer")) {
                                        store.downloadAndInstallVerifiedUpdate(pkgURL: pkgURL, sumsURL: sumsURL, assetName: assetName)
                                    }
                                }
                                if let url = URL(string: releaseURL) {
                                    Link(store.t("檢視發佈說明", "查看发布说明", "Release Notes"), destination: url)
                                }
                            }
                        }
                    }
                    .padding(6)
                }

                GroupBox(store.t("開源授權與第三方語料鳴謝 (MIT License)", "开源授权与第三方语料鸣谢 (MIT License)", "Open-Source License & Third-Party Corpus Notices")) {
                    HStack {
                        Text(store.t(
                            "包含 OpenVanilla、McBopomofo、OpenFormosa、YuetYam、Rime Cantonese、OpenCC、Unicode Unihan、NewYale、混合輸入英譯詞庫及鬆馳耶魯 (RelaxHK，Keith Li 基於耶魯個人修訂的 .cin) 授權聲明。",
                            "包含 OpenVanilla、McBopomofo、OpenFormosa、YuetYam、Rime Cantonese、OpenCC、Unicode Unihan、NewYale、混合输入英译词库及松驰耶鲁 (RelaxHK，Keith Li 基于耶鲁个人修订的 .cin) 授权声明。",
                            "Includes mandatory attributions for OpenVanilla, McBopomofo, OpenFormosa, YuetYam, Rime Cantonese, OpenCC, Unicode Unihan, NewYale, built-in Mixed English translation lexicon, and RelaxHK (Keith Li's personal Yale-derived Cantonese .cin)."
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
        case .updateAvailable(let latest, _, _, _, _):
            Text(store.t("發現新版本：v\(latest)", "发现新版本：v\(latest)", "New version available: v\(latest)"))
                .fontWeight(.semibold)
                .foregroundColor(.accentColor)
        case .downloading:
            HStack { ProgressView().scaleEffect(0.6); Text(store.t("正在下載並驗證 SHA-256...", "正在下载并验证 SHA-256...", "Downloading and verifying SHA-256...")) }
        case .verifiedReady(let url, let sha):
            Text("SHA-256 OK (\(sha.prefix(12))...) -> \(url.lastPathComponent)")
                .foregroundColor(.green)
        case .failed(let msg):
            Text(store.t("檢查或驗證失敗：\(msg)", "检查或验证失败：\(msg)", "Update check failed: \(msg)"))
                .foregroundColor(.red)
        }
    }
}
