import Foundation

/// A pinned folder. Folders nest; each Space's pinned section is a root folder with no name.
final class Folder {
    let id: UUID
    var name: String
    var items: [PinnedItem] = []
    var collapsed = false
    /// The Arc folder this was imported from, so a later import recognizes it (see ArcImport.merge).
    var arcID: String?

    init(name: String, id: UUID = UUID()) {
        self.id = id
        self.name = name
    }

    /// Every tab inside, in sidebar order.
    var tabs: [Tab] {
        items.flatMap { item -> [Tab] in
            switch item {
            case .tab(let t): return [t]
            case .folder(let f): return f.tabs
            }
        }
    }

    /// Every folder inside (not this one), in sidebar order.
    var folders: [Folder] {
        items.flatMap { item -> [Folder] in
            if case .folder(let f) = item { return [f] + f.folders }
            return []
        }
    }

    /// The folder holding `id` (a tab or folder) and its index there, searching the whole tree.
    func parent(of id: UUID) -> (folder: Folder, index: Int)? {
        for (i, item) in items.enumerated() {
            if item.id == id { return (self, i) }
            if case .folder(let f) = item, let hit = f.parent(of: id) { return hit }
        }
        return nil
    }

    /// This folder or one inside it with that id.
    func folder(_ id: UUID) -> Folder? {
        if self.id == id { return self }
        return folders.first { $0.id == id }
    }

    /// The first folder at this level with that name.
    func child(named name: String) -> Folder? {
        for case .folder(let f) in items where f.name == name { return f }
        return nil
    }
}

/// One entry in a pinned folder.
enum PinnedItem {
    case tab(Tab)
    case folder(Folder)

    var id: UUID {
        switch self {
        case .tab(let t): return t.id
        case .folder(let f): return f.id
        }
    }
}

/// Where a dragged tab or folder lands in a Space's sidebar.
enum DropPlace: Equatable {
    /// In a pinned folder (nil = the pinned root) at an index of its items.
    case pinned(folder: UUID?, index: Int)
    /// In the Today list, at a row index as the sidebar shows it (newest first).
    case today(index: Int)
}

extension Space {
    /// How many folders hold `id` (0 = in the pinned root, or not pinned).
    func depth(of id: UUID) -> Int {
        var d = 0
        var cur = id
        while let (f, _) = root.parent(of: cur), f !== root { d += 1; cur = f.id }
        return d
    }

    /// Removes a tab or folder from the pinned tree or the Today list, and returns it.
    @discardableResult
    func detach(_ id: UUID) -> PinnedItem? {
        if let (f, i) = root.parent(of: id) { return f.items.remove(at: i) }
        if let i = today.firstIndex(where: { $0.id == id }) { return .tab(today.remove(at: i)) }
        return nil
    }

    /// Adds a tab that is in no Space yet (a moved or new tab) at a drop place.
    func insert(_ tab: Tab, at place: DropPlace) {
        switch place {
        case .pinned(let fid, let index):
            let f = fid.flatMap(root.folder) ?? root
            tab.pinned = true
            if tab.pinnedURL == nil { tab.pinnedURL = tab.url }
            f.items.insert(.tab(tab), at: min(max(0, index), f.items.count))
        case .today(let row):
            tab.pinned = false
            tab.pinnedURL = nil
            today.insert(tab, at: today.count - min(max(0, row), today.count))
        }
    }

    /// Moves a tab or folder of this Space. Dropping a tab on the pinned section pins it; on Today unpins it.
    /// Returns false when the move is not allowed (a folder into Today or into itself, an unknown id).
    @discardableResult
    func move(_ id: UUID, to place: DropPlace) -> Bool {
        let item: PinnedItem
        if let (f, i) = root.parent(of: id) { item = f.items[i] }
        else if let t = today.first(where: { $0.id == id }) { item = .tab(t) }
        else { return false }

        switch place {
        case .today(var row):
            guard case .tab(let t) = item else { return false }
            // The row index counts the moved tab if it is in Today already; drop it from the count.
            if let s = Array(today.reversed()).firstIndex(where: { $0 === t }), s < row { row -= 1 }
            detach(id)
            insert(t, at: .today(index: row))
        case .pinned(let fid, var index):
            guard let target = fid.map({ root.folder($0) }) ?? root else { return false }
            if case .folder(let f) = item, f.folder(target.id) != nil { return false }
            if let (from, i) = root.parent(of: id), from === target, i < index { index -= 1 }
            detach(id)
            switch item {
            case .tab(let t): insert(t, at: .pinned(folder: target.id, index: index))
            case .folder: target.items.insert(item, at: min(max(0, index), target.items.count))
            }
        }
        return true
    }

