import AppKit

// MARK: - Draggable Floating Status Bar Panel

public struct KeyKeyFloatingBarState {
    public var imId: String
    public var imName: String
    public var isAlphanumeric: Bool
    public var isFullWidth: Bool
    public var isSimplified: Bool
    public var appearance: KeyKeyAppearanceSettings

    public init(
        imId: String = "",
        imName: String,
        isAlphanumeric: Bool,
        isFullWidth: Bool,
        isSimplified: Bool,
        appearance: KeyKeyAppearanceSettings
    ) {
        self.imId = imId
        self.imName = imName
        self.isAlphanumeric = isAlphanumeric
        self.isFullWidth = isFullWidth
        self.isSimplified = isSimplified
        self.appearance = appearance
    }

    public var badge: String {
        return KeyKeyLocalization.inputMethodBadge(identifier: imId, localizedName: imName)
    }
}

private final class FloatingBarView: NSView {
    var state: KeyKeyFloatingBarState?
    var palette = KeyKeyThemePalette.resolve(appearance: KeyKeyAppearanceSettings())
    var emblemImage: NSImage = KeyKeyIconRenderer.renderAppEmblem(size: 20)

    var onCycleIM: (() -> Void)?
    var onToggleAlpha: (() -> Void)?
    var onToggleFullWidth: (() -> Void)?
    var onToggleSimplified: (() -> Void)?
    var onToggleSymbols: (() -> Void)?
    var onToggleKeyboard: (() -> Void)?
    var onShowMenu: ((NSView, NSPoint) -> Void)?
    var onDragFinished: ((NSPoint) -> Void)?

    private var imRect: NSRect = .zero
    private var alphaRect: NSRect = .zero
    private var widthRect: NSRect = .zero
    private var simpRect: NSRect = .zero
    private var symRect: NSRect = .zero
    private var kbdRect: NSRect = .zero
    private var gearRect: NSRect = .zero

    private var dragStartMouse: NSPoint = .zero
    private var dragStartWindowOrigin: NSPoint = .zero
    private var isDragging: Bool = false

    override var isFlipped: Bool { true }
    var hasVisibleWidthPill: Bool { widthRect.width > 0 }
    var currentKeyboardPillRect: NSRect { kbdRect }

    public func computeLayoutSize() -> NSSize {
        imRect = .zero; alphaRect = .zero; widthRect = .zero
        simpRect = .zero; symRect = .zero; kbdRect = .zero; gearRect = .zero
        guard let st = state else { return NSSize(width: 240, height: 32) }

        let h: CGFloat = 32
        let pillH: CGFloat = 22
        let pillY: CGFloat = (h - pillH) * 0.5
        var x: CGFloat = 8

        // Emblem
        x += 22 + 6

        // IM name / mini badge pill
        let imFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let imText = st.appearance.floatingBarMiniMode ? st.badge : st.imName
        let minPillW: CGFloat = st.appearance.floatingBarMiniMode ? 26 : 36
        let imW = max(minPillW, ceil((imText as NSString).size(withAttributes: [.font: imFont]).width) + 14)
        imRect = NSRect(x: x, y: pillY, width: imW, height: pillH)
        x += imW + 4

        // SYSTEM_KNOWLEDGE.md §10: Hide [中/英] pill when CapsLock drives alphanumeric mode
        if !st.appearance.capsLockAlphanumeric {
            alphaRect = NSRect(x: x, y: pillY, width: 26, height: pillH)
            x += 30
        }

        // KeyKeyWin v1.0.28 (#25): Keep Half/Full-Width pill visible in both Full and Mini modes
        widthRect = NSRect(x: x, y: pillY, width: 26, height: pillH)
        x += 30

        if !st.appearance.floatingBarMiniMode {
            simpRect = NSRect(x: x, y: pillY, width: 26, height: pillH)
            x += 30
            symRect = NSRect(x: x, y: pillY, width: 26, height: pillH)
            x += 30
            kbdRect = NSRect(x: x, y: pillY, width: 26, height: pillH)
            x += 30
        }

        gearRect = NSRect(x: x, y: pillY, width: 26, height: pillH)
        x += 26 + 8
        return NSSize(width: x, height: h)
    }

