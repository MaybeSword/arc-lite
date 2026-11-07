import XCTest
import JavaScriptCore
@testable import ArcLite

final class UserCSSTests: XCTestCase {
    // MARK: Matching

    func testExactAndSubdomainMatch() {
        XCTAssertTrue(UserCSS.matches(host: "example.com", domain: "example.com"))
        XCTAssertTrue(UserCSS.matches(host: "www.example.com", domain: "example.com"))
        XCTAssertTrue(UserCSS.matches(host: "a.b.example.com", domain: "example.com"))
    }

    func testNoPartialOrSuffixMatch() {
        XCTAssertFalse(UserCSS.matches(host: "notexample.com", domain: "example.com"))
        XCTAssertFalse(UserCSS.matches(host: "example.com.evil.net", domain: "example.com"))
        XCTAssertFalse(UserCSS.matches(host: "example.org", domain: "example.com"))
        XCTAssertFalse(UserCSS.matches(host: "com", domain: "example.com"))
        XCTAssertFalse(UserCSS.matches(host: "", domain: "example.com"))
        XCTAssertFalse(UserCSS.matches(host: "example.com", domain: ""))
    }

    func testCaseInsensitive() {
        XCTAssertTrue(UserCSS.matches(host: "WWW.Example.COM", domain: "example.com"))
        XCTAssertTrue(UserCSS.matches(host: "example.com", domain: "EXAMPLE.Com"))
    }

    func testLeadingWwwInDomainIgnored() {
        XCTAssertTrue(UserCSS.matches(host: "example.com", domain: "www.example.com"))
        XCTAssertTrue(UserCSS.matches(host: "mail.example.com", domain: "www.example.com"))
        XCTAssertEqual(UserCSS.normalizeDomain("www."), "www")
        XCTAssertEqual(UserCSS.normalizeDomain("www.com"), "com")
    }

    func testDomainNormalization() {
        XCTAssertEqual(UserCSS.normalizeDomain(" https://Example.com:8080/path?q#x "), "example.com")
        XCTAssertEqual(UserCSS.normalizeDomain("*.example.com"), "example.com")
        XCTAssertEqual(UserCSS.normalizeDomain(".example.com."), "example.com")
        XCTAssertTrue(UserCSS.matches(host: "example.com.", domain: "example.com"))
    }

    func testCSSForHostCombinesInOrder() {
        let p = UserCSS.Payload(all: "a{}", sites: [("example.com", "b{}"), ("other.com", "c{}"), ("www.example.com", "d{}")])
        XCTAssertEqual(UserCSS.css(for: "x.example.com", in: p), "a{}\nb{}\nd{}")
        XCTAssertEqual(UserCSS.css(for: "other.com", in: p), "a{}\nc{}")
        XCTAssertEqual(UserCSS.css(for: "nope.net", in: p), "a{}")
        let noAll = UserCSS.Payload(all: "", sites: [("example.com", "b{}")])
        XCTAssertEqual(UserCSS.css(for: "example.com", in: noAll), "b{}")
    }

    // MARK: Paths

    func testPathResolution() {
        let base = URL(fileURLWithPath: "/tmp/cfg")
        XCTAssertEqual(UserCSS.resolve("~/x.css", base: base)?.path, NSHomeDirectory() + "/x.css")
        XCTAssertEqual(UserCSS.resolve("styles/x.css", base: base)?.path, "/tmp/cfg/styles/x.css")
        XCTAssertEqual(UserCSS.resolve("../x.css", base: base)?.path, "/tmp/x.css")
        XCTAssertEqual(UserCSS.resolve("/abs/x.css", base: base)?.path, "/abs/x.css")
        XCTAssertEqual(UserCSS.resolve("  x.css  ", base: base)?.path, "/tmp/cfg/x.css")
        XCTAssertNil(UserCSS.resolve("", base: base))
        XCTAssertNil(UserCSS.resolve("   ", base: base))
    }

    func testSiteParsing() {
        let base = URL(fileURLWithPath: "/tmp/cfg")
        XCTAssertEqual(UserCSS.site("www.Example.com, gh.css", base: base),
                       UserCSS.Site(domain: "example.com", file: URL(fileURLWithPath: "/tmp/cfg/gh.css")))
        XCTAssertEqual(UserCSS.site("a.com,dir/with,comma.css", base: base)?.file.path, "/tmp/cfg/dir/with,comma.css")
        XCTAssertNil(UserCSS.site("example.com", base: base))
        XCTAssertNil(UserCSS.site(",x.css", base: base))
        XCTAssertNil(UserCSS.site("a.com,", base: base))
    }

