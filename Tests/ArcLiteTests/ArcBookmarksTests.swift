import XCTest
@testable import ArcLite

final class ArcBookmarksTests: XCTestCase {
    func testBookmarksBecomeAFolderTree() throws {
        let json = """
        {"roots": {
          "bookmark_bar": {"type": "folder", "children": [
            {"type": "url", "guid": "a", "name": "GitHub", "url": "https://github.com/"},
            {"type": "url", "guid": "b", "name": "", "url": "https://example.com/x"},
            {"type": "url", "guid": "c", "name": "Script", "url": "javascript:alert(1)"},
            {"type": "folder", "guid": "f", "name": "Work", "children": [
              {"type": "url", "guid": "d", "name": "Docs", "url": "https://docs.example.com/"}]},
            {"type": "folder", "guid": "e", "name": "Empty", "children": []}]},
          "other": {"type": "folder", "children": [
            {"type": "url", "guid": "o", "name": "Other", "url": "http://other.example/"}]}
        }}
        """
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Bookmarks-\(UUID())")
        try Data(json.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        guard case .folder(let name, let kids, let id)? = ArcBookmarks.folder(file: file, profile: "custom:Profile 5") else {
            return XCTFail("no folder")
        }
        XCTAssertEqual(name, "Bookmarks")
        XCTAssertEqual(id, "bookmarks:custom:Profile 5")
        XCTAssertEqual(kids.count, 4)   // GitHub, example.com, Work, Other; script and empty folder dropped
        guard case .tab(let second) = kids[1] else { return XCTFail() }
        XCTAssertEqual(second.title, "example.com")
        XCTAssertEqual(second.arcID, "bookmark:b")
        guard case .folder("Work", let work, "bookmark:f") = kids[2] else { return XCTFail() }
        XCTAssertEqual(work.count, 1)
        XCTAssertNil(ArcBookmarks.folder(file: URL(fileURLWithPath: "/nonexistent"), profile: "default"))
    }
}
