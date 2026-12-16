import Foundation

/// Converts Adblock Plus style filter lists (EasyList, EasyPrivacy) to WebKit content rule JSON.
/// Covers the common subset: network rules with ||, |, ^ and *, exceptions (@@), the usual options,
/// and element hiding (##). Rules it cannot express exactly are skipped, never guessed.
enum FilterList {
    /// Bumped when the conversion changes, so cached compiled lists are rebuilt.
    static let converterVersion = 4

    struct Result {
        /// Block and hide rules, in list order.
        var rules: [[String: Any]] = []
        /// Exceptions (ignore-previous-rules). They only cancel rules before them in the same compiled
        /// list, so every chunk ends with all of them.
        var exceptions: [[String: Any]] = []
        /// Block and hide rules left out.
        var skipped = 0
        /// Exceptions left out (each may leave a block rule active that the list meant to relax).
        var skippedExceptions = 0
        /// Exceptions kept with an option they can't express dropped, so they apply more widely than
        /// written. Blocking a little less is the safe side; blocking what the list exempted is not.
        var widenedExceptions = 0
    }

    /// Selectors per element hiding rule. One rule per selector would be slow; one huge rule fails
    /// entirely if a single selector is bad.
    static let selectorsPerRule = 250

    static func convert(_ text: String) -> Result {
        var r = Result()
        var generic: [String] = []
        var genericExceptions: [String: [String]] = [:]
        var specific: [String: [String]] = [:]   // domains key -> selectors
        var noGenericHide: [String] = []          // sites where generic hiding is off ($generichide)
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("!") || line.hasPrefix("[") { continue }
            if let hide = line.range(of: "##") {
                let domains = String(line[..<hide.lowerBound]), sel = String(line[hide.upperBound...])
                // :has() is plain CSS in WebKit, but costly on every page: only for named sites.
                guard selectorIsSafe(sel, allowHas: !domains.isEmpty && !domains.hasPrefix("~")) else { r.skipped += 1; continue }
                if domains.isEmpty { generic.append(sel) } else { specific[domains, default: []].append(sel) }
                continue
            }
            if let ex = line.range(of: "#@#") {
                let domains = String(line[..<ex.lowerBound]), sel = String(line[ex.upperBound...])
                if domains.isEmpty { genericExceptions[sel] = ["*"] } else {
                    genericExceptions[sel, default: []] += domains.split(separator: ",").map { String($0) }.filter { !$0.hasPrefix("~") }
                }
                continue
            }
            // Other cosmetic syntaxes (#?#, #$#, #%#, $$) are scripts or procedural: not supported.
            if line.contains("#?#") || line.contains("#$#") || line.contains("#%#") || line.contains("$$") { r.skipped += 1; continue }
            if let site = genericHideException(line) { noGenericHide.append(site); continue }
            if let rule = network(line) {
                if (rule["action"] as? [String: Any])?["type"] as? String == "ignore-previous-rules" { r.exceptions.append(rule) }
                else { r.rules.append(rule) }
            } else if line.hasPrefix("@@") {
                if let rule = network(line, widen: true) { r.exceptions.append(rule); r.widenedExceptions += 1 }
                else { r.skippedExceptions += 1 }
            } else {
                r.skipped += 1
            }
        }