    override func mouseDown(with event: NSEvent) {
        dragStartMouse = NSEvent.mouseLocation
        dragStartWindowOrigin = window?.frame.origin ?? .zero
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let win = window else { return }
        let cur = NSEvent.mouseLocation
        let dx = cur.x - dragStartMouse.x
        let dy = cur.y - dragStartMouse.y
        if hypot(dx, dy) > 3 {
            isDragging = true
        }
        if isDragging {
            win.setFrameOrigin(NSPoint(x: dragStartWindowOrigin.x + dx, y: dragStartWindowOrigin.y + dy))
        }
    }

    override func mouseUp(with event: NSEvent) {
        if isDragging {
            isDragging = false
            if let origin = window?.frame.origin {
                onDragFinished?(origin)
            }
            return
        }
        let pt = convert(event.locationInWindow, from: nil)
        if imRect.contains(pt) { onCycleIM?() }
        else if alphaRect.contains(pt) { onToggleAlpha?() }
        else if widthRect.contains(pt) { onToggleFullWidth?() }
        else if simpRect.contains(pt) { onToggleSimplified?() }
        else if symRect.contains(pt) { onToggleSymbols?() }
        else if kbdRect.contains(pt) { onToggleKeyboard?() }
        else if gearRect.contains(pt) { onShowMenu?(self, NSPoint(x: gearRect.minX, y: gearRect.maxY + 4)) }
    }

    override func rightMouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        onShowMenu?(self, pt)
    }

    private func drawPill(_ rect: NSRect, text: String, active: Bool = false) {
        guard rect.width > 0 else { return }
        let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
        (active ? palette.highlightBackground : palette.pillBackground).setFill()
        path.fill()
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: active ? palette.highlightText : palette.pillText
        ]
        let sz = (text as NSString).size(withAttributes: attrs)
        (text as NSString).draw(
            at: NSPoint(x: rect.minX + (rect.width - sz.width) * 0.5, y: rect.minY + (rect.height - sz.height) * 0.5),
            withAttributes: attrs
        )
    }

    private func drawKeyboardPill(_ rect: NSRect, active: Bool = false) {
        guard rect.width > 0 else { return }
        let path = NSBezierPath(roundedRect: rect, xRadius: 5, yRadius: 5)
        (active ? palette.highlightBackground : palette.pillBackground).setFill()
        path.fill()

        // Crisp vector mini-keyboard matching KeyKeyWin (FloatingBarWindow.cpp) across all DPIs/themes.
        let fg = active ? palette.highlightText : palette.pillText
        let cx = rect.midX
        let cy = rect.midY
        let kw: CGFloat = 15.2
        let kh: CGFloat = 10.6
        let kLeft = cx - kw * 0.5
        let kTop = cy - kh * 0.5

        let chassis = NSBezierPath(
            roundedRect: NSRect(x: kLeft, y: kTop, width: kw, height: kh),
            xRadius: 2.0,
            yRadius: 2.0
        )
        chassis.lineWidth = 1.25
        fg.setStroke()
        chassis.stroke()

        let keyW: CGFloat = 1.55
        let keyH: CGFloat = 1.35
        let rowY: [CGFloat] = [kTop + 3.0, kTop + 5.35]
        let colX: [CGFloat] = [cx - 4.5, cx - 1.5, cx + 1.5, cx + 4.5]
        fg.setFill()
        for ky in rowY {
            for kx in colX {
                NSRect(x: kx - keyW * 0.5, y: ky - keyH * 0.5, width: keyW, height: keyH).fill()
            }
        }
        let sbY = kTop + 7.85
        NSRect(x: cx - 3.6, y: sbY - keyH * 0.5, width: 7.2, height: keyH).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let st = state else { return }
        let alpha: CGFloat = st.appearance.transparentStatusBar ? 0.80 : 0.96
        let outer = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
        palette.background.withAlphaComponent(alpha).setFill()
        outer.fill()
        palette.border.setStroke()
        outer.lineWidth = 1.0
        outer.stroke()

        emblemImage.draw(in: NSRect(x: 8, y: 6, width: 20, height: 20))

        let imLabel = st.appearance.floatingBarMiniMode ? st.badge : st.imName
        drawPill(imRect, text: imLabel, active: false)
        if alphaRect.width > 0 {
            drawPill(alphaRect, text: st.isAlphanumeric ? "英" : "中", active: !st.isAlphanumeric)
        }
        if widthRect.width > 0 {
            let widthLabel = KeyKeyLocalization.isEnglish(st.appearance.uiLanguage)
                ? (st.isFullWidth ? "F" : "H")
                : (st.isFullWidth ? "全" : "半")
            drawPill(widthRect, text: widthLabel, active: st.isFullWidth)
        }
        if simpRect.width > 0 {
            drawPill(simpRect, text: st.isSimplified ? "簡" : "繁", active: st.isSimplified)
        }
        if symRect.width > 0 {
            drawPill(symRect, text: "☺", active: false)
        }
        if kbdRect.width > 0 {
            drawKeyboardPill(kbdRect, active: false)
        }
        drawPill(gearRect, text: "⚙", active: false)
    }
}

