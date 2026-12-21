import Foundation

/// A pinned-site icon in a Space's favorites grid (top of the sidebar), separate from the pinned tab
/// tree: clicking one opens its site. Favourites imported from Arc (see ArcImport) start here too.
struct Favorite: Codable, Equatable {
    var id: UUID
    var title: String
    var url: URL
    /// The Arc item this was imported from, so a later import recognizes it instead of adding a copy.
    var arcID: String?

    init(title: String, url: URL, arcID: String? = nil, id: UUID = UUID()) {
        self.id = id
        self.title = title
        self.url = url
        self.arcID = arcID
    }
}

/// Favourites by Space name, persisted in favorites.json beside state.json. A new file (not
/// state.json) so this feature touches no other save path.
final class FavoritesStore {
    static let shared = FavoritesStore()

    private(set) var bySpace: [String: [Favorite]]
    private let file: URL

    init(file: URL = FavoritesStore.defaultURL) {
        self.file = file
        self.bySpace = Self.load(from: file)
    }

    static var defaultURL: URL { SavedState.directory.appendingPathComponent("favorites.json") }

    static func load(from file: URL) -> [String: [Favorite]] {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        let dec = JSONDecoder()
        return (try? dec.decode([String: [Favorite]].self, from: data)) ?? [:]
    }

    @discardableResult
    func save() -> Bool {
        let enc = JSONEncoder()
        enc.outputFormatting = [.sortedKeys, .prettyPrinted]
        guard let data = try? enc.encode(bySpace) else { return false }
        return (try? data.write(to: file, options: .atomic)) != nil
    }

    func favorites(for space: String) -> [Favorite] { bySpace[space] ?? [] }

    /// Adds a favourite to `space`; does nothing (and returns false) if its URL is already there.
    @discardableResult
    func add(_ favorite: Favorite, to space: String) -> Bool {
        var list = bySpace[space] ?? []
        guard !list.contains(where: { $0.url == favorite.url }) else { return false }
        list.append(favorite)
        bySpace[space] = list
        save()
        return true
    }

    func remove(_ id: UUID, from space: String) {
        guard var list = bySpace[space] else { return }
        list.removeAll { $0.id == id }
        bySpace[space] = list.isEmpty ? nil : list
        save()
    }

    /// Moves a favourite to `index` within its Space's grid (drag to reorder).
    func move(_ id: UUID, to index: Int, in space: String) {
        guard var list = bySpace[space], let from = list.firstIndex(where: { $0.id == id }) else { return }
        let item = list.remove(at: from)
        list.insert(item, at: min(max(index, 0), list.count))
        bySpace[space] = list
        save()
    }

    /// A Space renamed in the config: its favourites move to the new name (mirrors SavedState.renameSpace).
    func renameSpace(from old: String, to new: String) {
        guard old != new, bySpace[new] == nil, let list = bySpace.removeValue(forKey: old) else { return }
        bySpace[new] = list
        save()
    }

    /// Imports Arc's favourites (the tabs inside an ArcImport "Favorites" folder) into a Space's grid,
    /// in order, skipping any already there (matched by Arc id or URL, so a reimport adds nothing).
    /// Returns the number added.
    @discardableResult
    func importArcFavorites(_ tabs: [ArcImport.PinnedTab], into space: String) -> Int {
        var list = bySpace[space] ?? []
        var ids = Set(list.compactMap(\.arcID))
        var urls = Set(list.map(\.url))
        var added = 0
        for t in tabs {
            if let id = t.arcID, ids.contains(id) { continue }
            guard urls.insert(t.url).inserted else { continue }
            if let id = t.arcID { ids.insert(id) }
            list.append(Favorite(title: t.title, url: t.url, arcID: t.arcID))
            added += 1
        }
        if added > 0 { bySpace[space] = list; save() }
        return added
    }
}
