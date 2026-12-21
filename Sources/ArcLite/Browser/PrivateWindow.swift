import AppKit
import WebKit

extension BrowserController {
    /// Normal Spaces followed by Private windows' Spaces.
    var allSpaces: [Space] { spaces + privateSpaces }

    /// The Space that holds `tab` (normal or Private), nil if it is in none.
    func spaceOf(_ tab: Tab) -> Space? { allSpaces.first { $0.allTabs.contains { $0 === tab } } }

    /// Opens a Private window: a window of its own on a Private Space whose pages share one
    /// non-persistent WKWebsiteDataStore. Nothing it shows is written to history, the archive or
    /// the saved session, and closing the window destroys its tabs and drops the store.
    func newPrivateWindow() {
        let space = Space(spec: PrivateBrowsing.spec, isPrivate: true)
        privateSpaces.append(space)
        let w = BrowserWindow(browser: self, autosave: false)
        w.window.delegate = self
        w.privateSpace = space
        let from = current
        if let f = from?.window.frame {
            w.window.setFrame(f, display: false)
            w.window.setFrameTopLeftPoint(w.window.cascadeTopLeft(from: NSPoint(x: f.minX, y: f.maxY)))
        } else { w.window.center() }
        w.setSelected(nil, in: space)
        registerPrivateWindow(w)
        w.applyTheme(theme)
        Glass.setWindowBlur(w.window, radius: config.int("window-glass-blur"))
        w.showActiveTab()
        w.window.makeKeyAndOrderFront(nil)
        Log.write("window: opened private window \(windows.count), visible=\(w.window.isVisible), store persistent=\(space.nonPersistentStore?.isPersistent ?? false)")
        commandBar.show(newTab: true)
    }

    /// Tears down a Private window: its tabs, their web views and its non-persistent store go away
    /// with it, and nothing about it is kept for reopening.
    func closePrivateWindow(_ w: BrowserWindow) {
        guard let sp = w.privateSpace else { return }
        // Popups and Little Arc panels also retain this window’s data store.
        for popup in popupWindows.values where popup.space === sp { popup.window.close() }
        closePeek(in: w)
        w.content.subviews.forEach { $0.removeFromSuperview() }
        w.window.delegate = nil
        for t in sp.allTabs { destroy(t) }
        sp.today.removeAll()
        sp.root.items = []
        privateSpaces.removeAll { $0 === sp }
        w.privateSpace = nil
        releasePrivateWindow(w)
        Log.write("window: closed private window, \(windows.count) window(s) left")
        // A page that was only on screen in the closed window goes to another window showing it.
        for o in windows { o.showActiveTab() }
    }

    /// Closes every Private window (hidden measurement flag: exercises the teardown path).
    func closeAllPrivateWindows() {
        for w in windows where w.isPrivate { w.window.close() }
    }
}
