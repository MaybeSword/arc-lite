import Foundation

/// Reads Arc's `~/Library/Application Support/Arc/StorableSidebar.json` into an `ArcSidebar` tree.
///
/// Layout handled (format version 1, as of 2026):
///
///     { "version": 1,
///       "sidebar": { "containers": [ {"global": {}},
///                                    { "spaces": [id, {space}, ...],
///                                      "items": [id, {item}, ...],
///                                      "topAppsContainerIDs": [{profile}, id, ...] } ] } }
///
/// A space has `containerIDs: ["unpinned", id, "pinned", id]`. Every item has `id`, `title`,
/// `childrenIds` and `data`; `data.tab.savedURL` marks a tab, `data.list` marks a folder,
/// `data.itemContainer` marks a section root. Arc never stores cookies or passwords here.
///
/// The parser never traps: malformed input throws `ArcImportError` and smaller problems
/// (dangling ids, bad URLs, unknown item kinds, cycles) are skipped and listed in `warnings`.
public enum ArcImporter {
    /// Format versions this parser was written against. Others are parsed best-effort with a warning.
    public static let knownFormatVersions: Set<Int> = [1]
    /// Folder nesting deeper than this is cut off (guards against hostile input).
    public static let maxNesting = 64
    /// Most nodes one import visits. An item referenced from many parents is expanded each time, so a
    /// small file could otherwise expand into millions of nodes.
    public static let maxNodes = 200_000

    public static func read(contentsOf url: URL) throws -> ArcSidebar {
        let data: Data
        do { data = try Data(contentsOf: url) } catch {
            throw ArcImportError.unreadableFile(path: url.path, reason: error.localizedDescription)
        }
        return try parse(data: data)
    }

