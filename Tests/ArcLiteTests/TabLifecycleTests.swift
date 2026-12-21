import XCTest
@testable import ArcLite

final class TabLifecycleTests: XCTestCase {
    typealias L = TabLifecycle
    let now = Date(timeIntervalSince1970: 1_000_000)
    let policy = L.Policy(freezeAfter: 15 * 60, discardAfter: 60 * 60, archiveAfter: 12 * 3600)

    private func tab(idle: TimeInterval, _ f: (inout L.TabInfo) -> Void = { _ in }) -> L.TabInfo {
        var t = L.TabInfo(lastActive: now.addingTimeInterval(-idle), host: "example.com")
        f(&t)
        return t
    }

    func testFreshTabNoAction() {
        XCTAssertEqual(L.action(for: tab(idle: 60), now: now, policy: policy), .none)
    }

    func testFreezeThenDiscardThenArchive() {
        XCTAssertEqual(L.action(for: tab(idle: 16 * 60), now: now, policy: policy), .freeze)
        XCTAssertEqual(L.action(for: tab(idle: 61 * 60), now: now, policy: policy), .discard)
        XCTAssertEqual(L.action(for: tab(idle: 13 * 3600), now: now, policy: policy), .archive)
    }

    func testAlreadyFrozenNotFrozenAgain() {
        XCTAssertEqual(L.action(for: tab(idle: 16 * 60) { $0.frozen = true }, now: now, policy: policy), .none)
        // A frozen tab still gets discarded later.
        XCTAssertEqual(L.action(for: tab(idle: 61 * 60) { $0.frozen = true }, now: now, policy: policy), .discard)
    }

    func testUnloadedTabsOnlyArchive() {
        XCTAssertEqual(L.action(for: tab(idle: 61 * 60) { $0.loaded = false }, now: now, policy: policy), .none)
        XCTAssertEqual(L.action(for: tab(idle: 13 * 3600) { $0.loaded = false }, now: now, policy: policy), .archive)
    }

    func testActiveTabNeverTouched() {
        XCTAssertEqual(L.action(for: tab(idle: 99 * 3600) { $0.isActive = true }, now: now, policy: policy), .none)
    }

    func testSpaceSelectionNotArchivedButDiscardable() {
        let t = tab(idle: 13 * 3600) { $0.isSpaceSelection = true }
        XCTAssertEqual(L.action(for: t, now: now, policy: policy), .discard)
    }

    func testPinnedStaysLoadedByDefault() {
        XCTAssertEqual(L.action(for: tab(idle: 16 * 60) { $0.pinned = true }, now: now, policy: policy), .none)
        XCTAssertEqual(L.action(for: tab(idle: 13 * 3600) { $0.pinned = true }, now: now, policy: policy), .none,
                       "pinned tabs are never archived and, by default, never suspended")
        var p = policy; p.suspendPinned = true
        XCTAssertEqual(L.action(for: tab(idle: 16 * 60) { $0.pinned = true }, now: now, policy: p), .freeze)
        XCTAssertEqual(L.action(for: tab(idle: 13 * 3600) { $0.pinned = true }, now: now, policy: p), .discard)
    }

    func testPinnedSurvivesMemoryPressureUnlessAllowed() {
        let pinned = tab(idle: 900) { $0.pinned = true }, other = tab(idle: 100)
        XCTAssertEqual(L.pressureVictims([pinned, other], level: .critical, policy: policy), [other.id])
        var p = policy; p.suspendPinned = true
        XCTAssertEqual(L.pressureVictims([pinned, other], level: .critical, policy: p), [pinned.id, other.id])
    }

    func testMediaAndCaptureProtect() {
        XCTAssertEqual(L.action(for: tab(idle: 13 * 3600) { $0.playingMedia = true }, now: now, policy: policy), .none)
        XCTAssertEqual(L.action(for: tab(idle: 13 * 3600) { $0.capturing = true }, now: now, policy: policy), .none)
        // Unknown media state is treated as not playing.
        XCTAssertEqual(L.action(for: tab(idle: 61 * 60) { $0.playingMedia = nil }, now: now, policy: policy), .discard)
    }

