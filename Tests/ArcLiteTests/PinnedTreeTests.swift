import XCTest
@testable import ArcLite

/// Folder tree moves (drag and drop), folder editing and saving.
final class PinnedTreeTests: XCTestCase {
    private func tab(_ name: String, pinned: Bool = false) -> Tab {
        Tab(url: URL(string: "https://\(name).example/")!, title: name, pinned: pinned)
    }

    /// Space with pinned [a, F[b, G[c]], d] and Today [x, y] (shown newest first: y, x).
    private func sample() -> (Space, [String: Tab], Folder, Folder) {
        let s = Space(spec: SpaceSpec(name: "S", colorHex: nil, icon: "S"))
        var t: [String: Tab] = [:]
        for n in ["a", "b", "c", "d"] { t[n] = tab(n, pinned: true) }
        for n in ["x", "y"] { t[n] = tab(n) }
        let f = Folder(name: "F"), g = Folder(name: "G")
        g.items = [.tab(t["c"]!)]
        f.items = [.tab(t["b"]!), .folder(g)]
        s.root.items = [.tab(t["a"]!), .folder(f), .tab(t["d"]!)]
        s.today = [t["x"]!, t["y"]!]
        return (s, t, f, g)
    }

    private func titles(_ s: Space) -> [String] { s.pinned.map(\.title) }
    private func todayRows(_ s: Space) -> [String] { s.today.reversed().map(\.title) }

    func testFlattenAndDepth() {
        let (s, t, f, g) = sample()
        XCTAssertEqual(titles(s), ["a", "b", "c", "d"])
        XCTAssertEqual(s.depth(of: t["a"]!.id), 0)
        XCTAssertEqual(s.depth(of: t["b"]!.id), 1)
        XCTAssertEqual(s.depth(of: t["c"]!.id), 2)
        XCTAssertEqual(s.depth(of: g.id), 1)
        XCTAssertEqual(s.path(of: g), "F › G")
        XCTAssertEqual(s.root.folders.map(\.name), ["F", "G"])
        XCTAssertTrue(s.root.parent(of: g.id)?.folder === f)
    }

    func testReorderInSameFolderAccountsForRemovedItem() {
        let (s, t, _, _) = sample()
        // Drag a below d: the drop index (3) counts a itself.
        XCTAssertTrue(s.move(t["a"]!.id, to: .pinned(folder: nil, index: 3)))
        XCTAssertEqual(s.root.items.map(\.id), [s.root.items[0].id, t["d"]!.id, t["a"]!.id])
        XCTAssertEqual(titles(s), ["b", "c", "d", "a"])
        // And back to the top.
        XCTAssertTrue(s.move(t["a"]!.id, to: .pinned(folder: nil, index: 0)))
        XCTAssertEqual(titles(s), ["a", "b", "c", "d"])
    }

    func testMoveIntoAndOutOfFolders() {
        let (s, t, f, g) = sample()
        XCTAssertTrue(s.move(t["d"]!.id, to: .pinned(folder: g.id, index: 0)))
        XCTAssertEqual(g.tabs.map(\.title), ["d", "c"])
        XCTAssertTrue(s.move(t["c"]!.id, to: .pinned(folder: nil, index: 0)))
        XCTAssertEqual(titles(s), ["c", "a", "b", "d"])
        XCTAssertEqual(s.depth(of: t["c"]!.id), 0)
        XCTAssertTrue(f.items.contains { $0.id == g.id })
    }

    func testFolderCannotMoveIntoItselfOrToday() {
        let (s, _, f, g) = sample()
        XCTAssertFalse(s.move(f.id, to: .pinned(folder: f.id, index: 0)))
        XCTAssertFalse(s.move(f.id, to: .pinned(folder: g.id, index: 0)), "not into its own child")
        XCTAssertFalse(s.move(f.id, to: .today(index: 0)))
        XCTAssertEqual(titles(s), ["a", "b", "c", "d"], "nothing changed")
        // A folder can move as a whole, with what it holds.
        XCTAssertTrue(s.move(g.id, to: .pinned(folder: nil, index: 0)))
        XCTAssertEqual(titles(s), ["c", "a", "b", "d"])
    }

    func testDragTodayToPinnedPinsAndBack() {
        let (s, t, f, _) = sample()
        let y = t["y"]!
        XCTAssertTrue(s.move(y.id, to: .pinned(folder: f.id, index: 1)))
        XCTAssertTrue(y.pinned)
        XCTAssertEqual(y.pinnedURL, y.url)
        XCTAssertEqual(f.items.count, 3)
        XCTAssertEqual(todayRows(s), ["x"])
        XCTAssertTrue(s.move(y.id, to: .today(index: 1)))
        XCTAssertFalse(y.pinned)
        XCTAssertNil(y.pinnedURL)
        XCTAssertEqual(todayRows(s), ["x", "y"])
    }

