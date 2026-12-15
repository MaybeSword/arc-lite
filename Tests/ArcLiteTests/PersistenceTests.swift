import XCTest
@testable import ArcLite

/// Session, history and archive files: backups, fallbacks, migration and store ids.
final class PersistenceTests: XCTestCase {
    private var dir: URL!
    private var savedOverride: URL?
    private var file: URL { dir.appendingPathComponent("state.json") }
    private var bak: URL { SafeFile.backupURL(file) }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("arclite-persist-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        savedOverride = ConfigManager.overridePath
        ConfigManager.overridePath = dir.appendingPathComponent("config")
    }

    override func tearDownWithError() throws {
        ConfigManager.overridePath = savedOverride
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        try? FileManager.default.removeItem(at: dir)
    }

    private func state(_ space: String, url: String) -> SavedState {
        var s = SavedState()
        s.spaces[space] = .init(pinned: [], today: [.init(url: url, title: "T", pinnedURL: nil, lastActive: nil, folder: nil)], activeIndex: 0)
        s.activeSpace = space
        return s
    }

    private func copies(_ suffix: String) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("state.json.\(suffix)") }
    }

    func testSaveKeepsBackupOfPreviousFile() throws {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertTrue(state("A", url: "https://one.example/").save(to: file, now: t0))
        XCTAssertFalse(FileManager.default.fileExists(atPath: bak.path), "nothing to back up on the first save")
        XCTAssertTrue(state("A", url: "https://two.example/").save(to: file, now: t0.addingTimeInterval(1)))
        let (b, _) = SavedState.load(from: bak)
        XCTAssertEqual(b.spaces["A"]?.today.first?.url, "https://one.example/")
        // Within the backup interval the backup stays as it was.
        state("A", url: "https://three.example/").save(to: file, now: t0.addingTimeInterval(2))
        XCTAssertEqual(SavedState.load(from: bak).state.spaces["A"]?.today.first?.url, "https://one.example/")
    }

    func testCorruptFileFallsBackToBackup() throws {
        state("Work", url: "https://good.example/").save(to: file)
        state("Work", url: "https://newer.example/").save(to: file, backupEvery: 0)
        let junk = Data("{\"spaces\": {\"Work\": {\"today\": [".utf8)
        try junk.write(to: file)
        let (s, copy) = SavedState.load(from: file)
        XCTAssertTrue(s.restoredFromBackup)
        XCTAssertEqual(s.spaces["Work"]?.today.first?.url, "https://good.example/")
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(copy)), junk, "the damaged file is kept")
        // Saving the restored session never puts the damaged file into the backup.
        s.save(to: file, backupEvery: 0)
        XCTAssertEqual(SavedState.load(from: bak).state.spaces["Work"]?.today.first?.url, "https://good.example/")
        XCTAssertFalse(SavedState.load(from: file).state.spaces.isEmpty)
    }

    func testCorruptBackupIsNeverRotatedIn() throws {
        state("A", url: "https://good.example/").save(to: file)
        state("A", url: "https://good2.example/").save(to: file, backupEvery: 0)
        try Data("garbage".utf8).write(to: file)
        state("A", url: "https://after.example/").save(to: file, backupEvery: 0)
        XCTAssertEqual(SavedState.load(from: bak).state.spaces["A"]?.today.first?.url, "https://good.example/")
    }

    func testMissingFileRestoresFromBackup() throws {
        state("A", url: "https://a.example/").save(to: file)
        state("A", url: "https://b.example/").save(to: file, backupEvery: 0)
        try FileManager.default.removeItem(at: file)
        let (s, copy) = SavedState.load(from: file)
        XCTAssertNil(copy)
        XCTAssertTrue(s.restoredFromBackup)
        XCTAssertEqual(s.spaces["A"]?.today.first?.url, "https://a.example/")
    }

    func testCorruptWithoutBackupIsEmptyButKept() throws {
        try Data("not json".utf8).write(to: file)
        let (s, copy) = SavedState.load(from: file)
        XCTAssertTrue(s.spaces.isEmpty)
        XCTAssertFalse(s.restoredFromBackup)
        XCTAssertNotNil(copy)
        XCTAssertEqual(try copies("unreadable").count, 1)
    }

    func testNewerFormatIsLoadedAndCopiedAside() throws {
        try Data(#"{"version": 99, "spaces": {"A": {"today": [{"url": "https://a.example/", "title": "A"}]}}, "future": [1]}"#.utf8).write(to: file)
        let (s, copy) = SavedState.load(from: file)
        XCTAssertNil(copy)
        XCTAssertEqual(s.spaces["A"]?.today.count, 1, "a newer file is read, not emptied")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.appendingPathExtension("v99").path))
    }

    func testOlderFormatMigratesStoreIDsFromNames() throws {
        try Data(#"{"spaces": {"Work": {"pinned": []}}, "activeSpace": "Work"}"#.utf8).write(to: file)
        var s = SavedState.load(from: file).state
        XCTAssertEqual(s.version, 1)
        XCTAssertTrue(s.storeIDs.isEmpty)
        let legacy = SpaceSpec(name: "Work", colorHex: nil, icon: "").dataStoreID
        XCTAssertEqual(s.storeID(for: "Work"), legacy, "existing Spaces keep their cookies")
        s.save(to: file)
        let back = SavedState.load(from: file).state
        XCTAssertEqual(back.version, SavedState.formatVersion)
        XCTAssertEqual(back.storeIDs["Work"], legacy)
    }

    func testRenameKeepsStoreIDAndTabs() {
        var s = state("Work", url: "https://mail.example/")
        let id = s.storeID(for: "Work")
        s.spaceOrder = ["Home", "Work"]
        s.windows = [.init(frame: "{{0, 0}, {800, 600}}", space: "Work", selected: 0)]
        s.renameSpace(from: "Work", to: "Job")
        XCTAssertEqual(s.storeID(for: "Job"), id)
        XCTAssertNil(s.storeIDs["Work"])
        XCTAssertEqual(s.spaces["Job"]?.today.first?.url, "https://mail.example/")
        XCTAssertNil(s.spaces["Work"])
        XCTAssertEqual(s.activeSpace, "Job")
        XCTAssertEqual(s.spaceOrder, ["Home", "Job"])
        XCTAssertEqual(s.windows.first?.space, "Job")
        XCTAssertNotEqual(id, SpaceSpec(name: "Job", colorHex: nil, icon: "").dataStoreID)
    }

    func testNameReuseDoesNotShareStore() {
        var s = state("Work", url: "https://work.example/")
        let original = s.storeID(for: "Work")
        XCTAssertTrue(s.renameSpace(from: "Work", to: "Job"))
        let replacement = s.storeID(for: "Work")
        XCTAssertNotEqual(replacement, original)
        XCTAssertTrue(s.save(to: file))
        var restored = SavedState.load(from: file).state
        XCTAssertEqual(restored.storeID(for: "Job"), original)
        XCTAssertEqual(restored.storeID(for: "Work"), replacement)
    }

    func testRenameRejectsPreviouslySavedDestination() {
        var s = state("School", url: "https://school.example/")
        let original = s.storeID(for: "Work")
        XCTAssertFalse(s.renameSpace(from: "Work", to: "School"))
        XCTAssertEqual(s.spaces["School"]?.today.first?.url, "https://school.example/")
        XCTAssertEqual(s.storeID(for: "Work"), original)
        XCTAssertFalse(s.renameSpace(from: "School", to: "Work"))
        XCTAssertNotNil(s.spaces["School"])
    }

    func testConfigOverridesInSameFolderAreIndependent() {
        let first = SavedState.directory
        var s = SavedState()
        let firstStore = s.storeID(for: "Work")
        XCTAssertTrue(s.save())
        ConfigManager.overridePath = dir.appendingPathComponent("another-config")
        XCTAssertNotEqual(first, SavedState.directory)
        var other = SavedState.load()
        XCTAssertNotEqual(firstStore, other.storeID(for: "Work"))
    }

    func testClearDrainsQueuedWritesAndRemovesBackup() throws {
        let hf = dir.appendingPathComponent("history.json")
        let af = dir.appendingPathComponent("archive.json")
        let h = HistoryStore(file: hf)
        let a = ArchiveStore(file: af)
        let url = URL(string: "https://clear.example/")!
        h.record(url: url, title: "Example", space: "Space")
        h.saveNow(sync: true)
        h.saveNow()
        a.add(url: url, title: "Example", space: "Space", auto: false)
        a.save()
        XCTAssertTrue(h.clear())
        XCTAssertTrue(a.clear())
        for f in [hf, af] {
            XCTAssertEqual(try Data(contentsOf: f), Data("[]".utf8))
            XCTAssertFalse(FileManager.default.fileExists(atPath: SafeFile.backupURL(f).path))
            try FileManager.default.removeItem(at: f)
        }
        XCTAssertTrue(HistoryStore(file: hf).entries.isEmpty)
        XCTAssertTrue(ArchiveStore(file: af).tabs.isEmpty)
    }

    func testFailedAutoArchiveDoesNotConsumeTab() {
        let a = ArchiveStore(file: dir.appendingPathComponent("missing/archive.json"))
        XCTAssertFalse(a.add(url: URL(string: "https://example.com")!, title: "A", space: "S", auto: true))
        XCTAssertTrue(a.tabs.isEmpty)
    }

    func testDetectRename() {
        XCTAssertEqual(SavedState.detectRename(old: ["A", "Work"], new: ["A", "Job"])?.to, "Job")
        XCTAssertEqual(SavedState.detectRename(old: ["A", "Work"], new: ["A", "Job"])?.from, "Work")
        XCTAssertNil(SavedState.detectRename(old: ["A", "B"], new: ["A", "B"]))
        XCTAssertNil(SavedState.detectRename(old: ["A"], new: ["A", "B"]), "an added Space is not a rename")
        XCTAssertNil(SavedState.detectRename(old: ["A", "B"], new: ["A"]), "a removed Space is not a rename")
        XCTAssertNil(SavedState.detectRename(old: ["A", "B"], new: ["C", "D"]))
        XCTAssertNil(SavedState.detectRename(old: [], new: ["A"]))
    }

    func testWindowSelectionSurvivesTabReordering() {
        let a = UUID(), b = UUID(), c = UUID()
        var w = SavedState.SavedWindow(frame: "", space: "Work", selected: 1, selectedID: b)
        XCTAssertEqual(w.selection(in: [b, c]), b)
        XCTAssertNil(w.selection(in: [a, c]))
        w.selectedID = nil
        XCTAssertEqual(w.selection(in: [a, b, c]), b)
        w.selected = nil
        XCTAssertNil(w.selection(in: [a, b, c]))
    }

    func testWindowsRoundTrip() {
        var s = SavedState()
        s.windows = [.init(frame: "{{10, 20}, {1000, 700}}", space: "A", selected: 2), .init(frame: "{{0, 0}, {800, 600}}", space: nil, selected: nil)]
        s.save(to: file)
        XCTAssertEqual(SavedState.load(from: file).state.windows, s.windows)
    }

    func testDamagedPinnedTreeFallsBackToFlatList() {
        let tab = SavedState.SavedTab(url: "https://a.example/", title: "A", pinnedURL: nil, lastActive: nil, folder: nil)
        let good = SavedState.SavedSpace(pinned: [tab], today: [], activeIndex: nil, pinnedTree: [.init(tab: tab)])
        XCTAssertNotNil(good.usableTree)
        let emptyNode = SavedState.SavedSpace(pinned: [tab], today: [], activeIndex: nil, pinnedTree: [.init()])
        XCTAssertNil(emptyNode.usableTree)
        let missing = SavedState.SavedSpace(pinned: [tab, tab], today: [], activeIndex: nil, pinnedTree: [.init(tab: tab)])
        XCTAssertNil(missing.usableTree, "a tree with fewer tabs than the flat list is not trusted")
        let nested = SavedState.SavedSpace(pinned: [tab], today: [], activeIndex: nil,
                                           pinnedTree: [.init(folder: "F", children: [.init(tab: tab)]), .init(folder: "Empty")])
        XCTAssertNotNil(nested.usableTree)
    }

    func testSaveFailureIsReported() throws {
        let ro = dir.appendingPathComponent("ro")
        try FileManager.default.createDirectory(at: ro, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: ro.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ro.path) }
        XCTAssertFalse(SavedState().save(to: ro.appendingPathComponent("state.json")))
    }

    // MARK: History and archive

    func testUnreadableHistoryIsKeptAndBackupUsed() throws {
        let h = dir.appendingPathComponent("history.json")
        let store = HistoryStore(file: h)
        store.record(url: URL(string: "https://a.example/")!, title: "A", space: "S")
        store.saveNow(sync: true)
        store.record(url: URL(string: "https://b.example/")!, title: "B", space: "S")
        // Make the backup now, then damage the file.
        SafeFile.rotateBackup(h, now: Date(), every: 0) { _ in true }
        try Data("[{\"url\": 1".utf8).write(to: h)
        let reloaded = HistoryStore(file: h)
        XCTAssertEqual(reloaded.entries.map(\.url), ["https://a.example/"], "restored from history.json.bak")
        let kept = try FileManager.default.contentsOfDirectory(atPath: dir.path).filter { $0.hasPrefix("history.json.unreadable") }
        XCTAssertEqual(kept.count, 1)
    }

    func testHistoryOffKeepsEntries() {
        let store = HistoryStore(file: nil)
        store.record(url: URL(string: "https://a.example/")!, title: "A", space: "S")
        store.recording = false
        store.updateTitle(url: URL(string: "https://a.example/")!, space: "S", title: "Private")
        XCTAssertEqual(store.entries.first?.title, "A")
        store.prune()
        store.record(url: URL(string: "https://b.example/")!, title: "B", space: "S")
        XCTAssertEqual(store.entries.map(\.url), ["https://a.example/"])
        store.clear()
        XCTAssertTrue(store.entries.isEmpty, "Clear History still clears")
    }

    func testHistoryAndArchiveFollowRename() {
        let h = HistoryStore(file: nil)
        h.record(url: URL(string: "https://a.example/")!, title: "A", space: "Work")
        h.record(url: URL(string: "https://a.example/")!, title: "A", space: "Job")
        h.renameSpace(from: "Work", to: "Job")
        XCTAssertEqual(h.entries.count, 1)
        XCTAssertEqual(h.entries.first?.visits, 2)
        XCTAssertEqual(h.search("a.example", limit: 5).first?.space, "Job")
        let a = ArchiveStore(file: nil)
        a.add(url: URL(string: "https://x.example/")!, title: "X", space: "Work", auto: true)
        a.renameSpace(from: "Work", to: "Job")
        XCTAssertEqual(a.tabs.first?.space, "Job")
    }

    func testArchiveReportsWhenItDidNotKeepATab() {
        let a = ArchiveStore(file: nil, maxEntries: 0)
        XCTAssertFalse(a.add(url: URL(string: "https://x.example/")!, title: "X", space: "S", auto: true))
        let b = ArchiveStore(file: nil)
        XCTAssertFalse(b.add(url: URL(string: "about:blank")!, title: "", space: "S", auto: true))
        XCTAssertTrue(b.add(url: URL(string: "https://x.example/")!, title: "X", space: "S", auto: true))
    }

    // MARK: Lifecycle and tracking

    func testUnsavedInputIsNeverDiscardedOrArchived() {
        let now = Date()
        let p = TabLifecycle.Policy(freezeAfter: 60, discardAfter: 120, archiveAfter: 600)
        let t = TabLifecycle.TabInfo(lastActive: now.addingTimeInterval(-10_000), unsavedInput: true)
        XCTAssertEqual(TabLifecycle.action(for: t, now: now, policy: p), .none)
        XCTAssertTrue(TabLifecycle.pressureVictims([t], level: .critical, policy: p).isEmpty)
    }

    func testDirtyMessageParsing() {
        XCTAssertEqual(MediaTracker.parseDirty(["id": "f", "dirty": true])?.1, true)
        XCTAssertNil(MediaTracker.parseDirty(["id": "f", "playing": true]))
        XCTAssertNil(MediaTracker.parse(["id": "f", "dirty": true]), "a dirty report is not a media report")
    }

    func testLeakWatchReportsOnlyLiveObjects() {
        var reported: [String] = []
        let alive = NSObject()
        var gone: NSObject? = NSObject()
        LeakWatch.watch(alive, what: "alive", after: 0.05) { reported.append($0) }
        LeakWatch.watch(gone, what: "gone", after: 0.05) { reported.append($0) }
        gone = nil
        let e = expectation(description: "timers")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { e.fulfill() }
        wait(for: [e], timeout: 2)
        XCTAssertEqual(reported, ["alive"])
        withExtendedLifetime(alive) {}
    }
}
