import Foundation

/// Runs macOS Shortcuts from the command bar through the `shortcuts` CLI (list/run).
/// Parsing and matching are pure and unit tested; the CLI is only invoked at runtime.
enum ShortcutRunner {
    static let executable = URL(fileURLWithPath: "/usr/bin/shortcuts")

    private static let lock = NSLock()
    private static var cache: [String] = []
    private static var cacheDate = Date.distantPast
    private static var running: [Process] = []

    /// The name typed after "Run Shortcut", or nil when the query isn't that command.
    static func query(from input: String) -> String? {
        let t = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let l = t.lowercased()
        let prefix = "run shortcut"
        if l == prefix { return "" }
        guard l.hasPrefix(prefix), l.count > prefix.count else { return nil }
        let next = l[l.index(l.startIndex, offsetBy: prefix.count)]
        guard next == " " || next == ":" else { return nil }
        let rest = String(t.dropFirst(prefix.count)).trimmingCharacters(in: CharacterSet(charactersIn: ": ").union(.whitespacesAndNewlines))
        return rest
    }

    /// One shortcut name per line, trimmed, blank lines and duplicates dropped.
    static func parseList(_ output: String) -> [String] {
        var seen = Set<String>()
        return output.split(whereSeparator: { $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Names containing `query`, prefix matches first, then word-start matches, then the rest.
    static func matches(_ names: [String], query: String) -> [String] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return names }
        func rank(_ name: String) -> Int {
            let n = name.lowercased()
            if n.hasPrefix(q) { return 0 }
            if n.split(separator: " ").contains(where: { $0.hasPrefix(q) }) { return 1 }
            return 2
        }
        return names.filter { $0.lowercased().contains(q) }.sorted { a, b in
            let ra = rank(a), rb = rank(b)
            if ra != rb { return ra < rb }
            let la = a.lowercased(), lb = b.lowercased()
            return la == lb ? a < b : la < lb
        }
    }

    @MainActor private static var waiters: [(Bool) -> Void] = []

    /// Return a warm cache immediately. Each waiting bar refreshes its current query once.
    @MainActor static func list(maxAge: TimeInterval = 30, completion: @escaping (Bool) -> Void) -> [String]? {
        if Date().timeIntervalSince(cacheDate) < maxAge { return cache }
        waiters.append(completion)
        guard waiters.count == 1 else { return nil }
        DispatchQueue.global(qos: .userInitiated).async {
            let names = loadList()
            DispatchQueue.main.async {
                if let names {
                    cache = names
                    cacheDate = Date()
                }
                let callbacks = waiters
                waiters.removeAll()
                callbacks.forEach { $0(names != nil) }
            }
        }
        return nil
    }

    @MainActor static func invalidateCache() {
        cacheDate = .distantPast
    }

    private static func loadList() -> [String]? {
        let p = Process()
        p.executableURL = executable
        p.arguments = ["list"]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch {
            Log.write("shortcuts list could not start: \(error.localizedDescription)")
            return nil
        }
        // Don't let a stuck CLI freeze the command bar; terminate after a short wait.
        let state = NSLock()
        var finished = false
        var timedOut = false
        let timeout = DispatchWorkItem {
            state.lock()
            defer { state.unlock() }
            guard !finished, p.isRunning else { return }
            timedOut = true
            p.terminate()
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5, execute: timeout)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        timeout.cancel()
        state.lock()
        finished = true
        let didTimeout = timedOut
        state.unlock()
        guard !didTimeout, p.terminationReason == .exit, p.terminationStatus == 0 else {
            Log.write(didTimeout ? "shortcuts list timed out" : "shortcuts list exited \(p.terminationStatus)")
            return nil
        }
        return parseList(String(decoding: data, as: UTF8.self))
    }

    static func run(_ name: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        let p = Process()
        p.executableURL = executable
        p.arguments = ["run", n]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        lock.lock()
        running.append(p)
        lock.unlock()
        do {
            try p.run()
        } catch {
            lock.lock()
            running.removeAll { $0 === p }
            lock.unlock()
            Log.write("shortcut \(n) could not start: \(error.localizedDescription)")
            return
        }
        // Drain stdout/stderr concurrently so a shortcut producing more than the pipe buffer
        // cannot block waiting to write and deadlock before exiting.
        DispatchQueue.global(qos: .utility).async {
            let reader = out.fileHandleForReading
            var output = Data()
            let limit = 65_536
            while true {
                let done = autoreleasepool {
                    let chunk = reader.availableData
                    if chunk.isEmpty { return true }
                    if output.count < limit {
                        output.append(chunk.prefix(limit - output.count))
                    }
                    return false
                }
                if done { break }
            }
            p.waitUntilExit()
            let message = String(decoding: output, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            let status = p.terminationStatus
            lock.lock()
            running.removeAll { $0 === p }
            lock.unlock()
            if status != 0 {
                DispatchQueue.main.async { Log.write("shortcut \(n) failed (\(status)): \(message)") }
            }
        }
    }
}
