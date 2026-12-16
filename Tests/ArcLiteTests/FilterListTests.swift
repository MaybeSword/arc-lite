import WebKit
import XCTest
@testable import ArcLite

final class FilterListTests: XCTestCase {
    private func trigger(_ r: [String: Any]) -> [String: Any] { r["trigger"] as! [String: Any] }
    private func action(_ r: [String: Any]) -> [String: Any] { r["action"] as! [String: Any] }

    private func matches(_ filter: String, _ url: String) -> Bool {
        url.range(of: filter, options: [.regularExpression, .caseInsensitive]) != nil
    }

    func testDomainAnchor() throws {
        let f = try XCTUnwrap(FilterList.urlFilter("||ads.example.com^"))
        XCTAssertTrue(matches(f, "https://ads.example.com/banner.js"))
        XCTAssertTrue(matches(f, "https://cdn.ads.example.com/x"))
        XCTAssertTrue(matches(f, "http://ads.example.com:8080/x"))
        XCTAssertFalse(matches(f, "https://notads.example.com/x"))
        XCTAssertFalse(matches(f, "https://ads.example.com.evil.test/x"))
        XCTAssertFalse(matches(f, "https://example.org/?u=ads.example.com/"))
    }

    func testPathsWildcardsAndAnchors() throws {
        let f = try XCTUnwrap(FilterList.urlFilter("/banner/*/ad_"))
        XCTAssertTrue(matches(f, "https://x.test/banner/300x250/ad_1.png"))
        XCTAssertFalse(matches(f, "https://x.test/banner.png"))
        let s = try XCTUnwrap(FilterList.urlFilter("|https://track.test/pixel|"))
        XCTAssertTrue(matches(s, "https://track.test/pixel"))
        XCTAssertFalse(matches(s, "https://track.test/pixel.gif"))
        XCTAssertTrue(matches(try XCTUnwrap(FilterList.urlFilter("a+b.js")), "https://x.test/a+b.js"), "regex characters are literal")
    }

    func testTooBroadOrUnsupportedIsSkipped() {
        XCTAssertNil(FilterList.urlFilter("/ad[0-9]+\\.js/"), "regex rules")
        XCTAssertNil(FilterList.urlFilter("*"))
        XCTAssertNil(FilterList.urlFilter("ad"), "too short to be safe")
        XCTAssertNil(FilterList.network("||x.test^$redirect=noop.js"))
        XCTAssertNil(FilterList.network("||x.test^$csp=script-src 'none'"))
        XCTAssertNil(FilterList.network("||x.test^$domain=a.test|~b.test"), "if and unless domain together")
        XCTAssertNil(FilterList.network("||x.test^$document"), "blocking whole pages is left out")
    }

    func testOptions() throws {
        let r = try XCTUnwrap(FilterList.network("||track.test^$third-party,script,xmlhttprequest,domain=a.test|b.test"))
        XCTAssertEqual(trigger(r)["load-type"] as? [String], ["third-party"])
        XCTAssertEqual(trigger(r)["resource-type"] as? [String], ["fetch", "script"])
        XCTAssertEqual(trigger(r)["if-domain"] as? [String], ["*a.test", "*b.test"])
        XCTAssertEqual(action(r)["type"] as? String, "block")
        let frame = try XCTUnwrap(FilterList.network("||ads.test^$subdocument"))
        XCTAssertEqual(trigger(frame)["resource-type"] as? [String], ["document"])
        XCTAssertEqual(trigger(frame)["load-context"] as? [String], ["child-frame"], "frames only, never the page itself")
        let ex = try XCTUnwrap(FilterList.network("@@||cdn.test/player.js$script"))
        XCTAssertEqual(action(ex)["type"] as? String, "ignore-previous-rules")
        let site = try XCTUnwrap(FilterList.network("@@||trusted.test^$document"))
        XCTAssertEqual(trigger(site)["if-domain"] as? [String], ["*trusted.test"])
    }

