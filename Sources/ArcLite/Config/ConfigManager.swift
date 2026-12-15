import AppKit
import CoreServices

/// Owns the effective config: loads it, writes the default file, watches for changes and reports problems.
final class ConfigManager {
    static let shared = ConfigManager()

    static var overridePath: URL?

    static var configDirectory: URL {
        if let o = overridePath { return o.deletingLastPathComponent() }
        if let xdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"], !xdg.isEmpty {
            return URL(fileURLWithPath: xdg).appendingPathComponent("arclite")
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/arclite")
    }

    static var configFile: URL { overridePath ?? configDirectory.appendingPathComponent("config") }

    private(set) var config = Config.defaults
    /// The config at launch, to tell which restart-only keys changed.
    private var launchConfig: Config?
    private(set) var watchedFiles: [URL] = []
    private var observers: [(Config, Set<String>) -> Void] = []
    /// Called with a one-line notice for the user.
    var notify: ((String) -> Void)?

    private var stream: FSEventStreamRef?
    private var debounce: DispatchWorkItem?
    /// Set while the root file can't be read: one retry is scheduled (editors that delete then write).
    private var rootRetry: DispatchWorkItem?
    private var rootFailureNotified = false

    func observe(_ f: @escaping (Config, Set<String>) -> Void) { observers.append(f) }

    /// The stream holds an unretained pointer to self; it must not outlive it (tests make short-lived managers).
    deinit {
        if let s = stream { FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s) }
        debounce?.cancel()
        rootRetry?.cancel()
    }

    /// Creates the config file with every option commented out, if it doesn't exist.
    func ensureDefaultFile() {
        let fm = FileManager.default
        let file = Self.configFile
        guard !fm.fileExists(atPath: file.path) else { return }
        try? fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.createDirectory(at: Self.configDirectory.appendingPathComponent("themes"), withIntermediateDirectories: true)
        try? Config.defaultFileText().write(to: file, atomically: true, encoding: .utf8)
    }

    /// Parses the file(s). Returns the diagnostics. Never throws, never crashes.
    @discardableResult
    func reload(manual: Bool = false) -> [Diagnostic] {
        let parsed = ConfigParser.parse(file: Self.configFile)
        // After a good load, a config that is missing or unreadable for a moment (a save in progress,
        // a permissions hiccup) must not reset the running browser to defaults: keep what we have.
        if parsed.root != .ok, launchConfig != nil {
            let what = parsed.root == .missing ? "is missing" : "could not be read"
            Log.write("config: \(Self.configFile.path) \(what); keeping the current settings")
            if rootRetry == nil {
                let work = DispatchWorkItem { [weak self] in self?.reload() }
                rootRetry = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
            } else if !rootFailureNotified {
                rootFailureNotified = true
                notify?("The config file \(what); keeping the current settings")
            }
            return ConfigParser.report(parsed.diagnostics, files: parsed.files)
        }
        rootRetry = nil
        rootFailureNotified = false
        let (newConfig, buildDiags) = Config.build(entries: parsed.entries, previous: config)
        let diags = ConfigParser.report(parsed.diagnostics + buildDiags, files: parsed.files)
        let old = config
        config = newConfig
        if launchConfig == nil { launchConfig = newConfig }

        if Set(parsed.files) != Set(watchedFiles) {
            watchedFiles = parsed.files
            restartWatcher()
        }

        let changed = newConfig.changedKeys(from: old)
        var notices: [String] = []
        if let first = diags.first {
            notices.append(diags.count == 1 ? first.description : "\(first.description) (+\(diags.count - 1) more, see log)")
        }
        let restart = changed.filter { Schema.byKey[$0]?.needsRestart == true && newConfig.values[$0] != launchConfig?.values[$0] }
        if !restart.isEmpty {
            notices.append("\(restart.sorted().joined(separator: ", ")) changed: restart ArcLite to apply")
        }
        for d in diags { Log.write("config: \(d)") }
        if !restart.isEmpty { Log.write("config: restart needed for \(restart.sorted().joined(separator: ", "))") }
        if notices.isEmpty && manual { notices.append("Config reloaded") }
        if !notices.isEmpty { notify?(notices.joined(separator: " · ")) }
        if !changed.isEmpty || manual {
            Log.write("config: reloaded, \(changed.count) key(s) changed")
            for o in observers { o(newConfig, changed) }
        }
        return diags
    }

    /// Changes one value until the next reload (e.g. the toggle-sidebar action). The file is not touched.
    func overrideForSession(_ key: String, _ value: String) {
        let old = config
        config.set(key, value)
        let changed = config.changedKeys(from: old)
        for o in observers { o(config, changed) }
    }

    /// Writes one setting to the config file and reloads. Used by the Settings window.
    func set(_ key: String, _ value: String) {
        ensureDefaultFile()
        do {
            try Self.write(key, value, to: Self.configFile)
        } catch {
            Log.write("config: could not save \(key): \(error.localizedDescription)")
            notify?("Could not save \(key): \(error.localizedDescription)")
            return
        }
        reload()
    }

    struct EditError: LocalizedError {
        let errorDescription: String?
    }

    /// Rewrites one setting in `file`. A missing file starts empty; a file that exists but can't be read
    /// or isn't all valid UTF-8 is left exactly as it is (rewriting it from "" would erase everything else).
    static func write(_ key: String, _ value: String, to file: URL) throws {
        var text = ""
        if FileManager.default.fileExists(atPath: file.path) {
            guard let data = try? Data(contentsOf: file) else {
                throw EditError(errorDescription: "the config file could not be read, so it was left unchanged")
            }
            guard let decoded = String(data: data, encoding: .utf8) else {
                throw EditError(errorDescription: "the config file has text that isn't valid UTF-8 (see the log for the line); fix it in an editor first")
            }
            text = decoded
        }
        try ConfigEditor.set(key, to: value, in: text).write(to: file, atomically: true, encoding: .utf8)
    }

    func openInEditor() {
        ensureDefaultFile()
        let file = Self.configFile
        // Plain text files open in the user's default text editor; fall back to TextEdit.
        if let editor = NSWorkspace.shared.urlForApplication(toOpen: URL(fileURLWithPath: "/tmp/x.txt")) {
            NSWorkspace.shared.open([file], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.open(file)
        }
    }

    // MARK: FSEvents

    private func restartWatcher() {
        if let s = stream {
            FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s)
            stream = nil
        }
        // Watch the directories: editors often save by replacing the file, which breaks file-level watches.
        let dirs = Array(Set((watchedFiles + [Self.configFile]).map { $0.deletingLastPathComponent().path }))
            .filter { FileManager.default.fileExists(atPath: $0) }
        guard !dirs.isEmpty else { return }
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                       retain: nil, release: nil, copyDescription: nil)
        let cb: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info else { return }
            let me = Unmanaged<ConfigManager>.fromOpaque(info).takeUnretainedValue()
            let changed = (unsafeBitCast(paths, to: NSArray.self) as? [String]) ?? []
            me.filesChanged(changed)
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        guard let s = FSEventStreamCreate(nil, cb, &ctx, dirs as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1, flags) else { return }
        FSEventStreamSetDispatchQueue(s, .main)
        guard FSEventStreamStart(s) else {
            Log.write("config: could not watch \(dirs.joined(separator: ", ")); use Reload Config after editing")
            FSEventStreamInvalidate(s); FSEventStreamRelease(s)
            return
        }
        stream = s
    }

    private func filesChanged(_ paths: [String]) {
        let watched = Set((watchedFiles + [Self.configFile]).map { $0.resolvingSymlinksInPath().path })
        let watchedRaw = Set((watchedFiles + [Self.configFile]).map(\.path))
        let hit = paths.contains { watched.contains(URL(fileURLWithPath: $0).resolvingSymlinksInPath().path) || watchedRaw.contains($0) }
        guard hit else { return }
        debounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reload() }
        debounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }
}

