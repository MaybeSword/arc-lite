import AppKit
import CryptoKit
import WebKit

/// A Space as defined by config (or imported from Arc).
struct SpaceSpec: Codable, Equatable {
    var name: String
    /// nil = auto (wallpaper accent).
    var colorHex: String?
    /// A name from the icon set, or a single letter.
    var icon: String

    // Saved as "emoji", the name this field had before Spaces used the icon set.
    private enum CodingKeys: String, CodingKey { case name, colorHex, icon = "emoji" }

    init(name: String, colorHex: String?, icon: String) {
        self.name = name; self.colorHex = colorHex; self.icon = SpaceIcon.resolve(icon, name: name)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let name = try c.decode(String.self, forKey: .name)
        self.init(name: name, colorHex: try c.decodeIfPresent(String.self, forKey: .colorHex),
                  icon: try c.decodeIfPresent(String.self, forKey: .icon) ?? "")
    }

    var color: NSColor? { colorHex.flatMap(ConfigValue.color) }

    static func parse(_ v: String) -> SpaceSpec {
        let p = v.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        let c = p.count > 1 && p[1] != "auto" && !p[1].isEmpty ? p[1] : nil
        return SpaceSpec(name: p[0], colorHex: c, icon: p.count > 2 ? p[2] : "")
    }

    /// The store id a Space named this gets the first time it is seen (and the id every Space had
    /// before ids were kept in state.json, so existing Spaces keep their cookies).
    var dataStoreID: UUID { Self.storeID("arclite.space.\(name)") }

    /// With space-separate-cookies off, every Space uses the default store, except in a --config run,
    /// which gets one store of its own so it never reads or writes the real profile's cookies.
    static var sharedStoreID: UUID? { ConfigManager.overridePath == nil ? nil : storeID("arclite.shared") }

    static func storeID(_ key: String) -> UUID {
        // A --config run gets its own stores, so test runs never share cookies with the real Spaces.
        let salt = ConfigManager.overridePath.map { "|\($0.standardizedFileURL.path)" } ?? ""
        let d = Array(SHA256.hash(data: Data("\(key)\(salt)".utf8)))
        var b = Array(d.prefix(16))
        b[6] = (b[6] & 0x0f) | 0x50; b[8] = (b[8] & 0x3f) | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

final class Tab {
    let id: UUID
    var url: URL?
    var title: String
    var pinned: Bool
    /// Where a pinned tab returns when it is closed (Arc behavior).
    var pinnedURL: URL?
    var webView: WKWebView?
    var lastActive: Date
    var frozen = false
    var showingFocusBlock = false
    /// Volume Master style gain for this tab (1 = 100%, up to SiteTweaks.maxVolume). Not saved.
    var volume: Double = 1
    /// Page muted (mute-tab). Not saved.
    var muted = false
    /// Set from a `site = domain: reader` rule when the tab is created; cleared once Reader Mode has
    /// been turned on for its first load. Not saved.
    var wantsReaderMode = false
    /// When the current web view was created (lifecycle counts it as use).
    var loadedAt: Date?
    /// Frame ids currently playing audible media (see MediaTracker).
    var playingFrames: Set<String> = []
    /// Every frame that reported playing since the web view loaded, so play/pause can reach it.
    var mediaFrames: [String: WKFrameInfo] = [:]
    /// When the tab last started playing audible media (see MiniPlayer).
    var playingSince: Date?
    /// Frame ids reporting typed input not yet sent (see MediaTracker).
    var dirtyFrames: Set<String> = []
    /// WKWebView.interactionState saved at discard (back/forward list, scroll position) and the URL it
    /// belongs to. Used only if the tab still points at that URL when it reloads.
    var scroll = TabLifecycle.Scroll()
    var savedInteraction: (state: Any, url: URL?)?
    var favicon: NSImage?
    /// When this tab's page last crashed and was reloaded, to stop a page that crashes on load
    /// from reloading forever.
    var lastCrashReload: Date?
    var observations: [NSKeyValueObservation] = []
    /// The Arc item this tab was imported from, so a later import recognizes it (see ArcImport.merge).
    var arcID: String?
    var customTitle: String?

    init(url: URL?, title: String = "", pinned: Bool = false, lastActive: Date = Date(), id: UUID = UUID()) {
        self.id = id
        self.url = url
        self.title = title
        self.pinned = pinned
        self.pinnedURL = pinned ? url : nil
        self.lastActive = lastActive
    }

    var displayTitle: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        if !title.isEmpty { return title }
        return url?.host ?? url?.absoluteString ?? "New Tab"
    }
}

final class Space {
    var spec: SpaceSpec
    /// Pinned tabs and folders.
    let root = Folder(name: "")
    var today: [Tab] = []
    var arcSpaceID: String?
    var importedToday: Set<String> = []
    var activeTabID: UUID?
    /// Identity of this Space's website data store. Kept in state.json, so renaming the Space keeps
    /// its logins and cookies.
    var storeID: UUID
    /// A Private window's Space: never saved, never in the Space switcher, never in history.
    let isPrivate: Bool
    /// The one in-memory store every page of a Private window shares (made on first use).
    private lazy var privateWebsiteDataStore = WKWebsiteDataStore.nonPersistent()

