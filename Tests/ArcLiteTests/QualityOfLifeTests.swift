import XCTest
@testable import ArcLite

final class QualityOfLifeTests: XCTestCase {
    private func clean(_ s: String) -> String { LinkCleaner.clean(URL(string: s)!).absoluteString }

    func testTrackingParametersRemoved() {
        XCTAssertEqual(clean("https://example.com/a?utm_source=x&utm_medium=y&id=7"), "https://example.com/a?id=7")
        XCTAssertEqual(clean("https://example.com/?fbclid=abc"), "https://example.com/")
        XCTAssertEqual(clean("https://shop.test/p?gclid=1&color=red&UTM_Campaign=z"), "https://shop.test/p?color=red")
        XCTAssertEqual(clean("https://youtu.be/dQw4w9WgXcQ?si=abc123"), "https://youtu.be/dQw4w9WgXcQ")
        XCTAssertEqual(clean("https://www.youtube.com/watch?v=abc&si=x&t=42"), "https://www.youtube.com/watch?v=abc&t=42")
        XCTAssertEqual(clean("https://open.spotify.com/track/1?si=zz"), "https://open.spotify.com/track/1")
    }

    func testNormalLinksUntouched() {
        for s in ["https://example.com/search?q=si&s=1", "https://www.google.com/search?q=utm", "https://x.test/?t=5",
                  "https://example.com/", "mailto:a@b.test?subject=utm_source"] {
            XCTAssertEqual(clean(s), s, s)
        }
    }

    func testSyncOnlyAppliesNewerFilesFromOtherMacs() {
        let now = Date()
        let f = PinnedSyncFile(device: "other", saved: now, spaces: [:])
        XCTAssertTrue(SyncStore.shouldApply(f, device: "me", lastSeen: now.addingTimeInterval(-60)))
        XCTAssertFalse(SyncStore.shouldApply(f, device: "me", lastSeen: now), "already seen")
        XCTAssertFalse(SyncStore.shouldApply(PinnedSyncFile(device: "me", saved: now, spaces: [:]), device: "me", lastSeen: .distantPast),
                       "this Mac's own file")
    }

    func testNewActionsAreKnown() {
        for a in ["copy-markdown", "duplicate-tab", "close-other-tabs", "mute-tab", "picture-in-picture", "reader-mode",
                  "translate-page", "split-view", "keep-little-window"] {
            XCTAssertTrue(Schema.actions.contains(a), a)
        }
    }
}
