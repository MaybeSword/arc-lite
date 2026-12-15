import ArcLiteImport
import Foundation

/// Adapts the ArcLiteImport tree to the app model: Spaces and their pinned tabs and folders.
/// Folders keep their nesting, empty ones included. Arc's favourites are shared by every Space of a
/// profile, so they go into a "Favorites" folder in the first Space of that profile only; favourites
/// of a profile no Space uses go into the first Space.
/// Today tabs are imported by `mergeToday`. Items carry their Arc ids so a later import finds them.
enum ArcImport {
    /// `arcID` is the Arc item id (nil for items made in a test or a file without ids). Equality
    /// compares content only.
    struct PinnedTab: Equatable {
        var title: String
        var url: URL
        var arcID: String? = nil

        static func == (a: PinnedTab, b: PinnedTab) -> Bool { a.title == b.title && a.url == b.url }
    }

    indirect enum Node: Equatable {
        case tab(PinnedTab)
        case folder(String, [Node], arcID: String? = nil)

        static func == (a: Node, b: Node) -> Bool {
            switch (a, b) {
            case (.tab(let x), .tab(let y)): return x == y
            case (.folder(let n1, let c1, _), .folder(let n2, let c2, _)): return n1 == n2 && c1 == c2
            default: return false
            }
        }
    }

    struct ImportedSpace {
        var spec: SpaceSpec
        var pinned: [Node]
        /// Arc's Space id ("" when the file had none), to find the same ArcLite Space after a rename.
        var arcID: String = ""
        /// Arc profile key ("default" or "custom:<directory>"); nil = the default profile.
        var profile: String? = nil
        /// Today (unpinned) tabs, top to bottom as Arc shows them.
        var today: [PinnedTab] = []

        /// Pinned tabs in tree order, folders flattened away.
        var tabs: [PinnedTab] { pinned.flatMap(ArcImport.tabs) }
    }

    static func read(_ url: URL, pinned: Bool = true, favorites: Bool = true) throws -> [ImportedSpace] {
        let sidebar = try ArcImporter.read(contentsOf: url)
        for w in sidebar.warnings { Log.write("arc import: \(w)") }
        return spaces(from: sidebar, pinned: pinned, favorites: favorites)
    }

