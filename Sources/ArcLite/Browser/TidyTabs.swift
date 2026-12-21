import AppKit
import NaturalLanguage

private struct TopicPage: Hashable {
    let id: UUID
    let title: String
    let host: String

    init?(_ tab: Tab) {
        guard !tab.pinned, let host = tab.url?.host, !host.isEmpty else { return nil }
        self.host = host
        id = tab.id
        title = tab.title.components(separatedBy: .newlines).joined(separator: " ")
    }
}

extension BrowserController {
    func tidyTabs() {
        let space = activeSpace
        guard !space.isPrivate else { return }
        let pages = space.today.reversed().compactMap(TopicPage.init)
        guard pages.count > 1 else { showNotice("Open at least two Today pages to tidy"); return }
        let parent = window
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let model = NLEmbedding.sentenceEmbedding(for: .english)
            let groups = TabTopics.groups(pages.map { model?.vector(for: "\($0.title) \($0.host)") })
            let available = model != nil
            DispatchQueue.main.async {
                guard let self, self.current != nil, self.window === parent,
                      self.activeSpace === space, parent.attachedSheet == nil else { return }
                guard available else { self.showNotice("English sentence embeddings unavailable"); return }
                guard !groups.isEmpty else { self.showNotice("No related Today tabs found"); return }
                self.reviewTopics(groups.map { $0.map { pages[$0] } }, in: space)
            }
        }
    }

    private func reviewTopics(_ groups: [[TopicPage]], in space: Space) {
        let names = groups.map { TabTopics.name($0.map(\.title), host: $0[0].host) }
        let alert = NSAlert()
        alert.messageText = "Tidy Tabs in \(space.spec.name)?"
        alert.informativeText = "These tabs will be pinned in new folders. Other tabs will stay in Today."
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 380, height: 230)
        let preview = scroll.documentView as? NSTextView
        preview?.isEditable = false
        preview?.font = .systemFont(ofSize: 13)
        preview?.string = zip(names, groups).map { name, pages in
            ([name] + pages.map { "  • " + ($0.title.isEmpty ? $0.host : $0.title) }).joined(separator: "\n")
        }.joined(separator: "\n\n")
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Create Folders")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self, self.current != nil,
                  self.activeSpace === space else { return }
            let live = Set(space.today.compactMap(TopicPage.init))
            guard groups.joined().allSatisfy(live.contains) else {
                self.showNotice("Tabs changed. Run Tidy Tabs again.")
                return
            }
            for (name, pages) in zip(names, groups) {
                let folder = space.newFolder(named: space.unusedFolderName(base: name))
                for page in pages {
                    space.move(page.id, to: .pinned(folder: folder.id, index: folder.items.count))
                }
            }
            self.rebuildSidebars()
            self.scheduleSave()
        }
    }
}
