import Foundation

/// Pure rules for the sidebar mini-player and the media keys. The browser gathers one `TabState`
/// per tab, asks this type which tab the mini-player shows, and applies the answer.
enum MiniPlayer {
    /// A media key or mini-player button.
    enum Command: Equatable { case play, pause, toggle, stop }

    /// What the mini-player knows about one tab at decision time.
    struct TabState: Equatable {
        var id: UUID
        /// Has a live web view.
        var loaded: Bool
        /// Page muted with mute-tab (not audible even while its elements play).
        var muted: Bool
        /// Any frame reports audible playback (MediaTracker).
        var playing: Bool
        /// When the tab last started playing. nil = it never played.
        var startedAt: Date?

        init(id: UUID = UUID(), loaded: Bool = true, muted: Bool = false, playing: Bool = false, startedAt: Date? = nil) {
            self.id = id; self.loaded = loaded; self.muted = muted; self.playing = playing; self.startedAt = startedAt
        }
    }

    /// The tab the mini-player and media keys control, and whether the user paused it.
    struct State: Equatable {
        var current: UUID?
        var paused: Bool
        init(current: UUID? = nil, paused: Bool = false) { self.current = current; self.paused = paused }
    }

    /// Recomputes the chosen tab after tabs started or stopped playing, were muted, loaded or closed.
    /// - The most recently started playing tab wins, so the latest sound is what the player shows.
    /// - `pauseInFlight` is the tab whose pause was just asked for: its last "playing" reports may
    ///   still be on the way, so it is treated as paused until its next report.
    /// - When nothing is playing, a tab paused from the mini-player (or media keys) stays chosen
    ///   so it can be resumed, as long as it is still loaded, unmuted and has played before.
    static func resolve(_ state: State, tabs: [TabState], pauseInFlight: UUID? = nil) -> State {
        let alive = tabs.filter { $0.loaded && !$0.muted }
        let playing = alive.filter { $0.playing && $0.id != pauseInFlight }
        if let newest = playing.max(by: { ($0.startedAt ?? .distantPast) < ($1.startedAt ?? .distantPast) }) {
            return State(current: newest.id, paused: false)
        }
        if let id = state.current, state.paused, alive.contains(where: { $0.id == id && $0.startedAt != nil }) {
            return State(current: id, paused: true)
        }
        return State()
    }

    /// Whether a sidebar should show the row: the chosen tab is not on screen in that window.
    static func shows(current: UUID?, visible: Set<UUID>) -> Bool {
        guard let current else { return false }
        return !visible.contains(current)
    }
}
