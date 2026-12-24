import Foundation
import AppKit

// MARK: - macOS Installer Adaptive RTF License & Third-Party Notices Generator
// Single-source driven from LICENSE.txt + THIRD_PARTY_NOTICES.md.
// Produces Light/Dark-Mode-adaptive RTF (NSForegroundColorAttributeName == nil across all runs)
// with unwrapped flowing paragraphs, clean typography, hanging-indent bullets, and aligned SHA-256 lines.

private enum LicenseLocale: String, CaseIterable {
    case en = "en"
    case zhHant = "zh-Hant"
    case zhHans = "zh-Hans"

    var lprojDirName: String { "\(rawValue).lproj" }

    var title: String {
        switch self {
        case .en:
            return "KeyKey for macOS — Software License Agreement"
        case .zhHant:
            return "KeyKey for macOS — 軟體授權協議與第三方開源聲明"
        case .zhHans:
            return "KeyKey for macOS — 软件许可协议与第三方开源声明"
        }
    }

    var intro: String {
        switch self {
        case .en:
            return "KeyKey for macOS is clean-room open-source software distributed under the MIT License. All bundled tables and cooked linguistic lexicons strictly adhere to a permissive open-source license firewall (MIT, CC0-1.0, CC-BY-4.0, Apache-2.0, and Unicode-3.0)."
        case .zhHant:
            return "KeyKey for macOS 為淨室研發之開源軟體，採用 MIT 授權條款釋出；所有內建碼表與編譯詞庫均嚴格遵循寬鬆開源語料授權防火牆（MIT、CC0-1.0、CC-BY-4.0、Apache-2.0 與 Unicode-3.0）。以下為完整授權條款與第三方語料鳴謝原文："
        case .zhHans:
            return "KeyKey for macOS 为净室研发的开源软件，采用 MIT 许可协议发布；所有内置码表与编译词库均严格遵循宽松开源语料许可防火墙（MIT、CC0-1.0、CC-BY-4.0、Apache-2.0 与 Unicode-3.0）。以下为完整许可条款与第三方语料鸣谢原文："
        }
    }

    var partOneHeading: String {
        switch self {
        case .en:
            return "Part I — MIT License"
        case .zhHant:
            return "第一部分 — MIT 開源授權條款"
        case .zhHans:
            return "第一部分 — MIT 开源许可条款"
        }
    }

    var partTwoHeading: String {
        switch self {
        case .en:
            return "Part II — Third-Party Notices and License Attributions"
        case .zhHant:
            return "第二部分 — 第三方語料與開源授權聲明"
        case .zhHans:
            return "第二部分 — 第三方语料与开源许可声明"
        }
    }
}

private enum LicenseTypography {
    static func systemFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        return NSFont.systemFont(ofSize: size, weight: weight)
    }

    static func monoFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
        return NSFont.monospacedSystemFont(ofSize: size, weight: weight)
    }

    static func paragraphStyle(
        spacingBefore: CGFloat = 0,
        spacingAfter: CGFloat = 6,
        lineHeightMultiple: CGFloat = 1.24,
        firstLineHeadIndent: CGFloat = 0,
        headIndent: CGFloat = 0,
        tailIndent: CGFloat = 0,
        tabStopLocation: CGFloat? = nil
    ) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.paragraphSpacingBefore = spacingBefore
        p.paragraphSpacing = spacingAfter
        p.lineHeightMultiple = lineHeightMultiple
        p.firstLineHeadIndent = firstLineHeadIndent
        p.headIndent = headIndent
        p.tailIndent = tailIndent
        p.lineBreakMode = .byWordWrapping
        if let tabLoc = tabStopLocation {
            p.tabStops = [NSTextTab(textAlignment: .left, location: tabLoc)]
            p.defaultTabInterval = tabLoc
        }
        return p
    }
}

