import Foundation

/// Reads Arc's StorableSidebar.json: Spaces and their pinned tabs (folders are flattened).
enum ArcImport {
    struct ImportedSpace {
        var spec: SpaceSpec
        var pinned: [(String, URL)]
    }

    struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ s: String) { errorDescription = s }
    }

    static func read(_ url: URL) throws -> [ImportedSpace] {
        guard let data = try? Data(contentsOf: url) else { throw Failure("can't read \(url.path)") }
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sidebar = root["sidebar"] as? [String: Any],
              let containers = sidebar["containers"] as? [[String: Any]],
              let main = containers.first(where: { $0["spaces"] != nil && $0["items"] != nil }) else {
            throw Failure("not an Arc sidebar file")
        }
        // Arc stores lists as [id, object, id, object, ...].
        func objects(_ any: Any?) -> [[String: Any]] { (any as? [Any] ?? []).compactMap { $0 as? [String: Any] } }
        let items = Dictionary(objects(main["items"]).compactMap { o in (o["id"] as? String).map { ($0, o) } }, uniquingKeysWith: { a, _ in a })

        func tabs(under id: String) -> [(String, URL)] {
            guard let item = items[id] else { return [] }
            var out: [(String, URL)] = []
            if let tab = (item["data"] as? [String: Any])?["tab"] as? [String: Any],
               let s = tab["savedURL"] as? String, let u = URL(string: s) {
                out.append(((item["title"] as? String) ?? (tab["savedTitle"] as? String) ?? "", u))
            }
            for child in item["childrenIds"] as? [String] ?? [] { out += tabs(under: child) }
            return out
        }

        var result: [ImportedSpace] = []
        for sp in objects(main["spaces"]) {
            let title = (sp["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Arc Space \(result.count + 1)"
            var emoji = String(title.prefix(1))
            if let icon = (sp["customInfo"] as? [String: Any])?["iconType"] as? [String: Any],
               let e = (icon["emoji_v2"] as? String) ?? (icon["emoji"] as? String) { emoji = e }
            // containerIDs: ["unpinned", id, "pinned", id]
            let ids = sp["containerIDs"] as? [Any] ?? []
            var pinnedID: String?
            for (i, v) in ids.enumerated() where (v as? String) == "pinned" && i + 1 < ids.count { pinnedID = ids[i + 1] as? String }
            let pinned = pinnedID.map { tabs(under: $0) } ?? []
            result.append(ImportedSpace(spec: SpaceSpec(name: title, colorHex: nil, emoji: emoji), pinned: pinned))
        }
        if result.isEmpty { throw Failure("no Spaces found") }
        return result
    }
}