    public static func parse(data: Data) throws -> ArcSidebar {
        if data.isEmpty { throw ArcImportError.invalidJSON(reason: "the file is empty") }
        let any: Any
        do { any = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) } catch {
            throw ArcImportError.invalidJSON(reason: (error as NSError).localizedDescription)
        }
        guard let root = any as? [String: Any] else {
            throw ArcImportError.notAnArcSidebar(reason: "the top level is not a JSON object")
        }
        var parser = Parser()
        return try parser.run(root)
    }

    // MARK: -

    private struct Parser {
        var warnings: [String] = []
        var items: [String: [String: Any]] = [:]
        var visited = 0
        var budgetWarned = false

        mutating func run(_ root: [String: Any]) throws -> ArcSidebar {
            let version = (root["version"] as? NSNumber)?.intValue
            if let v = version, !knownFormatVersions.contains(v) {
                warnings.append("unknown Arc format version \(v); parsed best-effort")
            } else if version == nil {
                warnings.append("no format version in file; parsed best-effort")
            }
            guard let sidebar = root["sidebar"] as? [String: Any] else {
                throw ArcImportError.notAnArcSidebar(reason: "missing \"sidebar\" object")
            }
            guard let containers = sidebar["containers"] as? [Any] else {
                throw ArcImportError.notAnArcSidebar(reason: "missing \"sidebar.containers\" array")
            }
            guard let main = containers.lazy.compactMap({ $0 as? [String: Any] })
                .first(where: { $0["spaces"] is [Any] }) else {
                throw ArcImportError.notAnArcSidebar(reason: "no container with a \"spaces\" array")
            }

            for o in Self.objects(main["items"]) {
                guard let id = o["id"] as? String else { continue }
                if items[id] == nil { items[id] = o }
            }

            // Favourites: [profileKey, containerID, profileKey, containerID, ...]
            var topApps: [String: String] = [:]
            let tac = main["topAppsContainerIDs"] as? [Any] ?? []
            var i = 0
            while i + 1 < tac.count {
                if let key = Self.profileKey(tac[i]), let cid = tac[i + 1] as? String, topApps[key] == nil { topApps[key] = cid }
                i += 2
            }

            var spaces: [ArcSpace] = []
            for (n, sp) in Self.objects(main["spaces"]).enumerated() {
                let id = sp["id"] as? String ?? "space-\(n)"
                let rawTitle = (sp["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let title = rawTitle.isEmpty ? "Arc Space \(n + 1)" : rawTitle
                let info = sp["customInfo"] as? [String: Any] ?? [:]
                let profile = Self.profileKey(sp["profile"])

                var pinnedID: String?, unpinnedID: String?
                let cids = sp["containerIDs"] as? [Any] ?? []
                var j = 0
                while j + 1 < cids.count {
                    switch cids[j] as? String {
                    case "pinned": pinnedID = cids[j + 1] as? String
                    case "unpinned": unpinnedID = cids[j + 1] as? String
                    default: break
                    }
                    j += 2
                }
                if pinnedID == nil { warnings.append("space \(n + 1) has no pinned container") }

                var space = ArcSpace(id: id, title: title,
                                     emoji: Self.emoji(info["iconType"]),
                                     colorHex: Self.color(info["windowTheme"]),
                                     profile: profile)
                if let p = pinnedID { space.pinned = children(of: p) }
                if let u = unpinnedID {
                    let today = children(of: u).flatMap(\.flattenedTabs)
                    space.unpinnedTabCount = today.count
                    space.today = today
                }
                if let fid = topApps[profile ?? "default"] { space.favorites = children(of: fid) }
                spaces.append(space)
            }
            if spaces.isEmpty { throw ArcImportError.noSpaces }
            var favorites: [String: [ArcNode]] = [:]
            for (key, cid) in topApps.sorted(by: { $0.key < $1.key }) { favorites[key] = children(of: cid) }
            return ArcSidebar(formatVersion: version, spaces: spaces, warnings: warnings, favoritesByProfile: favorites)
        }

        /// The nodes under a container or folder item.
        mutating func children(of id: String) -> [ArcNode] {
            var path: Set<String> = [id]
            guard let item = items[id] else {
                warnings.append("container \(id) not found in items")
                return []
            }
            return childNodes(item, path: &path, depth: 0)
        }

        private mutating func childNodes(_ item: [String: Any], path: inout Set<String>, depth: Int) -> [ArcNode] {
            var out: [ArcNode] = []
            for case let cid as String in item["childrenIds"] as? [Any] ?? [] {
                if let n = node(cid, path: &path, depth: depth) { out.append(contentsOf: n) }
            }
            return out
        }

        /// Returns nil for skipped items. Unknown containers yield their children (spliced into the parent).
        private mutating func node(_ id: String, path: inout Set<String>, depth: Int) -> [ArcNode]? {
            guard let item = items[id] else { warnings.append("item \(id) not found"); return nil }
            guard !path.contains(id) else { warnings.append("cycle at item \(id)"); return nil }
            visited += 1
            if visited > ArcImporter.maxNodes {
                if !budgetWarned { budgetWarned = true; warnings.append("more than \(ArcImporter.maxNodes) items; the rest skipped") }
                return nil
            }
            let data = item["data"] as? [String: Any] ?? [:]
            let title = (item["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }

            if let tab = data["tab"] as? [String: Any] {
                guard let s = tab["savedURL"] as? String, !s.isEmpty, let url = URL(string: s),
                      ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil,
                      url.user == nil, url.password == nil else {
                    warnings.append("tab \(id) has no usable URL")
                    return nil
                }
                let t = title ?? (tab["savedTitle"] as? String) ?? ""
                return [.tab(ArcTab(title: t, url: url, id: id))]
            }

            let kids = item["childrenIds"] as? [Any] ?? []
            let isFolder = data["list"] != nil || (data["itemContainer"] == nil && !kids.isEmpty)
            if depth >= maxNesting { warnings.append("nesting deeper than \(maxNesting) at \(id)"); return nil }
            path.insert(id); defer { path.remove(id) }
            if isFolder {
                let children = childNodes(item, path: &path, depth: depth + 1)
                return [.folder(ArcFolder(title: title ?? "Folder", children: children, id: id))]
            }
            // Containers don't add a folder level, but they are still recursion: count them, or a chain of
            // nested containers would get past the depth limit and exhaust the stack.
            if data["itemContainer"] != nil { return childNodes(item, path: &path, depth: depth + 1) }
            warnings.append("item \(id) has an unknown kind (\(data.keys.sorted().joined(separator: ",")))")
            return nil
        }

        // MARK: helpers

        /// Arc lists alternate [id, object, id, object]; keep the objects.
        static func objects(_ any: Any?) -> [[String: Any]] {
            (any as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        }

        /// {"default": true} -> "default"; {"custom": {"_0": {"directoryBasename": "X"}}} -> "custom:X".
        static func profileKey(_ any: Any?) -> String? {
            guard let d = any as? [String: Any] else { return nil }
            if d["default"] != nil { return "default" }
            if let c = d["custom"] as? [String: Any] {
                let inner = c["_0"] as? [String: Any] ?? c
                if let dir = inner["directoryBasename"] as? String { return "custom:\(dir)" }
                return "custom"
            }
            return nil
        }

        static func emoji(_ any: Any?) -> String? {
            guard let icon = any as? [String: Any] else { return nil }
            if let s = icon["emoji_v2"] as? String, !s.isEmpty { return s }
            if let s = icon["emoji"] as? String, !s.isEmpty { return s }
            if let n = (icon["emoji"] as? NSNumber)?.uint32Value, let u = Unicode.Scalar(n) { return String(Character(u)) }
            return nil
        }

        static func color(_ any: Any?) -> String? {
            guard let theme = any as? [String: Any] else { return nil }
            func dig(_ v: Any?, _ keys: [String]) -> Any? {
                var cur = v
                for k in keys { cur = (cur as? [String: Any])?[k] }
                return cur
            }
            let candidates = [
                dig(theme, ["primaryColorPalette", "midTone"]),
                dig(theme, ["background", "single", "_0", "style", "color", "_0", "blendedSingleColor", "_0", "color"]),
            ]
            for c in candidates { if let hex = hexColor(c) { return hex } }
            return nil
        }

        static func hexColor(_ any: Any?) -> String? {
            guard let d = any as? [String: Any],
                  let r = (d["red"] as? NSNumber)?.doubleValue,
                  let g = (d["green"] as? NSNumber)?.doubleValue,
                  let b = (d["blue"] as? NSNumber)?.doubleValue,
                  r.isFinite, g.isFinite, b.isFinite else { return nil }
            func byte(_ x: Double) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
            return String(format: "#%02X%02X%02X", byte(r), byte(g), byte(b))
        }
    }
}
