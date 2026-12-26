import AppKit
import CoreGraphics
import Foundation
import SwiftUI

// MARK: - Production Retina Screenshot Generator for KeyKeyMac READMEs
// Renders real production AppKit IME panels and SwiftUI KeyKeyPreferences views
// at Retina resolution with zero Screen Recording TCC prompts and zero personal user data.

@MainActor
private enum ScreenshotCanvas {
    static func makeBitmap(logicalSize: NSSize, scale: CGFloat) -> NSBitmapImageRep {
        let pxW = max(1, Int(round(logicalSize.width * scale)))
        let pxH = max(1, Int(round(logicalSize.height * scale)))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            fatalError("Failed to allocate NSBitmapImageRep (\(pxW)x\(pxH))")
        }
        rep.size = logicalSize
        return rep
    }

    static func pumpRunLoop(_ seconds: TimeInterval = 0.16) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    static func captureView(
        _ view: NSView,
        window: NSWindow,
        appearanceName: NSAppearance.Name = .aqua,
        scale: CGFloat = 2.0,
        pumpSeconds: TimeInterval = 0.18,
        activateWindow: Bool = false
    ) -> NSImage {
        let appearance = NSAppearance(named: appearanceName)
        window.appearance = appearance
        view.appearance = appearance
        window.alphaValue = 0.0
        if activateWindow {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
        } else {
            window.orderFrontRegardless()
        }
        window.layoutIfNeeded()
        view.layoutSubtreeIfNeeded()
        pumpRunLoop(pumpSeconds)
        window.layoutIfNeeded()
        view.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        pumpRunLoop(0.06)

        let bounds = view.bounds
        let rep = makeBitmap(logicalSize: bounds.size, scale: scale)
        if let app = appearance {
            app.performAsCurrentDrawingAppearance {
                view.cacheDisplay(in: bounds, to: rep)
            }
        } else {
            view.cacheDisplay(in: bounds, to: rep)
        }
        window.orderOut(nil)

        let img = NSImage(size: bounds.size)
        img.addRepresentation(rep)
        return img
    }

    static func drawImageWithShadow(
        _ image: NSImage,
        in rect: NSRect,
        shadowBlur: CGFloat = 10,
        shadowYOffset: CGFloat = -3,
        shadowAlpha: CGFloat = 0.16
    ) {
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor(calibratedWhite: 0.0, alpha: shadowAlpha)
        shadow.shadowBlurRadius = shadowBlur
        shadow.shadowOffset = NSSize(width: 0, height: shadowYOffset)
        shadow.set()
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)])
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Wraps a captured contentView inside authentic macOS window chrome (titlebar + traffic lights + rounded border).
    static func wrapInMacWindowChrome(
        contentImage: NSImage,
        title: String,
        isDark: Bool,
        isUtility: Bool,
        titlebarHeight: CGFloat,
        scale: CGFloat
    ) -> NSImage {
        let contentW = contentImage.size.width
        let contentH = contentImage.size.height
        let winW = contentW
        let winH = titlebarHeight + contentH
        let totalSize = NSSize(width: winW, height: winH)

        let rep = makeBitmap(logicalSize: totalSize, scale: scale)
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
            fatalError("Failed to create bitmap context for window chrome")
        }
        let flippedCtx = NSGraphicsContext(cgContext: ctx.cgContext, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = flippedCtx

        let cg = flippedCtx.cgContext
        cg.translateBy(x: 0, y: totalSize.height)
        cg.scaleBy(x: 1, y: -1)
        cg.interpolationQuality = .high

        let cornerRadius: CGFloat = isUtility ? 9 : 11
        let outerRect = NSRect(x: 0.5, y: 0.5, width: winW - 1, height: winH - 1)
        let clipPath = NSBezierPath(roundedRect: outerRect, xRadius: cornerRadius, yRadius: cornerRadius)

        NSGraphicsContext.saveGraphicsState()
        clipPath.addClip()

        // Base window fill
        (isDark ? NSColor(calibratedRed: 0.145, green: 0.148, blue: 0.160, alpha: 1.0)
                : NSColor(calibratedRed: 0.965, green: 0.968, blue: 0.975, alpha: 1.0)).setFill()
        outerRect.fill()

        // Titlebar background
        let tbRect = NSRect(x: 0, y: 0, width: winW, height: titlebarHeight)
        let tbTop = isDark ? NSColor(calibratedRed: 0.21, green: 0.215, blue: 0.23, alpha: 1.0)
                           : NSColor(calibratedRed: 0.955, green: 0.96, blue: 0.97, alpha: 1.0)
        let tbBot = isDark ? NSColor(calibratedRed: 0.175, green: 0.18, blue: 0.195, alpha: 1.0)
                           : NSColor(calibratedRed: 0.915, green: 0.92, blue: 0.932, alpha: 1.0)
        if let grad = NSGradient(starting: tbTop, ending: tbBot) {
            grad.draw(in: tbRect, angle: 90)
        }

        // Traffic-light buttons
        let dotDiameter: CGFloat = isUtility ? 10.5 : 12.0
        let dotY = (titlebarHeight - dotDiameter) * 0.5
        let dotColors: [NSColor] = isUtility
            ? [NSColor(calibratedRed: 1.0, green: 0.373, blue: 0.341, alpha: 1.0)]
            : [
                NSColor(calibratedRed: 1.0, green: 0.373, blue: 0.341, alpha: 1.0),
                NSColor(calibratedRed: 0.996, green: 0.737, blue: 0.180, alpha: 1.0),
                NSColor(calibratedRed: 0.157, green: 0.784, blue: 0.251, alpha: 1.0)
            ]
        for (idx, color) in dotColors.enumerated() {
            let dx = (isUtility ? 11.0 : 14.0) + CGFloat(idx) * (dotDiameter + 8.0)
            let dotRect = NSRect(x: dx, y: dotY, width: dotDiameter, height: dotDiameter)
            let p = NSBezierPath(ovalIn: dotRect)
            color.setFill()
            p.fill()
            NSColor(calibratedWhite: 0.0, alpha: 0.15).setStroke()
            p.lineWidth = 0.6
            p.stroke()
        }

        // Centered window title
        let titleAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: isUtility ? 12.0 : 13.0, weight: .semibold),
            .foregroundColor: isDark ? NSColor(calibratedWhite: 0.90, alpha: 1.0)
                                     : NSColor(calibratedWhite: 0.20, alpha: 1.0)
        ]
        let tSz = (title as NSString).size(withAttributes: titleAttrs)
        (title as NSString).draw(
            at: NSPoint(x: (winW - tSz.width) * 0.5, y: (titlebarHeight - tSz.height) * 0.5),
            withAttributes: titleAttrs
        )

        // Titlebar bottom separator
        (isDark ? NSColor(calibratedWhite: 0.08, alpha: 0.9)
                : NSColor(calibratedWhite: 0.80, alpha: 0.9)).setFill()
        NSRect(x: 0, y: titlebarHeight - 1, width: winW, height: 1).fill()

        // Content view bitmap
        contentImage.draw(
            in: NSRect(x: 0, y: titlebarHeight, width: contentW, height: contentH),
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0,
            respectFlipped: true,
            hints: [.interpolation: NSNumber(value: NSImageInterpolation.high.rawValue)]
        )

        NSGraphicsContext.restoreGraphicsState()

        // Outer hairline border
        (isDark ? NSColor(calibratedWhite: 0.34, alpha: 0.9)
                : NSColor(calibratedWhite: 0.72, alpha: 0.95)).setStroke()
        clipPath.lineWidth = 1.0
        clipPath.stroke()

        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: totalSize)
        out.addRepresentation(rep)
        return out
    }

    static func drawSectionLabel(_ text: String, at pt: NSPoint) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor(calibratedRed: 0.31, green: 0.38, blue: 0.48, alpha: 1.0),
            .kern: 0.45
        ]
        (text as NSString).draw(at: pt, withAttributes: attrs)
    }

    static func savePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "ScreenshotGen", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG for \(url.lastPathComponent)"])
        }
        try data.write(to: url, options: .atomic)
    }

    static func tintedTemplateImage(_ image: NSImage, color: NSColor, size: NSSize, scale: CGFloat) -> NSImage {
        let rep = makeBitmap(logicalSize: size, scale: scale)
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return image }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let rect = NSRect(origin: .zero, size: size)
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
        color.set()
        rect.fill(using: .sourceAtop)
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: size)
        out.addRepresentation(rep)
        return out
    }
}

