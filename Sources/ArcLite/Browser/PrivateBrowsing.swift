import Foundation

/// Private windows: what they are and what they never write to disk. Pure, so it is unit tested.
/// The window itself lives in PrivateWindow.swift.
enum PrivateBrowsing {
    /// The Space a Private window shows (never saved, never in the config or the Space switcher).
    static let spec = SpaceSpec(name: "Private", colorHex: nil, icon: "lock")

    /// Browsing history (and title updates) are not recorded for pages in a Private window.
    static func recordsHistory(isPrivate: Bool) -> Bool { !isPrivate }
    /// The on-device page index (full text and saved reader copies) skips Private windows.
    static func indexesPages(isPrivate: Bool) -> Bool { !isPrivate }
    /// Private tabs, their Space and the window are left out of state.json.
    static func savesSession(isPrivate: Bool) -> Bool { !isPrivate }
    /// Closed private tabs are not kept in the archive or Reopen Closed Tab.
    static func archivesClosedTab(isPrivate: Bool) -> Bool { !isPrivate }
    /// Closed private windows are not kept for Reopen Closed Window.
    static func remembersClosedWindow(isPrivate: Bool) -> Bool { !isPrivate }
}
