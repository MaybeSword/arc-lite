import AppKit
import LocalAuthentication
import UniformTypeIdentifiers
import WebKit

extension BrowserController {
    @MainActor
    func managePasswords(importCSV: Bool) {
        let store = PasswordStore(config: ConfigManager.overridePath)
        let view = current.peek?.webView ?? activeTab?.webView
        let page = view?.url
        if !importCSV, page.flatMap({ Credential(url: $0, username: "") }) == nil {
            showNotice("Open an HTTPS page to manage its passwords.")
            return
        }
        Task { @MainActor in
            do {
                let reason = importCSV ? "Import passwords into ArcLite" : "Manage passwords for this website"
                guard try await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else { return }
                if importCSV { try importPasswords(store); return }
                guard let view, let page, view.url == page, view.window === window,
                      (current.peek?.webView ?? activeTab?.webView) === view,
                      let site = Credential(url: page, username: "") else { return }
                let users = try store.usernames(site.origin)
                let menu = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 28))
                let alert = NSAlert()
                alert.messageText = site.origin
                alert.informativeText = "Passwords are saved in your Mac’s Keychain and shared between ArcLite Spaces."
                if users.isEmpty {
                    try saveLogin(page, origin: site.origin, store: store)
                    return
                }
                for (index, name) in users.enumerated() {
                    menu.addItem(withTitle: "\(index + 1). " + (name.isEmpty ? "(No username)" : name))
                }
                alert.accessoryView = menu
                for label in ["Fill", "Cancel", "Add or Update…", "Delete…"] { alert.addButton(withTitle: label) }
                let response = alert.runModal()
                guard users.indices.contains(menu.indexOfSelectedItem),
                      let login = Credential(url: page, username: users[menu.indexOfSelectedItem]) else { return }
                switch response {
                case .alertFirstButtonReturn:
                    let password = try store.password(login)
                    guard view.url == page, !view.isLoading, view.window === window, window.isKeyWindow,
                          (current.peek?.webView ?? activeTab?.webView) === view else {
                        showNotice("The page changed. Try again.")
                        return
                    }
                    fillLogin(login, password: password, in: view)
                case .alertThirdButtonReturn:
                    try saveLogin(page, origin: site.origin, store: store)
                case NSApplication.ModalResponse(rawValue: NSApplication.ModalResponse.alertFirstButtonReturn.rawValue + 3):
                    if confirmLogin("Delete this login?", login) { try store.delete(login) }
                default: break
                }
            } catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) {
                return
            } catch { NSAlert(error: error).runModal() }
        }
    }

    @MainActor
    private func confirmLogin(_ question: String, _ login: Credential) -> Bool {
        let confirm = NSAlert()
        confirm.messageText = question
        confirm.informativeText = "\(login.origin)\n\(login.username)"
        confirm.addButton(withTitle: "Cancel")
        confirm.addButton(withTitle: "Confirm")
        return confirm.runModal() == .alertSecondButtonReturn
    }

    @MainActor
    private func saveLogin(_ url: URL, origin: String, store: PasswordStore) throws {
        let alert = NSAlert()
        alert.messageText = "Save a login for \(origin)"
        alert.informativeText = "Enter an existing username to update it. All Spaces share these passwords."
        let user = NSTextField(frame: NSRect(x: 0, y: 34, width: 300, height: 24))
        user.placeholderString = "Username"
        let pass = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        pass.placeholderString = "Password"
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 58))
        box.addSubview(user)
        box.addSubview(pass)
        user.nextKeyView = pass
        alert.accessoryView = box
        alert.window.initialFirstResponder = user
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn, !pass.stringValue.isEmpty,
              let login = Credential(url: url, username: user.stringValue) else { return }
        if try !store.insert(login, password: pass.stringValue) {
            guard confirmLogin("Replace this saved password?", login) else { return }
            try store.update(login, password: pass.stringValue)
        }
        showNotice("Password saved in Keychain.")
    }

    @MainActor
    private func importPasswords(_ store: PasswordStore) throws {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.prompt = "Import"
        panel.message = "Import HTTPS logins into ArcLite’s Keychain items for all Spaces. Existing entries are kept. Delete the unencrypted CSV after verifying the import."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let limit = 16 * 1024 * 1024
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else { throw CocoaError(.fileReadTooLarge) }
        guard let text = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        let rows = try PasswordCSV.parse(text)
        var added = 0, kept = 0, failed = 0
        for row in rows {
            guard let url = URL(string: row.url), let login = Credential(url: url, username: row.username),
                  !row.password.isEmpty else { continue }
            do {
                if try store.insert(login, password: row.password) { added += 1 } else { kept += 1 }
            } catch { failed += 1 }
        }
        let report = NSAlert()
        report.messageText = "Imported \(added) passwords"
        report.informativeText = "\(kept) already saved, \(rows.count - added - kept - failed) unsupported or empty, \(failed) failed. The CSV still contains plaintext passwords."
        report.runModal()
    }

    /// Only fill a single visible login field in the main frame after a user action.
    /// Check the origin again in an isolated world in case navigation raced the native checks.
    @MainActor
    private func fillLogin(_ login: Credential, password: String, in view: WKWebView) {
        let js = #"""
        if (window.origin !== site || location.origin !== site || !isSecureContext) return false;
        const visible = el => !el.disabled && !el.readOnly && el.getClientRects().length &&
            getComputedStyle(el).visibility === "visible" && getComputedStyle(el).opacity !== "0";
        const fields = [...document.querySelectorAll('input[type=password]')].filter(visible);
        if (fields.length !== 1 || fields[0].autocomplete.includes("new-password")) return false;
        const field = fields[0];
        if (field.form) {
            const action = Element.prototype.getAttribute.call(field.form, "action");
            if (action && new URL(action, document.baseURI).origin !== site) return false;
        }
        const users = [...(field.form || document).querySelectorAll('input[autocomplete=username],input[type=email],input[type=text],input:not([type])')].filter(visible);
        if (users.length === 1 && account && users[0].value && users[0].value !== account) return false;
        field.value = secret;
        if (users.length === 1 && account) {
            users[0].value = account;
            users[0].dispatchEvent(new Event("input", {bubbles:true}));
        }
        field.dispatchEvent(new Event("input", {bubbles:true}));
        return true;
        """#
        view.callAsyncJavaScript(js, arguments: ["site": login.origin, "account": login.username, "secret": password],
                                 in: nil, in: .defaultClient) { [weak self] result in
            if (try? result.get() as? Bool) != true { self?.showNotice("Couldn’t identify a single matching login form.") }
        }
    }
}
