import XCTest
@testable import ArcLite

final class ContinuityTests: XCTestCase {
    func testPopupKeepsTitleBarOnScreen() {
        XCTAssertEqual(NavigationPolicy.popupSize(width: 1, height: 9999, screen: CGSize(width: 1024, height: 768)),
                       CGSize(width: 320, height: 728))
        XCTAssertEqual(NavigationPolicy.popupSize(width: 480, height: nil, screen: nil), CGSize(width: 480, height: 680))
    }

    func testRecentlyClosedSurvivesRelaunchAndRespectsLimit() throws {
        var state = SavedState()
        let tabs = ["one", "two"].map { ClosedStacks.ClosedTab(url: "https://example.org/" + $0, space: "Home", title: $0) }
        state.recentlyClosed = ClosedStacks(tabs: tabs).bounded(maxTabs: 1)
        let restored = try JSONDecoder().decode(SavedState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(restored.recentlyClosed?.tabs, [tabs[1]])
        XCTAssertEqual(restored.recentlyClosed?.bounded(maxTabs: 0).tabs, [])
    }

    func testDownloadsDeduplicateAndClearWithoutDeletingFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("downloads.json")
        let url = dir.appendingPathComponent("sample.txt")
        try Data().write(to: url)
        let list = DownloadList(file: file)
        list.remember(url)
        list.remember(url)
        XCTAssertEqual(DownloadList(file: file).finished, [url])
        list.clear()
        XCTAssertTrue(DownloadList(file: file).finished.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }
}

final class PopupBlockingTests: XCTestCase {
    func popup(link: Bool = false, sized: Bool = false, main: Bool = true, opener: String = "www.stream.example",
               frame: String? = nil, target: String?) -> Bool {
        NavigationPolicy.isAdPopup(linkClick: link, sized: sized, fromMainFrame: main,
                                   openerHost: opener, frameHost: frame ?? opener, targetHost: target)
    }

    func testScriptOpenedTabToAnotherSiteIsBlocked() {
        XCTAssertTrue(popup(target: "ads.casino.example"))
    }

    func testLinksSameSiteAndSignInPopupsOpen() {
        XCTAssertFalse(popup(link: true, target: "news.other.example"))
        XCTAssertFalse(popup(target: "player.stream.example"))
        XCTAssertFalse(popup(sized: true, target: "accounts.google.com"))
        XCTAssertFalse(popup(target: nil))
    }

    func testAnythingFromACrossSiteFrameIsBlocked() {
        XCTAssertTrue(popup(sized: true, main: false, frame: "cdn.adnetwork.example", target: "www.stream.example"))
        XCTAssertFalse(popup(sized: true, main: false, frame: "embed.stream.example", target: "pay.stream.example"))
    }

    func testAllowListMatchesSubdomains() {
        XCTAssertTrue(NavigationPolicy.hostMatches("mail.example.com", "example.com"))
        XCTAssertFalse(NavigationPolicy.hostMatches("badexample.com", "example.com"))
    }
}