    func testZeroDisablesStage() {
        let p = L.Policy(freezeAfter: 0, discardAfter: 0, archiveAfter: 0)
        XCTAssertEqual(L.action(for: tab(idle: 99 * 3600), now: now, policy: p), .none)
        let freezeOnly = L.Policy(freezeAfter: 60)
        XCTAssertEqual(L.action(for: tab(idle: 99 * 3600), now: now, policy: freezeOnly), .freeze)
    }

    func testLoadedAtCountsAsUse() {
        let t = tab(idle: 99 * 60) { $0.loadedAt = self.now.addingTimeInterval(-30) }
        XCTAssertEqual(L.action(for: t, now: now, policy: policy), .none)
    }

    func testExcludeMatching() {
        let d = ["Mail.Google.com", ".slack.com", "*.figma.com", "music.apple.com."]
        XCTAssertTrue(L.isExcluded(host: "mail.google.com", domains: d))
        XCTAssertTrue(L.isExcluded(host: "x.mail.google.com", domains: d))
        XCTAssertFalse(L.isExcluded(host: "google.com", domains: d))
        XCTAssertFalse(L.isExcluded(host: "notmail.google.com", domains: d))
        XCTAssertTrue(L.isExcluded(host: "slack.com", domains: d))
        XCTAssertTrue(L.isExcluded(host: "app.slack.com", domains: d))
        XCTAssertFalse(L.isExcluded(host: "evilslack.com", domains: d))
        XCTAssertTrue(L.isExcluded(host: "www.figma.com", domains: d))
        XCTAssertTrue(L.isExcluded(host: "MUSIC.apple.com.", domains: d))
        XCTAssertFalse(L.isExcluded(host: nil, domains: d))
        XCTAssertFalse(L.isExcluded(host: "a.com", domains: ["", "  "]))
    }

    func testExcludedHostNotFrozenOrDiscardedButArchived() {
        let p = L.Policy(freezeAfter: 60, discardAfter: 120, archiveAfter: 3600, exclude: ["example.com"])
        XCTAssertEqual(L.action(for: tab(idle: 600), now: now, policy: p), .none)
        XCTAssertEqual(L.action(for: tab(idle: 7200), now: now, policy: p), .archive)
    }

    func testDecideReturnsOnlyActionsInOrder() {
        let a = tab(idle: 10), b = tab(idle: 16 * 60), c = tab(idle: 61 * 60)
        let r = L.decide([a, b, c], now: now, policy: policy)
        XCTAssertEqual(r.map(\.0), [b.id, c.id])
        XCTAssertEqual(r.map(\.1), [.freeze, .discard])
    }

    func testPressureVictimsLRUAndKeep() {
        let old = tab(idle: 500), mid = tab(idle: 300), new = tab(idle: 100)
        let active = tab(idle: 900) { $0.isActive = true }
        let playing = tab(idle: 1000) { $0.playingMedia = true }
        let unloaded = tab(idle: 2000) { $0.loaded = false }
        let excluded = tab(idle: 3000) { $0.host = "app.slack.com" }
        let tabs = [new, active, mid, playing, unloaded, excluded, old]
        let p = L.Policy(exclude: ["slack.com"], pressureKeep: 1)
        XCTAssertEqual(L.pressureVictims(tabs, level: .warning, policy: p), [old.id, mid.id])
        XCTAssertEqual(L.pressureVictims(tabs, level: .critical, policy: p), [old.id, mid.id, new.id])
        var big = p; big.pressureKeep = 10
        XCTAssertEqual(L.pressureVictims(tabs, level: .warning, policy: big), [])
    }

    func testBudgetVictimsOffOrUnderBudget() {
        let old = tab(idle: 500) { $0.bytes = 100 }
        XCTAssertEqual(L.budgetVictims([old], totalBytes: 1_000, policy: L.Policy(memoryBudget: 0)), [])
        XCTAssertEqual(L.budgetVictims([old], totalBytes: 500, policy: L.Policy(memoryBudget: 1_000)), [])
    }

