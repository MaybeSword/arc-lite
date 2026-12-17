import XCTest
@testable import ArcLite

final class InputResolverTests: XCTestCase {
    private func url(_ s: String, _ engines: [String] = []) -> String? {
        let r = InputResolver.resolve(s, engines: engines, home: "/Users/me")
        return r.isSearch ? nil : r.url?.absoluteString
    }
    private func search(_ s: String, _ engines: [String] = []) -> String? {
        let r = InputResolver.resolve(s, engines: engines, home: "/Users/me")
        return r.isSearch ? r.url?.absoluteString : nil
    }

    func testSiteNames() {
        XCTAssertEqual(search("youtube lofi beats"), "https://www.youtube.com/results?search_query=lofi%20beats")
        XCTAssertEqual(search("YouTube  cats"), "https://www.youtube.com/results?search_query=cats")
        XCTAssertEqual(search("amazon usb c cable"), "https://www.amazon.com/s?k=usb%20c%20cable")
        XCTAssertEqual(search("maps coffee near me"), "https://www.google.com/maps/search/coffee%20near%20me")
        XCTAssertEqual(url("youtube"), "https://www.youtube.com/", "the name alone opens the site")
        XCTAssertEqual(url("Reddit "), "https://www.reddit.com/")
        XCTAssertEqual(search("youtubers to watch"), "https://www.google.com/search?q=youtubers%20to%20watch", "only a whole first word counts")
        XCTAssertEqual(search("how to youtube"), "https://www.google.com/search?q=how%20to%20youtube")
        XCTAssertEqual(url("youtube.com"), "https://youtube.com", "a domain stays a domain")
        // User keywords win; site names can be turned off.
        XCTAssertEqual(search("youtube x", ["youtube,https://invidious.test/search?q={query}"]), "https://invidious.test/search?q=x")
        XCTAssertNil(InputResolver.siteSearch("amazon x", siteNames: false))
        XCTAssertEqual(InputResolver.resolve("amazon x", siteNames: false).url?.absoluteString, "https://www.google.com/search?q=amazon%20x")
        XCTAssertEqual(InputResolver.siteSearch("wiki swift")?.title, "Wikipedia")
    }

    func testURLs() {
        XCTAssertEqual(url("https://example.com/a?b=1"), "https://example.com/a?b=1")
        XCTAssertEqual(url("example.com"), "https://example.com")
        XCTAssertEqual(url("foo.dev"), "https://foo.dev")
        XCTAssertEqual(url("foo.dev:8080/x"), "https://foo.dev:8080/x")
        XCTAssertEqual(url("news.bbc.co.uk/sport"), "https://news.bbc.co.uk/sport")
        XCTAssertEqual(url("  swift.org \n"), "https://swift.org")
        XCTAssertEqual(url("about:blank"), "about:blank")
        XCTAssertEqual(url("mailto:a@b.com"), "mailto:a@b.com")
    }

    func testLocalAddressesUseHTTP() {
        XCTAssertEqual(url("localhost"), "http://localhost")
        XCTAssertEqual(url("localhost:3000"), "http://localhost:3000")
        XCTAssertEqual(url("localhost:3000/api?x=1"), "http://localhost:3000/api?x=1")
        XCTAssertEqual(url("app.localhost:5173"), "http://app.localhost:5173")
        XCTAssertEqual(url("192.168.1.10"), "http://192.168.1.10")
        XCTAssertEqual(url("192.168.1.10:8080/admin"), "http://192.168.1.10:8080/admin")
        XCTAssertEqual(url("[::1]:8080"), "http://[::1]:8080")
    }

    func testFilePaths() {
        XCTAssertEqual(url("/tmp/a b.html"), "file:///tmp/a%20b.html")
        XCTAssertEqual(url("~/Desktop/x.html"), "file:///Users/me/Desktop/x.html")
        XCTAssertEqual(url("file:///tmp/x.html"), "file:///tmp/x.html")
    }

    func testSearches() {
        XCTAssertEqual(search("what is x.com"), "https://www.google.com/search?q=what%20is%20x.com")
        XCTAssertEqual(search("\"swift.org\""), "https://www.google.com/search?q=%22swift.org%22")
        XCTAssertEqual(search("hello"), "https://www.google.com/search?q=hello")
        XCTAssertEqual(search("localhostfoo"), "https://www.google.com/search?q=localhostfoo")
        XCTAssertEqual(search("me@example.com"), "https://www.google.com/search?q=me@example.com")
        XCTAssertEqual(search("a&b=c?"), "https://www.google.com/search?q=a%26b%3Dc%3F")
        XCTAssertEqual(search("1.5"), "https://www.google.com/search?q=1.5")
        XCTAssertEqual(search("http:foo"), "https://www.google.com/search?q=http:foo")
    }

    func testEnginesFromConfig() {
        let engines = ["https://duckduckgo.com/?q={query}", "gh,https://github.com/search?q={query}", "https://ignored/{query}"]
        XCTAssertEqual(search("swift", engines), "https://duckduckgo.com/?q=swift")
        XCTAssertEqual(search("gh  arc lite", engines), "https://github.com/search?q=arc%20lite")
        XCTAssertEqual(search("GH x", engines), "https://github.com/search?q=x")
        // A keyword alone opens its site.
        XCTAssertEqual(url("gh", engines), "https://github.com/")
    }
}
