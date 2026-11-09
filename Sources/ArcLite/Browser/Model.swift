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

    /// A stable UUID per Space name: the identity of its separate website data store.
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
    let id = UUID()
    var url: URL?
    var title: String
    var pinned: Bool
    /// Where a pinned tab returns when it is closed (Arc behavior).
    var pinnedURL: URL?
    var webView: WKWebView?
    var lastActive: Date
    var frozen = false
    /// When the current web view was created (lifecycle counts it as use).
    var loadedAt: Date?
    /// Frame ids currently playing audible media (see MediaTracker).
    var playingFrames: Set<String> = []
    /// WKWebView.interactionState saved at discard (back/forward list, scroll position) and the URL it
    /// belongs to. Used only if the tab still points at that URL when it reloads.
    var savedInteraction: (state: Any, url: URL?)?
    var favicon: NSImage?
    /// When this tab's page last crashed and was reloaded, to stop a page that crashes on load
    /// from reloading forever.
    var lastCrashReload: Date?
    var observations: [NSKeyValueObservation] = []

    init(url: URL?, title: String = "", pinned: Bool = false, lastActive: Date = Date()) {
        self.url = url
        self.title = title
        self.pinned = pinned
        self.pinnedURL = pinned ? url : nil
        self.lastActive = lastActive
    }

    var displayTitle: String {
        if !title.isEmpty { return title }
        return url?.host ?? url?.absoluteString ?? "New Tab"
    }
}

final class Space {
    var spec: SpaceSpec
    /// Pinned tabs and folders.
    let root = Folder(name: "")
    var today: [Tab] = []
    var activeTabID: UUID?

    init(spec: SpaceSpec) { self.spec = spec }

    /// Pinned tabs in sidebar order, folders flattened.
    var pinned: [Tab] { root.tabs }
    var allTabs: [Tab] { pinned + today }
    var activeTab: Tab? { allTabs.first { $0.id == activeTabID } }
}

/// What is saved between launches (~/Library/Application Support/ArcLite/state.json).
struct SavedState: Codable {
    struct SavedTab: Codable, Equatable { var url: String; var title: String; var pinnedURL: String?; var lastActive: Date?; var folder: String? }
    /// `pinned` is flat with "Outer / Inner" folder names, so older builds can still read the file;
    /// `pinnedTree` keeps the real folder tree, empty and collapsed folders included.
    struct SavedSpace: Codable {
        var pinned: [SavedTab]
        var today: [SavedTab]
        var activeIndex: Int?
        var pinnedTree: [SavedNode]? = nil

        init(pinned: [SavedTab], today: [SavedTab], activeIndex: Int?, pinnedTree: [SavedNode]? = nil) {
            self.pinned = pinned; self.today = today; self.activeIndex = activeIndex; self.pinnedTree = pinnedTree
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            pinned = try c.decodeIfPresent([SavedTab].self, forKey: .pinned) ?? []
            today = try c.decodeIfPresent([SavedTab].self, forKey: .today) ?? []
            activeIndex = try c.decodeIfPresent(Int.self, forKey: .activeIndex)
            pinnedTree = try c.decodeIfPresent([SavedNode].self, forKey: .pinnedTree)
        }
    }
    var spaces: [String: SavedSpace] = [:]
    var activeSpace: String?
    /// Spaces created by Arc import (config spaces always come first).
    var extraSpaces: [SpaceSpec] = []
    /// Set when state.json exists but could neither be read nor copied aside: saving would replace
    /// the user's only copy with an empty session, so this run never writes it. Not saved.
    var saveBlocked = false

    private enum CodingKeys: String, CodingKey { case spaces, activeSpace, extraSpaces }

    init() {}

    /// Missing keys get their defaults, so a hand-edited or older file still loads instead of being
    /// set aside as unreadable.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        spaces = try c.decodeIfPresent([String: SavedSpace].self, forKey: .spaces) ?? [:]
        activeSpace = try c.decodeIfPresent(String.self, forKey: .activeSpace)
        extraSpaces = try c.decodeIfPresent([SpaceSpec].self, forKey: .extraSpaces) ?? []
    }

    /// Where the session, history and archive live. With --config, beside that config, so test runs
    /// never touch the real ones.
    static var directory: URL {
        let dir = ConfigManager.overridePath != nil ? ConfigManager.configDirectory
            : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("ArcLite")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static var url: URL { directory.appendingPathComponent("state.json") }

    static func load() -> SavedState { load(from: url).state }

    /// Reads a saved session. A file that exists but cannot be decoded is copied to
    /// `state.json.unreadable-<date>` first (returned as `backup`), so the next save, which starts
    /// from an empty session, never destroys the only copy of the user's tabs.
    static func load(from file: URL, now: Date = Date()) -> (state: SavedState, backup: URL?) {
        guard FileManager.default.fileExists(atPath: file.path) else { return (SavedState(), nil) }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        do {
            let d = try Data(contentsOf: file)
            return (try dec.decode(SavedState.self, from: d), nil)
        } catch {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
            var backup = file.appendingPathExtension("unreadable-\(f.string(from: now))")
            var n = 2
            while FileManager.default.fileExists(atPath: backup.path) {
                backup = file.appendingPathExtension("unreadable-\(f.string(from: now))-\(n)"); n += 1
            }
            do { try FileManager.default.copyItem(at: file, to: backup) } catch {
                Log.write("state: cannot read \(file.path) and cannot back it up: \(error); this session will not save over it")
                var s = SavedState(); s.saveBlocked = true
                return (s, nil)
            }
            Log.write("state: cannot read \(file.path) (\(error)); saved a copy at \(backup.path)")
            return (SavedState(), backup)
        }
    }

    func save() { save(to: Self.url) }

    func save(to file: URL) {
        guard !saveBlocked else { return }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601; enc.outputFormatting = .prettyPrinted
        do { try enc.encode(self).write(to: file, options: .atomic) } catch { Log.write("state: cannot save \(file.path): \(error)") }
    }
}