/// Parses inline Markdown `**bold**` and `` `code` `` into an attributed string (styled with dynamic System textColor at assembly).
private func parseInlineMarkdown(
    _ text: String,
    baseSize: CGFloat,
    baseWeight: NSFont.Weight,
    isHeading: Bool = false
) -> NSAttributedString {
    let out = NSMutableAttributedString()
    let regularFont = LicenseTypography.systemFont(size: baseSize, weight: baseWeight)
    let boldFont = LicenseTypography.systemFont(size: baseSize, weight: .bold)

    func appendStyledBoldAndPlain(_ segment: String) {
        var cursor = segment.startIndex
        while cursor < segment.endIndex {
            if let openRange = segment.range(of: "**", range: cursor..<segment.endIndex),
               let closeRange = segment.range(of: "**", range: openRange.upperBound..<segment.endIndex) {
                if openRange.lowerBound > cursor {
                    let plain = String(segment[cursor..<openRange.lowerBound])
                    out.append(NSAttributedString(string: plain, attributes: [.font: regularFont]))
                }
                let boldText = String(segment[openRange.upperBound..<closeRange.lowerBound])
                if !boldText.isEmpty {
                    out.append(NSAttributedString(string: boldText, attributes: [.font: boldFont]))
                }
                cursor = closeRange.upperBound
            } else {
                let tail = String(segment[cursor..<segment.endIndex])
                out.append(NSAttributedString(string: tail, attributes: [.font: regularFont]))
                break
            }
        }
    }

    var cursor = text.startIndex
    while cursor < text.endIndex {
        if let tickOpen = text[cursor...].firstIndex(of: "`"),
           let tickClose = text[text.index(after: tickOpen)...].firstIndex(of: "`") {
            if tickOpen > cursor {
                appendStyledBoldAndPlain(String(text[cursor..<tickOpen]))
            }
            let codeText = String(text[text.index(after: tickOpen)..<tickClose])
            let isLongDigest = codeText.count >= 40 && codeText.allSatisfy { $0.isHexDigit }
            let codeSize: CGFloat = isHeading
                ? max(10.0, baseSize - 1.0)
                : (isLongDigest ? 7.8 : max(9.8, baseSize - 0.8))
            let codeWeight: NSFont.Weight = isHeading ? .semibold : .regular
            let codeFont = LicenseTypography.monoFont(size: codeSize, weight: codeWeight)
            out.append(NSAttributedString(string: codeText, attributes: [.font: codeFont]))
            cursor = text.index(after: tickClose)
        } else {
            appendStyledBoldAndPlain(String(text[cursor..<text.endIndex]))
            break
        }
    }

    return out
}

private func normalizeLineEndings(_ s: String) -> String {
    return s.replacingOccurrences(of: "\r\n", with: "\n")
        .replacingOccurrences(of: "\r", with: "\n")
}

/// Unwraps hard-wrapped lines inside plain-text MIT / Apache license blocks while keeping
/// intentional short header lines and numbered list clauses on their own paragraphs.
private func reflowLicenseBlockLines(_ rawLines: [String]) -> [String] {
    func isStandaloneHeaderLine(_ trimmed: String) -> Bool {
        if trimmed == "MIT License" || trimmed == "Apache License" ||
            trimmed == "END OF TERMS AND CONDITIONS" ||
            trimmed.hasPrefix("Copyright ") ||
            trimmed.hasPrefix("Version ") ||
            trimmed.hasPrefix("http://") ||
            trimmed.hasPrefix("https://") ||
            trimmed.hasPrefix("TERMS AND CONDITIONS") {
            return true
        }
        return false
    }

    func startsNumberedClause(_ trimmed: String) -> Bool {
        guard let dotIdx = trimmed.firstIndex(of: ".") else { return false }
        let prefix = trimmed[..<dotIdx]
        guard !prefix.isEmpty && prefix.count <= 3 && prefix.allSatisfy({ $0.isNumber }) else { return false }
        let afterDot = trimmed.index(after: dotIdx)
        return afterDot < trimmed.endIndex && trimmed[afterDot] == " "
    }

    var paragraphs: [String] = []
    var current: [String] = []
    var prevWasHeader = false

    func flush() {
        if !current.isEmpty {
            paragraphs.append(current.joined(separator: " "))
            current.removeAll(keepingCapacity: true)
        }
        prevWasHeader = false
    }

    for line in rawLines {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            flush()
            continue
        }
        if isStandaloneHeaderLine(trimmed) {
            flush()
            paragraphs.append(trimmed)
            prevWasHeader = true
            continue
        }
        if prevWasHeader || startsNumberedClause(trimmed) {
            flush()
        }
        current.append(trimmed)
    }
    flush()
    return paragraphs
}

