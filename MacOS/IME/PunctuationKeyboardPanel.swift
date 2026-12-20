import AppKit

// MARK: - 46-Key QWERTY Visual Chinese Punctuation Keyboard (`Ctrl+Opt+,`)

public final class KeyKeyPunctuationKeyboardController: NSObject {
    private var panel: NSPanel?
    public var isVisible: Bool { panel?.isVisible == true }
    internal var hostPanel: NSPanel? { panel }
    public var onSelectText: ((String) -> Void)?

    private static let rows: [[(String, String)]] = [
        [("`", "～"), ("1", "！"), ("2", "＠"), ("3", "＃"), ("4", "＄"), ("5", "％"), ("6", "︿"), ("7", "＆"), ("8", "＊"), ("9", "（"), ("0", "）"), ("-", "—"), ("=", "＝")],
        [("Q", "『"), ("W", "』"), ("E", "「"), ("R", "」"), ("T", "【"), ("Y", "】"), ("U", "《"), ("I", "》"), ("O", "〈"), ("P", "〉"), ("[", "〔"), ("]", "〕"), ("\\", "＼")],
        [("A", "。"), ("S", "，"), ("D", "、"), ("F", "；"), ("G", "："), ("H", "？"), ("J", "！"), ("K", "…"), ("L", "‧"), (";", "；"), ("'", "「")],
        [("Z", "＂"), ("X", "＇"), ("C", "‘"), ("V", "’"), ("B", "“"), ("N", "”"), ("M", "～"), (",", "，"), (".", "。"), ("/", "／")]
    ]

    public override init() {
        super.init()
    }

    private func ensurePanel(uiLang: String) {
        if panel != nil { return }
        let p = NSPanel(
            contentRect: NSRect(x: 200, y: 200, width: 576, height: 184),
            styleMask: [.titled, .closable, .nonactivatingPanel, .utilityWindow],
            backing: .buffered,
            defer: false
        )
        p.level = .floating
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.title = KeyKeyLocalization.t(uiLang, zhHK: "標點符號鍵盤", zhCN: "标点符号键盘", en: "Punctuation Keyboard")

        let root = FlippedPunctView(frame: NSRect(x: 0, y: 0, width: 576, height: 184))
        let btnW: CGFloat = 39
        let btnH: CGFloat = 36
        let gap: CGFloat = 3

        for (rowIdx, row) in Self.rows.enumerated() {
            let xOffset: CGFloat = 8 + CGFloat(rowIdx) * 14
            let y = 10 + CGFloat(rowIdx) * (btnH + 6)
            for (colIdx, pair) in row.enumerated() {
                let x = xOffset + CGFloat(colIdx) * (btnW + gap)
                let btn = NSButton(frame: NSRect(x: x, y: y, width: btnW, height: btnH))
                btn.bezelStyle = .rounded
                btn.title = pair.1
                btn.toolTip = "\(pair.0) -> \(pair.1)"
                btn.font = NSFont.systemFont(ofSize: 15, weight: .medium)
                btn.identifier = NSUserInterfaceItemIdentifier(pair.1)
                btn.target = self
                btn.action = #selector(punctClicked(_:))
                root.addSubview(btn)
            }
        }
        p.contentView = root
        panel = p
    }

    public func toggle(appearance: KeyKeyAppearanceSettings, caretRect: NSRect) {
        if isVisible {
            hide()
            return
        }
        ensurePanel(uiLang: appearance.uiLanguage)
        guard let p = panel else { return }
        p.title = KeyKeyLocalization.t(appearance.uiLanguage, zhHK: "標點符號鍵盤", zhCN: "标点符号键盘", en: "Punctuation Keyboard")
        if appearance.keyboardFollowCursor {
            let origin = KeyKeyPanelPositioning.anchorBelowOrAbove(panelSize: p.frame.size, caretRect: caretRect, verticalGap: 10)
            p.setFrameOrigin(origin)
        }
        p.orderFrontRegardless()
    }

    public func hide() {
        panel?.orderOut(nil)
    }

    @objc private func punctClicked(_ sender: NSButton) {
        guard let text = sender.identifier?.rawValue, !text.isEmpty else { return }
        onSelectText?(text)
    }
}

private final class FlippedPunctView: NSView {
    override var isFlipped: Bool { true }
}
