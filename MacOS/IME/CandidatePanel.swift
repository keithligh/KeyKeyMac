import AppKit

// MARK: - Non-Activating Candidate Window (Vertical / Horizontal, Header Preedit, Locked vs Live)

private final class CandidateContentView: NSView {
    var snapshot = KeyKeyStepSnapshot()
    var appearanceSettings = KeyKeyAppearanceSettings()
    var palette = KeyKeyThemePalette.resolve(appearance: KeyKeyAppearanceSettings())

    var onSelectPageIndex: ((Int) -> Void)?
    var onChangePage: ((Bool) -> Void)?

    private var itemRects: [NSRect] = []
    private var prevPageRect: NSRect = .zero
    private var nextPageRect: NSRect = .zero

    override var isFlipped: Bool { true }

    var candidateFontPointSize: CGFloat {
        CGFloat(max(11, min(32, appearanceSettings.candidateFontSize)))
    }

    private var candidateFont: NSFont {
        NSFont.systemFont(ofSize: candidateFontPointSize, weight: .regular)
    }

    private var keyFont: NSFont {
        NSFont.monospacedDigitSystemFont(ofSize: CGFloat(max(10, min(28, appearanceSettings.candidateFontSize - 2))), weight: .semibold)
    }

    private var headerFont: NSFont {
        NSFont.systemFont(ofSize: CGFloat(max(11, min(28, appearanceSettings.candidateFontSize - 1))), weight: .medium)
    }

    private var annotationFont: NSFont {
        let sz = max(10, min(22, Int((Double(candidateFontPointSize) * 0.72).rounded())))
        return NSFont.systemFont(ofSize: CGFloat(sz), weight: .regular)
    }

    fileprivate func annotationForIndex(_ idx: Int, horizontal: Bool) -> String {
        guard idx < snapshot.candidateAnnotations.count else { return "" }
        return KeyKeyCandidatePanelController.formatCandidateAnnotation(
            snapshot.candidateAnnotations[idx],
            horizontal: horizontal
        )
    }

    fileprivate func labelForIndex(_ idx: Int) -> String {
        if idx < snapshot.selectionKeys.count {
            return KeyKeyCandidatePanelController.formatSelectionKeyLabel(snapshot.selectionKeys[idx])
        }
        return idx < 9 ? "\(idx + 1)" : "0"
    }