    func testBudgetVictimsLRUUntilOverageCovered() {
        let old = tab(idle: 500) { $0.bytes = 100 }
        let mid = tab(idle: 300) { $0.bytes = 100 }
        let new = tab(idle: 100) { $0.bytes = 100 }
        let active = tab(idle: 900) { $0.isActive = true; $0.bytes = 100 }
        let playing = tab(idle: 1000) { $0.playingMedia = true; $0.bytes = 100 }
        let pinned = tab(idle: 2000) { $0.pinned = true; $0.bytes = 100 }
        let tabs = [new, active, mid, playing, pinned, old]
        // Total 1200, budget 1000: 200 over. Freeing "old" (100) isn't enough; "mid" too brings it to 200.
        let p = L.Policy(memoryBudget: 1_000)
        XCTAssertEqual(L.budgetVictims(tabs, totalBytes: 1_200, policy: p), [old.id, mid.id])
        // Comfortably over budget: only the single oldest unloadable tab is needed.
        let p2 = L.Policy(memoryBudget: 1_199)
        XCTAssertEqual(L.budgetVictims(tabs, totalBytes: 1_200, policy: p2), [old.id])
    }

    func testBudgetVictimsUnknownSizeStillCounted() {
        let old = tab(idle: 500) { $0.bytes = 0 }
        let mid = tab(idle: 300) { $0.bytes = 0 }
        let p = L.Policy(memoryBudget: 100)
        // Unknown-size tabs still get unloaded, one at a time (bytes == 0 counts as freeing >= 1 byte),
        // instead of being skipped forever for having no measured size.
        XCTAssertEqual(L.budgetVictims([old, mid], totalBytes: 200, policy: p), [old.id, mid.id])
    }

    func testBudgetVictimsRespectsPinnedAndExclude() {
        let pinned = tab(idle: 500) { $0.pinned = true; $0.bytes = 1_000 }
        let excluded = tab(idle: 500) { $0.host = "app.slack.com"; $0.bytes = 1_000 }
        let other = tab(idle: 100) { $0.bytes = 1_000 }
        let p = L.Policy(exclude: ["slack.com"], memoryBudget: 100)
        XCTAssertEqual(L.budgetVictims([pinned, excluded, other], totalBytes: 3_000, policy: p), [other.id])
    }

    func testBudgetVictimsKeepsPressureKeepFloor() {
        let old = tab(idle: 500) { $0.bytes = 100 }
        let mid = tab(idle: 300) { $0.bytes = 100 }
        let new = tab(idle: 100) { $0.bytes = 100 }
        // Budget far below the app's own footprint would otherwise unload every tab every tick;
        // pressureKeep keeps the most recently used ones loaded instead.
        let p = L.Policy(pressureKeep: 1, memoryBudget: 1)
        XCTAssertEqual(L.budgetVictims([old, mid, new], totalBytes: 10_000, policy: p), [old.id, mid.id])
    }

    func testBudgetVictimsHandlesLargeByteCountsWithoutOverflow() {
        let huge = tab(idle: 500) { $0.bytes = UInt64.max }
        let next = tab(idle: 300) { $0.bytes = UInt64.max }
        let p = L.Policy(memoryBudget: 100)
        XCTAssertEqual(L.budgetVictims([huge, next], totalBytes: 500, policy: p), [huge.id])
    }

    func testSleepDoesNotCountAsIdle() {
        let slept = now.addingTimeInterval(-3600), woke = now
        // Used 10 minutes before sleeping: after an hour asleep it's still 10 minutes idle.
        let used = slept.addingTimeInterval(-600)
        XCTAssertEqual(L.excludingSleep(used, sleptAt: slept, wokeAt: woke), now.addingTimeInterval(-600))
        // Something that happened after waking is left alone.
        let after = now.addingTimeInterval(5)
        XCTAssertEqual(L.excludingSleep(after, sleptAt: slept, wokeAt: woke), after)
        // A wake without a matching sleep changes nothing.
        XCTAssertEqual(L.excludingSleep(used, sleptAt: woke, wokeAt: slept), used)
    }

    func testBatteryFreezeAfterOverridesFreezeThresholdOnlyOnBattery() {
        var p = policy
        p.batteryFreezeAfter = 2 * 60
        XCTAssertEqual(p.freezeThreshold(onBattery: false), 15 * 60)
        XCTAssertEqual(p.freezeThreshold(onBattery: true), 2 * 60)
        // 3 minutes idle: on battery it freezes early; on AC it is still under the normal timeout.
        let t = tab(idle: 3 * 60)
        XCTAssertEqual(L.action(for: t, now: now, policy: p), .none)
        XCTAssertEqual(L.action(for: t, now: now, policy: p, onBattery: true), .freeze)
        // Normal threshold still applies when not on battery.
        XCTAssertEqual(L.action(for: tab(idle: 16 * 60), now: now, policy: p), .freeze)
        XCTAssertEqual(L.action(for: tab(idle: 16 * 60), now: now, policy: p, onBattery: true), .freeze)
    }

