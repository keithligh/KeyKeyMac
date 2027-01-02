import Foundation
import CoreFoundation

// MARK: - Custom & Built-In .cin Table Helper (1:1 port of CinHelper.cs)

public final class KeyKeyCinTableInfo: Identifiable {
    public var id: String { moduleId }
    public var filePath: String = ""
    public var fileName: String = ""
    public var moduleId: String = ""
    public var ename: String = ""
    public var cname: String = ""
    public var tcname: String = ""
    public var scname: String = ""
    public var keynameCount: Int = 0
    public var entryCount: Int = 0
    public var isBuiltIn: Bool = false
    public var autoCompose: Bool? = nil
    public var maxKeystroke: Int? = nil
    public var cangjieRadicalMatchCount: Int = 0
    public var maxObservedKeyLength: Int = 0

    public init() {}

    public func localizedName(uiLang: String) -> String {
        let norm = KeyKeyLocalization.normalizeUiLanguage(uiLang)
        if norm == "zh-HK" {
            if !tcname.isEmpty { return tcname }
            if !cname.isEmpty { return cname }
        } else if norm == "zh-CN" {
            if !scname.isEmpty { return scname }
            if !cname.isEmpty { return cname }
        }
        if !ename.isEmpty { return ename }
        if !cname.isEmpty { return cname }
        if !tcname.isEmpty { return tcname }
        if !scname.isEmpty { return scname }
        if !fileName.isEmpty {
            let stem = (fileName as NSString).deletingPathExtension
            if !stem.isEmpty { return stem }
        }
        return moduleId
    }
}

public struct KeyKeyCinError: Error, LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum KeyKeyCinHelper {
    private static let canonicalCangjieRadicals: [String: String] = [
        "a": "日", "b": "月", "c": "金", "d": "木", "e": "水", "f": "火",
        "g": "土", "h": "竹", "i": "戈", "j": "十", "k": "大", "l": "中",
        "m": "一", "n": "弓", "o": "人", "p": "心", "q": "手", "r": "口",
        "s": "尸", "t": "廿", "u": "山", "v": "女", "w": "田", "y": "卜"
    ]

    public static func moduleIdFromFileName(_ fileName: String) -> String {
        let clean = (fileName as NSString).lastPathComponent
        return "Generic-" + clean.replacingOccurrences(of: ".", with: "-")
    }

    public static func isBuiltInCangjieOrQuickModule(_ moduleId: String) -> Bool {
        let lower = moduleId.lowercased()
        return lower == "generic-cj-cin" ||
            lower == "generic-simplex-cin" ||
            lower == "generic-cj5-hk-cin" ||
            lower == "generic-simplex5-hk-cin"
    }

    public static func isCangjieLikeCin(moduleId: String, info: KeyKeyCinTableInfo?) -> Bool {
        let lower = moduleId.lowercased()
        if lower == "generic-relaxhk-cin" || lower == "generic-newyale-cin" || lower == "generic-stroke5-cin" {
            return false
        }
        let names = [moduleId, info?.fileName, info?.ename, info?.cname, info?.tcname, info?.scname].compactMap { $0 }
        for n in names where !n.isEmpty {
            let nl = n.lowercased()
            if nl.contains("simplex") || nl.contains("quick") ||
                n.contains("速成") || n.contains("簡易") || n.contains("简易") {
                return false
            }
        }
        if lower.contains("cj") && lower.hasSuffix("cin") {
            return true
        }
        for n in names where !n.isEmpty {
            let nl = n.lowercased()
            if nl.contains("cangjie") || nl.contains("chajei") || nl.contains("changjie") ||
                n.contains("倉頡") || n.contains("仓颉") {
                return true
            }
        }
        if let info = info, info.cangjieRadicalMatchCount >= 20 {
            let maxLen = info.maxKeystroke ?? (info.maxObservedKeyLength > 0 ? info.maxObservedKeyLength : 5)
            if maxLen >= 3 {
                return true
            }
        }
        return false
    }

