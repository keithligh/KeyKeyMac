import Darwin
import Foundation

// MARK: - Apple XML Plist Document (1:1 Schema with KeyKeyWin & EngineRust)

public final class KeyKeyPlistDocument {
    public var strings: [String: String] = [:]
    public var arrays: [String: [String]] = [:]

    public init() {}

    public func getString(_ key: String, defaultValue: String = "") -> String {
        return strings[key] ?? defaultValue
    }

    public func getBool(_ key: String, defaultValue: Bool = false) -> Bool {
        guard let val = strings[key] else { return defaultValue }
        return val.caseInsensitiveCompare("true") == .orderedSame || val == "1"
    }

    public func getInt(_ key: String, defaultValue: Int) -> Int {
        guard let raw = strings[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return defaultValue
        }
        if let parsed = Int(raw) {
            return parsed
        }
        if let dbl = Double(raw), dbl.isFinite {
            let rounded = dbl.rounded()
            if let exact = Int(exactly: rounded) {
                return exact
            }
        }
        return defaultValue
    }

    public func setString(_ key: String, _ value: String) {
        arrays.removeValue(forKey: key)
        strings[key] = value
    }

    public func setBool(_ key: String, _ value: Bool) {
        setString(key, value ? "true" : "false")
    }

    public func getArray(_ key: String) -> [String] {
        return arrays[key] ?? []
    }

    public func setArray(_ key: String, _ values: [String]) {
        strings.removeValue(forKey: key)
        var clean: [String] = []
        for v in values {
            let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !clean.contains(trimmed) {
                clean.append(trimmed)
            }
        }
        arrays[key] = clean
    }

    public func removeKey(_ key: String) {
        strings.removeValue(forKey: key)
        arrays.removeValue(forKey: key)
    }

    public func hasKey(_ key: String) -> Bool {
        return strings[key] != nil || arrays[key] != nil
    }
}

public struct KeyKeyCannedCategory: Equatable {
    public var name: String
    public var isButtonList: Bool
    public var items: [String]
    public var isBuiltIn: Bool

    public init(name: String, isButtonList: Bool, items: [String] = [], isBuiltIn: Bool = false) {
        self.name = name
        self.isButtonList = isButtonList
        self.items = items.filter { !$0.isEmpty }
        self.isBuiltIn = isBuiltIn
    }

    public static func == (lhs: KeyKeyCannedCategory, rhs: KeyKeyCannedCategory) -> Bool {
        return lhs.name == rhs.name &&
            lhs.isButtonList == rhs.isButtonList &&
            lhs.items == rhs.items &&
            lhs.isBuiltIn == rhs.isBuiltIn
    }
}

public struct KeyKeyCustomAssociatedPhrasesParsed: Equatable {
    public let normalizedUtf8: String
    public let headCount: Int
    public let tailCount: Int

    public init(normalizedUtf8: String, headCount: Int, tailCount: Int) {
        self.normalizedUtf8 = normalizedUtf8
        self.headCount = headCount
        self.tailCount = tailCount
    }
}

public struct KeyKeyCustomAssociatedPhrasesDiskState: Equatable {
    public let normalizedUtf8: String
    public let headCount: Int
    public let tailCount: Int
    public let fileExistsOnDisk: Bool

    public init(normalizedUtf8: String, headCount: Int, tailCount: Int, fileExistsOnDisk: Bool) {
        self.normalizedUtf8 = normalizedUtf8
        self.headCount = headCount
        self.tailCount = tailCount
        self.fileExistsOnDisk = fileExistsOnDisk
    }
}

public struct KeyKeyCustomEnglishTranslationParsed: Equatable {
    public let normalizedUtf8: String
    public let wordCount: Int
    public let candidateCount: Int

    public init(normalizedUtf8: String, wordCount: Int, candidateCount: Int) {
        self.normalizedUtf8 = normalizedUtf8
        self.wordCount = wordCount
        self.candidateCount = candidateCount
    }
}

public struct KeyKeyCustomEnglishTranslationDiskState: Equatable {
    public let normalizedUtf8: String
    public let wordCount: Int
    public let candidateCount: Int
    public let fileExistsOnDisk: Bool

    public init(normalizedUtf8: String, wordCount: Int, candidateCount: Int, fileExistsOnDisk: Bool) {
        self.normalizedUtf8 = normalizedUtf8
        self.wordCount = wordCount
        self.candidateCount = candidateCount
        self.fileExistsOnDisk = fileExistsOnDisk
    }
}

public enum KeyKeyPlistStore {
    /// Matches `EngineRust/src/engine.rs` `LOADER_IDENTIFIER` so macOS and Windows plists are 100% compatible.
    public static let vendorId = "com.keykeywin.KeyKey"
    public static let defaultPrimaryInputMethod = "SmartCantonese"
    /// v1.2.0/v1.2.1 canonical absent-key defaults (strictly seed-missing-only on upgrade).
    public static let defaultUseSpaceAsFirstCandidate = false
    public static let defaultSmartCantoneseFuzzyLazySounds = true
    public static let defaultSmartCantonesePhonologicalAbbrev = true
    public static let defaultSmartCantoneseMixedAbbrev = true
    public static let reloadGenMarkerFileName = ".keykey_reload_gen"
    public static let customAssociatedPhrasesFileName = "CustomAssociatedPhrases.txt"
    public static let associatedPhraseMaxTailsPerHead = 72
    public static let customAssociatedPhrasesMaxBytes = 4 * 1024 * 1024
    public static let customEnglishTranslationFileName = "CustomEnglishTranslation.txt"
    public static let customEnglishTranslationMaxCandidatesPerWord = 24
    public static let customEnglishTranslationMaxBytes = 4 * 1024 * 1024
    public static let reloadNotificationName = Notification.Name("com.keithli.inputmethod.KeyKey.ReloadConfig")
    public static let openPreferencesTabNotification = Notification.Name("com.keithli.inputmethod.KeyKey.OpenPreferencesTab")