    /// Arc Spaces with the same title (Arc allows that) get " 2", " 3"... in file order, so they stay
    /// separate and a second import maps them to the same ArcLite Spaces again.
    /// `pinned: false` leaves out pinned tabs and folders, `favorites: false` the Favorites folders.
    static func spaces(from sidebar: ArcSidebar, pinned includePinned: Bool = true, favorites includeFavorites: Bool = true) -> [ImportedSpace] {
        var used = Set<String>()
        var profilesWithFavorites = Set<String>()
        var result = sidebar.spaces.map { sp in
            var name = sp.title, n = 2
            while used.contains(name) { name = "\(sp.title) \(n)"; n += 1 }
            used.insert(name)
            var pinned = includePinned ? sp.pinned.map(node) : []
            let profile = sp.profile ?? "default"
            if includeFavorites, !sp.favorites.isEmpty, profilesWithFavorites.insert(profile).inserted {
                pinned.insert(.folder("Favorites", sp.favorites.map(node), arcID: favoritesID(profile)), at: 0)
            }
            return ImportedSpace(spec: SpaceSpec(name: name, colorHex: sp.colorHex, icon: sp.emoji ?? ""), pinned: pinned,
                                 arcID: sp.id, profile: sp.profile,
                                 today: sp.today.map { PinnedTab(title: $0.title, url: $0.url, arcID: $0.id) })
        }
        // Favourites of a profile no Space uses (often Arc's default profile) would otherwise be lost.
        // They go into the first Space, default profile first then by key, so a reimport finds the same
        // folder by name and adds nothing.
        let represented = Set(sidebar.spaces.map { $0.profile ?? "default" })
        let orphans = sidebar.favoritesByProfile
            .filter { !represented.contains($0.key) && !$0.value.isEmpty }
            .sorted { ($0.key == "default" ? 0 : 1, $0.key) < ($1.key == "default" ? 0 : 1, $1.key) }
        if includeFavorites, !result.isEmpty {
            var at = result[0].pinned.first.map { if case .folder("Favorites", _, _) = $0 { return 1 }; return 0 } ?? 0
            for (profile, favs) in orphans {
                result[0].pinned.insert(.folder(favoritesFolderName(profile: profile), favs.map(node), arcID: favoritesID(profile)), at: at)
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

    /// Favourites folders are not Arc items; this stands in for an Arc id, one per profile.
    static func favoritesID(_ profile: String) -> String { "arclite.favorites.\(profile)" }

    private static func node(_ n: ArcNode) -> Node {
        switch n {
        case .tab(let t): return .tab(PinnedTab(title: t.title, url: t.url, arcID: t.id))
        case .folder(let f): return .folder(f.title, f.children.map(node), arcID: f.id)
        }
    }

    static func tabs(in node: Node) -> [PinnedTab] {
        switch node {
        case .tab(let t): return [t]
        case .folder(_, let children, _): return children.flatMap(tabs)
        }
    }

    /// Spaces in `imported` whose name is not in `existing`, in Arc order.
    static func newSpaces(_ imported: [ImportedSpace], existing: Set<String>) -> [SpaceSpec] {
        imported.map(\.spec).filter { !existing.contains($0.name) }
    }

    /// Reserve existing Arc associations first, including renamed Spaces. Never merge a new
    /// Space into one already associated with a different Arc id.
    static func resolve(_ imported: [ImportedSpace], against existing: [Space]) -> [ImportedSpace] {
        var reserved = Set(existing.filter { $0.arcSpaceID != nil }.map(\.spec.name))
        return imported.map { source in
            var item = source
            if !source.arcID.isEmpty, let match = existing.first(where: { $0.arcSpaceID == source.arcID }) {
                item.spec.name = match.spec.name
            } else {
                var n = 2
                while reserved.contains(item.spec.name) {
                    item.spec.name = "\(source.spec.name) \(n)"
                    n += 1
                }
                reserved.insert(item.spec.name)
            }
            return item
        }
    }

    /// What a Space already holds, so imported items are recognized instead of added twice.
    final class MergeIndex {
        /// Arc ids of the Space's tabs, pinned and Today.
        var tabIDs: Set<String> = []
        /// The Space's folders by Arc id, wherever they are in the tree now.
        var folders: [String: Folder] = [:]
        /// Pinned URLs, for imported items without an Arc id.
        var urls: Set<URL> = []
        /// Pinned tabs with no Arc id (pinned by hand, or imported by a build that kept no ids), by
        /// URL. An Arc item with that URL takes one over instead of adding a copy.
        var unclaimed: [URL: [Tab]] = [:]

        init(root: Folder, today: [Tab] = []) {
            for t in root.tabs {
                if let id = t.arcID { tabIDs.insert(id) }
                guard let u = t.pinnedURL ?? t.url else { continue }
                urls.insert(u)
                if t.arcID == nil { unclaimed[u, default: []].append(t) }
            }
            for t in today { if let id = t.arcID { tabIDs.insert(id) } }
            for f in root.folders { if let id = f.arcID, folders[id] == nil { folders[id] = f } }
        }

        func claim(_ url: URL, as id: String) -> Bool {
            guard var list = unclaimed[url], !list.isEmpty else { return false }
            let t = list.removeFirst()
            unclaimed[url] = list
            t.arcID = id
            tabIDs.insert(id)
            return true
        }
    }

    /// Adds imported nodes to a pinned folder, so importing the same file again adds nothing.
    ///
    /// An item with an Arc id is matched by that id anywhere in the Space: a folder the user moved or
    /// renamed still gets its new tabs, two Arc folders with the same name stay two folders, and the
    /// same URL in two Arc folders stays in both. When no ArcLite item has the id yet, a folder of the
    /// same name at that level, or a pinned tab with the same URL, that has no id is taken over (an
    /// import made before ids were kept, or a pin made by hand), so upgrading adds no copies.
    /// Items without an id fall back to name and URL: a folder matches by name at the same level and a
    /// tab is skipped when its URL is already pinned anywhere in the Space.
    /// Returns the number of tabs added.
    @discardableResult
    static func merge(_ nodes: [Node], into folder: Folder, index: MergeIndex) -> Int {
        var added = 0
        for n in nodes {
            switch n {
            case .tab(let p):
                if let id = p.arcID {
                    if index.tabIDs.contains(id) || index.claim(p.url, as: id) { continue }
                    index.tabIDs.insert(id)
                } else if index.urls.contains(p.url) { continue }
                index.urls.insert(p.url)
                let t = Tab(url: p.url, title: p.title, pinned: true)
                t.arcID = p.arcID
                folder.items.append(.tab(t))
                added += 1
            case .folder(let name, let children, let id):
                let f: Folder
                if let id, let known = index.folders[id] { f = known }
                else if let existing = folder.items.lazy.compactMap({ item -> Folder? in
                    if case .folder(let x) = item, x.name == name, x.arcID == nil { return x }
                    return nil
                }).first ?? (id == nil ? folder.child(named: name) : nil) {
                    f = existing
                } else {
                    f = Folder(name: name)
                    folder.items.append(.folder(f))
                }
                if let id, f.arcID == nil { f.arcID = id; index.folders[id] = f }
                added += merge(children, into: f, index: index)
            }
        }
        return added
    }

    /// Adds Arc's Today tabs to a Space's Today list, top to bottom as Arc shows them. A tab whose Arc id
    /// the Space holds, or that an earlier import already brought over (`imported`, kept after the tab
    /// is archived or closed), is skipped; so is one without an id whose URL is already open in Today.
    /// Returns the tabs added.
    @discardableResult
    static func mergeToday(_ tabs: [PinnedTab], into space: Space, index: MergeIndex, imported: inout Set<String>) -> [Tab] {
        var out: [Tab] = []
        for p in tabs {
            if let id = p.arcID {
                guard !index.tabIDs.contains(id), !imported.contains(id) else { continue }
                index.tabIDs.insert(id)
                imported.insert(id)
            } else if space.today.contains(where: { $0.url == p.url }) || out.contains(where: { $0.url == p.url }) { continue }
            let t = Tab(url: p.url, title: p.title)
            t.arcID = p.arcID
            out.append(t)
        }
        // The sidebar shows Today newest last-appended first, so append bottom to top.
        space.today.append(contentsOf: out.reversed())
        return out
    }
}
