import AppKit

extension Space {
    func todayToArchive(in archive: ArchiveStore) -> [Tab] {
        guard !archive.saveBlocked else { return [] }
        return today.filter { !$0.pinned && $0.url.map(archive.accepts) == true }
    }
}

extension BrowserController {
    func clearToday() {
        let space = activeSpace
        guard !space.today.isEmpty else { showNotice("Today is empty"); return }
        // A Private window's tabs are only closed: nothing goes to the archive.
        if space.isPrivate {
            if space.today.contains(where: { !$0.dirtyFrames.isEmpty }) {
                let alert = NSAlert()
                alert.messageText = "Close all tabs in this Private window?"
                alert.informativeText = "Some tabs contain unsent text that may be lost."
                alert.addButton(withTitle: "Keep Editing")
                alert.addButton(withTitle: "Close Tabs")
                guard alert.runModal() == .alertSecondButtonReturn, space === activeSpace else { return }
            }
            finishClearingToday(space.today, in: space)
            showNotice("Private tabs closed")
            return
        }
        let tabs = space.todayToArchive(in: archive)
        guard !tabs.isEmpty else { showNotice("No Today tabs can be archived"); return }
        if tabs.contains(where: { !$0.dirtyFrames.isEmpty }) {
            let alert = NSAlert()
            alert.messageText = "Clear Today in \(space.spec.name)?"
            alert.informativeText = "Some tabs contain unsent text that may be lost."
            alert.addButton(withTitle: "Keep Editing")
            alert.addButton(withTitle: "Clear Today")
            guard alert.runModal() == .alertSecondButtonReturn,
                  space === activeSpace,
                  space.todayToArchive(in: archive).map(\.id) == tabs.map(\.id) else { return }
        }
        finishClearingToday(tabs, in: space)
        showNotice(space.today.isEmpty ? "Today cleared" : "Some tabs couldn’t be archived and stayed open")
    }
}
