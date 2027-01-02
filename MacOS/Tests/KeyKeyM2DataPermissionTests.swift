import Darwin
import Foundation

// MARK: - Standalone Milestone-2 Data Permissions Test Suite
//
// Covers CL-06..CL-09 (`D-PERM-01..04`, `D-MIG-01..04`, `D-EDGE-01..05`, `D-SQL-01`, `D-ISO-01`).
// Every fixture lives under `KeyKeyTestIsolation.runRoot()` and is removed on both success and
// failure. No test touches the real home directory, Application Support, preferences, or network.

private var gPassed = 0
private var gFailed = 0

private func expect(_ condition: Bool, _ message: String) {
    if condition {
        gPassed += 1
        print("[PASS] \(message)")
    } else {
        gFailed += 1
        print("[FAIL] \(message)")
    }
}

private func note(_ message: String) {
    print("[NOTE] \(message)")
}

private let fm = FileManager.default

// MARK: - Fixture Helpers

private func modeOf(_ path: String) -> mode_t? {
    var st = stat()
    guard Darwin.lstat(path, &st) == 0 else { return nil }
    return st.st_mode & 0o7777
}

private func kindOf(_ path: String) -> mode_t? {
    var st = stat()
    guard Darwin.lstat(path, &st) == 0 else { return nil }
    return st.st_mode & S_IFMT
}

private func flagsOf(_ path: String) -> UInt32? {
    var st = stat()
    guard Darwin.lstat(path, &st) == 0 else { return nil }
    return st.st_flags
}

private func exists(_ path: String) -> Bool {
    var st = stat()
    return Darwin.lstat(path, &st) == 0
}

private func mkdirMode(_ path: String, _ mode: mode_t) {
    try? fm.createDirectory(atPath: path, withIntermediateDirectories: true)
    _ = Darwin.chmod(path, mode)
}

private func writeFixtureData(_ path: String, data: Data, mode: mode_t) {
    let parent = (path as NSString).deletingLastPathComponent
    if !parent.isEmpty {
        try? fm.createDirectory(atPath: parent, withIntermediateDirectories: true)
    }
    try? data.write(to: URL(fileURLWithPath: path))
    _ = Darwin.chmod(path, mode)
}

private func writeFixtureString(_ path: String, _ text: String, mode: mode_t) {
    writeFixtureData(path, data: Data(text.utf8), mode: mode)
}

private func readFixtureData(_ path: String) -> Data? {
    return try? Data(contentsOf: URL(fileURLWithPath: path))
}

private func makeTestDir(_ prefix: String) -> String {
    let dir = KeyKeyTestIsolation.makeDirectory(prefix: prefix)
    let runRoot = URL(fileURLWithPath: KeyKeyTestIsolation.runRoot()).standardizedFileURL.path
    let std = URL(fileURLWithPath: dir).standardizedFileURL.path
    expect(std.hasPrefix(runRoot + "/"), "D-ISO-01: \(prefix) fixture is inside KEYKEY_TEST_ROOT")
    return dir
}

private struct EntrySnapshot {
    let kind: mode_t
    let mode: mode_t
    let data: Data?
    let mtimeSec: Int
    let mtimeNsec: Int
    let ctimeSec: Int
    let ctimeNsec: Int
}

private func relativeKey(_ path: String, root: String) -> String {
    let trimmedRoot = root.hasSuffix("/") ? String(root.dropLast()) : root
    if path == trimmedRoot || path == root { return "." }
    let prefix = trimmedRoot + "/"
    if path.hasPrefix(prefix) { return String(path.dropFirst(prefix.count)) }
    return path
}

/// Iterative lstat-based snapshot (never follows symlinks, never reads outside `root`).
private func snapshotTree(_ root: String) -> [String: EntrySnapshot] {
    var result: [String: EntrySnapshot] = [:]
    func record(_ path: String) {
        var st = stat()
        guard Darwin.lstat(path, &st) == 0 else { return }
        let kind = st.st_mode & S_IFMT
        let data: Data? = (kind == S_IFREG) ? readFixtureData(path) : nil
        result[relativeKey(path, root: root)] = EntrySnapshot(
            kind: kind,
            mode: st.st_mode & 0o7777,
            data: data,
            mtimeSec: Int(st.st_mtimespec.tv_sec),
            mtimeNsec: Int(st.st_mtimespec.tv_nsec),
            ctimeSec: Int(st.st_ctimespec.tv_sec),
            ctimeNsec: Int(st.st_ctimespec.tv_nsec)
        )
    }
    record(root)
    var stack = [root]
    while let dir = stack.popLast() {
        guard let names = try? fm.contentsOfDirectory(atPath: dir) else { continue }
        for name in names.sorted() {
            let child = (dir as NSString).appendingPathComponent(name)
            record(child)
            if kindOf(child) == S_IFDIR {
                stack.append(child)
            }
        }
    }
    return result
}

private func ownerOnlyOffenders(_ root: String) -> [String] {
    var offenders: [String] = []
    if modeOf(root) != 0o700 {
        let m = modeOf(root).map { String($0, radix: 8) } ?? "?"
        offenders.append("root:\(m)")
    }
    let snap = snapshotTree(root)
    for (key, entry) in snap.sorted(by: { $0.key < $1.key }) where key != "." {
        if entry.kind == S_IFDIR && entry.mode != 0o700 {
            offenders.append("\(key):dir:\(String(entry.mode, radix: 8))")
        } else if entry.kind == S_IFREG && entry.mode != 0o600 {
            offenders.append("\(key):file:\(String(entry.mode, radix: 8))")
        }
    }
    return offenders
}

private func sidecarPaths(forDBPath dbPath: String) -> [String] {
    return [dbPath, dbPath + "-wal", dbPath + "-shm", dbPath + "-journal", dbPath + ".epoch"]
}

private func testHasExtendedACL(_ path: String) -> Bool {
    guard let acl = acl_get_file(path, ACL_TYPE_EXTENDED) else { return false }
    defer { acl_free(UnsafeMutableRawPointer(acl)) }
    var entry: acl_entry_t? = nil
    if acl_get_entry(acl, ACL_FIRST_ENTRY.rawValue, &entry) != 0 { return false }
    var count = 1
    while acl_get_entry(acl, ACL_NEXT_ENTRY.rawValue, &entry) == 0 {
        count += 1
        if count > 1024 { break }
    }
    return count > 0
}

private func setImmutable(_ path: String) -> Bool {
    return Darwin.lchflags(path, UInt32(UF_IMMUTABLE)) == 0
}

private func clearImmutable(_ path: String) {
    _ = Darwin.lchflags(path, 0)
}

private final class ReportBox: @unchecked Sendable {
    private let lock = NSLock()
    private var reports: [KeyKeyUserDataMigrationReport] = []

    func append(_ report: KeyKeyUserDataMigrationReport) {
        lock.lock()
        reports.append(report)
        lock.unlock()
    }

    func snapshot() -> [KeyKeyUserDataMigrationReport] {
        lock.lock()
        defer { lock.unlock() }
        return reports
    }
}

private final class ScanObservationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stopFlag = false
    private var observedModes: [mode_t] = []
    private var observedCount = 0

    func stop() {
        lock.lock()
        stopFlag = true
        lock.unlock()
    }

    var shouldStop: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopFlag
    }

    func record(mode: mode_t) {
        lock.lock()
        observedModes.append(mode)
        observedCount += 1
        lock.unlock()
    }

    func snapshot() -> (count: Int, nonOwnerOnly: [mode_t]) {
        lock.lock()
        defer { lock.unlock() }
        return (observedCount, observedModes.filter { $0 != 0o600 })
    }
}

// MARK: - D-PERM-01: Fresh app-managed data is owner-only from creation

private func runPerm01(_ dataDir: String) {
    let base = makeTestDir("D-PERM-01")
    defer { KeyKeyTestIsolation.remove(base) }

    // 1. resolveUserConfigDir(overrideDir:) creates the app-owned override root 0700.
    let root = (base as NSString).appendingPathComponent("FreshKeyKeyRoot")
    let resolved = KeyKeyPlistStore.resolveUserConfigDir(overrideDir: root)
    expect(resolved == root, "D-PERM-01: resolveUserConfigDir(overrideDir:) preserves override path")
    expect(modeOf(root) == 0o700, "D-PERM-01: fresh override root created 0700 (mode=\(modeOf(root) ?? 0))")

    // 2. resolveUserConfigDir() with KEYKEY_USER_DIR env override stays inside the test root and 0700.
    let envResolved = KeyKeyPlistStore.resolveUserConfigDir()
    let runRoot = URL(fileURLWithPath: KeyKeyTestIsolation.runRoot()).standardizedFileURL.path
    let envStd = URL(fileURLWithPath: envResolved).standardizedFileURL.path
    expect(envStd.hasPrefix(runRoot + "/"), "D-PERM-01: env-overridden resolveUserConfigDir stays under KEYKEY_TEST_ROOT")
    expect(modeOf(envResolved) == 0o700, "D-PERM-01: env-overridden user root is 0700")

    // 3. Module plist, canned messages, custom phrase/English files, reload marker.
    let generalDoc = KeyKeyPlistDocument()
    generalDoc.setString("PrimaryInputMethod", "SmartCantonese")
    generalDoc.setString("UiLanguage", "zh-HK")
    try? KeyKeyPlistStore.saveAtomic(path: KeyKeyPlistStore.pathForModule(userDir: root), doc: generalDoc)
    try? KeyKeyPlistStore.saveUserCannedCategoriesAtomic(
        userDir: root,
        categories: [KeyKeyCannedCategory(name: "權限測試", isButtonList: false, items: ["一", "二"])]
    )
    try? KeyKeyPlistStore.saveCustomAssociatedPhrasesAtomic(userDir: root, normalizedUtf8: "香\t港\n")
    try? KeyKeyPlistStore.saveCustomEnglishTranslationAtomic(userDir: root, normalizedUtf8: "lift\t𨋢,電梯,升降機\n")
    KeyKeyPlistStore.signalConfigReload(userDir: root)

    // 4. Custom .cin install creates <root>/DataTables/Generic 0700 and 0600 files.
    let sourceCin = (base as NSString).appendingPathComponent("CustomPerm.cin")
    writeFixtureString(
        sourceCin,
        "%gen_inp\n%ename CustomPerm\n%cname 權限測試\n%selkey 123456789\n%keyname begin\na 日\n%keyname end\n%chardef begin\na 日\n%chardef end\n",
        mode: 0o644
    )
    let installResult = KeyKeyCinHelper.installCinHeadless(userDir: root, sourcePath: sourceCin)
    switch installResult {
    case .success(let info):
        expect(!info.filePath.isEmpty && exists(info.filePath) && modeOf(info.filePath) == 0o600,
               "D-PERM-01: custom .cin install succeeds")
    case .failure(let err):
        expect(false, "D-PERM-01: custom .cin install failed (\(err.message))")
    }

    // 5. PreferencesStore.loadAll/saveAll writes stay 0700/0600.
    MainActor.assumeIsolated {
        let store = PreferencesStore(userDir: root, dataDir: dataDir)
        store.uiLang = "en"
        store.simplifiedOutput = true
        store.markDirty()
        expect(store.saveAll(), "D-PERM-01: PreferencesStore.saveAll succeeds on fresh root")
        expect(store.userDataPermissionWarning == nil, "D-PERM-01: clean fresh root has no permission warning")
    }

    // 6. Every directory under the fresh root is 0700, every regular file 0600.
    let offenders = ownerOnlyOffenders(root)
    expect(offenders.isEmpty, "D-PERM-01: fresh tree is owner-only (offenders=\(offenders.prefix(5)))")

    let markerPath = (root as NSString).appendingPathComponent(KeyKeyPlistStore.reloadGenMarkerFileName)
    expect(exists(markerPath) && modeOf(markerPath) == 0o600, "D-PERM-01: reload marker is 0600")
    let genericDir = (root as NSString).appendingPathComponent("DataTables/Generic")
    let customCinPath = (genericDir as NSString).appendingPathComponent("CustomPerm.cin")
    expect(modeOf(genericDir) == 0o700 && modeOf(customCinPath) == 0o600,
           "D-PERM-01: custom .cin directory is 0700 and installed table is 0600")
    expect((readFixtureData(customCinPath)?.isEmpty ?? true) == false, "D-PERM-01: installed custom .cin content present")
}

