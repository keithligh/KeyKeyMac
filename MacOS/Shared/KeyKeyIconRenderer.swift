import AppKit
import CoreGraphics

// MARK: - Programmatic CoreGraphics KeyKey Emblem & Monochrome Menu Bar Template Icon

public enum KeyKeyIconRenderer {
    public static func renderAppEmblem(size: CGFloat) -> NSImage {
        let img = NSImage(size: NSSize(width: size, height: size))
        img.lockFocus()
        guard let ctx = NSGraphicsContext.current?.cgContext else {
            img.unlockFocus()
            return img
        }

        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        let inset = size * 0.06
        let badgeRect = rect.insetBy(dx: inset, dy: inset)
        let radius = badgeRect.width * 0.22
        let path = CGPath(roundedRect: badgeRect, cornerWidth: radius, cornerHeight: radius, transform: nil)

        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()

        let colors = [
            NSColor(calibratedRed: 0.44, green: 0.16, blue: 0.72, alpha: 1.0).cgColor,
            NSColor(calibratedRed: 0.24, green: 0.10, blue: 0.48, alpha: 1.0).cgColor
        ] as CFArray
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: badgeRect.minX, y: badgeRect.maxY),
                end: CGPoint(x: badgeRect.maxX, y: badgeRect.minY),
                options: []
            )
        }
        ctx.restoreGState()

        // Subtle gold inner rim
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor(NSColor(calibratedRed: 0.98, green: 0.80, blue: 0.28, alpha: 0.90).cgColor)
        ctx.setLineWidth(max(1.2, size * 0.032))
        ctx.strokePath()
        ctx.restoreGState()

        // Crisp "奇" monogram in center
        let glyph = "奇" as NSString
        let font = NSFont.systemFont(ofSize: size * 0.56, weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white
        ]
        let textSize = glyph.size(withAttributes: attrs)
        let textOrigin = NSPoint(
            x: (size - textSize.width) * 0.5,
            y: (size - textSize.height) * 0.5 - size * 0.02
        )
        glyph.draw(at: textOrigin, withAttributes: attrs)

        img.unlockFocus()
        return img
    }

    public static func renderMenuBarTemplatePDF(outputURL: URL) -> Bool {
        var box = CGRect(x: 0, y: 0, width: 18, height: 18)
        guard let consumer = CGDataConsumer(url: outputURL as CFURL),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            return false
        }
        ctx.beginPDFPage(nil)
        let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsCtx

        let borderRect = CGRect(x: 1.5, y: 1.5, width: 15, height: 15)
        let rounded = NSBezierPath(roundedRect: borderRect, xRadius: 3.5, yRadius: 3.5)
        NSColor.black.setStroke()
        rounded.lineWidth = 1.3
        rounded.stroke()

        let glyph = "奇" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.black
        ]
        let sz = glyph.size(withAttributes: attrs)
        glyph.draw(at: NSPoint(x: (18 - sz.width) * 0.5, y: (18 - sz.height) * 0.5 - 0.3), withAttributes: attrs)

        NSGraphicsContext.restoreGraphicsState()
        ctx.endPDFPage()
        ctx.closePDF()
        return true
    }
}
