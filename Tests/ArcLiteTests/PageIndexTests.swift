import XCTest
@testable import ArcLite

final class PageIndexTests: XCTestCase {
    private func withTempDB(_ body: (URL) throws -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("arclite-page-index-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir.appendingPathComponent("page-index.sqlite"))
    }

    func testIndexSearchAndSnippet() throws {
        try withTempDB { url in
            let index = PageIndex(file: url)
            XCTAssertTrue(index.index(url: "https://example.com/swift", title: "Swift Arrays",
                                      text: "Swift arrays let you store zebra values in order and read them back quickly."))
            XCTAssertTrue(index.index(url: "https://example.com/other", title: "Other Page",
                                      text: "A page about gardening and roses."))
            XCTAssertEqual(index.count, 2)

            let zebra = index.search("zebra")
            XCTAssertEqual(zebra.count, 1)
            XCTAssertEqual(zebra.first?.url, "https://example.com/swift")
            XCTAssertEqual(zebra.first?.title, "Swift Arrays")
            XCTAssertTrue(zebra.first?.snippet.lowercased().contains("zebra") == true)
            XCTAssertFalse(zebra.first?.snippet.isEmpty ?? true)

            XCTAssertEqual(index.search("SWIFT arrays").map(\.url), ["https://example.com/swift"], "case does not matter; every word must match")
            XCTAssertEqual(index.search("zeb").map(\.url), ["https://example.com/swift"], "prefixes match")
            XCTAssertEqual(index.search("swift", limit: 1).count, 1)
            XCTAssertTrue(index.search("nonexistent").isEmpty)
            XCTAssertTrue(index.search("   ").isEmpty)
            XCTAssertTrue(index.search("!!! ???").isEmpty, "punctuation-only queries are ignored")
        }
    }

    func testTitleMatchesRankAboveBodyMatches() throws {
        try withTempDB { url in
            let index = PageIndex(file: url)
            XCTAssertTrue(index.index(url: "https://example.com/body", title: "Notes", text: "The word quantum appears in the body once."))
            XCTAssertTrue(index.index(url: "https://example.com/title", title: "Quantum Notes", text: "Unrelated body words only."))
            XCTAssertEqual(index.search("quantum").first?.url, "https://example.com/title")
        }
    }

    func testSavedCopyAndReindexReplaces() throws {
        try withTempDB { url in
            let index = PageIndex(file: url)
            let page = "https://example.com/article"
            XCTAssertTrue(index.index(url: page, title: "First", text: "Hello world", html: "<p>Hello <b>world</b></p>"))
            XCTAssertEqual(index.savedCopy(url: page),
                           SavedCopy(url: page, title: "First", text: "Hello world", html: "<p>Hello <b>world</b></p>"))
            XCTAssertNil(index.savedCopy(url: "https://example.com/missing"))

            XCTAssertTrue(index.index(url: page, title: "Second", text: "Fresh content", html: "<p>Fresh</p>"))
            XCTAssertEqual(index.count, 1, "re-indexing the same URL replaces its entry")
            XCTAssertTrue(index.search("hello").isEmpty)
            XCTAssertEqual(index.search("fresh").first?.url, page)
            XCTAssertEqual(index.savedCopy(url: page)?.title, "Second")
            XCTAssertEqual(index.savedCopy(url: page)?.html, "<p>Fresh</p>")
        }
    }

    func testSizeCapPrunesOldestAndRejectsOversizePage() throws {
        try withTempDB { url in
            let index = PageIndex(file: url, maxMB: 1)
            let big = String(repeating: "x", count: 600_000)
            XCTAssertTrue(index.index(url: "https://example.com/old", title: "Old", text: "alpha marker", html: big, at: Date(timeIntervalSince1970: 1)))
            XCTAssertTrue(index.index(url: "https://example.com/new", title: "New", text: "beta marker", html: big, at: Date(timeIntervalSince1970: 2)))
            XCTAssertEqual(index.count, 1, "two 600 KB pages do not fit in 1 MB")
            XCTAssertTrue(index.search("alpha").isEmpty, "the oldest page is pruned")
            XCTAssertEqual(index.search("beta").first?.url, "https://example.com/new")
            XCTAssertLessThanOrEqual(index.storedBytes, 1024 * 1024)

            let huge = String(repeating: "y", count: 1_100_000)
            XCTAssertFalse(index.index(url: "https://example.com/huge", title: "Huge", text: "gamma marker", html: huge))
            XCTAssertEqual(index.count, 1, "a page larger than the whole cap is not stored and keeps existing pages")
            XCTAssertEqual(index.search("beta").first?.url, "https://example.com/new")
            XCTAssertNil(index.savedCopy(url: "https://example.com/huge"))
        }
    }

    func testLoweringCapPrunesAndZeroTurnsIndexOff() throws {
        try withTempDB { url in
            let index = PageIndex(file: url, maxMB: 2)
            let big = String(repeating: "x", count: 600_000)
            XCTAssertTrue(index.index(url: "https://example.com/one", title: "One", text: "first marker", html: big, at: Date(timeIntervalSince1970: 1)))
            XCTAssertTrue(index.index(url: "https://example.com/two", title: "Two", text: "second marker", html: big, at: Date(timeIntervalSince1970: 2)))
            XCTAssertEqual(index.count, 2)

            index.maxMB = 1
            XCTAssertEqual(index.count, 1)
            XCTAssertTrue(index.search("first").isEmpty)
            XCTAssertEqual(index.search("second").first?.url, "https://example.com/two")

            index.maxMB = 0
            XCTAssertFalse(index.index(url: "https://example.com/three", title: "Three", text: "third marker"))
            XCTAssertTrue(index.search("second").isEmpty, "off means searches return nothing")
            XCTAssertNil(index.savedCopy(url: "https://example.com/two"), "off means no saved copies are served")

            index.maxMB = 1
            XCTAssertEqual(index.search("second").first?.url, "https://example.com/two", "the saved page is still there when turned back on")
            XCTAssertTrue(index.search("third").isEmpty)
        }
        try withTempDB { url in
            let off = PageIndex(file: url, maxMB: 0)
            XCTAssertFalse(off.index(url: "https://example.com/a", title: "A", text: "hello"))
            XCTAssertEqual(off.count, 0)
            XCTAssertTrue(off.search("hello").isEmpty)
            XCTAssertNil(off.savedCopy(url: "https://example.com/a"))
        }
    }

    func testClearRemovesPagesAndAllowsReindex() throws {
        try withTempDB { url in
            let index = PageIndex(file: url)
            XCTAssertTrue(index.index(url: "https://example.com/a", title: "A", text: "alpha text", html: "<p>alpha</p>"))
            XCTAssertTrue(index.index(url: "https://example.com/b", title: "B", text: "beta text", html: "<p>beta</p>"))
            XCTAssertEqual(index.count, 2)
            XCTAssertTrue(index.clear())
            XCTAssertEqual(index.count, 0)
            XCTAssertEqual(index.storedBytes, 0)
            XCTAssertTrue(index.search("alpha").isEmpty)
            XCTAssertTrue(index.search("beta").isEmpty)
            XCTAssertNil(index.savedCopy(url: "https://example.com/a"))
            XCTAssertTrue(index.clear(), "clearing an empty index succeeds")

            XCTAssertTrue(index.index(url: "https://example.com/c", title: "C", text: "gamma text"))
            XCTAssertEqual(index.search("gamma").first?.url, "https://example.com/c")
        }
    }

    func testStoredBytesTracksInsertReplaceAndDelete() throws {
        try withTempDB { url in
            let index = PageIndex(file: url)
            XCTAssertEqual(index.storedBytes, 0)
            XCTAssertTrue(index.index(url: "https://example.com/a", title: "A", text: "alpha text", html: "<p>alpha</p>"))
            let firstBytes = index.storedBytes
            XCTAssertGreaterThan(firstBytes, 0)
            XCTAssertTrue(index.index(url: "https://example.com/b", title: "B", text: "beta text longer than alpha", html: "<p>beta</p>"))
            let total = index.storedBytes
            XCTAssertGreaterThan(total, firstBytes)
            // Re-indexing the same URL replaces, not adds: the running total reflects the new size, not both.
            XCTAssertTrue(index.index(url: "https://example.com/a", title: "A", text: "a", html: ""))
            XCTAssertLessThan(index.storedBytes, total)
            XCTAssertTrue(index.clear())
            XCTAssertEqual(index.storedBytes, 0)
        }
    }

    func testStoredBytesRecomputedOnReopen() throws {
        try withTempDB { url in
            do {
                let index = PageIndex(file: url)
                XCTAssertTrue(index.index(url: "https://example.com/a", title: "A", text: "alpha text", html: "<p>alpha</p>"))
            }
            // A fresh instance reopening an existing file must seed its running total from disk, not start at 0.
            let reopened = PageIndex(file: url)
            XCTAssertGreaterThan(reopened.storedBytes, 0)
        }
    }

    func testStaleGenerationWriteIsSkippedAfterClear() throws {
        try withTempDB { url in
            let index = PageIndex(file: url)
            let beforeClear = index.generation
            XCTAssertTrue(index.index(url: "https://example.com/a", title: "A", text: "alpha text"))
            XCTAssertTrue(index.clear())
            XCTAssertNotEqual(index.generation, beforeClear)

            XCTAssertFalse(index.index(url: "https://example.com/a", title: "A", text: "stale text", expectedGeneration: beforeClear))
            XCTAssertEqual(index.count, 0)
            XCTAssertEqual(index.storedBytes, 0)

            XCTAssertTrue(index.index(url: "https://example.com/b", title: "B", text: "fresh text", expectedGeneration: index.generation))
            XCTAssertEqual(index.count, 1)
        }
    }

    func testSmallerCapOnReopen() throws {
        try withTempDB { url in
            let big = String(repeating: "x", count: 600_000)
            do {
                let index = PageIndex(file: url, maxMB: 2)
                XCTAssertTrue(index.index(url: "one", title: "", text: "first", html: big))
                XCTAssertTrue(index.index(url: "two", title: "", text: "second", html: big))
            }
            let reopened = PageIndex(file: url, maxMB: 1)
            XCTAssertEqual(reopened.count, 1)
            XCTAssertEqual(reopened.savedCopy(url: "two")?.text, "second")
        }
    }

    func testPersistsAcrossReopen() throws {
        try withTempDB { url in
            var index: PageIndex? = PageIndex(file: url)
            XCTAssertTrue(index?.index(url: "https://example.com/keep", title: "Keep", text: "persistent walrus", html: "<p>persistent</p>") == true)
            index = nil

            let reopened = PageIndex(file: url)
            XCTAssertEqual(reopened.count, 1)
            XCTAssertEqual(reopened.search("walrus").first?.url, "https://example.com/keep")
            XCTAssertEqual(reopened.savedCopy(url: "https://example.com/keep")?.html, "<p>persistent</p>")
        }
    }

    func testPrivateWindowsAreNotIndexed() {
        XCTAssertFalse(PrivateBrowsing.indexesPages(isPrivate: true))
        XCTAssertTrue(PrivateBrowsing.indexesPages(isPrivate: false))
        XCTAssertEqual(PrivateBrowsing.indexesPages(isPrivate: true), PrivateBrowsing.recordsHistory(isPrivate: true))
    }
}