private func appendLine(
    to dest: NSMutableAttributedString,
    content: NSAttributedString,
    style: NSParagraphStyle
) {
    let line = NSMutableAttributedString(attributedString: content)
    line.append(NSAttributedString(string: "\n", attributes: content.length > 0 ? content.attributes(at: content.length - 1, effectiveRange: nil) : [:]))
    line.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: line.length))
    dest.append(line)
}

private func appendPlainLine(
    to dest: NSMutableAttributedString,
    text: String,
    font: NSFont,
    style: NSParagraphStyle
) {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .paragraphStyle: style
    ]
    dest.append(NSAttributedString(string: text + "\n", attributes: attrs))
}

private func formatShaBulletText(_ rawBullet: String) -> String {
    // Place `(SHA-256: ` onto a clean hanging-indented continuation line (`\u{2028}`) so 64-hex digests
    // never shatter mid-token inside Installer.app's ~430pt-wide NSTextView.
    if let range = rawBullet.range(of: " (SHA-256: `") {
        var copy = rawBullet
        copy.replaceSubrange(range, with: "\u{2028}(SHA-256:\u{00A0}`")
        return copy
    }
    return rawBullet
}

private func buildLicenseAttributedString(
    locale: LicenseLocale,
    licenseText: String,
    noticesMarkdown: String
) -> NSAttributedString {
    let doc = NSMutableAttributedString()

    // Document Title & Localized Overview
    appendPlainLine(
        to: doc,
        text: locale.title,
        font: LicenseTypography.systemFont(size: 15.5, weight: .bold),
        style: LicenseTypography.paragraphStyle(spacingBefore: 2, spacingAfter: 4, lineHeightMultiple: 1.18)
    )
    appendPlainLine(
        to: doc,
        text: locale.intro,
        font: LicenseTypography.systemFont(size: 11.0, weight: .regular),
        style: LicenseTypography.paragraphStyle(spacingBefore: 0, spacingAfter: 10, lineHeightMultiple: 1.24)
    )

    // Part I — MIT License (unwrapped flowing paragraphs)
    appendPlainLine(
        to: doc,
        text: locale.partOneHeading,
        font: LicenseTypography.systemFont(size: 13.0, weight: .bold),
        style: LicenseTypography.paragraphStyle(spacingBefore: 6, spacingAfter: 6, lineHeightMultiple: 1.2)
    )

    let mitParagraphs = reflowLicenseBlockLines(normalizeLineEndings(licenseText).components(separatedBy: "\n"))
    for (idx, para) in mitParagraphs.enumerated() {
        let isHeader = (idx <= 1) || para == "MIT License" || para.hasPrefix("Copyright ")
        appendPlainLine(
            to: doc,
            text: para,
            font: LicenseTypography.systemFont(size: 11.0, weight: isHeader ? .semibold : .regular),
            style: LicenseTypography.paragraphStyle(
                spacingBefore: 0,
                spacingAfter: isHeader ? 4 : 7,
                lineHeightMultiple: 1.24
            )
        )
    }

    // Part II — Third-Party Notices & License Attributions (rendered Markdown)
    appendPlainLine(
        to: doc,
        text: locale.partTwoHeading,
        font: LicenseTypography.systemFont(size: 13.0, weight: .bold),
        style: LicenseTypography.paragraphStyle(spacingBefore: 14, spacingAfter: 6, lineHeightMultiple: 1.2)
    )

    let mdLines = normalizeLineEndings(noticesMarkdown).components(separatedBy: "\n")
    var inFence = false
    var fenceLines: [String] = []
    var proseBuffer: [String] = []

    func flushProse() {
        guard !proseBuffer.isEmpty else { return }
        let joined = proseBuffer.joined(separator: " ")
        proseBuffer.removeAll(keepingCapacity: true)
        let styled = parseInlineMarkdown(joined, baseSize: 11.0, baseWeight: .regular)
        appendLine(
            to: doc,
            content: styled,
            style: LicenseTypography.paragraphStyle(spacingBefore: 0, spacingAfter: 6, lineHeightMultiple: 1.24)
        )
    }

    func flushFence() {
        let paras = reflowLicenseBlockLines(fenceLines)
        fenceLines.removeAll(keepingCapacity: true)
        for (idx, para) in paras.enumerated() {
            let isHead = (para == "MIT License" || para == "Apache License" ||
                          para.hasPrefix("Copyright ") || para.hasPrefix("Version ") ||
                          para.hasPrefix("TERMS AND CONDITIONS") || para == "END OF TERMS AND CONDITIONS")
            appendPlainLine(
                to: doc,
                text: para,
                font: LicenseTypography.systemFont(size: 10.0, weight: isHead ? .semibold : .regular),
                style: LicenseTypography.paragraphStyle(
                    spacingBefore: idx == 0 ? 4 : 0,
                    spacingAfter: isHead ? 3 : 5,
                    lineHeightMultiple: 1.20,
                    firstLineHeadIndent: 14,
                    headIndent: 14,
                    tailIndent: -6
                )
            )
        }
    }

    var skippedTopH1 = false
    for rawLine in mdLines {
        let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

        if trimmed.hasPrefix("```") {
            flushProse()
            if inFence {
                flushFence()
                inFence = false
            } else {
                inFence = true
            }
            continue
        }

        if inFence {
            fenceLines.append(rawLine)
            continue
        }

        if trimmed.isEmpty {
            flushProse()
            continue
        }

        if trimmed == "---" || trimmed == "***" || trimmed == "___" {
            flushProse()
            continue
        }

        if trimmed.hasPrefix("### ") {
            flushProse()
            let title = String(trimmed.dropFirst(4))
            let styled = parseInlineMarkdown(title, baseSize: 11.2, baseWeight: .semibold, isHeading: true)
            appendLine(
                to: doc,
                content: styled,
                style: LicenseTypography.paragraphStyle(spacingBefore: 9, spacingAfter: 4, lineHeightMultiple: 1.2)
            )
            continue
        }

        if trimmed.hasPrefix("## ") {
            flushProse()
            let title = String(trimmed.dropFirst(3))
            let styled = parseInlineMarkdown(title, baseSize: 12.0, baseWeight: .bold, isHeading: true)
            appendLine(
                to: doc,
                content: styled,
                style: LicenseTypography.paragraphStyle(spacingBefore: 12, spacingAfter: 5, lineHeightMultiple: 1.2)
            )
            continue
        }

        if trimmed.hasPrefix("# ") {
            flushProse()
            if !skippedTopH1 {
                // Already emitted localized Part II heading above
                skippedTopH1 = true
                continue
            }
            let title = String(trimmed.dropFirst(2))
            let styled = parseInlineMarkdown(title, baseSize: 13.0, baseWeight: .bold, isHeading: true)
            appendLine(
                to: doc,
                content: styled,
                style: LicenseTypography.paragraphStyle(spacingBefore: 14, spacingAfter: 6, lineHeightMultiple: 1.2)
            )
            continue
        }

        // Level-2 indented bullet (`  - ...`)
        if rawLine.hasPrefix("  - ") || rawLine.hasPrefix("\t- ") {
            flushProse()
            let bodyRaw = String(trimmed.dropFirst(2))
            let bodyText = formatShaBulletText(bodyRaw)
            let bullet = NSMutableAttributedString(
                string: "◦\t",
                attributes: [.font: LicenseTypography.systemFont(size: 10.5, weight: .regular)]
            )
            bullet.append(parseInlineMarkdown(bodyText, baseSize: 10.5, baseWeight: .regular))
            appendLine(
                to: doc,
                content: bullet,
                style: LicenseTypography.paragraphStyle(
                    spacingBefore: 0,
                    spacingAfter: 3.5,
                    lineHeightMultiple: 1.20,
                    firstLineHeadIndent: 18,
                    headIndent: 32,
                    tabStopLocation: 32
                )
            )
            continue
        }

        // Level-1 bullet (`- ...`)
        if trimmed.hasPrefix("- ") {
            flushProse()
            let bodyRaw = String(trimmed.dropFirst(2))
            let bodyText = formatShaBulletText(bodyRaw)
            let bullet = NSMutableAttributedString(
                string: "•\t",
                attributes: [.font: LicenseTypography.systemFont(size: 11.0, weight: .regular)]
            )
            bullet.append(parseInlineMarkdown(bodyText, baseSize: 11.0, baseWeight: .regular))
            appendLine(
                to: doc,
                content: bullet,
                style: LicenseTypography.paragraphStyle(
                    spacingBefore: 0,
                    spacingAfter: 4.0,
                    lineHeightMultiple: 1.22,
                    firstLineHeadIndent: 4,
                    headIndent: 18,
                    tabStopLocation: 18
                )
            )
            continue
        }

        proseBuffer.append(trimmed)
    }

    if inFence {
        flushFence()
    }
    flushProse()

    if doc.length > 0 {
        doc.addAttribute(.foregroundColor, value: NSColor.textColor, range: NSRange(location: 0, length: doc.length))
    }

    return doc
}