@MainActor
private final class ScreenshotRenderer {
    let resourcesDir: String
    let outputDir: URL
    let tempUserDir: String
    let runtime: KeyKeyRuntime
    let categories: [KeyKeySymbolCategory]

    init(resourcesDir: String, outputDir: URL, tempUserDir: String) {
        self.resourcesDir = resourcesDir
        self.outputDir = outputDir
        self.tempUserDir = tempUserDir
        self.runtime = KeyKeyRuntime(dataDir: resourcesDir, userDir: tempUserDir)
        self.categories = runtime.symbolCategories()
    }

    // MARK: - 1. Preferences Screenshots (4 Tabs)

    func renderPreferencesTabs() throws {
        let store = PreferencesStore(userDir: tempUserDir, dataDir: resourcesDir)
        store.uiLang = "zh-HK"

        let tabSpecs: [(PreferencesTab, String, () -> Void)] = [
            (.cantonese, "prefs-cantonese.png", {
                store.cantoScheme = "NewYale"
                store.cantoFuzzyLazy = false
                store.cantoInitialAbbrev = false
                store.cantoSpaceCommitsFirst = true
                store.cantoDynamicFreq = true
                store.cantoNumericTones = false
            }),
            (.cangjie, "prefs-cangjie.png", {
                store.switchCangjieGeneration(to: 5)
            }),
            (.generic, "prefs-generic-cin.png", {
                if let relax = store.genericModules.first(where: { $0.moduleId.lowercased().contains("relaxhk") }) {
                    store.selectGenericModule(relax.moduleId)
                } else if let first = store.genericModules.first {
                    store.selectGenericModule(first.moduleId)
                }
            }),
            (.appearance, "prefs-appearance.png", {
                store.horizontalCandidatePanel = false
                store.themeMode = "Auto"
                store.candidateFontSize = 14
                store.showFloatingBar = true
            })
        ]

        let contentSize = NSSize(width: 880, height: 765)
        let window = NSWindow(
            contentRect: NSRect(origin: NSPoint(x: 40, y: 40), size: contentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.appearance = NSAppearance(named: .aqua)
        window.alphaValue = 0.0
        let hosting = NSHostingView(rootView: PreferencesRootView(store: store, onClose: {}))
        hosting.frame = NSRect(origin: .zero, size: contentSize)
        window.contentView = hosting

        let scale: CGFloat = 1.6
        let margin: CGFloat = 16
        let titlebarH: CGFloat = 30
        let title = "KeyKey — 偏好設定 (v\(KeyKeyLocalization.appVersion))"

        for (tab, filename, configure) in tabSpecs {
            store.selectTab(tab)
            configure()
            store.isDirty = false
            store.saveErrorMessage = ""

            let contentImg = ScreenshotCanvas.captureView(
                hosting,
                window: window,
                appearanceName: .aqua,
                scale: scale,
                pumpSeconds: 0.25,
                activateWindow: true
            )
            let framed = ScreenshotCanvas.wrapInMacWindowChrome(
                contentImage: contentImg,
                title: title,
                isDark: false,
                isUtility: false,
                titlebarHeight: titlebarH,
                scale: scale
            )

            let canvasSize = NSSize(
                width: framed.size.width + margin * 2,
                height: framed.size.height + margin * 2
            )
            let outRep = ScreenshotCanvas.makeBitmap(logicalSize: canvasSize, scale: scale)
            guard let ctx = NSGraphicsContext(bitmapImageRep: outRep) else { continue }
            let flipped = NSGraphicsContext(cgContext: ctx.cgContext, flipped: true)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = flipped
            let cg = flipped.cgContext
            cg.translateBy(x: 0, y: canvasSize.height)
            cg.scaleBy(x: 1, y: -1)
            NSColor(calibratedRed: 0.945, green: 0.955, blue: 0.975, alpha: 1.0).setFill()
            NSRect(origin: .zero, size: canvasSize).fill()
            ScreenshotCanvas.drawImageWithShadow(
                framed,
                in: NSRect(x: margin, y: margin - 2, width: framed.size.width, height: framed.size.height),
                shadowBlur: 14,
                shadowYOffset: -4,
                shadowAlpha: 0.20
            )
            NSGraphicsContext.restoreGraphicsState()

            try ScreenshotCanvas.savePNG(outRep, to: outputDir.appendingPathComponent(filename))
            print("[ScreenshotGen] Wrote \(filename) (\(outRep.pixelsWide)x\(outRep.pixelsHigh))")
        }
        window.orderOut(nil)
    }

    // MARK: - Helpers to Render Real Production IME Panel Controllers

    private func renderFloatingBar(
        imName: String,
        themeMode: String,
        isAlphanumeric: Bool = false,
        isFullWidth: Bool = false,
        isSimplified: Bool = false,
        miniMode: Bool = false,
        scale: CGFloat = 2.0
    ) -> NSImage {
        var app = KeyKeyAppearanceSettings()
        app.themeMode = themeMode
        app.showFloatingBar = true
        app.floatingBarMiniMode = miniMode
        app.capsLockAlphanumeric = false
        app.transparentStatusBar = false

        let ctrl = KeyKeyFloatingBarController()
        ctrl.update(state: KeyKeyFloatingBarState(
            imName: imName,
            isAlphanumeric: isAlphanumeric,
            isFullWidth: isFullWidth,
            isSimplified: isSimplified,
            appearance: app
        ))
        guard let panel = ctrl.hostPanel, let view = panel.contentView else {
            fatalError("FloatingBarController failed to create hostPanel")
        }
        let appearanceName: NSAppearance.Name = (themeMode.lowercased() == "light") ? .aqua : .darkAqua
        let img = ScreenshotCanvas.captureView(view, window: panel, appearanceName: appearanceName, scale: scale, pumpSeconds: 0.08)
        ctrl.hide()
        return img
    }

    private func renderCandidatePanel(
        candidates: [String],
        selectionKeys: String,
        header: String,
        highlightedIndex: Int,
        inControl: Bool,
        horizontal: Bool,
        pageCount: Int,
        currentPage: Int,
        themeMode: String,
        fontSize: Int = 15,
        scale: CGFloat = 2.0
    ) -> NSImage {
        var snap = KeyKeyStepSnapshot()
        snap.candidateVisible = true
        snap.candidateHorizontal = horizontal
        snap.candidates = candidates
        snap.allCandidates = candidates
        snap.selectionKeys = Array(selectionKeys)
        snap.candidateHeader = header
        snap.highlightedCandidateIndex = highlightedIndex
        snap.candidateInControl = inControl
        snap.pageCount = pageCount
        snap.currentPage = currentPage
        snap.candidatesPerPage = candidates.count

        var app = KeyKeyAppearanceSettings()
        app.themeMode = themeMode
        app.horizontalCandidatePanel = horizontal
        app.candidateFontSize = fontSize

        let ctrl = KeyKeyCandidatePanelController()
        ctrl.update(snapshot: snap, appearance: app, caretRect: NSRect(x: 200, y: 400, width: 2, height: 18))
        guard let panel = ctrl.hostPanel, let view = panel.contentView else {
            fatalError("CandidatePanelController failed to create hostPanel")
        }
        let appearanceName: NSAppearance.Name = (themeMode.lowercased() == "light") ? .aqua : .darkAqua
        let img = ScreenshotCanvas.captureView(view, window: panel, appearanceName: appearanceName, scale: scale, pumpSeconds: 0.08)
        ctrl.hide()
        return img
    }

    private func renderFloatingBuffer(text: String, themeMode: String, fontSize: Int = 16, scale: CGFloat = 2.0) -> NSImage {
        var snap = KeyKeyStepSnapshot()
        snap.composingText = text
        snap.cursorIndexUtf16 = text.utf16.count

        var app = KeyKeyAppearanceSettings()
        app.themeMode = themeMode
        app.candidateFontSize = fontSize

        let ctrl = KeyKeyFloatingInputBufferController()
        _ = ctrl.update(snapshot: snap, appearance: app, caretRect: NSRect(x: 200, y: 400, width: 2, height: 18))
        guard let panel = ctrl.hostPanel, let view = panel.contentView else {
            fatalError("FloatingInputBufferController failed to create hostPanel")
        }
        let img = ScreenshotCanvas.captureView(view, window: panel, appearanceName: .aqua, scale: scale, pumpSeconds: 0.08)
        ctrl.hide()
        return img
    }

    private func renderToast(text: String, themeMode: String, scale: CGFloat = 2.0) -> NSImage {
        var app = KeyKeyAppearanceSettings()
        app.themeMode = themeMode
        app.showNotifyWindow = true
        app.candidateFontSize = 15

        let ctrl = KeyKeyToolTipAndToastController()
        ctrl.showStatusToast(text: text, caretRect: NSRect(x: 200, y: 400, width: 2, height: 18), appearance: app)
        guard let panel = ctrl.hostToastPanel, let view = panel.contentView else {
            fatalError("ToolTipAndToastController failed to create hostToastPanel")
        }
        let appearanceName: NSAppearance.Name = (themeMode.lowercased() == "light") ? .aqua : .darkAqua
        let img = ScreenshotCanvas.captureView(view, window: panel, appearanceName: appearanceName, scale: scale, pumpSeconds: 0.08)
        ctrl.dismissToast()
        return img
    }

    private func renderToolTip(text: String, themeMode: String, scale: CGFloat = 2.0) -> NSImage {
        var app = KeyKeyAppearanceSettings()
        app.themeMode = themeMode
        app.candidateFontSize = 15

        let ctrl = KeyKeyToolTipAndToastController()
        ctrl.showToolTip(text: text, caretRect: NSRect(x: 200, y: 400, width: 2, height: 18), appearance: app)
        guard let panel = ctrl.hostToolTipPanel, let view = panel.contentView else {
            fatalError("ToolTipAndToastController failed to create hostToolTipPanel")
        }
        let appearanceName: NSAppearance.Name = (themeMode.lowercased() == "light") ? .aqua : .darkAqua
        let img = ScreenshotCanvas.captureView(view, window: panel, appearanceName: appearanceName, scale: scale, pumpSeconds: 0.08)
        ctrl.dismissToolTip()
        return img
    }

    private func renderSymbolPanel(isDark: Bool, scale: CGFloat = 2.0) -> NSImage {
        var app = KeyKeyAppearanceSettings()
        app.uiLanguage = "zh-HK"
        app.lastSymbolTablePage = 0

        let ctrl = KeyKeySymbolPanelController()
        ctrl.show(categories: categories, appearance: app, caretRect: NSRect(x: 200, y: 400, width: 2, height: 18))
        guard let panel = ctrl.hostPanel, let view = panel.contentView else {
            fatalError("SymbolPanelController failed to create hostPanel")
        }
        let appearanceName: NSAppearance.Name = isDark ? .darkAqua : .aqua
        let contentImg = ScreenshotCanvas.captureView(view, window: panel, appearanceName: appearanceName, scale: scale, pumpSeconds: 0.14)
        let title = panel.title
        ctrl.hide()
        return ScreenshotCanvas.wrapInMacWindowChrome(
            contentImage: contentImg,
            title: title,
            isDark: isDark,
            isUtility: true,
            titlebarHeight: 26,
            scale: scale
        )
    }

    private func renderPunctuationKeypad(scale: CGFloat = 2.0) -> NSImage {
        var app = KeyKeyAppearanceSettings()
        app.uiLanguage = "zh-HK"
        app.keyboardFollowCursor = true

        let ctrl = KeyKeyPunctuationKeyboardController()
        ctrl.toggle(appearance: app, caretRect: NSRect(x: 200, y: 400, width: 2, height: 18))
        guard let panel = ctrl.hostPanel, let view = panel.contentView else {
            fatalError("PunctuationKeyboardController failed to create hostPanel")
        }
        let contentImg = ScreenshotCanvas.captureView(view, window: panel, appearanceName: .aqua, scale: scale, pumpSeconds: 0.14)
        let title = panel.title
        ctrl.hide()
        return ScreenshotCanvas.wrapInMacWindowChrome(
            contentImage: contentImg,
            title: title,
            isDark: false,
            isUtility: true,
            titlebarHeight: 26,
            scale: scale
        )
    }

    // MARK: - 2. Hero Showcase (`docs/assets/hero-showcase.png`)

    func renderHeroShowcase() throws {
        // Query real Cantonese engine candidates for "go" to populate the 10-key Classic Purple panel authentically.
        let session = runtime.createSession()
        session.activate()
        var liveSnap = KeyKeyStepSnapshot()
        for ch in "go" {
            if let scalar = ch.unicodeScalars.first {
                liveSnap = session.handleOVKey(keyCode: scalar.value, modifiers: 0)
            }
        }
        let realGoCands = liveSnap.candidates.count >= 10
            ? Array(liveSnap.candidates.prefix(10))
            : ["個", "呢", "高", "歌", "哥", "告", "家", "過", "果", "鎬"]
        let realGoPages = max(2, liveSnap.pageCount)
        session.deactivate()

        let scale: CGFloat = 1.5
        let cardW: CGFloat = 1240
        let cardH: CGFloat = 704

        let lightBar = renderFloatingBar(imName: "智慧粵語", themeMode: "Light", isAlphanumeric: false, isFullWidth: false, isSimplified: false, scale: 2.0)
        let darkBar = renderFloatingBar(imName: "速成五代（香港）", themeMode: "Dark", isAlphanumeric: false, isFullWidth: true, isSimplified: true, scale: 2.0)
        let modeToast = renderToast(text: "智慧粵語（中文）", themeMode: "Light", scale: 2.0)

        let readBuf = renderFloatingBuffer(text: "mgoisai", themeMode: "Light", fontSize: 17, scale: 2.0)
        let lightCands = renderCandidatePanel(
            candidates: ["唔該晒", "香港人", "屋企", "傾偈", "喺邊度", "細路", "俾"],
            selectionKeys: "1234567890",
            header: "m goi sai",
            highlightedIndex: 0,
            inControl: true,
            horizontal: false,
            pageCount: 4,
            currentPage: 0,
            themeMode: "Light",
            fontSize: 16,
            scale: 2.0
        )

        let classicCands = renderCandidatePanel(
            candidates: realGoCands,
            selectionKeys: "1234567890",
            header: "go",
            highlightedIndex: 0,
            inControl: true,
            horizontal: false,
            pageCount: realGoPages,
            currentPage: 0,
            themeMode: "Classic",
            fontSize: 16,
            scale: 2.0
        )

        let symbolLight = renderSymbolPanel(isDark: false, scale: 2.0)
        let reverseLookup = renderToolTip(
            text: "KeyKey\n新耶魯反查 香港：heung (heung1) · gong (gong2)",
            themeMode: "Classic",
            scale: 2.0
        )
        let classicBar = renderFloatingBar(imName: "鬆馳耶魯", themeMode: "Classic", isAlphanumeric: false, isFullWidth: false, isSimplified: false, scale: 2.0)
        let miniBar = renderFloatingBar(imName: "智慧粵語", themeMode: "Light", isAlphanumeric: false, miniMode: true, scale: 2.0)

        let rep = ScreenshotCanvas.makeBitmap(logicalSize: NSSize(width: cardW, height: cardH), scale: scale)
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return }
        let flipped = NSGraphicsContext(cgContext: ctx.cgContext, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = flipped

        let cg = flipped.cgContext
        cg.translateBy(x: 0, y: cardH)
        cg.scaleBy(x: 1, y: -1)
        cg.interpolationQuality = .high

        // Rounded outer canvas matching KeyKeyWin hero-showcase aesthetic
        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: cardW, height: cardH).fill()
        let bgRect = NSRect(x: 4, y: 4, width: cardW - 8, height: cardH - 8)
        let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: 16, yRadius: 16)
        NSColor(calibratedRed: 0.968, green: 0.976, blue: 0.992, alpha: 1.0).setFill()
        bgPath.fill()
        NSColor(calibratedRed: 0.80, green: 0.84, blue: 0.90, alpha: 1.0).setStroke()
        bgPath.lineWidth = 1.2
        bgPath.stroke()

        // Top row: Floating Status Bars + Mode Switch Toast
        ScreenshotCanvas.drawSectionLabel("FLOATING STATUS BAR · MACOS LIGHT & DARK", at: NSPoint(x: 42, y: 28))
        ScreenshotCanvas.drawSectionLabel("MODE SWITCH", at: NSPoint(x: 984, y: 28))

        let barScale: CGFloat = 1.28
        let lightBarSz = NSSize(width: lightBar.size.width * barScale, height: lightBar.size.height * barScale)
        let darkBarSz = NSSize(width: darkBar.size.width * barScale, height: darkBar.size.height * barScale)
        ScreenshotCanvas.drawImageWithShadow(lightBar, in: NSRect(origin: NSPoint(x: 42, y: 50), size: lightBarSz))
        ScreenshotCanvas.drawImageWithShadow(darkBar, in: NSRect(origin: NSPoint(x: 42 + lightBarSz.width + 32, y: 50), size: darkBarSz))

        let toastScale: CGFloat = 1.15
        let toastSz = NSSize(width: modeToast.size.width * toastScale, height: modeToast.size.height * toastScale)
        ScreenshotCanvas.drawImageWithShadow(modeToast, in: NSRect(origin: NSPoint(x: 984, y: 50), size: toastSz))

        // Horizontal divider
        NSColor(calibratedRed: 0.86, green: 0.89, blue: 0.93, alpha: 1.0).setFill()
        NSRect(x: 42, y: 114, width: cardW - 84, height: 1).fill()

        // Column 1: Smart Cantonese Light + Floating Reading Buffer
        ScreenshotCanvas.drawSectionLabel("SMART CANTONESE · MACOS LIGHT", at: NSPoint(x: 42, y: 138))
        let bufScale: CGFloat = 1.25
        let bufSz = NSSize(width: readBuf.size.width * bufScale, height: readBuf.size.height * bufScale)
        ScreenshotCanvas.drawImageWithShadow(readBuf, in: NSRect(origin: NSPoint(x: 42, y: 162), size: bufSz))
        let captionAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
            .foregroundColor: NSColor(calibratedRed: 0.42, green: 0.49, blue: 0.59, alpha: 1.0)
        ]
        ("Floating Reading Buffer" as NSString).draw(at: NSPoint(x: 42 + bufSz.width + 14, y: 162 + (bufSz.height - 14) * 0.5), withAttributes: captionAttrs)

