import Foundation

enum CLI {
    /// --open-urls-file PATH (hidden, for measurements): one URL per line, opened at launch.
    static var openURLsFile: URL?
    /// --type-in-command-bar TEXT (hidden, for UI checks): typed into the command bar after launch.
    static var commandBarText: String?
    /// --open-external URL (hidden, for UI checks): opened after launch as if another app sent it.
    static var externalURL: URL?
    /// --new-private-window (hidden, for Private window checks): opens a Private window at launch.
    static var newPrivateWindow = false
    /// --close-private-after SECONDS (hidden, for Private window checks): closes Private windows then.
    static var privateWindowCloseDelay: TimeInterval?

    static func urlsToOpen() -> [URL] {
        guard let f = openURLsFile, let text = try? String(contentsOf: f, encoding: .utf8) else { return [] }
        return text.split(whereSeparator: \.isNewline).compactMap { URL(string: $0.trimmingCharacters(in: .whitespaces)) }
    }

    /// Handles CLI flags. Returns an exit code, or nil to launch the app.
    static func run(_ args: [String]) -> Int32? {
        // `--list-options | head` must not kill the process with SIGPIPE.
        signal(SIGPIPE, SIG_IGN)
        func out(_ s: String) { FileHandle.standardOutput.write(s.data(using: .utf8)!) }
        func err(_ s: String) { FileHandle.standardError.write(s.data(using: .utf8)!) }
        switch args.first {
        case "--show-config":
            let parsed = ConfigParser.parse(file: ConfigManager.configFile)
            let (cfg, diags) = Config.build(entries: parsed.entries, previous: .defaults)
            for d in ConfigParser.report(parsed.diagnostics + diags, files: parsed.files) { err("warning: \(d)\n") }
            out("# Effective config (defaults + \(ConfigManager.configFile.path))\n" + cfg.render())
            return 0
        case "--validate-config":
            let file = ConfigManager.configFile
            if !FileManager.default.fileExists(atPath: file.path) {
                // A missing default file is fine (defaults apply); a missing --config file is almost surely a typo.
                if ConfigManager.overridePath != nil { err("\(file.path): file not found\n"); return 1 }
                out("\(file.path): not found, defaults apply\n"); return 0
            }
            let parsed = ConfigParser.parse(file: file)
            let (_, diags) = Config.build(entries: parsed.entries, previous: .defaults)
            let all = ConfigParser.report(parsed.diagnostics + diags, files: parsed.files)
            if all.isEmpty {
                out("\(file.path): OK (\(parsed.entries.count) setting(s) in \(parsed.files.count) file(s))\n")
                return 0
            }
            for d in all { err("\(d)\n") }
            return 1
        case "--list-options":
            out(Config.optionList()); return 0
        case "--default-config":
            out(Config.defaultFileText()); return 0
        case "--gen-docs":
            out(Config.markdownDocs()); return 0
        case "--mcp":
            return MCPBridge.run()
        case "--help", "-h":
            out("""
            ArcLite — a small Arc-style browser configured by one text file.

              --show-config       print the effective config
              --validate-config   check the config file; exit 0 if valid, 1 if not
              --list-options      print every option with its description
              --default-config    print the commented default config
              --gen-docs          print docs/config.md
              --mcp               MCP server that drives the running ArcLite (needs remote-control = true)
              --config PATH       use another config file
            Config: \(ConfigManager.configFile.path)

            """)
            return 0
        default:
            return nil
        }
    }
}
