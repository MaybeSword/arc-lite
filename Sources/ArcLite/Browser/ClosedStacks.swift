import Foundation

/// Reopen Closed Tab and Reopen Closed Window, kept across relaunch in state.json. Bounded: at most `closed-tab-history` tabs and `maxWindows` windows.
struct ClosedStacks: Codable, Equatable {
    struct ClosedTab: Codable, Equatable {
        var url: String
        var space: String
        var title: String
    }

    static let maxWindows = 10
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
}