    /// Makes an empty folder. With `holding`, the folder takes that tab's place and the tab moves in.
    @discardableResult
    func newFolder(named name: String, in parent: UUID? = nil, at index: Int? = nil, holding tabID: UUID? = nil) -> Folder {
        let folder = Folder(name: name)
        if let tabID, let (f, i) = root.parent(of: tabID) {
            f.items.insert(.folder(folder), at: i)
            move(tabID, to: .pinned(folder: folder.id, index: 0))
            return folder
        }
        let p = parent.flatMap(root.folder) ?? root
        p.items.insert(.folder(folder), at: min(index ?? p.items.count, p.items.count))
        if let tabID { move(tabID, to: .pinned(folder: folder.id, index: 0)) }
        return folder
    }

    /// Deletes a folder but keeps what it holds: its items take its place in the parent.
    func removeFolderKeepingItems(_ id: UUID) {
        guard let (p, i) = root.parent(of: id), case .folder(let f) = p.items[i] else { return }
        p.items.replaceSubrange(i...i, with: f.items)
    }

    /// "Outer › Inner" for menus.
    func path(of folder: Folder) -> String {
        var names = [folder.name]
        var cur = folder.id
        while let (p, _) = root.parent(of: cur), p !== root { names.insert(p.name, at: 0); cur = p.id }
        return names.joined(separator: " › ")
    }

    /// A folder name not used at that level yet: "New Folder", "New Folder 2"...
    func unusedFolderName(in parent: UUID? = nil, base: String = "New Folder") -> String {
        let p = parent.flatMap(root.folder) ?? root
        var name = base, n = 2
        while p.child(named: name) != nil { name = "\(base) \(n)"; n += 1 }
        return name
    }
}

// MARK: - Saving

extension SavedState {
    /// A pinned tab or folder in state.json.
    struct SavedNode: Codable, Equatable {
        var tab: SavedTab?
        var folder: String?
        var collapsed: Bool?
        var children: [SavedNode]?
        var arcID: String? = nil
    }

    static func savedTree(_ folder: Folder, saveTab: (Tab) -> SavedTab) -> [SavedNode] {
        folder.items.map { item in
            switch item {
            case .tab(let t): return SavedNode(tab: saveTab(t))
            case .folder(let f): return SavedNode(folder: f.name, collapsed: f.collapsed ? true : nil,
                                                   children: savedTree(f, saveTab: saveTab), arcID: f.arcID)
            }
        }
    }

    /// Fills `root` from a saved tree. Nodes whose tab cannot be made (a bad URL) are skipped.
    static func restoreTree(_ nodes: [SavedNode], into root: Folder, makeTab: (SavedTab) -> Tab?) {
        for n in nodes {
            if let st = n.tab {
                if let t = makeTab(st) { root.items.append(.tab(t)) }
            } else if let name = n.folder {
                let f = Folder(name: name)
                f.collapsed = n.collapsed ?? false
                f.arcID = n.arcID
                restoreTree(n.children ?? [], into: f, makeTab: makeTab)
                root.items.append(.folder(f))
            }
        }
    }

    /// Older state.json files kept a flat list with folder names like "Outer / Inner".
    static func restoreFlat(_ tabs: [SavedTab], into root: Folder, makeTab: (SavedTab) -> Tab?) {
        for st in tabs {
            guard let t = makeTab(st) else { continue }
            var f = root
            for name in (st.folder ?? "").components(separatedBy: " / ") where !name.isEmpty {
                if let c = f.child(named: name) { f = c } else {
                    let c = Folder(name: name)
                    f.items.append(.folder(c))
                    f = c
                }
            }
            f.items.append(.tab(t))
        }
    }
}
