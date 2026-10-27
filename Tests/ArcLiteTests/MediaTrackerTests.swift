import WebKit
import XCTest
@testable import ArcLite

final class MediaTrackerTests: XCTestCase {
    private final class Sink: NSObject, WKScriptMessageHandler {
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {}
    }

    /// Weak reference to a controller after `body` ran on it and every strong reference was dropped.
    private func survivor(_ body: (WKUserContentController) -> Void) -> WKUserContentController? {
        let sink = Sink()
        weak var weakUCC: WKUserContentController?
        autoreleasepool {
            let cfg = WKWebViewConfiguration()
            MediaTracker.install(on: cfg, handler: sink)
            weakUCC = cfg.userContentController
            body(cfg.userContentController)
        }
        return weakUCC
    }

    func testUninstallReleasesController() {
        XCTAssertNil(survivor { MediaTracker.uninstall(from: $0) })
    }

    func testControllerWithHandlerIsRetainedByWebKit() throws {
        // Documents why uninstall exists. If WebKit stops retaining it, uninstall is harmless.
        if survivor({ _ in }) == nil { throw XCTSkip("this WebKit no longer retains the controller") }
    }
}
