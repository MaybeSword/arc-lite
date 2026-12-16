import AppKit
import WebKit

extension BrowserController {
    /// Fills the empty name, contact and address fields of the page from a saved address.
    @MainActor
    func fillAddress() {
        guard let view = current.peek?.webView ?? activeTab?.webView, let page = view.url else { return }
        let all: [AutofillAddress]
        do { all = try AutofillStore(config: ConfigManager.overridePath).addresses() }
        catch { showNotice("Saved addresses could not be read: \(error.localizedDescription)"); return }
        guard !all.isEmpty else { showNotice("No saved addresses. Import them with Import from Arc."); return }
        var chosen = all[0]
        if all.count > 1 {
            let alert = NSAlert()
            alert.messageText = "Fill Address"
            alert.informativeText = page.host ?? ""
            let menu = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 340, height: 28))
            for a in all { menu.addItem(withTitle: a.summary.isEmpty ? "(Unnamed address)" : a.summary) }
            alert.accessoryView = menu
            alert.addButton(withTitle: "Fill")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn, all.indices.contains(menu.indexOfSelectedItem) else { return }
            chosen = all[menu.indexOfSelectedItem]
        }
        guard view.url == page, let data = try? JSONEncoder().encode(chosen),
              let json = try? JSONSerialization.jsonObject(with: data) else { return }
        view.callAsyncJavaScript(Self.addressFillScript, arguments: ["a": json], in: nil, in: .defaultClient) { [weak self] result in
            let n = (try? result.get()) as? Int ?? 0
            self?.showNotice(n > 0 ? "Filled \(n) field\(n == 1 ? "" : "s")" : "No empty address fields found on this page")
        }
    }

    /// Fills only empty, visible fields, by autocomplete token first and then by name, id, label or placeholder.
    static let addressFillScript = #"""
    const given = a.givenName || a.fullName.split(" ")[0] || "";
    const family = a.familyName || a.fullName.split(" ").slice(1).join(" ") || "";
    const full = a.fullName || [a.givenName, a.familyName].filter(Boolean).join(" ");
    const lines = (a.street || "").split("\n");
    const values = {
        "name": full, "given-name": given, "additional-name": a.additionalName, "family-name": family,
        "organization": a.organization, "email": a.email, "tel": a.phone, "tel-national": a.phone,
        "street-address": a.street, "address-line1": lines[0] || "", "address-line2": lines.slice(1).join(", "),
        "address-level2": a.city, "address-level1": a.state, "postal-code": a.postalCode,
        "country": a.country, "country-name": a.country,
    };
    const guesses = [
        [/first.?name|given.?name|fname|vorname|prenom/i, "given-name"],
        [/last.?name|family.?name|surname|lname|nachname/i, "family-name"],
        [/middle.?name/i, "additional-name"],
        [/full.?name|^name$|your.?name|contact.?name|recipient/i, "name"],
        [/e.?mail/i, "email"],
        [/phone|mobile|tel/i, "tel"],
        [/company|organi[sz]ation|business/i, "organization"],
        [/address.?(line)?.?2|apt|suite|unit/i, "address-line2"],
        [/address.?(line)?.?1|street|addr/i, "address-line1"],
        [/city|town|locality|suburb/i, "address-level2"],
        [/state|province|region|county/i, "address-level1"],
        [/zip|postal|postcode/i, "postal-code"],
        [/country/i, "country"],
    ];
    const visible = el => !el.disabled && !el.readOnly && el.getClientRects().length &&
        getComputedStyle(el).visibility === "visible";
    const describe = el => [el.name, el.id, el.placeholder, el.getAttribute("aria-label"),
        el.labels && [...el.labels].map(l => l.textContent).join(" ")].filter(Boolean).join(" ");
    const kind = el => {
        const tokens = (el.getAttribute("autocomplete") || "").toLowerCase().split(/\s+/);
        for (const t of tokens) if (t in values) return t;
        if (["password", "hidden", "checkbox", "radio", "submit", "button", "file", "search"].includes(el.type)) return null;
        if (el.autocomplete && /cc-|password|one-time-code/.test(el.autocomplete)) return null;
        const text = describe(el);
        for (const [re, k] of guesses) if (re.test(text)) return k;
        return null;
    };
    const focusedForm = document.activeElement && document.activeElement.form;
    const scope = focusedForm || document;
    let filled = 0;
    for (const el of scope.querySelectorAll("input, select, textarea")) {
        if (!visible(el) || el.value) continue;
        const k = kind(el), v = k && values[k];
        if (!v) continue;
        if (el.tagName === "SELECT") {
            const want = v.toLowerCase();
            const opt = [...el.options].find(o => o.value.toLowerCase() === want || o.text.trim().toLowerCase() === want);
            if (!opt) continue;
            el.value = opt.value;
        } else {
            const proto = el.tagName === "TEXTAREA" ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
            Object.getOwnPropertyDescriptor(proto, "value").set.call(el, k === "street-address" && el.tagName !== "TEXTAREA" ? v.replace(/\n/g, ", ") : v);
        }
        el.dispatchEvent(new Event("input", { bubbles: true }));
        el.dispatchEvent(new Event("change", { bubbles: true }));
        filled++;
    }
    return filled;
    """#
}
