import SwiftUI
import AppKit

// MARK: - 8-Tab Don Norman KeyKeyPreferences.app Root View & Window Host

struct PreferencesRootView: View {
    @ObservedObject var store: PreferencesStore
    let onClose: () -> Void

    private func tabTitle(_ tab: PreferencesTab) -> String {
        switch tab {
        case .general: return store.t("一般", "一般", "General")
        case .cantonese: return store.t("智慧粵語", "智慧粤语", "Smart Cantonese")
        case .mixedTables: return store.t("混合與碼表", "混合与码表", "Mixed & Tables")
        case .phonetic: return store.t("拼音／注音", "拼音／注音", "Pinyin / Phonetic")
        case .phrases: return store.t("個人詞庫", "个人词库", "Phrases")
        case .snippets: return store.t("符號常用", "符号常用", "Snippets")
        case .appearance: return store.t("外觀與提示", "外观与提示", "Appearance")
        case .about: return store.t("關於", "关于", "About")
        }
    }

    private func tabIcon(_ tab: PreferencesTab) -> String {
        switch tab {
        case .general: return "gearshape"
        case .cantonese: return "character.bubble"
        case .mixedTables: return "square.grid.2x2"
        case .phonetic: return "character.phonetic"
        case .phrases: return "book"
        case .snippets: return "face.smiling"
        case .appearance: return "paintbrush"
        case .about: return "info.circle"
        }
    }

