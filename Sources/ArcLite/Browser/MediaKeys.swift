import AppKit
import MediaPlayer
import WebKit

/// System media keys (play/pause/toggle/stop) and the Now Playing panel, through
/// MPRemoteCommandCenter. Commands are forwarded to `onCommand`; true means handled.
final class MediaKeys {
    private var tokens: [(MPRemoteCommand, Any)] = []
    private var enabled = false
    var onCommand: ((MiniPlayer.Command) -> Bool)?

    init() {
        let c = MPRemoteCommandCenter.shared()
        let handled: [(MPRemoteCommand, MiniPlayer.Command)] = [
            (c.playCommand, .play), (c.pauseCommand, .pause),
            (c.togglePlayPauseCommand, .toggle), (c.stopCommand, .stop),
        ]
        for (cmd, action) in handled {
            cmd.isEnabled = false
            let token = cmd.addTarget { [weak self] _ in
                guard let self else { return .noSuchContent }
                let run = { self.onCommand?(action) == true }
                let ok: Bool
                if Thread.isMainThread { ok = run() } else {
                    var value = false
                    DispatchQueue.main.sync { value = run() }
                    ok = value
                }
                return ok ? .success : .noSuchContent
            }
            tokens.append((cmd, token))
        }
        // Not a track list: no skipping, seeking or repeating.
        for cmd in [c.nextTrackCommand, c.previousTrackCommand, c.skipForwardCommand, c.skipBackwardCommand,
                    c.changePlaybackPositionCommand, c.seekForwardCommand, c.seekBackwardCommand] as [MPRemoteCommand] {
            cmd.isEnabled = false
        }
    }

    /// Turns the media keys and Now Playing entry on or off (the `mini-player` setting).
    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        for (cmd, _) in tokens { cmd.isEnabled = on }
        if !on { clear() }
    }

    /// Updates the Now Playing panel. A nil title removes the entry.
    func update(title: String?, artist: String?, playing: Bool) {
        guard enabled else { return }
        let center = MPNowPlayingInfoCenter.default()
        guard let title, !title.isEmpty else { clear(); return }
        center.nowPlayingInfo = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: artist?.isEmpty == false ? artist! : "ArcLite",
            MPNowPlayingInfoPropertyPlaybackRate: playing ? 1.0 : 0.0,
        ]
        center.playbackState = playing ? .playing : .paused
    }

    func clear() {
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = nil
        center.playbackState = .stopped
    }
}

// MARK: - BrowserController: mini-player state and media keys

extension BrowserController {
    func wireMediaKeys() {
        mediaKeys.onCommand = { [weak self] cmd in self?.handleMediaCommand(cmd) ?? false }
    }

    /// Called when the `mini-player` setting changes (and once at launch).
    func applyMiniPlayerSetting() {
        mediaKeys.setEnabled(config.bool("mini-player"))
        refreshMiniPlayer()
        rebuildSidebars()
    }

    /// The tab with `id`, if it is still open.
    func mediaTab(_ id: UUID?) -> Tab? {
        guard let id else { return nil }
        return spaces.flatMap(\.allTabs).first { $0.id == id }
    }

    /// The tab whose row the sidebar of `w` shows, if any: the chosen tab while it is not on screen there.
    func miniPlayerTab(for w: BrowserWindow) -> Tab? {
        guard config.bool("mini-player"), let t = mediaTab(mediaState.current), t.webView != nil else { return nil }
        if w.activeTab === t || w.splitTab === t { return nil }
        return t
    }

    /// True while the chosen tab is actually playing (not paused from the mini-player).
    var miniPlayerIsPlaying: Bool {
        guard let t = mediaTab(mediaState.current), t.webView != nil, !t.muted else { return false }
        return !mediaState.paused && !t.playingFrames.isEmpty
    }

    /// Recomputes the chosen tab from the tabs' current state, updates the Now Playing panel and
    /// redraws the sidebars when the mini-player changed.
    func refreshMiniPlayer() {
        let tabs = spaces.flatMap(\.allTabs).map { t in
            MiniPlayer.TabState(id: t.id, loaded: t.webView != nil, muted: t.muted,
                                playing: t.webView != nil && !t.playingFrames.isEmpty, startedAt: t.playingSince)
        }
        let old = mediaState
        mediaState = MiniPlayer.resolve(old, tabs: tabs, pauseInFlight: pauseInFlight)
        updateMediaKeys()
        if mediaState != old {
            if let t = mediaTab(mediaState.current) {
                Log.write("mini-player: \(mediaState.paused ? "paused" : "playing") \(t.displayTitle) (\(t.url?.host ?? "?"))")
            } else {
                Log.write("mini-player: none")
            }
            rebuildSidebars()
        }
    }

    /// Keeps the Now Playing panel in step with the chosen tab (title, host, playing or paused).
    func updateMediaKeys() {
        guard config.bool("mini-player"), let t = mediaTab(mediaState.current), t.webView != nil else {
            mediaKeys.update(title: nil, artist: nil, playing: false)
            return
        }
        mediaKeys.update(title: t.displayTitle, artist: t.url?.host, playing: miniPlayerIsPlaying)
    }

