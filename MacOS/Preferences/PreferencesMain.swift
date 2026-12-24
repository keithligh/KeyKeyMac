import SwiftUI
import AppKit

// MARK: - 9-Tab KeyKeyPreferences.app Root View & Window Host

struct PreferencesRootView: View {
    @ObservedObject var store: PreferencesStore
    let onClose: () -> Void

    private func tabTitle(_ tab: PreferencesTab) -> String {
        switch tab {
        case .general: return store.t("一般", "一般", "General")
        case .cantonese: return store.t("粵語", "粤语", "Cantonese")
        case .phonetic: return store.t("拼音／注音", "拼音／注音", "Pinyin / Phonetic")
        case .cangjie: return store.t("倉頡/速成", "仓颉/速成", "Cangjie")
        case .generic: return store.t("通用", "通用", "Generic")
        case .appearance: return store.t("外觀", "外观", "Appearance")
        case .phrases: return store.t("詞庫", "词库", "Phrases")
        case .snippets: return store.t("符號", "符号", "Snippets")
        case .about: return store.t("關於", "关于", "About")
        }
    }

    private func tabIcon(_ tab: PreferencesTab) -> String {
        switch tab {
        case .general: return "gearshape"
        case .cantonese: return "character.bubble"
        case .phonetic: return "character.phonetic"
        case .cangjie: return "square.grid.2x2"
        case .generic: return "doc.text"
        case .appearance: return "paintbrush"
        case .phrases: return "book"
        case .snippets: return "face.smiling"
        case .about: return "info.circle"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Classic 9-tab top toolbar strip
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
                        .frame(minWidth: 74, minHeight: 46)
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
                case .phonetic: PhoneticTabView(store: store)
                case .cangjie: CangjieSimplexTabView(store: store)
                case .generic: GenericTabView(store: store)
                case .appearance: AppearanceTabView(store: store)
                case .phrases: PhrasesTabView(store: store)
                case .snippets: SnippetsTabView(store: store)
                case .about: AboutTabView(store: store)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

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

            // OK / Cancel / Apply Footer
            HStack {
                Spacer()
                Button(store.t("取消", "取消", "Cancel")) {
                    store.loadAll()
                    onClose()
                }
                .keyboardShortcut(.cancelAction)

                Button(store.t("套用", "应用", "Apply")) {
                    store.flushPendingViewActions()
                    _ = store.saveAll()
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
        .frame(minWidth: 820, minHeight: 620)
    }
}

@MainActor
final class KeyKeyPreferencesAppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var store: PreferencesStore?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.applicationIconImage = KeyKeyIconRenderer.renderAppEmblem(size: 128)

        let st = PreferencesStore()
        self.store = st
        applyCliArguments(store: st)

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 670),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = "KeyKey — \(st.t("偏好設定", "偏好设置", "Preferences"))"
        win.minSize = NSSize(width: 820, height: 620)
        win.center()
        win.contentView = NSHostingView(rootView: PreferencesRootView(store: st, onClose: {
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

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        guard (filename as NSString).pathExtension.lowercased() == "cin", let st = store else { return false }
        st.selectTab(.generic)
        _ = st.importCin(from: filename)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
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
                store.selectTab(.generic)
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
        case "phonetic": store.selectTab(.phonetic)
        case "cangjie", "simplex": store.selectTab(.cangjie)
        case "generic": store.selectTab(.generic)
        case "appearance": store.selectTab(.appearance)
        case "phrases": store.selectTab(.phrases)
        case "snippets", "symbols": store.selectTab(.snippets)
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
