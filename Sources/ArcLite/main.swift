import AppKit

// CLI helpers run before any UI and exit.
var args = Array(CommandLine.arguments.dropFirst())
if let i = args.firstIndex(of: "--config"), i + 1 < args.count {
    ConfigManager.overridePath = ConfigValue.expandPath(args[i + 1])
    args.removeSubrange(i...(i + 1))
}
if let code = CLI.run(args) { exit(code) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
