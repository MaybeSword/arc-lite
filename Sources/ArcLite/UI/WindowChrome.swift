import AppKit

/// Window title bar setup: a unified (Safari, Finder) or compact title bar, and where the
/// window buttons ended up, so the sidebar can line its own buttons up with them.
extension BrowserController {
    struct ChromeMetrics {
        var titlebarHeight: CGFloat
        /// Right edge of the zoom button in window coordinates; 0 when hidden.
        var trafficLightsMaxX: CGFloat
        var fullScreen: Bool
    }

    func applyWindowChrome(style: UIStyle) {
        if style.unifiedTitlebar {
            if window.toolbar == nil {
                // An empty toolbar gives the tall macOS 26 title bar with the window buttons
                // centered in it, like Safari. It draws nothing because the title bar is transparent.
                let tb = NSToolbar(identifier: "ArcLiteMain")
                tb.displayMode = .iconOnly
                tb.allowsUserCustomization = false
                window.toolbar = tb
            }
            window.toolbarStyle = .unified
        } else {
            window.toolbar = nil
            window.toolbarStyle = .automatic
        }
        window.titlebarSeparatorStyle = .none
    }

    func windowChromeMetrics() -> ChromeMetrics {
        let fullScreen = window.styleMask.contains(.fullScreen)
        var h = window.frame.height - window.contentLayoutRect.height
        if fullScreen || h <= 0 { h = window.toolbar == nil ? 28 : 52 }
        var maxX: CGFloat = 0
        if !fullScreen, let zoom = window.standardWindowButton(.zoomButton), let sv = zoom.superview {
            maxX = sv.convert(zoom.frame, to: nil).maxX
        }
        return ChromeMetrics(titlebarHeight: h.rounded(), trafficLightsMaxX: maxX, fullScreen: fullScreen)
    }
}