    public func computeLayoutSize() -> NSSize {
        itemRects.removeAll(keepingCapacity: true)
        prevPageRect = .zero
        nextPageRect = .zero

        let pad: CGFloat = 8
        let font = candidateFont
        let kFont = keyFont
        let hFont = headerFont
        let lineH = ceil(font.ascender - font.descender + font.leading) + 10
        var y: CGFloat = pad

        let hasHeader = !snapshot.candidateHeader.isEmpty
        var headerWidth: CGFloat = 0
        if hasHeader {
            let hSz = (snapshot.candidateHeader as NSString).size(withAttributes: [.font: hFont])
            headerWidth = ceil(hSz.width) + pad * 2 + 8
            y += ceil(hFont.ascender - hFont.descender + hFont.leading) + 10
        }

        let horizontal = snapshot.candidateHorizontal || appearanceSettings.horizontalCandidatePanel
        let count = snapshot.candidates.count
        let aFont = annotationFont

        if horizontal {
            var x: CGFloat = pad
            for i in 0..<count {
                let keyStr = labelForIndex(i)
                let candStr = snapshot.candidates[i]
                let annStr = annotationForIndex(i, horizontal: true)
                let kW = ceil((keyStr as NSString).size(withAttributes: [.font: kFont]).width)
                let cW = ceil((candStr as NSString).size(withAttributes: [.font: font]).width)
                let aW: CGFloat = annStr.isEmpty
                    ? 0
                    : ceil((annStr as NSString).size(withAttributes: [.font: aFont]).width) + 6
                let w = kW + cW + aW + 20
                itemRects.append(NSRect(x: x, y: y, width: w, height: lineH))
                x += w + 4
            }
            var totalW = max(headerWidth, x + pad)
            if snapshot.pageCount > 1 {
                let pageW: CGFloat = 74
                prevPageRect = NSRect(x: totalW, y: y + 2, width: 20, height: lineH - 4)
                nextPageRect = NSRect(x: totalW + 50, y: y + 2, width: 20, height: lineH - 4)
                totalW += pageW + pad
            }
            return NSSize(width: max(120, totalW), height: y + lineH + pad)
        } else {
            var maxRowW: CGFloat = max(140, headerWidth)
            for i in 0..<count {
                let keyStr = labelForIndex(i)
                let candStr = snapshot.candidates[i]
                let annStr = annotationForIndex(i, horizontal: false)
                let kW = ceil((keyStr as NSString).size(withAttributes: [.font: kFont]).width)
                let cW = ceil((candStr as NSString).size(withAttributes: [.font: font]).width)
                let aW: CGFloat = annStr.isEmpty
                    ? 0
                    : ceil((annStr as NSString).size(withAttributes: [.font: aFont]).width) + 14
                maxRowW = max(maxRowW, kW + cW + aW + 34 + pad * 2)
            }
            for _ in 0..<count {
                itemRects.append(NSRect(x: pad, y: y, width: maxRowW - pad * 2, height: lineH))
                y += lineH + 2
            }
            if snapshot.pageCount > 1 {
                let footerH: CGFloat = 24
                prevPageRect = NSRect(x: pad, y: y + 2, width: 24, height: footerH - 2)
                nextPageRect = NSRect(x: maxRowW - pad - 24, y: y + 2, width: 24, height: footerH - 2)
                y += footerH + 4
            }
            return NSSize(width: maxRowW, height: y + pad)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if prevPageRect.contains(pt) {
            onChangePage?(false)
            return
        }
        if nextPageRect.contains(pt) {
            onChangePage?(true)
            return
        }
        for (idx, rect) in itemRects.enumerated() where rect.contains(pt) {
            onSelectPageIndex?(idx)
            return
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let pal = palette
        let outer = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 9, yRadius: 9)
        pal.background.setFill()
        outer.fill()
        pal.border.setStroke()
        outer.lineWidth = 1.0
        outer.stroke()

        let pad: CGFloat = 8
        let font = candidateFont
        let kFont = keyFont
        let hFont = headerFont

        // SmartCantonese live phonetic preedit header
        if !snapshot.candidateHeader.isEmpty {
            let headerH = ceil(hFont.ascender - hFont.descender + hFont.leading) + 8
            let headerRect = NSRect(x: 1, y: 1, width: bounds.width - 2, height: headerH)
            let hPath = NSBezierPath(roundedRect: headerRect, xRadius: 8, yRadius: 8)
            pal.headerBackground.setFill()
            hPath.fill()
            let hAttrs: [NSAttributedString.Key: Any] = [
                .font: hFont,
                .foregroundColor: pal.headerText
            ]
            (snapshot.candidateHeader as NSString).draw(at: NSPoint(x: pad + 4, y: 5), withAttributes: hAttrs)
        }

        // Candidate items
        let horizontal = snapshot.candidateHorizontal || appearanceSettings.horizontalCandidatePanel
        let aFont = annotationFont
        for (i, rect) in itemRects.enumerated() where i < snapshot.candidates.count {
            let isHighlighted = (i == snapshot.highlightedCandidateIndex)
            let isLocked = snapshot.candidateInControl
            if isHighlighted {
                let hlPath = NSBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6)
                (isLocked ? pal.highlightBackground : pal.liveUnfocusedHighlightBackground).setFill()
                hlPath.fill()
            }

            let keyStr = labelForIndex(i)
            let isMaskedDot = (keyStr == "\u{00B7}")
            let textColor: NSColor = (isHighlighted && isLocked) ? pal.highlightText : pal.primaryText
            let keyColor: NSColor = (isHighlighted && isLocked)
                ? pal.highlightText.withAlphaComponent(0.85)
                : (isMaskedDot ? pal.secondaryText.withAlphaComponent(0.6) : pal.secondaryText)
            let annColor: NSColor = (isHighlighted && isLocked)
                ? pal.highlightText.withAlphaComponent(0.78)
                : pal.secondaryText

            let kAttrs: [NSAttributedString.Key: Any] = [.font: kFont, .foregroundColor: keyColor]
            let cAttrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
            let kSz = (keyStr as NSString).size(withAttributes: kAttrs)
            let cSz = (snapshot.candidates[i] as NSString).size(withAttributes: cAttrs)

            (keyStr as NSString).draw(
                at: NSPoint(x: rect.minX + 8, y: rect.minY + (rect.height - kSz.height) * 0.5),
                withAttributes: kAttrs
            )
            let candX = rect.minX + 8 + kSz.width + 6
            (snapshot.candidates[i] as NSString).draw(
                at: NSPoint(x: candX, y: rect.minY + (rect.height - cSz.height) * 0.5),
                withAttributes: cAttrs
            )

            let annStr = annotationForIndex(i, horizontal: horizontal)
            if !annStr.isEmpty {
                let aAttrs: [NSAttributedString.Key: Any] = [.font: aFont, .foregroundColor: annColor]
                let aSz = (annStr as NSString).size(withAttributes: aAttrs)
                let annX: CGFloat = horizontal
                    ? (candX + cSz.width + 5)
                    : max(candX + cSz.width + 8, rect.maxX - 8 - aSz.width)
                (annStr as NSString).draw(
                    at: NSPoint(x: annX, y: rect.minY + (rect.height - aSz.height) * 0.5),
                    withAttributes: aAttrs
                )
            }
        }

        // Page indicator & arrows
        if snapshot.pageCount > 1 {
            let footerAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium),
                .foregroundColor: pal.secondaryText
            ]
            ("◀" as NSString).draw(at: NSPoint(x: prevPageRect.minX + 4, y: prevPageRect.minY + 3), withAttributes: footerAttrs)
            ("▶" as NSString).draw(at: NSPoint(x: nextPageRect.minX + 4, y: nextPageRect.minY + 3), withAttributes: footerAttrs)
            let pageStr = "\(snapshot.currentPage + 1)/\(snapshot.pageCount)"
            let pSz = (pageStr as NSString).size(withAttributes: footerAttrs)
            let midX = (prevPageRect.maxX + nextPageRect.minX - pSz.width) * 0.5
            (pageStr as NSString).draw(at: NSPoint(x: midX, y: prevPageRect.minY + 3), withAttributes: footerAttrs)
        }
    }
}