/// Exports RTF preserving AppKit's semantic `\expandedcolortbl` (`\cname textColor;`) so macOS
/// Installer.app's NSTextView renders crisp white ink in Dark Mode and black ink in Light Mode / Print.
private func exportAdaptiveRTF(_ attr: NSAttributedString) throws -> Data {
    let data = try attr.data(
        from: NSRange(location: 0, length: attr.length),
        documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
    )
    guard let rtfString = String(data: data, encoding: .ascii) ?? String(data: data, encoding: .utf8),
          rtfString.contains("expandedcolortbl"),
          rtfString.contains("\\cname textColor;") else {
        throw NSError(domain: "LicenseGen", code: 2, userInfo: [NSLocalizedDescriptionKey: "Serialized RTF missing semantic \\expandedcolortbl \\cname textColor;"])
    }
    return data
}

private func verifyAdaptiveRTF(_ rtfData: Data, label: String) throws -> NSAttributedString {
    let reloaded = try NSAttributedString(
        data: rtfData,
        options: [.documentType: NSAttributedString.DocumentType.rtf],
        documentAttributes: nil
    )
    let text = reloaded.string
    guard reloaded.length >= 4000 else {
        throw NSError(domain: "LicenseGen", code: 10, userInfo: [NSLocalizedDescriptionKey: "\(label): RTF text too short (\(reloaded.length))"])
    }
    let forbidden = ["## ", "### ", "**", "```", "`", "\r", "========"]
    for token in forbidden {
        if text.contains(token) {
            throw NSError(domain: "LicenseGen", code: 11, userInfo: [NSLocalizedDescriptionKey: "\(label): unrendered token '\(token)' found in RTF"])
        }
    }
    let expectedUnwrapped = "Permission is hereby granted, free of charge, to any person obtaining a copy of this software"
    guard text.contains(expectedUnwrapped) else {
        throw NSError(domain: "LicenseGen", code: 12, userInfo: [NSLocalizedDescriptionKey: "\(label): MIT license paragraph was not unwrapped cleanly"])
    }
    var hasInvalidColor = false
    reloaded.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: reloaded.length), options: []) { val, _, stop in
        guard let color = val as? NSColor,
              color.type == .catalog,
              color.catalogNameComponent == "System",
              color.colorNameComponent == "textColor" else {
            hasInvalidColor = true
            stop.pointee = true
            return
        }
    }
    if hasInvalidColor {
        throw NSError(domain: "LicenseGen", code: 13, userInfo: [NSLocalizedDescriptionKey: "\(label): missing dynamic System textColor attribute (breaks Dark Mode adaptation)"])
    }
    return reloaded
}

