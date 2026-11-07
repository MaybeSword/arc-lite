import Darwin
import WebKit

/// Memory per Space, for the Settings window. Each loaded tab has its own WebContent process,
/// so a Space's number is the sum of its tabs' processes (a popup that shares its opener's
/// process is counted once).
enum MemoryStats {
    struct SpaceUsage {
        let space: Space
        let loadedTabs: Int
        let bytes: UInt64
    }

    /// phys_footprint, the number Activity Monitor shows as Memory.
    static func footprint(of pid: pid_t) -> UInt64? {
        var info = rusage_info_v4()
        let rc = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return rc == 0 ? info.ri_phys_footprint : nil
    }

    /// WebKit has no public way to get this; the private property has been stable for years.
    /// Returns nil if it ever goes away, and the Space then shows only its tab count.
    static func webProcessID(of w: WKWebView) -> pid_t? {
        guard w.responds(to: NSSelectorFromString("_webProcessIdentifier")),
              let n = w.value(forKey: "_webProcessIdentifier") as? NSNumber, n.int32Value > 0 else { return nil }
        return n.int32Value
    }

    static func usage(of spaces: [Space]) -> [SpaceUsage] {
        var seen = Set<pid_t>()
        return spaces.map { s in
            var bytes: UInt64 = 0, loaded = 0
            for t in s.allTabs {
                guard let w = t.webView else { continue }
                loaded += 1
                if let pid = webProcessID(of: w), seen.insert(pid).inserted { bytes += footprint(of: pid) ?? 0 }
            }
            return SpaceUsage(space: s, loadedTabs: loaded, bytes: bytes)
        }
    }

    static var appFootprint: UInt64 { footprint(of: getpid()) ?? 0 }

    static func format(_ bytes: UInt64) -> String {
        let mb = Double(bytes) / 1_048_576
        return mb >= 1024 ? String(format: "%.1f GB", mb / 1024) : String(format: "%.0f MB", mb)
    }
}
