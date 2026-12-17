import AppKit
import CoreLocation

/// macOS's own Location Services permission for ArcLite. A site's location request only works once
/// both the site (ArcLite's prompt) and ArcLite (macOS's prompt) are allowed; without this, WebKit's
/// request fails silently when macOS was never asked or said no.
final class LocationAccess: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: [(Bool) -> Void] = []

    override init() {
        super.init()
        manager.delegate = self
    }

    enum State { case allowed, undecided, denied, off }

    var state: State {
        guard CLLocationManager.locationServicesEnabled() else { return .off }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: return .allowed
        case .notDetermined: return .undecided
        default: return .denied
        }
    }

    /// Calls back with true once ArcLite may use location, asking macOS first if it never has.
    func ensure(_ done: @escaping (Bool) -> Void) {
        switch state {
        case .allowed: done(true)
        case .denied, .off: done(false)
        case .undecided:
            waiting.append(done)
            if waiting.count == 1 { manager.requestWhenInUseAuthorization() }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard state != .undecided, !waiting.isEmpty else { return }
        let ok = state == .allowed, w = waiting
        waiting = []
        w.forEach { $0(ok) }
    }

    /// Explains why location is unavailable and offers to open the right Settings pane.
    func explain(in window: NSWindow?) {
        let a = NSAlert()
        if state == .off {
            a.messageText = "Location Services are off"
            a.informativeText = "Turn on Location Services in System Settings, then allow ArcLite, and reload the page."
        } else {
            a.messageText = "ArcLite isn’t allowed to use your location"
            a.informativeText = "In System Settings ▸ Privacy & Security ▸ Location Services, turn on ArcLite, then reload the page."
        }
        a.addButton(withTitle: "Open System Settings")
        a.addButton(withTitle: "Not Now")
        let open = {
            if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") { NSWorkspace.shared.open(u) }
        }
        if let window, window.attachedSheet == nil {
            a.beginSheetModal(for: window) { if $0 == .alertFirstButtonReturn { open() } }
        } else if a.runModal() == .alertFirstButtonReturn { open() }
    }
}
