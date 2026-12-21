enum CommandBarOrdering {
    static func rows<Row>(for query: String, navigation: Row, smart: [Row]) -> [Row] {
        // Dates, phone numbers and fractions can all parse as arithmetic.
        if query.hasPrefix("=") || hasExplicitOperator(query) {
            return smart + [navigation]
        }
        return [navigation] + smart
    }

    private static func hasExplicitOperator(_ query: String) -> Bool {
        let chars = Array(query)
        for (i, c) in chars.enumerated() {
            if "*×+^()%".contains(c) { return true }
            if c == "x" || c == "X" {
                let prevIsLetter = i > 0 && chars[i - 1].isLetter
                let nextIsLetter = i + 1 < chars.count && chars[i + 1].isLetter
                if !prevIsLetter && !nextIsLetter { return true }
            }
        }
        return false
    }
}
