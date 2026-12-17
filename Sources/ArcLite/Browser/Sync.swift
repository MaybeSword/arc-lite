import AppKit

// iCloud Drive sync: pinned tabs (every Space's pinned folders and tabs) and the config.
// Pinned tabs are written to <sync-folder>/pinned.json after each change; another Mac picks the
// newer file up at launch and whenever ArcLite comes to the front. The config is shared by
// including <sync-folder>/config from the local one, so per-Mac settings can stay local.

struct PinnedSyncFile: Codable {
    var device: String
    var saved: Date
    var spaces: [String: [SavedState.SavedNode]]
}

enum SyncStore {
    static var iCloudFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/ArcLite", isDirectory: true)
    }
    static var deviceID: String {
        if let id = UserDefaults.standard.string(forKey: "syncDeviceID") { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: "syncDeviceID")
        return id
    }
    /// The newest pinned.json this Mac wrote or applied.
    static var lastSeen: Date {
        get { UserDefaults.standard.object(forKey: "syncLastSeen") as? Date ?? .distantPast }
        set { UserDefaults.standard.set(newValue, forKey: "syncLastSeen") }
    }
    static var lastWritten: Data? {
        get { UserDefaults.standard.data(forKey: "syncLastPinned") }
        set { UserDefaults.standard.set(newValue, forKey: "syncLastPinned") }
    }

    /// Whether a file from another Mac should replace this Mac's pinned tabs.
    static func shouldApply(_ f: PinnedSyncFile, device: String, lastSeen: Date) -> Bool {
        f.device != device && f.saved > lastSeen
    }
}

extension BrowserController {
    var syncFolder: URL? { config.string("sync-folder").isEmpty ? nil : config.path("sync-folder") }

    private func syncedTrees() -> [String: [SavedState.SavedNode]] {
        var out: [String: [SavedState.SavedNode]] = [:]
        for s in spaces {
            out[s.spec.name] = SavedState.savedTree(s.root) { t in
                .init(url: (t.pinnedURL ?? t.url)?.absoluteString ?? "about:blank", title: t.title,
                      pinnedURL: t.pinnedURL?.absoluteString, lastActive: nil, folder: nil, tabID: t.id, customTitle: t.customTitle)
            }
        }
        return out
    }

    /// Writes pinned.json when the pinned tabs changed since the last write (called after each save).
    func exportPinnedForSync() {
        guard let dir = syncFolder else { return }
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys]
        let trees = syncedTrees()
        guard let body = try? enc.encode(trees), body != SyncStore.lastWritten else { return }
        let file = PinnedSyncFile(device: SyncStore.deviceID, saved: Date(), spaces: trees)
        enc.outputFormatting = [.sortedKeys, .prettyPrinted]
        enc.dateEncodingStrategy = .iso8601
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try enc.encode(file).write(to: dir.appendingPathComponent("pinned.json"), options: .atomic)
            SyncStore.lastWritten = body
            SyncStore.lastSeen = file.saved
        } catch { Log.write("sync: could not write pinned.json: \(error.localizedDescription)") }
    }

    /// Applies pinned.json from another Mac if it is newer than anything this Mac wrote or applied.
    func importPinnedFromSync() {
        guard let dir = syncFolder else { return }
        let url = dir.appendingPathComponent("pinned.json")
        // iCloud may not have downloaded it yet.
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url), let f = try? dec.decode(PinnedSyncFile.self, from: data),
              SyncStore.shouldApply(f, device: SyncStore.deviceID, lastSeen: SyncStore.lastSeen) else { return }
        var changed = 0
        for s in spaces {
            guard let tree = f.spaces[s.spec.name] else { continue }
            let existing = Dictionary(s.pinned.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var kept = Set<UUID>()
            s.root.items = []
            SavedState.restoreTree(tree, into: s.root) { st in
                if let id = st.tabID, let t = existing[id], !kept.contains(id) {
                    kept.insert(id)
                    t.pinnedURL = st.pinnedURL.flatMap(URL.init(string:)) ?? t.pinnedURL
                    t.customTitle = st.customTitle
                    return t
                }
                guard let u = URL(string: st.pinnedURL ?? st.url) else { return nil }
                let t = Tab(url: u, title: st.title, pinned: true, id: st.tabID ?? UUID())
                t.pinnedURL = u
                t.customTitle = st.customTitle
                return t
            }
            for (id, t) in existing where !kept.contains(id) { if t.webView != nil { destroy(t) } }
            if let a = s.activeTabID, !s.allTabs.contains(where: { $0.id == a }) { s.activeTabID = s.allTabs.first?.id }
            changed += 1
        }
        SyncStore.lastSeen = f.saved
        if let body = try? { let e = JSONEncoder(); e.outputFormatting = [.sortedKeys]; return try e.encode(syncedTrees()) }() {
            SyncStore.lastWritten = body
        }
        guard changed > 0 else { return }
        for w in windows { w.showActiveTab() }
        rebuildSidebars()
        scheduleSave()
        showNotice("Pinned tabs updated from iCloud")
    }

    /// Turns on iCloud Drive sync: the config moves to iCloud Drive (this Mac's file includes it) and
    /// pinned tabs sync from now on. On a second Mac, it uses the config already there.
    func setUpICloudSync() {
        let dir = SyncStore.iCloudFolder
        let shared = dir.appendingPathComponent("config")
        let local = ConfigManager.configFile
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.deletingLastPathComponent().path) else {
            showNotice("iCloud Drive isn’t on. Turn it on in System Settings ▸ Apple Account ▸ iCloud."); return
        }
        let a = NSAlert()
        let existing = fm.fileExists(atPath: shared.path)
        a.messageText = "Sync with iCloud Drive?"
        a.informativeText = existing
            ? "iCloud Drive already has an ArcLite config from another Mac. This Mac will use it, and pinned tabs will sync. Your current config is backed up first."
            : "Your config moves to iCloud Drive ▸ ArcLite, and pinned tabs sync between your Macs. Your current config is backed up first."
        a.addButton(withTitle: "Sync")
        a.addButton(withTitle: "Cancel")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let text = (try? String(contentsOf: local, encoding: .utf8)) ?? ""
            let stamp = ISO8601DateFormatter().string(from: Date()).prefix(10)
            if fm.fileExists(atPath: local.path) {
                try? fm.copyItem(at: local, to: local.deletingLastPathComponent().appendingPathComponent("config.before-sync-\(stamp)"))
            }
            if !existing {
                let body = text.split(separator: "\n", omittingEmptySubsequences: false)
                    .filter { !$0.hasPrefix("sync-folder") && !$0.hasPrefix("config-file") }.joined(separator: "\n")
                try body.write(to: shared, atomically: true, encoding: .utf8)
            }
            let path = dir.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
            let localText = """
            # Settings shared through iCloud Drive (\(path)/config).
            config-file = \(path)/config
            sync-folder = \(path)

            # Settings below apply to this Mac only and override the shared ones.

            """
            try localText.write(to: local, atomically: true, encoding: .utf8)
            ConfigManager.shared.reload(manual: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.importPinnedFromSync()
                self?.exportPinnedForSync()
            }
            showNotice("iCloud sync is on")
        } catch {
            showNotice("Could not set up iCloud sync: \(error.localizedDescription)")
        }
    }
}
