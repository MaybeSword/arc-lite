import Foundation

/// Pure unit converter for the command bar: "10 km to mi", "100 F to C", "1 GB to MB".
/// Understands length, mass, volume, time, speed, data, area and temperature.
enum UnitConverter {
    struct Conversion: Equatable {
        let value: Double
        let symbol: String
        let input: Double
        let fromSymbol: String

        var formatted: String { "\(Calculator.format(value)) \(symbol)" }
        var summary: String { "\(Calculator.format(input)) \(fromSymbol) → \(symbol)" }
    }

    private struct Def {
        let dimension: String
        let symbol: String
        let factor: Double
        let offset: Double
    }

    private static let table: (aliases: [String: String], defs: [String: Def]) = {
        var aliases: [String: String] = [:]
        var defs: [String: Def] = [:]

        func add(_ id: String, symbol: String, dimension: String, factor: Double, offset: Double = 0, names: [String]) {
            defs[id] = Def(dimension: dimension, symbol: symbol, factor: factor, offset: offset)
            for name in names { aliases[UnitConverter.normalizeUnit(name)] = id }
        }

        // Length (base meter)
        add("mm", symbol: "mm", dimension: "length", factor: 0.001, names: ["mm", "millimeter", "millimeters", "millimetre", "millimetres"])
        add("cm", symbol: "cm", dimension: "length", factor: 0.01, names: ["cm", "centimeter", "centimeters", "centimetre", "centimetres"])
        add("m", symbol: "m", dimension: "length", factor: 1, names: ["m", "meter", "meters", "metre", "metres"])
        add("km", symbol: "km", dimension: "length", factor: 1000, names: ["km", "kilometer", "kilometers", "kilometre", "kilometres"])
        add("in", symbol: "in", dimension: "length", factor: 0.0254, names: ["in", "inch", "inches"])
        add("ft", symbol: "ft", dimension: "length", factor: 0.3048, names: ["ft", "foot", "feet"])
        add("yd", symbol: "yd", dimension: "length", factor: 0.9144, names: ["yd", "yard", "yards"])
        add("mi", symbol: "mi", dimension: "length", factor: 1609.344, names: ["mi", "mile", "miles"])
        add("nmi", symbol: "nmi", dimension: "length", factor: 1852, names: ["nmi", "nautical mile", "nautical miles"])
        add("um", symbol: "µm", dimension: "length", factor: 0.000001, names: ["um", "µm", "micrometer", "micrometers", "micron", "microns"])
        add("nm", symbol: "nm", dimension: "length", factor: 0.000000001, names: ["nm", "nanometer", "nanometers"])

        // Mass (base kilogram)
        add("mg", symbol: "mg", dimension: "mass", factor: 0.000001, names: ["mg", "milligram", "milligrams"])
        add("g", symbol: "g", dimension: "mass", factor: 0.001, names: ["g", "gram", "grams"])
        add("kg", symbol: "kg", dimension: "mass", factor: 1, names: ["kg", "kilogram", "kilograms", "kilo", "kilos"])
        add("t", symbol: "t", dimension: "mass", factor: 1000, names: ["t", "tonne", "tonnes", "metric ton", "metric tons"])
        add("oz", symbol: "oz", dimension: "mass", factor: 0.028349523125, names: ["oz", "ounce", "ounces"])
        add("lb", symbol: "lb", dimension: "mass", factor: 0.45359237, names: ["lb", "lbs", "pound", "pounds"])
        add("st", symbol: "st", dimension: "mass", factor: 6.35029318, names: ["st", "stone", "stones"])
        add("ton", symbol: "ton", dimension: "mass", factor: 907.18474, names: ["ton", "tons"])

        // Volume (base liter)
        add("ml", symbol: "mL", dimension: "volume", factor: 0.001, names: ["ml", "milliliter", "milliliters", "millilitre", "millilitres"])
        add("l", symbol: "L", dimension: "volume", factor: 1, names: ["l", "liter", "liters", "litre", "litres"])
        add("tsp", symbol: "tsp", dimension: "volume", factor: 0.00492892159375, names: ["tsp", "teaspoon", "teaspoons"])
        add("tbsp", symbol: "tbsp", dimension: "volume", factor: 0.01478676478125, names: ["tbsp", "tablespoon", "tablespoons"])
        add("floz", symbol: "fl oz", dimension: "volume", factor: 0.0295735295625, names: ["fl oz", "floz", "fluid ounce", "fluid ounces"])
        add("cup", symbol: "cups", dimension: "volume", factor: 0.2365882365, names: ["cup", "cups"])
        add("pt", symbol: "pt", dimension: "volume", factor: 0.473176473, names: ["pt", "pint", "pints"])
        add("qt", symbol: "qt", dimension: "volume", factor: 0.946352946, names: ["qt", "quart", "quarts"])
        add("gal", symbol: "gal", dimension: "volume", factor: 3.785411784, names: ["gal", "gallon", "gallons"])
        add("m3", symbol: "m³", dimension: "volume", factor: 1000, names: ["m3", "cubic meter", "cubic meters"])

        // Time (base second)
        add("ms", symbol: "ms", dimension: "time", factor: 0.001, names: ["ms", "millisecond", "milliseconds"])
        add("s", symbol: "s", dimension: "time", factor: 1, names: ["s", "sec", "secs", "second", "seconds"])
        add("min", symbol: "min", dimension: "time", factor: 60, names: ["min", "mins", "minute", "minutes"])
        add("h", symbol: "h", dimension: "time", factor: 3600, names: ["h", "hr", "hrs", "hour", "hours"])
        add("day", symbol: "days", dimension: "time", factor: 86400, names: ["day", "days"])
        add("week", symbol: "weeks", dimension: "time", factor: 604800, names: ["week", "weeks"])
        add("month", symbol: "months", dimension: "time", factor: 2629746, names: ["month", "months"])
        add("year", symbol: "years", dimension: "time", factor: 31556952, names: ["year", "years"])

        // Speed (base meter/second)
        add("mps", symbol: "m/s", dimension: "speed", factor: 1, names: ["m/s", "mps", "meter per second", "meters per second"])
        add("kph", symbol: "km/h", dimension: "speed", factor: 1.0 / 3.6, names: ["km/h", "kph", "kmh", "kilometer per hour", "kilometers per hour"])
        add("mph", symbol: "mph", dimension: "speed", factor: 0.44704, names: ["mph", "miles per hour"])
        add("knot", symbol: "kn", dimension: "speed", factor: 1852.0 / 3600.0, names: ["kn", "kt", "knot", "knots"])
        add("fps", symbol: "ft/s", dimension: "speed", factor: 0.3048, names: ["ft/s", "fps", "feet per second"])

        // Data (base byte; SI decimal and IEC binary)
        add("bit", symbol: "bit", dimension: "data", factor: 0.125, names: ["bit", "bits"])
        add("byte", symbol: "B", dimension: "data", factor: 1, names: ["b", "byte", "bytes"])
        add("kbit", symbol: "kbit", dimension: "data", factor: 125, names: ["kbit", "kbits", "kilobit", "kilobits"])
        add("mbit", symbol: "Mbit", dimension: "data", factor: 125000, names: ["mbit", "mbits", "megabit", "megabits"])
        add("gbit", symbol: "Gbit", dimension: "data", factor: 125000000, names: ["gbit", "gbits", "gigabit", "gigabits"])
        add("kb", symbol: "KB", dimension: "data", factor: 1000, names: ["kb", "kilobyte", "kilobytes"])
        add("mb", symbol: "MB", dimension: "data", factor: 1000000, names: ["mb", "megabyte", "megabytes"])
        add("gb", symbol: "GB", dimension: "data", factor: 1000000000, names: ["gb", "gigabyte", "gigabytes"])
        add("tb", symbol: "TB", dimension: "data", factor: 1000000000000, names: ["tb", "terabyte", "terabytes"])
        add("pb", symbol: "PB", dimension: "data", factor: 1000000000000000, names: ["pb", "petabyte", "petabytes"])
        add("kib", symbol: "KiB", dimension: "data", factor: 1024, names: ["kib", "kibibyte", "kibibytes"])
        add("mib", symbol: "MiB", dimension: "data", factor: 1048576, names: ["mib", "mebibyte", "mebibytes"])
        add("gib", symbol: "GiB", dimension: "data", factor: 1073741824, names: ["gib", "gibibyte", "gibibytes"])
        add("tib", symbol: "TiB", dimension: "data", factor: 1099511627776, names: ["tib", "tebibyte", "tebibytes"])
        add("pib", symbol: "PiB", dimension: "data", factor: 1125899906842624, names: ["pib", "pebibyte", "pebibytes"])

        // Area (base square meter)
        add("m2", symbol: "m²", dimension: "area", factor: 1, names: ["m2", "m^2", "m²", "sqm", "square meter", "square meters", "square metre", "square metres"])
        add("km2", symbol: "km²", dimension: "area", factor: 1000000, names: ["km2", "km^2", "km²", "sqkm", "square kilometer", "square kilometers"])
        add("cm2", symbol: "cm²", dimension: "area", factor: 0.0001, names: ["cm2", "cm^2", "cm²"])
        add("ft2", symbol: "ft²", dimension: "area", factor: 0.09290304, names: ["ft2", "ft^2", "ft²", "sqft", "square foot", "square feet"])
        add("mi2", symbol: "mi²", dimension: "area", factor: 2589988.110336, names: ["mi2", "mi^2", "mi²", "sqmi", "square mile", "square miles"])
        add("acre", symbol: "acres", dimension: "area", factor: 4046.8564224, names: ["acre", "acres"])
        add("ha", symbol: "ha", dimension: "area", factor: 10000, names: ["ha", "hectare", "hectares"])

        // Temperature (base kelvin): base = (value + offset) * factor
        add("c", symbol: "°C", dimension: "temperature", factor: 1, offset: 273.15, names: ["c", "°c", "celsius", "centigrade"])
        add("f", symbol: "°F", dimension: "temperature", factor: 5.0 / 9.0, offset: 459.67, names: ["f", "°f", "fahrenheit"])
        add("k", symbol: "K", dimension: "temperature", factor: 1, offset: 0, names: ["k", "kelvin"])

        return (aliases, defs)
    }()

