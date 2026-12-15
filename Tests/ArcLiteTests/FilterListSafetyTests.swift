import WebKit
import XCTest
@testable import ArcLite

/// Audit findings H6, M1, M2, M3: bounded chunking, filtering from the first load, exceptions that
/// can't be expressed exactly, and failed updates.
final class FilterListSafetyTests: XCTestCase {
    private func trigger(_ rule: [String: Any]?) -> [String: Any] { rule?["trigger"] as? [String: Any] ?? [:] }
    private func action(_ rule: [String: Any]?) -> String? { (rule?["action"] as? [String: Any])?["type"] as? String }

    // M2
    func testNegatedTypes() throws {
        let ex = try XCTUnwrap(FilterList.network("@@||cdn.example.com^$~image"))
        XCTAssertEqual(action(ex), "ignore-previous-rules")
        let types = try XCTUnwrap(trigger(ex)["resource-type"] as? [String])
        XCTAssertFalse(types.contains("image"))
        XCTAssertTrue(types.contains("script") && types.contains("style-sheet") && types.contains("fetch"))
        let both = try XCTUnwrap(FilterList.network("||x.test^$script,image,~image"))
        XCTAssertEqual(trigger(both)["resource-type"] as? [String], ["script"])
        XCTAssertNil(FilterList.network("||x.test^$image,~image"), "nothing left to match")
        XCTAssertNotNil(FilterList.network("||x.test^$~subdocument"))
    }

    func testExceptionThatCannotBeExpressedIsWidenedNotDropped() throws {
        let r = FilterList.convert("""
        ||cdn.example.com^
        @@||cdn.example.com^$domain=a.test|~b.test
        @@||cdn.example.com/lib.js$script,method=get
        """)
        XCTAssertEqual(r.rules.count, 1)
        XCTAssertEqual(r.exceptions.count, 2)
        XCTAssertEqual(r.widenedExceptions, 2)
        XCTAssertNil(trigger(r.exceptions[0])["if-domain"], "the domain limit is dropped, so it covers more")
        XCTAssertEqual(trigger(r.exceptions[1])["resource-type"] as? [String], ["script"])
    }

    func testModifierOnlyExceptionsAreLeftOut() {
        // These only cancel cosmetic filtering or a modifier; as network exceptions they'd unblock trackers.
        let r = FilterList.convert("""
        @@||www.google.com^$specifichide
        @@||ads.test^$redirect
        @@||x.test^$csp=script-src 'none'
        /(regex)/
        @@/regex-exception/
        """)
        XCTAssertTrue(r.exceptions.isEmpty)
        XCTAssertEqual(r.skippedExceptions, 4)
        XCTAssertEqual(r.widenedExceptions, 0)
    }

    func testURLBlockIsASiteException() throws {
        let ex = try XCTUnwrap(FilterList.network("@@||bank.example^$urlblock"))
        XCTAssertEqual(trigger(ex)["if-domain"] as? [String], ["*bank.example"])
    }

    // H6
    func testManyExceptionsAreRejectedQuickly() {
        var r = FilterList.Result()
        let rule: [String: Any] = ["trigger": ["url-filter": "x"], "action": ["type": "block"]]
        let ex: [String: Any] = ["trigger": ["url-filter": "y"], "action": ["type": "ignore-previous-rules"]]
        r.rules = Array(repeating: rule, count: 40_000)
        r.exceptions = Array(repeating: ex, count: 40_000)
        let start = Date()
        XCTAssertThrowsError(try FilterList.chunks(r, allow: []))
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)

        r.exceptions = Array(repeating: ex, count: 19_000)
        let chunks = try? FilterList.chunks(r, allow: [])
        XCTAssertEqual(chunks?.count, 2, "21,000 rules per list with 19,000 exceptions")
        XCTAssertTrue(chunks?.allSatisfy { $0.count <= 40_000 } ?? false)

