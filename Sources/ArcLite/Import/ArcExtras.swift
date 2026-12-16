import Foundation

// Each Arc profile's Chromium bookmarks (bookmarks bar and Other bookmarks). Plain JSON, so no
// Keychain access is needed.

enum ArcBookmarks {
    /// The bookmarks bar and "Other bookmarks" of one profile as a folder tree; nil if there are none.
    static func folder(file: URL, profile: String) -> ArcImport.Node? {
        guard let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let roots = json["roots"] as? [String: Any] else { return nil }
        var children: [ArcImport.Node] = []
        for key in ["bookmark_bar", "other"] {
            guard let root = roots[key] as? [String: Any] else { continue }
            children += nodes(root["children"] as? [[String: Any]] ?? [], depth: 0)
        }
        guard !children.isEmpty else { return nil }
        return .folder("Bookmarks", children, arcID: "bookmarks:\(profile)")
    }

    private static func nodes(_ items: [[String: Any]], depth: Int) -> [ArcImport.Node] {
        guard depth < 32 else { return [] }
        return items.compactMap { item in
            let id = (item["guid"] as? String).map { "bookmark:\($0)" }
            let name = item["name"] as? String ?? ""
            switch item["type"] as? String {
            case "url":
                guard let s = item["url"] as? String, let url = URL(string: s),
                      ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.user == nil, url.password == nil else { return nil }
                return .tab(.init(title: name.isEmpty ? (url.host ?? s) : name, url: url, arcID: id))
            case "folder":
                let kids = nodes(item["children"] as? [[String: Any]] ?? [], depth: depth + 1)
                return kids.isEmpty ? nil : .folder(name.isEmpty ? "Folder" : name, kids, arcID: id)
            default: return nil
            }
        }
    }

    /// Puts each profile's bookmarks into the first Space of that profile, after its pins.
    /// Returns how many bookmarks were found.
    @discardableResult
    static func add(to spaces: inout [ArcImport.ImportedSpace], sidebar: URL) -> Int {
        let userData = sidebar.deletingLastPathComponent().appendingPathComponent("User Data")
        var seen = Set<String>(), count = 0
        for i in spaces.indices {
            let profile = spaces[i].profile ?? "default"
            guard seen.insert(profile).inserted,
                  let dir = ArcSecrets.folder(for: profile, userData: userData),
                  let node = folder(file: dir.appendingPathComponent("Bookmarks"), profile: profile) else { continue }
            spaces[i].pinned.append(node)
            count += ArcImport.tabs(in: node).count
        }
        return count
    }
}
