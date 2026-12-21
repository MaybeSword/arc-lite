import SwiftUI
import WebKit

final class DownloadList: ObservableObject {
    struct Transfer: Identifiable {
        let download: WKDownload
        let file: URL
        let start = Date()
        var id: ObjectIdentifier { ObjectIdentifier(download) }
    }
    @Published private(set) var active: [Transfer] = []
    @Published private(set) var finished: [URL] = []
    private var panel: NSWindow?
    private let file: URL
    private var privateDownloads: Set<ObjectIdentifier> = []

    init(file: URL = SavedState.directory.appendingPathComponent("downloads.json")) {
        self.file = file
        if let data = try? Data(contentsOf: file), let urls = try? JSONDecoder().decode([URL].self, from: data) {
            finished = Array(urls.filter { $0.isFileURL }.prefix(100))
        }
    }

    func show() {
        if panel == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: DownloadsView(list: self)))
            window.title = "Downloads"
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 480, height: 350))
            window.center()
            panel = window
        }
        panel?.makeKeyAndOrderFront(nil)
    }

    func start(_ download: WKDownload, file: URL, isPrivate: Bool = false) {
        active.insert(Transfer(download: download, file: file), at: 0)
        if isPrivate { privateDownloads.insert(ObjectIdentifier(download)) }
        NSApp.dockTile.badgeLabel = String(active.count)
    }

    func remove(_ download: WKDownload) {
        active.removeAll { $0.download === download }
        NSApp.dockTile.badgeLabel = active.isEmpty ? nil : String(active.count)
    }

    func finish(_ download: WKDownload, file: URL) {
        let isPrivate = privateDownloads.remove(ObjectIdentifier(download)) != nil
        remove(download)
        remember(file, isPrivate: isPrivate)
    }

    func remember(_ url: URL, isPrivate: Bool = false) {
        finished.removeAll { $0 == url }
        finished = [url] + finished.prefix(99)
        if PrivateBrowsing.savesDownloads(isPrivate: isPrivate) { save() }
    }

    func clear() {
        finished = []
        save()
    }

    private func save() {
        do { try JSONEncoder().encode(finished).write(to: file, options: .atomic) }
        catch { Log.write("Cannot save downloads list: \(error)") }
    }
}

private struct DownloadsView: View {
    @ObservedObject var list: DownloadList
    var body: some View {
        VStack {
            List {
                ForEach(list.active) { item in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(item.file.lastPathComponent).lineLimit(1)
                            TimelineView(.periodic(from: .now, by: 0.5)) { tick in
                                let progress = item.download.progress
                                let speed = Double(progress.completedUnitCount) / max(1, tick.date.timeIntervalSince(item.start))
                                ProgressView(value: progress.totalUnitCount > 0 ? progress.fractionCompleted : nil)
                                Text(ByteCountFormatter.string(fromByteCount: Int64(speed), countStyle: .file) + "/s")
                                    .foregroundStyle(.secondary).font(.caption)
                            }
                        }
                        Button("Cancel") {
                            item.download.cancel { _ in list.remove(item.download) }
                        }
                    }
                }
                ForEach(list.finished, id: \.self) { url in
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 24, height: 24)
                        Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    }.padding(.vertical, 4)
                }
            }
            .overlay {
                if list.active.isEmpty && list.finished.isEmpty {
                    ContentUnavailableView("No downloads", systemImage: "arrow.down.circle")
                }
            }
            HStack {
                Spacer()
                Button("Clear List") { list.clear() }.disabled(list.finished.isEmpty)
            }.padding([.horizontal, .bottom])
        }.frame(minWidth: 380, minHeight: 220)
    }
}