    init(spec: SpaceSpec, storeID: UUID? = nil, isPrivate: Bool = false) {
        self.spec = spec; self.storeID = storeID ?? spec.dataStoreID; self.isPrivate = isPrivate
    }

    /// The non-persistent store of a Private Space; nil for normal Spaces (see `dataStore(for:)`).
    var nonPersistentStore: WKWebsiteDataStore? { isPrivate ? privateWebsiteDataStore : nil }

    /// Pinned tabs in sidebar order, folders flattened.
    var pinned: [Tab] { root.tabs }
    var allTabs: [Tab] { pinned + today }
    var activeTab: Tab? { allTabs.first { $0.id == activeTabID } }
}

/// What is saved between launches (~/Library/Application Support/ArcLite/state.json).
struct SavedState: Codable {
    struct SavedTab: Codable, Equatable { var url: String; var title: String; var pinnedURL: String?; var lastActive: Date?; var folder: String?; var arcID: String? = nil; var tabID: UUID? = nil; var customTitle: String? = nil }
    /// `pinned` is flat with "Outer / Inner" folder names, so older builds can still read the file;
    /// `pinnedTree` keeps the real folder tree, empty and collapsed folders included.
    struct SavedSpace: Codable {
        var pinned: [SavedTab]
        var today: [SavedTab]
        var activeIndex: Int?
        var pinnedTree: [SavedNode]? = nil
        var arcSpaceID: String?
        var importedToday: Set<String>?

        init(pinned: [SavedTab], today: [SavedTab], activeIndex: Int?, pinnedTree: [SavedNode]? = nil) {
            self.pinned = pinned; self.today = today; self.activeIndex = activeIndex; self.pinnedTree = pinnedTree
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            pinned = try c.decodeIfPresent([SavedTab].self, forKey: .pinned) ?? []
            today = try c.decodeIfPresent([SavedTab].self, forKey: .today) ?? []
            activeIndex = try c.decodeIfPresent(Int.self, forKey: .activeIndex)
            arcSpaceID = try c.decodeIfPresent(String.self, forKey: .arcSpaceID)
            importedToday = try c.decodeIfPresent(Set<String>.self, forKey: .importedToday)
            pinnedTree = try c.decodeIfPresent([SavedNode].self, forKey: .pinnedTree)
        }

        /// The tree, if it is whole: every node is a tab or a folder, and it holds as many tabs as
        /// the flat list written beside it. Otherwise nil, and the flat list is used instead.
        var usableTree: [SavedNode]? {
            guard let tree = pinnedTree else { return nil }
            func count(_ ns: [SavedNode]) -> Int? {
                var n = 0
                for x in ns {
                    if x.tab != nil, x.folder == nil { n += 1 }
                    else if x.tab == nil, x.folder != nil { guard let c = count(x.children ?? []) else { return nil }; n += c }
                    else { return nil }
                }
                return n
            }
            return count(tree) == pinned.count ? tree : nil
        }
    }
    /// A window: its frame (NSStringFromRect), the Space it shows and its selected tab there.
    struct SavedWindow: Codable, Equatable {
        var frame: String
        var space: String?
        var selected: Int?
        var selectedID: UUID? = nil

        /// Older sessions saved just an index. Never fall back to it if a known tab disappeared.
        func selection(in ids: [UUID]) -> UUID? {
            if let selectedID { return ids.contains(selectedID) ? selectedID : nil }
            guard let selected, ids.indices.contains(selected) else { return nil }
            return ids[selected]
        }
    }

    /// Bumped when the format changes in a way older builds would lose data from.
    static let formatVersion = 2

    var version = SavedState.formatVersion
    var spaces: [String: SavedSpace] = [:]
    var activeSpace: String?
    /// Spaces created by Arc import (config spaces always come first).
    var extraSpaces: [SpaceSpec] = []
    /// Website data store id per Space name (see Space.storeID).
    var storeIDs: [String: UUID] = [:]
    /// Space names in sidebar order at the last save, to recognize a Space renamed in the config.
    var spaceOrder: [String]?
    /// Open windows, the main one first.
    var recentlyClosed: ClosedStacks?
    var windows: [SavedWindow] = []
    /// Set when state.json exists but could neither be read nor copied aside: saving would replace
    /// the user's only copy with an empty session, so this run never writes it. Not saved.
    var saveBlocked = false
    /// state.json could not be read and this session came from state.json.bak. Not saved.
    var restoredFromBackup = false