// MARK: - D-PERM-02: Atomic writes are owner-only from creation/replacement, no broad temp

private func runPerm02() {
    let base = makeTestDir("D-PERM-02")
    defer { KeyKeyTestIsolation.remove(base) }

    let filePath = (base as NSString).appendingPathComponent("mode_contract.txt")
    try? KeyKeyPlistStore.writeTextAtomic(path: filePath, utf8Content: "fresh", requireNonEmpty: true)
    expect(modeOf(filePath) == 0o600, "D-PERM-02: new writeTextAtomic file is 0600 (mode=\(modeOf(filePath) ?? 0))")
    expect(readFixtureData(filePath) == Data("fresh".utf8), "D-PERM-02: new file content preserved")

    _ = Darwin.chmod(filePath, 0o600)
    try? KeyKeyPlistStore.writeTextAtomic(path: filePath, utf8Content: "replaced", requireNonEmpty: true)
    expect(modeOf(filePath) == 0o600 && readFixtureData(filePath) == Data("replaced".utf8),
           "D-PERM-02: existing 0600 stays 0600 on replacement")

    var broadOK = true
    for broad in [mode_t(0o644), mode_t(0o666), mode_t(0o755)] {
        writeFixtureString(filePath, "broad-\(String(broad, radix: 8))", mode: broad)
        let fixtureMode = modeOf(filePath) ?? 0
        try? KeyKeyPlistStore.writeTextAtomic(path: filePath, utf8Content: "tightened", requireNonEmpty: true)
        let ok = fixtureMode == broad && modeOf(filePath) == 0o600 && readFixtureData(filePath) == Data("tightened".utf8)
        if !ok {
            note("D-PERM-02: broad mode \(String(broad, radix: 8)) fixture=\(String(fixtureMode, radix: 8)) result=\(String(modeOf(filePath) ?? 0, radix: 8))")
        }
        broadOK = broadOK && ok
    }
    expect(broadOK, "D-PERM-02: existing 0644/0666/0755 files are tightened to 0600 without widening")

    var specialOK = true
    var specialsTested = 0
    for special in [mode_t(0o4755), mode_t(0o2755), mode_t(0o1755)] {
        _ = Darwin.chmod(filePath, special)
        let fixtureMode = modeOf(filePath) ?? 0
        if (fixtureMode & 0o7000) != 0 {
            specialsTested += 1
        }
        try? KeyKeyPlistStore.writeTextAtomic(path: filePath, utf8Content: "special", requireNonEmpty: true)
        let after = modeOf(filePath) ?? 0
        specialOK = specialOK && (after & 0o7777) == 0o600 && (after & 0o7000) == 0
    }
    expect(specialsTested > 0, "D-PERM-02: special-bit fixtures applied on this filesystem (tested=\(specialsTested))")
    expect(specialOK, "D-PERM-02: setuid/setgid/sticky special bits are stripped by atomic replacement")

    // Missing nested parent directories are created 0700.
    let nested = (base as NSString).appendingPathComponent("nested1/nested2/deep.txt")
    try? KeyKeyPlistStore.writeTextAtomic(path: nested, utf8Content: "nested", requireNonEmpty: true)
    let nestedDir2 = (base as NSString).appendingPathComponent("nested1/nested2")
    let nestedDir1 = (base as NSString).appendingPathComponent("nested1")
    expect(modeOf(nested) == 0o600 && modeOf(nestedDir1) == 0o700 && modeOf(nestedDir2) == 0o700,
           "D-PERM-02: missing parent chain created 0700 with final file 0600")

    // No leftover .tmp files anywhere under the fixture root.
    let tmpLeftovers = snapshotTree(base).keys.filter { $0.hasSuffix(".tmp") }
    expect(tmpLeftovers.isEmpty, "D-PERM-02: no .tmp leftovers after atomic writes (leftovers=\(tmpLeftovers.prefix(5)))")

    // FFI kk_plist_write path must preserve owner-only 0600 (Rust atomic writer uses umask).
    let ffiPlistPath = (base as NSString).appendingPathComponent("ffi_plist_0600.plist")
    let previousUmask = umask(0o022)
    defer { umask(previousUmask) }
    if let handle = KeyKeyPlistHandle(path: ffiPlistPath, readIfExists: false) {
        handle.setString("Key", "Value")
        let wrote = handle.write()
        handle.close()
        expect(wrote && modeOf(ffiPlistPath) == 0o600,
               "D-PERM-02: FFI kk_plist_write preserves owner-only 0600 (mode=\(modeOf(ffiPlistPath) ?? 0))")
    } else {
        expect(false, "D-PERM-02: FFI plist handle opens for permission test")
    }

    // Observe sibling temp modes while repeated larger writes run concurrently: no broad temp window.
    let observeDir = (base as NSString).appendingPathComponent("transient")
    mkdirMode(observeDir, 0o700)
    let target = (observeDir as NSString).appendingPathComponent("blob.bin")
    let box = ScanObservationBox()
    let done = DispatchGroup()
    done.enter()
    DispatchQueue.global().async {
        while !box.shouldStop {
            if let names = try? fm.contentsOfDirectory(atPath: observeDir) {
                for name in names where name.hasSuffix(".tmp") {
                    let p = (observeDir as NSString).appendingPathComponent(name)
                    if let m = modeOf(p) {
                        box.record(mode: m)
                    }
                }
            }
            usleep(50)
        }
        done.leave()
    }
    for idx in 0..<30 {
        let payload = Data(repeating: UInt8(idx % 251), count: 96 * 1024)
        try? KeyKeyPlistStore.writeDataAtomic(path: target, data: payload, requireNonEmpty: true)
    }
    box.stop()
    done.wait()
    let observation = box.snapshot()
    expect(observation.nonOwnerOnly.isEmpty,
           "D-PERM-02: any observed staging temp was 0600 (observed=\(observation.count), broad=\(observation.nonOwnerOnly.count))")
    expect(modeOf(target) == 0o600 && modeOf(observeDir) == 0o700,
           "D-PERM-02: final large atomic file 0600 and parent stays 0700")
    let finalTmps = snapshotTree(observeDir).keys.filter { $0.hasSuffix(".tmp") }
    expect(finalTmps.isEmpty, "D-PERM-02: no temp leftovers after repeated writes")
}

// MARK: - D-PERM-03: Atomic write failure leaves no permissive temp; parent behavior

private func runPerm03() {
    let base = makeTestDir("D-PERM-03")
    defer { KeyKeyTestIsolation.remove(base) }

    // 1. Immutable read-only parent prevents tightening/writes without deleting/clearing flags.
    let lockedDir = (base as NSString).appendingPathComponent("lockedParent")
    mkdirMode(lockedDir, 0o700)
    _ = Darwin.chmod(lockedDir, 0o500)
    let lockedImmutable = setImmutable(lockedDir)
    defer {
        if lockedImmutable { clearImmutable(lockedDir) }
        _ = Darwin.chmod(lockedDir, 0o700)
    }
    if lockedImmutable {
        let target = (lockedDir as NSString).appendingPathComponent("cannot_write.txt")
        var threw = false
        do {
            try KeyKeyPlistStore.writeTextAtomic(path: target, utf8Content: "blocked", requireNonEmpty: true)
        } catch {
            threw = true
        }
        expect(threw, "D-PERM-03: immutable parent makes atomic write fail non-destructively")
        let names = (try? fm.contentsOfDirectory(atPath: lockedDir)) ?? []
        expect(names.isEmpty, "D-PERM-03: failed write leaves no file/temp behind (names=\(names))")
        expect(modeOf(lockedDir) == 0o500, "D-PERM-03: failed write leaves parent mode unchanged")
        expect((flagsOf(lockedDir) ?? 0) & UInt32(UF_IMMUTABLE) != 0, "D-PERM-03: failed write never clears UF_IMMUTABLE")
    } else {
        note("D-PERM-03: lchflags(UF_IMMUTABLE) unavailable; relying on target/guard failure cases")
    }

    // 2. Target is a directory -> EISDIR, no temp leftover, parent stays 0700.
    let cleanDir = (base as NSString).appendingPathComponent("cleanParent")
    mkdirMode(cleanDir, 0o700)
    let dirTarget = (cleanDir as NSString).appendingPathComponent("targetdir")
    mkdirMode(dirTarget, 0o700)
    var threwDir = false
    do {
        try KeyKeyPlistStore.writeTextAtomic(path: dirTarget, utf8Content: "nope", requireNonEmpty: true)
    } catch {
        threwDir = true
    }
    let dirNames = (try? fm.contentsOfDirectory(atPath: cleanDir)) ?? []
    expect(threwDir, "D-PERM-03: directory target rejects atomic write")
    expect(modeOf(cleanDir) == 0o700 && !dirNames.contains(where: { $0.hasSuffix(".tmp") }),
           "D-PERM-03: directory-target failure leaves parent 0700 and zero temps")

    // 3. Empty payload guard rejects before creating any temp/file.
    let emptyTarget = (cleanDir as NSString).appendingPathComponent("empty.txt")
    var threwEmpty = false
    do {
        try KeyKeyPlistStore.writeDataAtomic(path: emptyTarget, data: Data(), requireNonEmpty: true)
    } catch {
        threwEmpty = true
    }
    expect(threwEmpty && !exists(emptyTarget), "D-PERM-03: empty payload guard rejects without creating a file")
    expect(modeOf(cleanDir) == 0o700, "D-PERM-03: parent stays 0700 after empty-payload failure")

    // 4. Owned 0500 parent is tightened back to 0700 so writes succeed owner-only.
    let roOwned = (base as NSString).appendingPathComponent("ownedReadOnly")
    mkdirMode(roOwned, 0o700)
    _ = Darwin.chmod(roOwned, 0o500)
    let ownedTarget = (roOwned as NSString).appendingPathComponent("recovered.txt")
    try? KeyKeyPlistStore.writeTextAtomic(path: ownedTarget, utf8Content: "recovered", requireNonEmpty: true)
    expect(modeOf(roOwned) == 0o700 && modeOf(ownedTarget) == 0o600
           && readFixtureData(ownedTarget) == Data("recovered".utf8),
           "D-PERM-03: owned read-only parent tightened to 0700 and write succeeds 0600")
}

