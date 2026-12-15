import XCTest
import WebKit
@testable import ArcLite

final class NavigationPolicyTests: XCTestCase {
    let web = URL(string: "https://example.com/a")!

    func testCommandClickAndMiddleClickOpenInBackground() {
        XCTAssertTrue(NavigationPolicy.opensInBackground(modifiers: .command, buttonNumber: 1, type: .linkActivated, url: web))
        // WebKit reports buttons as a mask: middle is 4, right is 2.
        XCTAssertTrue(NavigationPolicy.opensInBackground(modifiers: [], buttonNumber: 4, type: .linkActivated, url: web))
        XCTAssertFalse(NavigationPolicy.opensInBackground(modifiers: [], buttonNumber: 2, type: .linkActivated, url: web))
        XCTAssertFalse(NavigationPolicy.opensInBackground(modifiers: [], buttonNumber: 1, type: .linkActivated, url: web))
    }

    func testBackgroundTabsOnlyForWebLinkClicks() {
        XCTAssertFalse(NavigationPolicy.opensInBackground(modifiers: .command, buttonNumber: 1, type: .other, url: web))
        XCTAssertFalse(NavigationPolicy.opensInBackground(modifiers: .command, buttonNumber: 1, type: .formSubmitted, url: web))
        XCTAssertFalse(NavigationPolicy.opensInBackground(modifiers: .command, buttonNumber: 1, type: .linkActivated,
                                                          url: URL(string: "mailto:a@b.c")))
        XCTAssertFalse(NavigationPolicy.opensInBackground(modifiers: .command, buttonNumber: 1, type: .linkActivated, url: nil))
    }

    func testExternalSchemes() {
        for s in ["mailto:a@b.c", "tel:+15551234", "zoommtg://zoom.us/join?confno=1", "slack://open", "facetime:x", "itms-apps://x"] {
            XCTAssertTrue(NavigationPolicy.isExternal(URL(string: s)!), s)
        }
        for s in ["https://a.com", "HTTP://a.com", "about:blank", "data:text/plain,hi", "blob:https://a.com/1", "file:///tmp/x"] {
            XCTAssertFalse(NavigationPolicy.isExternal(URL(string: s)!), s)
        }
    }

    func testAttachmentDisposition() {
        XCTAssertTrue(NavigationPolicy.isAttachment("attachment; filename=\"a.pdf\""))
        XCTAssertTrue(NavigationPolicy.isAttachment(" Attachment"))
        XCTAssertFalse(NavigationPolicy.isAttachment("inline; filename=a.pdf"))
        XCTAssertFalse(NavigationPolicy.isAttachment(nil))
    }

    func testDownloadNamesAreSafeAndUnique() {
        let dir = URL(fileURLWithPath: "/tmp/dl")
        let none: (URL) -> Bool = { _ in false }
        XCTAssertEqual(NavigationPolicy.downloadDestination(suggested: "report.pdf", in: dir, taken: none).path, "/tmp/dl/report.pdf")
        XCTAssertEqual(NavigationPolicy.downloadDestination(suggested: "../../etc/passwd", in: dir, taken: none).path, "/tmp/dl/_.._etc_passwd")
        XCTAssertEqual(NavigationPolicy.downloadDestination(suggested: ".zshrc", in: dir, taken: none).path, "/tmp/dl/zshrc")
        XCTAssertEqual(NavigationPolicy.downloadDestination(suggested: "  ", in: dir, taken: none).path, "/tmp/dl/download")
        let taken: Set<String> = ["/tmp/dl/report.pdf", "/tmp/dl/report 2.pdf", "/tmp/dl/notes"]
        XCTAssertEqual(NavigationPolicy.downloadDestination(suggested: "report.pdf", in: dir) { taken.contains($0.path) }.path,
                       "/tmp/dl/report 3.pdf")
        XCTAssertEqual(NavigationPolicy.downloadDestination(suggested: "notes", in: dir) { taken.contains($0.path) }.path,
                       "/tmp/dl/notes 2")
    }

    func testDialogTitleNamesTheSite() {
        XCTAssertEqual(NavigationPolicy.dialogTitle(host: "example.com"), "example.com says")
        XCTAssertEqual(NavigationPolicy.dialogTitle(host: ""), "This page says")
        XCTAssertEqual(NavigationPolicy.dialogTitle(host: nil), "This page says")
    }

    func testSiteHandlesMultiPartSuffixes() {
        XCTAssertEqual(NavigationPolicy.site("news.bbc.co.uk"), "bbc.co.uk")
        XCTAssertNotEqual(NavigationPolicy.site("example.co.uk"), NavigationPolicy.site("another.co.uk"))
        XCTAssertEqual(NavigationPolicy.site("mail.google.com"), "google.com")
        XCTAssertEqual(NavigationPolicy.site("WWW.Example.COM."), "example.com")
        XCTAssertEqual(NavigationPolicy.site("a.b.example.com.au"), "example.com.au")
        XCTAssertNotEqual(NavigationPolicy.site("alice.github.io"), NavigationPolicy.site("bob.github.io"))
        XCTAssertEqual(NavigationPolicy.site("192.168.1.10"), "192.168.1.10")
        XCTAssertNotEqual(NavigationPolicy.site("10.0.0.1"), NavigationPolicy.site("10.0.0.2"))
        XCTAssertEqual(NavigationPolicy.site("localhost"), "localhost")
        XCTAssertEqual(NavigationPolicy.site("co.uk"), "co.uk")
        XCTAssertEqual(NavigationPolicy.site(nil), "")
    }
}
