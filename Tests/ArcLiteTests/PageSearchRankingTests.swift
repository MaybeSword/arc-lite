import XCTest
@testable import ArcLite

final class PageSearchRankingTests: XCTestCase {
    func testKeepsBM25OrderAndCaps() {
        let matches: [(url: String, title: String, snippet: String)] = [
            (url: "https://a.com", title: "A", snippet: "…a…"),
            (url: "https://b.com", title: "B", snippet: "…b…"),
            (url: "https://c.com", title: "C", snippet: "…c…"),
        ]
        let rows = PageSearchRanking.merge(matches: matches, excluding: [], limit: 2)
        XCTAssertEqual(rows.map(\.url), ["https://a.com", "https://b.com"])
    }

    func testExcludesURLsAlreadyShown() {
        let matches: [(url: String, title: String, snippet: String)] = [
            (url: "https://a.com", title: "A", snippet: "…a…"),
            (url: "https://b.com", title: "B", snippet: "…b…"),
        ]
        let rows = PageSearchRanking.merge(matches: matches, excluding: ["https://a.com"], limit: 5)
        XCTAssertEqual(rows.map(\.url), ["https://b.com"])
    }

    func testDedupesRepeatedURL() {
        let matches: [(url: String, title: String, snippet: String)] = [
            (url: "https://a.com", title: "A", snippet: "…1…"),
            (url: "https://a.com", title: "A", snippet: "…2…"),
        ]
        let rows = PageSearchRanking.merge(matches: matches, excluding: [], limit: 5)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.snippet, "…1…")
    }

    func testFallsBackToURLWhenTitleEmpty() {
        let matches: [(url: String, title: String, snippet: String)] = [
            (url: "https://a.com", title: "", snippet: "…a…"),
        ]
        let rows = PageSearchRanking.merge(matches: matches, excluding: [], limit: 5)
        XCTAssertEqual(rows.first?.title, "https://a.com")
    }

    func testZeroLimitReturnsEmpty() {
        let matches: [(url: String, title: String, snippet: String)] = [
            (url: "https://a.com", title: "A", snippet: "…a…"),
        ]
        XCTAssertTrue(PageSearchRanking.merge(matches: matches, excluding: [], limit: 0).isEmpty)
    }

    func testCollapsesSnippetWhitespace() {
        let matches: [(url: String, title: String, snippet: String)] = [
            (url: "https://a.com", title: "A", snippet: "first line\n\n  second\tline"),
        ]
        XCTAssertEqual(PageSearchRanking.merge(matches: matches, excluding: [], limit: 5).first?.snippet,
                       "first line second line")
    }

    func testSavedCopyDocumentEscapesTitleAndSetsCSP() {
        let doc = BrowserController.savedCopyDocument(title: "A & <B> \"C\"", bodyHTML: "<p>Saved body</p>")
        XCTAssertTrue(doc.contains("<meta charset='utf-8'>"))
        XCTAssertTrue(doc.contains("Content-Security-Policy"))
        XCTAssertTrue(doc.contains("default-src 'none'"))
        XCTAssertTrue(doc.contains("base-uri 'none'"))
        XCTAssertTrue(doc.contains("<title>A &amp; &lt;B&gt; &quot;C&quot;</title>"))
        XCTAssertTrue(doc.contains("<p>Saved body</p>"))
    }
}