        r.exceptions = []
        r.rules = Array(repeating: rule, count: 40_000 * 12 + 1)
        XCTAssertThrowsError(try FilterList.chunks(r, allow: []), "too many lists")
    }

    // M3
    func testIncompleteUpdateKeepsWorkingRules() {
        XCTAssertFalse(ContentBlocker.isComplete(failed: 0, sourceCount: 1, compiled: 1, expected: 2))
        XCTAssertTrue(ContentBlocker.isComplete(failed: 0, sourceCount: 2, compiled: 3))
        XCTAssertFalse(ContentBlocker.isComplete(failed: 1, sourceCount: 2, compiled: 2))
        XCTAssertFalse(ContentBlocker.isComplete(failed: 0, sourceCount: 0, compiled: 0))
        XCTAssertFalse(ContentBlocker.shouldReplace(complete: false, haveActive: true))
        XCTAssertTrue(ContentBlocker.shouldReplace(complete: false, haveActive: false), "something beats nothing")
        XCTAssertTrue(ContentBlocker.shouldReplace(complete: true, haveActive: true))
    }

    // M1
    func testSavedListsAreInstalledBeforePagesLoad() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("arclite-cb-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let filters = root.appendingPathComponent("filters")
        try FileManager.default.createDirectory(at: filters, withIntermediateDirectories: true)

        // Nothing saved: ready at once.
        XCTAssertTrue(ContentBlocker(directory: root).isReady)

        let store = try XCTUnwrap(WKContentRuleListStore(url: filters.appendingPathComponent("compiled")))
        let compiled = expectation(description: "compiled")
        store.compileContentRuleList(forIdentifier: "arclite-test-0",
                                     encodedContentRuleList: #"[{"trigger":{"url-filter":"ads"},"action":{"type":"block"}}]"#) { l, _ in
            XCTAssertNotNil(l); compiled.fulfill()
        }
        wait(for: [compiled], timeout: 10)
        try JSONEncoder().encode(["arclite-test-0"]).write(to: filters.appendingPathComponent("active.json"))

        let blocker = ContentBlocker(directory: root)
        XCTAssertFalse(blocker.isReady)
        let ready = expectation(description: "ready")
        var listsWhenReady = -1
        blocker.whenReady(timeout: 10) { listsWhenReady = blocker.lists.count; ready.fulfill() }
        wait(for: [ready], timeout: 10)
        XCTAssertEqual(listsWhenReady, 1)

        // A saved id that no longer exists: ready, nothing installed.
        try JSONEncoder().encode(["arclite-gone-0"]).write(to: filters.appendingPathComponent("active.json"))
        let b2 = ContentBlocker(directory: root)
        let r2 = expectation(description: "ready 2")
        b2.whenReady(timeout: 10) { r2.fulfill() }
        wait(for: [r2], timeout: 10)
        XCTAssertTrue(b2.lists.isEmpty)
    }
}

final class GenericHideExceptionTests: XCTestCase {
    func testGenericHidingIsOffOnExemptedSites() throws {
        let r = FilterList.convert("""
        ##.ad-banner
        ##.promo
        accounts.google.com#@#.promo
        @@||accounts.google.com^$generichide
        @@||github.com^$elemhide
        @@||weird^path.test^$generichide
        """)
        XCTAssertEqual(FilterList.genericHideException("@@||github.com^$ghide"), "github.com")
        XCTAssertNil(FilterList.genericHideException("@@||github.com^$generichide,script"))
        let triggers = r.rules.compactMap { $0["trigger"] as? [String: Any] }
        XCTAssertFalse(triggers.isEmpty)
        for t in triggers {
            let unless = try XCTUnwrap(t["unless-domain"] as? [String])
            XCTAssertTrue(unless.contains("*accounts.google.com") && unless.contains("*github.com"), "\(unless)")
        }
        XCTAssertEqual(r.skippedExceptions, 1, "the one with a non-domain pattern")
    }
}