public final class KeyKeyCandidatePanelController {
    /// Matches upstream KeyKeyWin `FormatSelectionKeyLabel` (`CandidateWindow.cpp`):
    /// renders Shift+1..9 Associated Phrase / shifted `.cin` selection keys as `⇧1`–`⇧9`
    /// and leading-space selection keys as `␣`.
    public static func formatSelectionKeyLabel(_ keyCh: Character) -> String {
        switch keyCh {
        case "!": return "\u{21E7}1"
        case "@": return "\u{21E7}2"
        case "#": return "\u{21E7}3"
        case "$": return "\u{21E7}4"
        case "%": return "\u{21E7}5"
        case "^": return "\u{21E7}6"
        case "&": return "\u{21E7}7"
        case "*": return "\u{21E7}8"
        case "(": return "\u{21E7}9"
        case " ": return "\u{2423}"
        default:  return String(keyCh)
        }
    }

    /// Matches upstream KeyKeyWin `FormatCandidateAnnotationForMode` (`CandidateWindow.cpp`):
    /// vertical mode displays full `<key> · 倉 / 粵 / 英譯 / EN`; horizontal mode displays compact
    /// source tags (`倉`, `粵`, `譯`, `譯·粵`, `EN`) while preserving dynamic Cangjie remaining-radical
    /// hints (e.g. `grmbc (+金) · 倉` -> `+金·倉`).
    public static func formatCandidateAnnotation(_ raw: String, horizontal: Bool) -> String {
        if raw.isEmpty { return "" }
        if !horizontal { return raw }
        let sep = " \u{00B7} "
        let sepRange = raw.range(of: sep, options: .backwards)
        var tag = sepRange != nil ? String(raw[sepRange!.upperBound...]) : raw
        if tag == "英譯" {
            tag = "譯"
        } else if tag == "英译" {
            tag = "译"
        } else if tag == "英譯\u{00B7}粵" {
            tag = "譯\u{00B7}粵"
        } else if tag == "英译\u{00B7}粤" {
            tag = "译\u{00B7}粤"
        }
        if let range = sepRange {
            let prefix = raw[..<range.lowerBound]
            if let hintStart = prefix.range(of: "(+", options: .backwards),
               let hintEnd = prefix[hintStart.upperBound...].firstIndex(of: ")"),
               hintEnd > hintStart.upperBound {
                let rem = "+" + String(prefix[hintStart.upperBound..<hintEnd])
                return "\(rem)\u{00B7}\(tag)"
            }
        }
        return tag
    }