    public static func decodeCinBytes(_ data: Data) -> Result<String, KeyKeyCinError> {
        return decodeTraditionalTextBytes(data)
    }

    public static func decodeTraditionalTextBytes(_ data: Data) -> Result<String, KeyKeyCinError> {
        if data.isEmpty {
            return .failure(KeyKeyCinError("The text file is empty."))
        }
        let bytes = [UInt8](data)

        // 1. UTF-8 BOM
        if bytes.count >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF {
            let slice = Array(bytes[3...])
            if slice.contains(0) {
                return .failure(KeyKeyCinError("Binary NUL byte detected in UTF-8 file."))
            }
            if let s = String(bytes: slice, encoding: .utf8) {
                return .success(s)
            }
            return .failure(KeyKeyCinError("Invalid UTF-8 byte sequence after BOM."))
        }

        // 2. UTF-16LE BOM
        if bytes.count >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE {
            guard bytes.count % 2 == 0 else {
                return .failure(KeyKeyCinError("Truncated UTF-16LE encoding."))
            }
            let payload = Data(bytes[2...])
            if let s = String(data: payload, encoding: .utf16LittleEndian) {
                if s.utf16.contains(0) {
                    return .failure(KeyKeyCinError("Binary NUL code unit detected in UTF-16LE file."))
                }
                return .success(s)
            }
            return .failure(KeyKeyCinError("Invalid UTF-16LE encoding."))
        }

        // 3. UTF-16BE BOM
        if bytes.count >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF {
            guard bytes.count % 2 == 0 else {
                return .failure(KeyKeyCinError("Truncated UTF-16BE encoding."))
            }
            let payload = Data(bytes[2...])
            if let s = String(data: payload, encoding: .utf16BigEndian) {
                if s.utf16.contains(0) {
                    return .failure(KeyKeyCinError("Binary NUL code unit detected in UTF-16BE file."))
                }
                return .success(s)
            }
            return .failure(KeyKeyCinError("Invalid UTF-16BE encoding."))
        }

        // Reject raw NUL
        if bytes.contains(0) {
            return .failure(KeyKeyCinError("Binary NUL byte detected; file is not a valid plain-text file."))
        }

        // 4. Strict UTF-8
        if let s = String(data: data, encoding: .utf8) {
            return .success(s)
        }

        // 5. Strict CP950 / Big5-HKSCS via CoreFoundation
        let encodings: [CFStringEncoding] = [0x0423, 0x0A06]
        for enc in encodings {
            if let cf = bytes.withUnsafeBufferPointer({ buf -> CFString? in
                guard let base = buf.baseAddress else { return nil }
                return CFStringCreateWithBytes(nil, base, buf.count, enc, false)
            }) {
                return .success(cf as String)
            }
        }
        return .failure(KeyKeyCinError("Unsupported or corrupt text encoding (expected UTF-8, UTF-16, or Big5/CP950)."))
    }

