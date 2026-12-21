import XCTest
@testable import ArcLite

final class ClearTodayTests: XCTestCase {
    func testIncludesSelectedTabAndPreservesUnarchivableTabs() {
        let space = Space(spec: SpaceSpec(name: "Work", colorHex: nil, icon: "W"))
        let url = URL(string: "https://example.com")!
        let first = Tab(url: url), selected = Tab(url: url)
        space.today = [first, selected, Tab(url: nil), Tab(url: url, pinned: true)]
        space.activeTabID = selected.id
        XCTAssertEqual(space.todayToArchive(in: ArchiveStore(file: nil)).map(\.id), [first.id, selected.id])
        XCTAssertTrue(space.todayToArchive(in: ArchiveStore(file: nil, maxEntries: 0)).isEmpty)
    }
}