    public static func resolveUserConfigDir(overrideDir: String? = nil) -> String {
        let fm = FileManager.default
        if let dir = overrideDir, !dir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ensureAppOwnedRootDirectory(path: dir)
            return dir
        }
        let env = ProcessInfo.processInfo.environment
        for key in ["KEYKEY_USER_DIR", "KEYKEYWIN_USER_DIR"] {
            if let dir = env[key], !dir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ensureAppOwnedRootDirectory(path: dir)
                return dir
            }
        }
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let keyKeyDir = appSupport.appendingPathComponent("KeyKey", isDirectory: true).path
        ensureAppOwnedRootDirectory(path: keyKeyDir)
        return keyKeyDir
    }

    /// Creates/tightens the app-owned user data root to `0700` without modifying any parent
    /// directory above it (e.g. `~/Library` or `~/Library/Application Support`). Missing parent
    /// levels are created with system defaults only so the final root can be created `0700`.
    private static func ensureAppOwnedRootDirectory(path: String) {
        let fm = FileManager.default
        let parent = (path as NSString).deletingLastPathComponent
        if !parent.isEmpty && !fm.fileExists(atPath: parent) {
            try? fm.createDirectory(atPath: parent, withIntermediateDirectories: true)
        }
        if let failure = KeyKeyUserDataPermissions.ensureOwnerOnlyDirectory(path: path) {
            // Best-effort fallback for unusual parent layouts (never follows symlinks).
            if failure.step == "lstat" || failure.step == "mkdir" {
                try? fm.createDirectory(atPath: path, withIntermediateDirectories: true)
                _ = KeyKeyUserDataPermissions.ensureOwnerOnlyDirectory(path: path)
            }
        }
    }

    public static func resolveDataDir(overrideDir: String? = nil) -> String {
        let fm = FileManager.default
        if let dir = overrideDir, !dir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return dir
        }
        let env = ProcessInfo.processInfo.environment
        for key in ["KEYKEY_DATA_DIR", "KEYKEYWIN_DATA_DIR"] {
            if let dir = env[key], !dir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return dir
            }
        }

        var probes: [String] = []
        if let resPath = Bundle.main.resourcePath {
            probes.append(resPath)
            // When launched from KeyKey.app/Contents/SharedSupport/KeyKeyPreferences.app
            let parentResources = URL(fileURLWithPath: Bundle.main.bundlePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Resources").path
            probes.append(parentResources)
        }
        let execDir = URL(fileURLWithPath: CommandLine.arguments.first ?? ".").deletingLastPathComponent().path
        probes.append(execDir)
        probes.append(URL(fileURLWithPath: execDir).deletingLastPathComponent().path)
        probes.append(URL(fileURLWithPath: execDir).deletingLastPathComponent().deletingLastPathComponent().path)
        probes.append(NSHomeDirectory() + "/Library/Input Methods/KeyKey.app/Contents/Resources")
        probes.append("/Library/Input Methods/KeyKey.app/Contents/Resources")

        for dir in probes {
            let klm = (dir as NSString).appendingPathComponent("Databases/KeyKeyLexicon.klm")
            let db = (dir as NSString).appendingPathComponent("Databases/KeyKey.db")
            if fm.fileExists(atPath: klm) || fm.fileExists(atPath: db) {
                return dir
            }
        }
        return Bundle.main.resourcePath ?? execDir
    }

    public static func resolveSystemLexiconPath(dataDir: String? = nil) -> String {
        let base = resolveDataDir(overrideDir: dataDir)
        let klm = (base as NSString).appendingPathComponent("Databases/KeyKeyLexicon.klm")
        if FileManager.default.fileExists(atPath: klm) {
            return klm
        }
        return (base as NSString).appendingPathComponent("Databases/KeyKey.db")
    }

    /// Matches `EngineRust/src/engine.rs:443-444` (`user_dir/OVIMMandarinPackage/SmartMandarinUserData.db`).
    public static func resolveUserPhraseDbPath(userDir: String) -> String {
        let pkgDir = (userDir as NSString).appendingPathComponent("OVIMMandarinPackage")
        return (pkgDir as NSString).appendingPathComponent("SmartMandarinUserData.db")
    }

    public static func pathForModule(userDir: String, moduleSuffix: String? = nil) -> String {
        let fileName: String
        if let suffix = moduleSuffix, !suffix.isEmpty {
            fileName = "\(vendorId).\(suffix).plist"
        } else {
            fileName = "\(vendorId).plist"
        }
        return (userDir as NSString).appendingPathComponent(fileName)
    }

    public static func pathForUserCannedMessages(userDir: String) -> String {
        return (userDir as NSString).appendingPathComponent("UserCannedMessages.plist")
    }

    public static func load(path: String) -> KeyKeyPlistDocument {
        let doc = KeyKeyPlistDocument()
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
            return doc
        }
        guard let rawObj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dict = rawObj as? [String: Any] else {
            return doc
        }
        for (k, v) in dict {
            if let s = v as? String {
                doc.setString(k, s)
            } else if CFGetTypeID(v as CFTypeRef) == CFBooleanGetTypeID(), let b = v as? Bool {
                doc.setBool(k, b)
            } else if let n = v as? NSNumber {
                doc.setString(k, n.stringValue)
            } else if let arr = v as? [String] {
                doc.setArray(k, arr)
            } else if let arrAny = v as? [Any] {
                doc.setArray(k, arrAny.compactMap { $0 as? String })
            }
        }
        return doc
    }

    private static let atomicSeqLock = NSLock()
    private static var atomicTmpSeq: UInt64 = 0

    private static func nextAtomicSeq() -> UInt64 {
        atomicSeqLock.lock()
        defer { atomicSeqLock.unlock() }
        atomicTmpSeq &+= 1
        return atomicTmpSeq
    }

    /// Builds a bounded-length sibling staging path in `targetPath`'s parent directory that ALWAYS
    /// ends with `.tmp` (never `.cin` or `.plist`) and stays well below Darwin `NAME_MAX` (255)
    /// regardless of `targetPath`'s filename length.
    public static func buildAtomicSiblingTempPath(for targetPath: String) -> String {
        let ns = targetPath as NSString
        let dir = ns.deletingLastPathComponent
        let seq = nextAtomicSeq()
        let tmpName = ".KeyKey.\(getpid()).\(seq).\(UUID().uuidString).tmp"
        if dir.isEmpty {
            return tmpName
        }
        return (dir as NSString).appendingPathComponent(tmpName)
    }

    /// Single Source of Truth (SSOT) for atomic durable writes across `KeyKeyMac`:
    /// validates non-empty payload when requested, stages into a sibling `O_EXCL` `.tmp` file
    /// (preserving an existing target's POSIX mode without widening access), `fsync`s the file,
    /// atomically replaces via `Darwin.rename`, `fsync`s the parent directory, and cleans up the
    /// `.tmp` file on any failure.
    public static func writeDataAtomic(
        path: String,
        data: Data,
        requireNonEmpty: Bool = true,
        newFileMode: mode_t? = nil
    ) throws {
        guard !path.isEmpty else {
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(EINVAL),
                userInfo: [NSLocalizedDescriptionKey: "Target path is empty."]
            )
        }
        if requireNonEmpty && data.isEmpty {
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(EINVAL),
                userInfo: [NSLocalizedDescriptionKey: "Refusing to atomically persist empty payload."]
            )
        }
        var targetStat = stat()
        if Darwin.lstat(path, &targetStat) == 0 {
            if (targetStat.st_mode & S_IFMT) == S_IFDIR {
                throw NSError(
                    domain: NSPOSIXErrorDomain,
                    code: Int(EISDIR),
                    userInfo: [NSLocalizedDescriptionKey: "Target path is a directory."]
                )
            }
        }

        let url = URL(fileURLWithPath: path)
        let dirURL = url.deletingLastPathComponent()
        if let failure = ensureOwnerOnlyParentDirectory(parentPath: dirURL.path) {
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(failure.errno),
                userInfo: [NSLocalizedDescriptionKey: "Cannot prepare owner-only parent directory (\(failure.step))."]
            )
        }

        let tmpPath = buildAtomicSiblingTempPath(for: path)
        var fd: Int32 = -1
        var renamed = false
        defer {
            if fd >= 0 {
                _ = Darwin.close(fd)
            }
            if !renamed {
                _ = Darwin.unlink(tmpPath)
            }
        }

        // Owner-only creation from the first instant: the staging temp is opened O_CREAT|O_EXCL
        // with mode 0600 (umask can only remove bits, never add group/other access) and then
        // explicitly fchmod'd to 0600 before any payload is written. Final destinations are always
        // 0600 (existing broad modes are tightened, never widened; special bits stripped).
        // `newFileMode` is retained for source compatibility and is intentionally ignored.
        _ = newFileMode
        fd = Darwin.open(tmpPath, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        guard Darwin.fchmod(fd, 0o600) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }

        if !data.isEmpty {
            try data.withUnsafeBytes { rawBuf in
                guard let base = rawBuf.baseAddress else { return }
                var written = 0
                let total = rawBuf.count
                while written < total {
                    let rc = Darwin.write(fd, base.advanced(by: written), total - written)
                    if rc < 0 {
                        if errno == EINTR { continue }
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                    }
                    if rc == 0 {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(EIO))
                    }
                    written += rc
                }
            }
        }

        guard Darwin.fsync(fd) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        let closeRc = Darwin.close(fd)
        fd = -1
        guard closeRc == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }

        guard Darwin.rename(tmpPath, path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        renamed = true

        let dirPath = dirURL.path.isEmpty ? "." : dirURL.path
        var dirFd = Darwin.open(dirPath, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        if dirFd < 0 {
            dirFd = Darwin.open(dirPath, O_RDONLY)
        }
        if dirFd >= 0 {
            _ = Darwin.fsync(dirFd)
            _ = Darwin.close(dirFd)
        }
    }

    /// Ensures the immediate parent directory of an app-managed target path exists and is `0700`.
    /// Missing components are created owner-only from the nearest existing ancestor down; existing
    /// ancestors above the parent (e.g. `~/Library`, `/tmp`) are never modified, and a symlinked or
    /// other-uid parent is left untouched rather than chmodded.
    private static func ensureOwnerOnlyParentDirectory(parentPath: String) -> KeyKeyPermissionStepError? {
        if parentPath.isEmpty || parentPath == "/" { return nil }
        var st = stat()
        if Darwin.lstat(parentPath, &st) == 0 {
            if (st.st_mode & S_IFMT) == S_IFDIR && st.st_uid == Darwin.geteuid() {
                return KeyKeyUserDataPermissions.ensureOwnerOnlyDirectory(path: parentPath)
            }
            return nil
        }
        let e = errno
        if e != ENOENT {
            return KeyKeyPermissionStepError(path: parentPath, errno: e, step: "lstat")
        }
        if let failure = KeyKeyUserDataPermissions.ensureOwnerOnlyDirectoryChain(path: parentPath) {
            return failure
        }
        return KeyKeyUserDataPermissions.ensureOwnerOnlyDirectory(path: parentPath)
    }

    public static func writeTextAtomic(
        path: String,
        utf8Content: String,
        requireNonEmpty: Bool = true
    ) throws {
        try writeDataAtomic(path: path, data: Data(utf8Content.utf8), requireNonEmpty: requireNonEmpty)
    }

    public static func saveAtomic(path: String, doc: KeyKeyPlistDocument) throws {
        var dict: [String: Any] = [:]
        for (k, v) in doc.strings {
            dict[k] = v
        }
        for (k, arr) in doc.arrays {
            dict[k] = arr
        }
        let xmlData = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        try writeDataAtomic(path: path, data: xmlData, requireNonEmpty: true)
    }

    public static func loadUserCannedCategories(userDir: String) -> [KeyKeyCannedCategory] {
        let path = pathForUserCannedMessages(userDir: userDir)
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let rawObj = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let root = rawObj as? [String: Any],
              let entries = root["CannedMessages"] as? [[String: Any]] else {
            return []
        }
        var result: [KeyKeyCannedCategory] = []
        for entry in entries {
            guard let name = entry["Name"] as? String, !name.isEmpty else { continue }
            let btnRaw = (entry["IsSymbolButtonList"] as? String)
                ?? (entry["IsButtonList"] as? String)
                ?? ((entry["IsSymbolButtonList"] as? Bool) == true ? "true" : "false")
            let isBtn = btnRaw.caseInsensitiveCompare("true") == .orderedSame || btnRaw == "1"
            let items = (entry["Messages"] as? [String]) ?? (entry["Buttons"] as? [String]) ?? []
            result.append(KeyKeyCannedCategory(name: name, isButtonList: isBtn, items: items, isBuiltIn: false))
        }
        return result
    }

    public static func saveUserCannedCategoriesAtomic(userDir: String, categories: [KeyKeyCannedCategory]) throws {
        let path = pathForUserCannedMessages(userDir: userDir)

        var list: [[String: Any]] = []
        for cat in categories where !cat.isBuiltIn {
            let trimmed = cat.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            list.append([
                "Name": trimmed,
                "IsSymbolButtonList": cat.isButtonList ? "true" : "false",
                "Messages": cat.items.filter { !$0.isEmpty }
            ])
        }
        let root: [String: Any] = ["CannedMessages": list]
        let xmlData = try PropertyListSerialization.data(fromPropertyList: root, format: .xml, options: 0)
        try writeDataAtomic(path: path, data: xmlData, requireNonEmpty: true)
    }

    public static func pathForCustomAssociatedPhrases(userDir: String) -> String {
        return (userDir as NSString).appendingPathComponent(customAssociatedPhrasesFileName)
    }

    private static func isCustomAssocTrimWhitespace(_ scalar: UnicodeScalar) -> Bool {
        return scalar.properties.isWhitespace || scalar.value == 0x3000
    }

    private static func isCustomAssocControl(_ scalar: UnicodeScalar) -> Bool {
        return scalar.value <= 0x001F || (scalar.value >= 0x007F && scalar.value <= 0x009F)
    }

    private static func isCustomAssocHeadDelimiter(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x0020, 0x0009, 0x3000, 0x003D, 0x003A, 0xFF1A, 0x002C, 0xFF0C, 0x3001:
            return true
        default:
            return false
        }
    }

    private static func isCustomAssocTailSeparator(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x002C, 0xFF0C, 0x3001, 0x0009, 0x0020, 0x3000:
            return true
        default:
            return false
        }
    }

    /// Strict 1:1 parser/normalizer for `<user_dir>/CustomAssociatedPhrases.txt` matching
    /// `EngineRust/src/engine.rs` (`parse_custom_associated_phrases_bytes`) and
    /// `KeyKeyWin/WindowsModern/Preferences/PlistStore.cs` (`TryParseCustomAssociatedPhrasesBytes`).
    /// Operates on Unicode scalars so Plane-2 HKSCS characters (e.g. `𨋢`) and <=16-scalar limits match Rust & C#.
    public static func parseCustomAssociatedPhrasesBytes(
        _ data: Data
    ) -> Result<KeyKeyCustomAssociatedPhrasesParsed, KeyKeyCinError> {
        if data.isEmpty {
            return .failure(KeyKeyCinError("The custom associated-phrase file is empty."))
        }
        if data.count > customAssociatedPhrasesMaxBytes {
            return .failure(KeyKeyCinError("The custom associated-phrase file exceeds the 4 MiB size limit."))
        }

        let decoded: String
        switch KeyKeyCinHelper.decodeTraditionalTextBytes(data) {
        case .success(let s): decoded = s
        case .failure(let err): return .failure(err)
        }
        if decoded.unicodeScalars.contains("\0") {
            return .failure(KeyKeyCinError("Binary NUL character detected in custom associated-phrase file."))
        }

        let normalizedLines = decoded
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)

        var headOrder: [String] = []
        var headMap: [String: [String]] = [:]
        var headSeen: [String: Set<String>] = [:]

        var lineNum = 0
        for rawLine in normalizedLines {
            lineNum += 1
            var scalars = Array(rawLine.unicodeScalars)
            if lineNum == 1 && scalars.first?.value == 0xFEFF {
                scalars.removeFirst()
            }

            var start = 0
            var end = scalars.count
            while start < end && isCustomAssocTrimWhitespace(scalars[start]) { start += 1 }
            while end > start && isCustomAssocTrimWhitespace(scalars[end - 1]) { end -= 1 }
            if start >= end { continue }

            let first = scalars[start]
            if first == "#" || first == ";" ||
                (end - start >= 2 && first == "/" && scalars[start + 1] == "/") {
                continue
            }

            if isCustomAssocControl(first) {
                return .failure(KeyKeyCinError("Line \(lineNum) contains an invalid control character."))
            }

            let afterStart = start + 1
            if afterStart >= end {
                return .failure(KeyKeyCinError("Line \(lineNum) is incomplete (expected a 2+ character phrase or 'head<TAB>tail1,tail2')."))
            }

            let head = String(first)
            if headMap[head] == nil {
                headOrder.append(head)
                headMap[head] = []
                headSeen[head] = Set<String>()
            }

            var tails = headMap[head] ?? []
            var seen = headSeen[head] ?? Set<String>()

            if isCustomAssocHeadDelimiter(scalars[afterStart]) {
                var rPos = afterStart
                while rPos < end && isCustomAssocHeadDelimiter(scalars[rPos]) { rPos += 1 }
                if rPos >= end {
                    return .failure(KeyKeyCinError("Line \(lineNum) has no continuation tails after the delimiter."))
                }
                let parts = scalars[rPos..<end].split(whereSeparator: isCustomAssocTailSeparator)
                if parts.isEmpty {
                    return .failure(KeyKeyCinError("Line \(lineNum) has no valid continuation tails."))
                }
                for part in parts {
                    if part.isEmpty || part.count > 16 || part.contains(where: isCustomAssocControl) {
                        return .failure(KeyKeyCinError("Line \(lineNum) contains an invalid or overly long tail (>16 characters)."))
                    }
                    let tok = String(String.UnicodeScalarView(part))
                    if tails.count < associatedPhraseMaxTailsPerHead && seen.insert(tok).inserted {
                        tails.append(tok)
                    }
                }
            } else {
                let afterSlice = scalars[afterStart..<end]
                if afterSlice.contains(where: { isCustomAssocTrimWhitespace($0) || isCustomAssocTailSeparator($0) }) {
                    return .failure(KeyKeyCinError("Line \(lineNum) contains unexpected whitespace or delimiter inside a phrase."))
                }
                if afterSlice.isEmpty || afterSlice.count > 16 || afterSlice.contains(where: isCustomAssocControl) {
                    return .failure(KeyKeyCinError("Line \(lineNum) contains an invalid or overly long phrase (>17 characters)."))
                }
                let tail = String(String.UnicodeScalarView(afterSlice))
                if tails.count < associatedPhraseMaxTailsPerHead && seen.insert(tail).inserted {
                    tails.append(tail)
                }
            }

            headMap[head] = tails
            headSeen[head] = seen
        }

        var output = ""
        var totalHeads = 0
        var totalTails = 0
        for h in headOrder {
            guard let list = headMap[h], !list.isEmpty else { continue }
            totalHeads += 1
            totalTails += list.count
            output.append(h)
            output.append("\t")
            output.append(list.joined(separator: ","))
            output.append("\n")
        }

        if totalHeads == 0 || totalTails == 0 {
            return .failure(KeyKeyCinError("No valid associated-phrase entries were found in the file."))
        }
        if output.utf8.count > customAssociatedPhrasesMaxBytes {
            return .failure(KeyKeyCinError("The custom associated-phrase file exceeds the 4 MiB normalized UTF-8 size limit."))
        }

        return .success(KeyKeyCustomAssociatedPhrasesParsed(
            normalizedUtf8: output,
            headCount: totalHeads,
            tailCount: totalTails
        ))
    }

    public static func loadCustomAssociatedPhrasesState(userDir: String) -> KeyKeyCustomAssociatedPhrasesDiskState {
        let path = pathForCustomAssociatedPhrases(userDir: userDir)
        let exists = FileManager.default.fileExists(atPath: path)
        guard exists else {
            return KeyKeyCustomAssociatedPhrasesDiskState(
                normalizedUtf8: "",
                headCount: 0,
                tailCount: 0,
                fileExistsOnDisk: false
            )
        }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              case .success(let parsed) = parseCustomAssociatedPhrasesBytes(data) else {
            return KeyKeyCustomAssociatedPhrasesDiskState(
                normalizedUtf8: "",
                headCount: 0,
                tailCount: 0,
                fileExistsOnDisk: true
            )
        }
        return KeyKeyCustomAssociatedPhrasesDiskState(
            normalizedUtf8: parsed.normalizedUtf8,
            headCount: parsed.headCount,
            tailCount: parsed.tailCount,
            fileExistsOnDisk: true
        )
    }

    public static func saveCustomAssociatedPhrasesAtomic(userDir: String, normalizedUtf8: String) throws {
        let path = pathForCustomAssociatedPhrases(userDir: userDir)
        let fm = FileManager.default
        if normalizedUtf8.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard fm.fileExists(atPath: path) else { return }
            do {
                try fm.removeItem(atPath: path)
            } catch let err as NSError {
                if (err.domain == NSCocoaErrorDomain && err.code == NSFileNoSuchFileError) ||
                    (err.domain == NSPOSIXErrorDomain && err.code == Int(ENOENT)) {
                    return
                }
                throw err
            }
            return
        }

        try writeTextAtomic(path: path, utf8Content: normalizedUtf8, requireNonEmpty: true)
    }

    public static func pathForCustomEnglishTranslation(userDir: String) -> String {
        return (userDir as NSString).appendingPathComponent(customEnglishTranslationFileName)
    }

    private static func isCustomEnglishWordScalar(_ scalar: UnicodeScalar) -> Bool {
        return (scalar.value >= 0x41 && scalar.value <= 0x5A) || (scalar.value >= 0x61 && scalar.value <= 0x7A)
    }

    private static func isCustomEnglishKeyDelimiter(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x0009, 0x0020, 0x3000, 0x003D, 0x003A, 0xFF1A:
            return true
        default:
            return false
        }
    }

    private static func isCustomEnglishCandidateSeparator(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x002C, 0xFF0C, 0x3001, 0x003B, 0xFF1B, 0x0009, 0x002F, 0x007C, 0x0020, 0x3000:
            return true
        default:
            return false
        }
    }

    /// Strict 1:1 parser/normalizer for `<user_dir>/CustomEnglishTranslation.txt` matching
    /// `EngineRust/src/engine.rs` (`parse_custom_english_translation_bytes`) and
    /// `KeyKeyWin/WindowsModern/Preferences/PlistStore.cs` (`TryParseCustomEnglishTranslationBytes`).
    public static func parseCustomEnglishTranslationBytes(
        _ data: Data
    ) -> Result<KeyKeyCustomEnglishTranslationParsed, KeyKeyCinError> {
        if data.isEmpty {
            return .failure(KeyKeyCinError("The custom English translation file is empty."))
        }
        if data.count > customEnglishTranslationMaxBytes {
            return .failure(KeyKeyCinError("The custom English translation file exceeds the 4 MiB size limit."))
        }

        let decoded: String
        switch KeyKeyCinHelper.decodeTraditionalTextBytes(data) {
        case .success(let s): decoded = s
        case .failure(let err): return .failure(err)
        }
        if decoded.unicodeScalars.contains("\0") {
            return .failure(KeyKeyCinError("Binary NUL character detected in custom English translation file."))
        }

        let normalizedLines = decoded
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)

        var wordOrder: [String] = []
        var wordMap: [String: [String]] = [:]
        var wordSeen: [String: Set<String>] = [:]

        for (idx, rawLineSub) in normalizedLines.enumerated() {
            let lineNum = idx + 1
            var scalars = Array(rawLineSub.unicodeScalars)
            if idx == 0 && scalars.first?.value == 0xFEFF {
                scalars.removeFirst()
            }
            var start = 0
            var end = scalars.count
            while start < end && isCustomAssocTrimWhitespace(scalars[start]) { start += 1 }
            while end > start && isCustomAssocTrimWhitespace(scalars[end - 1]) { end -= 1 }
            if start >= end { continue }

            let firstVal = scalars[start].value
            if firstVal == 0x0023 || firstVal == 0x003B { continue } // '#' or ';'
            if end - start >= 2 && firstVal == 0x002F && scalars[start + 1].value == 0x002F { continue } // '//'

            var delimIdx = -1
            for i in start..<end {
                if isCustomEnglishKeyDelimiter(scalars[i]) {
                    delimIdx = i
                    break
                }
            }
            let keyLen = delimIdx - start
            guard delimIdx > start && keyLen <= 24 else {
                return .failure(KeyKeyCinError("Line \(lineNum) must start with a 1-24 letter English word followed by TAB, '=', or space."))
            }
            for i in start..<delimIdx {
                if !isCustomEnglishWordScalar(scalars[i]) {
                    return .failure(KeyKeyCinError("Line \(lineNum) English key must contain only ASCII letters A-Z."))
                }
            }
            let key = String(String.UnicodeScalarView(scalars[start..<delimIdx])).lowercased()

            var valStart = delimIdx
            while valStart < end && isCustomEnglishKeyDelimiter(scalars[valStart]) { valStart += 1 }
            guard valStart < end else {
                return .failure(KeyKeyCinError("Line \(lineNum) has no translations after the English word."))
            }

            var cands = wordMap[key] ?? []
            var seen = wordSeen[key] ?? []
            if wordMap[key] == nil {
                wordOrder.append(key)
            }

            var foundAnyCand = false
            var segStart = valStart
            for i in valStart...end {
                let atSep = (i == end) || isCustomEnglishCandidateSeparator(scalars[i])
                if !atSep { continue }
                var tStart = segStart
                var tEnd = i
                while tStart < tEnd && isCustomAssocTrimWhitespace(scalars[tStart]) { tStart += 1 }
                while tEnd > tStart && isCustomAssocTrimWhitespace(scalars[tEnd - 1]) { tEnd -= 1 }
                if tStart < tEnd {
                    let slice = scalars[tStart..<tEnd]
                    let firstScalar = scalars[tStart].value
                    if firstScalar == 0x003D || firstScalar == 0x003A || firstScalar == 0xFF1A { // '=', ':', '：'
                        return .failure(KeyKeyCinError("Line \(lineNum) translation candidate cannot start with '=', ':', or '：'."))
                    }
                    if slice.count > 24 || slice.contains(where: isCustomAssocControl) {
                        return .failure(KeyKeyCinError("Line \(lineNum) contains an invalid or overly long translation (>24 characters)."))
                    }
                    let tok = String(String.UnicodeScalarView(slice))
                    foundAnyCand = true
                    if cands.count < customEnglishTranslationMaxCandidatesPerWord && seen.insert(tok).inserted {
                        cands.append(tok)
                    }
                }
                segStart = i + 1
            }

            guard foundAnyCand else {
                return .failure(KeyKeyCinError("Line \(lineNum) has no valid translation candidates."))
            }
            wordMap[key] = cands
            wordSeen[key] = seen
        }

        var output = ""
        var totalWords = 0
        var totalCands = 0
        for w in wordOrder {
            guard let list = wordMap[w], !list.isEmpty else { continue }
            totalWords += 1
            totalCands += list.count
            output.append(w)
            output.append("\t")
            output.append(list.joined(separator: ","))
            output.append("\n")
        }

        if totalWords == 0 || totalCands == 0 {
            return .failure(KeyKeyCinError("No valid English translation entries were found in the file."))
        }
        if output.utf8.count > customEnglishTranslationMaxBytes {
            return .failure(KeyKeyCinError("The custom English translation file exceeds the 4 MiB normalized UTF-8 size limit."))
        }

        return .success(KeyKeyCustomEnglishTranslationParsed(
            normalizedUtf8: output,
            wordCount: totalWords,
            candidateCount: totalCands
        ))
    }

    public static func loadCustomEnglishTranslationState(userDir: String) -> KeyKeyCustomEnglishTranslationDiskState {
        let path = pathForCustomEnglishTranslation(userDir: userDir)
        let exists = FileManager.default.fileExists(atPath: path)
        guard exists else {
            return KeyKeyCustomEnglishTranslationDiskState(
                normalizedUtf8: "",
                wordCount: 0,
                candidateCount: 0,
                fileExistsOnDisk: false
            )
        }
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
              case .success(let parsed) = parseCustomEnglishTranslationBytes(data) else {
            return KeyKeyCustomEnglishTranslationDiskState(
                normalizedUtf8: "",
                wordCount: 0,
                candidateCount: 0,
                fileExistsOnDisk: true
            )
        }
        return KeyKeyCustomEnglishTranslationDiskState(
            normalizedUtf8: parsed.normalizedUtf8,
            wordCount: parsed.wordCount,
            candidateCount: parsed.candidateCount,
            fileExistsOnDisk: true
        )
    }

    public static func saveCustomEnglishTranslationAtomic(userDir: String, normalizedUtf8: String) throws {
        let path = pathForCustomEnglishTranslation(userDir: userDir)
        let fm = FileManager.default
        if normalizedUtf8.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard fm.fileExists(atPath: path) else { return }
            do {
                try fm.removeItem(atPath: path)
            } catch let err as NSError {
                if (err.domain == NSCocoaErrorDomain && err.code == NSFileNoSuchFileError) ||
                    (err.domain == NSPOSIXErrorDomain && err.code == Int(ENOENT)) {
                    return
                }
                throw err
            }
            return
        }

        try writeTextAtomic(path: path, utf8Content: normalizedUtf8, requireNonEmpty: true)
    }

    /// Keeps only valid around-filters (`AssociatedPhrase`, `BopomofoCorrection`, and at most one
    /// `ReverseLookup-*`), pruning any legacy stray unprefixed IM IDs written by pre-1.1.0 menus.
    public static func sanitizeActivatedAroundFilters(
        _ existing: [String],
        reverseLookupOverride: String? = nil
    ) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        var chosenRev: String? = nil
        if let ov = reverseLookupOverride {
            let trimmedOv = ov.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedOv.isEmpty {
                chosenRev = ""
            } else {
                chosenRev = trimmedOv.hasPrefix("ReverseLookup-") ? trimmedOv : "ReverseLookup-\(trimmedOv)"
            }
        }
        for raw in existing {
            let item = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if item == "AssociatedPhrase" || item == "BopomofoCorrection" {
                if seen.insert(item).inserted {
                    result.append(item)
                }
            } else if item.hasPrefix("ReverseLookup-"), reverseLookupOverride == nil, chosenRev == nil {
                chosenRev = item
            }
        }
        if let rev = chosenRev, !rev.isEmpty, seen.insert(rev).inserted {
            result.append(rev)
        }
        return result
    }

    public static func readReloadGenToken(userDir: String) -> String {
        let path = (userDir as NSString).appendingPathComponent(reloadGenMarkerFileName)
        guard let str = try? String(contentsOfFile: path, encoding: .utf8) else { return "" }
        return str.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func signalConfigReload(userDir: String) {
        let fm = FileManager.default
        if fm.fileExists(atPath: userDir) {
            let markerPath = (userDir as NSString).appendingPathComponent(reloadGenMarkerFileName)
            let padLen = Int(nextAtomicSeq() & 7)
            let token = "\(Date().timeIntervalSince1970):\(ProcessInfo.processInfo.processIdentifier):\(UUID().uuidString)\(String(repeating: " ", count: padLen))"
            try? writeTextAtomic(path: markerPath, utf8Content: token, requireNonEmpty: true)
        }
        DistributedNotificationCenter.default().postNotificationName(
            reloadNotificationName,
            object: userDir,
            userInfo: nil,
            deliverImmediately: true
        )
    }
}

