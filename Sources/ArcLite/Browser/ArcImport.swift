import ArcLiteImport
import Foundation

/// Adapts the ArcLiteImport tree to the app model: Spaces and their pinned tabs.
/// Nested folders become one folder level named "Outer / Inner"; favourites and unpinned tabs are not imported.
enum ArcImport {
    struct PinnedTab: Equatable {
        var title: String
        var url: URL
        var folder: String?
    }

    struct ImportedSpace {
        var spec: SpaceSpec
        var pinned: [PinnedTab]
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
        return sidebar.spaces.map { sp in
            var name = sp.title, n = 2
            while used.contains(name) { name = "\(sp.title) \(n)"; n += 1 }
            used.insert(name)
            return ImportedSpace(spec: SpaceSpec(name: name, colorHex: sp.colorHex, emoji: sp.emoji ?? String(sp.title.prefix(1))),
                                 pinned: sp.pinned.flatMap { tabs(in: $0, folder: nil) })
        }
    }

    private static func tabs(in node: ArcNode, folder: String?) -> [PinnedTab] {
        switch node {
        case .tab(let t): return [PinnedTab(title: t.title, url: t.url, folder: folder)]
        case .folder(let f):
            let name = folder.map { "\($0) / \(f.title)" } ?? f.title
            return f.children.flatMap { tabs(in: $0, folder: name) }
        }
    }

    /// What an import adds to the current Spaces.
    struct Plan {
        /// Spaces that do not exist yet, in Arc order.
        var newSpaces: [SpaceSpec] = []
        /// Pinned tabs to append, with their Space name, in Arc order.
        var tabs: [(space: String, tab: PinnedTab)] = []
    }

    /// Spaces match by name, pinned tabs by URL within their Space (`existing` maps each current Space
    /// name to its pinned URLs). A URL pinned twice in one Arc Space is added once, so importing the
    /// same file again adds nothing.
    static func plan(_ imported: [ImportedSpace], existing: [String: Set<URL>]) -> Plan {
        var plan = Plan()
        var have = existing
        for sp in imported {
            let name = sp.spec.name
            if have[name] == nil {
                have[name] = []
                plan.newSpaces.append(sp.spec)
            }
            for t in sp.pinned where have[name, default: []].insert(t.url).inserted {
                plan.tabs.append((name, t))
            }
        }
        return plan
    }
}
