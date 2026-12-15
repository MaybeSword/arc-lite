import Foundation

/// What a site may ask for. Camera and microphone are separate so "camera and microphone"
/// is granted only when both are, and allowing one never silently allows the other.
enum SitePermission: String, Codable, CaseIterable, CodingKeyRepresentable {
    case camera, microphone, geolocation, notifications

    var noun: String {
        switch self {
        case .camera: return "camera"
        case .microphone: return "microphone"
        case .geolocation: return "location"
        case .notifications: return "notifications"
        }
    }
}

/// Answers the user gave to sites, per origin ("https://meet.google.com"). Camera, microphone and
/// location answers last for the session; notification answers are saved (see `persistent`).
struct SitePermissions: Codable, Equatable {
    private(set) var answers: [String: [SitePermission: Bool]] = [:]

    /// Kinds whose answers are written to disk. Camera, microphone and location stay session-only.
    static let persistent: Set<SitePermission> = [.notifications]

    /// "https://meet.google.com", "http://localhost:3000". Default ports are left out.
    static func origin(scheme: String, host: String, port: Int) -> String? {
        let s = scheme.lowercased(), h = host.lowercased()
        let local = ["localhost", "127.0.0.1", "::1", "[::1]"].contains(h)
        guard !h.isEmpty, (0...65535).contains(port), s == "https" || (s == "http" && local) else { return nil }
        let authority = h.contains(":") && !h.hasPrefix("[") ? "[\(h)]" : h
        let isDefault = port == 0 || (s == "https" && port == 443) || (s == "http" && port == 80)
        return isDefault ? "\(s)://\(authority)" : "\(s)://\(authority):\(port)"
    }

    static func origin(of url: URL) -> String? {
        guard let s = url.scheme, let h = url.host, !h.isEmpty else { return nil }
        return origin(scheme: s, host: h, port: url.port ?? 0)
    }

    /// true when every kind was allowed, false when any was denied, nil when the user must be asked.
    func decision(for origin: String, _ kinds: [SitePermission]) -> Bool? {
        guard !kinds.isEmpty, let a = answers[origin] else { return nil }
        if kinds.contains(where: { a[$0] == false }) { return false }
        return kinds.allSatisfy { a[$0] == true } ? true : nil
    }

    mutating func set(_ allowed: Bool, for origin: String, _ kinds: [SitePermission]) {
        for k in kinds { answers[origin, default: [:]][k] = allowed }
    }

    mutating func clear() { answers.removeAll() }

    /// The answers worth saving between launches.
    var persistentPart: SitePermissions {
        var p = SitePermissions()
        for (o, a) in answers {
            let kept = a.filter { Self.persistent.contains($0.key) }
            if !kept.isEmpty { p.answers[o] = kept }
        }
        return p
    }

    /// "meet.google.com wants to use your camera and microphone."
    static func prompt(host: String, _ kinds: [SitePermission]) -> String {
        let nouns = kinds.map(\.noun)
        let list = nouns.count <= 1 ? (nouns.first ?? "") : nouns.dropLast().joined(separator: ", ") + " and " + nouns.last!
        if kinds == [.notifications] { return "\(host) wants to show notifications." }
        return "\(host) wants to use your \(list)."
    }
}

/// Page zoom per host, saved between launches, like Safari's per-site zoom.
struct ZoomMemory: Codable, Equatable {
    private(set) var levels: [String: Double] = [:]

    /// "www.youtube.com" and "youtube.com" share a level.
    static func key(for url: URL?) -> String? {
        guard var h = url?.host?.lowercased(), !h.isEmpty else { return nil }
        if h.hasPrefix("www.") { h.removeFirst(4) }
        return h
    }

    func level(for url: URL?) -> Double {
        guard let k = Self.key(for: url) else { return 1 }
        return levels[k] ?? 1
    }

    /// Stores a level; 100% is the default, so it removes the entry.
    mutating func set(_ level: Double, for url: URL?) {
        guard let k = Self.key(for: url) else { return }
        levels[k] = abs(level - 1) < 0.001 ? nil : level
    }

    /// The next level from `current`, rounded to whole percent and kept within min...max.
    static func step(_ current: Double, by delta: Double, min lo: Double, max hi: Double) -> Double {
        let next = ((current + delta) * 100).rounded() / 100
        return Swift.min(Swift.max(next, lo), hi)
    }
}

/// Small JSON file helpers for the two stores above.
enum JSONFile {
    static func load<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(T.self, from: d)
    }

    static func save<T: Encodable>(_ value: T, to url: URL) {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let d = try? e.encode(value) else { return }
        try? d.write(to: url, options: .atomic)
    }
}
