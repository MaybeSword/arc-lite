import Foundation

/// Pure time-zone converter for the command bar: "3pm est to pst", "15:30 utc to tokyo",
/// "now in tokyo". Accepts abbreviations, city names, IANA identifiers and UTC/GMT offsets.
enum TimeZoneConverter {
    struct Conversion: Equatable {
        let time: String
        let zone: String
        let dayOffset: Int
        let sourceZone: String
        let targetZone: String

        var text: String {
            var s = "\(time) \(zone)"
            if dayOffset == 1 { s += " (next day)" }
            else if dayOffset == -1 { s += " (previous day)" }
            else if dayOffset != 0 { s += " (\(dayOffset) days)" }
            return s
        }
    }

    static func convert(_ input: String, now: Date = Date(), defaultZone: TimeZone = .current) -> Conversion? {
        let original = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty, let (left, right) = split(original), let target = resolveZone(right) else { return nil }

        if left.lowercased() == "now" {
            let sourceCal = calendar(defaultZone)
            let targetCal = calendar(target)
            let nowSource = sourceCal.dateComponents([.year, .month, .day], from: now)
            let nowTarget = targetCal.dateComponents([.hour, .minute, .year, .month, .day], from: now)
            let sourceDay = (nowSource.year ?? 1970, nowSource.month ?? 1, nowSource.day ?? 1)
            let targetDay = (nowTarget.year ?? 1970, nowTarget.month ?? 1, nowTarget.day ?? 1)
            let offset = dayNumber(targetDay) - dayNumber(sourceDay)
            return build(hour: nowTarget.hour ?? 0, minute: nowTarget.minute ?? 0, dayOffset: offset,
                         zoneName: label(for: target, raw: right, at: now), targetID: target.identifier, sourceLabel: "Now")
        }

        guard let parsed = parseTime(left) else { return nil }
        let source: TimeZone
        if parsed.zoneText.isEmpty {
            source = defaultZone
        } else {
            guard let zone = resolveZone(parsed.zoneText) else { return nil }
            source = zone
        }
        let sourceCal = calendar(source)
        var comps = sourceCal.dateComponents([.year, .month, .day], from: now)
        comps.hour = parsed.hour
        comps.minute = parsed.minute
        comps.second = 0
        guard let date = sourceCal.date(from: comps) else { return nil }
        let sourceLabel = label(for: source, raw: parsed.zoneText.isEmpty ? defaultZone.identifier : parsed.zoneText, at: date)
        let targetCal = calendar(target)
        let targetComps = targetCal.dateComponents([.hour, .minute, .year, .month, .day], from: date)
        let sourceComps = sourceCal.dateComponents([.year, .month, .day], from: date)
        let offset = dayNumber((targetComps.year ?? 1970, targetComps.month ?? 1, targetComps.day ?? 1))
            - dayNumber((sourceComps.year ?? 1970, sourceComps.month ?? 1, sourceComps.day ?? 1))
        return build(hour: targetComps.hour ?? 0, minute: targetComps.minute ?? 0, dayOffset: offset,
                     zoneName: label(for: target, raw: right, at: date), targetID: target.identifier, sourceLabel: sourceLabel)
    }

    static func text(for input: String, now: Date = Date(), defaultZone: TimeZone = .current) -> String? {
        convert(input, now: now, defaultZone: defaultZone)?.text
    }

    private static func build(hour: Int, minute: Int, dayOffset: Int, zoneName: String, targetID: String, sourceLabel: String) -> Conversion {
        let h12 = hour % 12 == 0 ? 12 : hour % 12
        let ampm = hour < 12 ? "AM" : "PM"
        let time = "\(h12):\(String(format: "%02d", minute)) \(ampm)"
        return Conversion(time: time, zone: zoneName, dayOffset: dayOffset,
                          sourceZone: sourceLabel, targetZone: targetID)
    }

    private static func label(for zone: TimeZone, raw: String, at date: Date) -> String {
        let key = normalizeZone(raw)
        if key == "gmt" || key == "gmt+0" { return "GMT" }
        if key == "utc" || key == "z" || key == "zulu" { return "UTC" }
        return zoneLabel(zone, at: date)
    }

    private static func zoneLabel(_ zone: TimeZone, at date: Date) -> String {
        if zone.secondsFromGMT(for: date) == 0, zone.identifier == "UTC" || zone.identifier == "GMT" { return "UTC" }
        let abbr = zone.abbreviation(for: date) ?? zone.identifier
        if abbr.hasPrefix("GMT+") || abbr.hasPrefix("GMT-") {
            let seconds = zone.secondsFromGMT(for: date)
            let sign = seconds < 0 ? "-" : "+"
            let totalMinutes = abs(seconds) / 60
            let h = totalMinutes / 60, m = totalMinutes % 60
            return "UTC\(sign)\(h)" + (m == 0 ? "" : String(format: ":%02d", m))
        }
        return abbr
    }

