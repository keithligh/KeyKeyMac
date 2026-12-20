import AppKit

// MARK: - Persistent Categorized Symbol & Canned Messages Panel (`Ctrl+Opt+.`)

public final class KeyKeySymbolPanelController: NSObject {
    private var panel: NSPanel?
    private var categoryPopup: NSPopUpButton?
    private var scrollView: NSScrollView?
    private var gridContainer: NSView?
    private var categories: [KeyKeySymbolCategory] = []
    private var selectedPage: Int = 0
    private var appearance = KeyKeyAppearanceSettings()

    public var isVisible: Bool { panel?.isVisible == true }
    internal var hostPanel: NSPanel? { panel }
    public var onSelectSymbolText: ((String) -> Void)?
    public var onPersistPage: ((Int) -> Void)?

    public override init() {
        super.init()
    }

    private func ensurePanel() {
        if panel != nil { return }
        let p = NSPanel(
            contentRect: NSRect(x: 200, y: 200, width: 380, height: 270),
            styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        p.level = .floating
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.title = "KeyKey Symbols"

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 270))
        root.autoresizingMask = [.width, .height]

        let popup = NSPopUpButton(frame: NSRect(x: 10, y: 234, width: 360, height: 26), pullsDown: false)
        popup.autoresizingMask = [.width, .minYMargin]
        popup.target = self
        popup.action = #selector(categoryChanged(_:))
        root.addSubview(popup)

        let sv = NSScrollView(frame: NSRect(x: 10, y: 10, width: 360, height: 216))
        sv.autoresizingMask = [.width, .height]
        sv.hasVerticalScroller = true
        sv.borderType = .bezelBorder
        let docView = FlippedContainerView(frame: NSRect(x: 0, y: 0, width: 344, height: 216))
        sv.documentView = docView
        root.addSubview(sv)

        p.contentView = root
        panel = p
        categoryPopup = popup
        scrollView = sv
        gridContainer = docView
    }

    public func toggle(
        categories: [KeyKeySymbolCategory],
        appearance: KeyKeyAppearanceSettings,
        caretRect: NSRect
    ) {
        if isVisible {
            hide()
            return
        }
        show(categories: categories, appearance: appearance, caretRect: caretRect)
    }

    public func show(
        categories: [KeyKeySymbolCategory],
        appearance: KeyKeyAppearanceSettings,
        caretRect: NSRect
    ) {
        ensurePanel()
        self.categories = categories
        self.appearance = appearance
        panel?.title = KeyKeyLocalization.t(
            appearance.uiLanguage,
            zhHK: "符號與罐頭訊息表",
            zhCN: "符号与罐头讯息表",
            en: "Symbols & Snippets"
        )
        categoryPopup?.removeAllItems()
        for cat in categories {
            categoryPopup?.addItem(withTitle: cat.name)
        }
        if !categories.isEmpty {
            selectedPage = max(0, min(appearance.lastSymbolTablePage, categories.count - 1))
            categoryPopup?.selectItem(at: selectedPage)
        }
        rebuildItems()

        if let p = panel {
            let origin = KeyKeyPanelPositioning.anchorBelowOrAbove(panelSize: p.frame.size, caretRect: caretRect, verticalGap: 10)
            p.setFrameOrigin(origin)
            p.orderFrontRegardless()
        }
    }

    public func hide() {
        panel?.orderOut(nil)
    }

    @objc private func categoryChanged(_ sender: NSPopUpButton) {
        selectedPage = max(0, sender.indexOfSelectedItem)
        rebuildItems()
        onPersistPage?(selectedPage)
    }

    @objc private func itemClicked(_ sender: NSButton) {
        guard let text = sender.identifier?.rawValue, !text.isEmpty else { return }
        onSelectSymbolText?(text)
    }

    private func rebuildItems() {
        guard let container = gridContainer else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        guard selectedPage >= 0 && selectedPage < categories.count else { return }

        let cat = categories[selectedPage]
        let width: CGFloat = 340
        var y: CGFloat = 6

        if cat.isButtonList {
            let cols = 8
            let btnW: CGFloat = 38
            let btnH: CGFloat = 32
            let gap: CGFloat = 4
            for (idx, item) in cat.items.enumerated() {
                let col = idx % cols
                let row = idx / cols
                let bx = 6 + CGFloat(col) * (btnW + gap)
                let by = 6 + CGFloat(row) * (btnH + gap)
                let btn = NSButton(frame: NSRect(x: bx, y: by, width: btnW, height: btnH))
                btn.bezelStyle = .rounded
                let label = idx < cat.labels.count ? cat.labels[idx] : item
                btn.title = label
                btn.font = NSFont.systemFont(ofSize: 14)
                btn.identifier = NSUserInterfaceItemIdentifier(item)
                btn.target = self
                btn.action = #selector(itemClicked(_:))
                container.addSubview(btn)
                y = max(y, by + btnH + 8)
            }
        } else {
            for (idx, item) in cat.items.enumerated() {
                let btn = NSButton(frame: NSRect(x: 6, y: y, width: width - 12, height: 26))
                btn.bezelStyle = .rounded
                btn.alignment = .left
                let label = idx < cat.labels.count ? cat.labels[idx] : item
                btn.title = label
                btn.font = NSFont.systemFont(ofSize: 13)
                btn.identifier = NSUserInterfaceItemIdentifier(item)
                btn.target = self
                btn.action = #selector(itemClicked(_:))
                container.addSubview(btn)
                y += 30
            }
        }
        container.frame = NSRect(x: 0, y: 0, width: width, height: max(210, y + 6))
    }
}

private final class FlippedContainerView: NSView {
    override var isFlipped: Bool { true }
}