// MARK: - D-PERM-04 / D-SQL-01: SQLite DB + sidecars owner-only, content usable

private func runSQLiteTests(_ dataDir: String) {
    let base = makeTestDir("D-SQL-01")
    defer { KeyKeyTestIsolation.remove(base) }

    // 1. Runtime init prepares parent 0700 without pre-creating DB/sidecars; bridge writes tighten all.
    let runtimeRoot = (base as NSString).appendingPathComponent("runtimeRoot")
    mkdirMode(runtimeRoot, 0o700)
    let dbPath = KeyKeyPlistStore.resolveUserPhraseDbPath(userDir: runtimeRoot)
    let dbParent = (dbPath as NSString).deletingLastPathComponent
    expect(!exists(dbParent), "D-SQL-01: DB parent absent before runtime init")

    let runtime = KeyKeyRuntime(dataDir: dataDir, userDir: runtimeRoot, localeOverride: "zh_HK")
    expect(runtime.isInitialized, "D-PERM-04: KeyKeyRuntime initialized against temp user root")
    expect(modeOf(dbParent) == 0o700, "D-SQL-01: runtime init creates DB parent dir 0700")
    expect(!exists(dbPath), "D-PERM-04: idle runtime init does not pre-create SmartMandarinUserData.db")
    let preCreatedSidecars = sidecarPaths(forDBPath: dbPath).filter { exists($0) }
    expect(preCreatedSidecars.isEmpty, "D-SQL-01: runtime init does not pre-create sidecars (found=\(preCreatedSidecars.count))")

    let added = KeyKeyPhraseBridge.addOrUpdate(dbPath: dbPath, phrase: "香", reading: "newyale:hoeng")
    expect(added, "D-PERM-04: PhraseBridge addOrUpdate creates user phrasedb via real engine")
    expect(modeOf(dbPath) == 0o600, "D-SQL-01: DB file tightened to 0600 after bridge mutation (mode=\(modeOf(dbPath) ?? 0))")
    let existingSidecars = sidecarPaths(forDBPath: dbPath).filter { $0 != dbPath && exists($0) }
    expect(existingSidecars.contains(where: { $0.hasSuffix(".epoch") }),
           "D-SQL-01: engine created epoch sidecar path checked (existing=\(existingSidecars.map { ($0 as NSString).lastPathComponent }))")
    expect(existingSidecars.allSatisfy { modeOf($0) == 0o600 },
           "D-PERM-04: every existing sidecar is 0600 (existing=\(existingSidecars.count))")

    let rows = KeyKeyPhraseBridge.getAll(dbPath: dbPath)
    expect(KeyKeyPhraseBridge.getCount(dbPath: dbPath) >= 1,
           "D-PERM-04: phrase DB readable after owner-only tightening")
    expect(rows.contains(where: { $0.phrase == "香" }), "D-PERM-04: added phrase content readable")

    // Runtime reload hook tightens permissive DB/sidecar modes.
    _ = Darwin.chmod(dbPath, 0o644)
    for side in existingSidecars { _ = Darwin.chmod(side, 0o644) }
    _ = runtime.checkAndReloadConfigIfNeeded(force: false, signaled: false)
    expect(modeOf(dbPath) == 0o600 && existingSidecars.allSatisfy { modeOf($0) == 0o600 },
           "D-SQL-01: runtime reload/reconfig hook tightens DB and existing sidecars to 0600")

    // Mutating delete hook keeps sidecars owner-only and content usable.
    let targetReading = rows.first(where: { $0.phrase == "香" })?.reading ?? ""
    let deleted = KeyKeyPhraseBridge.deletePhrase(dbPath: dbPath, phrase: "香", reading: targetReading)
    expect(deleted, "D-PERM-04: PhraseBridge deletePhrase works after tightening")
    let afterDeleteSides = sidecarPaths(forDBPath: dbPath).filter { $0 != dbPath && exists($0) }
    expect(modeOf(dbPath) == 0o600 && afterDeleteSides.allSatisfy { modeOf($0) == 0o600 },
           "D-PERM-04: deletePhrase hook keeps DB and sidecars 0600")

    // 2. Direct tightenSQLiteArtifacts on legacy permissive artifacts (db/-wal/-shm/-journal/.epoch).
    let legacyParent = (base as NSString).appendingPathComponent("legacySql/OVIMMandarinPackage")
    mkdirMode(legacyParent, 0o755)
    let legacyDB = (legacyParent as NSString).appendingPathComponent("SmartMandarinUserData.db")
    var legacyContents: [String: Data] = [:]
    for artifact in sidecarPaths(forDBPath: legacyDB) {
        let data = Data("artifact:\(artifact):v1".utf8)
        writeFixtureData(artifact, data: data, mode: 0o644)
        legacyContents[artifact] = data
    }
    let sqlReport = KeyKeyUserDataPermissions.tightenSQLiteArtifacts(dbPath: legacyDB)
    expect(sqlReport.isClean && sqlReport.failures.isEmpty, "D-SQL-01: legacy SQLite tightening reports clean")
    expect(modeOf(legacyParent) == 0o700, "D-SQL-01: legacy DB parent dir tightened to 0700")
    var legacyAll0600 = true
    for (path, data) in legacyContents {
        legacyAll0600 = legacyAll0600 && modeOf(path) == 0o600 && readFixtureData(path) == data
    }
    expect(legacyAll0600, "D-SQL-01: db + -wal/-shm/-journal/.epoch all tightened to 0600 with bytes preserved")

    // 3. tightenSQLiteArtifacts on a missing DB creates only the parent dir, never sidecars.
    let missingParentRoot = (base as NSString).appendingPathComponent("missingRoot/OVIMMandarinPackage")
    let missingDB = (missingParentRoot as NSString).appendingPathComponent("SmartMandarinUserData.db")
    let missingReport = KeyKeyUserDataPermissions.tightenSQLiteArtifacts(dbPath: missingDB)
    expect(missingReport.isClean && missingReport.tightenedPaths == [missingParentRoot] && modeOf(missingParentRoot) == 0o700,
           "D-SQL-01: missing DB parent created 0700 only")
    expect(sidecarPaths(forDBPath: missingDB).allSatisfy { !exists($0) },
           "D-SQL-01: tightenSQLiteArtifacts never pre-creates DB or empty sidecars")

    // 4. Symlinked DB parent is rejected without processing external same-owner children.
    let symlinkRoot = (base as NSString).appendingPathComponent("symlinkSql")
    let outsideParent = (symlinkRoot as NSString).appendingPathComponent("outside")
    mkdirMode(outsideParent, 0o755)
    let outsideDB = (outsideParent as NSString).appendingPathComponent("SmartMandarinUserData.db")
    var outsideArtifacts: [String: Data] = [:]
    for artifact in sidecarPaths(forDBPath: outsideDB) {
        let data = Data("outside:\(artifact)".utf8)
        writeFixtureData(artifact, data: data, mode: 0o644)
        outsideArtifacts[artifact] = data
    }
    let linkedParent = (symlinkRoot as NSString).appendingPathComponent("OVIMMandarinPackage")
    let linkCreated = (try? fm.createSymbolicLink(atPath: linkedParent, withDestinationPath: outsideParent)) != nil
    let linkedDB = (linkedParent as NSString).appendingPathComponent("SmartMandarinUserData.db")
    let linkedReport = KeyKeyUserDataPermissions.tightenSQLiteArtifacts(dbPath: linkedDB)
    expect(linkCreated && !linkedReport.isClean
           && linkedReport.failures.contains(where: { $0.path == linkedParent && $0.step == "symlink" })
           && linkedReport.tightenedPaths.isEmpty,
           "D-SQL-01: symlinked DB parent rejected and reported without processing children")
    var outsidePreserved = true
    for (path, data) in outsideArtifacts {
        outsidePreserved = outsidePreserved && modeOf(path) == 0o644 && readFixtureData(path) == data
    }
    expect(outsidePreserved,
           "D-SQL-01: symlinked DB parent leaves external same-owner artifacts untouched at 0644")
}

// MARK: - D-MIG-01: Permissive fixture tree migrates non-destructively and stays usable