public final class KeyKeyFloatingBarController {
    private var panel: NSPanel?
    private var view: FloatingBarView?
    private var hasPositioned: Bool = false

    public var onCycleIM: (() -> Void)?
    public var onToggleAlpha: (() -> Void)?
    public var onToggleFullWidth: (() -> Void)?
    public var onToggleSimplified: (() -> Void)?
    public var onToggleSymbols: (() -> Void)?
    public var onToggleKeyboard: (() -> Void)?
    public var onBuildMenu: (() -> NSMenu)?
    public var onPersistPosition: ((Int, Int) -> Void)?

    public var isVisible: Bool { panel?.isVisible ?? false }
    public var currentFrame: NSRect { panel?.frame ?? .zero }
    public var panelStyleMask: NSWindow.StyleMask { panel?.styleMask ?? [] }
    public var panelHidesOnDeactivate: Bool { panel?.hidesOnDeactivate ?? true }
    public var panelCollectionBehavior: NSWindow.CollectionBehavior { panel?.collectionBehavior ?? [] }
    public var panelLevel: NSWindow.Level { panel?.level ?? .normal }
    public var hasVisibleWidthPill: Bool { view?.hasVisibleWidthPill ?? false }
    public var currentImBadge: String { view?.state?.badge ?? "" }
    internal var keyboardPillRect: NSRect { view?.currentKeyboardPillRect ?? .zero }
    internal var hostPanel: NSPanel? { panel }

    public init() {}

    private func ensurePanel() {
        if panel != nil { return }
        let p = NSPanel(
            contentRect: NSRect(x: 100, y: 100, width: 280, height: 32),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.level = .statusBar
        p.becomesKeyOnlyIfNeeded = true
        p.canHide = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let v = FloatingBarView(frame: p.contentView?.bounds ?? .zero)
        v.autoresizingMask = [.width, .height]
        v.onCycleIM = { [weak self] in self?.onCycleIM?() }
        v.onToggleAlpha = { [weak self] in self?.onToggleAlpha?() }
        v.onToggleFullWidth = { [weak self] in self?.onToggleFullWidth?() }
        v.onToggleSimplified = { [weak self] in self?.onToggleSimplified?() }
        v.onToggleSymbols = { [weak self] in self?.onToggleSymbols?() }
        v.onToggleKeyboard = { [weak self] in self?.onToggleKeyboard?() }
        v.onShowMenu = { [weak self] anchorView, pt in
            guard let menu = self?.onBuildMenu?() else { return }
            menu.popUp(positioning: nil, at: pt, in: anchorView)
        }
        v.onDragFinished = { [weak self] origin in
            self?.onPersistPosition?(Int(origin.x), Int(origin.y))
        }
        p.contentView = v
        panel = p
        view = v
    }

    public func update(state: KeyKeyFloatingBarState) {
        guard state.appearance.showFloatingBar else {
            hide()
            return
        }
        ensurePanel()
        guard let panel = panel, let v = view else { return }
        v.state = state
        v.palette = KeyKeyThemePalette.resolve(appearance: state.appearance)
        let size = v.computeLayoutSize()

        var origin = panel.frame.origin
        if !hasPositioned {
            let screen = NSScreen.main?.visibleFrame
                ?? NSScreen.screens.first?.visibleFrame
                ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            if state.appearance.floatingBarPosX >= 0 && state.appearance.floatingBarPosY >= 0 {
                origin = NSPoint(
                    x: max(screen.minX + 8, min(CGFloat(state.appearance.floatingBarPosX), screen.maxX - size.width - 8)),
                    y: max(screen.minY + 8, min(CGFloat(state.appearance.floatingBarPosY), screen.maxY - size.height - 8))
                )
            } else {
                origin = NSPoint(x: screen.maxX - size.width - 24, y: screen.minY + 48)
            }
            hasPositioned = true
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        v.needsDisplay = true
        panel.orderFrontRegardless()
    }

    public func hide() {
        panel?.orderOut(nil)
    }
}