    private var panel: NSPanel?
    private var contentView: CandidateContentView?
    internal var hostPanel: NSPanel? { panel }
    public var isVisible: Bool { panel?.isVisible ?? false }
    public var currentFrame: NSRect { panel?.frame ?? .zero }
    public var currentCandidateFontPointSize: CGFloat { contentView?.candidateFontPointSize ?? 14 }
    public var currentCandidates: [String] { contentView?.snapshot.candidates ?? [] }
    public var currentDisplayedKeyLabels: [String] {
        guard isVisible, let view = contentView, view.snapshot.candidateVisible else { return [] }
        return (0..<view.snapshot.candidates.count).map { view.labelForIndex($0) }
    }
    public var currentDisplayedAnnotations: [String] {
        guard isVisible, let view = contentView, view.snapshot.candidateVisible else { return [] }
        let horizontal = view.snapshot.candidateHorizontal || view.appearanceSettings.horizontalCandidatePanel
        return (0..<view.snapshot.candidates.count).map { view.annotationForIndex($0, horizontal: horizontal) }
    }

    public var onSelectPageIndex: ((Int) -> Void)?
    public var onChangePage: ((Bool) -> Void)?

    public init() {}

    private func ensurePanel() {
        if panel != nil { return }
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 180),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = .popUpMenu
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.hidesOnDeactivate = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        let view = CandidateContentView(frame: p.contentView?.bounds ?? .zero)
        view.autoresizingMask = [.width, .height]
        view.onSelectPageIndex = { [weak self] idx in self?.onSelectPageIndex?(idx) }
        view.onChangePage = { [weak self] next in self?.onChangePage?(next) }
        p.contentView = view
        panel = p
        contentView = view
    }

    public func update(snapshot: KeyKeyStepSnapshot, appearance: KeyKeyAppearanceSettings, caretRect: NSRect) {
        guard snapshot.candidateVisible && !snapshot.candidates.isEmpty else {
            hide()
            return
        }
        ensurePanel()
        guard let panel = panel, let view = contentView else { return }
        view.snapshot = snapshot
        view.appearanceSettings = appearance
        view.palette = KeyKeyThemePalette.resolve(appearance: appearance)
        let size = view.computeLayoutSize()
        let origin = KeyKeyPanelPositioning.anchorBelowOrAbove(panelSize: size, caretRect: caretRect, verticalGap: 6)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        view.needsDisplay = true
        panel.orderFrontRegardless()
    }

    public func hide() {
        panel?.orderOut(nil)
    }
}
