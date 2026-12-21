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
        guard let val = strings[key], let parsed = Int(val) else { return defaultValue }
        return parsed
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

public final class KeyKeyCannedCategory: Equatable {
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

public enum KeyKeyPlistStore {
    /// Matches `EngineRust/src/engine.rs` `LOADER_IDENTIFIER` so macOS and Windows plists are 100% compatible.
    public static let vendorId = "com.keykeywin.KeyKey"
    public static let defaultPrimaryInputMethod = "SmartCantonese"
    public static let reloadGenMarkerFileName = ".keykey_reload_gen"
    public static let reloadNotificationName = Notification.Name("com.keithli.inputmethod.KeyKey.ReloadConfig")
    public static let openPreferencesTabNotification = Notification.Name("com.keithli.inputmethod.KeyKey.OpenPreferencesTab")

    public static func resolveUserConfigDir(overrideDir: String? = nil) -> String {
        let fm = FileManager.default
        if let dir = overrideDir, !dir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
            return dir
        }
        let env = ProcessInfo.processInfo.environment
        for key in ["KEYKEY_USER_DIR", "KEYKEYWIN_USER_DIR"] {
            if let dir = env[key], !dir.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
                return dir
            }
        }
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        let keyKeyDir = appSupport.appendingPathComponent("KeyKey", isDirectory: true).path
        try? fm.createDirectory(atPath: keyKeyDir, withIntermediateDirectories: true)
        return keyKeyDir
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
            } else if let b = v as? Bool {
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

    public static func saveAtomic(path: String, doc: KeyKeyPlistDocument) throws {
        let url = URL(fileURLWithPath: path)
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        var dict: [String: Any] = [:]
        for (k, v) in doc.strings {
            dict[k] = v
        }
        for (k, arr) in doc.arrays {
            dict[k] = arr
        }
        let xmlData = try PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        try xmlData.write(to: url, options: .atomic)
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
        let url = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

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
        try xmlData.write(to: url, options: .atomic)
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
            let token = "\(Date().timeIntervalSince1970):\(ProcessInfo.processInfo.processIdentifier):\(UUID().uuidString)"
            try? token.write(toFile: markerPath, atomically: true, encoding: .utf8)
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

    /// Atomically deploys a fully prepared `.app` bundle from a staging path to `targetPath`
    /// using Darwin's single-transaction `renamex_np(..., RENAME_SWAP)` when `targetPath`
    /// already exists. When staging resides on a different volume (`EXDEV`), the staged bundle
    /// is first copied into a same-volume sibling beside `targetPath` so both fresh installs
    /// and in-place upgrades complete atomically on APFS/HFS+ without any disappearance window
    /// where running apps watching via `HIToolbox!InputSourceFSEventCallback` could observe
    /// `InputSourceCacheIndex == -1` and memoize `IsSelectCapable = kCFBooleanFalse`.
    /// Clears user-owned `UF_IMMUTABLE` flags on `targetPath` before swapping. When the target
    /// filesystem or policy rejects `RENAME_SWAP` (`ENOTSUP` / `EINVAL` / `EPERM` / `EACCES`),
    /// stages a same-volume sibling first (failing without touching `targetPath` if `parentURL`
    /// is unwritable) and falls back to a crash-safe same-directory backup-swap with rollback.
    public static func deployBundleAtomically(stagedPath: String, targetPath: String) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: stagedPath) else {
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(ENOENT),
                userInfo: [NSLocalizedDescriptionKey: "Staged bundle does not exist."]
            )
        }

        let stagedURL = URL(fileURLWithPath: stagedPath)
        let targetURL = URL(fileURLWithPath: targetPath)
        let parentURL = targetURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentURL, withIntermediateDirectories: true)

        var targetStat = stat()
        if Darwin.lstat(targetPath, &targetStat) == 0 {
            clearOwnedImmutableFlagsRecursively(at: targetURL)
            if Darwin.renamex_np(stagedPath, targetPath, UInt32(RENAME_SWAP)) == 0 {
                return
            }
            let swapErr = errno
            guard swapErr == EXDEV || swapErr == ENOTSUP || swapErr == EINVAL
                || swapErr == EPERM || swapErr == EACCES else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(swapErr))
            }
            // Stage beside the target first: proves write access and disk space on target's volume
            // before touching targetPath, and enables same-volume RENAME_SWAP or rollback rename.
            let siblingURL = try copyToSameVolumeSibling(stagedURL, in: parentURL)
            defer { try? fm.removeItem(at: siblingURL) }
            if Darwin.renamex_np(siblingURL.path, targetPath, UInt32(RENAME_SWAP)) != 0 {
                let siblingSwapErr = errno
                if siblingSwapErr == ENOTSUP || siblingSwapErr == EINVAL
                    || siblingSwapErr == EPERM || siblingSwapErr == EACCES {
                    let backupURL = parentURL.appendingPathComponent(".KeyKey.backup.\(getpid()).\(UUID().uuidString)")
                    guard Darwin.rename(targetPath, backupURL.path) == 0 else {
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
                    }
                    if Darwin.rename(siblingURL.path, targetPath) != 0 {
                        let renameErr = errno
                        _ = Darwin.rename(backupURL.path, targetPath)
                        throw NSError(domain: NSPOSIXErrorDomain, code: Int(renameErr))
                    }
                    try? fm.removeItem(at: backupURL)
                } else {
                    throw NSError(domain: NSPOSIXErrorDomain, code: Int(siblingSwapErr))
                }
            }
            try? fm.removeItem(at: stagedURL)
            return
        }

        if Darwin.rename(stagedPath, targetPath) == 0 {
            return
        }

        let errCode = errno
        if errCode == EXDEV {
            let siblingURL = try copyToSameVolumeSibling(stagedURL, in: parentURL)
            if Darwin.rename(siblingURL.path, targetPath) == 0 {
                try? fm.removeItem(at: stagedURL)
                return
            }
            let renameErr = errno
            try? fm.removeItem(at: siblingURL)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(renameErr))
        }

        throw NSError(domain: NSPOSIXErrorDomain, code: Int(errCode))
    }
}
