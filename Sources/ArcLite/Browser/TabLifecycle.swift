import Foundation

/// Pure decision logic for freezing, discarding and archiving tabs.
/// BrowserController gathers a snapshot of every tab, asks this type what to do, and applies it.
enum TabLifecycle {
    /// What the controller knows about one tab at decision time.
    struct TabInfo: Equatable {
        var id: UUID
        var lastActive: Date
        /// When the web view was created. A tab loaded in the background counts as used at that moment,
        /// so a tab is never discarded right after it was loaded.
        var loadedAt: Date?
        var pinned: Bool
        /// Has a live web view.
        var loaded: Bool
        var frozen: Bool
        var host: String?
        /// The selected tab of the visible Space.
        var isActive: Bool
        /// The selected tab of any Space (never archived, so switching back finds it).
        var isSpaceSelection: Bool = false
        /// Media is playing (nil = unknown, treated as not playing).
        var playingMedia: Bool? = nil
        /// Camera, microphone or screen capture is on.
        var capturing: Bool = false
        /// The page has typed input not yet sent (MediaTracker's dirty report).
        var unsavedInput: Bool = false
        /// Approximate memory this tab holds (its WebContent process' footprint). 0 if unknown.
        var bytes: UInt64 = 0

        init(id: UUID = UUID(), lastActive: Date, loadedAt: Date? = nil, pinned: Bool = false, loaded: Bool = true,
             frozen: Bool = false, host: String? = nil, isActive: Bool = false, isSpaceSelection: Bool = false,
             playingMedia: Bool? = nil, capturing: Bool = false, unsavedInput: Bool = false, bytes: UInt64 = 0) {
            self.id = id; self.lastActive = lastActive; self.loadedAt = loadedAt; self.pinned = pinned
            self.loaded = loaded; self.frozen = frozen; self.host = host; self.isActive = isActive
            self.isSpaceSelection = isSpaceSelection; self.playingMedia = playingMedia; self.capturing = capturing
            self.unsavedInput = unsavedInput; self.bytes = bytes
        }

        var lastUsed: Date { max(lastActive, loadedAt ?? .distantPast) }
        /// Busy tabs are never frozen, discarded or archived.
        var busy: Bool { playingMedia == true || capturing || unsavedInput }
    }

    /// Config values. Durations are seconds; 0 disables that stage.
    struct Policy: Equatable {
        var freezeAfter: TimeInterval
        var discardAfter: TimeInterval
        var archiveAfter: TimeInterval
        var exclude: [String] = []
        /// Background tabs kept loaded when memory pressure is a warning (most recently used first).
        var pressureKeep: Int = 0
        /// Pinned tabs may be frozen and discarded too. Off by default: pinned tabs are the ones people
        /// expect to be ready (mail, chat), and they come back to their pinned URL anyway.
        var suspendPinned = false
        /// Total memory ArcLite may use before background tabs are unloaded to bring it back down. 0 = off.
        var memoryBudget: UInt64 = 0
        /// On battery power, freeze after this long instead of `freezeAfter`. 0 = off (use `freezeAfter`).
        var batteryFreezeAfter: TimeInterval = 0

        init(freezeAfter: TimeInterval = 0, discardAfter: TimeInterval = 0, archiveAfter: TimeInterval = 0,
             exclude: [String] = [], pressureKeep: Int = 0, suspendPinned: Bool = false, memoryBudget: UInt64 = 0,
             batteryFreezeAfter: TimeInterval = 0) {
            self.freezeAfter = freezeAfter; self.discardAfter = discardAfter; self.archiveAfter = archiveAfter
            self.exclude = exclude; self.pressureKeep = pressureKeep; self.suspendPinned = suspendPinned
            self.memoryBudget = memoryBudget; self.batteryFreezeAfter = batteryFreezeAfter
        }

        init(config c: Config) {
            self.init(freezeAfter: c.duration("tab-freeze-timeout"), discardAfter: c.duration("tab-discard-timeout"),
                      archiveAfter: c.duration("tab-archive-timeout"), exclude: c.all("tab-freeze-exclude"),
                      pressureKeep: c.int("tab-memory-pressure-keep"), suspendPinned: c.bool("tab-discard-pinned"),
                      memoryBudget: c.bytes("memory-budget"), batteryFreezeAfter: c.duration("battery-freeze-after"))
        }

        /// Idle threshold for freezing: `batteryFreezeAfter` replaces `freezeAfter` only on battery
        /// and only when set (0 = off).
        func freezeThreshold(onBattery: Bool) -> TimeInterval {
            onBattery && batteryFreezeAfter > 0 ? batteryFreezeAfter : freezeAfter
        }
    }

