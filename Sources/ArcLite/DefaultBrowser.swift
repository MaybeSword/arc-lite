import AppKit

/// Making ArcLite the system's default web browser. Only ever run from an explicit user action
/// (Settings button or the ArcLite menu); macOS shows its own confirmation dialog.
enum DefaultBrowser {
    static let schemes = ["http", "https"]

    /// False when run outside an app bundle (e.g. `swift run`), where LaunchServices can't register it.
    static var canSet: Bool { Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app" }

    /// Whether ArcLite (this bundle ID) currently opens https links.
    static var isDefault: Bool {
        guard let id = Bundle.main.bundleIdentifier, let probe = URL(string: "https://example.com"),
              let app = NSWorkspace.shared.urlForApplication(toOpen: probe) else { return false }
        return Bundle(url: app)?.bundleIdentifier == id
    }

    /// Asks macOS to make this app the handler for http and https, one after the other (each may
    /// show a confirmation). `done` gets nil on success or the first error, on the main queue.
    static func makeDefault(done: @escaping (Error?) -> Void) {
        guard canSet else {
            done(NSError(domain: "ArcLite", code: 1, userInfo: [NSLocalizedDescriptionKey: "ArcLite must run from ArcLite.app to become the default browser."]))
            return
        }
        let app = Bundle.main.bundleURL
        func set(_ rest: ArraySlice<String>) {
            guard let scheme = rest.first else { done(nil); return }
            NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: scheme) { error in
                // The completion runs on a background queue; Log and the UI are main-thread only.
                DispatchQueue.main.async {
                    if let error {
                        Log.write("default browser: \(scheme) failed: \(error)")
                        done(error)
                    } else {
                        Log.write("default browser: now handling \(scheme)")
                        set(rest.dropFirst())
                    }
                }
            }
        }
        set(schemes[...])
    }

    /// The user-facing action: asks macOS, then reports a failure in an alert. `then` runs either way.
    static func userRequestedMakeDefault(then: (() -> Void)? = nil) {
        makeDefault { error in
            if let error {
                let a = NSAlert()
                a.messageText = "Could not make ArcLite the default browser"
                a.informativeText = error.localizedDescription
                a.runModal()
            }
            then?()
        }
    }
}
