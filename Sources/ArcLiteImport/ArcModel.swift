import Foundation

/// The result of reading Arc's `StorableSidebar.json`.
public struct ArcSidebar: Equatable, Sendable {
    /// The file's top-level `version` value (nil if absent).
    public var formatVersion: Int?
    public var spaces: [ArcSpace]
    /// Non-fatal problems: unknown version, dangling ids, bad URLs, cycles.
    public var warnings: [String]
    /// Every favourites (top apps) section, keyed by profile ("default" or "custom:<directory>"),
    /// including profiles that no Space uses.
    public var favoritesByProfile: [String: [ArcNode]]

    public init(formatVersion: Int?, spaces: [ArcSpace], warnings: [String] = [], favoritesByProfile: [String: [ArcNode]] = [:]) {
        self.formatVersion = formatVersion
        self.spaces = spaces
        self.warnings = warnings
        self.favoritesByProfile = favoritesByProfile
    }

    /// Pinned tabs across all Spaces (inside folders too). Favourites are not counted.
    public var pinnedTabCount: Int { spaces.reduce(0) { $0 + $1.pinnedTabCount } }
    /// Folders across all Spaces' pinned trees.
    public var folderCount: Int { spaces.reduce(0) { $0 + $1.folderCount } }
    /// Deepest folder nesting across all Spaces (0 = no folders).
    public var maxFolderDepth: Int { spaces.map(\.maxFolderDepth).max() ?? 0 }
}

/// One Arc Space.
public struct ArcSpace: Equatable, Sendable {
    public var id: String
    public var title: String
    /// From `customInfo.iconType` (`emoji_v2`, or the `emoji` code point).
    public var emoji: String?
    /// `#RRGGBB` from `customInfo.windowTheme` (primary palette mid tone, else background color).
    public var colorHex: String?
    /// Arc profile key: "default" or "custom:<directory>". nil if absent.
    public var profile: String?
    /// The pinned section as a tree.
    public var pinned: [ArcNode]
    /// Arc favourites (top apps) of this Space's profile. Shared by every Space of that profile.
    public var favorites: [ArcNode]
    /// Number of tabs in the unpinned ("Today") section.
    public var unpinnedTabCount: Int
    /// The unpinned ("Today") tabs in sidebar order, with any grouping (split views) flattened away.
    public var today: [ArcTab]

    public init(id: String, title: String, emoji: String? = nil, colorHex: String? = nil, profile: String? = nil,
                pinned: [ArcNode] = [], favorites: [ArcNode] = [], unpinnedTabCount: Int = 0, today: [ArcTab] = []) {
        self.id = id; self.title = title; self.emoji = emoji; self.colorHex = colorHex; self.profile = profile
        self.pinned = pinned; self.favorites = favorites; self.unpinnedTabCount = unpinnedTabCount; self.today = today
    }

    public var pinnedTabCount: Int { pinned.reduce(0) { $0 + $1.tabCount } }
    public var folderCount: Int { pinned.reduce(0) { $0 + $1.folderCount } }
    public var maxFolderDepth: Int { pinned.map(\.folderDepth).max() ?? 0 }
    /// Pinned tabs in tree order with folders flattened away.
    public var flattenedPinnedTabs: [ArcTab] { pinned.flatMap(\.flattenedTabs) }
}

/// `id` is Arc's item id, stable across edits in Arc, used to recognize the item on a later import.
/// Equality compares content (title, URL, children) only, not the id.
public struct ArcTab: Equatable, Sendable {
    public var title: String
    public var url: URL
    public var id: String?
    public init(title: String, url: URL, id: String? = nil) { self.title = title; self.url = url; self.id = id }
    public static func == (a: ArcTab, b: ArcTab) -> Bool { a.title == b.title && a.url == b.url }
}

public struct ArcFolder: Equatable, Sendable {
    public var title: String
    public var children: [ArcNode]
    public var id: String?
    public init(title: String, children: [ArcNode], id: String? = nil) { self.title = title; self.children = children; self.id = id }
    public static func == (a: ArcFolder, b: ArcFolder) -> Bool { a.title == b.title && a.children == b.children }
}

/// A pinned entry: a tab or a folder of entries.
public indirect enum ArcNode: Equatable, Sendable {
    case tab(ArcTab)
    case folder(ArcFolder)

    public var tabCount: Int {
        switch self {
        case .tab: return 1
        case .folder(let f): return f.children.reduce(0) { $0 + $1.tabCount }
        }
    }

    public var folderCount: Int {
        switch self {
        case .tab: return 0
        case .folder(let f): return 1 + f.children.reduce(0) { $0 + $1.folderCount }
        }
    }

    /// 0 for a tab, 1 for a folder with no sub-folders, and so on.
    public var folderDepth: Int {
        switch self {
        case .tab: return 0
        case .folder(let f): return 1 + (f.children.map(\.folderDepth).max() ?? 0)
        }
    }

    public var flattenedTabs: [ArcTab] {
        switch self {
        case .tab(let t): return [t]
        case .folder(let f): return f.children.flatMap(\.flattenedTabs)
        }
    }
}

/// Why an import failed. Every case carries a readable description.
public enum ArcImportError: Error, Equatable, LocalizedError, Sendable {
    case unreadableFile(path: String, reason: String)
    case invalidJSON(reason: String)
    case notAnArcSidebar(reason: String)
    case noSpaces

    public var errorDescription: String? {
        switch self {
        case .unreadableFile(let p, let r): return "Can't read \(p): \(r)"
        case .invalidJSON(let r): return "The file is not valid JSON: \(r)"
        case .notAnArcSidebar(let r): return "Not an Arc sidebar file: \(r)"
        case .noSpaces: return "The Arc sidebar file contains no Spaces"
        }
    }
}
