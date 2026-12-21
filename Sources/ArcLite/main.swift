import AppKit

// CLI helpers run before any UI and exit.
var args = Array(CommandLine.arguments.dropFirst())
// "--config" with no path must not fall through to the real config and session.
if args.last == "--config" {
    FileHandle.standardError.write(Data("--config needs a path\n".utf8))
    exit(2)
}
if let i = args.firstIndex(of: "--config"), i + 1 < args.count {
    ConfigManager.overridePath = ConfigValue.expandPath(args[i + 1])
    args.removeSubrange(i...(i + 1))
}
// Hidden debug flag (used by scripts/measure-memory.sh): open each line of a file as a background tab.
if let i = args.firstIndex(of: "--open-urls-file"), i + 1 < args.count {
    CLI.openURLsFile = ConfigValue.expandPath(args[i + 1])
    args.removeSubrange(i...(i + 1))
}
// Hidden debug flag: types this into the command bar after launch (UI checks without a keyboard).
if let i = args.firstIndex(of: "--type-in-command-bar"), i + 1 < args.count {
    CLI.commandBarText = args[i + 1]
    args.removeSubrange(i...(i + 1))
}
// Hidden debug flag: opens this URL as if another app had (Little Arc checks).
if let i = args.firstIndex(of: "--open-external"), i + 1 < args.count {
    CLI.externalURL = URL(string: args[i + 1])
    args.removeSubrange(i...(i + 1))
}
// Hidden debug flag: opens a Private window at launch (Private window checks).
if args.contains("--new-private-window") {
    CLI.newPrivateWindow = true
    args.removeAll { $0 == "--new-private-window" }
}
if let i = args.firstIndex(of: "--close-private-after"), i + 1 < args.count, let s = TimeInterval(args[i + 1]) {
    CLI.privateWindowCloseDelay = s
    args.removeSubrange(i...(i + 1))
}
if let code = CLI.run(args) { exit(code) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