private func runMig01(_ dataDir: String) {
    let base = makeTestDir("D-MIG-01")
    defer { KeyKeyTestIsolation.remove(base) }

    let libraryLikeParent = (base as NSString).appendingPathComponent("LibraryLike")
    mkdirMode(libraryLikeParent, 0o755)
    let outsideSibling = (libraryLikeParent as NSString).appendingPathComponent("unrelated.txt")
    writeFixtureString(outsideSibling, "outside-root-data", mode: 0o644)
    let outsideParentModeBefore = modeOf(libraryLikeParent)

    let root = (libraryLikeParent as NSString).appendingPathComponent("KeyKey")
    mkdirMode(root, 0o755)

    // Legacy permissive fixture content.
    let generalDoc = KeyKeyPlistDocument()
    generalDoc.setString("PrimaryInputMethod", "SmartCantonese")
    generalDoc.setString("UiLanguage", "zh-HK")
    let generalPath = KeyKeyPlistStore.pathForModule(userDir: root)
    writeFixtureData(generalPath, data: try! PropertyListSerialization.data(
        fromPropertyList: ["PrimaryInputMethod": "SmartCantonese", "UiLanguage": "zh-HK"],
        format: .xml,
        options: 0
    ), mode: 0o644)
    let cantoPath = KeyKeyPlistStore.pathForModule(userDir: root, moduleSuffix: "SmartCantonese")
    writeFixtureData(cantoPath, data: try! PropertyListSerialization.data(
        fromPropertyList: ["RomanizationScheme": "NewYale"],
        format: .xml,
        options: 0
    ), mode: 0o644)
    let cannedPath = KeyKeyPlistStore.pathForUserCannedMessages(userDir: root)
    writeFixtureData(cannedPath, data: try! PropertyListSerialization.data(
        fromPropertyList: ["CannedMessages": [[
            "Name": "測試罐頭",
            "IsSymbolButtonList": "false",
            "Messages": ["一", "二"]
        ]]],
        format: .xml,
        options: 0
    ), mode: 0o644)
    let assocPath = KeyKeyPlistStore.pathForCustomAssociatedPhrases(userDir: root)
    writeFixtureString(assocPath, "香\t港\n", mode: 0o644)
    let englishPath = KeyKeyPlistStore.pathForCustomEnglishTranslation(userDir: root)
    writeFixtureString(englishPath, "lift\t𨋢,電梯,升降機\n", mode: 0o644)
    let markerPath = (root as NSString).appendingPathComponent(KeyKeyPlistStore.reloadGenMarkerFileName)
    writeFixtureString(markerPath, "1700000000:42:reload-token", mode: 0o644)

    let dataTablesDir = (root as NSString).appendingPathComponent("DataTables")
    let genericDir = (dataTablesDir as NSString).appendingPathComponent("Generic")
    mkdirMode(dataTablesDir, 0o755)
    mkdirMode(genericDir, 0o755)
    let legacyCinPath = (genericDir as NSString).appendingPathComponent("CustomLegacy.cin")
    writeFixtureString(
        legacyCinPath,
        "%gen_inp\n%ename CustomLegacy\n%cname 舊表\n%selkey 123456789\n%keyname begin\na 日\n%keyname end\n%chardef begin\na 日\n%chardef end\n",
        mode: 0o644
    )

    // Real phrase DB created by the shared engine in the legacy root, then made permissive.
    let dbPath = KeyKeyPlistStore.resolveUserPhraseDbPath(userDir: root)
    let dbParent = (dbPath as NSString).deletingLastPathComponent
    mkdirMode(dbParent, 0o700)
    expect(KeyKeyPhraseBridge.addOrUpdate(dbPath: dbPath, phrase: "真係", reading: "newyale:jan,hai"),
           "D-MIG-01: fixture user phrase DB created via engine")
    _ = Darwin.chmod(dbParent, 0o755)
    let dbSidecars = sidecarPaths(forDBPath: dbPath).filter { exists($0) }
    for artifact in dbSidecars {
        _ = Darwin.chmod(artifact, 0o644)
    }

    let before = snapshotTree(root)
    let beforeOutsideSiblingData = readFixtureData(outsideSibling)

    let report = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: root)
    expect(report.failures.isEmpty && !report.incomplete && report.residualACLCount == 0,
           "D-MIG-01: migration reports no failures/incomplete/ACL residual (failures=\(report.failureCount), incomplete=\(report.incomplete))")
    expect(report.changedCount > 0 && !report.changedPaths.isEmpty, "D-MIG-01: migration reports changed paths")

    let after = snapshotTree(root)
    expect(Set(before.keys) == Set(after.keys), "D-MIG-01: all fixture file/directory names preserved")
    var bytesPreserved = true
    var namesMismatch: [String] = []
    for (key, old) in before {
        guard let new = after[key] else { bytesPreserved = false; namesMismatch.append(key); continue }
        if old.kind != new.kind || old.data != new.data {
            bytesPreserved = false
            namesMismatch.append(key)
        }
    }
    expect(bytesPreserved, "D-MIG-01: file bytes preserved byte-for-byte (mismatch=\(namesMismatch.prefix(3)))")

    let offenders = ownerOnlyOffenders(root)
    expect(offenders.isEmpty, "D-MIG-01: every directory 0700 and file 0600 after migration (offenders=\(offenders.prefix(5)))")

    // Outside root untouched.
    expect(modeOf(libraryLikeParent) == outsideParentModeBefore,
           "D-MIG-01: parent directory above root not chmodded (mode=\(modeOf(libraryLikeParent) ?? 0))")
    expect(modeOf(outsideSibling) == 0o644 && readFixtureData(outsideSibling) == beforeOutsideSiblingData,
           "D-MIG-01: sibling outside user root keeps mode 0644 and bytes")

    // App golden reads/writes after migration.
    let loadedGeneral = KeyKeyPlistStore.load(path: generalPath)
    expect(loadedGeneral.getString("PrimaryInputMethod") == "SmartCantonese", "D-MIG-01: migrated module plist readable")
    let canned = KeyKeyPlistStore.loadUserCannedCategories(userDir: root)
    expect(canned.count == 1 && canned.first?.name == "測試罐頭" && canned.first?.items == ["一", "二"],
           "D-MIG-01: migrated canned messages readable")
    let assocState = KeyKeyPlistStore.loadCustomAssociatedPhrasesState(userDir: root)
    expect(assocState.fileExistsOnDisk && assocState.headCount == 1 && assocState.tailCount == 1
           && assocState.normalizedUtf8 == "香\t港\n",
           "D-MIG-01: migrated custom associated phrases readable")
    let englishState = KeyKeyPlistStore.loadCustomEnglishTranslationState(userDir: root)
    expect(englishState.fileExistsOnDisk && englishState.wordCount == 1 && englishState.candidateCount == 3
           && englishState.normalizedUtf8 == "lift\t𨋢,電梯,升降機\n",
           "D-MIG-01: migrated custom English translation readable")
    expect(KeyKeyPlistStore.readReloadGenToken(userDir: root) == "1700000000:42:reload-token",
           "D-MIG-01: migrated reload marker readable")
    let discovered = KeyKeyCinHelper.discoverInstalledGenericCins(userDir: root)
    expect(discovered.contains(where: { $0.moduleId == "Generic-CustomLegacy-cin" }),
           "D-MIG-01: migrated custom .cin discovered")

    let rowsBefore = KeyKeyPhraseBridge.getAll(dbPath: dbPath)
    expect(rowsBefore.contains(where: { $0.phrase == "真係" }),
           "D-MIG-01: migrated phrase DB contents readable via engine")
    let addedAfter = KeyKeyPhraseBridge.addOrUpdate(dbPath: dbPath, phrase: "唔該", reading: "newyale:ng,goi")
    let rowsAfter = KeyKeyPhraseBridge.getAll(dbPath: dbPath)
    expect(addedAfter && rowsAfter.contains(where: { $0.phrase == "唔該" }),
           "D-MIG-01: migrated phrase DB remains writable")
    let postWriteSidecars = sidecarPaths(forDBPath: dbPath).filter { exists($0) }
    expect(modeOf(dbParent) == 0o700 && postWriteSidecars.allSatisfy { modeOf($0) == 0o600 },
           "D-MIG-01: DB parent 0700 and DB/sidecars 0600 after post-migration write")

    MainActor.assumeIsolated {
        let store = PreferencesStore(userDir: root, dataDir: dataDir)
        expect(store.userDataPermissionWarning == nil, "D-MIG-01: migrated tree yields no permission warning")
        expect(store.primaryInputMethod == "SmartCantonese", "D-MIG-01: PreferencesStore reads migrated plist")
        store.uiLang = "en"
        store.markDirty()
        expect(store.saveAll(), "D-MIG-01: PreferencesStore.saveAll works on migrated root")
    }
    let plistOffenders = ownerOnlyOffenders(root)
    expect(plistOffenders.isEmpty, "D-MIG-01: plists rewritten after migration stay 0700/0600 (offenders=\(plistOffenders.prefix(5)))")
}

// MARK: - D-MIG-02: Idempotence, bounded caps, env override parsing