        let lcScale: CGFloat = 1.28
        let lcSz = NSSize(width: lightCands.size.width * lcScale, height: lightCands.size.height * lcScale)
        ScreenshotCanvas.drawImageWithShadow(lightCands, in: NSRect(origin: NSPoint(x: 42, y: 224), size: lcSz), shadowBlur: 14, shadowYOffset: -4)

        // Column 2: Classic KeyKey Purple 10-Key Candidates
        ScreenshotCanvas.drawSectionLabel("CLASSIC KEYKEY PURPLE · 10-KEY", at: NSPoint(x: 360, y: 138))
        let ccScale: CGFloat = 1.18
        let ccSz = NSSize(width: classicCands.size.width * ccScale, height: classicCands.size.height * ccScale)
        ScreenshotCanvas.drawImageWithShadow(classicCands, in: NSRect(origin: NSPoint(x: 360, y: 162), size: ccSz), shadowBlur: 14, shadowYOffset: -4)

        // Column 3 Top: 18-Category Symbol Picker (Light)
        let col3X: CGFloat = 672
        ScreenshotCanvas.drawSectionLabel("18-CATEGORY SYMBOL PICKER (CTRL + OPT + .)", at: NSPoint(x: col3X, y: 138))
        let symW: CGFloat = 468
        let symScale = symW / symbolLight.size.width
        let symSz = NSSize(width: symW, height: symbolLight.size.height * symScale)
        ScreenshotCanvas.drawImageWithShadow(symbolLight, in: NSRect(origin: NSPoint(x: col3X, y: 160), size: symSz), shadowBlur: 14, shadowYOffset: -4)

