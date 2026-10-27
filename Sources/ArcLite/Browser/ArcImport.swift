import ArcLiteImport
import Foundation

/// Adapts the ArcLiteImport tree to the app model: Spaces and their pinned tabs.
/// Folders are flattened for now (tab titles are kept as-is); favourites are not imported.
enum ArcImport {
    struct ImportedSpace {
        var spec: SpaceSpec
        var pinned: [(String, URL)]
    }

    static func read(_ url: URL) throws -> [ImportedSpace] {
        let sidebar = try ArcImporter.read(contentsOf: url)
        for w in sidebar.warnings { Log.write("arc import: \(w)") }
        return sidebar.spaces.map { sp in
            ImportedSpace(spec: SpaceSpec(name: sp.title, colorHex: sp.colorHex, emoji: sp.emoji ?? String(sp.title.prefix(1))),
                          pinned: sp.flattenedPinnedTabs.map { ($0.title, $0.url) })
        }
    }
}
