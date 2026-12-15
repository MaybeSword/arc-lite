import ArcLiteImport
import Foundation

/// Adapts the ArcLiteImport tree to the app model: Spaces and their pinned tabs and folders.
/// Folders keep their nesting, empty ones included. Arc's favourites are shared by every Space of a
/// profile, so they go into a "Favorites" folder in the first Space of that profile only; favourites
/// of a profile no Space uses go into the first Space.
/// Unpinned (Today) tabs are not imported.
enum ArcImport {
    struct PinnedTab: Equatable {
        var title: String
        var url: URL
    }

    indirect enum Node: Equatable {
        case tab(PinnedTab)
        case folder(String, [Node])
    }

    struct ImportedSpace {
        var spec: SpaceSpec
        var pinned: [Node]

        /// Pinned tabs in tree order, folders flattened away.
        var tabs: [PinnedTab] { pinned.flatMap(ArcImport.tabs) }
    }

    static func read(_ url: URL) throws -> [ImportedSpace] {
        let sidebar = try ArcImporter.read(contentsOf: url)
        for w in sidebar.warnings { Log.write("arc import: \(w)") }
        return spaces(from: sidebar)
    }

    /// Arc Spaces with the same title (Arc allows that) get " 2", " 3"... in file order, so they stay
    /// separate and a second import maps them to the same ArcLite Spaces again.
    static func spaces(from sidebar: ArcSidebar) -> [ImportedSpace] {
        var used = Set<String>()
        var profilesWithFavorites = Set<String>()
        var result = sidebar.spaces.map { sp in
            var name = sp.title, n = 2
            while used.contains(name) { name = "\(sp.title) \(n)"; n += 1 }
            used.insert(name)
            var pinned = sp.pinned.map(node)
            if !sp.favorites.isEmpty, profilesWithFavorites.insert(sp.profile ?? "default").inserted {
                pinned.insert(.folder("Favorites", sp.favorites.map(node)), at: 0)
            }
            return ImportedSpace(spec: SpaceSpec(name: name, colorHex: sp.colorHex, icon: sp.emoji ?? ""), pinned: pinned)
        }
        // Favourites of a profile no Space uses (often Arc's default profile) would otherwise be lost.
        // They go into the first Space, default profile first then by key, so a reimport finds the same
        // folder by name and adds nothing.
        let represented = Set(sidebar.spaces.map { $0.profile ?? "default" })
        let orphans = sidebar.favoritesByProfile
            .filter { !represented.contains($0.key) && !$0.value.isEmpty }
            .sorted { ($0.key == "default" ? 0 : 1, $0.key) < ($1.key == "default" ? 0 : 1, $1.key) }
        if !result.isEmpty {
            var at = result[0].pinned.first.map { if case .folder("Favorites", _) = $0 { return 1 }; return 0 } ?? 0
            for (profile, favs) in orphans {
                result[0].pinned.insert(.folder(favoritesFolderName(profile: profile), favs.map(node)), at: at)
                at += 1
            }
        }
        return result
    }

    /// "Favorites" for the default profile, "Favorites (Name)" for a custom profile "custom:Name".
    static func favoritesFolderName(profile: String) -> String {
        if profile == "default" { return "Favorites" }
        let name = profile.hasPrefix("custom:") ? String(profile.dropFirst("custom:".count)) : profile
        return "Favorites (\(name))"
    }

    private static func node(_ n: ArcNode) -> Node {
        switch n {
        case .tab(let t): return .tab(PinnedTab(title: t.title, url: t.url))
        case .folder(let f): return .folder(f.title, f.children.map(node))
        }
    }

    static func tabs(in node: Node) -> [PinnedTab] {
        switch node {
        case .tab(let t): return [t]
        case .folder(_, let children): return children.flatMap(tabs)
        }
    }

    /// Spaces in `imported` whose name is not in `existing`, in Arc order.
    static func newSpaces(_ imported: [ImportedSpace], existing: Set<String>) -> [SpaceSpec] {
        imported.map(\.spec).filter { !existing.contains($0.name) }
    }

    /// Adds imported nodes to a pinned folder. A folder matches an existing one by name at the same
    /// level; a tab is skipped when its URL is already pinned anywhere in the Space (`pinnedURLs`,
    /// updated as tabs are added). So importing the same file again adds nothing.
    /// Returns the number of tabs added.
    @discardableResult
    static func merge(_ nodes: [Node], into folder: Folder, pinnedURLs: inout Set<URL>) -> Int {
        var added = 0
        for n in nodes {
            switch n {
            case .tab(let p):
                guard pinnedURLs.insert(p.url).inserted else { continue }
                folder.items.append(.tab(Tab(url: p.url, title: p.title, pinned: true)))
                added += 1
            case .folder(let name, let children):
                let f: Folder
                if let existing = folder.child(named: name) { f = existing } else {
                    f = Folder(name: name)
                    folder.items.append(.folder(f))
                }
                added += merge(children, into: f, pinnedURLs: &pinnedURLs)
            }
        }
        return added
    }
}
