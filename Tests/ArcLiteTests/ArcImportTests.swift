import ArcLiteImport
import XCTest
@testable import ArcLite

/// The app-side adapter: ArcLiteImport tree -> Spaces and pinned tabs.
final class ArcImportTests: XCTestCase {
    private func fixture(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ArcLiteImportTests/Fixtures/\(name).json")
    }

    private func u(_ s: String) -> URL { URL(string: s)! }

    /// Imports into a fresh model of Spaces, like BrowserController.importArc. Returns tabs added.
    @discardableResult
    private func apply(_ imported: [ArcImport.ImportedSpace], to model: inout [String: Folder]) -> (spaces: Int, tabs: Int) {
        let new = ArcImport.newSpaces(imported, existing: Set(model.keys))
        for s in new { model[s.name] = Folder(name: "") }
        var added = 0
        for sp in imported {
            let root = model[sp.spec.name]!
            var have = Set(root.tabs.compactMap(\.pinnedURL))
            added += ArcImport.merge(sp.pinned, into: root, pinnedURLs: &have)
        }
        return (new.count, added)
    }

    func testNormalFixtureMapping() throws {
        let sp = try ArcImport.read(fixture("normal"))
        XCTAssertEqual(sp.map(\.spec.name), ["Personal", "Work"])
        XCTAssertEqual(sp[0].spec.colorHex, "#FF8000")
        XCTAssertEqual(sp[0].spec.icon, "house", "Arc emoji map to the icon set")
        XCTAssertNotNil(sp[0].spec.color, "Arc color must parse as an ArcLite color")
        XCTAssertNil(sp[1].spec.colorHex, "no Arc color means auto")
        XCTAssertEqual(sp[1].spec.icon, "briefcase")
        XCTAssertEqual(Array(sp[0].pinned.dropFirst()), [
            .tab(.init(title: "Docs", url: u("https://example.com/docs"))),
            .folder("Folder A", [.tab(.init(title: "Saved A1", url: u("https://example.com/a1"))),
                                 .tab(.init(title: "A2", url: u("https://example.com/a2")))]),
            .tab(.init(title: "Home", url: u("https://example.org/"))),
        ])
        // Unpinned (Today) tabs are not imported; everything pinned and every favourite is.
        let sidebar = try ArcImporter.read(contentsOf: fixture("normal"))
        XCTAssertEqual(sidebar.spaces[0].unpinnedTabCount, 2)
        let favURLs = Set(sidebar.favoritesByProfile.values.joined().flatMap(\.flattenedTabs).map(\.url))
        let pinnedURLs = Set(sidebar.spaces.flatMap(\.flattenedPinnedTabs).map(\.url))
        XCTAssertEqual(Set(sp.flatMap(\.tabs).map(\.url)), pinnedURLs.union(favURLs))
    }

    func testFavoritesGoToFirstSpaceOfEachProfileOnce() throws {
        let sidebar = try ArcImporter.read(contentsOf: fixture("normal"))
        let sp = ArcImport.spaces(from: sidebar)
        var seen = Set<String>()
        for (arc, imported) in zip(sidebar.spaces, sp) {
            let first = seen.insert(arc.profile ?? "default").inserted && !arc.favorites.isEmpty
            guard case .folder(let name, let items)? = imported.pinned.first, name == "Favorites" else {
                XCTAssertFalse(first, "\(arc.title) should start with Favorites"); continue
            }
            XCTAssertTrue(first, "\(arc.title) got favourites a second time")
            XCTAssertEqual(items.flatMap(ArcImport.tabs).map(\.url), arc.favorites.flatMap(\.flattenedTabs).map(\.url))
        }
        // Two Spaces sharing a profile get the folder once.
        let shared = ArcSidebar(formatVersion: 1, spaces: [
            ArcSpace(id: "a", title: "A", profile: "default", favorites: [.tab(ArcTab(title: "M", url: u("https://m.example")))]),
            ArcSpace(id: "b", title: "B", profile: "default", favorites: [.tab(ArcTab(title: "M", url: u("https://m.example")))]),
        ])
        XCTAssertEqual(ArcImport.spaces(from: shared).map(\.tabs.count), [1, 0])
    }

