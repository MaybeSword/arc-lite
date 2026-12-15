import ArcLiteImport
import XCTest

final class ArcImporterTests: XCTestCase {
    private func fixture(_ name: String) throws -> URL {
        try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures"), "missing fixture \(name)")
    }

    private func load(_ name: String) throws -> ArcSidebar { try ArcImporter.read(contentsOf: fixture(name)) }

    private func parse(_ json: String) throws -> ArcSidebar { try ArcImporter.parse(data: Data(json.utf8)) }

    private func assertThrows(_ json: String, _ expected: ArcImportError, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertThrowsError(try parse(json), file: file, line: line) { error in
            XCTAssertEqual(error as? ArcImportError, expected, file: file, line: line)
            XCTAssertFalse(error.localizedDescription.isEmpty, file: file, line: line)
        }
    }

    // MARK: fixtures

    func testNormal() throws {
        let s = try load("normal")
        XCTAssertEqual(s.formatVersion, 1)
        XCTAssertEqual(s.warnings, [])
        XCTAssertEqual(s.spaces.count, 2)
        XCTAssertEqual(s.pinnedTabCount, 5)
        XCTAssertEqual(s.folderCount, 1)
        XCTAssertEqual(s.maxFolderDepth, 1)

        let p = s.spaces[0]
        XCTAssertEqual(p.title, "Personal")
        XCTAssertEqual(p.emoji, "\u{1F3E0}")
        XCTAssertEqual(p.colorHex, "#FF8000")
        XCTAssertEqual(p.profile, "default")
        XCTAssertEqual(p.pinnedTabCount, 4)
        XCTAssertEqual(p.unpinnedTabCount, 2)
        XCTAssertEqual(p.pinned, [
            .tab(ArcTab(title: "Docs", url: URL(string: "https://example.com/docs")!)),
            .folder(ArcFolder(title: "Folder A", children: [
                .tab(ArcTab(title: "Saved A1", url: URL(string: "https://example.com/a1")!)),
                .tab(ArcTab(title: "A2", url: URL(string: "https://example.com/a2")!)),
            ])),
            .tab(ArcTab(title: "Home", url: URL(string: "https://example.org/")!)),
        ])
        XCTAssertEqual(p.flattenedPinnedTabs.map(\.title), ["Docs", "Saved A1", "A2", "Home"])
        XCTAssertEqual(p.favorites.map(\.tabCount), [1, 1])

        let w = s.spaces[1]
        XCTAssertEqual(w.title, "Work")
        XCTAssertEqual(w.emoji, "\u{1F4BC}", "integer emoji code point")
        XCTAssertNil(w.colorHex)
        XCTAssertEqual(w.profile, "custom:Profile 1")
        XCTAssertEqual(w.pinnedTabCount, 1)
        XCTAssertEqual(w.unpinnedTabCount, 0)
        XCTAssertEqual(w.favorites.flatMap(\.flattenedTabs).map(\.title), ["Chat"])
        XCTAssertEqual(s.favoritesByProfile.mapValues { $0.count }, ["default": 2, "custom:Profile 1": 1])
    }

    func testNestedFolders() throws {
        let s = try load("nested")
        XCTAssertEqual(s.spaces.count, 1)
        XCTAssertEqual(s.pinnedTabCount, 4)
        XCTAssertEqual(s.folderCount, 4)
        XCTAssertEqual(s.maxFolderDepth, 3)
        guard case .folder(let empty)? = s.spaces[0].pinned.last else { return XCTFail("expected empty folder last") }
        XCTAssertEqual(empty.title, "Empty Folder")
        XCTAssertEqual(empty.children, [])
        XCTAssertEqual(s.spaces[0].flattenedPinnedTabs.map(\.title), ["L1", "L3a", "L3b", "Top"])
    }

    func testEmptySpace() throws {
        let s = try load("empty-space")
        XCTAssertEqual(s.spaces.map(\.title), ["Empty", "One"])
        XCTAssertEqual(s.spaces[0].pinned, [])
        XCTAssertEqual(s.spaces[0].pinnedTabCount, 0)
        XCTAssertEqual(s.pinnedTabCount, 1)
        XCTAssertEqual(s.folderCount, 0)
        XCTAssertEqual(s.maxFolderDepth, 0)
    }

