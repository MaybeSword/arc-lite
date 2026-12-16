import AppKit

struct ArcImportOptions {
    let pinned: Bool
    let favorites: Bool
    let today: Bool
    let history: Bool
    let bookmarks: Bool
    let secrets: ArcSecrets.Options

    static func present(on window: NSWindow, historyAvailable: Bool, completion: @escaping (ArcImportOptions?) -> Void) {
        let alert = NSAlert()
        alert.messageText = "Import from Arc"
        alert.informativeText = "Spaces are always included, each with the Arc profile it uses. Quit Arc first for the latest data. Sign-ins and passwords are decrypted with Arc’s key, so macOS asks once to let ArcLite use “Arc Safe Storage”: enter your Mac password and choose Allow."
        alert.addButton(withTitle: "Import")
        alert.addButton(withTitle: "Cancel")
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        func check(_ label: String, enabled: Bool = true) -> NSButton {
            let button = NSButton(checkboxWithTitle: label, target: nil, action: nil)
            button.state = enabled ? .on : .off
            stack.addArrangedSubview(button)
            return button
        }
        let pinned = check("Pinned tabs and folders")
        let favorites = check("Favorites")
        let today = check("Today tabs")
        let history = check(historyAvailable ? "Browsing history" : "Browsing history (unavailable)", enabled: false)
        history.isEnabled = historyAvailable
        let bookmarks = check("Bookmarks (as a Bookmarks folder in each profile’s first Space)")
        let cookies = check("Stay signed in (sign-in cookies of sites you used, no trackers)")
        let passwords = check("Saved passwords")
        let addresses = check("Addresses for autofill (payment cards are not imported)")
        stack.frame.size = stack.fittingSize
        alert.accessoryView = stack
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { completion(nil); return }
            completion(Self(pinned: pinned.state == .on, favorites: favorites.state == .on,
                            today: today.state == .on, history: history.state == .on,
                            bookmarks: bookmarks.state == .on,
                            secrets: .init(cookies: cookies.state == .on, passwords: passwords.state == .on,
                                           addresses: addresses.state == .on)))
        }
    }
}
