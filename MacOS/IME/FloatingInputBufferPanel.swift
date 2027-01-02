import AppKit

// MARK: - Floating Reading/Input Buffer Panel (when ShouldUseFloatingInputBuffer == true)

enum KeyKeyFloatingBufferBoundary {
    /// Clamps a UTF-16 cursor offset to a composed-character-sequence boundary so
    /// surrogate pairs (HKSCS Plane-2 / emoji), ZWJ sequences, and combining marks are
    /// never split when measuring or slicing the floating buffer prefix.
    static func clampedPrefixLength(text: String, cursorUtf16: Int) -> Int {
        let ns = text as NSString
        let length = ns.length
        guard length > 0 else { return 0 }
        let clamped = max(0, min(cursorUtf16, length))
        if clamped == 0 || clamped == length { return clamped }
        let sequence = ns.rangeOfComposedCharacterSequence(at: clamped)
        if sequence.location < clamped {
            return sequence.location
        }
        return clamped
    }
}

private final class FloatingBufferView: NSView {
    var text: String = ""
    var cursorUtf16: Int = 0
    var palette = KeyKeyThemePalette.resolve(appearance: KeyKeyAppearanceSettings())
    var fontSize: CGFloat = 15

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 7, yRadius: 7)
        palette.background.setFill()
        path.fill()
        palette.border.setStroke()
        path.lineWidth = 1.0
        path.stroke()

        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: palette.primaryText,
            .underlineStyle: NSUnderlineStyle.single.rawValue
        ]
        let ns = text as NSString
        ns.draw(at: NSPoint(x: 10, y: 6), withAttributes: attrs)

        let clamped = KeyKeyFloatingBufferBoundary.clampedPrefixLength(text: text, cursorUtf16: cursorUtf16)
        let prefix = ns.substring(to: clamped) as NSString
        let prefixW = prefix.size(withAttributes: [.font: font]).width
        palette.accent.setFill()
        NSRect(x: 10 + prefixW, y: 5, width: 1.5, height: bounds.height - 10).fill()
    }
}

public final class KeyKeyFloatingInputBufferController {
    private var panel: NSPanel?
    private var view: FloatingBufferView?
    internal var hostPanel: NSPanel? { panel }
    public var isVisible: Bool { panel?.isVisible ?? false }
    public var panelCollectionBehavior: NSWindow.CollectionBehavior { panel?.collectionBehavior ?? [] }
    public var panelLevel: NSWindow.Level { panel?.level ?? .normal }
    public var panelHidesOnDeactivate: Bool { panel?.hidesOnDeactivate ?? true }

    public init() {}

    private func ensurePanel() {
        if panel != nil { return }
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 120, height: 34),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        KeyKeyPanelSpacePolicy.configurePanel(
            p,
            level: .popUpMenu,
            collectionBehavior: KeyKeyPanelSpacePolicy.transientPopupCollectionBehavior
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true

        let v = FloatingBufferView(frame: p.contentView?.bounds ?? .zero)
        v.autoresizingMask = [.width, .height]
        p.contentView = v
        panel = p
        view = v
    }

    public func update(snapshot: KeyKeyStepSnapshot, appearance: KeyKeyAppearanceSettings, caretRect: NSRect) -> NSRect {
        guard !snapshot.composingText.isEmpty else {
            hide()
            return caretRect
        }
        ensurePanel()
        guard let panel = panel, let v = view else { return caretRect }
        let fontSize = CGFloat(max(13, min(32, appearance.candidateFontSize)))
        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let sz = (snapshot.composingText as NSString).size(withAttributes: [.font: font])
        let panelSize = NSSize(width: max(60, ceil(sz.width) + 24), height: max(30, ceil(sz.height) + 12))
        let origin = KeyKeyPanelPositioning.anchorBelowOrAbove(panelSize: panelSize, caretRect: caretRect, verticalGap: 4)
        v.text = snapshot.composingText
        v.cursorUtf16 = snapshot.cursorIndexUtf16
        v.fontSize = fontSize
        v.palette = KeyKeyThemePalette.resolve(appearance: appearance)
        let frame = NSRect(origin: origin, size: panelSize)
        panel.setFrame(frame, display: true)
        v.needsDisplay = true
        KeyKeyPanelSpacePolicy.orderFrontOnActiveSpace(
            panel,
            collectionBehavior: KeyKeyPanelSpacePolicy.transientPopupCollectionBehavior
        )
        return frame
    }

    public func reassertOnActiveSpace(forceReattach: Bool = true) {
        guard let panel = panel, panel.isVisible else { return }
        KeyKeyPanelSpacePolicy.orderFrontOnActiveSpace(
            panel,
            collectionBehavior: KeyKeyPanelSpacePolicy.transientPopupCollectionBehavior,
            forceReattach: forceReattach
        )
    }

    public func hide() {
        panel?.orderOut(nil)
    }
}