        // Column 3 Bottom: Reverse Lookup + Classic & Mini Bars
        let rlY = 160 + symSz.height + 24
        ScreenshotCanvas.drawSectionLabel("NEWYALE & JYUTPING REVERSE LOOKUP · CLASSIC & MINI BARS", at: NSPoint(x: col3X, y: rlY))
        let rlScale: CGFloat = 1.14
        let rlSz = NSSize(width: reverseLookup.size.width * rlScale, height: reverseLookup.size.height * rlScale)
        ScreenshotCanvas.drawImageWithShadow(reverseLookup, in: NSRect(origin: NSPoint(x: col3X, y: rlY + 22), size: rlSz))

        let bottomBarsY = rlY + 22 + rlSz.height + 16
        let cBarScale: CGFloat = 1.15
        let cBarSz = NSSize(width: classicBar.size.width * cBarScale, height: classicBar.size.height * cBarScale)
        let mBarSz = NSSize(width: miniBar.size.width * cBarScale, height: miniBar.size.height * cBarScale)
        ScreenshotCanvas.drawImageWithShadow(classicBar, in: NSRect(origin: NSPoint(x: col3X, y: bottomBarsY), size: cBarSz))
        ScreenshotCanvas.drawImageWithShadow(miniBar, in: NSRect(origin: NSPoint(x: col3X + cBarSz.width + 20, y: bottomBarsY), size: mBarSz))

