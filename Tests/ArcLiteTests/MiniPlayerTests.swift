import XCTest
@testable import ArcLite

final class MiniPlayerTests: XCTestCase {
    private func tab(_ id: UUID, playing: Bool = false, muted: Bool = false, loaded: Bool = true, at: Date? = nil) -> MiniPlayer.TabState {
        MiniPlayer.TabState(id: id, loaded: loaded, muted: muted, playing: playing, startedAt: at)
    }

    func testNoPlayingTabsMeansNoPlayer() {
        let a = UUID()
        let state = MiniPlayer.resolve(.init(), tabs: [tab(a)])
        XCTAssertEqual(state, .init())
    }

    func testBackgroundTabPlayingIsChosen() {
        let a = UUID(), b = UUID()
        let now = Date()
        let state = MiniPlayer.resolve(.init(), tabs: [tab(a, at: now.addingTimeInterval(-10)), tab(b, playing: true, at: now)])
        XCTAssertEqual(state, .init(current: b, paused: false))
    }

    func testMostRecentlyStartedTabWins() {
        let a = UUID(), b = UUID()
        let now = Date()
        let tabs = [tab(a, playing: true, at: now.addingTimeInterval(-20)), tab(b, playing: true, at: now)]
        XCTAssertEqual(MiniPlayer.resolve(.init(), tabs: tabs), .init(current: b, paused: false))
        // Once b stops, the still-playing a takes over.
        let onlyA = [tab(a, playing: true, at: now.addingTimeInterval(-20)), tab(b, playing: false, at: now)]
        XCTAssertEqual(MiniPlayer.resolve(.init(current: b, paused: false), tabs: onlyA), .init(current: a, paused: false))
    }

    func testMutedUnloadedAndDeadTabsAreIgnored() {
        let a = UUID(), b = UUID(), c = UUID()
        let now = Date()
        let tabs = [tab(a, playing: true, muted: true, at: now), tab(b, playing: true, loaded: false, at: now),
                    tab(c, playing: true, at: now.addingTimeInterval(-5))]
        XCTAssertEqual(MiniPlayer.resolve(.init(), tabs: tabs), .init(current: c, paused: false))
    }

    func testPauseRequestKeepsTheTabChosenWhileItIsStillReportingPlaying() {
        let a = UUID()
        let now = Date()
        // The tab still says "playing" while the pause travels, but it is the one being paused.
        let tabs = [tab(a, playing: true, at: now)]
        let paused = MiniPlayer.State(current: a, paused: true)
        XCTAssertEqual(MiniPlayer.resolve(paused, tabs: tabs, pauseInFlight: a), paused)
    }

    func testPausedTabStaysChosenAfterItReportsPaused() {
        let a = UUID()
        let now = Date()
        let paused = MiniPlayer.State(current: a, paused: true)
        XCTAssertEqual(MiniPlayer.resolve(paused, tabs: [tab(a, playing: false, at: now)]), paused)
    }

    func testPausedTabIsDroppedWhenMutedUnloadedOrNeverPlayed() {
        let a = UUID()
        let now = Date()
        let paused = MiniPlayer.State(current: a, paused: true)
        XCTAssertEqual(MiniPlayer.resolve(paused, tabs: [tab(a, muted: true, at: now)]), .init())
        XCTAssertEqual(MiniPlayer.resolve(paused, tabs: [tab(a, loaded: false, at: now)]), .init())
        XCTAssertEqual(MiniPlayer.resolve(paused, tabs: [tab(a, at: nil)]), .init())
        XCTAssertEqual(MiniPlayer.resolve(paused, tabs: []), .init())
    }

    func testPlayingAgainClearsPausedState() {
        let a = UUID()
        let now = Date()
        let paused = MiniPlayer.State(current: a, paused: true)
        // A pause that failed: the tab is still playing once the request settles.
        XCTAssertEqual(MiniPlayer.resolve(paused, tabs: [tab(a, playing: true, at: now)]), .init(current: a, paused: false))
    }

    func testAnotherTabPlayingReplacesAPausedTab() {
        let a = UUID(), b = UUID()
        let now = Date()
        let paused = MiniPlayer.State(current: a, paused: true)
        let tabs = [tab(a, at: now.addingTimeInterval(-10)), tab(b, playing: true, at: now)]
        XCTAssertEqual(MiniPlayer.resolve(paused, tabs: tabs), .init(current: b, paused: false))
    }

    func testShowsOnlyWhenTheChosenTabIsNotOnScreen() {
        let a = UUID()
        XCTAssertFalse(MiniPlayer.shows(current: nil, visible: []))
        XCTAssertFalse(MiniPlayer.shows(current: a, visible: [a]))
        XCTAssertTrue(MiniPlayer.shows(current: a, visible: []))
        XCTAssertTrue(MiniPlayer.shows(current: a, visible: [UUID()]))
    }
}
