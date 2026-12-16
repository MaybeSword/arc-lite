import Foundation

/// Reopen Closed Tab and Reopen Closed Window, kept across relaunch in closed.json next to
/// state.json. Bounded: at most `closed-tab-history` tabs and `maxWindows` windows.
struct ClosedStacks: Codable, Equatable {
    struct ClosedTab: Codable, Equatable {
        var url: String
        var space: String
        var title: String
        /// WKWebView.interactionState (back/forward list), when WebKit gave it as Data.
        var interaction: Data?
    }

    static let maxWindows = 10
    /// interactionState can grow with a long history; bigger ones are kept as the URL only.
    static let maxInteractionBytes = 512 * 1024

    var tabs: [ClosedTab] = []
    var windows: [SavedState.SavedWindow] = []

    private enum CodingKeys: String, CodingKey { case tabs, windows }

    init(tabs: [ClosedTab] = [], windows: [SavedState.SavedWindow] = []) { self.tabs = tabs; self.windows = windows }

    /// A missing key or one damaged entry drops only that part.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tabs = (try? c.decodeIfPresent([ClosedTab].self, forKey: .tabs)) ?? []
        windows = (try? c.decodeIfPresent([SavedState.SavedWindow].self, forKey: .windows)) ?? []
    }

    /// The newest `maxTabs` tabs and `maxWindows` windows.
    func bounded(maxTabs: Int) -> ClosedStacks {
        ClosedStacks(tabs: Array(tabs.suffix(max(0, maxTabs))), windows: Array(windows.suffix(Self.maxWindows)))
    }

    /// interactionState as stored: Data if WebKit returned Data (it does on macOS 14 to 26) and it is
    /// not too large; otherwise nil, and the tab comes back with its URL only.
    static func storable(_ interaction: Any?) -> Data? {
        guard let d = interaction as? Data, d.count <= maxInteractionBytes else { return nil }
        return d
    }

    static var url: URL { SavedState.directory.appendingPathComponent("closed.json") }

    static func load(from file: URL = url) -> ClosedStacks {
        SafeFile.loadJSON(ClosedStacks.self, from: file, what: "closed").value ?? ClosedStacks()
    }

    @discardableResult
    func save(to file: URL = url, now: Date = Date()) -> Bool {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        do {
            let data = try enc.encode(self)
            SafeFile.rotateBackup(file, now: now, every: 600) { u in
                (try? JSONDecoder().decode(ClosedStacks.self, from: Data(contentsOf: u))) != nil
            }
            try data.write(to: file, options: .atomic)
            return true
        } catch {
            Log.write("closed: cannot save \(file.path): \(error)")
            return false
        }
    }
}