        NSGraphicsContext.restoreGraphicsState()
        try ScreenshotCanvas.savePNG(rep, to: outputDir.appendingPathComponent("hero-showcase.png"))
        print("[ScreenshotGen] Wrote hero-showcase.png (\(rep.pixelsWide)x\(rep.pixelsHigh))")
    }

    // MARK: - 3. On-Screen Tools & Menu Bar Showcase (`docs/assets/imk-tools-showcase.png`)

    func renderToolsShowcase() throws {
        let scale: CGFloat = 1.5
        let cardW: CGFloat = 1260
        let cardH: CGFloat = 760

        let punctImg = renderPunctuationKeypad(scale: 2.0)
        let darkSymImg = renderSymbolPanel(isDark: true, scale: 2.0)
        let horizCands = renderCandidatePanel(
            candidates: ["香", "港", "粵", "語", "倉", "頡", "速", "成", "筆"],
            selectionKeys: "123456789",
            header: "",
            highlightedIndex: 0,
            inControl: true,
            horizontal: true,
            pageCount: 3,
            currentPage: 0,
            themeMode: "Classic",
            fontSize: 17,
            scale: 2.0
        )

        let rep = ScreenshotCanvas.makeBitmap(logicalSize: NSSize(width: cardW, height: cardH), scale: scale)
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return }
        let flipped = NSGraphicsContext(cgContext: ctx.cgContext, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = flipped

        let cg = flipped.cgContext
        cg.translateBy(x: 0, y: cardH)
        cg.scaleBy(x: 1, y: -1)
        cg.interpolationQuality = .high

        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: cardW, height: cardH).fill()
        let bgRect = NSRect(x: 4, y: 4, width: cardW - 8, height: cardH - 8)
        let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: 16, yRadius: 16)
        NSColor(calibratedRed: 0.968, green: 0.976, blue: 0.992, alpha: 1.0).setFill()
        bgPath.fill()
        NSColor(calibratedRed: 0.80, green: 0.84, blue: 0.90, alpha: 1.0).setStroke()
        bgPath.lineWidth = 1.2
        bgPath.stroke()

        // Top Row: Punctuation Keypad (Left) + Dark Mode Symbol Picker (Right)
        ScreenshotCanvas.drawSectionLabel("ON-SCREEN PUNCTUATION KEYPAD (CTRL + OPT + ,) · 46-KEY QWERTY", at: NSPoint(x: 42, y: 28))
        ScreenshotCanvas.drawSectionLabel("MACOS DARK APPEARANCE SYMBOL PICKER (CTRL + OPT + .)", at: NSPoint(x: 774, y: 28))

        let punctW: CGFloat = 688
        let punctScale = punctW / punctImg.size.width
        let punctSz = NSSize(width: punctW, height: punctImg.size.height * punctScale)
        ScreenshotCanvas.drawImageWithShadow(punctImg, in: NSRect(origin: NSPoint(x: 42, y: 54), size: punctSz), shadowBlur: 14, shadowYOffset: -4)

        let symW: CGFloat = 442
        let symScale = symW / darkSymImg.size.width
        let symSz = NSSize(width: symW, height: darkSymImg.size.height * symScale)
        ScreenshotCanvas.drawImageWithShadow(darkSymImg, in: NSRect(origin: NSPoint(x: 774, y: 50), size: symSz), shadowBlur: 14, shadowYOffset: -4)

        // Divider 1
        let div1Y: CGFloat = 408
        NSColor(calibratedRed: 0.86, green: 0.89, blue: 0.93, alpha: 1.0).setFill()
        NSRect(x: 42, y: div1Y, width: cardW - 84, height: 1).fill()

        // Middle Row: Horizontal Classic Candidate Bar
        let midLabel = "HORIZONTAL CLASSIC CANDIDATE BAR · 1–9 QUICK SELECTION"
        let midAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor(calibratedRed: 0.31, green: 0.38, blue: 0.48, alpha: 1.0),
            .kern: 0.45
        ]
        let midLabelSz = (midLabel as NSString).size(withAttributes: midAttrs)
        (midLabel as NSString).draw(at: NSPoint(x: (cardW - midLabelSz.width) * 0.5, y: div1Y + 18), withAttributes: midAttrs)

        let hcScale: CGFloat = 1.24
        let hcSz = NSSize(width: horizCands.size.width * hcScale, height: horizCands.size.height * hcScale)
        ScreenshotCanvas.drawImageWithShadow(
            horizCands,
            in: NSRect(origin: NSPoint(x: (cardW - hcSz.width) * 0.5, y: div1Y + 42), size: hcSz),
            shadowBlur: 14,
            shadowYOffset: -4
        )

        // Divider 2
        let div2Y: CGFloat = 532
        NSColor(calibratedRed: 0.86, green: 0.89, blue: 0.93, alpha: 1.0).setFill()
        NSRect(x: 42, y: div2Y, width: cardW - 84, height: 1).fill()

        // Bottom Row: macOS Retina Menu Bar Template Icon & Mode Badges (Light & Dark)
        let botLabel = "MACOS RETINA MENU BAR TEMPLATE ICON & MODE BADGES · LIGHT & DARK APPEARANCE"
        let botLabelSz = (botLabel as NSString).size(withAttributes: midAttrs)
        (botLabel as NSString).draw(at: NSPoint(x: (cardW - botLabelSz.width) * 0.5, y: div2Y + 18), withAttributes: midAttrs)

        let badges = ["粵", "鬆", "耶", "速", "倉", "混", "筆", "拼", "注", "A", "全", "簡"]
        let stripW: CGFloat = min(cardW - 80, max(860, 28 + 48 + 78 + 24 + CGFloat(badges.count) * 26 + 40 + CGFloat(badges.count) * 36 + 28))
        let stripH: CGFloat = 72
        let stripX: CGFloat = (cardW - stripW) * 0.5
        let stripY: CGFloat = div2Y + 46

        let menuTemplatePDF = URL(fileURLWithPath: resourcesDir).appendingPathComponent("KeyKeyMenuTemplate.pdf")
        let rawTemplate = NSImage(contentsOf: menuTemplatePDF)
        let appEmblem = KeyKeyIconRenderer.renderAppEmblem(size: 32)

        // Container with shadow
        let containerRect = NSRect(x: stripX, y: stripY, width: stripW, height: stripH * 2)
        NSGraphicsContext.saveGraphicsState()
        let cShadow = NSShadow()
        cShadow.shadowColor = NSColor(calibratedWhite: 0.0, alpha: 0.14)
        cShadow.shadowBlurRadius = 12
        cShadow.shadowOffset = NSSize(width: 0, height: -4)
        cShadow.set()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: containerRect, xRadius: 10, yRadius: 10).fill()
        NSGraphicsContext.restoreGraphicsState()

        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: containerRect, xRadius: 10, yRadius: 10).addClip()

        for (rowIdx, isDark) in [false, true].enumerated() {
            let ry = stripY + CGFloat(rowIdx) * stripH
            let rowRect = NSRect(x: stripX, y: ry, width: stripW, height: stripH)
            (isDark ? NSColor(calibratedRed: 0.11, green: 0.115, blue: 0.13, alpha: 1.0)
                    : NSColor(calibratedRed: 0.945, green: 0.948, blue: 0.956, alpha: 1.0)).setFill()
            rowRect.fill()

            let fgColor = isDark ? NSColor(calibratedWhite: 0.95, alpha: 1.0)
                                 : NSColor(calibratedWhite: 0.12, alpha: 1.0)
            let mutedColor = isDark ? NSColor(calibratedWhite: 0.65, alpha: 1.0)
                                    : NSColor(calibratedWhite: 0.42, alpha: 1.0)

            // App Emblem + Retina Menu Template Icons (@1x & @2x preview)
            var x = stripX + 28
            appEmblem.draw(
                in: NSRect(x: x, y: ry + (stripH - 30) * 0.5, width: 30, height: 30),
                from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil
            )
            x += 48

            if let tpl = rawTemplate {
                let tpl1x = ScreenshotCanvas.tintedTemplateImage(tpl, color: fgColor, size: NSSize(width: 18, height: 18), scale: 2.0)
                tpl1x.draw(in: NSRect(x: x, y: ry + (stripH - 18) * 0.5, width: 18, height: 18), from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
                x += 32

                let tpl2x = ScreenshotCanvas.tintedTemplateImage(tpl, color: fgColor, size: NSSize(width: 26, height: 26), scale: 2.0)
                tpl2x.draw(in: NSRect(x: x, y: ry + (stripH - 26) * 0.5, width: 26, height: 26), from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
                x += 46
            }

            // Divider tick
            mutedColor.withAlphaComponent(0.35).setFill()
            NSRect(x: x, y: ry + 20, width: 1, height: stripH - 40).fill()
            x += 24

            // Mode indicator glyphs at 1x and 2x visual scales
            let smallAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                .foregroundColor: fgColor
            ]
            for glyph in badges {
                let sz = (glyph as NSString).size(withAttributes: smallAttrs)
                (glyph as NSString).draw(at: NSPoint(x: x, y: ry + (stripH - sz.height) * 0.5), withAttributes: smallAttrs)
                x += 26
            }

            x += 18
            mutedColor.withAlphaComponent(0.35).setFill()
            NSRect(x: x, y: ry + 20, width: 1, height: stripH - 40).fill()
            x += 22

            let largeAttrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 21, weight: .medium),
                .foregroundColor: fgColor
            ]
            for glyph in badges {
                let sz = (glyph as NSString).size(withAttributes: largeAttrs)
                (glyph as NSString).draw(at: NSPoint(x: x, y: ry + (stripH - sz.height) * 0.5), withAttributes: largeAttrs)
                x += 36
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        NSColor(calibratedWhite: 0.76, alpha: 0.85).setStroke()
        let borderP = NSBezierPath(roundedRect: containerRect.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10)
        borderP.lineWidth = 1.0
        borderP.stroke()

        NSGraphicsContext.restoreGraphicsState()
        try ScreenshotCanvas.savePNG(rep, to: outputDir.appendingPathComponent("imk-tools-showcase.png"))
        print("[ScreenshotGen] Wrote imk-tools-showcase.png (\(rep.pixelsWide)x\(rep.pixelsHigh))")
    }
}

@main
struct ScreenshotGenMain {
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        guard args.count >= 3 else {
            fputs("Usage: ScreenshotGen <app_resources_dir> <output_assets_dir>\n", stderr)
            exit(1)
        }
        let resourcesDir = args[1]
        let outputDir = URL(fileURLWithPath: args[2], isDirectory: true)

        let fm = FileManager.default
        let tempUserURL = fm.temporaryDirectory.appendingPathComponent("KeyKeyScreenshotUser-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempUserURL) }

        do {
            try fm.createDirectory(at: tempUserURL, withIntermediateDirectories: true)
            try fm.createDirectory(at: outputDir, withIntermediateDirectories: true)

            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            app.appearance = NSAppearance(named: .aqua)

            let renderer = ScreenshotRenderer(
                resourcesDir: resourcesDir,
                outputDir: outputDir,
                tempUserDir: tempUserURL.path
            )
            try renderer.renderPreferencesTabs()
            try renderer.renderHeroShowcase()
            try renderer.renderToolsShowcase()
            print("[ScreenshotGen] Generated all 6 KeyKeyMac README screenshots successfully.")
        } catch {
            fputs("[ScreenshotGen] ERROR: \(error)\n", stderr)
            exit(1)
        }
    }
}