    func testReorderTodayRows() {
        let (s, t, _, _) = sample()
        XCTAssertEqual(todayRows(s), ["y", "x"])
        // Drag y (row 0) below x: the drop row (2) counts y itself.
        XCTAssertTrue(s.move(t["y"]!.id, to: .today(index: 2)))
        XCTAssertEqual(todayRows(s), ["x", "y"])
        XCTAssertTrue(s.move(t["y"]!.id, to: .today(index: 0)))
        XCTAssertEqual(todayRows(s), ["y", "x"])
    }

    func testNewFolderHoldingATabTakesItsPlace() {
        let (s, t, f, _) = sample()
        let n = s.newFolder(named: s.unusedFolderName(in: f.id), holding: t["b"]!.id)
        XCTAssertEqual(n.name, "New Folder")
        XCTAssertTrue(s.root.parent(of: n.id)?.folder === f)
        XCTAssertEqual(f.items.first?.id, n.id)
        XCTAssertEqual(n.tabs.map(\.title), ["b"])
        // A Today tab moved into a new folder is pinned.
        let m = s.newFolder(named: s.unusedFolderName(), holding: t["x"]!.id)
        XCTAssertTrue(t["x"]!.pinned)
        XCTAssertEqual(m.tabs.map(\.title), ["x"])
        XCTAssertEqual(s.unusedFolderName(), "New Folder 2", "names stay unique per level")
    }

    func testDeleteFolderKeepsItsItems() {
        let (s, _, f, g) = sample()
        s.removeFolderKeepingItems(f.id)
        XCTAssertEqual(titles(s), ["a", "b", "c", "d"])
        XCTAssertTrue(s.root.items.contains { $0.id == g.id })
        XCTAssertNil(s.root.folder(f.id))
    }

    func testDeleteFolderAndTabsRemovesEverythingInside() {
        let (s, _, f, g) = sample()
        XCTAssertEqual(f.tabs.map(\.title), ["b", "c"])
        _ = s.detach(f.id)
        XCTAssertEqual(titles(s), ["a", "d"])
        XCTAssertNil(s.root.folder(f.id))
        XCTAssertNil(s.root.folder(g.id), "nested folders go too")
        XCTAssertEqual(todayRows(s), ["y", "x"], "Today tabs are untouched")
    }

    func testSavedTreeRoundTripKeepsEmptyAndCollapsedFolders() throws {
        let (s, _, f, _) = sample()
        f.collapsed = true
        let empty = Folder(name: "Empty")
        s.root.items.append(.folder(empty))
        func st(_ t: Tab) -> SavedState.SavedTab { .init(url: t.url!.absoluteString, title: t.title, pinnedURL: t.pinnedURL?.absoluteString, lastActive: nil, folder: nil) }
        let tree = SavedState.savedTree(s.root, saveTab: st)
        let data = try JSONEncoder().encode(tree)
        let back = try JSONDecoder().decode([SavedState.SavedNode].self, from: data)
        let root = Folder(name: "")
        SavedState.restoreTree(back, into: root) { Tab(url: URL(string: $0.url), title: $0.title, pinned: true) }
        XCTAssertEqual(root.tabs.map(\.title), ["a", "b", "c", "d"])
        XCTAssertEqual(root.folders.map(\.name), ["F", "G", "Empty"])
        XCTAssertEqual(root.child(named: "F")?.collapsed, true)
        XCTAssertEqual(root.child(named: "Empty")?.items.count, 0)
    }

    func testOldFlatStateBecomesNestedFolders() {
        let flat: [SavedState.SavedTab] = [
            .init(url: "https://a.example/", title: "a", pinnedURL: nil, lastActive: nil, folder: nil),
            .init(url: "https://b.example/", title: "b", pinnedURL: nil, lastActive: nil, folder: "Outer"),
            .init(url: "https://c.example/", title: "c", pinnedURL: nil, lastActive: nil, folder: "Outer / Inner"),
            .init(url: "https://d.example/", title: "d", pinnedURL: nil, lastActive: nil, folder: "Outer"),
        ]
        let root = Folder(name: "")
        SavedState.restoreFlat(flat, into: root) { Tab(url: URL(string: $0.url), title: $0.title, pinned: true) }
        XCTAssertEqual(root.tabs.map(\.title), ["a", "b", "c", "d"])
        XCTAssertEqual(root.child(named: "Outer")?.child(named: "Inner")?.tabs.map(\.title), ["c"])
        XCTAssertEqual(root.folders.count, 2)
    }
}
