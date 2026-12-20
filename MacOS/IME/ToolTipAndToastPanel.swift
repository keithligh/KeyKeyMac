import AppKit

// MARK: - Strictly Separated Reverse-Lookup Tooltip (10,000 ms) vs Status Toast (750 ms)

public enum KeyKeyPanelPositioning {
    public static func screenFrame(containing point: NSPoint) -> NSRect {
        for screen in NSScreen.screens {
            if screen.frame.contains(point) {
                return screen.visibleFrame
            }
        }
        return NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
    }

    public static func anchorBelowOrAbove(
        panelSize: NSSize,
        caretRect: NSRect,
        verticalGap: CGFloat = 6.0
    ) -> NSPoint {
        let visible = screenFrame(containing: caretRect.origin)
        var x = caretRect.origin.x
        if x + panelSize.width > visible.maxX - 8 {
            x = visible.maxX - panelSize.width - 8
        }
        if x < visible.minX + 8 {
            x = visible.minX + 8
        }

        // Prefer directly below the caret line; flip above if clipped by bottom edge
        var y = caretRect.origin.y - panelSize.height - verticalGap
        if y < visible.minY + 8 {
            y = caretRect.maxY + verticalGap
        }
        if y + panelSize.height > visible.maxY - 8 {
            y = visible.maxY - panelSize.height - 8
        }
        return NSPoint(x: floor(x), y: floor(y))
    }
}

private final class ClickDismissBubbleView: NSView {
    var palette: KeyKeyThemePalette?
    var text: String = ""
    var fontSize: CGFloat = 13
    var onMouseDownDismiss: (() -> Void)?

    override var isFlipped: Bool { true }

    override func mouseDown(with event: NSEvent) {
        onMouseDownDismiss?()
    }

    override func rightMouseDown(with event: NSEvent) {
        onMouseDownDismiss?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let pal = palette else { return }
        let bgPath = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        pal.background.setFill()
        bgPath.fill()
        pal.border.setStroke()
        bgPath.lineWidth = 1.0
        bgPath.stroke()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .medium),
            .foregroundColor: pal.primaryText
        ]
        let textRect = bounds.insetBy(dx: 12, dy: 7)
        (text as NSString).draw(in: textRect, withAttributes: attrs)
    }
}

public final class KeyKeyToolTipAndToastController {
    public static let kToolTipHoldMs: Int = 10_000
    public static let kStatusToastHoldMs: Int = 750

    private var toolTipPanel: NSPanel?
    private var toolTipView: ClickDismissBubbleView?
    private var toolTipTimer: Timer?

    private var toastPanel: NSPanel?
    private var toastView: ClickDismissBubbleView?
    private var toastTimer: Timer?
    internal var hostToolTipPanel: NSPanel? { toolTipPanel }
    internal var hostToastPanel: NSPanel? { toastPanel }

    public private(set) var isToolTipVisible: Bool = false
    public private(set) var isToastVisible: Bool = false
    public private(set) var lastToolTipText: String = ""
    public private(set) var lastToolTipHoldMs: Int = 0
    public private(set) var lastToastHoldMs: Int = 0

    public init() {}

    private func makePanel() -> (NSPanel, ClickDismissBubbleView) {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 36),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.level = .popUpMenu
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = ClickDismissBubbleView(frame: panel.contentView?.bounds ?? .zero)
        view.autoresizingMask = [.width, .height]
        panel.contentView = view
        return (panel, view)
    }

    private func measureBubble(text: String, fontSize: CGFloat, maxWidth: CGFloat) -> NSSize {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .medium)
        ]
        let rect = (text as NSString).boundingRect(
            with: NSSize(width: maxWidth, height: 400),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        return NSSize(width: ceil(rect.width) + 26, height: max(30, ceil(rect.height) + 16))
    }

    /// Shows the Reverse-Lookup (`反查`) tooltip for 10,000 ms (dismissed immediately on click/next-key/popup toggle).
    public func showToolTip(
        text: String,
        caretRect: NSRect,
        appearance: KeyKeyAppearanceSettings,
        headlessTestMode: Bool = false
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            dismissToolTip()
            return
        }
        toolTipTimer?.invalidate()
        lastToolTipText = trimmed
        lastToolTipHoldMs = Self.kToolTipHoldMs
        isToolTipVisible = true

        if !headlessTestMode {
            if toolTipPanel == nil {
                let (p, v) = makePanel()
                v.onMouseDownDismiss = { [weak self] in self?.dismissToolTip() }
                toolTipPanel = p
                toolTipView = v
            }
            let pal = KeyKeyThemePalette.resolve(appearance: appearance)
            let fontSize = CGFloat(max(12, min(20, appearance.candidateFontSize - 1)))
            let sz = measureBubble(text: trimmed, fontSize: fontSize, maxWidth: 420)
            let origin = KeyKeyPanelPositioning.anchorBelowOrAbove(panelSize: sz, caretRect: caretRect, verticalGap: 10)
            toolTipView?.palette = pal
            toolTipView?.text = trimmed
            toolTipView?.fontSize = fontSize
            toolTipPanel?.setFrame(NSRect(origin: origin, size: sz), display: true)
            toolTipView?.needsDisplay = true
            toolTipPanel?.orderFrontRegardless()
        }

        toolTipTimer = Timer.scheduledTimer(withTimeInterval: Double(Self.kToolTipHoldMs) / 1000.0, repeats: false) { [weak self] _ in
            self?.dismissToolTip()
        }
    }

    public func dismissToolTip() {
        toolTipTimer?.invalidate()
        toolTipTimer = nil
        isToolTipVisible = false
        toolTipPanel?.orderOut(nil)
    }

    /// Shows a brief 750 ms mode-switch toast (only when `ShouldUseNotifyWindow == true`).
    public func showStatusToast(
        text: String,
        caretRect: NSRect,
        appearance: KeyKeyAppearanceSettings,
        headlessTestMode: Bool = false
    ) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, appearance.showNotifyWindow else { return }
        toastTimer?.invalidate()
        lastToastHoldMs = Self.kStatusToastHoldMs
        isToastVisible = true

        if !headlessTestMode {
            if toastPanel == nil {
                let (p, v) = makePanel()
                v.onMouseDownDismiss = { [weak self] in self?.dismissToast() }
                toastPanel = p
                toastView = v
            }
            let pal = KeyKeyThemePalette.resolve(appearance: appearance)
            let sz = measureBubble(text: trimmed, fontSize: 14, maxWidth: 280)
            let visible = KeyKeyPanelPositioning.screenFrame(containing: caretRect.origin)
            let origin = NSPoint(
                x: floor(visible.midX - sz.width * 0.5),
                y: floor(visible.minY + 110)
            )
            toastView?.palette = pal
            toastView?.text = trimmed
            toastView?.fontSize = 14
            toastPanel?.setFrame(NSRect(origin: origin, size: sz), display: true)
            toastView?.needsDisplay = true
            toastPanel?.orderFrontRegardless()
        }

        toastTimer = Timer.scheduledTimer(withTimeInterval: Double(Self.kStatusToastHoldMs) / 1000.0, repeats: false) { [weak self] _ in
            self?.dismissToast()
        }
    }

    public func dismissToast() {
        toastTimer?.invalidate()
        toastTimer = nil
        isToastVisible = false
        toastPanel?.orderOut(nil)
    }

    public func dismissAll() {
        dismissToolTip()
        dismissToast()
    }
}
