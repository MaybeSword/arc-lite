import XCTest
@testable import ArcLite

final class HistoryTests: XCTestCase {
    private func u(_ s: String) -> URL { URL(string: s)! }
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func daysAgo(_ d: Double) -> Date { now.addingTimeInterval(-d * 86_400) }

    func testVisitsMergePerSpaceAndURL() {
        let h = HistoryStore(file: nil)
        h.record(url: u("https://github.com/"), title: "GitHub", space: "Work", at: daysAgo(2))
        h.record(url: u("https://github.com/"), title: "", space: "Work", at: daysAgo(1))
        h.record(url: u("https://github.com/"), title: "GitHub", space: "Personal", at: daysAgo(1))
        XCTAssertEqual(h.entries.count, 2, "one entry per Space")
        let work = h.entries.first { $0.space == "Work" }!
        XCTAssertEqual(work.visits, 2)
        XCTAssertEqual(work.title, "GitHub", "an empty title does not replace a known one")
        XCTAssertEqual(work.lastVisit, daysAgo(1))
    }

    func testOnlyWebPagesAndFilesAreRecorded() {
        let h = HistoryStore(file: nil)
        for s in ["about:blank", "data:text/html,hi", "javascript:void(0)"] { h.record(url: u(s), title: "x", space: "S") }
        XCTAssertTrue(h.entries.isEmpty)
        h.record(url: u("file:///tmp/a.html"), title: "a", space: "S")
        XCTAssertEqual(h.entries.count, 1)
    }

    func testSearchNeedsEveryWordAndRanksFrequentRecentFirst() {
        let h = HistoryStore(file: nil)
        h.record(url: u("https://docs.example/swift/arrays"), title: "Swift Arrays", space: "S", at: daysAgo(60))
        for _ in 0..<5 { h.record(url: u("https://docs.example/swift/strings"), title: "Swift Strings", space: "S", at: daysAgo(1)) }
        h.record(url: u("https://news.example/"), title: "News", space: "S", at: daysAgo(0))
        XCTAssertEqual(h.search("swift", limit: 5, now: now).map(\.title), ["Swift Strings", "Swift Arrays"])
        XCTAssertEqual(h.search("swift arr", limit: 5, now: now).map(\.title), ["Swift Arrays"])
        XCTAssertEqual(h.search("DOCS.example strings", limit: 5, now: now).count, 1, "case does not matter, URL counts")
        XCTAssertTrue(h.search("   ", limit: 5, now: now).isEmpty)
        XCTAssertEqual(h.search("swift", limit: 1, now: now).count, 1)
    }

    func testSiteNameStartRanksFirst() {
        let h = HistoryStore(file: nil)
        for _ in 0..<10 { h.record(url: u("https://blog.example/how-git-works"), title: "How git works", space: "S", at: daysAgo(0)) }
        h.record(url: u("https://www.github.com/"), title: "Home", space: "S", at: daysAgo(3))
        XCTAssertEqual(h.search("git", limit: 2, now: now).first?.url, "https://www.github.com/")
    }

    func testPruneKeepsMostRecent() {
        let h = HistoryStore(file: nil, maxEntries: 2)
        h.record(url: u("https://a.example/"), title: "a", space: "S", at: daysAgo(3))
        h.record(url: u("https://b.example/"), title: "b", space: "S", at: daysAgo(2))
        h.record(url: u("https://c.example/"), title: "c", space: "S", at: daysAgo(1))
        XCTAssertEqual(Set(h.entries.map(\.title)), ["b", "c"])
        // The index still works after pruning.
        h.record(url: u("https://b.example/"), title: "b", space: "S", at: daysAgo(0))
        XCTAssertEqual(h.entries.count, 2)
        XCTAssertEqual(h.entries.first { $0.title == "b" }?.visits, 2)
        h.maxEntries = 0
        h.record(url: u("https://d.example/"), title: "d", space: "S")
        XCTAssertNil(h.entries.first { $0.title == "d" }, "0 records nothing")
    }

    func testSaveAndLoad() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("arclite-hist-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let hf = dir.appendingPathComponent("history.json"), af = dir.appendingPathComponent("archive.json")
        let h = HistoryStore(file: hf)
        h.record(url: u("https://a.example/"), title: "A", space: "S")
        h.saveNow(sync: true)
        let a = ArchiveStore(file: af)
        a.add(url: u("https://z.example/"), title: "Z", space: "S", auto: true)
        a.save(sync: true)
        XCTAssertEqual(HistoryStore(file: hf).entries.map(\.title), ["A"])
        XCTAssertEqual(ArchiveStore(file: af).tabs.map(\.title), ["Z"])
        // A damaged file starts empty instead of failing.
        try Data("{".utf8).write(to: hf)
        XCTAssertTrue(HistoryStore(file: hf).entries.isEmpty)
    }

    func testArchiveNewestFirstDedupedAndAged() {
        let a = ArchiveStore(file: nil, maxEntries: 3, keep: 10 * 86_400)
        a.add(url: u("https://a.example/"), title: "a", space: "S", auto: false, at: daysAgo(20))
        a.add(url: u("https://b.example/"), title: "b", space: "S", auto: true, at: daysAgo(2))
        a.add(url: u("https://c.example/"), title: "c", space: "S", auto: false, at: daysAgo(1))
        XCTAssertEqual(a.tabs.map(\.title), ["b", "c"], "older than archive-keep is dropped")
        a.add(url: u("https://b.example/"), title: "b again", space: "S", auto: false, at: daysAgo(0))
        XCTAssertEqual(a.search("", limit: 10).map(\.title), ["b again", "c"], "closing a page again replaces it, newest first")
        a.add(url: u("https://d.example/"), title: "d", space: "S", auto: false, at: daysAgo(0))
        a.add(url: u("https://e.example/"), title: "e", space: "S", auto: false, at: daysAgo(0))
        XCTAssertEqual(a.tabs.count, 3)
        XCTAssertEqual(a.search("again", limit: 10).count, 1)
        a.remove(a.tabs.last!)
        XCTAssertEqual(a.tabs.count, 2)
    }
}
