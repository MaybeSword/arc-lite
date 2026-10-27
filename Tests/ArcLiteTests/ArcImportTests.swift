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

    /// Applies a plan to a simple name -> pinned URLs model, like BrowserController.importArc.
    private func apply(_ plan: ArcImport.Plan, to model: inout [String: [URL]]) {
        for s in plan.newSpaces { XCTAssertNil(model[s.name]); model[s.name] = [] }
        for (name, t) in plan.tabs { model[name, default: []].append(t.url) }
    }

    private func existing(_ model: [String: [URL]]) -> [String: Set<URL>] { model.mapValues(Set.init) }

    func testNormalFixtureMapping() throws {
        let sp = try ArcImport.read(fixture("normal"))
        XCTAssertEqual(sp.map(\.spec.name), ["Personal", "Work"])
        XCTAssertEqual(sp[0].spec.colorHex, "#FF8000")
        XCTAssertEqual(sp[0].spec.emoji, "🏠")
        XCTAssertNotNil(sp[0].spec.color, "Arc color must parse as an ArcLite color")
        XCTAssertNil(sp[1].spec.colorHex, "no Arc color means auto")
        XCTAssertEqual(sp[1].spec.emoji, "💼")
        XCTAssertEqual(sp[0].pinned, [
            .init(title: "Docs", url: u("https://example.com/docs"), folder: nil),
            .init(title: "Saved A1", url: u("https://example.com/a1"), folder: "Folder A"),
            .init(title: "A2", url: u("https://example.com/a2"), folder: "Folder A"),
            .init(title: "Home", url: u("https://example.org/"), folder: nil),
        ])
        // Unpinned (Today) tabs and favourites are not imported.
        let sidebar = try ArcImporter.read(contentsOf: fixture("normal"))
        XCTAssertEqual(sidebar.spaces[0].unpinnedTabCount, 2)
        XCTAssertEqual(sp.map(\.pinned.count), sidebar.spaces.map(\.pinnedTabCount))
        let favURLs = Set(sidebar.favoritesByProfile.values.joined().flatMap(\.flattenedTabs).map(\.url))
        let pinnedURLs = Set(sidebar.spaces.flatMap(\.flattenedPinnedTabs).map(\.url))
        XCTAssertEqual(Set(sp.flatMap(\.pinned).map(\.url)), pinnedURLs)
        XCTAssertTrue(favURLs.subtracting(pinnedURLs).isDisjoint(with: Set(sp.flatMap(\.pinned).map(\.url))))
    }

    func testNestedFoldersBecomeOuterSlashInner() throws {
        let sp = try ArcImport.read(fixture("nested"))
        XCTAssertEqual(sp[0].pinned.map(\.title), ["L1", "L3a", "L3b", "Top"])
        XCTAssertEqual(sp[0].pinned.map(\.folder), ["Level 1", "Level 1 / Level 2 / Level 3", "Level 1 / Level 2 / Level 3", nil])
    }

    func testEmojiFallsBackToFirstLetter() {
        let s = ArcSidebar(formatVersion: 1, spaces: [ArcSpace(id: "a", title: "Reading")])
        XCTAssertEqual(ArcImport.spaces(from: s)[0].spec.emoji, "R")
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
            var model: [String: [URL]] = ["Personal": [u("https://example.com/docs")]]  // a config Space with one match
            let first = ArcImport.plan(sp, existing: existing(model))
            apply(first, to: &model)
            let second = ArcImport.plan(sp, existing: existing(model))
            XCTAssertTrue(second.newSpaces.isEmpty, name)
            XCTAssertTrue(second.tabs.isEmpty, name)
            for (k, v) in model { XCTAssertEqual(v.count, Set(v).count, "\(name): duplicate tab in \(k)") }
        }
    }

    func testPlanMatchesSpacesByNameAndTabsByURL() throws {
        let sp = try ArcImport.read(fixture("normal"))
        let plan = ArcImport.plan(sp, existing: ["Personal": [u("https://example.com/docs")]])
        XCTAssertEqual(plan.newSpaces.map(\.name), ["Work"], "existing Personal is reused")
        XCTAssertEqual(plan.tabs.filter { $0.space == "Personal" }.map(\.tab.title), ["Saved A1", "A2", "Home"])
        XCTAssertEqual(plan.tabs.filter { $0.space == "Work" }.count, 1)
    }

    func testSameURLTwiceInOneSpaceIsAddedOnce() {
        let a = ArcNode.tab(ArcTab(title: "a", url: URL(string: "https://dup.test/")!))
        let s = ArcSidebar(formatVersion: 1, spaces: [
            ArcSpace(id: "a", title: "S", pinned: [a, .folder(ArcFolder(title: "F", children: [a]))]),
            ArcSpace(id: "b", title: "T", pinned: [a]),
        ])
        let plan = ArcImport.plan(ArcImport.spaces(from: s), existing: [:])
        XCTAssertEqual(plan.tabs.map(\.space), ["S", "T"], "once per Space, but each Space gets it")
        XCTAssertNil(plan.tabs[0].tab.folder, "first occurrence wins")
    }

    /// Counts for a real file when ARC_SIDEBAR_FILE is set; prints numbers only.
    func testRealFileAdapterIfProvided() throws {
        guard let path = ProcessInfo.processInfo.environment["ARC_SIDEBAR_FILE"] else { throw XCTSkip("ARC_SIDEBAR_FILE not set") }
        let url = URL(fileURLWithPath: path)
        let sidebar = try ArcImporter.read(contentsOf: url)
        let sp = try ArcImport.read(url)
        var model: [String: [URL]] = [:]
        let first = ArcImport.plan(sp, existing: [:])
        apply(first, to: &model)
        let second = ArcImport.plan(sp, existing: existing(model))
        let folders = Set(sp.flatMap { s in s.pinned.compactMap { $0.folder.map { "\(s.spec.name)\u{0}\($0)" } } })
        print("ARC-APP spaces=\(first.newSpaces.count) tabs=\(first.tabs.count) parsedPinned=\(sidebar.pinnedTabCount) folderNames=\(folders.count) colored=\(sp.filter { $0.spec.colorHex != nil }.count) arcEmoji=\(sidebar.spaces.filter { $0.emoji != nil }.count) reimportSpaces=\(second.newSpaces.count) reimportTabs=\(second.tabs.count)")
        XCTAssertEqual(second.tabs.count, 0)
        XCTAssertEqual(second.newSpaces.count, 0)
    }
}
