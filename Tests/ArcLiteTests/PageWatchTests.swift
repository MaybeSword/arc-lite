import XCTest
import JavaScriptCore
@testable import ArcLite

final class PageWatchTests: XCTestCase {
    // MARK: Normalization and diff

    func testNormalizeCollapsesWhitespaceAndBlankLines() {
        XCTAssertEqual(PageWatch.normalize("  Hello \t  world \r\n\r\n Second\tline  \r Third "),
                       "Hello world\nSecond line\nThird")
        XCTAssertEqual(PageWatch.normalize("\n \n\t\n"), "")
    }

    func testNormalizeBoundsVeryLargePages() {
        let line = String(repeating: "a", count: 99)
        let text = Array(repeating: line, count: 3_000).joined(separator: "\n")
        let normalized = PageWatch.normalize(text)
        XCTAssertLessThanOrEqual(normalized.count, PageWatch.maxTextLength)
        XCTAssertFalse(normalized.hasSuffix("\n"))
        XCTAssertTrue(normalized.hasPrefix(line))
    }

    func testChangeIgnoresLayoutOnlyDifferences() {
        XCTAssertNil(PageWatch.change(from: "Alpha\nBeta", to: "  Alpha \n\n Beta\t"))
        XCTAssertNil(PageWatch.change(from: "", to: "\n \n"))
    }

    func testChangeFindsAddedRemovedAndReplacedLines() {
        XCTAssertNil(PageWatch.change(from: "one\ntwo\nthree", to: "one\ntwo\nthree"))

        let added = PageWatch.change(from: "one\nthree", to: "one\ntwo\nthree")
        XCTAssertEqual(added, PageWatch.Change(added: ["two"], removed: []))
        XCTAssertEqual(added?.summary, "1 line added")
        XCTAssertEqual(added?.preview, "two")

        let removed = PageWatch.change(from: "one\ntwo\nthree", to: "one\nthree")
        XCTAssertEqual(removed, PageWatch.Change(added: [], removed: ["two"]))
        XCTAssertEqual(removed?.summary, "1 line removed")

        let replaced = PageWatch.change(from: "keep\nold\nkeep2", to: "keep\nnew\nkeep2")
        XCTAssertEqual(replaced, PageWatch.Change(added: ["new"], removed: ["old"]))
        XCTAssertEqual(replaced?.summary, "1 added, 1 removed")
    }

    func testChangeCountsMultipleLinesAndKeepsOrder() {
        let change = PageWatch.change(from: "a\nb\nc\nd", to: "a\nx\ny\nd\ne")
        XCTAssertEqual(change?.removed, ["b", "c"])
        XCTAssertEqual(change?.added, ["x", "y", "e"])
        XCTAssertEqual(change?.added.count, 3)
        XCTAssertEqual(change?.removed.count, 2)
        XCTAssertEqual(change?.summary, "3 added, 2 removed")
    }

    func testChangePreviewShortensLongLines() {
        let long = String(repeating: "x", count: 200)
        let body = PageWatch.notificationBody(for: PageWatch.Change(added: [long], removed: []))
        XCTAssertTrue(body.hasPrefix("1 line added — "))
        XCTAssertTrue(body.hasSuffix("…"))
        XCTAssertLessThan(body.count, 130)
    }

    // MARK: Extraction