public enum KeyKeyBundleDeployer {
    public typealias DeployedBundleVerifier = (KeyKeyValidatedBundle, String) -> KeyKeyBundleValidationError?

    private static func clearOwnedImmutableFlag(atPath path: String) {
        var st = stat()
        guard Darwin.lstat(path, &st) == 0 else { return }
        if (st.st_flags & UInt32(UF_IMMUTABLE)) != 0 && st.st_uid == Darwin.geteuid() {
            _ = Darwin.lchflags(path, st.st_flags & ~UInt32(UF_IMMUTABLE))
        }
    }

    private static func clearOwnedImmutableFlagsRecursively(at rootURL: URL) {
        clearOwnedImmutableFlag(atPath: rootURL.path)
        var rootStat = stat()
        guard Darwin.lstat(rootURL.path, &rootStat) == 0,
              (rootStat.st_mode & S_IFMT) == S_IFDIR else {
            return
        }
        let fm = FileManager.default
        if let enumerator = fm.enumerator(at: rootURL, includingPropertiesForKeys: nil, options: []) {
            for case let itemURL as URL in enumerator {
                clearOwnedImmutableFlag(atPath: itemURL.path)
            }
        }
    }

    private static func copyToSameVolumeSibling(_ stagedURL: URL, in parentURL: URL) throws -> URL {
        let fm = FileManager.default
        let siblingURL = parentURL.appendingPathComponent(".KeyKey.deploy.\(getpid()).\(UUID().uuidString)")
        do {
            try fm.copyItem(at: stagedURL, to: siblingURL)
            return siblingURL
        } catch {
            try? fm.removeItem(at: siblingURL)
            throw error
        }
    }