private func runMig02() {
    let base = makeTestDir("D-MIG-02")
    defer { KeyKeyTestIsolation.remove(base) }

    // 1. Second run is a no-op (no changed paths, no errors, no mode/mtime/ctime rewrite).
    let root = (base as NSString).appendingPathComponent("idempotent")
    mkdirMode(root, 0o755)
    let nested = (root as NSString).appendingPathComponent("Nested Dir")
    mkdirMode(nested, 0o755)
    let fileA = (root as NSString).appendingPathComponent("a.plist")
    let fileB = (nested as NSString).appendingPathComponent("b.txt")
    writeFixtureString(fileA, "alpha", mode: 0o644)
    writeFixtureString(fileB, "beta", mode: 0o644)

    let first = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: root, maxEntries: 1000, maxSeconds: 30.0)
    expect(first.changedCount > 0 && first.failures.isEmpty && !first.incomplete,
           "D-MIG-02: first migration tightens fixture")
    let snapAfterFirst = snapshotTree(root)

    let second = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: root, maxEntries: 1000, maxSeconds: 30.0)
    expect(second.changedCount == 0 && second.changedPaths.isEmpty && second.failures.isEmpty
           && !second.incomplete && second.residualACLCount == 0,
           "D-MIG-02: second run reports zero changes/errors")
    let snapAfterSecond = snapshotTree(root)
    expect(Set(snapAfterFirst.keys) == Set(snapAfterSecond.keys), "D-MIG-02: second run preserves names")
    var modesAndTimesStable = true
    for (key, old) in snapAfterFirst {
        guard let new = snapAfterSecond[key] else { modesAndTimesStable = false; continue }
        if old.mode != new.mode || old.data != new.data
            || old.mtimeSec != new.mtimeSec || old.mtimeNsec != new.mtimeNsec
            || old.ctimeSec != new.ctimeSec || old.ctimeNsec != new.ctimeNsec {
            modesAndTimesStable = false
            note("D-MIG-02: unstable entry \(key): mode \(String(old.mode, radix: 8))->\(String(new.mode, radix: 8))")
        }
    }
    expect(modesAndTimesStable, "D-MIG-02: second run keeps modes, bytes, mtime, and ctime unchanged")

    // 2. Entry cap stops early with incomplete disclosure; uncapped rerun completes.
    let capRoot = (base as NSString).appendingPathComponent("capRoot")
    mkdirMode(capRoot, 0o755)
    let capSub = (capRoot as NSString).appendingPathComponent("sub")
    mkdirMode(capSub, 0o755)
    for idx in 0..<30 {
        writeFixtureString((capSub as NSString).appendingPathComponent("cap_\(idx).txt"), "cap-\(idx)", mode: 0o644)
    }
    let capped = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: capRoot, maxEntries: 5, maxSeconds: 60.0)
    let stillPermissive = snapshotTree(capRoot).values.filter { $0.kind == S_IFREG && $0.mode != 0o600 }.count
    expect(capped.incomplete && capped.stopReason == .maxEntries && capped.processedEntries <= 5
           && stillPermissive > 0,
           "D-MIG-02: maxEntries cap stops bounded with incomplete=true (processed=\(capped.processedEntries), remaining=\(stillPermissive))")
    let uncapped = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: capRoot, maxEntries: 1000, maxSeconds: 60.0)
    expect(!uncapped.incomplete && uncapped.failures.isEmpty && ownerOnlyOffenders(capRoot).isEmpty,
           "D-MIG-02: uncapped rerun completes and tightens remaining entries")

    // 3. Time cap stops early and stays bounded.
    let timeRoot = (base as NSString).appendingPathComponent("timeRoot")
    mkdirMode(timeRoot, 0o700)
    for idx in 0..<300 {
        writeFixtureString((timeRoot as NSString).appendingPathComponent("t_\(idx).dat"), "t\(idx)", mode: 0o644)
    }
    let timed = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: timeRoot, maxEntries: 100000, maxSeconds: 0.0005)
    expect(timed.incomplete && timed.stopReason == .maxSeconds && timed.durationSeconds < 1.0,
           "D-MIG-02: maxSeconds cap stops bounded with incomplete=true (duration=\(timed.durationSeconds), processed=\(timed.processedEntries))")
    let timedRemaining = snapshotTree(timeRoot).values.filter { $0.kind == S_IFREG && $0.mode != 0o600 }.count
    expect(timed.processedEntries < 301 && timedRemaining > 0,
           "D-MIG-02: time-capped walk left some entries unprocessed (processed=\(timed.processedEntries), remaining=\(timedRemaining))")
    let timedComplete = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: timeRoot, maxEntries: 100000, maxSeconds: 60.0)
    expect(!timedComplete.incomplete && ownerOnlyOffenders(timeRoot).isEmpty,
           "D-MIG-02: uncapped rerun after time cap tightens everything")

    // 4. Environment limit parsing: positive overrides accepted, invalid/zero fall back to defaults.
    let defaults = KeyKeyUserDataPermissions.migrationLimitsFromEnvironment(environment: [:])
    expect(defaults.maxEntries == 20000 && defaults.maxSeconds == 2.0,
           "D-MIG-02: default limits are 20000 entries / 2.0 seconds")
    let overridden = KeyKeyUserDataPermissions.migrationLimitsFromEnvironment(environment: [
        "KEYKEY_PERMISSION_MIGRATION_MAX_ENTRIES": " 7 ",
        "KEYKEY_PERMISSION_MIGRATION_MAX_SECONDS": "1.5"
    ])
    expect(overridden.maxEntries == 7 && overridden.maxSeconds == 1.5,
           "D-MIG-02: valid env overrides parsed (entries=\(overridden.maxEntries), seconds=\(overridden.maxSeconds))")
    let invalidCases: [[String: String]] = [
        ["KEYKEY_PERMISSION_MIGRATION_MAX_ENTRIES": "abc", "KEYKEY_PERMISSION_MIGRATION_MAX_SECONDS": "0"],
        ["KEYKEY_PERMISSION_MIGRATION_MAX_ENTRIES": "0", "KEYKEY_PERMISSION_MIGRATION_MAX_SECONDS": "-3"],
        ["KEYKEY_PERMISSION_MIGRATION_MAX_ENTRIES": "-5", "KEYKEY_PERMISSION_MIGRATION_MAX_SECONDS": "nan"],
        ["KEYKEY_PERMISSION_MIGRATION_MAX_ENTRIES": "", "KEYKEY_PERMISSION_MIGRATION_MAX_SECONDS": "inf"]
    ]
    let invalidAllFallback = invalidCases.allSatisfy { env in
        let limits = KeyKeyUserDataPermissions.migrationLimitsFromEnvironment(environment: env)
        return limits.maxEntries == 20000 && limits.maxSeconds == 2.0
    }
    expect(invalidAllFallback, "D-MIG-02: invalid/zero/negative/non-finite env limits fall back to safe defaults")

    // Process environment override is honored by migrateUserDataTree when explicit limits are nil.
    let envCapRoot = (base as NSString).appendingPathComponent("envCapRoot")
    mkdirMode(envCapRoot, 0o700)
    for idx in 0..<6 {
        writeFixtureString((envCapRoot as NSString).appendingPathComponent("e_\(idx).txt"), "e\(idx)", mode: 0o644)
    }
    let envKey = KeyKeyUserDataPermissions.maxEntriesEnvKey
    let previousEnvValue = ProcessInfo.processInfo.environment[envKey]
    setenv(envKey, "2", 1)
    let envLimited = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: envCapRoot)
    if let old = previousEnvValue {
        setenv(envKey, old, 1)
    } else {
        unsetenv(envKey)
    }
    expect(envLimited.incomplete && envLimited.stopReason == .maxEntries && envLimited.processedEntries <= 2,
           "D-MIG-02: migrateUserDataTree honors KEYKEY_PERMISSION_MIGRATION_MAX_ENTRIES (processed=\(envLimited.processedEntries))")
}

// MARK: - D-MIG-03 / D-MIG-04: Preferences/startup hook scoping and concurrent invocation

private func runMig03And04(_ dataDir: String) {
    let base = makeTestDir("D-MIG-03")
    defer { KeyKeyTestIsolation.remove(base) }

    // D-MIG-03: PreferencesStore hook migrates explicit temp root and never touches real home.
    let prefRoot = (base as NSString).appendingPathComponent("PrefsHookRoot")
    mkdirMode(prefRoot, 0o755)
    let generalPath = KeyKeyPlistStore.pathForModule(userDir: prefRoot)
    writeFixtureData(generalPath, data: try! PropertyListSerialization.data(
        fromPropertyList: ["PrimaryInputMethod": "SmartCantonese", "UiLanguage": "zh-HK"],
        format: .xml,
        options: 0
    ), mode: 0o644)
    let assocPath = KeyKeyPlistStore.pathForCustomAssociatedPhrases(userDir: prefRoot)
    writeFixtureString(assocPath, "香\t港\n", mode: 0o644)

    MainActor.assumeIsolated {
        let store = PreferencesStore(userDir: prefRoot, dataDir: dataDir)
        expect(store.userDataPermissionWarning == nil,
               "D-MIG-03: PreferencesStore hook migrates clean temp root without warning")
        expect(store.userDataPermissionReport?.root == prefRoot,
               "D-MIG-03: PreferencesStore migration targeted its temp user root")
        expect(store.primaryInputMethod == "SmartCantonese",
               "D-MIG-03: PreferencesStore remains usable after migration hook")
    }
    expect(modeOf(prefRoot) == 0o700 && modeOf(generalPath) == 0o600 && modeOf(assocPath) == 0o600,
           "D-MIG-03: PreferencesStore init tightened temp user root/files to 0700/0600")

    let runRoot = URL(fileURLWithPath: KeyKeyTestIsolation.runRoot()).standardizedFileURL.path
    let envUserDir = KeyKeyPlistStore.resolveUserConfigDir()
    let envStd = URL(fileURLWithPath: envUserDir).standardizedFileURL.path
    expect(envStd.hasPrefix(runRoot + "/") || envStd == KeyKeyTestIsolation.userDir(),
           "D-MIG-03: startup-resolved user root stays under isolated test root, not real home")
    expect(envStd != NSHomeDirectory() + "/Library/Application Support/KeyKey",
           "D-MIG-03: startup-resolved user root is not the real Application Support KeyKey path")

    // D-MIG-04: concurrent duplicate migration + ENOENT tolerance.
    let concRoot = (base as NSString).appendingPathComponent("concurrentRoot")
    mkdirMode(concRoot, 0o755)
    let concSub = (concRoot as NSString).appendingPathComponent("sub")
    mkdirMode(concSub, 0o755)
    for idx in 0..<60 {
        let p = (concSub as NSString).appendingPathComponent("c_\(idx).txt")
        writeFixtureString(p, "content-\(idx)", mode: 0o644)
    }
    let beforeConc = snapshotTree(concRoot)
    let box = ReportBox()
    let group = DispatchGroup()
    for _ in 0..<2 {
        group.enter()
        DispatchQueue.global().async {
            let r = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: concRoot, maxEntries: 5000, maxSeconds: 30.0)
            box.append(r)
            group.leave()
        }
    }
    group.wait()
    let concurrentReports = box.snapshot()
    expect(concurrentReports.count == 2, "D-MIG-04: both concurrent migration invocations completed")
    let concurrentFailures = concurrentReports.reduce(0) { $0 + $1.failureCount }
    expect(concurrentFailures == 0, "D-MIG-04: concurrent duplicate migrations produce no failures (failures=\(concurrentFailures))")
    expect(concurrentReports.allSatisfy { !$0.incomplete }, "D-MIG-04: concurrent migrations complete within caps")
    let afterConc = snapshotTree(concRoot)
    var concurrentBytesPreserved = true
    for (key, old) in beforeConc {
        guard let new = afterConc[key], old.data == new.data, old.kind == new.kind else {
            concurrentBytesPreserved = false
            continue
        }
    }
    expect(concurrentBytesPreserved, "D-MIG-04: concurrent migration preserves all names/bytes")
    expect(ownerOnlyOffenders(concRoot).isEmpty, "D-MIG-04: concurrent migration leaves tree 0700/0600")

    // ENOENT tolerance with files removed during the walk.
    let racerRoot = (base as NSString).appendingPathComponent("racerRoot")
    mkdirMode(racerRoot, 0o755)
    for idx in 0..<80 {
        writeFixtureString((racerRoot as NSString).appendingPathComponent("r_\(idx).txt"), "r\(idx)", mode: 0o644)
    }
    let racerBox = ReportBox()
    let racerGroup = DispatchGroup()
    racerGroup.enter()
    DispatchQueue.global().async {
        let r = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: racerRoot, maxEntries: 5000, maxSeconds: 30.0)
        racerBox.append(r)
        racerGroup.leave()
    }
    racerGroup.enter()
    DispatchQueue.global().async {
        for idx in 0..<25 {
            _ = Darwin.unlink((racerRoot as NSString).appendingPathComponent("r_\(idx).txt"))
        }
        racerGroup.leave()
    }
    racerGroup.wait()
    let racerReport = racerBox.snapshot().first
    let racerFailures = racerReport?.failures ?? []
    expect(racerReport != nil && racerFailures.filter { $0.errno == ENOENT }.isEmpty && racerFailures.isEmpty,
           "D-MIG-04: concurrent deletions during walk are tolerated without failures (failures=\(racerFailures.count))")
    expect(ownerOnlyOffenders(racerRoot).isEmpty,
           "D-MIG-04: remaining entries after concurrent deletions are still tightened")

    // Missing root is a clean non-fatal no-op report.
    let missingRoot = (base as NSString).appendingPathComponent("doesNotExist")
    let missingReport = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: missingRoot)
    expect(!missingReport.incomplete && missingReport.failures.isEmpty && missingReport.changedCount == 0,
           "D-MIG-04: missing root returns clean no-op report")
}