    /// The owner's real file: Favorites only in the default profile, every Space on a custom profile.
    func testFavoritesOfAProfileWithNoSpaceAreImported() {
        let fav = ArcNode.tab(ArcTab(title: "Mail", url: u("https://mail.example")))
        let other = ArcNode.tab(ArcTab(title: "Chat", url: u("https://chat.example")))
        let s = ArcSidebar(formatVersion: 1, spaces: [
            ArcSpace(id: "a", title: "A", profile: "custom:Profile 1", pinned: [.tab(ArcTab(title: "P", url: u("https://p.example")))]),
            ArcSpace(id: "b", title: "B", profile: "custom:Profile 2"),
        ], favoritesByProfile: ["default": [fav], "custom:Profile 1": [], "custom:Profile 9": [other]])
        let sp = ArcImport.spaces(from: s)
        XCTAssertEqual(sp[0].pinned.prefix(2), [.folder("Favorites", [.tab(.init(title: "Mail", url: u("https://mail.example")))]),
                                               .folder("Favorites (Profile 9)", [.tab(.init(title: "Chat", url: u("https://chat.example")))])])
        XCTAssertEqual(sp[1].pinned, [])
        var model: [String: Folder] = [:]
        XCTAssertEqual(apply(sp, to: &model).tabs, 3)
        XCTAssertEqual(apply(ArcImport.spaces(from: s), to: &model).tabs, 0, "reimport adds nothing")
        XCTAssertEqual(model["A"]?.folders.count, 2)
    }

    func testNestedFoldersKeepTheirTree() throws {
        let sp = try ArcImport.read(fixture("nested"))
        var model: [String: Folder] = [:]
        apply(sp, to: &model)
        let root = try XCTUnwrap(model[sp[0].spec.name])
        XCTAssertEqual(root.tabs.map(\.title), ["L1", "L3a", "L3b", "Top"])
        let l1 = try XCTUnwrap(root.child(named: "Level 1"))
        let l3 = try XCTUnwrap(l1.child(named: "Level 2")?.child(named: "Level 3"))
        XCTAssertEqual(l3.tabs.map(\.title), ["L3a", "L3b"])
        XCTAssertEqual(root.folders.map(\.name), ["Level 1", "Level 2", "Level 3", "Empty Folder"], "the empty Arc folder is kept")
    }

    func testEmptyArcFoldersAreKept() {
        let s = ArcSidebar(formatVersion: 1, spaces: [
            ArcSpace(id: "a", title: "S", pinned: [.folder(ArcFolder(title: "Empty", children: [
                .folder(ArcFolder(title: "Inner", children: [])),
            ]))]),
        ])
        var model: [String: Folder] = [:]
        apply(ArcImport.spaces(from: s), to: &model)
        let root = model["S"]!
        XCTAssertNotNil(root.child(named: "Empty")?.child(named: "Inner"))
        let again = apply(ArcImport.spaces(from: s), to: &model)
        XCTAssertEqual(again.tabs, 0)
        XCTAssertEqual(root.folders.count, 2, "a second import adds no folders")
    }

    func testMissingEmojiFallsBackToFirstLetter() {
        let s = ArcSidebar(formatVersion: 1, spaces: [ArcSpace(id: "a", title: "Reading")])
        XCTAssertEqual(ArcImport.spaces(from: s)[0].spec.icon, "R")
    }

    func testSpaceIconResolution() {
        XCTAssertEqual(SpaceIcon.resolve("Flask", name: "Lab"), "flask", "icon names are case-insensitive")
        XCTAssertEqual(SpaceIcon.resolve("\u{2764}\u{FE0F}", name: "Love"), "heart", "variation selector ignored")
        XCTAssertEqual(SpaceIcon.resolve("\u{1F984}", name: "unicorns"), "U", "unknown emoji become the first letter")
        XCTAssertEqual(SpaceIcon.resolve("z", name: "Work"), "Z")
        XCTAssertEqual(SpaceIcon.resolve("", name: "work"), "W")
    }