private func renderPreviewPNG(
    attributed: NSAttributedString,
    isDark: Bool,
    scrollY: CGFloat,
    outputPath: String
) throws {
    let width: CGFloat = 460
    let height: CGFloat = 380
    let appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)!

    let window = NSWindow(
        contentRect: NSRect(x: -4000, y: -4000, width: width, height: height),
        styleMask: [.borderless],
        backing: .buffered,
        defer: false
    )
    window.appearance = appearance

    let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height))
    scrollView.appearance = appearance
    scrollView.hasVerticalScroller = true
    scrollView.borderType = .bezelBorder
    scrollView.drawsBackground = true

    let contentSize = scrollView.contentSize
    let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: contentSize.width, height: contentSize.height))
    textView.appearance = appearance
    textView.isEditable = false
    textView.isSelectable = true
    textView.isVerticallyResizable = true
    textView.isHorizontallyResizable = false
    textView.autoresizingMask = [.width]
    textView.drawsBackground = true
    textView.backgroundColor = .textBackgroundColor
    textView.textColor = .textColor
    textView.textContainerInset = NSSize(width: 12, height: 10)
    textView.textContainer?.containerSize = NSSize(width: contentSize.width - 24, height: CGFloat.greatestFiniteMagnitude)
    textView.textContainer?.widthTracksTextView = true

    // Populate with reloaded RTF (encoding dynamic System textColor via \expandedcolortbl \cname textColor;)
    textView.textStorage?.setAttributedString(attributed)
    scrollView.documentView = textView
    window.contentView = scrollView

    var captured: NSBitmapImageRep?
    appearance.performAsCurrentDrawingAppearance {
        if let lm = textView.layoutManager, let tc = textView.textContainer {
            lm.ensureLayout(for: tc)
            let used = lm.usedRect(for: tc)
            textView.frame = NSRect(x: 0, y: 0, width: contentSize.width, height: max(contentSize.height, used.height + 24))
        }
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: scrollY))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        scrollView.layoutSubtreeIfNeeded()

        let scale = 2
        let pixW = Int(width) * scale
        let pixH = Int(height) * scale
        if let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixW,
            pixelsHigh: pixH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) {
            rep.size = NSSize(width: width, height: height)
            NSGraphicsContext.saveGraphicsState()
            if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.current = ctx
                ctx.imageInterpolation = .high
                scrollView.displayIgnoringOpacity(scrollView.bounds, in: ctx)
                captured = rep
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    guard let rep = captured, let png = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "LicenseGen", code: 20, userInfo: [NSLocalizedDescriptionKey: "Failed to render preview PNG \(outputPath)"])
    }
    try png.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
}

