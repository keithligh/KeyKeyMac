import AppKit
import CoreGraphics
import CoreText

// MARK: - Programmatic CoreGraphics/CoreText KeyKey "K" Mechanical Keycap Emblem & Menu Bar Template Icon
// Ported from upstream KeyKeyWin Tools/GenerateKeyKeyIcon.cs for 1:1 visual brand parity.

public enum KeyKeyIconRenderer {
    private static let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    private static func srgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
        let comps: [CGFloat] = [r / 255.0, g / 255.0, b / 255.0, a]
        return CGColor(colorSpace: srgbSpace, components: comps)
            ?? NSColor(srgbRed: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: a).cgColor
    }

    private static func topDownRect(x: CGFloat, topY: CGFloat, width: CGFloat, height: CGFloat, canvas: CGFloat) -> CGRect {
        return CGRect(x: x, y: canvas - topY - height, width: width, height: height)
    }

    private static func roundedRectPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
        let r = min(radius, min(rect.width, rect.height) * 0.5)
        if r <= 0.25 {
            return CGPath(rect: rect, transform: nil)
        }
        return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
    }

    private static func buildCenteredKGlyphPath(in targetRect: CGRect, capHeightRatio: CGFloat) -> CGPath? {
        let baseFontSize = max(8.0, targetRect.height * 0.90)
        let nsFont = NSFont.systemFont(ofSize: baseFontSize, weight: .bold)
        let ctFont = nsFont as CTFont
        var unichar: UniChar = 0x004B // 'K'
        var glyph: CGGlyph = 0
        guard CTFontGetGlyphsForCharacters(ctFont, &unichar, &glyph, 1),
              let rawPath = CTFontCreatePathForGlyph(ctFont, glyph, nil) else {
            return nil
        }
        let bbox = rawPath.boundingBoxOfPath
        guard bbox.width > 0.01 && bbox.height > 0.01 else { return nil }

        let desiredH = targetRect.height * capHeightRatio
        let maxW = targetRect.width * 0.72
        let scale = min(desiredH / bbox.height, maxW / bbox.width)
        let scaledW = bbox.width * scale
        let scaledH = bbox.height * scale
        let tx = targetRect.minX + (targetRect.width - scaledW) * 0.5 - bbox.minX * scale
        let ty = targetRect.minY + (targetRect.height - scaledH) * 0.5 - bbox.minY * scale
        var transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: tx, ty: ty)
        return rawPath.copy(using: &transform)
    }

    private static func drawKeycapEmblem(in ctx: CGContext, size s: CGFloat) {
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.interpolationQuality = .high
        ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))

        let pad = max(0.5, s * 0.045)
        let outerW = s - pad * 2.0
        let outerH = s - pad * 2.0
        let outerR = max(2.5, s * 0.21)

        // 1. Soft drop shadow on sizes >= 32px
        if s >= 32.0 {
            let shOff = max(1.0, s * 0.025)
            let shadowRect = topDownRect(x: pad, topY: pad + shOff, width: outerW, height: outerH, canvas: s)
            ctx.saveGState()
            ctx.addPath(roundedRectPath(shadowRect, radius: outerR))
            ctx.setFillColor(srgb(24, 12, 46, 44.0 / 255.0))
            ctx.fillPath()
            ctx.restoreGState()
        }

        // 2. Sculpted royal-plum keycap housing (brand-clean homage to classic KeyKey palette)
        let baseH = outerH - (s >= 32.0 ? s * 0.015 : 0.0)
        let baseRect = topDownRect(x: pad, topY: pad, width: outerW, height: baseH, canvas: s)
        let basePath = roundedRectPath(baseRect, radius: outerR)

        ctx.saveGState()
        ctx.addPath(basePath)
        ctx.clip()
        if let baseGrad = CGGradient(
            colorsSpace: srgbSpace,
            colors: [srgb(118, 52, 178), srgb(67, 26, 114)] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                baseGrad,
                start: CGPoint(x: baseRect.midX, y: baseRect.maxY),
                end: CGPoint(x: baseRect.midX, y: baseRect.minY),
                options: []
            )
        }
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(basePath)
        ctx.setStrokeColor(srgb(48, 18, 86, 220.0 / 255.0))
        ctx.setLineWidth(max(0.75, s * 0.022))
        ctx.strokePath()
        ctx.restoreGState()

        // 3. Raised porcelain keytop face with crisp top bevel
        let insetX = max(1.5, s * 0.095)
        let insetTop = max(1.2, s * 0.075)
        let insetBot = max(2.2, s * 0.145)
        let topRect = topDownRect(
            x: pad + insetX,
            topY: pad + insetTop,
            width: max(4.0, outerW - insetX * 2.0),
            height: max(4.0, baseH - insetTop - insetBot),
            canvas: s
        )
        let topR = max(1.8, s * 0.14)
        let topPath = roundedRectPath(topRect, radius: topR)

        ctx.saveGState()
        ctx.addPath(topPath)
        ctx.clip()
        if let topGrad = CGGradient(
            colorsSpace: srgbSpace,
            colors: [srgb(255, 254, 255), srgb(236, 232, 246)] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawLinearGradient(
                topGrad,
                start: CGPoint(x: topRect.midX, y: topRect.maxY),
                end: CGPoint(x: topRect.midX, y: topRect.minY),
                options: []
            )
        }
        ctx.restoreGState()

        ctx.saveGState()
        ctx.addPath(topPath)
        ctx.setStrokeColor(srgb(255, 255, 255, 190.0 / 255.0))
        ctx.setLineWidth(max(0.6, s * 0.018))
        ctx.strokePath()
        ctx.restoreGState()

        // 4. Crisp geometric 'K' letterform centered on the keytop across all sizes
        let capRatio: CGFloat = s <= 20.0 ? 0.64 : 0.58
        if let kPath = buildCenteredKGlyphPath(in: topRect, capHeightRatio: capRatio) {
            ctx.saveGState()
            ctx.addPath(kPath)
            ctx.clip()
            if let kGrad = CGGradient(
                colorsSpace: srgbSpace,
                colors: [srgb(92, 33, 148), srgb(52, 18, 92)] as CFArray,
                locations: [0.0, 1.0]
            ) {
                ctx.drawLinearGradient(
                    kGrad,
                    start: CGPoint(x: topRect.midX, y: topRect.maxY),
                    end: CGPoint(x: topRect.midX, y: topRect.minY),
                    options: []
                )
            }
            ctx.restoreGState()
        }
    }

    /// Renders an exact-pixel `NSBitmapImageRep` (1:1 pixel dimensions regardless of Retina display scale).
    public static func renderAppEmblemBitmap(pixels: Int) -> NSBitmapImageRep? {
        let px = max(1, pixels)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: px,
            pixelsHigh: px,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = NSSize(width: px, height: px)
        guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        drawKeycapEmblem(in: nsCtx.cgContext, size: CGFloat(px))
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// Renders a sharp Retina-ready `NSImage` (1x + 2x representations) for AppKit/SwiftUI surfaces.
    public static func renderAppEmblem(size: CGFloat) -> NSImage {
        let pt = max(1, Int(round(size)))
        let img = NSImage(size: NSSize(width: pt, height: pt))
        if let rep1x = renderAppEmblemBitmap(pixels: pt) {
            rep1x.size = NSSize(width: pt, height: pt)
            img.addRepresentation(rep1x)
        }
        if let rep2x = renderAppEmblemBitmap(pixels: pt * 2) {
            rep2x.size = NSSize(width: pt, height: pt)
            img.addRepresentation(rep2x)
        }
        return img
    }

    private static func drawMonochromeMenuTemplate(in ctx: CGContext, canvas size: CGFloat) {
        let scale = size / 18.0
        ctx.saveGState()
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.interpolationQuality = .high
        ctx.scaleBy(x: scale, y: scale)

        let black = srgb(0, 0, 0, 1.0)

        // Outer keycap silhouette
        let borderRect = CGRect(x: 1.5, y: 1.5, width: 15.0, height: 15.0)
        ctx.saveGState()
        ctx.addPath(roundedRectPath(borderRect, radius: 3.6))
        ctx.setStrokeColor(black)
        ctx.setLineWidth(1.35)
        ctx.strokePath()
        ctx.restoreGState()

        // Subtle keycap bottom bevel line to echo the sculpted mechanical keycap silhouette
        ctx.saveGState()
        ctx.setStrokeColor(srgb(0, 0, 0, 0.45))
        ctx.setLineWidth(0.85)
        ctx.setLineCap(.round)
        ctx.move(to: CGPoint(x: 4.0, y: 3.4))
        ctx.addLine(to: CGPoint(x: 14.0, y: 3.4))
        ctx.strokePath()
        ctx.restoreGState()

        // Crisp vector 'K' centered in upper keytop area
        let keytopRect = CGRect(x: 2.5, y: 4.1, width: 13.0, height: 11.4)
        if let kPath = buildCenteredKGlyphPath(in: keytopRect, capHeightRatio: 0.78) {
            ctx.saveGState()
            ctx.addPath(kPath)
            ctx.setFillColor(black)
            ctx.fillPath()
            ctx.restoreGState()
        }

        ctx.restoreGState()
    }

    private static func renderMonochromeMenuTemplateBitmap(pixels: Int, pointSize: CGFloat = 16.0) -> NSBitmapImageRep? {
        let px = max(1, pixels)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: px,
            pixelsHigh: px,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .calibratedRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return nil
        }
        rep.size = NSSize(width: px, height: px)
        guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx
        let cgCtx = nsCtx.cgContext
        cgCtx.clear(CGRect(x: 0, y: 0, width: px, height: px))
        drawMonochromeMenuTemplate(in: cgCtx, canvas: CGFloat(px))
        NSGraphicsContext.restoreGraphicsState()
        rep.size = NSSize(width: pointSize, height: pointSize)
        return rep
    }

    /// Renders an 18x18 pt monochrome vector PDF template icon ("K" keycap) for the macOS menu bar.
    public static func renderMenuBarTemplatePDF(outputURL: URL) -> Bool {
        var box = CGRect(x: 0, y: 0, width: 18, height: 18)
        guard let consumer = CGDataConsumer(url: outputURL as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            return false
        }
        ctx.beginPDFPage(nil)
        drawMonochromeMenuTemplate(in: ctx, canvas: 18.0)
        ctx.endPDFPage()
        ctx.closePDF()
        return true
    }

    /// Renders a 2-representation HiDPI LZW monochrome TIFF template icon (16x16 @ 72 DPI + 32x32 @ 144 DPI)
    /// matching Apple's built-in macOS InputMethodKit bundles (e.g. AinuIM.app) and OpenVanilla 1.8.7.
    public static func renderMenuBarTemplateTIFF(outputURL: URL) -> Bool {
        guard let rep1x = renderMonochromeMenuTemplateBitmap(pixels: 16, pointSize: 16.0),
              let rep2x = renderMonochromeMenuTemplateBitmap(pixels: 32, pointSize: 16.0),
              let tiffData = NSBitmapImageRep.tiffRepresentationOfImageReps(in: [rep1x, rep2x], using: .lzw, factor: 0) else {
            return false
        }
        do {
            try tiffData.write(to: outputURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }
}