// MARK: - D-EDGE-01: Symlinks are never followed or chmodded

private func runEdge01() {
    let base = makeTestDir("D-EDGE-01")
    defer { KeyKeyTestIsolation.remove(base) }

    let outsideDir = (base as NSString).appendingPathComponent("outside")
    mkdirMode(outsideDir, 0o755)
    let victimFile = (outsideDir as NSString).appendingPathComponent("victim.txt")
    writeFixtureString(victimFile, "victim-file-secret", mode: 0o644)
    let victimDir = (outsideDir as NSString).appendingPathComponent("victimDir")
    mkdirMode(victimDir, 0o755)
    let victimDirFile = (victimDir as NSString).appendingPathComponent("inside.txt")
    writeFixtureString(victimDirFile, "victim-dir-secret", mode: 0o644)
    let victimFileData = readFixtureData(victimFile)
    let victimDirFileData = readFixtureData(victimDirFile)

    let root = (base as NSString).appendingPathComponent("root")
    mkdirMode(root, 0o755)
    let normalFile = (root as NSString).appendingPathComponent("normal.txt")
    writeFixtureString(normalFile, "normal", mode: 0o644)
    let normalDir = (root as NSString).appendingPathComponent("normalDir")
    mkdirMode(normalDir, 0o755)
    let normalDirFile = (normalDir as NSString).appendingPathComponent("nested.txt")
    writeFixtureString(normalDirFile, "nested", mode: 0o644)

    let symlinkFile = (root as NSString).appendingPathComponent("link-file.txt")
    let symlinkDir = (root as NSString).appendingPathComponent("link-dir")
    try? fm.createSymbolicLink(atPath: symlinkFile, withDestinationPath: victimFile)
    try? fm.createSymbolicLink(atPath: symlinkDir, withDestinationPath: victimDir)

    let report = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: root)
    expect(report.skippedSymlinkCount == 2 && report.skippedSymlinks.contains(where: { $0.hasSuffix("/link-file.txt") })
           && report.skippedSymlinks.contains(where: { $0.hasSuffix("/link-dir") }),
           "D-EDGE-01: file and directory symlinks are skipped and reported (skipped=\(report.skippedSymlinkCount))")
    expect(modeOf(root) == 0o700 && modeOf(normalDir) == 0o700 && modeOf(normalFile) == 0o600 && modeOf(normalDirFile) == 0o600,
           "D-EDGE-01: real entries alongside symlinks are tightened")
    expect(modeOf(victimFile) == 0o644 && readFixtureData(victimFile) == victimFileData,
           "D-EDGE-01: symlinked victim file outside root keeps mode 0644 and bytes")
    expect(modeOf(victimDir) == 0o755 && modeOf(victimDirFile) == 0o644 && readFixtureData(victimDirFile) == victimDirFileData,
           "D-EDGE-01: symlinked victim directory tree outside root keeps modes and bytes")
    expect(kindOf(symlinkFile) == S_IFLNK && kindOf(symlinkDir) == S_IFLNK,
           "D-EDGE-01: symlink entries remain symlinks (never replaced or followed)")

    // Root itself being a symlink must be skipped without following.
    let rootLink = (base as NSString).appendingPathComponent("rootLink")
    try? fm.createSymbolicLink(atPath: rootLink, withDestinationPath: victimDir)
    let rootLinkReport = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: rootLink)
    expect(rootLinkReport.skippedSymlinkCount == 1 && rootLinkReport.skippedSymlinks.contains(rootLink)
           && rootLinkReport.changedCount == 0 && rootLinkReport.failures.isEmpty,
           "D-EDGE-01: symlinked migration root is skipped/reported without following")
    expect(modeOf(victimDir) == 0o755 && modeOf(victimDirFile) == 0o644,
           "D-EDGE-01: symlinked migration root leaves victim directory modes untouched")
    let trailingSlashReport = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: rootLink + "/")
    expect(trailingSlashReport.skippedSymlinkCount == 1 && trailingSlashReport.changedCount == 0
           && trailingSlashReport.failures.isEmpty && modeOf(victimDir) == 0o755,
           "D-EDGE-01: symlinked migration root with trailing slash is still never followed")

    // A migration root that is a symlink swapped in place of a real directory entry: the symlink
    // entry inside a walked tree is only ever lstat'd, so its target is never chmodded.
    let swapRoot = (base as NSString).appendingPathComponent("swapRoot")
    mkdirMode(swapRoot, 0o700)
    let swapLink = (swapRoot as NSString).appendingPathComponent("dirEntry")
    try? fm.createSymbolicLink(atPath: swapLink, withDestinationPath: victimDir)
    let swapReport = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: swapRoot)
    expect(swapReport.skippedSymlinkCount == 1 && swapReport.failures.isEmpty && modeOf(victimDir) == 0o755,
           "D-EDGE-01: symlink-in-place of a directory entry is never descended or chmodded")
}

// MARK: - D-EDGE-02: Hard links and non-regular entries are skipped

private func runEdge02() {
    let base = makeTestDir("D-EDGE-02")
    defer { KeyKeyTestIsolation.remove(base) }

    let outsideDir = (base as NSString).appendingPathComponent("outside")
    mkdirMode(outsideDir, 0o755)
    let outsideFile = (outsideDir as NSString).appendingPathComponent("outside.txt")
    writeFixtureString(outsideFile, "external-inode-data", mode: 0o644)
    let outsideData = readFixtureData(outsideFile)

    let root = (base as NSString).appendingPathComponent("root")
    mkdirMode(root, 0o700)
    let hardlink = (root as NSString).appendingPathComponent("hardlink.txt")
    let linkRC = Darwin.link(outsideFile, hardlink)
    expect(linkRC == 0, "D-EDGE-02: hard link fixture created (rc=\(linkRC), errno=\(errno))")
    let normalFile = (root as NSString).appendingPathComponent("normal.txt")
    writeFixtureString(normalFile, "normal-data", mode: 0o644)
    let fifo = (root as NSString).appendingPathComponent("pipe.fifo")
    let fifoRC = Darwin.mkfifo(fifo, 0o644)
    expect(fifoRC == 0, "D-EDGE-02: FIFO fixture created (rc=\(fifoRC), errno=\(errno))")
    let fifoModeBefore = modeOf(fifo)

    let report = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: root)
    expect(report.skippedHardlinkCount == 1 && report.skippedHardlinks.contains(where: { $0.hasSuffix("/hardlink.txt") }),
           "D-EDGE-02: hard link is skipped and reported (skippedHardlinks=\(report.skippedHardlinkCount))")
    expect(report.skippedNonRegularCount == 1 && report.skippedNonRegular.contains(where: { $0.hasSuffix("/pipe.fifo") }),
           "D-EDGE-02: FIFO non-regular entry is skipped and reported (skippedNonRegular=\(report.skippedNonRegularCount))")
    expect(report.failures.isEmpty, "D-EDGE-02: skipping hardlink/FIFO records no chmod failure")
    expect(modeOf(outsideFile) == 0o644 && readFixtureData(outsideFile) == outsideData,
           "D-EDGE-02: external inode behind hard link keeps mode 0644 and bytes")
    expect(modeOf(hardlink) == 0o644 && readFixtureData(hardlink) == outsideData,
           "D-EDGE-02: in-tree hard link mode/data untouched (never chmodded)")
    expect(kindOf(fifo) == S_IFIFO && exists(fifo) && modeOf(fifo) == fifoModeBefore,
           "D-EDGE-02: FIFO entry still exists with unchanged mode/type")
    expect(modeOf(normalFile) == 0o600, "D-EDGE-02: unaffected regular file tightened 0600")
    expect(modeOf(root) == 0o700, "D-EDGE-02: root directory tightened 0700")
}

// MARK: - D-EDGE-03: Immutable / read-only entries fail non-destructively