    private func confirmRestoreDefaults() {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = store.t(
            "還原預設設定？",
            "还原默认设置？",
            "Restore Default Settings?"
        )
        alert.informativeText = store.t(
            "這會將所有輸入法行為、快捷鍵與外觀重設為 v\(KeyKeyLocalization.appVersion) 預設值。\n\n您的介面語言、個人詞庫、自訂常用符號、自訂聯想詞／英譯詞表及已匯入的 .cin 檔案將會完整保留。按「套用」或「確定」前，隨時可按「取消」放棄。",
            "这会将所有输入法行为、快捷键与外观重置为 v\(KeyKeyLocalization.appVersion) 默认值。\n\n您的界面语言、个人词库、自定义常用符号、自定义联想词／英译词表及已导入的 .cin 文件将会完整保留。按“应用”或“确定”前，随时可按“取消”放弃。",
            "This resets input behavior, shortcuts, and appearance to v\(KeyKeyLocalization.appVersion) defaults.\n\nYour interface language, user phrases, custom snippets, custom phrase/English tables, and imported .cin files are preserved. Nothing is written to disk until you click Apply or OK."
        )
        alert.addButton(withTitle: store.t("還原預設值", "还原默认值", "Restore Defaults"))
        alert.addButton(withTitle: store.t("取消", "取消", "Cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            store.resetSettingsToDefaultsInMemory()
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Don Norman 8-tab top toolbar strip
            HStack(spacing: 4) {
                ForEach(PreferencesTab.allCases) { tab in
                    Button(action: { store.selectTab(tab) }) {
                        VStack(spacing: 3) {
                            Image(systemName: tabIcon(tab))
                                .font(.system(size: 16))
                            Text(tabTitle(tab))
                                .font(.system(size: 11, weight: store.activeTab == tab ? .semibold : .regular))
                                .lineLimit(1)
                        }
                        .frame(minWidth: 88, minHeight: 46)
                        .padding(.horizontal, 4)
                        .background(store.activeTab == tab ? Color.accentColor.opacity(0.18) : Color.clear)
                        .cornerRadius(7)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            // Active Tab Content
            Group {
                switch store.activeTab {
                case .general: GeneralTabView(store: store)
                case .cantonese: CantoneseTabView(store: store)
                case .mixedTables: MixedAndTablesTabView(store: store)
                case .phonetic: PhoneticTabView(store: store)
                case .phrases: PhrasesTabView(store: store)
                case .snippets: SnippetsTabView(store: store)
                case .appearance: AppearanceTabView(store: store)
                case .about: AboutTabView(store: store)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            // Collapsible Global Typing Sandbox Drawer (usable from any tab)
            if store.sandboxDrawerExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    if store.isDirty {
                        HStack(spacing: 6) {
                            Image(systemName: "info.circle.fill")
                                .foregroundColor(.orange)
                            Text(store.t(
                                "尚有未套用的設定變更，按「立即套用」即可於下方測試最新設定。",
                                "尚有未应用的设置更改，按“立即应用”即可在下方测试最新设置。",
                                "Unapplied changes. Click Apply Now to test your updated settings below."
                            ))
                            .font(.caption)
                            .foregroundColor(.secondary)
                            Spacer()
                            Button(store.t("立即套用", "立即应用", "Apply Now")) {
                                store.flushPendingViewActions()
                                if store.saveAll() {
                                    store.triggerAppliedPulse()
                                }
                            }
                            .controlSize(.small)
                        }
                    }
                    HStack(spacing: 8) {
                        Image(systemName: "keyboard")
                            .foregroundColor(.secondary)
                        TextField(
                            store.t(
                                "在此處直接切換 KeyKey 試打測試輸入...",
                                "在此处直接切换 KeyKey 试打测试输入...",
                                "Type here with KeyKey to test live settings..."
                            ),
                            text: store.textFieldBinding(\.sandboxText, marksDirty: false)
                        )
                        if !store.sandboxText.isEmpty {
                            Button(store.t("清除", "清除", "Clear")) {
                                store.sandboxText = ""
                            }
                            .controlSize(.small)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color(nsColor: .controlBackgroundColor))

                Divider()
            }

            // Visible Save Error Banner (Immutable Law 1 & 2: zero silent failures)
            if !store.saveErrorMessage.isEmpty {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.red)
                    Text(store.saveErrorMessage).font(.caption).foregroundColor(.red)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.red.opacity(0.08))
            }

            // Global Safety-Net Footer: Restore Defaults + Sandbox toggle + Applied pulse + Cancel / Apply / OK
            HStack(spacing: 10) {
                Button(store.t("還原預設值...", "还原默认值...", "Restore Defaults...")) {
                    confirmRestoreDefaults()
                }

                Button(action: {
                    store.deferViewAction { $0.sandboxDrawerExpanded.toggle() }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: store.sandboxDrawerExpanded ? "chevron.down" : "keyboard")
                            .font(.system(size: 11))
                        Text(store.t("試打區", "试打区", "Sandbox"))
                    }
                }

                if store.showAppliedFeedback {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                        Text(store.t("已套用", "已应用", "Applied"))
                    }
                    .font(.caption)
                    .fontWeight(.medium)
                    .foregroundColor(.green)
                    .transition(.opacity)
                }

                Spacer()

                Button(store.t("取消", "取消", "Cancel")) {
                    store.loadAll()
                    onClose()
                }
                .keyboardShortcut(.cancelAction)

                Button(store.t("套用", "应用", "Apply")) {
                    store.flushPendingViewActions()
                    if store.saveAll() {
                        store.triggerAppliedPulse()
                    }
                }
                .disabled(!store.isDirty)

                Button(store.t("確定", "确定", "OK")) {
                    store.flushPendingViewActions()
                    if store.isDirty {
                        if store.saveAll() {
                            onClose()
                        }
                    } else {
                        onClose()
                    }
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(minWidth: 860, minHeight: 640)
    }
}

@MainActor
final class KeyKeyPreferencesAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private var store: PreferencesStore?
    private var bypassUnsavedGuard: Bool = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        KeyKeyUpdateChecker.cleanupStaleStagingDirectories()
        NSApp.applicationIconImage = KeyKeyIconRenderer.renderAppEmblem(size: 128)

        let st = PreferencesStore()
        self.store = st
        applyCliArguments(store: st)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 690),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "KeyKey — \(st.t("偏好設定", "偏好设置", "Preferences"))"
        win.minSize = NSSize(width: 860, height: 640)
        win.delegate = self
        win.center()
        win.contentView = NSHostingView(rootView: PreferencesRootView(store: st, onClose: { [weak self] in
            self?.bypassUnsavedGuard = true
            NSApp.terminate(nil)
        }))
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleOpenTab(_:)),
            name: KeyKeyPlistStore.openPreferencesTabNotification,
            object: nil
        )
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !bypassUnsavedGuard, let st = store else { return true }
        st.flushPendingViewActions()
        guard st.isDirty else { return true }

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = st.t("尚有未儲存的設定變更", "尚有未保存的设置更改", "You Have Unsaved Changes")
        alert.informativeText = st.t(
            "要在關閉前儲存偏好設定變更嗎？",
            "要在关闭前保存偏好设置更改吗？",
            "Do you want to save your preference changes before closing?"
        )
        alert.addButton(withTitle: st.t("儲存並關閉", "保存并关闭", "Save & Close"))
        alert.addButton(withTitle: st.t("放棄變更", "放弃更改", "Discard Changes"))
        alert.addButton(withTitle: st.t("取消", "取消", "Cancel"))

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return st.saveAll()
        case .alertSecondButtonReturn:
            st.loadAll()
            return true
        default:
            return false
        }
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        guard (filename as NSString).pathExtension.lowercased() == "cin", let st = store else { return false }
        st.selectTab(.mixedTables)
        _ = st.importCin(from: filename)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        KeyKeyUpdateChecker.cleanupStaleStagingDirectories()
    }

    @objc private func handleOpenTab(_ note: Notification) {
        guard let tabName = note.object as? String, let st = store else { return }
        selectTabByName(tabName, store: st)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func applyCliArguments(store: PreferencesStore) {
        let args = CommandLine.arguments
        var i = 1
        while i < args.count {
            if args[i] == "--tab", i + 1 < args.count {
                selectTabByName(args[i + 1], store: store)
                i += 2
            } else if args[i] == "--import-cin", i + 1 < args.count {
                store.selectTab(.mixedTables)
                _ = store.importCin(from: args[i + 1])
                i += 2
            } else {
                i += 1
            }
        }
    }

    private func selectTabByName(_ raw: String, store: PreferencesStore) {
        switch raw.lowercased() {
        case "general": store.selectTab(.general)
        case "cantonese": store.selectTab(.cantonese)
        case "mixed", "tables", "mixedtables", "cangjie", "simplex", "generic":
            store.selectTab(.mixedTables)
        case "phonetic", "pinyin": store.selectTab(.phonetic)
        case "phrases": store.selectTab(.phrases)
        case "snippets", "symbols": store.selectTab(.snippets)
        case "appearance": store.selectTab(.appearance)
        case "about": store.selectTab(.about)
        case "update":
            store.selectTab(.about)
            store.triggerManualUpdateCheck()
        default: break
        }
    }
}

#if !KEYKEY_SCREENSHOT_GEN
@main
struct KeyKeyPreferencesAppMain {
    @MainActor
    static func main() {
        autoreleasepool {
            let app = NSApplication.shared
            let delegate = KeyKeyPreferencesAppDelegate()
            app.delegate = delegate
            app.run()
        }
    }
}
#endif