    enum Action: Equatable { case none, freeze, discard, archive }

    enum Pressure: Equatable { case warning, critical }

    /// `host` equals one of `domains` or is a subdomain of one. Case-insensitive; a leading "." or
    /// "*." in the pattern and a trailing "." on either side are ignored.
    static func isExcluded(host: String?, domains: [String]) -> Bool {
        guard var h = host?.lowercased(), !h.isEmpty else { return false }
        if h.hasSuffix(".") { h.removeLast() }
        return domains.contains { raw in
            var d = raw.lowercased().trimmingCharacters(in: .whitespaces)
            if d.hasPrefix("*.") { d.removeFirst(2) }
            while d.hasPrefix(".") { d.removeFirst() }
            if d.hasSuffix(".") { d.removeLast() }
            guard !d.isEmpty else { return false }
            return h == d || h.hasSuffix("." + d)
        }
    }

    /// The action for one tab. `onBattery` selects `batteryFreezeAfter` as the freeze threshold when set.
    static func action(for t: TabInfo, now: Date, policy p: Policy, onBattery: Bool = false) -> Action {
        if t.isActive || t.busy { return .none }
        let idle = now.timeIntervalSince(t.lastUsed)
        if p.archiveAfter > 0, !t.pinned, !t.isSpaceSelection, idle > p.archiveAfter { return .archive }
        guard canSuspend(t, policy: p) else { return .none }
        if p.discardAfter > 0, idle > p.discardAfter { return .discard }
        let freezeAfter = p.freezeThreshold(onBattery: onBattery)
        if freezeAfter > 0, idle > freezeAfter, !t.frozen { return .freeze }
        return .none
    }

    /// Loaded, not pinned (unless allowed), and not on the exclude list.
    static func canSuspend(_ t: TabInfo, policy p: Policy) -> Bool {
        t.loaded && (p.suspendPinned || !t.pinned) && !isExcluded(host: t.host, domains: p.exclude)
    }

    /// Time asleep doesn't count as idle: a tab you were reading before closing the lid shouldn't be
    /// unloaded the moment the Mac wakes. Returns `date` moved forward by however much of the sleep
    /// came after it.
    static func excludingSleep(_ date: Date, sleptAt: Date, wokeAt: Date) -> Date {
        guard wokeAt > sleptAt, date < wokeAt else { return date }
        return date.addingTimeInterval(wokeAt.timeIntervalSince(max(date, sleptAt)))
    }

    /// Actions for every tab that needs one, in input order.
    static func decide(_ tabs: [TabInfo], now: Date, policy: Policy, onBattery: Bool = false) -> [(UUID, Action)] {
        tabs.compactMap { t in
            let a = action(for: t, now: now, policy: policy, onBattery: onBattery)
            return a == .none ? nil : (t.id, a)
        }
    }

    /// Tabs to discard on a memory pressure event, least recently used first.
    /// Warning keeps the `pressureKeep` most recently used background tabs; critical keeps none.
    static func pressureVictims(_ tabs: [TabInfo], level: Pressure, policy p: Policy) -> [UUID] {
        let candidates = tabs
            .filter { !$0.isActive && !$0.busy && canSuspend($0, policy: p) }
            .sorted { $0.lastUsed < $1.lastUsed }
        let keep = level == .critical ? 0 : max(0, p.pressureKeep)
        return candidates.dropLast(min(keep, candidates.count)).map(\.id)
    }

    /// Tabs to unload to bring total memory back under the budget, least recently used first.
    /// Stops as soon as the estimated freed memory covers the overage; a tab with unknown size
    /// (`bytes == 0`) still counts as freeing at least one byte, so it isn't skipped forever.
    /// `totalBytes` is the app's actual current memory use; `policy.memoryBudget == 0` means off.
    /// Like `pressureVictims`, keeps the `pressureKeep` most recently used background tabs loaded,
    /// so a budget set below the app's own footprint can't unload everything on every tick.
    static func budgetVictims(_ tabs: [TabInfo], totalBytes: UInt64, policy p: Policy) -> [UUID] {
        guard p.memoryBudget > 0, totalBytes > p.memoryBudget else { return [] }
        let over = totalBytes - p.memoryBudget
        let candidates = tabs
            .filter { !$0.isActive && !$0.busy && canSuspend($0, policy: p) }
            .sorted { $0.lastUsed < $1.lastUsed }
        let keep = max(0, p.pressureKeep)
        let eligible = candidates.dropLast(min(keep, candidates.count))
        var freed: UInt64 = 0
        var victims: [UUID] = []
        for t in eligible {
            victims.append(t.id)
            let step = max(t.bytes, 1)
            if step >= over - freed { break }
            freed += step
        }
        return victims
    }
}