    private static func splitKeyValue(_ line: String) -> (String, String) {
        if let idx = line.firstIndex(where: { $0 == " " || $0 == "\t" }) {
            let first = String(line[..<idx])
            let rest = String(line[line.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
            return (first, rest)
        }
        return (line, "")
    }

    public static func parseAndNormalize(sourcePath: String) -> Result<(KeyKeyCinTableInfo, String), KeyKeyCinError> {
        let fm = FileManager.default
        guard !sourcePath.isEmpty, fm.fileExists(atPath: sourcePath) else {
            return .failure(KeyKeyCinError("Source .cin file does not exist."))
        }
        guard (sourcePath as NSString).pathExtension.lowercased() == "cin" else {
            return .failure(KeyKeyCinError("File does not have a .cin extension."))
        }
        guard let rawData = try? Data(contentsOf: URL(fileURLWithPath: sourcePath)) else {
            return .failure(KeyKeyCinError("Unable to read .cin file."))
        }

        let decoded: String
        switch decodeCinBytes(rawData) {
        case .success(let s): decoded = s
        case .failure(let e): return .failure(e)
        }

        let normalized = decoded
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")

        let fileName = (sourcePath as NSString).lastPathComponent
        let info = KeyKeyCinTableInfo()
        info.filePath = sourcePath
        info.fileName = fileName
        info.moduleId = moduleIdFromFileName(fileName)

        var section = 0 // 0=Header, 1=Keyname, 2=Chardef
        var keynameKeys = Set<String>()

        for var rawLine in normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if rawLine.hasPrefix("\u{FEFF}") {
                rawLine.removeFirst()
            }
            if section == 0 {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.isEmpty || line.hasPrefix("#") { continue }
                let (first, rest) = splitKeyValue(line)
                let firstLower = first.lowercased()
                let restLower = rest.lowercased()
                if firstLower == "%keyname" {
                    if restLower == "begin" { section = 1 }
                    else if restLower == "end" { section = 0 }
                    continue
                }
                if firstLower == "%chardef" {
                    if restLower == "begin" { section = 2 }
                    else if restLower == "end" { section = 0 }
                    continue
                }
                if first.count > 1 && first.hasPrefix("%") {
                    let val = rest.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                    switch firstLower {
                    case "%ename": info.ename = val
                    case "%cname": info.cname = val
                    case "%tcname": info.tcname = val
                    case "%scname": info.scname = val
                    case "%auto_compose":
                        let vl = val.lowercased()
                        if vl == "true" || vl == "1" || vl == "yes" { info.autoCompose = true }
                        else if vl == "false" || vl == "0" || vl == "no" { info.autoCompose = false }
                    case "%max_keystroke":
                        if let mk = Int(val), mk >= 1 && mk <= 100 { info.maxKeystroke = mk }
                    default: break
                    }
                }
                continue
            }

            let bodyLine = String(rawLine.drop(while: { $0 == " " || $0 == "\t" }))
            if bodyLine.isEmpty { continue }
            let (bFirst, bRest) = splitKeyValue(bodyLine)
            if section == 1 && bFirst.lowercased() == "%keyname" && bRest.lowercased() == "end" {
                section = 0
                continue
            }
            if section == 2 && bFirst.lowercased() == "%chardef" && bRest.lowercased() == "end" {
                section = 0
                continue
            }
            if bRest.isEmpty || (bFirst.count > 1 && bFirst.hasPrefix("#")) { continue }
            if section == 2 && bFirst == "#" && !keynameKeys.isEmpty && !keynameKeys.contains("#") { continue }

            if section == 1 {
                let lowerKey = bFirst.lowercased()
                if keynameKeys.insert(lowerKey).inserted {
                    if canonicalCangjieRadicals[lowerKey] == bRest {
                        info.cangjieRadicalMatchCount += 1
                    }
                }
                info.keynameCount += 1
            } else if section == 2 {
                if bFirst.count > info.maxObservedKeyLength {
                    info.maxObservedKeyLength = bFirst.count
                }
                info.entryCount += 1
            }
        }

        if info.entryCount <= 0 {
            return .failure(KeyKeyCinError("No valid %chardef entries found in .cin table."))
        }
        return .success((info, normalized))
    }

    /// Canonical built-in IM ordering matching `EngineRust::available_input_methods` and
    /// `KeyKeyWin` `CinHelper.BuiltInOrderedModuleIds` (`v1.2.1`, 12 built-in modules).
    public static let builtInOrderedModuleIds: [String] = [
        "SmartCantonese",
        "BlendedMixed",
        "Generic-NewYale-cin",
        "Generic-Relaxhk-cin",
        "Generic-simplex-cin",
        "Generic-cj-cin",
        "Generic-simplex5-hk-cin",
        "Generic-cj5-hk-cin",
        "Generic-stroke5-cin",
        "HanyuPinyin",
        "SmartMandarin",
        "TraditionalMandarin"
    ]

    public static func builtInGenericModules() -> [KeyKeyCinTableInfo] {
        func make(_ id: String, tc: String, sc: String, en: String) -> KeyKeyCinTableInfo {
            let i = KeyKeyCinTableInfo()
            i.moduleId = id
            i.tcname = tc
            i.scname = sc
            i.ename = en
            i.isBuiltIn = true
            return i
        }
        return [
            make("Generic-NewYale-cin", tc: "新耶魯（單字碼表）", sc: "新耶鲁（单字码表）", en: "NewYale (Single-Char Table)"),
            make("Generic-Relaxhk-cin", tc: "鬆馳耶魯", sc: "松驰耶鲁", en: "RelaxHK Cantonese (鬆馳耶魯)"),
            make("Generic-simplex-cin", tc: "速成三代", sc: "速成三代", en: "Quick 3"),
            make("Generic-cj-cin", tc: "倉頡三代", sc: "仓颉三代", en: "Cangjie 3"),
            make("Generic-simplex5-hk-cin", tc: "速成五代（香港）", sc: "速成五代（香港）", en: "Quick 5 (HK)"),
            make("Generic-cj5-hk-cin", tc: "倉頡五代（香港）", sc: "仓颉五代（香港）", en: "Cangjie 5 (HK)"),
            make("Generic-stroke5-cin", tc: "五筆畫", sc: "五笔画", en: "5-Stroke")
        ]
    }

    public static func isBuiltInGenericModule(_ moduleId: String) -> Bool {
        return builtInGenericModules().contains { $0.moduleId.caseInsensitiveCompare(moduleId) == .orderedSame }
    }

    private static func isGeneratedCinStagingTempName(_ fileName: String) -> Bool {
        let lower = fileName.lowercased()
        guard lower.hasSuffix(".cin") else { return false }
        let stem = lower.dropLast(4) // strip ".cin"
        guard let marker = stem.range(of: ".tmp.", options: .backwards) else { return false }
        let tail = stem[marker.upperBound...]
        let parts = tail.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 2
            && !parts[0].isEmpty && parts[0].allSatisfy(\.isASCII) && parts[0].allSatisfy(\.isNumber)
            && !parts[1].isEmpty && parts[1].allSatisfy(\.isASCII) && parts[1].allSatisfy(\.isNumber)
    }

    public static func discoverInstalledGenericCins(userDir: String) -> [KeyKeyCinTableInfo] {
        let genericDir = (userDir as NSString).appendingPathComponent("DataTables/Generic")
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: genericDir) else {
            return []
        }
        var result: [KeyKeyCinTableInfo] = []
        for file in entries.sorted(by: { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }) {
            guard (file as NSString).pathExtension.lowercased() == "cin" else { continue }
            if isGeneratedCinStagingTempName(file) { continue }
            let fullPath = (genericDir as NSString).appendingPathComponent(file)
            if case .success(let (info, _)) = parseAndNormalize(sourcePath: fullPath) {
                result.append(info)
            }
        }
        return result
    }

