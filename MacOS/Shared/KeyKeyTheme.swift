import AppKit

// MARK: - Theme Palette (Auto / Light / Dark / Classic Yahoo! KeyKey + Custom Colors)

public struct KeyKeyThemePalette {
    public let background: NSColor
    public let border: NSColor
    public let primaryText: NSColor
    public let secondaryText: NSColor
    public let headerBackground: NSColor
    public let headerText: NSColor
    public let highlightBackground: NSColor
    public let highlightText: NSColor
    public let liveUnfocusedHighlightBackground: NSColor
    public let pillBackground: NSColor
    public let pillText: NSColor
    public let accent: NSColor

    public static func resolve(appearance: KeyKeyAppearanceSettings) -> KeyKeyThemePalette {
        let mode = appearance.themeMode.lowercased()
        let isSystemDark: Bool = {
            let best = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
            return best == .darkAqua
        }()

        let base: KeyKeyThemePalette
        if mode == "classic" {
            // Classic Yahoo! KeyKey deep purple & crisp gold/white palette
            base = KeyKeyThemePalette(
                background: NSColor(calibratedRed: 0.17, green: 0.11, blue: 0.28, alpha: 0.96),
                border: NSColor(calibratedRed: 0.48, green: 0.34, blue: 0.72, alpha: 0.90),
                primaryText: NSColor.white,
                secondaryText: NSColor(calibratedRed: 0.82, green: 0.76, blue: 0.94, alpha: 1.0),
                headerBackground: NSColor(calibratedRed: 0.25, green: 0.16, blue: 0.40, alpha: 1.0),
                headerText: NSColor(calibratedRed: 1.0, green: 0.88, blue: 0.42, alpha: 1.0),
                highlightBackground: NSColor(calibratedRed: 0.56, green: 0.24, blue: 0.82, alpha: 1.0),
                highlightText: NSColor.white,
                liveUnfocusedHighlightBackground: NSColor(calibratedRed: 0.34, green: 0.22, blue: 0.52, alpha: 0.85),
                pillBackground: NSColor(calibratedRed: 0.30, green: 0.20, blue: 0.48, alpha: 1.0),
                pillText: NSColor.white,
                accent: NSColor(calibratedRed: 0.98, green: 0.78, blue: 0.24, alpha: 1.0)
            )
        } else if mode == "dark" || (mode == "auto" && isSystemDark) {
            base = KeyKeyThemePalette(
                background: NSColor(calibratedRed: 0.14, green: 0.14, blue: 0.16, alpha: 0.96),
                border: NSColor(calibratedWhite: 0.32, alpha: 0.85),
                primaryText: NSColor(calibratedWhite: 0.95, alpha: 1.0),
                secondaryText: NSColor(calibratedWhite: 0.65, alpha: 1.0),
                headerBackground: NSColor(calibratedRed: 0.19, green: 0.19, blue: 0.22, alpha: 1.0),
                headerText: NSColor(calibratedRed: 0.52, green: 0.78, blue: 1.0, alpha: 1.0),
                highlightBackground: NSColor.controlAccentColor,
                highlightText: NSColor.white,
                liveUnfocusedHighlightBackground: NSColor(calibratedWhite: 0.26, alpha: 0.90),
                pillBackground: NSColor(calibratedWhite: 0.24, alpha: 1.0),
                pillText: NSColor(calibratedWhite: 0.94, alpha: 1.0),
                accent: NSColor.controlAccentColor
            )
        } else {
            base = KeyKeyThemePalette(
                background: NSColor(calibratedRed: 0.98, green: 0.98, blue: 0.99, alpha: 0.97),
                border: NSColor(calibratedWhite: 0.78, alpha: 0.90),
                primaryText: NSColor(calibratedWhite: 0.10, alpha: 1.0),
                secondaryText: NSColor(calibratedWhite: 0.45, alpha: 1.0),
                headerBackground: NSColor(calibratedRed: 0.93, green: 0.94, blue: 0.97, alpha: 1.0),
                headerText: NSColor(calibratedRed: 0.14, green: 0.36, blue: 0.72, alpha: 1.0),
                highlightBackground: NSColor.controlAccentColor,
                highlightText: NSColor.white,
                liveUnfocusedHighlightBackground: NSColor(calibratedRed: 0.86, green: 0.90, blue: 0.98, alpha: 0.90),
                pillBackground: NSColor(calibratedWhite: 0.92, alpha: 1.0),
                pillText: NSColor(calibratedWhite: 0.14, alpha: 1.0),
                accent: NSColor.controlAccentColor
            )
        }

        let customBg = parseHexColor(appearance.backgroundColor)
        let customText = parseHexColor(appearance.textColor)
        let customHl = parseHexColor(appearance.highlightColor)

        return KeyKeyThemePalette(
            background: customBg ?? base.background,
            border: base.border,
            primaryText: customText ?? base.primaryText,
            secondaryText: base.secondaryText,
            headerBackground: base.headerBackground,
            headerText: base.headerText,
            highlightBackground: customHl ?? base.highlightBackground,
            highlightText: base.highlightText,
            liveUnfocusedHighlightBackground: base.liveUnfocusedHighlightBackground,
            pillBackground: base.pillBackground,
            pillText: customText ?? base.pillText,
            accent: customHl ?? base.accent
        )
    }

    public static func parseHexColor(_ hex: String) -> NSColor? {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var raw = trimmed
        if raw.hasPrefix("#") { raw.removeFirst() }
        if raw.count == 6, let val = UInt32(raw, radix: 16) {
            let r = CGFloat((val >> 16) & 0xFF) / 255.0
            let g = CGFloat((val >> 8) & 0xFF) / 255.0
            let b = CGFloat(val & 0xFF) / 255.0
            return NSColor(calibratedRed: r, green: g, blue: b, alpha: 0.97)
        }
        return nil
    }
}
