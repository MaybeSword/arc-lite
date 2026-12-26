import JavaScriptCore
import XCTest
@testable import ArcLite

final class SiteTweaksTests: XCTestCase {
    func testYouTubeEnforcement() throws {
        let js = try XCTUnwrap(JSContext())
        js.exceptionHandler = { _, error in XCTFail(error?.toString() ?? "JavaScript error") }
        js.evaluateScript("""
        const window = this, location = {hostname:'www.youtube.com'}, listeners = {};
        const flags = {enable_adblock_detection:true, age_enforcement:true};
        window.ytcfg = {get:key => key === 'EXPERIMENT_FLAGS' ? flags : null};
        class Response {}
        function setInterval() {}
        let notify, options, removed = 0, resumed = 0;
        class MutationObserver {
            constructor(callback) { notify = callback; }
            observe(target, opts) { if (target === document) options = opts; }
        }
        const video = {paused:true, play(){ resumed++; return Promise.resolve(); }};
        const player = {classList:{remove(){}}, querySelector:()=>video};
        const style = {overflow:'hidden', removeProperty(k){ delete this[k]; }};
        const document = {
            body:{style}, addEventListener(k,f){ listeners[k] = f; },
            querySelector:s=>s === '.html5-video-player' ? player : null,
            querySelectorAll:()=>[], createTreeWalker:()=>({nextNode:()=>false})
        };
        const NodeFilter = {SHOW_ELEMENT:1};
        const box = {remove(){ removed++; }, closest(){ return this; }, getAttribute:()=>null};
        function insert(localName, textContent) {
            box.textContent = textContent;
            const node = {localName, nodeType:1, isConnected:true, parentElement:box,
                          matches:()=>false, closest:()=>box, getAttribute:()=>null};
            notify([{addedNodes:[node]}]);
        }
        """)
        js.evaluateScript(SiteTweaks.youtubeAdsScript)
        js.evaluateScript("listeners.DOMContentLoaded()")
        XCTAssertTrue(js.evaluateScript("!flags.enable_adblock_detection && flags.age_enforcement")!.toBool())
        XCTAssertTrue(js.evaluateScript("options.childList && options.subtree")!.toBool())
        js.evaluateScript("insert('span', 'Save to playlist')")
        XCTAssertTrue(js.evaluateScript("removed === 0 && style.overflow === 'hidden'")!.toBool())
        js.evaluateScript("listeners.playing({target:video}); insert('ytd-enforcement-message-view-model', '')")
        XCTAssertTrue(js.evaluateScript("removed === 1 && resumed === 1 && !style.overflow")!.toBool())
        js.evaluateScript("let now = 0; Date.now = () => now; listeners.pause({target:video}); now = 1000")
        js.evaluateScript("insert('span', 'You may be using an ad blocker')")
        XCTAssertTrue(js.evaluateScript("removed === 2 && resumed === 1")!.toBool())
        js.evaluateScript("insert('span', 'Video player will be blocked after 3 videos')")
        XCTAssertTrue(js.evaluateScript("removed === 3")!.toBool())
    }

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