private func runEdge03() {
    let base = makeTestDir("D-EDGE-03")
    defer { KeyKeyTestIsolation.remove(base) }

    let root = (base as NSString).appendingPathComponent("root")
    mkdirMode(root, 0o700)
    let normalFile = (root as NSString).appendingPathComponent("normal.txt")
    writeFixtureString(normalFile, "normal-data", mode: 0o644)
    let lockedFile = (root as NSString).appendingPathComponent("locked.txt")
    writeFixtureString(lockedFile, "immutable-payload", mode: 0o644)
    let roSub = (root as NSString).appendingPathComponent("roSub")
    mkdirMode(roSub, 0o755)
    let roChild = (roSub as NSString).appendingPathComponent("child.txt")
    writeFixtureString(roChild, "ro-child-data", mode: 0o644)

    let lockedInodeBefore = (try? fm.attributesOfItem(atPath: lockedFile)[.systemFileNumber] as? NSNumber)??.uint64Value
    let lockedDataBefore = readFixtureData(lockedFile)
    let roChildDataBefore = readFixtureData(roChild)
    let roSubBefore = snapshotTree(root)

    let lockedFlagOK = setImmutable(lockedFile)
    let roDirFlagOK = setImmutable(roSub)
    defer {
        if lockedFlagOK { clearImmutable(lockedFile) }
        if roDirFlagOK { clearImmutable(roSub) }
        _ = Darwin.chmod(roSub, 0o700)
    }

    if lockedFlagOK && roDirFlagOK {
        expect((flagsOf(lockedFile) ?? 0) & UInt32(UF_IMMUTABLE) != 0,
               "D-EDGE-03: UF_IMMUTABLE applied to fixture file and directory")
        let report = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: root)

        let lockedFailure = report.failures.first(where: { $0.path == lockedFile })
        let dirFailure = report.failures.first(where: { $0.path == roSub })
        expect(lockedFailure != nil && lockedFailure?.step == "fchmod" && (lockedFailure?.errno ?? 0) != 0,
               "D-EDGE-03: immutable file failure reports path+step+errno (failure=\(String(describing: lockedFailure)))")
        expect(dirFailure != nil && dirFailure?.step == "fchmod" && (dirFailure?.errno ?? 0) != 0,
               "D-EDGE-03: immutable directory failure reports path+step+errno (failure=\(String(describing: dirFailure)))")
        expect(report.failureCount >= 2, "D-EDGE-03: failure count includes immutable entries (count=\(report.failureCount))")

        expect(modeOf(lockedFile) == 0o644 && readFixtureData(lockedFile) == lockedDataBefore,
               "D-EDGE-03: immutable file mode/bytes untouched (no truncate/delete)")
        let lockedInodeAfter = (try? fm.attributesOfItem(atPath: lockedFile)[.systemFileNumber] as? NSNumber)??.uint64Value
        expect(lockedInodeBefore == nil || lockedInodeAfter == lockedInodeBefore,
               "D-EDGE-03: immutable file inode unchanged (never moved/replaced)")
        expect((flagsOf(lockedFile) ?? 0) & UInt32(UF_IMMUTABLE) != 0,
               "D-EDGE-03: migration never clears UF_IMMUTABLE flag")
        expect(modeOf(roSub) == 0o755 && (flagsOf(roSub) ?? 0) & UInt32(UF_IMMUTABLE) != 0,
               "D-EDGE-03: immutable directory mode/flag untouched")
        expect(modeOf(normalFile) == 0o600, "D-EDGE-03: unaffected file is still tightened despite failures")
        expect(modeOf(roChild) == 0o600 && readFixtureData(roChild) == roChildDataBefore,
               "D-EDGE-03: traversal continues into immutable dir and tightens child 0600 without data loss")

        let afterNames = Set(snapshotTree(root).keys)
        expect(afterNames == Set(roSubBefore.keys), "D-EDGE-03: no fixture entry deleted, moved, or renamed")
        expect(report.hasIssues, "D-EDGE-03: report honestly flags residual issues")
    } else {
        note("D-EDGE-03: UF_IMMUTABLE unavailable in this environment (file=\(lockedFlagOK), dir=\(roDirFlagOK)); fallback read-only dir check")
        let roOnly = (base as NSString).appendingPathComponent("readOnlyDirOnly")
        mkdirMode(roOnly, 0o755)
        let roOnlyFile = (roOnly as NSString).appendingPathComponent("file.txt")
        writeFixtureString(roOnlyFile, "data", mode: 0o644)
        _ = Darwin.chmod(roOnly, 0o555)
        let report = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: roOnly)
        expect(report.failures.isEmpty && modeOf(roOnly) == 0o700 && modeOf(roOnlyFile) == 0o600,
               "D-EDGE-03: owned read-only dir is tightened non-destructively when immutable flags unavailable")
    }
}

// MARK: - D-EDGE-04: Unicode/space/long paths, empty entries, already-private, ACL residual

private func runEdge04() {
    let base = makeTestDir("D-EDGE-04")
    defer { KeyKeyTestIsolation.remove(base) }

    let root = (base as NSString).appendingPathComponent("unicodeRoot")
    mkdirMode(root, 0o755)

    let cjkDir = (root as NSString).appendingPathComponent("目錄 with spaces")
    mkdirMode(cjkDir, 0o755)
    let emojiDir = (root as NSString).appendingPathComponent("😀 emoji 目錄")
    mkdirMode(emojiDir, 0o755)
    let emptyDir = (root as NSString).appendingPathComponent("empty dir")
    mkdirMode(emptyDir, 0o755)
    let alreadyDir = (root as NSString).appendingPathComponent("alreadyDir")
    mkdirMode(alreadyDir, 0o700)

    let cjkFile = (cjkDir as NSString).appendingPathComponent("檔案 名字 😀.txt")
    writeFixtureString(cjkFile, "unicode-content", mode: 0o644)
    let emojiFile = (emojiDir as NSString).appendingPathComponent("𨋢 路径.txt")
    writeFixtureString(emojiFile, "hkscs-content", mode: 0o644)

    // Long nested path (> 200 chars) with CJK + spaces.
    let longSegments = [
        String(repeating: "長路徑", count: 8) + " dir1",
        String(repeating: "目錄", count: 10) + " dir2",
        String(repeating: "數據", count: 10) + " dir3"
    ]
    var longDir = root
    for segment in longSegments {
        longDir = (longDir as NSString).appendingPathComponent(segment)
    }
    mkdirMode(longDir, 0o755)
    let longFile = (longDir as NSString).appendingPathComponent(String(repeating: "檔", count: 20) + ".txt")
    writeFixtureString(longFile, "long-path-content", mode: 0o644)

    let emptyFile = (root as NSString).appendingPathComponent("empty.txt")
    writeFixtureData(emptyFile, data: Data(), mode: 0o644)
    let alreadyFile = (root as NSString).appendingPathComponent("already.txt")
    writeFixtureString(alreadyFile, "already-private", mode: 0o600)
    let alreadyDirFile = (alreadyDir as NSString).appendingPathComponent("private.txt")
    writeFixtureString(alreadyDirFile, "already-private-nested", mode: 0o600)

    let before = snapshotTree(root)
    let report = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: root, maxEntries: 5000, maxSeconds: 30.0)
    expect(report.failures.isEmpty && !report.incomplete && report.residualACLCount == 0 && report.skippedNonRegularCount == 0,
           "D-EDGE-04: CJK/emoji/space/long-path fixture migrates cleanly (failures=\(report.failureCount))")
    expect(ownerOnlyOffenders(root).isEmpty, "D-EDGE-04: all Unicode/space/long-path dirs 0700 and files 0600")
    let after = snapshotTree(root)
    var bytesPreserved = true
    for (key, old) in before {
        guard let new = after[key], old.data == new.data, old.kind == new.kind else {
            bytesPreserved = false
            continue
        }
    }
    expect(bytesPreserved, "D-EDGE-04: Unicode/space/long-path bytes and names preserved")
    expect(exists(emptyDir) && modeOf(emptyDir) == 0o700, "D-EDGE-04: empty directory tightened to 0700")
    expect(exists(emptyFile) && modeOf(emptyFile) == 0o600 && (readFixtureData(emptyFile)?.isEmpty ?? false),
           "D-EDGE-04: empty file tightened to 0600 and stays empty")
    expect(modeOf(alreadyFile) == 0o600 && modeOf(alreadyDir) == 0o700 && modeOf(alreadyDirFile) == 0o600,
           "D-EDGE-04: already 0600/0700 entries stay owner-only")
    expect(!report.changedPaths.contains(alreadyFile) && !report.changedPaths.contains(alreadyDir)
           && !report.changedPaths.contains(alreadyDirFile),
           "D-EDGE-04: already-private entries are not chmodded/rewritten")

    // Extended ACL residual detection (attempt `chmod +a`; honest report, never strip ACL/data).
    let aclRoot = (base as NSString).appendingPathComponent("aclRoot")
    mkdirMode(aclRoot, 0o700)
    let aclFile = (aclRoot as NSString).appendingPathComponent("acl.txt")
    writeFixtureString(aclFile, "acl-content", mode: 0o644)
    let aclDataBefore = readFixtureData(aclFile)
    let chmodProcess = Process()
    chmodProcess.executableURL = URL(fileURLWithPath: "/bin/chmod")
    chmodProcess.arguments = ["+a", "everyone deny write", aclFile]
    chmodProcess.standardOutput = Pipe()
    chmodProcess.standardError = Pipe()
    var aclSetOK = false
    do {
        try chmodProcess.run()
        chmodProcess.waitUntilExit()
        aclSetOK = chmodProcess.terminationStatus == 0 && testHasExtendedACL(aclFile)
    } catch {
        aclSetOK = false
    }
    if aclSetOK {
        expect(testHasExtendedACL(aclFile), "D-EDGE-04: extended ACL fixture applied via chmod +a")
        let aclReport = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: aclRoot)
        expect(aclReport.residualACLCount >= 1 && aclReport.residualACLPaths.contains(aclFile),
               "D-EDGE-04: extended ACL residual path reported honestly")
        expect(aclReport.failures.isEmpty && modeOf(aclFile) == 0o600,
               "D-EDGE-04: ACL file POSIX mode still tightened to 0600 without failure")
        expect(readFixtureData(aclFile) == aclDataBefore, "D-EDGE-04: ACL file data preserved")
        expect(testHasExtendedACL(aclFile), "D-EDGE-04: migration does not strip existing extended ACL")
        expect(aclReport.hasIssues, "D-EDGE-04: ACL residual marks report as residual issue")
        let warning = KeyKeyUserDataPermissions.localizedWarning(for: aclReport, lang: "en")
        expect(warning != nil && warning?.isEmpty == false, "D-EDGE-04: ACL residual produces non-empty localized warning")
    } else {
        note("D-EDGE-04: chmod +a ACL fixture unsupported in this environment; clean-tree residual check still asserted")
        let cleanReport = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: aclRoot)
        expect(cleanReport.failures.isEmpty && cleanReport.residualACLCount == 0 && modeOf(aclFile) == 0o600,
               "D-EDGE-04: no-ACL fixture reports zero residual ACL and tightens 0600")
    }
}

// MARK: - D-EDGE-05: Non-secret report/warning, trilingual warning, non-fatal Preferences