    func testSavedSpaceKeepsOldKey() throws {
        let old = #"{"name":"Lab","colorHex":null,"emoji":"\ud83d\udd2c"}"#
        let spec = try JSONDecoder().decode(SpaceSpec.self, from: Data(old.utf8))
        XCTAssertEqual(spec.icon, "flask")
        let again = String(data: try JSONEncoder().encode(spec), encoding: .utf8)!
        XCTAssertTrue(again.contains(#""emoji":"flask""#), again)
    }

    func testDuplicateSpaceTitlesStaySeparate() {
        let tab = ArcNode.tab(ArcTab(title: "x", url: URL(string: "https://x.test/")!))
        let s = ArcSidebar(formatVersion: 1, spaces: [
            ArcSpace(id: "a", title: "Work", pinned: [tab]), ArcSpace(id: "b", title: "Work", pinned: [tab]),
            ArcSpace(id: "c", title: "Work 2"), ArcSpace(id: "d", title: "Work"),
        ])
        XCTAssertEqual(ArcImport.spaces(from: s).map(\.spec.name), ["Work", "Work 2", "Work 2 2", "Work 3"])
    }

    func testImportTwiceAddsNothing() throws {
        for name in ["normal", "nested", "missing-fields", "empty-space"] {
            let sp = try ArcImport.read(fixture(name))
            // A config Space with one matching tab.
            let personal = Folder(name: "")
            personal.items = [.tab(Tab(url: u("https://example.com/docs"), pinned: true))]
            var model: [String: Folder] = ["Personal": personal]
            apply(sp, to: &model)
            let foldersBefore = model.mapValues(\.folders.count)
            let second = apply(sp, to: &model)
            XCTAssertEqual(second.spaces, 0, name)
            XCTAssertEqual(second.tabs, 0, name)
            XCTAssertEqual(model.mapValues(\.folders.count), foldersBefore, name)
            for (k, v) in model {
                let urls = v.tabs.compactMap(\.url)
                XCTAssertEqual(urls.count, Set(urls).count, "\(name): duplicate tab in \(k)")
            }
        }
    }

    func testMatchesSpacesByNameAndTabsByURL() throws {
        let sp = try ArcImport.read(fixture("normal"))
        let personal = Folder(name: "")
        personal.items = [.tab(Tab(url: u("https://example.com/docs"), pinned: true))]
        var model: [String: Folder] = ["Personal": personal]
        let r = apply(sp, to: &model)
        XCTAssertEqual(r.spaces, 1, "existing Personal is reused")
        XCTAssertEqual(personal.tabs.map(\.title), ["", "Mail", "Calendar", "Saved A1", "A2", "Home"])
        XCTAssertEqual(model["Work"]?.tabs.count, 2, "Work is another Arc profile, so it has its own favourites")
    }

    func testSameURLTwiceInOneSpaceIsAddedOnce() {
        let a = ArcNode.tab(ArcTab(title: "a", url: URL(string: "https://dup.test/")!))
        let s = ArcSidebar(formatVersion: 1, spaces: [
            ArcSpace(id: "a", title: "S", pinned: [a, .folder(ArcFolder(title: "F", children: [a]))]),
            ArcSpace(id: "b", title: "T", pinned: [a]),
        ])
        var model: [String: Folder] = [:]
        apply(ArcImport.spaces(from: s), to: &model)
        XCTAssertEqual(model["S"]?.tabs.count, 1, "once per Space")
        XCTAssertEqual(model["T"]?.tabs.count, 1, "but each Space gets it")
        XCTAssertEqual(model["S"]?.items.first?.id, model["S"]?.tabs.first?.id, "first occurrence wins")
        XCTAssertEqual(model["S"]?.child(named: "F")?.items.count, 0)
    }

    /// Counts for a real file when ARC_SIDEBAR_FILE is set; prints numbers only.
    func testRealFileAdapterIfProvided() throws {
        guard let path = ProcessInfo.processInfo.environment["ARC_SIDEBAR_FILE"] else { throw XCTSkip("ARC_SIDEBAR_FILE not set") }
        let url = URL(fileURLWithPath: path)
        let sidebar = try ArcImporter.read(contentsOf: url)
        let sp = try ArcImport.read(url)
        var model: [String: Folder] = [:]
        let first = apply(sp, to: &model)
        let second = apply(sp, to: &model)
        let folders = model.values.reduce(0) { $0 + $1.folders.count }
        print("ARC-APP spaces=\(first.spaces) tabs=\(first.tabs) parsedPinned=\(sidebar.pinnedTabCount) folders=\(folders) arcFolders=\(sidebar.folderCount) colored=\(sp.filter { $0.spec.colorHex != nil }.count) arcEmoji=\(sidebar.spaces.filter { $0.emoji != nil }.count) reimportSpaces=\(second.spaces) reimportTabs=\(second.tabs)")
        XCTAssertEqual(second.tabs, 0)
        XCTAssertEqual(second.spaces, 0)
        // Every pinned tab and every favourite (of any profile) must come over; only Today tabs stay behind.
        let want = Set(sidebar.spaces.flatMap(\.flattenedPinnedTabs).map(\.url))
            .union(sidebar.favoritesByProfile.values.joined().flatMap(\.flattenedTabs).map(\.url))
        let got = Set(sp.flatMap(\.tabs).map(\.url))
        print("ARC-APP-COVERAGE wanted=\(want.count) imported=\(got.count) missing=\(want.subtracting(got).count)")
        XCTAssertTrue(want.isSubset(of: got), "\(want.subtracting(got).count) URL(s) not imported")
    }
}