    public static func loadOrCreateDefaultGenericPlist(
        userDir: String,
        moduleId: String,
        parsedInfo: KeyKeyCinTableInfo? = nil
    ) -> KeyKeyPlistDocument {
        let path = KeyKeyPlistStore.pathForModule(userDir: userDir, moduleSuffix: moduleId)
        let doc = KeyKeyPlistStore.load(path: path)
        seedMissingGenericDefaults(doc: doc, userDir: userDir, moduleId: moduleId, parsedInfo: parsedInfo)
        return doc
    }

    public static func createDefaultGenericPlist(
        userDir: String,
        moduleId: String,
        parsedInfo: KeyKeyCinTableInfo? = nil
    ) -> KeyKeyPlistDocument {
        let doc = KeyKeyPlistDocument()
        seedMissingGenericDefaults(doc: doc, userDir: userDir, moduleId: moduleId, parsedInfo: parsedInfo)
        return doc
    }

    public static func seedMissingGenericDefaults(
        doc: KeyKeyPlistDocument,
        userDir: String,
        moduleId: String,
        parsedInfo: KeyKeyCinTableInfo? = nil
    ) {
        let lower = moduleId.lowercased()

        var defMaxLen = "20"
        var defCommitAtMax = false
        var defDynamicFreq = true
        var defClearOnError = false
        var defAutoCompose = false
        let defSpaceFirst = false
        var defSendFirstOnePage = false
        var defMatchOne = "?"
        var defMatchMore = "*"
        var seedCangjieExtras = false
        let isStroke5 = (lower == "generic-stroke5-cin")

        var effectiveInfo = parsedInfo
        if effectiveInfo == nil && !userDir.isEmpty && !isBuiltInGenericModule(moduleId) {
            effectiveInfo = discoverInstalledGenericCins(userDir: userDir)
                .first { $0.moduleId.caseInsensitiveCompare(moduleId) == .orderedSame }
        }

        if lower == "generic-relaxhk-cin" {
            defMaxLen = "20"; defAutoCompose = true
        } else if lower == "generic-newyale-cin" {
            defMaxLen = "12"; defAutoCompose = true
        } else if lower == "generic-simplex5-hk-cin" {
            defMaxLen = "2"; defCommitAtMax = true; defDynamicFreq = true; defClearOnError = true
            defAutoCompose = false; defMatchOne = ""; defMatchMore = ""; seedCangjieExtras = true
        } else if isStroke5 {
            defMaxLen = "24"; defAutoCompose = true
        } else if isCangjieLikeCin(moduleId: moduleId, info: effectiveInfo) {
            defMaxLen = effectiveInfo?.maxKeystroke.map(String.init) ?? "5"
            defCommitAtMax = false; defDynamicFreq = false
            defAutoCompose = effectiveInfo?.autoCompose ?? false
            defClearOnError = !defAutoCompose
            defSendFirstOnePage = true
            seedCangjieExtras = true
        } else if lower.contains("simplex") && lower.hasSuffix("cin") {
            defMaxLen = "2"; defCommitAtMax = true; defDynamicFreq = false; defClearOnError = true
            defAutoCompose = false; defMatchOne = ""; defMatchMore = ""; seedCangjieExtras = true
        } else {
            defMaxLen = effectiveInfo?.maxKeystroke.map(String.init) ?? "20"
            defAutoCompose = effectiveInfo?.autoCompose ?? false
            defClearOnError = false
        }

        if !doc.hasKey("MaximumRadicalLength") { doc.setString("MaximumRadicalLength", defMaxLen) }
        if !doc.hasKey("ShouldCommitAtMaximumRadicalLength") { doc.setBool("ShouldCommitAtMaximumRadicalLength", defCommitAtMax) }
        if !doc.hasKey("UseDynamicFrequency") { doc.setBool("UseDynamicFrequency", defDynamicFreq) }
        if !doc.hasKey("ClearReadingBufferAtCompositionError") { doc.setBool("ClearReadingBufferAtCompositionError", defClearOnError) }
        if !doc.hasKey("ComposeWhileTyping") { doc.setBool("ComposeWhileTyping", defAutoCompose) }
        if !doc.hasKey("UseSpaceAsFirstCandidateSelectionKey") { doc.setBool("UseSpaceAsFirstCandidateSelectionKey", defSpaceFirst) }
        if !doc.hasKey("ShiftKeyAlwaysCommitUppercaseCharacters") { doc.setBool("ShiftKeyAlwaysCommitUppercaseCharacters", false) }
        if defSendFirstOnePage && !doc.hasKey("SendFirstCandidateWithSpaceWithOnePageList") {
            doc.setBool("SendFirstCandidateWithSpaceWithOnePageList", true)
        }
        if !doc.hasKey("MatchOneChar") { doc.setString("MatchOneChar", defMatchOne) }
        if !doc.hasKey("MatchZeroOrMoreChar") { doc.setString("MatchZeroOrMoreChar", defMatchMore) }
        if seedCangjieExtras {
            if !doc.hasKey("UseOverrideTable") { doc.setString("UseOverrideTable", "") }
            if !doc.hasKey("UseCharactersSupportedByEncoding") {
                doc.setString(
                    "UseCharactersSupportedByEncoding",
                    isBuiltInCangjieOrQuickModule(moduleId) ? "BIG5-HKSCS" : ""
                )
            }
        }
        // Strictly scoped to Generic-stroke5-cin ONLY
        if isStroke5 {
            if !doc.hasKey("UseNumpadStrokeKeys") {
                doc.setBool("UseNumpadStrokeKeys", false)
            }
            if !doc.hasKey("UseUiojklStrokeKeys") {
                doc.setBool("UseUiojklStrokeKeys", false)
            }
        }
    }