private func runEdge05(_ dataDir: String) {
    let base = makeTestDir("D-EDGE-05")
    defer { KeyKeyTestIsolation.remove(base) }

    let root = (base as NSString).appendingPathComponent("secretRoot")
    mkdirMode(root, 0o700)
    let secretToken = "TOP_SECRET_CONTENT_9f3a7c"
    let secretFile = (root as NSString).appendingPathComponent("secret.txt")
    writeFixtureString(secretFile, secretToken, mode: 0o644)
    let normalFile = (root as NSString).appendingPathComponent("normal.txt")
    writeFixtureString(normalFile, "normal", mode: 0o644)

    let immutableOK = setImmutable(secretFile)
    defer { if immutableOK { clearImmutable(secretFile) } }
    if !immutableOK {
        // Immutable flags unavailable: use a supported residual fixture (skipped symlink)
        // so hasIssues/localized-warning assertions still exercise a real residual state.
        let skippedLink = (root as NSString).appendingPathComponent("skipped-symlink")
        try? fm.createSymbolicLink(atPath: skippedLink, withDestinationPath: secretFile)
    }

    let report = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: root)
    expect(report.hasIssues, "D-EDGE-05: failure/residual state is exposed via hasIssues")
    expect(modeOf(normalFile) == 0o600, "D-EDGE-05: unaffected file still tightened while warning state exists")

    var serializedStrings: [String] = [report.root]
    serializedStrings.append(contentsOf: report.changedPaths)
    serializedStrings.append(contentsOf: report.skippedSymlinks)
    serializedStrings.append(contentsOf: report.skippedHardlinks)
    serializedStrings.append(contentsOf: report.skippedNonRegular)
    serializedStrings.append(contentsOf: report.residualACLPaths)
    serializedStrings.append(contentsOf: report.failures.map { "\($0.path)|\($0.step)|\($0.errno)" })
    let reportLeaksSecret = serializedStrings.contains(where: { $0.contains(secretToken) })
    expect(!reportLeaksSecret, "D-EDGE-05: report never contains file contents/secrets")

    let log = KeyKeyUserDataPermissions.logSummary(for: report)
    expect(!log.isEmpty && !log.contains(secretToken) && !log.contains(root),
           "D-EDGE-05: log summary non-empty, path-redacted, and secret-free")

    var localizedWarnings: [String: String] = [:]
    for lang in ["zh-HK", "zh-CN", "en"] {
        let warning = KeyKeyUserDataPermissions.localizedWarning(for: report, lang: lang)
        localizedWarnings[lang] = warning ?? ""
        expect(warning != nil && !(warning ?? "").isEmpty && !(warning ?? "").contains(secretToken),
               "D-EDGE-05: localized warning non-empty and secret-free for \(lang)")
    }
    expect(localizedWarnings["zh-HK"] != localizedWarnings["en"]
           && localizedWarnings["zh-CN"] != localizedWarnings["en"],
           "D-EDGE-05: warning text is localized across zh-HK/zh-CN/en")

    let cleanRoot = (base as NSString).appendingPathComponent("cleanRoot")
    mkdirMode(cleanRoot, 0o700)
    let cleanReport = KeyKeyUserDataPermissions.migrateUserDataTree(rootPath: cleanRoot)
    expect(KeyKeyUserDataPermissions.localizedWarning(for: cleanReport, lang: "en") == nil,
           "D-EDGE-05: clean tree yields nil warning (no overclaim)")

    // Preferences remains usable and surfaces a non-secret warning when migration has failures.
    MainActor.assumeIsolated {
        let store = PreferencesStore(userDir: root, dataDir: dataDir)
        let warning = store.userDataPermissionWarning ?? ""
        expect(!warning.isEmpty && !warning.contains(secretToken),
               "D-EDGE-05: PreferencesStore publishes non-empty, secret-free permission warning")
        expect(!store.isDirty, "D-EDGE-05: PreferencesStore initializes non-dirty despite permission warning")
        store.uiLang = "en"
        store.markDirty()
        expect(store.saveAll(), "D-EDGE-05: PreferencesStore remains usable/saveable after migration failures")
        expect(store.saveErrorMessage.isEmpty, "D-EDGE-05: PreferencesStore saveErrorMessage stays empty on normal save")
    }
    let writtenPlist = KeyKeyPlistStore.pathForModule(userDir: root)
    expect(modeOf(writtenPlist) == 0o600, "D-EDGE-05: saved preferences plist is 0600")
    if immutableOK {
        expect(modeOf(secretFile) == 0o644 && exists(secretFile), "D-EDGE-05: failed entry left intact and non-destructively reported")
    }
}

// MARK: - D-ISO-01: Isolation source/root assertions

private func runISO01() {
    let runRoot = URL(fileURLWithPath: KeyKeyTestIsolation.runRoot()).standardizedFileURL.path
    expect(runRoot != NSHomeDirectory() && !runRoot.hasPrefix(NSHomeDirectory() + "/Library"),
           "D-ISO-01: test run root lives under temp isolation, not the real home Library")
    let env = ProcessInfo.processInfo.environment
    if let userEnv = env["KEYKEY_USER_DIR"] {
        let std = URL(fileURLWithPath: userEnv).standardizedFileURL.path
        expect(std.hasPrefix(runRoot + "/") || std == runRoot,
               "D-ISO-01: KEYKEY_USER_DIR is scoped inside KEYKEY_TEST_ROOT")
    } else {
        expect(env["KEYKEY_USER_DIR"] == nil,
               "D-ISO-01: no ambient KEYKEY_USER_DIR (fallback root isolation active)")
    }
    let src = (try? String(contentsOfFile: #filePath, encoding: .utf8)) ?? ""
    // Construct the forbidden host-path prefix at runtime so this assertion never trips itself.
    let hostHomePrefix = "/Use" + "rs/"
    expect(!src.isEmpty && !src.contains(hostHomePrefix),
           "D-ISO-01: test source contains no real-home path literals")

    // Blank/whitespace env values are normalized as absent and overwritten before tests resolve data.
    let savedRootPtr = getenv("KEYKEY_TEST_ROOT")
    let savedUserPtr = getenv("KEYKEY_USER_DIR")
    let savedStagingPtr = getenv("KEYKEY_UPDATE_STAGING_ROOT")
    let savedRoot: String? = savedRootPtr != nil ? String(cString: savedRootPtr!) : nil
    let savedUser: String? = savedUserPtr != nil ? String(cString: savedUserPtr!) : nil
    let savedStaging: String? = savedStagingPtr != nil ? String(cString: savedStagingPtr!) : nil
    defer {
        if let value = savedRoot { setenv("KEYKEY_TEST_ROOT", value, 1) } else { unsetenv("KEYKEY_TEST_ROOT") }
        if let value = savedUser { setenv("KEYKEY_USER_DIR", value, 1) } else { unsetenv("KEYKEY_USER_DIR") }
        if let value = savedStaging { setenv("KEYKEY_UPDATE_STAGING_ROOT", value, 1) } else { unsetenv("KEYKEY_UPDATE_STAGING_ROOT") }
    }
    setenv("KEYKEY_TEST_ROOT", "   ", 1)
    setenv("KEYKEY_USER_DIR", "", 1)
    KeyKeyTestIsolation.setEnvironmentOverridesIfNeeded()
    let replacedRootPtr = getenv("KEYKEY_TEST_ROOT")
    let replacedUserPtr = getenv("KEYKEY_USER_DIR")
    let replacedRoot: String = replacedRootPtr != nil ? String(cString: replacedRootPtr!) : ""
    let replacedUser: String = replacedUserPtr != nil ? String(cString: replacedUserPtr!) : ""
    expect(!replacedRoot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
           && !replacedUser.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
           && replacedUser.hasPrefix(replacedRoot + "/"),
           "D-ISO-01: blank/whitespace env overrides are replaced before user-data resolution")

    // Existing inherited directories are never chmodded by test isolation helpers.
    let existingBase = KeyKeyTestIsolation.makeDirectory(prefix: "ExistingUserDirParent")
    defer { KeyKeyTestIsolation.remove(existingBase) }
    let existingUserDir = (existingBase as NSString).appendingPathComponent("inherited-user-dir")
    mkdirMode(existingUserDir, 0o755)
    setenv("KEYKEY_USER_DIR", existingUserDir, 1)
    let resolvedExisting = KeyKeyTestIsolation.userDir()
    expect(resolvedExisting == URL(fileURLWithPath: existingUserDir).standardizedFileURL.path
           && modeOf(existingUserDir) == 0o755,
           "D-ISO-01: test isolation never chmods an existing inherited user directory")

    // Inherited absolute staging override is ignored in favor of this run's owned staging base.
    let externalStaging = (existingBase as NSString).appendingPathComponent("external-staging")
    mkdirMode(externalStaging, 0o700)
    setenv("KEYKEY_UPDATE_STAGING_ROOT", externalStaging, 1)
    let ownedStaging = KeyKeyTestIsolation.updateStagingRoot()
    let currentRunRoot = URL(fileURLWithPath: KeyKeyTestIsolation.runRoot()).standardizedFileURL.path
    expect(ownedStaging == (currentRunRoot as NSString).appendingPathComponent("staging")
           && ownedStaging.hasPrefix(currentRunRoot + "/") && ownedStaging != externalStaging,
           "D-ISO-01: test staging root stays run-owned despite inherited external override")
    KeyKeyTestIsolation.setEnvironmentOverridesIfNeeded()
    let stagingEnvPtr = getenv("KEYKEY_UPDATE_STAGING_ROOT")
    let stagingEnv: String = stagingEnvPtr != nil ? String(cString: stagingEnvPtr!) : ""
    expect(stagingEnv == ownedStaging,
           "D-ISO-01: test environment staging override points at run-owned staging base")
}

// MARK: - Main

private func runAllTests(dataDir: String) -> Int32 {
    KeyKeyTestIsolation.setEnvironmentOverridesIfNeeded()
    runISO01()
    runPerm01(dataDir)
    runPerm02()
    runPerm03()
    runSQLiteTests(dataDir)
    runMig01(dataDir)
    runMig02()
    runMig03And04(dataDir)
    runEdge01()
    runEdge02()
    runEdge03()
    runEdge04()
    runEdge05(dataDir)

    print("\n=== KeyKeyM2DataPermissionTests Summary: \(gPassed) passed, \(gFailed) failed ===")
    return gFailed == 0 ? 0 : 1
}

@main
struct KeyKeyM2DataPermissionTestsMain {
    static func main() {
        let dataDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : KeyKeyPlistStore.resolveDataDir()
        exit(runAllTests(dataDir: dataDir))
    }
}