    private static func split(_ text: String) -> (String, String)? {
        for sep in [" to ", " in "] {
            if let r = text.range(of: sep, options: [.caseInsensitive]) {
                let left = String(text[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                let right = String(text[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !left.isEmpty, !right.isEmpty { return (left, right) }
            }
        }
        return nil
    }

    private static func parseTime(_ text: String) -> (hour: Int, minute: Int, zoneText: String)? {
        let chars = Array(text.trimmingCharacters(in: .whitespaces).lowercased())
        guard !chars.isEmpty else { return nil }
        var i = 0
        var hourDigits = ""
        while i < chars.count, chars[i].isNumber, hourDigits.count < 2 { hourDigits.append(chars[i]); i += 1 }
        guard !hourDigits.isEmpty, let hourRaw = Int(hourDigits) else { return nil }
        if i < chars.count, chars[i].isNumber { return nil }
        var minute = 0
        if i < chars.count, chars[i] == ":" {
            i += 1
            var m = ""
            while i < chars.count, chars[i].isNumber, m.count < 2 { m.append(chars[i]); i += 1 }
            guard m.count == 2, let mv = Int(m), mv >= 0, mv < 60 else { return nil }
            if i < chars.count, chars[i].isNumber { return nil }
            minute = mv
        }
        let beforeSpaces = i
        while i < chars.count, chars[i].isWhitespace { i += 1 }
        var meridiem: String?
        var consumedMeridiem = false
        if i + 1 < chars.count, (chars[i] == "a" || chars[i] == "p"), chars[i + 1] == "m" {
            let after = i + 2
            if after >= chars.count || chars[after].isWhitespace {
                meridiem = String(chars[i...i + 1])
                i = after
                consumedMeridiem = true
            }
        }
        // Without whitespace, am/pm or the end, this isn't a time ("3x").
        if !consumedMeridiem, i < chars.count, i == beforeSpaces { return nil }
        var zoneText = ""
        if i < chars.count {
            while i < chars.count, chars[i].isWhitespace { i += 1 }
            zoneText = String(chars[i...])
        }
        var hour = hourRaw
        if let meridiem {
            guard (1...12).contains(hour) else { return nil }
            if meridiem == "am" {
                if hour == 12 { hour = 0 }
            } else if hour < 12 {
                hour += 12
            }
        } else {
            guard (0...23).contains(hour) else { return nil }
        }
        return (hour, minute, zoneText)
    }

    private static let aliases: [String: String] = [
        "utc": "UTC", "gmt": "GMT", "z": "UTC", "zulu": "UTC",
        "est": "America/New_York", "edt": "America/New_York", "et": "America/New_York", "eastern": "America/New_York",
        "cst": "America/Chicago", "cdt": "America/Chicago", "ct": "America/Chicago", "central": "America/Chicago",
        "mst": "America/Denver", "mdt": "America/Denver", "mt": "America/Denver", "mountain": "America/Denver",
        "pst": "America/Los_Angeles", "pdt": "America/Los_Angeles", "pt": "America/Los_Angeles", "pacific": "America/Los_Angeles",
        "akst": "America/Anchorage", "akdt": "America/Anchorage", "alaska": "America/Anchorage",
        "hst": "Pacific/Honolulu", "hawaii": "Pacific/Honolulu",
        "ast": "America/Halifax", "adt": "America/Halifax", "atlantic": "America/Halifax",
        "gmt+0": "Europe/London", "bst": "Europe/London", "uk": "Europe/London", "london": "Europe/London",
        "cet": "Europe/Paris", "cest": "Europe/Paris", "paris": "Europe/Paris", "berlin": "Europe/Berlin",
        "madrid": "Europe/Madrid", "rome": "Europe/Rome", "amsterdam": "Europe/Amsterdam", "brussels": "Europe/Brussels",
        "zurich": "Europe/Zurich", "vienna": "Europe/Vienna", "prague": "Europe/Prague", "warsaw": "Europe/Warsaw",
        "stockholm": "Europe/Stockholm", "oslo": "Europe/Oslo", "copenhagen": "Europe/Copenhagen",
        "helsinki": "Europe/Helsinki", "lisbon": "Europe/Lisbon", "dublin": "Europe/Dublin",
        "eet": "Europe/Athens", "eest": "Europe/Athens", "athens": "Europe/Athens",
        "msk": "Europe/Moscow", "moscow": "Europe/Moscow", "istanbul": "Europe/Istanbul",
        "ist": "Asia/Kolkata", "india": "Asia/Kolkata", "mumbai": "Asia/Kolkata", "delhi": "Asia/Kolkata",
        "kolkata": "Asia/Kolkata", "calcutta": "Asia/Kolkata",
        "pkt": "Asia/Karachi", "karachi": "Asia/Karachi", "dhaka": "Asia/Dhaka", "bangkok": "Asia/Bangkok",
        "gst": "Asia/Dubai", "dubai": "Asia/Dubai", "riyadh": "Asia/Riyadh", "doha": "Asia/Qatar",
        "tehran": "Asia/Tehran", "jerusalem": "Asia/Jerusalem", "tel aviv": "Asia/Jerusalem",
        "jst": "Asia/Tokyo", "tokyo": "Asia/Tokyo",
        "kst": "Asia/Seoul", "seoul": "Asia/Seoul",
        "hkt": "Asia/Hong_Kong", "hong kong": "Asia/Hong_Kong",
        "sgt": "Asia/Singapore", "singapore": "Asia/Singapore",
        "beijing": "Asia/Shanghai", "shanghai": "Asia/Shanghai",
        "taipei": "Asia/Taipei", "jakarta": "Asia/Jakarta", "manila": "Asia/Manila",
        "kuala lumpur": "Asia/Kuala_Lumpur",
        "aest": "Australia/Sydney", "aedt": "Australia/Sydney", "aet": "Australia/Sydney", "sydney": "Australia/Sydney",
        "melbourne": "Australia/Melbourne", "acst": "Australia/Adelaide", "acdt": "Australia/Adelaide",
        "awst": "Australia/Perth", "perth": "Australia/Perth",
        "nzst": "Pacific/Auckland", "nzdt": "Pacific/Auckland", "nzt": "Pacific/Auckland", "auckland": "Pacific/Auckland",
        "new york": "America/New_York", "nyc": "America/New_York", "boston": "America/New_York",
        "miami": "America/New_York", "washington": "America/New_York", "philadelphia": "America/New_York",
        "chicago": "America/Chicago", "dallas": "America/Chicago", "houston": "America/Chicago",
        "denver": "America/Denver", "phoenix": "America/Phoenix",
        "los angeles": "America/Los_Angeles", "la": "America/Los_Angeles", "san francisco": "America/Los_Angeles",
        "seattle": "America/Los_Angeles", "portland": "America/Los_Angeles", "san diego": "America/Los_Angeles",
        "las vegas": "America/Los_Angeles", "vancouver": "America/Vancouver", "toronto": "America/Toronto",
        "anchorage": "America/Anchorage", "honolulu": "Pacific/Honolulu",
        "mexico city": "America/Mexico_City", "sao paulo": "America/Sao_Paulo",
        "buenos aires": "America/Argentina/Buenos_Aires", "santiago": "America/Santiago", "lima": "America/Lima",
        "bogota": "America/Bogota", "caracas": "America/Caracas", "havana": "America/Havana",
        "reykjavik": "Atlantic/Reykjavik", "cairo": "Africa/Cairo", "lagos": "Africa/Lagos",
        "johannesburg": "Africa/Johannesburg", "nairobi": "Africa/Nairobi", "casablanca": "Africa/Casablanca",
    ]

    private static let identifierMap: [String: String] = {
        var map: [String: String] = [:]
        for id in TimeZone.knownTimeZoneIdentifiers { map[normalizeZone(id)] = id }
        return map
    }()

    private static func resolveZone(_ raw: String) -> TimeZone? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let fixed = fixedOffsetZone(trimmed) { return fixed }
        let key = normalizeZone(trimmed)
        if let id = aliases[key], let zone = TimeZone(identifier: id) { return zone }
        if let id = identifierMap[key], let zone = TimeZone(identifier: id) { return zone }
        if let zone = TimeZone(identifier: trimmed) { return zone }
        if let zone = TimeZone(abbreviation: trimmed.uppercased()) { return zone }
        return nil
    }

    private static func fixedOffsetZone(_ raw: String) -> TimeZone? {
        var s = raw.lowercased().replacingOccurrences(of: " ", with: "")
        if s.hasPrefix("utc") { s.removeFirst(3) }
        else if s.hasPrefix("gmt") { s.removeFirst(3) }
        guard let first = s.first, first == "+" || first == "-" else { return nil }
        let sign = first == "-" ? -1 : 1
        let rest = String(s.dropFirst())
        let parts = rest.split(separator: ":", maxSplits: 1).map(String.init)
        guard let firstPart = parts.first, !firstPart.isEmpty else { return nil }
        var hourText = firstPart
        var minuteText = parts.count > 1 ? parts[1] : ""
        if parts.count == 1, hourText.count == 4 {
            minuteText = String(hourText.suffix(2))
            hourText = String(hourText.prefix(2))
        }
        guard let h = Int(hourText), h >= 0, h <= 14 else { return nil }
        let m = minuteText.isEmpty ? 0 : (Int(minuteText) ?? -1)
        guard m >= 0, m <= 59, h * 60 + m <= 14 * 60 else { return nil }
        return TimeZone(secondsFromGMT: sign * (h * 3600 + m * 60))
    }

    private static func normalizeZone(_ raw: String) -> String {
        raw.lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: ".", with: "")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    private static func calendar(_ zone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }

    private static func dayNumber(_ day: (Int, Int, Int)) -> Int {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let date = c.date(from: DateComponents(year: day.0, month: day.1, day: day.2)) else { return 0 }
        return Int((date.timeIntervalSince1970 / 86400).rounded())
    }
}
