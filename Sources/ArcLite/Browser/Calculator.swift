import Foundation

/// Pure calculator behind the command bar: parses and evaluates arithmetic expressions.
/// Supports + - * / ^, postfix % (percent), `mod`, parentheses, implicit multiplication
/// (`2(3+4)`, `2pi`), constants (pi, e, tau) and common functions (sqrt, sin, log, ...).
enum Calculator {
    static func evaluate(_ expression: String) -> Double? {
        var parser = Parser(normalize(expression))
        guard let value = parser.parseExpression(), parser.isAtEnd, value.isFinite else { return nil }
        return value
    }

    static func result(for expression: String) -> String? {
        evaluate(expression).map(format)
    }

    /// True for bare numeric literals ("42", "3.14", "-5") with no operation, constant, percent,
    /// or parentheses, so the command bar searches for them instead of copying them.
    static func isPlainNumber(_ s: String) -> Bool {
        let t = normalize(s).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        var chars = Array(t)
        if chars[0] == "+" || chars[0] == "-" { chars.removeFirst() }
        var digits = 0
        var dots = 0
        for c in chars {
            if c.isASCII && c.isNumber { digits += 1 }
            else if c == "." {
                dots += 1
                if dots > 1 { return false }
            } else {
                return false
            }
        }
        return digits > 0
    }

    /// A compact decimal without trailing zeros; scientific notation for very large or tiny values.
    static func format(_ value: Double) -> String {
        guard value.isFinite else { return "" }
        if value == 0 { return "0" }
        let locale = Locale(identifier: "en_US_POSIX")
        let magnitude = abs(value)
        if magnitude >= 1e15 || magnitude < 1e-9 {
            return String(format: "%.10g", locale: locale, value)
        }
        var s = String(format: "%.10f", locale: locale, value)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s == "-0" ? "0" : s
    }

    private static func normalize(_ s: String) -> String {
        s.replacingOccurrences(of: "×", with: "*")
            .replacingOccurrences(of: "÷", with: "/")
            .replacingOccurrences(of: "−", with: "-")
            .replacingOccurrences(of: "–", with: "-")
            .replacingOccurrences(of: "**", with: "^")
    }

    private struct Parser {
        let chars: [Character]
        var i = 0

        init(_ s: String) { chars = Array(s) }

        var isAtEnd: Bool {
            var j = i
            while j < chars.count, chars[j].isWhitespace { j += 1 }
            return j >= chars.count
        }

        mutating func skipSpaces() {
            while i < chars.count, chars[i].isWhitespace { i += 1 }
        }

        mutating func match(_ c: Character) -> Bool {
            skipSpaces()
            guard i < chars.count, chars[i] == c else { return false }
            i += 1
            return true
        }

        func peek() -> Character? {
            var j = i
            while j < chars.count, chars[j].isWhitespace { j += 1 }
            return j < chars.count ? chars[j] : nil
        }

        mutating func matchWord(_ word: String) -> Bool {
            skipSpaces()
            let w = Array(word.lowercased())
            guard i + w.count <= chars.count else { return false }
            for k in 0..<w.count where String(chars[i + k]).lowercased() != String(w[k]) { return false }
            let end = i + w.count
            if end < chars.count, chars[end].isLetter || chars[end].isNumber { return false }
            i = end
            return true
        }

        mutating func matchMultiplyX() -> Bool {
            skipSpaces()
            guard i < chars.count, chars[i] == "x" || chars[i] == "X" else { return false }
            // Don't treat a hex prefix like "0x10" as "0 * 10".
            if i > 0, chars[i - 1] == "0", i == 1 || (!chars[i - 2].isNumber && chars[i - 2] != ".") {
                return false
            }
            i += 1
            return true
        }

        mutating func parseExpression() -> Double? {
            guard var v = parseTerm() else { return nil }
            while true {
                skipSpaces()
                if match("+") {
                    guard let r = parseTerm() else { return nil }
                    v += r
                } else if match("-") {
                    guard let r = parseTerm() else { return nil }
                    v -= r
                } else {
                    return v
                }
            }
        }