enum Log {
    /// Read on every write, so a log-file change applies at once (no restart).
    static var url: URL {
        // Tests feed the code broken files on purpose; keep that out of the real log.
        if NSClassFromString("XCTestCase") != nil {
            return FileManager.default.temporaryDirectory.appendingPathComponent("arclite-tests.log")
        }
        let set = ConfigManager.shared.config.string("log-file")
        let isDefault = set.isEmpty || set == Schema.byKey["log-file"]?.defaults.first
        // A --config run logs next to its config unless it names a log file itself.
        if isDefault, ConfigManager.overridePath != nil { return ConfigManager.configDirectory.appendingPathComponent("arclite.log") }
        return ConfigManager.shared.config.path("log-file") ?? ConfigValue.expandPath(Schema.byKey["log-file"]?.defaults.first ?? "~/Library/Logs/ArcLite/arclite.log")
    }

    /// Above this size the log is moved to `<name>.1` (one old file kept), so it never grows without bound.
    static let maxBytes: UInt64 = 2 << 20
    private static let formatter = ISO8601DateFormatter()

    static func write(_ message: String) {
        let line = "\(formatter.string(from: Date())) \(message)\n"
        let u = url
        let fm = FileManager.default
        try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? fm.attributesOfItem(atPath: u.path)[.size] as? NSNumber)?.uint64Value, size > maxBytes {
            let old = u.appendingPathExtension("1")
            try? fm.removeItem(at: old)
            try? fm.moveItem(at: u, to: old)
        }
        if let h = try? FileHandle(forWritingTo: u) {
            // The throwing calls: the old ones raise an Objective-C exception (a crash) on a full disk.
            _ = try? h.seekToEnd(); try? h.write(contentsOf: Data(line.utf8)); try? h.close()
        } else {
            try? line.write(to: u, atomically: true, encoding: .utf8)
        }
    }
}