    func testElementHiding() {
        let r = FilterList.convert("""
        ! comment
        [Adblock Plus 2.0]
        ##.ad-banner
        ##.sponsored
        ###top-ad
        news.test##.promo
        ~shop.test##.deal
        a.test,~b.test##.mixed
        ##.sponsored:-abp-has(.x)
        ##div:has(> .ad)
        video.test##div:has(> .feed-ad)
        video.test##+js(set, adsOn, false)
        video.test##^script:has-text(ads)
        news.test#@#.ad-banner
        #@#.sponsored
        example.test#?#.procedural
        """)
        let hides = r.rules.filter { action($0)["type"] as? String == "css-display-none" }
        let all = hides.map { action($0)["selector"] as! String }
        XCTAssertTrue(all.contains("#top-ad"))
        XCTAssertFalse(all.joined().contains("sponsored"), "a generic exception removes the selector")
        XCTAssertFalse(all.contains("div:has(> .ad)"), "generic :has() is too costly on every page")
        XCTAssertTrue(all.contains("div:has(> .feed-ad)"), "site-specific :has() is plain CSS in WebKit")
        XCTAssertFalse(all.joined().contains("+js"), "uBlock scriptlets are not CSS")
        XCTAssertFalse(all.joined().contains("has-text"), "procedural selectors are skipped")
        let banner = hides.first { (action($0)["selector"] as! String).contains(".ad-banner") }!
        XCTAssertEqual(trigger(banner)["unless-domain"] as? [String], ["*news.test"], "kept off the domain that allows it")
        let promo = hides.first { action($0)["selector"] as? String == ".promo" }!
        XCTAssertEqual(trigger(promo)["if-domain"] as? [String], ["*news.test"])
        let deal = hides.first { action($0)["selector"] as? String == ".deal" }!
        XCTAssertEqual(trigger(deal)["unless-domain"] as? [String], ["*shop.test"])
        XCTAssertNil(hides.first { action($0)["selector"] as? String == ".mixed" })
        XCTAssertGreaterThanOrEqual(r.skipped, 5)
    }

    func testSelectorSafety() {
        XCTAssertTrue(FilterList.selectorIsSafe("div[id^=\"ad-\"] > a"))
        XCTAssertFalse(FilterList.selectorIsSafe("div[id=\"x\"")) // unbalanced
        XCTAssertFalse(FilterList.selectorIsSafe("a { color: red }"))
        XCTAssertFalse(FilterList.selectorIsSafe(".adé"))
        XCTAssertFalse(FilterList.selectorIsSafe("+js(acs, admiral)"))
        XCTAssertFalse(FilterList.selectorIsSafe("div:has(.ad)"))
        XCTAssertTrue(FilterList.selectorIsSafe("div:has(.ad)", allowHas: true))
    }

    func testChunksEndWithExceptionsAndAllowList() throws {
        var r = FilterList.Result()
        r.rules = (0..<25).map { ["trigger": ["url-filter": "x\($0)"], "action": ["type": "block"]] }
        r.exceptions = [["trigger": ["url-filter": "ok"], "action": ["type": "ignore-previous-rules"]]]
        let c = try FilterList.chunks(r, allow: ["mysite.test", "bad domain"], maxRules: 12)
        XCTAssertEqual(c.count, 3)
        for chunk in c {
            XCTAssertLessThanOrEqual(chunk.count, 12)
            XCTAssertEqual(chunk.suffix(2).compactMap { ($0["action"] as? [String: Any])?["type"] as? String }, ["ignore-previous-rules", "ignore-previous-rules"])
        }
        XCTAssertEqual(c.flatMap { $0 }.filter { ($0["action"] as? [String: Any])?["type"] as? String == "block" }.count, 25)
        XCTAssertTrue(try FilterList.chunks(FilterList.Result(), allow: []).isEmpty)
    }

    /// WebKit must accept what the converter writes. Uses small rules, and the real EasyList when
    /// FILTER_LIST_DIR points at downloaded copies.
    func testWebKitCompilesConvertedRules() throws {
        var text = """
        ||ads.example.com^
        ||track.test^$third-party,script
        /banner/*/ad_
        @@||cdn.test/player.js$script
        @@||trusted.test^$document
        ##.ad-banner
        news.test##.promo
        """
        var label = "sample"
        if let d = ProcessInfo.processInfo.environment["FILTER_LIST_DIR"] {
            let files = try FileManager.default.contentsOfDirectory(atPath: d).filter { $0.hasSuffix(".txt") }
            text = try files.map { try String(contentsOfFile: d + "/" + $0, encoding: .utf8) }.joined(separator: "\n")
            label = files.joined(separator: "+")
        }
        let start = Date()
        let r = FilterList.convert(text)
        let chunks = try FilterList.chunks(r, allow: ["mysite.test"])
        print("FILTER \(label): rules=\(r.rules.count) exceptions=\(r.exceptions.count) skipped=\(r.skipped) chunks=\(chunks.count) convert=\(String(format: "%.2f", Date().timeIntervalSince(start)))s")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("arclite-rules-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try XCTUnwrap(WKContentRuleListStore(url: dir))
        for (i, chunk) in chunks.enumerated() {
            let json = String(data: try JSONSerialization.data(withJSONObject: chunk), encoding: .utf8)!
            let done = expectation(description: "compile \(i)")
            let t0 = Date()
            store.compileContentRuleList(forIdentifier: "t\(i)", encodedContentRuleList: json) { list, err in
                XCTAssertNotNil(list, "chunk \(i): \(err?.localizedDescription ?? "")")
                print("FILTER chunk \(i): \(chunk.count) rules compiled in \(String(format: "%.1f", Date().timeIntervalSince(t0)))s ok=\(list != nil)")
                done.fulfill()
            }
            wait(for: [done], timeout: 300)
        }
    }
}