    static func convert(_ input: String) -> Conversion? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "–", with: "-")
        if text.lowercased().hasPrefix("convert ") { text = String(text.dropFirst("convert ".count)) }
        guard let (left, right) = split(text) else { return nil }
        guard let amount = parseAmount(left) else { return nil }
        let fromKey = normalizeUnit(amount.unit)
        let toKey = normalizeUnit(right)
        guard let fromID = table.aliases[fromKey], let toID = table.aliases[toKey],
              let from = table.defs[fromID], let to = table.defs[toID],
              from.dimension == to.dimension else { return nil }
        let base = (amount.value + from.offset) * from.factor
        let value = base / to.factor - to.offset
        guard value.isFinite else { return nil }
        return Conversion(value: value, symbol: to.symbol, input: amount.value, fromSymbol: from.symbol)
    }

    private static func split(_ text: String) -> (String, String)? {
        var best: Range<String.Index>?
        for sep in [" to ", " in ", "->", "→"] {
            if let r = text.range(of: sep, options: [.caseInsensitive, .backwards]),
               best == nil || r.lowerBound > best!.lowerBound {
                best = r
            }
        }
        guard let r = best else { return nil }
        let left = String(text[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
        let right = String(text[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        guard !left.isEmpty, !right.isEmpty else { return nil }
        return (left, right)
    }

    private static func parseAmount(_ text: String) -> (value: Double, unit: String)? {
        let chars = Array(text.trimmingCharacters(in: .whitespaces))
        guard !chars.isEmpty else { return nil }
        var i = 0
        if i < chars.count, chars[i] == "+" || chars[i] == "-" { i += 1 }
        let digitsStart = i
        var digits = 0
        while i < chars.count, chars[i].isNumber { i += 1; digits += 1 }
        if i < chars.count, chars[i] == "." {
            i += 1
            while i < chars.count, chars[i].isNumber { i += 1; digits += 1 }
        }
        guard i > digitsStart, digits > 0, let value = Double(String(chars[..<i])) else { return nil }
        while i < chars.count, chars[i].isWhitespace { i += 1 }
        guard i < chars.count else { return nil }
        let unit = String(chars[i...]).trimmingCharacters(in: .whitespaces)
        guard !unit.isEmpty else { return nil }
        return (value, unit)
    }

    private static func normalizeUnit(_ raw: String) -> String {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        t = t.replacingOccurrences(of: "°", with: "")
        t = t.replacingOccurrences(of: "º", with: "")
        t = t.replacingOccurrences(of: "µ", with: "u")
        t = t.replacingOccurrences(of: "μ", with: "u")
        t = t.replacingOccurrences(of: "²", with: "2")
        t = t.replacingOccurrences(of: "³", with: "3")
        return t.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }
}