    private enum CodingKeys: String, CodingKey { case version, spaces, activeSpace, extraSpaces, storeIDs, spaceOrder, windows, recentlyClosed }

    init() {}

    /// Missing keys get their defaults, so a hand-edited or older file still loads instead of being
    /// set aside as unreadable.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        spaces = try c.decodeIfPresent([String: SavedSpace].self, forKey: .spaces) ?? [:]
        activeSpace = try c.decodeIfPresent(String.self, forKey: .activeSpace)
        extraSpaces = try c.decodeIfPresent([SpaceSpec].self, forKey: .extraSpaces) ?? []
        storeIDs = try c.decodeIfPresent([String: UUID].self, forKey: .storeIDs) ?? [:]
        spaceOrder = try c.decodeIfPresent([String].self, forKey: .spaceOrder)
        recentlyClosed = try? c.decode(ClosedStacks.self, forKey: .recentlyClosed)
        windows = try c.decodeIfPresent([SavedWindow].self, forKey: .windows) ?? []
    }

    /// The data store id of the Space called `name`, made (from the name, as before ids were saved)
    /// and remembered the first time.
    mutating func storeID(for name: String) -> UUID {
        if let id = storeIDs[name] { return id }
        let legacy = SpaceSpec(name: name, colorHex: nil, icon: "").dataStoreID
        // A previous owner of this name may still use the legacy store after a rename.
        let id = storeIDs.values.contains(legacy) ? UUID() : legacy
        storeIDs[name] = id
        return id
    }

    /// A Space renamed in the config: its tabs, store id and window references move to the new name.
    @discardableResult
    mutating func renameSpace(from old: String, to new: String) -> Bool {
        guard old != new, spaces[new] == nil, storeIDs[new] == nil else { return false }
        if let s = spaces.removeValue(forKey: old) { spaces[new] = s }
        storeIDs[new] = storeID(for: old)
        storeIDs[old] = nil
        if activeSpace == old { activeSpace = new }
        spaceOrder = spaceOrder?.map { $0 == old ? new : $0 }
        for i in windows.indices where windows[i].space == old { windows[i].space = new }
        return true
    }

    /// One name gone and one new name: the Space was renamed (typing in the config, or an edit
    /// made while ArcLite was closed). Anything else is not a rename.
    static func detectRename(old: [String], new: [String]) -> (from: String, to: String)? {
        let gone = old.filter { !new.contains($0) }, added = new.filter { !old.contains($0) }
        guard gone.count == 1, added.count == 1, old.count == new.count else { return nil }
        return (gone[0], added[0])
    }

