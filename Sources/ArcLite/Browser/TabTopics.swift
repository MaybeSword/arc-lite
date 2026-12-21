import Foundation

enum TabTopics {
    // Greedy complete linkage in sidebar order. Every pair must meet the
    // cosine cutoff so a single ambiguous title can't bridge unrelated topics.
    static func groups(_ vectors: [[Double]?], cutoff: Double = 0.72) -> [[Int]] {
        let units = vectors.map { vector -> [Double]? in
            guard let vector else { return nil }
            let length = sqrt(vector.reduce(0) { $0 + $1 * $1 })
            guard length.isFinite, length > 0 else { return nil }
            return vector.map { $0 / length }
        }
        var clusters: [[Int]] = []
        for (i, unit) in units.enumerated() {
            guard let unit else { continue }
            var best: Int?
            var score = cutoff
            for j in clusters.indices {
                var minimum = 1.0
                for k in clusters[j] {
                    guard let other = units[k], other.count == unit.count else {
                        minimum = -.infinity
                        break
                    }
                    var dot = 0.0
                    for d in unit.indices { dot += unit[d] * other[d] }
                    minimum = min(minimum, dot)
                    if minimum < score { break }
                }
                if minimum >= score && (best == nil || minimum > score) {
                    best = j
                    score = minimum
                }
            }
            if let best { clusters[best].append(i) }
            else { clusters.append([i]) }
        }
        return clusters.filter { $0.count > 1 }
    }

    static func name(_ titles: [String], host: String) -> String {
        let ignored: Set<String> = ["the", "and", "for", "with", "from", "how", "this", "www", "com", "https", "new", "tab"]
        var counts: [String: Int] = [:]
        var order: [String] = []
        for title in titles {
            var seen = Set<String>()
            for word in title.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
                where word.count > 2 && !ignored.contains(word) && seen.insert(word).inserted {
                if counts[word] == nil { order.append(word) }
                counts[word, default: 0] += 1
            }
        }
        let top = order.sorted { counts[$0, default: 0] > counts[$1, default: 0] }.prefix(2)
        return top.isEmpty ? host : top.joined(separator: " ").capitalized
    }
}