        // Generic hiding: selectors with domain exceptions get their own rules that skip those domains.
        var plain: [String] = []
        var except: [String: [String]] = [:]
        for sel in generic {
            guard let ex = genericExceptions[sel] else { plain.append(sel); continue }
            if ex.contains("*") { continue }
            except[ex.sorted().joined(separator: ","), default: []].append(sel)
        }
        let off = Array(Set(noGenericHide)).sorted().map { "*" + $0 }
        for chunk in stride(from: 0, to: plain.count, by: selectorsPerRule) {
            r.rules.append(hide(Array(plain[chunk..<min(chunk + selectorsPerRule, plain.count)]), domains: nil, unless: off.isEmpty ? nil : off))
        }
        for (doms, sels) in except.sorted(by: { $0.key < $1.key }) {
            r.rules.append(hide(sels, domains: nil, unless: Array(Set(doms.split(separator: ",").map { "*" + $0 } + off)).sorted()))
        }
        for (doms, sels) in specific.sorted(by: { $0.key < $1.key }) {
            let parts = doms.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            let yes = parts.filter { !$0.hasPrefix("~") }, no = parts.filter { $0.hasPrefix("~") }.map { String($0.dropFirst()) }
            // WebKit can't combine if-domain and unless-domain in one trigger.
            guard yes.allSatisfy(isPlainDomain), no.allSatisfy(isPlainDomain), yes.isEmpty || no.isEmpty else { r.skipped += sels.count; continue }
            let kept = sels.filter { s in !(genericExceptions[s]?.contains { yes.contains($0) } ?? false) }
            guard !kept.isEmpty else { continue }
            r.rules.append(hide(kept, domains: yes.isEmpty ? nil : yes.map { "*" + $0 }, unless: no.isEmpty ? nil : no.map { "*" + $0 }))
        }
        return r
    }

    /// "@@||accounts.google.com^$generichide" (or elemhide): the site, where generic element hiding
    /// is turned off because it breaks the page. Site-specific hiding rules still apply there.
    static func genericHideException(_ line: String) -> String? {
        guard line.hasPrefix("@@||"), let d = line.lastIndex(of: "$") else { return nil }
        let opts = line[line.index(after: d)...].lowercased().split(separator: ",")
        guard !opts.isEmpty, opts.allSatisfy({ ["generichide", "ghide", "elemhide", "ehide"].contains($0) }) else { return nil }
        let host = line[line.index(line.startIndex, offsetBy: 4)..<d].trimmingCharacters(in: CharacterSet(charactersIn: "^/"))
        return isPlainDomain(host) ? host.lowercased() : nil
    }

    private static func hide(_ selectors: [String], domains: [String]?, unless: [String]?) -> [String: Any] {
        var trigger: [String: Any] = ["url-filter": ".*"]
        if let domains { trigger["if-domain"] = domains }
        if let unless { trigger["unless-domain"] = unless }
        return ["trigger": trigger, "action": ["type": "css-display-none", "selector": selectors.joined(separator: ", ")]]
    }

    /// Plain CSS only: no procedural pseudo-classes, no characters that could break out of the list.
    /// WebKit drops a whole hiding rule (250 selectors) when one selector in it is invalid, so anything
    /// that isn't CSS is left out here: uBlock scriptlets (+js), HTML filters (^) and procedural operators.
    static func selectorIsSafe(_ s: String, allowHas: Bool = false) -> Bool {
        guard !s.isEmpty, s.count < 500, s.allSatisfy({ $0.isASCII && $0 != "{" && $0 != "}" && $0 != "\\" }) else { return false }
        if s.hasPrefix("+") || s.hasPrefix("^") { return false }
        if !allowHas && s.contains(":has(") { return false }
        for bad in [":-abp-", ":matches-attr(", ":matches-prop(", ":spath(", ":matches-media(", ":has-text(", ":contains(", ":xpath(", ":matches-css", ":upward(", ":remove(", ":style(", ":watch-attr(", ":min-text-length(", ":nth-ancestor(", ":matches-path(", ":others(", ":if(", ":if-not("] where s.contains(bad) {
            return false
        }
        // Unbalanced brackets or quotes would make WebKit reject the whole list.
        var depth = 0, quote: Character?
        for c in s {
            if let q = quote { if c == q { quote = nil }; continue }
            switch c {
            case "\"", "'": quote = c
            case "[", "(": depth += 1
            case "]", ")": depth -= 1; if depth < 0 { return false }
            default: break
            }
        }
        return depth == 0 && quote == nil && !s.hasPrefix(",") && !s.hasSuffix(",")
    }

    static func isPlainDomain(_ d: String) -> Bool {
        !d.isEmpty && d.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") } && !d.hasPrefix(".")
    }

    private static let typeMap: [String: [String]] = [
        "script": ["script"], "image": ["image"], "stylesheet": ["style-sheet"], "css": ["style-sheet"],
        "font": ["font"], "media": ["media"], "xmlhttprequest": ["fetch"], "xhr": ["fetch"],
        "websocket": ["websocket"], "ping": ["ping"], "popup": ["popup"], "other": ["other"],
    ]

    /// What a rule without type options covers, for "$~image" style negations (ABP leaves out the page
    /// itself and popups).
    static let defaultTypes = ["font", "media", "fetch", "websocket", "ping", "other", "image", "style-sheet", "script", "svg-document"]

    /// Exception options that only switch off a modifier or cosmetic filtering, never a network block.
    /// Such an exception is left out; widening it would unblock requests the list never exempted.
    static let modifierOnly: Set<String> = [
        "elemhide", "ehide", "generichide", "ghide", "specifichide", "shide", "genericblock", "content",
        "jsinject", "csp", "redirect", "redirect-rule", "rewrite", "removeparam", "queryprune", "header",
        "permissions", "cookie", "badfilter", "replace", "stealth", "urltransform", "removeheader", "extension",
    ]

    /// One network filter line, or nil if it can't be expressed. With `widen`, an exception keeps
    /// what it can and drops options it can't express (making it apply more widely).
    static func network(_ line: String, widen: Bool = false) -> [String: Any]? {
        var p = Substring(line)
        let exception = p.hasPrefix("@@")
        if exception { p = p.dropFirst(2) }
        var options: [String] = []
        if let d = p.lastIndex(of: "$"), !p[p.index(after: d)...].contains("/") {
            options = p[p.index(after: d)...].split(separator: ",").map { $0.lowercased() }
            p = p[..<d]
        }
        if exception && widen && options.contains(where: { modifierOnly.contains(String($0.split(separator: "=").first ?? "")) }) {
            return nil
        }
        var trigger: [String: Any] = [:]
        var types: [String] = []
        var negated: [String] = []
        var subframeOnly = false
        var documentException = false
        for o in options {
            switch o {
            case "third-party", "3p": trigger["load-type"] = ["third-party"]
            case "~third-party", "1p", "first-party": trigger["load-type"] = ["first-party"]
            case "match-case": trigger["url-filter-is-case-sensitive"] = true
            case "important": break
            case "subdocument", "frame": subframeOnly = true
            case "document", "doc", "urlblock": if exception { documentException = true } else { return nil }
            case let o where typeMap[o] != nil: types += typeMap[o]!
            case let o where o.hasPrefix("~") && typeMap[String(o.dropFirst())] != nil: negated += typeMap[String(o.dropFirst())]!
            case "~subdocument", "~frame", "~document", "~doc", "~popup": break   // not in the default set anyway
            case let o where o.hasPrefix("domain="):
                let doms = o.dropFirst(7).split(separator: "|").map(String.init)
                let yes = doms.filter { !$0.hasPrefix("~") }, no = doms.filter { $0.hasPrefix("~") }.map { String($0.dropFirst()) }
                guard yes.isEmpty || no.isEmpty, yes.allSatisfy(isPlainDomain), no.allSatisfy(isPlainDomain) else {
                    if exception && widen { continue } else { return nil }
                }
                if !yes.isEmpty { trigger["if-domain"] = yes.map { "*" + $0 } }
                if !no.isEmpty { trigger["unless-domain"] = no.map { "*" + $0 } }
            default:
                // redirect, csp, removeparam and the rest.
                if exception && widen { continue }
                return nil
            }
        }
        if !negated.isEmpty {
            let base = types.isEmpty ? defaultTypes : types
            types = base.filter { !negated.contains($0) }
            guard !types.isEmpty else { return nil }
        }
        if subframeOnly {
            // Frames only when that's all the rule is about; otherwise the frame part is dropped.
            if types.isEmpty { types = ["document"]; trigger["load-context"] = ["child-frame"] }
        }
        if !types.isEmpty { trigger["resource-type"] = Array(Set(types)).sorted() }

        let pattern = String(p)
        if documentException {
            // "@@||site.example^$document": the whole site is allowed.
            guard pattern.hasPrefix("||"), let host = Optional(pattern.dropFirst(2).trimmingCharacters(in: CharacterSet(charactersIn: "^/"))),
                  isPlainDomain(host), trigger["if-domain"] == nil else { return nil }
            trigger = ["url-filter": ".*", "if-domain": ["*" + host]]
            return ["trigger": trigger, "action": ["type": "ignore-previous-rules"]]
        }
        guard let filter = urlFilter(pattern) else { return nil }
        trigger["url-filter"] = filter
        return ["trigger": trigger, "action": ["type": exception ? "ignore-previous-rules" : "block"]]
    }

    /// ABP pattern to WebKit's regular expression subset.
    static func urlFilter(_ pattern: String) -> String? {
        var p = Substring(pattern)
        // Regex rules and rules that would match everything are skipped.
        if p.hasPrefix("/") && p.hasSuffix("/") && p.count > 1 { return nil }
        var out = ""
        if p.hasPrefix("||") { out = "^[a-z][a-z0-9.+-]*://([^/?#]*\\.)?"; p = p.dropFirst(2) }
        else if p.hasPrefix("|") { out = "^"; p = p.dropFirst() }
        var end = ""
        if p.hasSuffix("|") { end = "$"; p = p.dropLast() }
        while p.hasPrefix("*") { p = p.dropFirst() }
        while p.hasSuffix("*") { p = p.dropLast() }
        guard p.count >= 3, p.count < 500, p.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else { return nil }
        if out.isEmpty && p.allSatisfy({ $0 == "^" || $0 == "/" || $0 == "." }) { return nil }
        for c in p {
            switch c {
            case "*": out += ".*"
            case "^": out += "[^a-z0-9_.%-]"
            case ".", "+", "?", "(", ")", "[", "]", "{", "}", "\\", "$", "|": out += "\\" + String(c)
            default: out.append(c)
            }
        }
        // ABP's "^" also matches the end of the address, which this can't say. A URL always has a "/"
        // after the host, so "||host^" still matches every page there; "/ads^" misses only "…/ads" at
        // the very end. Missing a few is better than blocking pages the list didn't mean.
        return out + end
    }

    enum ChunkError: Error, CustomStringConvertible {
        case tooManyExceptions(Int, limit: Int)
        case tooManyRules(Int, limit: Int)
        var description: String {
            switch self {
            case let .tooManyExceptions(n, limit): return "\(n) exceptions and allowed sites (at most \(limit))"
            case let .tooManyRules(n, limit): return "\(n) rules (at most \(limit))"
            }
        }
    }

    /// Splits converted rules into lists WebKit accepts, each ending with all exceptions and the
    /// allow list (sites where nothing is blocked). Every list repeats the exceptions, so their
    /// number is capped at half a list and the number of lists is capped too; a conversion past
    /// either limit throws instead of building millions of rules.
    static func chunks(_ r: Result, allow: [String], maxRules: Int = 40_000, maxChunks: Int = 12) throws -> [[[String: Any]]] {
        let allowRules: [[String: Any]] = allow.filter(isPlainDomain).map {
            ["trigger": ["url-filter": ".*", "if-domain": ["*" + $0]], "action": ["type": "ignore-previous-rules"]]
        }
        let tail = r.exceptions + allowRules
        let maxTail = maxRules / 2
        guard tail.count <= maxTail else { throw ChunkError.tooManyExceptions(tail.count, limit: maxTail) }
        let size = maxRules - tail.count
        guard !r.rules.isEmpty else { return [] }
        guard r.rules.count <= size * maxChunks else { throw ChunkError.tooManyRules(r.rules.count, limit: size * maxChunks) }
        return stride(from: 0, to: r.rules.count, by: size).map { Array(r.rules[$0..<min($0 + size, r.rules.count)]) + tail }
    }
}