    /// Where the session, history and archive live. With --config, beside that config, so test runs
    /// never touch the real ones.
    static var directory: URL {
        let dir: URL
        if let profile = SpaceSpec.sharedStoreID {
            // Two override files in the same folder must never share a saved store mapping.
            dir = ConfigManager.configDirectory.appendingPathComponent(".arclite-\(profile.uuidString)")
        } else {
            dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ArcLite")
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var url: URL { directory.appendingPathComponent("state.json") }

    static func load() -> SavedState { load(from: url).state }

    private static func decode(_ file: URL) throws -> SavedState {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try dec.decode(SavedState.self, from: Data(contentsOf: file))
    }

    /// Reads a saved session. A file that exists but cannot be decoded is copied to
    /// `state.json.unreadable-<date>` first (returned as `backup`), and the session then comes from
    /// `state.json.bak` if that one reads. The next save never destroys the only copy of the user's tabs.
    static func load(from file: URL, now: Date = Date()) -> (state: SavedState, backup: URL?) {
        let bak = SafeFile.backupURL(file)
        guard FileManager.default.fileExists(atPath: file.path) else {
            // Gone (deleted by hand, or a crash between steps): the backup is better than nothing.
            if FileManager.default.fileExists(atPath: bak.path), var s = try? decode(bak) {
                Log.write("state: \(file.path) is missing; restored the session from \(bak.lastPathComponent)")
                s.restoredFromBackup = true
                return (s, nil)
            }
            return (SavedState(), nil)
        }
        do {
            let s = try decode(file)
            if s.version > formatVersion {
                // Written by a newer build: fields this build doesn't know would be lost on save.
                SafeFile.copyAside(file, suffix: "v\(s.version)", now: now, onlyIfMissing: true)
                Log.write("state: \(file.path) is format \(s.version) (this build writes \(formatVersion)); kept a copy")
            }
            return (s, nil)
        } catch {
            guard let backup = SafeFile.copyAside(file, suffix: "unreadable", now: now) else {
                Log.write("state: cannot read \(file.path) and cannot back it up: \(error); this session will not save over it")
                var s = SavedState(); s.saveBlocked = true
                return (s, nil)
            }
            Log.write("state: cannot read \(file.path) (\(error)); saved a copy at \(backup.path)")
            if FileManager.default.fileExists(atPath: bak.path), var s = try? decode(bak) {
                Log.write("state: restored the session from \(bak.lastPathComponent)")
                s.restoredFromBackup = true
                return (s, backup)
            }
            return (SavedState(), backup)
        }
    }

    @discardableResult
    func save() -> Bool { save(to: Self.url) }

    /// Writes atomically (temp file + rename). Before replacing a readable state.json, it is copied
    /// to state.json.bak at most every `backupEvery` seconds. Returns false if nothing was written.
    @discardableResult
    func save(to file: URL, now: Date = Date(), backupEvery: TimeInterval = 600) -> Bool {
        guard !saveBlocked else { return false }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = .prettyPrinted
        do {
            var out = self
            out.version = Self.formatVersion
            let data = try enc.encode(out)
            SafeFile.rotateBackup(file, now: now, every: backupEvery) { (try? Self.decode($0)) != nil }
            try data.write(to: file, options: .atomic)
            return true
        } catch {
            Log.write("state: cannot save \(file.path): \(error)")
            return false
        }
    }
}

/// Backup helpers shared by state.json, history.json and archive.json.
enum SafeFile {
    static func backupURL(_ file: URL) -> URL { file.appendingPathExtension("bak") }

    /// Copies `file` to `<file>.<suffix>-<date>` (or `<file>.<suffix>` with `onlyIfMissing`).
    /// Returns the copy, or nil if it could not be made.
    @discardableResult
    static func copyAside(_ file: URL, suffix: String, now: Date = Date(), onlyIfMissing: Bool = false) -> URL? {
        let fm = FileManager.default
        if onlyIfMissing {
            let dest = file.appendingPathExtension(suffix)
            if fm.fileExists(atPath: dest.path) { return dest }
            return (try? fm.copyItem(at: file, to: dest)) == nil ? nil : dest
        }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
        var dest = file.appendingPathExtension("\(suffix)-\(f.string(from: now))")
        var n = 2
        while fm.fileExists(atPath: dest.path) {
            dest = file.appendingPathExtension("\(suffix)-\(f.string(from: now))-\(n)"); n += 1
        }
        do { try fm.copyItem(at: file, to: dest); return dest } catch { return nil }
    }

    /// Replaces `<file>.bak` with `file` if the backup is missing or older than `every` seconds and
    /// `file` still reads (`readable`), so a damaged file never replaces a good backup.
    static func rotateBackup(_ file: URL, now: Date, every: TimeInterval, readable: (URL) -> Bool) {
        let fm = FileManager.default, bak = backupURL(file)
        guard fm.fileExists(atPath: file.path) else { return }
        if let d = (try? fm.attributesOfItem(atPath: bak.path))?[.modificationDate] as? Date, now.timeIntervalSince(d) < every { return }
        guard readable(file) else { return }
        let tmp = bak.appendingPathExtension("tmp")
        try? fm.removeItem(at: tmp)
        guard (try? fm.copyItem(at: file, to: tmp)) != nil else { return }
        _ = try? fm.replaceItemAt(bak, withItemAt: tmp)
        if !fm.fileExists(atPath: bak.path) { try? fm.moveItem(at: tmp, to: bak) }
        try? fm.setAttributes([.modificationDate: now], ofItemAtPath: bak.path)
    }

    /// Reads a JSON file of `T`. A file that exists but does not decode is copied aside and the
    /// backup is tried; `blocked` is true when neither works and the copy failed (do not save over it).
    static func loadJSON<T: Decodable>(_ type: T.Type, from file: URL, what: String) -> (value: T?, blocked: Bool) {
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        func read(_ u: URL) throws -> T { try dec.decode(T.self, from: Data(contentsOf: u)) }
        let bak = backupURL(file)
        guard FileManager.default.fileExists(atPath: file.path) else { return ((try? read(bak)), false) }
        do { return (try read(file), false) } catch {
            let copy = copyAside(file, suffix: "unreadable")
            Log.write("\(what): cannot read \(file.path) (\(error)); copy: \(copy?.path ?? "none")")
            if let v = try? read(bak) { Log.write("\(what): restored from \(bak.lastPathComponent)"); return (v, false) }
            return (nil, copy == nil)
        }
    }
}