struct LicenseGenMain {
    static func main() {
        let args = CommandLine.arguments
        guard args.count >= 4 else {
            fputs("Usage: LicenseGen <LICENSE.txt> <THIRD_PARTY_NOTICES.md> <pkg-resources-dir> [--preview-dir <dir>]\n", stderr)
            exit(2)
        }

        let licensePath = args[1]
        let noticesPath = args[2]
        let outDir = args[3]
        var previewDir: String? = nil
        if let idx = args.firstIndex(of: "--preview-dir"), idx + 1 < args.count {
            previewDir = args[idx + 1]
        }

        do {
            let licenseText = try String(contentsOfFile: licensePath, encoding: .utf8)
            let noticesText = try String(contentsOfFile: noticesPath, encoding: .utf8)
            let fm = FileManager.default
            try fm.createDirectory(atPath: outDir, withIntermediateDirectories: true)

            var verifiedEn: NSAttributedString? = nil
            for locale in LicenseLocale.allCases {
                let attr = buildLicenseAttributedString(locale: locale, licenseText: licenseText, noticesMarkdown: noticesText)
                let rtfData = try exportAdaptiveRTF(attr)
                let reloaded = try verifyAdaptiveRTF(rtfData, label: "\(locale.lprojDirName)/License.rtf")

                let locDir = (outDir as NSString).appendingPathComponent(locale.lprojDirName)
                try fm.createDirectory(atPath: locDir, withIntermediateDirectories: true)
                let locOut = (locDir as NSString).appendingPathComponent("License.rtf")
                try rtfData.write(to: URL(fileURLWithPath: locOut), options: .atomic)

                if locale == .en {
                    verifiedEn = reloaded
                    let rootOut = (outDir as NSString).appendingPathComponent("License.rtf")
                    try rtfData.write(to: URL(fileURLWithPath: rootOut), options: .atomic)
                }
            }

            if let pDir = previewDir, let enAttr = verifiedEn {
                _ = NSApplication.shared
                NSApp.setActivationPolicy(.accessory)
                try fm.createDirectory(atPath: pDir, withIntermediateDirectories: true)
                try renderPreviewPNG(attributed: enAttr, isDark: false, scrollY: 0, outputPath: (pDir as NSString).appendingPathComponent("license-light-top.png"))
                try renderPreviewPNG(attributed: enAttr, isDark: false, scrollY: 430, outputPath: (pDir as NSString).appendingPathComponent("license-light-notices.png"))
                try renderPreviewPNG(attributed: enAttr, isDark: true, scrollY: 0, outputPath: (pDir as NSString).appendingPathComponent("license-dark-top.png"))
                try renderPreviewPNG(attributed: enAttr, isDark: true, scrollY: 430, outputPath: (pDir as NSString).appendingPathComponent("license-dark-notices.png"))
                print("[LicenseGen] Rendered 4 Retina NSTextView Light/Dark previews in \(pDir)")
            }

            print("[LicenseGen] Generated & verified adaptive RTF licenses (root + en/zh-Hant/zh-Hans) in \(outDir)")
        } catch {
            fputs("[LicenseGen] ERROR: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }
}

LicenseGenMain.main()
