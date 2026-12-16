import XCTest
@testable import ArcLite

final class SiteTweaksTests: XCTestCase {
    func d(_ s: String, _ t: SiteTweaks = SiteTweaks()) -> SiteTweaks.Decision { t.decide(URL(string: s)!) }

    func testYouTubeShortsOpenAsVideos() {
        XCTAssertEqual(d("https://www.youtube.com/shorts/abc123"), .redirect(URL(string: "https://www.youtube.com/watch?v=abc123")!))
        XCTAssertEqual(d("https://m.youtube.com/shorts/XyZ?feature=share"), .redirect(URL(string: "https://www.youtube.com/watch?v=XyZ")!))
        XCTAssertEqual(d("https://www.youtube.com/watch?v=abc"), .allow)
        XCTAssertEqual(d("https://www.youtube.com/shorts"), .allow)
        var off = SiteTweaks(); off.youtubeShorts = false
        XCTAssertEqual(d("https://www.youtube.com/shorts/abc123", off), .allow)
    }

    func testInstagramReelsBlocked() {
        for u in ["https://www.instagram.com/reels/", "https://instagram.com/reel/C1abc/", "https://www.instagram.com/someone/reels/",
                  "https://www.instagram.com/someone/reel/C1abc/"] {
            guard case .block = d(u) else { return XCTFail(u) }
        }
        XCTAssertEqual(d("https://www.instagram.com/"), .allow)
        XCTAssertEqual(d("https://www.instagram.com/p/C1abc/"), .allow)
        XCTAssertEqual(d("https://www.instagram.com/direct/inbox/"), .allow)
        XCTAssertEqual(d("https://notinstagram.com/reels/"), .allow)
        var off = SiteTweaks(); off.instagramReels = false
        XCTAssertEqual(d("https://www.instagram.com/reels/", off), .allow)
    }

    func testTikTokFeedBlocked() {
        for u in ["https://www.tiktok.com/", "https://www.tiktok.com/foryou", "https://www.tiktok.com/following", "https://www.tiktok.com/explore"] {
            guard case .block = d(u) else { return XCTFail(u) }
        }
        XCTAssertEqual(d("https://www.tiktok.com/@someone/video/7300000000000000000"), .allow)
        XCTAssertEqual(d("https://www.tiktok.com/@someone"), .allow)
        var off = SiteTweaks(); off.tiktokScrolling = false
        XCTAssertEqual(d("https://www.tiktok.com/foryou", off), .allow)
    }

    func testVolumeSteps() {
        XCTAssertEqual(SiteTweaks.step(1, up: true), 1.25)
        XCTAssertEqual(SiteTweaks.step(1, up: false), 0.9)
        XCTAssertEqual(SiteTweaks.step(1.25, up: false), 1)
        XCTAssertEqual(SiteTweaks.step(0.1, up: false), 0)
        XCTAssertEqual(SiteTweaks.step(0, up: false), 0)
        XCTAssertEqual(SiteTweaks.step(5.9, up: true), 6)
        XCTAssertEqual(SiteTweaks.step(6, up: true), 6)
        XCTAssertEqual(SiteTweaks.step(0.9, up: true), 1)
    }
}
