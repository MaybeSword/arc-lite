import XCTest
@testable import ArcLite

final class SavedStateTests: XCTestCase {
    private var dir: URL!
    private var savedOverride: URL?

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("arclite-state-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Log lines go next to this config, not to the real log.
        savedOverride = ConfigManager.overridePath
        ConfigManager.overridePath = dir.appendingPathComponent("config")
    }

    override func tearDownWithError() throws {
        ConfigManager.overridePath = savedOverride
        try? FileManager.default.removeItem(at: dir)
    }

    func testMissingFileIsEmptyWithoutBackup() {
        let (s, backup) = SavedState.load(from: dir.appendingPathComponent("state.json"))
        XCTAssertTrue(s.spaces.isEmpty)
        XCTAssertNil(backup)
    }

    func testRoundTrip() {
        let file = dir.appendingPathComponent("state.json")
        var s = SavedState()
        s.spaces["Work"] = .init(pinned: [.init(url: "https://a.example/", title: "A", pinnedURL: "https://a.example/", lastActive: nil, folder: "F")],
                                 today: [], activeIndex: 0)
        s.activeSpace = "Work"
        s.save(to: file)
        let (back, backup) = SavedState.load(from: file)
        XCTAssertNil(backup)
        XCTAssertEqual(back.activeSpace, "Work")
        XCTAssertEqual(back.spaces["Work"]?.pinned.first?.folder, "F")
    }

    /// A state.json that cannot be decoded is copied aside before the next save replaces it.
    func testUnreadableFileIsBackedUpBeforeOverwrite() throws {
        let file = dir.appendingPathComponent("state.json")
        let junk = Data("{\"spaces\": {\"Work\": {\"pinned\": [".utf8)
        try junk.write(to: file)
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let (s, backup) = SavedState.load(from: file, now: now)
        XCTAssertTrue(s.spaces.isEmpty)
        let b = try XCTUnwrap(backup)
        XCTAssertEqual(try Data(contentsOf: b), junk)
        s.save(to: file)
        XCTAssertEqual(try Data(contentsOf: b), junk, "the backup survives the save")

        // A second failure in the same second does not overwrite the first backup.
        try junk.write(to: file)
        let (_, second) = SavedState.load(from: file, now: now)
        XCTAssertNotNil(second)
        XCTAssertNotEqual(second, b)
    }

    /// A state.json that can be neither read nor copied is never saved over.
    func testUnreadableAndUncopyableFileIsNeverOverwritten() throws {
        let file = dir.appendingPathComponent("state.json")
        let original = Data("{\"spaces\": {}}".utf8)
        try original.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        let (s, backup) = SavedState.load(from: file)
        XCTAssertNil(backup)
        XCTAssertTrue(s.saveBlocked)
        var changed = s
        changed.activeSpace = "Work"
        changed.save(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        XCTAssertEqual(try Data(contentsOf: file), original, "the unreadable session is left as it was")
    }

    func testMissingKeysLoadWithDefaults() throws {
        let file = dir.appendingPathComponent("state.json")
        try Data(#"{"spaces": {"Home": {"today": [{"url": "https://a.example/", "title": "A"}]}}, "activeSpace": "Home"}"#.utf8).write(to: file)
        let (s, backup) = SavedState.load(from: file)
        XCTAssertNil(backup, "not treated as unreadable")
        XCTAssertEqual(s.activeSpace, "Home")
        XCTAssertEqual(s.spaces["Home"]?.today.count, 1)
        XCTAssertEqual(s.spaces["Home"]?.pinned.count, 0)
        XCTAssertTrue(s.extraSpaces.isEmpty)
    }

    func testSaveBlockedIsNotWritten() throws {
        let file = dir.appendingPathComponent("state.json")
        var s = SavedState(); s.activeSpace = "A"
        s.save(to: file)
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(text.contains("saveBlocked"))
        XCTAssertEqual(SavedState.load(from: file).state.activeSpace, "A")
    }

    func testConfigRunGetsItsOwnSharedStore() {
        ConfigManager.overridePath = nil
        XCTAssertNil(SpaceSpec.sharedStoreID, "the real profile uses the default store")
        ConfigManager.overridePath = dir.appendingPathComponent("config")
        let a = SpaceSpec.sharedStoreID
        XCTAssertNotNil(a)
        XCTAssertNotEqual(a, SpaceSpec(name: "Personal", colorHex: nil, emoji: "P").dataStoreID)
        ConfigManager.overridePath = dir.appendingPathComponent("other/config")
        XCTAssertNotEqual(a, SpaceSpec.sharedStoreID)
    }
}