    func testMissingFileIsReportedAndEmpty() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("arclite-css-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let good = dir.appendingPathComponent("a.css")
        try "body{}".write(to: good, atomically: true, encoding: .utf8)
        let missing = dir.appendingPathComponent("missing.css")
        let (p, failures) = UserCSS.load(all: good, sites: [.init(domain: "x.com", file: missing)])
        XCTAssertEqual(p.all, "body{}")
        XCTAssertEqual(p.sites.first?.css, "")
        XCTAssertEqual(failures, [missing])
    }

    func testWatchKeyIgnoresTmpSymlinkEvenForMissingFiles() {
        XCTAssertEqual(UserCSSInjector.watchKey("/tmp/nope-\(UUID().uuidString).css").hasPrefix("/private/tmp/"), true)
        let name = "gone-\(UUID().uuidString).css"
        XCTAssertEqual(UserCSSInjector.watchKey("/tmp/" + name), UserCSSInjector.watchKey("/private/tmp/" + name))
    }

    // MARK: Escaping (proved by evaluating the JS)

    static let nasty: [String] = [
        "",
        "html { outline: 6px solid red !important }",
        "a::before { content: \"\\\"q\\\" 'single' \\\\ back\" }",
        "</script><script>alert(1)</script><!-- -->",
        "line1\nline2\r\nline3\ttab",
        "nul:\u{0}:end",
        "sep:\u{2028}:\u{2029}:end",
        "ctrl:\u{1}\u{1f}\u{7f}\u{85}:end",
        "unicode: é 漢字 \u{1F3A8} \u{1F468}\u{200D}\u{1F469}",
        "${template} `backtick` \\u0041 \\x41",
        "*/ */ /* end comment",
    ]

    private func eval(_ js: String) -> JSValue? {
        let ctx = JSContext()!
        var error: String?
        ctx.exceptionHandler = { _, e in error = e?.toString() }
        let v = ctx.evaluateScript(js)
        XCTAssertNil(error, "JS threw for: \(js.prefix(200))")
        return v
    }

    func testJSStringRoundTrips() {
        for css in Self.nasty {
            let lit = UserCSS.jsString(css)
            XCTAssertFalse(lit.contains("</"), "unescaped </ in \(lit)")
            XCTAssertFalse(lit.unicodeScalars.contains { $0.value < 0x20 || $0 == "\u{2028}" || $0 == "\u{2029}" })
            XCTAssertEqual(eval("(" + lit + ")")?.toString(), css)
        }
    }

    func testSelectorJSMatchesSwift() {
        for css in Self.nasty {
            let p = UserCSS.Payload(all: css, sites: [("Example.com", css + "/*site*/"), ("www.other.org", "o{}"), ("empty.net", "")])
            let fn = UserCSS.selectorJS(p)
            for host in ["example.com", "WWW.EXAMPLE.COM", "a.example.com", "notexample.com", "other.org", "x.other.org", "empty.net", "", "example.com."] {
                let hostLit = UserCSS.jsString(host)
                XCTAssertEqual(eval("(\(fn))(\(hostLit))")?.toString(), UserCSS.css(for: host, in: p), "host \(host)")
            }
        }
    }

    func testFullScriptParsesAndInsertsStyle() {
        let css = Self.nasty.joined(separator: "\n")
        let p = UserCSS.Payload(all: css, sites: [("example.com", "b{}")])
        let script = UserCSS.script(p)
        XCTAssertTrue(script.hasPrefix(UserCSS.marker))
        // A tiny fake DOM, enough for the script to run.
        let dom = """
        var styles={};var location={hostname:'www.example.com'};
        var document={documentElement:{appendChild:function(e){styles[e.id]=e;}},head:null,
          getElementById:function(id){return styles[id]||null;},
          createElement:function(){return {id:'',textContent:'',remove:function(){delete styles[this.id];}};},
          addEventListener:function(){}};
        """
        let ctx = JSContext()!
        var error: String?
        ctx.exceptionHandler = { _, e in error = e?.toString() }
        ctx.evaluateScript(dom)
        ctx.evaluateScript(script)
        XCTAssertNil(error)
        XCTAssertEqual(ctx.evaluateScript("styles['arclite-user-css'].textContent")?.toString(), css + "\nb{}")
        // Empty CSS removes the element (turning CSS off applies live).
        ctx.evaluateScript(UserCSS.script(UserCSS.Payload()))
        XCTAssertNil(error)
        XCTAssertTrue(ctx.evaluateScript("styles['arclite-user-css']===undefined")?.toBool() ?? false)
    }
}
