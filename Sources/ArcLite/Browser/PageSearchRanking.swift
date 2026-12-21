import Foundation

/// Pure merge/rank logic for on-device page-index matches shown in Cmd-K, kept separate from
/// CommandBar so it is unit-testable without AppKit.
enum PageSearchRanking {
    struct Row: Equatable {
        let url: String
        let title: String
        let snippet: String
    }

    /// `matches` arrive already ranked (PageIndex.search orders by bm25); this keeps that order,
    /// drops anything whose URL is already shown elsewhere in the command bar (an open tab, a
    /// history or archive row), and caps the result at `limit`.
    static func merge(matches: [(url: String, title: String, snippet: String)],
                       excluding existingURLs: Set<String>,
                       limit: Int) -> [Row] {
        guard limit > 0 else { return [] }
        var seen = Set<String>()
        var out: [Row] = []
        for m in matches {
            guard !existingURLs.contains(m.url), seen.insert(m.url).inserted else { continue }
            let snippet = m.snippet.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            out.append(Row(url: m.url, title: m.title.isEmpty ? m.url : m.title, snippet: snippet))
            if out.count >= limit { break }
        }
        return out
    }
}
