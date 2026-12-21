import WebKit

extension TabLifecycle {
    /// Cache the last viewport while the page is alive. A frozen page may no longer
    /// answer JavaScript requests, and memory pressure needs synchronous teardown.
    struct Scroll {
        static let handler = "arcliteScroll"
        static let script = WKUserScript(source: """
        (() => {
          let timer;
          function report() {
            clearTimeout(timer);
            timer = undefined;
            window.webkit.messageHandlers.arcliteScroll.postMessage([scrollX, scrollY]);
          }
          addEventListener('scroll', () => { timer ??= setTimeout(report, 150); }, {passive:true});
          addEventListener('scrollend', report);
          document.addEventListener('visibilitychange', () => { if (document.hidden) report(); });
        })();
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .defaultClient)

        private var live: [Double]?
        private var saved: (url: URL, point: [Double])?

        mutating func didCommit() { live = nil }

        mutating func report(_ body: Any) {
            guard let point = body as? [Double], point.count == 2, point.allSatisfy(\.isFinite) else { return }
            live = point
        }

        mutating func unload(url: URL?) {
            if let url, let live, live != [0, 0] { saved = (url, live) }
            else { saved = nil }
            live = nil
        }

        mutating func take(for url: URL?) -> [Double]? {
            defer { saved = nil }
            guard let saved, saved.url == url else { return nil }
            return saved.point
        }

        @MainActor mutating func restore(in view: WKWebView) {
            guard let point = take(for: view.url), let url = view.url else { return }
            view.callAsyncJavaScript("""
                if (location.href === href && scrollX === 0 && scrollY === 0)
                  scrollTo({left:x, top:y, behavior:'instant'});
                """, arguments: ["href": url.absoluteString, "x": point[0], "y": point[1]],
                in: nil, in: .defaultClient, completionHandler: nil)
        }
    }
}
