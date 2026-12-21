import XCTest
@testable import ArcLite

final class FavoritesTests: XCTestCase {
    private func u(_ s: String) -> URL { URL(string: s)! }

    private func tmpFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("favorites-test-\(UUID().uuidString).json")
    }

    func testEmptyByDefault() {
        let store = FavoritesStore(file: tmpFile())
        XCTAssertEqual(store.favorites(for: "Personal"), [])
    }

    func testAddSkipsDuplicateURL() {
        let store = FavoritesStore(file: tmpFile())
        XCTAssertTrue(store.add(Favorite(title: "A", url: u("https://a.com")), to: "Personal"))
        XCTAssertFalse(store.add(Favorite(title: "A again", url: u("https://a.com")), to: "Personal"))
        XCTAssertEqual(store.favorites(for: "Personal").count, 1)
    }

    func testAddIsPerSpace() {
        let store = FavoritesStore(file: tmpFile())
        store.add(Favorite(title: "A", url: u("https://a.com")), to: "Personal")
        store.add(Favorite(title: "B", url: u("https://b.com")), to: "Work")
        XCTAssertEqual(store.favorites(for: "Personal").map(\.title), ["A"])
        XCTAssertEqual(store.favorites(for: "Work").map(\.title), ["B"])
    }

    func testRemove() {
        let store = FavoritesStore(file: tmpFile())
        store.add(Favorite(title: "A", url: u("https://a.com")), to: "Personal")
        let id = store.favorites(for: "Personal")[0].id
        store.remove(id, from: "Personal")
        XCTAssertEqual(store.favorites(for: "Personal"), [])
    }

    func testMoveReorders() {
        let store = FavoritesStore(file: tmpFile())
        store.add(Favorite(title: "A", url: u("https://a.com")), to: "Personal")
        store.add(Favorite(title: "B", url: u("https://b.com")), to: "Personal")
        store.add(Favorite(title: "C", url: u("https://c.com")), to: "Personal")
        let bID = store.favorites(for: "Personal")[1].id
        store.move(bID, to: 0, in: "Personal")
        XCTAssertEqual(store.favorites(for: "Personal").map(\.title), ["B", "A", "C"])
    }

    func testRenameSpaceMovesFavorites() {
        let store = FavoritesStore(file: tmpFile())
        store.add(Favorite(title: "A", url: u("https://a.com")), to: "Personal")
        store.renameSpace(from: "Personal", to: "Home")
        XCTAssertEqual(store.favorites(for: "Personal"), [])
        XCTAssertEqual(store.favorites(for: "Home").map(\.title), ["A"])
    }

    func testRenameSpaceNoOpWhenTargetTaken() {
        let store = FavoritesStore(file: tmpFile())
        store.add(Favorite(title: "A", url: u("https://a.com")), to: "Personal")
        store.add(Favorite(title: "B", url: u("https://b.com")), to: "Home")
        store.renameSpace(from: "Personal", to: "Home")
        XCTAssertEqual(store.favorites(for: "Personal").map(\.title), ["A"])
        XCTAssertEqual(store.favorites(for: "Home").map(\.title), ["B"])
    }

    func testPersistsAcrossInstances() {
        let file = tmpFile()
        defer { try? FileManager.default.removeItem(at: file) }
        FavoritesStore(file: file).add(Favorite(title: "A", url: u("https://a.com")), to: "Personal")
        let reloaded = FavoritesStore(file: file)
        XCTAssertEqual(reloaded.favorites(for: "Personal").map(\.title), ["A"])
    }

    func testImportArcFavoritesSkipsKnownIDsAndURLs() {
        let store = FavoritesStore(file: tmpFile())
        store.add(Favorite(title: "A", url: u("https://a.com"), arcID: "id-a"), to: "Personal")
        store.add(Favorite(title: "B no id", url: u("https://b.com")), to: "Personal")
        let imported: [ArcImport.PinnedTab] = [
            .init(title: "A dup by id", url: u("https://a.com/different"), arcID: "id-a"),
            .init(title: "B dup by url", url: u("https://b.com")),
            .init(title: "B imported", url: u("https://b.com"), arcID: "id-b"),
            .init(title: "C new", url: u("https://c.com"), arcID: "id-c"),
            .init(title: "C repeated", url: u("https://c.com")),
            .init(title: "C moved", url: u("https://c.com/new"), arcID: "id-c"),
        ]
        let added = store.importArcFavorites(imported, into: "Personal")
        XCTAssertEqual(added, 1)
        XCTAssertEqual(store.favorites(for: "Personal").map(\.title), ["A", "B no id", "C new"])
    }

    func testImportArcFavoritesIntoNewSpaceAddsAll() {
        let store = FavoritesStore(file: tmpFile())
        let imported: [ArcImport.PinnedTab] = [
            .init(title: "A", url: u("https://a.com")),
            .init(title: "B", url: u("https://b.com")),
        ]
        XCTAssertEqual(store.importArcFavorites(imported, into: "Personal"), 2)
        XCTAssertEqual(store.favorites(for: "Personal").map(\.title), ["A", "B"])
    }
}