    /// A MediaTracker report for a tab's frame (called from the script message handler).
    func mediaReport(tab t: Tab, frame: String, playing: Bool, frameInfo: WKFrameInfo) {
        let was = t.playingFrames.isEmpty
        if playing {
            t.mediaFrames[frame] = frameInfo
            t.playingFrames.insert(frame)
            if was {
                t.playingSince = Date()
                if pauseInFlight == t.id { pauseInFlight = nil }
            }
        } else {
            t.playingFrames.remove(frame)
            if t.playingFrames.isEmpty && pauseInFlight == t.id { pauseInFlight = nil }
        }
        let toggled = was != t.playingFrames.isEmpty
        if toggled || mediaState.current == t.id {
            let old = mediaState
            refreshMiniPlayer()
            // Keep the sidebar speaker icon in step even when the chosen mini-player tab didn't change.
            if toggled && mediaState == old { rebuildSidebars() }
        }
    }

    /// A tab's web view went away (closed, discarded, moved): stop showing or controlling it,
    /// and fall back to another playing tab if one exists.
    func clearMedia(for t: Tab) {
        if pauseInFlight == t.id { pauseInFlight = nil }
        guard mediaState.current == t.id else { return }
        refreshMiniPlayer()
    }

    /// The chosen tab loaded a new page: a pause from the mini-player no longer applies to it.
    func mediaNavigationFinished(_ t: Tab) {
        guard mediaState.current == t.id, mediaState.paused, t.playingFrames.isEmpty else { return }
        pauseInFlight = nil
        mediaState = MiniPlayer.State()
        t.playingSince = nil
        updateMediaKeys()
        rebuildSidebars()
    }

    /// Play/pause button of the mini-player.
    func toggleMiniPlayer() {
        guard let t = mediaTab(mediaState.current) else { return }
        if miniPlayerIsPlaying { pauseMedia(t) } else { resumeMedia(t) }
    }

    /// Close button of the mini-player: stops playback and dismisses the row (the tab stays open).
    func closeMiniPlayer() { stopMedia() }

    /// A system media key. Returns false when there is nothing to control.
    func handleMediaCommand(_ cmd: MiniPlayer.Command) -> Bool {
        guard config.bool("mini-player") else { return false }
        switch cmd {
        case .play:
            guard let t = mediaTab(mediaState.current) else { return false }
            if !miniPlayerIsPlaying { resumeMedia(t) }
            return true
        case .pause:
            guard let t = mediaTab(mediaState.current), miniPlayerIsPlaying else { return false }
            pauseMedia(t)
            return true
        case .toggle:
            guard let t = mediaTab(mediaState.current) else { return false }
            if miniPlayerIsPlaying { pauseMedia(t) } else { resumeMedia(t) }
            return true
        case .stop:
            guard mediaState.current != nil else { return false }
            stopMedia()
            return true
        }
    }

    private static let mediaControlPause = "window.__arcliteMedia ? window.__arcliteMedia.pause() : 0"
    private static let mediaControlPlay = "window.__arcliteMedia ? window.__arcliteMedia.play() : 0"

    /// Pauses every frame of the tab (WebKit pauses all media, then the frame helpers as a fallback).
    private func pauseMedia(_ t: Tab) {
        let w = t.webView
        pauseInFlight = w == nil ? nil : t.id
        mediaState = MiniPlayer.State(current: t.id, paused: true)
        Log.write("mini-player: paused \(t.displayTitle) (\(t.url?.host ?? "?"))")
        updateMediaKeys()
        rebuildSidebars()
        guard let w else { return }
        w.pauseAllMediaPlayback()
        for f in t.mediaFrames.values { w.evaluateJavaScript(Self.mediaControlPause, in: f, in: .page, completionHandler: nil) }
        w.evaluateJavaScript(Self.mediaControlPause, in: nil, in: .page, completionHandler: nil)
        // If no report comes back (the media went away meanwhile), let the state settle from the tabs.
        schedulePauseTimeout(for: t.id)
    }

    /// Resumes the media that was playing, in the main frame and in every frame that reported playing.
    private func resumeMedia(_ t: Tab) {
        if pauseInFlight == t.id {
            pauseInFlight = nil
            refreshMiniPlayer()
        }
        if t.frozen, let sp = spaces.first(where: { $0.allTabs.contains { $0 === t } }) { ensureLoaded(t, in: sp) }
        guard let w = t.webView else { return }
        for f in t.mediaFrames.values { w.evaluateJavaScript(Self.mediaControlPlay, in: f, in: .page, completionHandler: nil) }
        w.evaluateJavaScript(Self.mediaControlPlay, in: nil, in: .page, completionHandler: nil)
    }

    /// Stops playback and forgets the chosen tab (the close button and the stop media key).
    private func stopMedia() {
        guard let t = mediaTab(mediaState.current) else { return }
        let w = t.webView
        pauseInFlight = w == nil ? nil : t.id
        mediaState = MiniPlayer.State()
        Log.write("mini-player: stopped \(t.displayTitle)")
        updateMediaKeys()
        rebuildSidebars()
        guard let w else { return }
        w.pauseAllMediaPlayback()
        for f in t.mediaFrames.values { w.evaluateJavaScript(Self.mediaControlPause, in: f, in: .page, completionHandler: nil) }
        w.evaluateJavaScript(Self.mediaControlPause, in: nil, in: .page, completionHandler: nil)
        schedulePauseTimeout(for: t.id)
    }

    private func schedulePauseTimeout(for id: UUID) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.pauseInFlight == id else { return }
            self.pauseInFlight = nil
            self.refreshMiniPlayer()
        }
    }
}
