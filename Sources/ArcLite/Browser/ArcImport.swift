import ArcLiteImport
import Foundation

/// Adapts the ArcLiteImport tree to the app model: Spaces and their pinned tabs.
/// Nested folders become one folder level named "Outer / Inner"; favourites are not imported.
enum ArcImport {
    struct ImportedSpace {
        var spec: SpaceSpec
        var pinned: [(title: String, url: URL, folder: String?)]
    }

    static func read(_ url: URL) throws -> [ImportedSpace] {
        let sidebar = try ArcImporter.read(contentsOf: url)
        for w in sidebar.warnings { Log.write("arc import: \(w)") }
        return sidebar.spaces.map { sp in
            ImportedSpace(spec: SpaceSpec(name: sp.title, colorHex: sp.colorHex, emoji: sp.emoji ?? String(sp.title.prefix(1))),
                          pinned: sp.pinned.flatMap { tabs(in: $0, folder: nil) })
        }
    }

    private static func tabs(in node: ArcNode, folder: String?) -> [(title: String, url: URL, folder: String?)] {
        switch node {
        case .tab(let t): return [(t.title, t.url, folder)]
        case .folder(let f):
            let name = folder.map { "\($0) / \(f.title)" } ?? f.title
            return f.children.flatMap { tabs(in: $0, folder: name) }
        }
    }
}
