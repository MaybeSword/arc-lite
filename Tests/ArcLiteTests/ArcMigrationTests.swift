import ArcLiteImport
import SQLite3
import XCTest
@testable import ArcLite

final class ArcMigrationTests: XCTestCase {
    func testDistinctIDsKeepDuplicateURLsAndSameNamedFolders() throws {
        let url = URL(string: "https://example.org/")!
        let nodes: [ArcImport.Node] = ["a", "b"].map { id in
            .folder("Work", [.tab(.init(title: id, url: url, arcID: id))], arcID: "folder-\(id)")
        }
        let root = Folder(name: "")
        XCTAssertEqual(ArcImport.merge(nodes, into: root, index: .init(root: root)), 2)
        root.folders[0].name = "Renamed"
        XCTAssertEqual(ArcImport.merge(nodes, into: root, index: .init(root: root)), 0)
        XCTAssertEqual(root.folders.map(\.name), ["Renamed", "Work"])
        XCTAssertEqual(root.tabs.compactMap(\.arcID), ["a", "b"])
        let tree = SavedState.savedTree(root) { t in
            .init(url: url.absoluteString, title: t.title, arcID: t.arcID)
        }
        let restored = Folder(name: "")
        SavedState.restoreTree(tree, into: restored) { saved in
            let tab = Tab(url: url, pinned: true)
            tab.arcID = saved.arcID
            return tab
        }
        XCTAssertEqual(ArcImport.merge(nodes, into: restored, index: .init(root: restored)), 0)
        XCTAssertEqual(restored.folders.count, 2)
    }

    func testTodayOrderAndReimportAfterClose() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ArcLiteImportTests/Fixtures/normal.json")
        let source = try XCTUnwrap(ArcImport.read(fixture, pinned: false, favorites: false).first)
        XCTAssertTrue(source.pinned.isEmpty)
        let target = Space(spec: source.spec)
        target.arcSpaceID = source.arcID
        target.spec.name = "Renamed"
        XCTAssertEqual(ArcImport.resolve([source], against: [target]).first?.spec.name, "Renamed")
        ArcImport.mergeToday(source.today, into: target, index: .init(root: target.root), imported: &target.importedToday)
        XCTAssertEqual(target.today.reversed().compactMap(\.arcID), ["T5", "T6"])
        target.today.removeAll()
        var saved = SavedState.SavedSpace(pinned: [], today: [], activeIndex: nil)
        saved.importedToday = target.importedToday
        saved.arcSpaceID = source.arcID
        let restored = try JSONDecoder().decode(SavedState.SavedSpace.self, from: JSONEncoder().encode(saved))
        XCTAssertEqual(restored.arcSpaceID, source.arcID)
        var seen = try XCTUnwrap(restored.importedToday)
        XCTAssertTrue(ArcImport.mergeToday(source.today, into: target, index: .init(root: target.root), imported: &seen).isEmpty)
    }

    func testHistoryReadAndIdempotentPruning() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let profile = dir.appendingPathComponent("User Data/Profile 1")
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        let file = profile.appendingPathComponent("History")
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(file.path, &db), SQLITE_OK)
        let sql = """
            CREATE TABLE urls(url TEXT, title TEXT, visit_count INTEGER, last_visit_time INTEGER);
            INSERT INTO urls VALUES ('https://a.example/', 'A', 4, 11644473601000000),
              ('https://b.example/', 'B', 5, 11644473603000000),
              ('file:///private', 'Private', 6, 11644473604000000);
            """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let original = try Data(contentsOf: file)
        let spaces = ArcImport.spaces(from: ArcSidebar(formatVersion: 1, spaces: [
            ArcSpace(id: "a", title: "A", profile: "custom:Profile 1"),
            ArcSpace(id: "b", title: "B", profile: "custom:../invalid")
        ]))
        let result = ArcHistory.read(sidebar: dir.appendingPathComponent("sidebar.json"), spaces: spaces, limit: 20)
        XCTAssertEqual(result.failed, 1)
        let rows = try XCTUnwrap(result.profiles["custom:Profile 1"])
        XCTAssertEqual(rows.map(\.title), ["B", "A"])
        XCTAssertEqual(rows.first?.lastVisit, Date(timeIntervalSince1970: 3))
        XCTAssertEqual(try Data(contentsOf: file), original)
        let store = HistoryStore(file: nil, maxEntries: 1)
        XCTAssertEqual(store.mergeImported(rows), 1)
        XCTAssertEqual(store.mergeImported(rows), 0)
        XCTAssertEqual(store.entries.first?.visits, 5)
    }
}