    func testMissingFields() throws {
        let s = try load("missing-fields")
        XCTAssertNil(s.formatVersion)
        XCTAssertEqual(s.spaces.count, 2)
        XCTAssertEqual(s.spaces.map(\.title), ["Arc Space 1", "No Containers"])
        XCTAssertNil(s.spaces[0].emoji)
        XCTAssertNil(s.spaces[0].colorHex)
        XCTAssertNil(s.spaces[0].profile)
        XCTAssertEqual(s.pinnedTabCount, 3)
        XCTAssertEqual(s.folderCount, 1)
        XCTAssertEqual(s.spaces[0].flattenedPinnedTabs.map(\.title), ["From Saved Title", "In Folder", ""])
        guard case .folder(let f) = s.spaces[0].pinned[1] else { return XCTFail("expected folder") }
        XCTAssertEqual(f.title, "Folder")
        XCTAssertEqual(s.spaces[1].pinned, [])
        // version, no-URL tab, dangling id, unknown kind, bad URL, missing pinned container
        XCTAssertEqual(s.warnings.count, 6, "\(s.warnings)")
    }

    func testGarbageFileThrows() throws {
        XCTAssertThrowsError(try load("garbage")) { error in
            guard case .invalidJSON? = error as? ArcImportError else { return XCTFail("got \(error)") }
        }
    }

    // MARK: bad input

    func testMissingFileThrows() {
        XCTAssertThrowsError(try ArcImporter.read(contentsOf: URL(fileURLWithPath: "/nonexistent/StorableSidebar.json"))) { error in
            guard case .unreadableFile? = error as? ArcImportError else { return XCTFail("got \(error)") }
        }
    }

