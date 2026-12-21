enum CommandBarOrdering {
    static func rows<Row>(for query: String, navigation: Row, smart: [Row]) -> [Row] {
        // Dates, phone numbers and fractions can all parse as arithmetic.
        if query.hasPrefix("=") || query.contains(where: { "*xX×+^()%".contains($0) }) {
            return smart + [navigation]
        }
        return [navigation] + smart
    }
}
