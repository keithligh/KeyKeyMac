import AppKit

// MARK: - Theme Palette (Auto / Light / Dark / Classic KeyKey Purple Dark + Custom Colors)

public struct KeyKeyRGBColor: Equatable {
    public let r: UInt8
    public let g: UInt8
    public let b: UInt8

    public init(r: UInt8, g: UInt8, b: UInt8) {
        self.r = r
        self.g = g
        self.b = b
    }

    public var hexString: String {
        String(format: "#%02X%02X%02X", r, g, b)
    }

    public func nsColor(alpha: CGFloat = 0.97) -> NSColor {
        NSColor(
            srgbRed: CGFloat(r) / 255.0,
            green: CGFloat(g) / 255.0,
            blue: CGFloat(b) / 255.0,
            alpha: alpha
        )
    }
}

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
            // Classic KeyKey Purple Dark & crisp gold/white palette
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

    public static func parseCandidateColorRGB(_ raw: String) -> KeyKeyRGBColor? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Support legacy Yahoo! KeyKey 1.1.2528 serialized forms:
        //   "Color <signed_or_unsigned_32bit_argb>" (e.g. "Color -16711936")
        //   "Color <r> <g> <b>" (decimal 0..255 triplet)
        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace })
        if tokens.count == 2 && tokens[0].caseInsensitiveCompare("Color") == .orderedSame {
            if let signedVal = Int64(tokens[1]),
               signedVal >= Int64(Int32.min),
               signedVal <= Int64(UInt32.max) {
                let argb = UInt32(truncatingIfNeeded: signedVal)
                return KeyKeyRGBColor(
                    r: UInt8((argb >> 16) & 0xFF),
                    g: UInt8((argb >> 8) & 0xFF),
                    b: UInt8(argb & 0xFF)
                )
            }
        } else if tokens.count == 4 && tokens[0].caseInsensitiveCompare("Color") == .orderedSame {
            let comps = tokens[1...3]
            if comps.allSatisfy({ !$0.isEmpty && $0.allSatisfy({ $0.isASCII && $0.isNumber }) }),
               let r = Int(tokens[1]), let g = Int(tokens[2]), let b = Int(tokens[3]),
               r <= 255, g <= 255, b <= 255 {
                return KeyKeyRGBColor(r: UInt8(r), g: UInt8(g), b: UInt8(b))
            }
        }

        let compact = trimmed
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\t", with: "")
        let lower = compact.lowercased()
        if lower.isEmpty || lower == "default" || lower == "auto" || lower == "themedefault" {
            return nil
        }

        switch lower {
        case "purple": return KeyKeyRGBColor(r: 128, g: 0, b: 128)
        case "blue": return KeyKeyRGBColor(r: 37, g: 99, b: 235)
        case "green": return KeyKeyRGBColor(r: 22, g: 163, b: 74)
        case "red": return KeyKeyRGBColor(r: 220, g: 38, b: 38)
        case "orange": return KeyKeyRGBColor(r: 234, g: 88, b: 12)
        case "yellow": return KeyKeyRGBColor(r: 202, g: 138, b: 4)
        case "black": return KeyKeyRGBColor(r: 24, g: 24, b: 28)
        case "darkgray", "darkgrey": return KeyKeyRGBColor(r: 51, g: 51, b: 58)
        case "lightgray", "lightgrey": return KeyKeyRGBColor(r: 226, g: 232, b: 240)
        case "gray", "grey": return KeyKeyRGBColor(r: 82, g: 84, b: 92)
        case "white": return KeyKeyRGBColor(r: 252, g: 252, b: 254)
        default: break
        }

        if compact.hasPrefix("#") && compact.count == 4 {
            let hex3 = compact.dropFirst()
            if hex3.allSatisfy({ $0.isASCII && $0.isHexDigit }), let val = UInt32(hex3, radix: 16) {
                let rNib = UInt8((val >> 8) & 0xF)
                let gNib = UInt8((val >> 4) & 0xF)
                let bNib = UInt8(val & 0xF)
                return KeyKeyRGBColor(
                    r: (rNib << 4) | rNib,
                    g: (gNib << 4) | gNib,
                    b: (bNib << 4) | bNib
                )
            }
        }

        if (compact.hasPrefix("#") && compact.count == 7) || compact.count == 6 {
            let hex6 = compact.hasPrefix("#") ? compact.dropFirst() : Substring(compact)
            if hex6.allSatisfy({ $0.isASCII && $0.isHexDigit }), let val = UInt32(hex6, radix: 16) {
                return KeyKeyRGBColor(
                    r: UInt8((val >> 16) & 0xFF),
                    g: UInt8((val >> 8) & 0xFF),
                    b: UInt8(val & 0xFF)
                )
            }
        }

        return nil
    }

    public static func parseHexColor(_ hex: String) -> NSColor? {
        return parseCandidateColorRGB(hex)?.nsColor(alpha: 0.97)
    }

    public static func formatHexColor(_ color: NSColor) -> String? {
        guard let converted = color.usingColorSpace(.sRGB) ?? color.usingColorSpace(.deviceRGB) else {
            return nil
        }
        let clampByte: (CGFloat) -> UInt8 = { comp in
            let clamped = max(0.0, min(1.0, comp))
            return UInt8(round(clamped * 255.0))
        }
        let rgb = KeyKeyRGBColor(
            r: clampByte(converted.redComponent),
            g: clampByte(converted.greenComponent),
            b: clampByte(converted.blueComponent)
        )
        return rgb.hexString
    }

    public static func normalizeStoredCandidateColor(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let compact = trimmed
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\t", with: "")
        let lower = compact.lowercased()
        if lower.isEmpty || lower == "default" || lower == "auto" || lower == "themedefault" {
            return ""
        }
        switch lower {
        case "purple": return "Purple"
        case "blue": return "Blue"
        case "green": return "Green"
        case "red": return "Red"
        case "orange": return "Orange"
        case "yellow": return "Yellow"
        case "black": return "Black"
        case "darkgray", "darkgrey": return "DarkGray"
        case "lightgray", "lightgrey": return "LightGray"
        case "white": return "White"
        default: break
        }
        if let rgb = parseCandidateColorRGB(trimmed) {
            return rgb.hexString
        }
        return ""
    }
}