    public static func installCinHeadless(userDir: String, sourcePath: String) -> Result<KeyKeyCinTableInfo, KeyKeyCinError> {
        let parsed: KeyKeyCinTableInfo
        let normalized: String
        switch parseAndNormalize(sourcePath: sourcePath) {
        case .success(let pair):
            parsed = pair.0
            normalized = pair.1
        case .failure(let err):
            return .failure(err)
        }

        do {
            let dataTablesDir = (userDir as NSString).appendingPathComponent("DataTables")
            let destDir = (dataTablesDir as NSString).appendingPathComponent("Generic")
            // App-owned custom table directories must be owner-only (0700) from creation; the
            // `.cin`/plist writes below go through the 0600 atomic SSOT.
            for dir in [userDir, dataTablesDir, destDir] {
                if let failure = KeyKeyUserDataPermissions.ensureOwnerOnlyDirectory(path: dir) {
                    throw KeyKeyCinError("Cannot secure custom table directory (\(failure.step), errno \(failure.errno)).")
                }
            }
            let destPath = (destDir as NSString).appendingPathComponent(parsed.fileName)
            try KeyKeyPlistStore.writeTextAtomic(path: destPath, utf8Content: normalized, requireNonEmpty: true)
            parsed.filePath = destPath

            // Unsuppress case-insensitively in ModulesSuppressedFromUI
            let generalPath = KeyKeyPlistStore.pathForModule(userDir: userDir)
            let generalDoc = KeyKeyPlistStore.load(path: generalPath)
            var suppressed = generalDoc.getArray("ModulesSuppressedFromUI")
            let beforeCount = suppressed.count
            suppressed.removeAll { $0.caseInsensitiveCompare(parsed.moduleId) == .orderedSame }
            if suppressed.count != beforeCount {
                generalDoc.setArray("ModulesSuppressedFromUI", suppressed)
                try KeyKeyPlistStore.saveAtomic(path: generalPath, doc: generalDoc)
            }

            let modPlistPath = KeyKeyPlistStore.pathForModule(userDir: userDir, moduleSuffix: parsed.moduleId)
            if !FileManager.default.fileExists(atPath: modPlistPath) {
                let modDoc = loadOrCreateDefaultGenericPlist(userDir: userDir, moduleId: parsed.moduleId, parsedInfo: parsed)
                try KeyKeyPlistStore.saveAtomic(path: modPlistPath, doc: modDoc)
            }

            KeyKeyPlistStore.signalConfigReload(userDir: userDir)
            return .success(parsed)
        } catch {
            return .failure(KeyKeyCinError(error.localizedDescription))
        }
    }

    @discardableResult
    public static func removeInstalledCin(userDir: String, moduleId: String) -> Bool {
        guard !isBuiltInGenericModule(moduleId) else { return false }
        let installed = discoverInstalledGenericCins(userDir: userDir)
        guard let match = installed.first(where: { $0.moduleId.caseInsensitiveCompare(moduleId) == .orderedSame }) else {
            return false
        }
        try? FileManager.default.removeItem(atPath: match.filePath)
        let modPlistPath = KeyKeyPlistStore.pathForModule(userDir: userDir, moduleSuffix: match.moduleId)
        try? FileManager.default.removeItem(atPath: modPlistPath)
        KeyKeyPlistStore.signalConfigReload(userDir: userDir)
        return true
    }
}