    func testBatteryFreezeAfterZeroIsOff() {
        var p = policy
        p.batteryFreezeAfter = 0
        XCTAssertEqual(p.freezeThreshold(onBattery: true), p.freezeAfter)
        XCTAssertEqual(L.action(for: tab(idle: 3 * 60), now: now, policy: p, onBattery: true), .none)
        XCTAssertEqual(L.action(for: tab(idle: 16 * 60), now: now, policy: p, onBattery: true), .freeze)
    }

    func testBatteryFreezeAfterLeavesDiscardArchiveAndProtectionsAlone() {
        var p = policy
        p.batteryFreezeAfter = 60
        // Discard and archive still use their own thresholds (60m, 12h).
        XCTAssertEqual(L.action(for: tab(idle: 61 * 60), now: now, policy: p, onBattery: true), .discard)
        XCTAssertEqual(L.action(for: tab(idle: 13 * 3600), now: now, policy: p, onBattery: true), .archive)
        // Active, busy, excluded and already frozen tabs are not frozen again.
        let battery = true
        XCTAssertEqual(L.action(for: tab(idle: 3 * 60) { $0.isActive = true }, now: now, policy: p, onBattery: battery), .none)
        XCTAssertEqual(L.action(for: tab(idle: 3 * 60) { $0.playingMedia = true }, now: now, policy: p, onBattery: battery), .none)
        XCTAssertEqual(L.action(for: tab(idle: 3 * 60) { $0.capturing = true }, now: now, policy: p, onBattery: battery), .none)
        XCTAssertEqual(L.action(for: tab(idle: 3 * 60) { $0.unsavedInput = true }, now: now, policy: p, onBattery: battery), .none)
        XCTAssertEqual(L.action(for: tab(idle: 3 * 60) { $0.frozen = true }, now: now, policy: p, onBattery: battery), .none)
        var excluded = p
        excluded.exclude = ["example.com"]
        XCTAssertEqual(L.action(for: tab(idle: 3 * 60), now: now, policy: excluded, onBattery: battery), .none)
    }

    func testBatteryFreezeAfterReplacesThresholdEvenIfLonger() {
        var p = policy
        p.batteryFreezeAfter = 30 * 60
        XCTAssertEqual(p.freezeThreshold(onBattery: true), 30 * 60)
        XCTAssertEqual(L.action(for: tab(idle: 16 * 60), now: now, policy: p, onBattery: true), .none)
        XCTAssertEqual(L.action(for: tab(idle: 31 * 60), now: now, policy: p, onBattery: true), .freeze)
    }

    func testDecideHonorsBatteryState() {
        var p = policy
        p.batteryFreezeAfter = 60
        let recent = tab(idle: 120), older = tab(idle: 180)
        XCTAssertEqual(L.decide([recent, older], now: now, policy: p).map(\.0), [])
        let onBattery = L.decide([recent, older], now: now, policy: p, onBattery: true)
        XCTAssertEqual(onBattery.map(\.0), [recent.id, older.id])
        XCTAssertEqual(onBattery.map(\.1), [.freeze, .freeze])
    }

    func testPolicyFromConfigDefaults() {
        let p = L.Policy(config: .defaults)
        XCTAssertEqual(p.freezeAfter, 15 * 60)
        XCTAssertEqual(p.discardAfter, 30 * 60)
        XCTAssertEqual(p.archiveAfter, 12 * 3600)
        XCTAssertEqual(p.pressureKeep, 2)
        XCTAssertFalse(p.suspendPinned)
        XCTAssertEqual(p.batteryFreezeAfter, 0)
        XCTAssertTrue(Config.defaults.bool("tab-discard-on-memory-pressure"))
        XCTAssertEqual(Config.defaults.duration("tab-lifecycle-interval"), 30)
    }

    func testMediaMessageParsing() {
        XCTAssertTrue(MediaTracker.parse(["id": "a", "playing": true])! == ("a", true))
        XCTAssertNil(MediaTracker.parse(["id": "a"]))
        XCTAssertNil(MediaTracker.parse("x"))
    }
}
