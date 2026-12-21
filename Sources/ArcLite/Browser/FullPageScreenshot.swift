import AppKit
import WebKit

enum FullPageScreenshot {
    // WKSnapshotConfiguration uses view coordinates, including when scrolled.
    static func rect(viewport: CGSize, height: CGFloat, scrollY: CGFloat, zoom: CGFloat) -> CGRect {
        CGRect(x: 0, y: -scrollY * zoom, width: viewport.width,
               height: max(viewport.height, ceil(height * zoom)))
    }

    static func save(_ png: Data, in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent("Screenshot-\(UUID().uuidString).png")
        try png.write(to: url, options: .withoutOverwriting)
        return url
    }
}

extension BrowserController {
    func captureFullPage(_ view: WKWebView) {
        let copy = NSEvent.modifierFlags.contains(.option)
        Task { @MainActor [weak window = current] in
            do {
                let metrics: Any = try await withCheckedThrowingContinuation { continuation in
                    view.evaluateJavaScript(
                        "[document.scrollingElement.scrollHeight, window.scrollY]",
                        in: nil, in: .defaultClient) { continuation.resume(with: $0) }
                }
                guard let values = metrics as? [NSNumber], values.count == 2 else {
                    throw CocoaError(.coderInvalidValue)
                }
                let config = WKSnapshotConfiguration()
                config.rect = FullPageScreenshot.rect(viewport: view.bounds.size,
                    height: values[0].doubleValue, scrollY: values[1].doubleValue, zoom: view.pageZoom)
                // Bound the uncompressed bitmap on very tall pages and Retina displays.
                let scale = view.window?.backingScaleFactor ?? 2
                guard !config.rect.isEmpty,
                      config.rect.width * config.rect.height * scale * scale <= 64_000_000 else {
                    window?.showNotice("Page is too large for a screenshot.")
                    return
                }
                let image = try await view.takeSnapshot(configuration: config)
                guard let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                let png = try await Task.detached {
                    guard let data = NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:])
                    else { throw CocoaError(.fileWriteUnknown) }
                    return data
                }.value
                if copy {
                    let board = NSPasteboard.general
                    board.clearContents()
                    guard board.setData(png, forType: .png) else { throw CocoaError(.fileWriteUnknown) }
                    window?.showNotice("Screenshot copied")
                } else {
                    let url = try await Task.detached {
                        try FullPageScreenshot.save(png, in: .downloadsDirectory)
                    }.value
                    window?.showNotice("Saved \(url.lastPathComponent) to Downloads")
                }
            } catch {
                window?.showNotice("Screenshot failed. \(error.localizedDescription)")
            }
        }
    }
}