    func testStructuralErrors() {
        assertThrows("", .invalidJSON(reason: "the file is empty"))
        assertThrows("[1, 2, 3]", .notAnArcSidebar(reason: "the top level is not a JSON object"))
        assertThrows("\"text\"", .notAnArcSidebar(reason: "the top level is not a JSON object"))
        assertThrows(#"{"version": 1}"#, .notAnArcSidebar(reason: "missing \"sidebar\" object"))
        assertThrows(#"{"sidebar": []}"#, .notAnArcSidebar(reason: "missing \"sidebar\" object"))
        assertThrows(#"{"sidebar": {"containers": {}}}"#, .notAnArcSidebar(reason: "missing \"sidebar.containers\" array"))
        assertThrows(#"{"sidebar": {"containers": [{"global": {}}, 5, "x"]}}"#,
                     .notAnArcSidebar(reason: "no container with a \"spaces\" array"))
        assertThrows(#"{"sidebar": {"containers": [{"spaces": [], "items": []}]}}"#, .noSpaces)
        assertThrows(#"{"sidebar": {"containers": [{"spaces": ["a", "b", 3, null]}]}}"#, .noSpaces)
        XCTAssertThrowsError(try parse("{\"sidebar\": {")) { error in
            guard case .invalidJSON? = error as? ArcImportError else { return XCTFail("got \(error)") }
        }
    }

    func testWrongTypesDoNotCrash() throws {
        let s = try parse(#"""
        {"version": "one", "sidebar": {"containers": [{"spaces": [
            {"id": 7, "title": 42, "containerIDs": "pinned", "customInfo": {"iconType": {"emoji": -1},
             "windowTheme": {"primaryColorPalette": {"midTone": {"red": "x"}}}}},
            {"title": "B", "containerIDs": ["pinned", 9, "unpinned"], "profile": 3}
        ], "items": [1, {"id": 2}, {"id": "c", "childrenIds": [1, null, "c"]}],
           "topAppsContainerIDs": [{"default": true}]}]}}
        """#)
        XCTAssertEqual(s.spaces.map(\.title), ["Arc Space 1", "B"])
        XCTAssertNil(s.spaces[0].emoji)
        XCTAssertNil(s.spaces[0].colorHex)
        XCTAssertEqual(s.pinnedTabCount, 0)
    }

    func testCycleIsCutWithWarning() throws {
        let s = try parse(#"""
        {"version": 1, "sidebar": {"containers": [{"spaces": [{"id": "s", "title": "S", "containerIDs": ["pinned", "p"]}],
         "items": [
           {"id": "p", "childrenIds": ["f"], "data": {"itemContainer": {}}},
           {"id": "f", "title": "Loop", "childrenIds": ["g", "t"], "data": {"list": {}}},
           {"id": "g", "title": "Back", "childrenIds": ["f"], "data": {"list": {}}},
           {"id": "t", "childrenIds": [], "data": {"tab": {"savedURL": "https://example.com/t", "savedTitle": "T"}}}
         ]}]}}
        """#)
        XCTAssertEqual(s.pinnedTabCount, 1)
        XCTAssertEqual(s.folderCount, 2)
        XCTAssertTrue(s.warnings.contains { $0.contains("cycle") }, "\(s.warnings)")
    }

    func testDeepNestingIsCapped() throws {
        let n = ArcImporter.maxNesting + 20
        var items = [#"{"id": "p", "childrenIds": ["f0"], "data": {"itemContainer": {}}}"#]
        for i in 0..<n {
            let kids = i == n - 1 ? "[]" : "[\"f\(i + 1)\"]"
            items.append(#"{"id": "f\#(i)", "title": "F", "childrenIds": \#(kids), "data": {"list": {}}}"#)
        }
        let json = #"{"version": 1, "sidebar": {"containers": [{"spaces": [{"id": "s", "title": "S", "containerIDs": ["pinned", "p"]}], "items": [\#(items.joined(separator: ","))]}]}}"#
        let s = try parse(json)
        XCTAssertEqual(s.maxFolderDepth, ArcImporter.maxNesting)
        XCTAssertTrue(s.warnings.contains { $0.contains("nesting") })
    }

    /// Containers used to recurse without counting depth, so a long chain of them overflowed the stack.
    func testDeepContainerChainIsCapped() throws {
        for mixed in [false, true] {
            let n = 20_000
            var items: [String] = []
            for i in 0..<n {
                let kids = i == n - 1 ? #"["t"]"# : "[\"c\(i + 1)\"]"
                let kind = mixed && i % 2 == 1 ? #""list": {}"# : #""itemContainer": {}"#
                items.append(#"{"id": "c\#(i)", "title": "F", "childrenIds": \#(kids), "data": {\#(kind)}}"#)
            }
            items.append(#"{"id": "t", "childrenIds": [], "data": {"tab": {"savedURL": "https://example.com/t"}}}"#)
            let json = #"{"version": 1, "sidebar": {"containers": [{"spaces": [{"id": "s", "title": "S", "containerIDs": ["pinned", "c0"]}], "items": [\#(items.joined(separator: ","))]}]}}"#
            let s = try parse(json)
            XCTAssertEqual(s.pinnedTabCount, 0, "mixed=\(mixed)")
            XCTAssertLessThanOrEqual(s.maxFolderDepth, ArcImporter.maxNesting)
            XCTAssertTrue(s.warnings.contains { $0.contains("nesting") }, "mixed=\(mixed)")
        }
    }

    /// Each level references the next one twice: 2^30 nodes without a budget.
    func testSharedReferencesHitTheNodeBudget() throws {
        var items = [#"{"id": "p", "childrenIds": ["f0"], "data": {"itemContainer": {}}}"#]
        for i in 0..<30 {
            items.append(#"{"id": "f\#(i)", "title": "F", "childrenIds": ["f\#(i + 1)", "f\#(i + 1)"], "data": {"list": {}}}"#)
        }
        items.append(#"{"id": "f30", "childrenIds": [], "data": {"tab": {"savedURL": "https://example.com/t"}}}"#)
        let json = #"{"version": 1, "sidebar": {"containers": [{"spaces": [{"id": "s", "title": "S", "containerIDs": ["pinned", "p"]}], "items": [\#(items.joined(separator: ","))]}]}}"#
        let start = Date()
        let s = try parse(json)
        XCTAssertLessThan(Date().timeIntervalSince(start), 10)
        XCTAssertTrue(s.warnings.contains { $0.contains("the rest skipped") })
    }

    func testUnknownVersionParsesWithWarning() throws {
        let s = try parse(#"{"version": 99, "sidebar": {"containers": [{"spaces": [{"id": "s", "title": "S"}], "items": []}]}}"#)
        XCTAssertEqual(s.formatVersion, 99)
        XCTAssertEqual(s.spaces.count, 1)
        XCTAssertTrue(s.warnings.contains { $0.contains("unknown Arc format version 99") })
    }

    /// Prints counts for a real file when ARC_SIDEBAR_FILE is set (used to check against the live format).
    func testRealFileCountsIfProvided() throws {
        guard let path = ProcessInfo.processInfo.environment["ARC_SIDEBAR_FILE"] else { throw XCTSkip("ARC_SIDEBAR_FILE not set") }
        let s = try ArcImporter.read(contentsOf: URL(fileURLWithPath: path))
        print("ARC-COUNTS spaces=\(s.spaces.count) pinnedTabs=\(s.pinnedTabCount) folders=\(s.folderCount) maxDepth=\(s.maxFolderDepth) unpinned=\(s.spaces.reduce(0) { $0 + $1.unpinnedTabCount }) favorites=\(s.favoritesByProfile.values.joined().reduce(0) { $0 + $1.tabCount }) warnings=\(s.warnings.count)")
    }
}