        mutating func parseTerm() -> Double? {
            guard var v = parseUnary() else { return nil }
            while true {
                skipSpaces()
                if match("*") || matchMultiplyX() {
                    guard let r = parseUnary() else { return nil }
                    v *= r
                } else if match("/") {
                    guard let r = parseUnary(), r != 0 else { return nil }
                    v /= r
                } else if matchWord("mod") {
                    guard let r = parseUnary(), r != 0 else { return nil }
                    v = v.truncatingRemainder(dividingBy: r)
                } else if let c = peek(), c == "(" || c.isLetter || c == "π" {
                    // Implicit multiplication: 2(3+4), 2pi, 2 sqrt(9).
                    guard let r = parsePower() else { return nil }
                    v *= r
                } else {
                    return v
                }
            }
        }

        mutating func parseUnary() -> Double? {
            skipSpaces()
            if match("+") { return parseUnary() }
            if match("-") { return parseUnary().map { -$0 } }
            return parsePower()
        }

        mutating func parsePower() -> Double? {
            guard let base = parsePostfix() else { return nil }
            skipSpaces()
            if match("^") {
                guard let exp = parseUnary() else { return nil }
                return pow(base, exp)
            }
            return base
        }

        mutating func parsePostfix() -> Double? {
            guard var v = parsePrimary() else { return nil }
            while match("%") { v /= 100 }
            return v
        }

        mutating func parsePrimary() -> Double? {
            skipSpaces()
            guard i < chars.count else { return nil }
            let c = chars[i]
            if c == "(" {
                i += 1
                guard let v = parseExpression(), match(")") else { return nil }
                return v
            }
            if c.isNumber || c == "." { return parseNumber() }
            if c.isLetter || c == "π" { return parseIdentifier() }
            return nil
        }

        mutating func parseNumber() -> Double? {
            let start = i
            var digits = 0
            while i < chars.count, chars[i].isNumber { i += 1; digits += 1 }
            if i < chars.count, chars[i] == "." {
                i += 1
                while i < chars.count, chars[i].isNumber { i += 1; digits += 1 }
            }
            guard digits > 0 else { return nil }
            // Scientific notation only when digits follow, so "2e" stays 2 * e.
            if i < chars.count, chars[i] == "e" || chars[i] == "E" {
                var j = i + 1
                if j < chars.count, chars[j] == "+" || chars[j] == "-" { j += 1 }
                let expStart = j
                while j < chars.count, chars[j].isNumber { j += 1 }
                if j > expStart { i = j }
            }
            return Double(String(chars[start..<i]))
        }

        mutating func parseIdentifier() -> Double? {
            let start = i
            while i < chars.count, chars[i].isLetter || chars[i].isNumber || chars[i] == "π" { i += 1 }
            let name = String(chars[start..<i]).lowercased()
            if name == "pi" || name == "π" { return Double.pi }
            if name == "e" { return exp(1.0) }
            if name == "tau" { return 2 * Double.pi }
            guard match("(") else { return nil }
            guard let arg = parseExpression(), match(")") else { return nil }
            return apply(name, arg)
        }

        func apply(_ name: String, _ x: Double) -> Double? {
            switch name {
            case "sqrt": return sqrt(x)
            case "cbrt": return cbrt(x)
            case "abs": return abs(x)
            case "sin": return sin(x)
            case "cos": return cos(x)
            case "tan": return tan(x)
            case "asin": return asin(x)
            case "acos": return acos(x)
            case "atan": return atan(x)
            case "sinh": return sinh(x)
            case "cosh": return cosh(x)
            case "tanh": return tanh(x)
            case "ln": return log(x)
            case "log", "log10": return log10(x)
            case "log2": return log2(x)
            case "exp": return exp(x)
            case "floor": return floor(x)
            case "ceil": return ceil(x)
            case "round": return x.rounded()
            case "sign", "signum": return x == 0 ? 0 : (x > 0 ? 1 : -1)
            default: return nil
            }
        }
    }
}