    private static func posixDeploymentError(_ code: Int32, operation: String) -> NSError {
        return NSError(
            domain: NSPOSIXErrorDomain,
            code: Int(code),
            userInfo: [NSLocalizedDescriptionKey: "\(operation) failed (errno \(code))."]
        )
    }

    private static func deployedVerificationError(
        validated: KeyKeyValidatedBundle,
        targetPath: String,
        customVerifier: DeployedBundleVerifier?
    ) -> KeyKeyBundleValidationError? {
        if let customVerifier = customVerifier {
            return customVerifier(validated, targetPath)
        }
        return KeyKeyBundleValidator.verifyDeployedBundle(at: targetPath, expected: validated)
    }

    /// Atomically deploys a fully prepared `.app` bundle from a staging path to `targetPath`.
    ///
    /// The staged bundle is validated up front by `KeyKeyBundleValidator` (real directory/no
    /// symlinks, bounded walk, executable/Info.plist identity/version, expected signing class)
    /// and the target path is validated before any parent directory creation or target mutation.
    /// Only then does it use Darwin's single-transaction `renamex_np(..., RENAME_SWAP)` when
    /// `targetPath` already exists. When staging resides on a different volume (`EXDEV`), the
    /// staged bundle is first copied into a same-volume sibling beside `targetPath` so both fresh
    /// installs and in-place upgrades complete atomically on APFS/HFS+ without any disappearance
    /// window where running apps watching via `HIToolbox!InputSourceFSEventCallback` could observe
    /// `InputSourceCacheIndex == -1` and memoize `IsSelectCapable = kCFBooleanFalse`.
    /// Clears user-owned `UF_IMMUTABLE` flags on `targetPath` only after validation succeeds.
    /// When the target filesystem or policy rejects `RENAME_SWAP` (`ENOTSUP` / `EINVAL` /
    /// `EPERM` / `EACCES`), stages a same-volume sibling first (failing without touching
    /// `targetPath` if `parentURL` is unwritable) and falls back to a crash-safe same-directory
    /// backup-swap with rollback. The deployed bundle is verified (executable + Info.plist
    /// identity/version) and restored/cleaned on failure; the staged binary is never executed
    /// and no privileges are escalated.
    public static func deployBundleAtomically(
        stagedPath: String,
        targetPath: String,
        expectedSigningClass: KeyKeyExpectedSigningClass = .adHocOrUnsigned,
        signingClassifier: KeyKeyBundleValidator.SigningClassifier? = nil,
        deployedBundleVerifier: DeployedBundleVerifier? = nil
    ) throws {
        let classifier = signingClassifier ?? { KeyKeyBundleSigningClass.classify(at: $0) }
        let validated: KeyKeyValidatedBundle
        switch KeyKeyBundleValidator.validateStagedBundle(
            at: stagedPath,
            expectedSigningClass: expectedSigningClass,
            signingClassifier: classifier
        ) {
        case .success(let bundle):
            validated = bundle
        case .failure(let error):
            throw error
        }

        switch KeyKeyBundleValidator.validateDeploymentTarget(targetPath: targetPath, stagedPath: stagedPath) {
        case .success:
            break
        case .failure(let error):
            throw error
        }

        let fm = FileManager.default
        let stagedURL = URL(fileURLWithPath: stagedPath)
        let targetURL = URL(fileURLWithPath: targetPath)
        let parentURL = targetURL.deletingLastPathComponent()

        // Parent creation happens only after staged bundle and target path validation pass.
        try fm.createDirectory(at: parentURL, withIntermediateDirectories: true)

        // Re-check the target after parent creation (fail closed if a symlink/file appeared).
        switch KeyKeyBundleValidator.validateDeploymentTarget(targetPath: targetPath, stagedPath: stagedPath) {
        case .success:
            break
        case .failure(let error):
            throw error
        }

        var targetStat = stat()
        if Darwin.lstat(targetPath, &targetStat) == 0 {
            let targetKind = targetStat.st_mode & S_IFMT
            if targetKind == S_IFLNK {
                throw KeyKeyBundleValidationError.targetInvalid(reason: "target is a symbolic link")
            }
            if targetKind != S_IFDIR {
                throw KeyKeyBundleValidationError.targetInvalid(reason: "target exists and is not a directory bundle")
            }
            var stagedStat = stat()
            if Darwin.lstat(stagedPath, &stagedStat) == 0,
               stagedStat.st_dev == targetStat.st_dev,
               stagedStat.st_ino == targetStat.st_ino {
                throw KeyKeyBundleValidationError.targetInvalid(reason: "staged and target resolve to the same bundle")
            }
            clearOwnedImmutableFlagsRecursively(at: targetURL)

            if Darwin.renamex_np(stagedPath, targetPath, UInt32(RENAME_SWAP)) == 0 {
                if let verifyError = deployedVerificationError(
                    validated: validated,
                    targetPath: targetPath,
                    customVerifier: deployedBundleVerifier
                ) {
                    // Swap back so the previous bundle and staged bundle are restored untouched.
                    if Darwin.renamex_np(stagedPath, targetPath, UInt32(RENAME_SWAP)) != 0 {
                        throw posixDeploymentError(errno, operation: "rollback swap after deployment verification failure")
                    }
                    throw verifyError
                }
                try? fm.removeItem(at: stagedURL)
                return
            }
            let swapErr = errno
            guard swapErr == EXDEV || swapErr == ENOTSUP || swapErr == EINVAL
                || swapErr == EPERM || swapErr == EACCES else {
                throw posixDeploymentError(swapErr, operation: "atomic bundle swap")
            }

            // Stage beside the target first: proves write access and disk space on target's volume
            // before touching targetPath, and enables same-volume RENAME_SWAP or rollback rename.
            let siblingURL = try copyToSameVolumeSibling(stagedURL, in: parentURL)
            if Darwin.renamex_np(siblingURL.path, targetPath, UInt32(RENAME_SWAP)) == 0 {
                if let verifyError = deployedVerificationError(
                    validated: validated,
                    targetPath: targetPath,
                    customVerifier: deployedBundleVerifier
                ) {
                    if Darwin.renamex_np(siblingURL.path, targetPath, UInt32(RENAME_SWAP)) != 0 {
                        throw posixDeploymentError(errno, operation: "rollback sibling swap after deployment verification failure")
                    }
                    try? fm.removeItem(at: siblingURL)
                    throw verifyError
                }
                try? fm.removeItem(at: siblingURL)
                try? fm.removeItem(at: stagedURL)
                return
            }
            let siblingSwapErr = errno
            if siblingSwapErr == ENOTSUP || siblingSwapErr == EINVAL
                || siblingSwapErr == EPERM || siblingSwapErr == EACCES {
                let backupURL = parentURL.appendingPathComponent(".KeyKey.backup.\(getpid()).\(UUID().uuidString)")
                guard Darwin.rename(targetPath, backupURL.path) == 0 else {
                    let err = errno
                    try? fm.removeItem(at: siblingURL)
                    throw posixDeploymentError(err, operation: "backup existing bundle")
                }
                guard Darwin.rename(siblingURL.path, targetPath) == 0 else {
                    let renameErr = errno
                    _ = Darwin.rename(backupURL.path, targetPath)
                    try? fm.removeItem(at: siblingURL)
                    throw posixDeploymentError(renameErr, operation: "install sibling bundle")
                }
                if let verifyError = deployedVerificationError(
                    validated: validated,
                    targetPath: targetPath,
                    customVerifier: deployedBundleVerifier
                ) {
                    let movedNew = Darwin.rename(targetPath, siblingURL.path) == 0
                    let restoredOld = Darwin.rename(backupURL.path, targetPath) == 0
                    if !movedNew || !restoredOld {
                        throw posixDeploymentError(errno, operation: "rollback backup swap after deployment verification failure")
                    }
                    try? fm.removeItem(at: siblingURL)
                    throw verifyError
                }
                try? fm.removeItem(at: backupURL)
                try? fm.removeItem(at: stagedURL)
                return
            }
            try? fm.removeItem(at: siblingURL)
            throw posixDeploymentError(siblingSwapErr, operation: "atomic sibling swap")
        }

        // Fresh install (target absent).
        if Darwin.rename(stagedPath, targetPath) == 0 {
            if let verifyError = deployedVerificationError(
                validated: validated,
                targetPath: targetPath,
                customVerifier: deployedBundleVerifier
            ) {
                if Darwin.rename(targetPath, stagedPath) != 0 {
                    try? fm.removeItem(at: targetURL)
                }
                throw verifyError
            }
            return
        }

        let errCode = errno
        if errCode == EXDEV {
            let siblingURL = try copyToSameVolumeSibling(stagedURL, in: parentURL)
            if Darwin.rename(siblingURL.path, targetPath) == 0 {
                if let verifyError = deployedVerificationError(
                    validated: validated,
                    targetPath: targetPath,
                    customVerifier: deployedBundleVerifier
                ) {
                    try? fm.removeItem(at: targetURL)
                    throw verifyError
                }
                try? fm.removeItem(at: stagedURL)
                return
            }
            let renameErr = errno
            try? fm.removeItem(at: siblingURL)
            throw posixDeploymentError(renameErr, operation: "fresh install from EXDEV sibling")
        }

        throw posixDeploymentError(errCode, operation: "fresh bundle install")
    }
}