    func testParseExtraction() {
        XCTAssertEqual(PageWatch.parseExtraction(["text": "hello"]), .success("hello"))
        XCTAssertEqual(PageWatch.parseExtraction(["text": ""]), .success(""))
        XCTAssertEqual(PageWatch.parseExtraction(["error": "badSelector"]), .failure(.badSelector))
        XCTAssertEqual(PageWatch.parseExtraction(["error": "selectorNotFound"]), .failure(.selectorNotFound))
        XCTAssertEqual(PageWatch.parseExtraction(["error": "other"]), .failure(.malformed))
        XCTAssertEqual(PageWatch.parseExtraction(["nope": "x"]), .failure(.malformed))
        XCTAssertEqual(PageWatch.parseExtraction(nil), .failure(.malformed))
        XCTAssertEqual(PageWatch.parseExtraction(#"{"text":"from json"}"#), .success("from json"))
    }

    func testExtractionScriptInJavaScriptCore() {
        let ctx = JSContext()!
        ctx.evaluateScript(#"""
        var document = {
          body: { innerText: "Hello   world\n\n  Second line  " },
          documentElement: { innerText: "fallback" },
          querySelectorAll: function(sel) {
            if (sel === "bad[") throw new Error("bad selector");
            if (sel === ".missing") return [];
            if (sel === ".title") return [{ innerText: "  First \n" }, { textContent: "Second" }];
            if (sel === "quo\"te\\slash") return [{ innerText: "escaped" }];
            return [];
          }
        };
        """#)
        let whole = ctx.evaluateScript(PageWatch.extractionScript(selector: ""))!
        XCTAssertEqual(whole.forProperty("text")?.toString(), "Hello   world\n\n  Second line  ")

        let title = ctx.evaluateScript(PageWatch.extractionScript(selector: ".title"))!
        XCTAssertEqual(title.forProperty("text")?.toString(), "  First \n\nSecond")

        let bad = ctx.evaluateScript(PageWatch.extractionScript(selector: "bad["))!
        XCTAssertEqual(bad.forProperty("error")?.toString(), "badSelector")

        let missing = ctx.evaluateScript(PageWatch.extractionScript(selector: ".missing"))!
        XCTAssertEqual(missing.forProperty("error")?.toString(), "selectorNotFound")

        let escaped = ctx.evaluateScript(PageWatch.extractionScript(selector: "quo\"te\\slash"))!
        XCTAssertEqual(escaped.forProperty("text")?.toString(), "escaped")
    }

    // MARK: Schedule

    func testIntervalParsingAndBounds() {
        XCTAssertEqual(PageWatch.interval(minutesText: "5"), 300)
        XCTAssertEqual(PageWatch.interval(minutesText: " 1 "), 60)
        XCTAssertEqual(PageWatch.interval(minutesText: "1.5"), 90)
        XCTAssertEqual(PageWatch.interval(minutesText: "10080"), PageWatch.maxInterval)
        for bad in ["", "0", "0.5", "-1", "abc", "nan", "inf", "10081"] {
            XCTAssertNil(PageWatch.interval(minutesText: bad), bad)
        }
        XCTAssertEqual(PageWatch.configuredInterval(0), PageWatch.defaultInterval)
        XCTAssertEqual(PageWatch.configuredInterval(-5), PageWatch.defaultInterval)
        XCTAssertEqual(PageWatch.configuredInterval(10), 60)
        XCTAssertEqual(PageWatch.configuredInterval(120), 120)
        XCTAssertEqual(PageWatch.configuredInterval(1_000_000), PageWatch.maxInterval)
        XCTAssertEqual(PageWatch.minutesInput(300), "5")
        XCTAssertEqual(PageWatch.intervalLabel(300), "5 min")
        XCTAssertEqual(PageWatch.intervalLabel(90), "1.5 min")
    }

    func testDueWatchesUseLastCheckedAndInterval() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        var watch = PageWatch.Watch(url: "https://example.com", interval: 300)
        XCTAssertTrue(PageWatch.isDue(watch, now: start), "never checked is due")
        XCTAssertEqual(PageWatch.nextCheck(watch), .distantPast.addingTimeInterval(300))

        watch.lastChecked = start
        XCTAssertFalse(PageWatch.isDue(watch, now: start.addingTimeInterval(299)))
        XCTAssertTrue(PageWatch.isDue(watch, now: start.addingTimeInterval(300)))
        XCTAssertFalse(PageWatch.isDue(watch, now: start.addingTimeInterval(-10)), "clock moved backwards")

        let other = PageWatch.Watch(url: "https://example.org", interval: 60, lastChecked: start)
        XCTAssertEqual(PageWatch.due([watch, other], now: start.addingTimeInterval(60)).map(\.url),
                       ["https://example.org"])
        XCTAssertEqual(PageWatch.due([watch, other], now: start.addingTimeInterval(300)).map(\.url),
                       ["https://example.com", "https://example.org"])
        // Even an edited interval below a minute checks at most once a minute.
        var fast = PageWatch.Watch(url: "https://fast.test", interval: 1, lastChecked: start)
        XCTAssertFalse(PageWatch.isDue(fast, now: start.addingTimeInterval(30)))
        XCTAssertTrue(PageWatch.isDue(fast, now: start.addingTimeInterval(60)))
        fast.interval = .nan
        XCTAssertEqual(PageWatch.effectiveInterval(fast), PageWatch.defaultInterval)
    }

    // MARK: Notifications and persistence

    func testNotificationText() {
        let watch = PageWatch.Watch(url: "https://example.com/a", title: "Example Page")
        XCTAssertEqual(PageWatch.notificationTitle(for: watch), "Page changed: Example Page")
        let untitled = PageWatch.Watch(url: "https://example.com/a", title: "  ")
        XCTAssertEqual(PageWatch.notificationTitle(for: untitled), "Page changed: example.com")
        let body = PageWatch.notificationBody(for: PageWatch.Change(added: ["New line"], removed: []))
        XCTAssertEqual(body, "1 line added — New line")
        let removed = PageWatch.notificationBody(for: PageWatch.Change(added: [], removed: ["Gone"]))
        XCTAssertEqual(removed, "1 line removed — Gone")
    }

    func testStorePersistsAndUpdatesWatches() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("arclite-watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("page-watches.json")
        let id = UUID(), storeID = UUID()
        let created = Date(timeIntervalSince1970: 1_700_000_000)
        let checked = Date(timeIntervalSince1970: 1_700_000_060)
        var watch = PageWatch.Watch(id: id, url: "https://example.com/status", title: "Status",
                                    selector: "#status", interval: 120, space: "Work", storeID: storeID,
                                    text: "All good", createdAt: created, lastChecked: checked)
        let store = PageWatchStore(file: file)
        XCTAssertTrue(store.upsert(watch))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))

        let reloaded = PageWatchStore(file: file)
        XCTAssertEqual(reloaded.watches.count, 1)
        XCTAssertEqual(reloaded.watches[0].id, id)
        XCTAssertEqual(reloaded.watches[0].url, watch.url)
        XCTAssertEqual(reloaded.watches[0].selector, "#status")
        XCTAssertEqual(reloaded.watches[0].interval, 120)
        XCTAssertEqual(reloaded.watches[0].space, "Work")
        XCTAssertEqual(reloaded.watches[0].storeID, storeID)
        XCTAssertEqual(reloaded.watches[0].text, "All good")
        XCTAssertEqual(reloaded.watches[0].createdAt, created)
        XCTAssertEqual(reloaded.watches[0].lastChecked, checked)

        // Same URL and selector updates in place instead of adding a duplicate.
        watch.interval = 300
        watch.text = "All better"
        XCTAssertFalse(store.upsert(watch))
        XCTAssertEqual(store.watches.count, 1)
        XCTAssertEqual(store.watches[0].interval, 300)
        XCTAssertEqual(store.watches[0].text, "All better")

        // A different selector on the same page is its own watch.
        let second = PageWatch.Watch(url: watch.url, selector: ".other", interval: 60, storeID: storeID, text: "x")
        XCTAssertTrue(store.upsert(second))
        XCTAssertEqual(store.watches.count, 2)
        XCTAssertEqual(PageWatchStore(file: file).watches.count, 2)

        // update(id:) edits and saves.
        let updated = store.update(id: id) { $0.lastError = "offline" }
        XCTAssertEqual(updated?.lastError, "offline")
        XCTAssertEqual(PageWatchStore(file: file).watches.first { $0.id == id }?.lastError, "offline")

        let other = PageWatch.Watch(url: watch.url, selector: watch.selector, storeID: UUID())
        XCTAssertTrue(store.upsert(other))
        XCTAssertEqual(store.remove(url: watch.url, storeID: storeID), 2)
        XCTAssertEqual(store.watches, [other])
        XCTAssertEqual(store.remove(url: watch.url, storeID: other.storeID!), 1)
        XCTAssertTrue(store.watches.isEmpty)
        XCTAssertTrue(PageWatchStore(file: file).watches.isEmpty)
    }

    func testStoreToleratesCorruptOrNonWebFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("arclite-watch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("page-watches.json")
        try Data("not json".utf8).write(to: file)
        XCTAssertTrue(PageWatchStore(file: file).watches.isEmpty)

        let json = """
        [{"id":"\(UUID().uuidString)","url":"mailto:a@b.test","interval":300,"text":"x","createdAt":"2026-01-01T00:00:00Z"},
         {"url":"https://example.com"}]
        """
        try Data(json.utf8).write(to: file)
        let loaded = PageWatchStore(file: file)
        XCTAssertEqual(loaded.watches.map(\.url), ["https://example.com"])
        XCTAssertEqual(loaded.watches.first?.interval, PageWatch.defaultInterval)
    }
}
