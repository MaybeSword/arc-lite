import AppKit
import Network
import WebKit

// Lets scripts and coding agents (Claude Code, Codex) drive ArcLite, like Playwright drives its own
// browsers. Off unless `remote-control = true`.
//
// Safety:
// - It listens on 127.0.0.1 only, so nothing else on the network can reach it.
// - Every request needs a random token. The token changes at each start and is written, with the
//   port, to remote-control.json next to the config, readable only by this Mac user.
// - Requests that carry an Origin header (any web page) or a Host other than 127.0.0.1/localhost
//   are refused, so a page in any browser can't reach it, even by DNS rebinding.
// - It opens only http, https and about: pages, never local files. Uploads come only from one folder.
// - remote-control-space limits it to some Spaces; remote-control-block keeps sites out of reach.
// - While an agent works, the window gets an orange outline; View > Stop Remote Control turns it off.
//
// Anything holding the token can act as you on every site you're signed in to. Only turn it on
// when you use it.

/// One JSON request, `{"method": "...", "params": {...}}`, POSTed to /rpc.
struct RemoteRequest: Decodable {
    let method: String
    let params: [String: JSONValue]?
}

/// Minimal JSON value for request parameters.
enum JSONValue: Decodable, Equatable {
    case string(String), number(Double), bool(Bool), null, array([JSONValue]), object([String: JSONValue])

    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let n = try? c.decode(Double.self) { self = .number(n) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let a = try? c.decode([JSONValue].self) { self = .array(a) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    var string: String? {
        switch self {
        case .string(let s): return s
        case .number(let n): return n == n.rounded() ? String(Int(n)) : String(n)
        default: return nil
        }
    }
    var number: Double? { if case .number(let n) = self { return n }; return string.flatMap(Double.init) }
    var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
}

struct RemoteError: Error { let message: String; init(_ m: String) { message = m } }

/// The parts of the HTTP layer that are pure, so they are unit tested.
enum RemoteHTTP {
    struct Request { var method: String; var path: String; var headers: [String: String]; var body: Data }

    /// Parses one HTTP/1.1 request. nil means more bytes are needed; throws if it can never be valid.
    static func parse(_ data: Data, maxBody: Int = 1 << 20) throws -> Request? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else {
            if data.count > 16 << 10 { throw RemoteError("headers too large") }
            return nil
        }
        guard let head = String(data: data[..<end.lowerBound], encoding: .utf8) else { throw RemoteError("bad headers") }
        var lines = head.components(separatedBy: "\r\n")
        let start = lines.removeFirst().split(separator: " ")
        guard start.count == 3 else { throw RemoteError("bad request line") }
        var headers: [String: String] = [:]
        for l in lines {
            guard let i = l.firstIndex(of: ":") else { continue }
            headers[l[..<i].trimmingCharacters(in: .whitespaces).lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? -1
        guard length >= 0, length <= maxBody else { throw RemoteError("body too large") }
        let bodyStart = end.upperBound
        guard data.count - bodyStart >= length else { return nil }
        return Request(method: String(start[0]), path: String(start[1]), headers: headers,
                       body: data.subdata(in: bodyStart..<(bodyStart + length)))
    }

    /// Why a request is refused, or nil to accept it.
    static func refusal(_ r: Request, token: String, port: UInt16) -> (Int, String)? {
        if r.headers["origin"] != nil { return (403, "requests from web pages are refused") }
        let hosts = ["127.0.0.1:\(port)", "localhost:\(port)"]
        guard let host = r.headers["host"]?.lowercased(), hosts.contains(host) else { return (403, "bad Host header") }
        guard r.method == "POST", r.path == "/rpc" else { return (404, "POST /rpc") }
        let given = Array((r.headers["authorization"] ?? "").utf8), want = Array("Bearer \(token)".utf8)
        var diff = given.count == want.count ? 0 : 1
        for (a, b) in zip(given, want) { diff |= Int(a ^ b) }
        return diff == 0 ? nil : (401, "wrong or missing token")
    }

    static func response(_ status: Int, _ json: Any) -> Data {
        let body = (try? JSONSerialization.data(withJSONObject: json, options: [.fragmentsAllowed])) ?? Data("null".utf8)
        let reason = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found"][status] ?? "Error"
        var d = Data("HTTP/1.1 \(status) \(reason)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        d.append(body)
        return d
    }

    /// http, https and about: only; a bare host gets https.
    static func pageURL(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let withScheme = t.contains("://") || t.hasPrefix("about:") ? t : "https://" + t
        guard let u = URL(string: withScheme), let s = u.scheme?.lowercased(), ["http", "https", "about"].contains(s) else { return nil }
        if s != "about" && (u.host ?? "").isEmpty { return nil }
        return u
    }
}

/// Where the running app tells clients its port and token.
enum RemoteControlFile {
    static var url: URL { ConfigManager.configFile.deletingLastPathComponent().appendingPathComponent("remote-control.json") }

    static func write(port: UInt16, token: String) {
        let json = try? JSONSerialization.data(withJSONObject: ["port": Int(port), "token": token, "pid": Int(getpid())])
        let fm = FileManager.default
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        fm.createFile(atPath: url.path, contents: json, attributes: [.posixPermissions: 0o600])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func remove() { try? FileManager.default.removeItem(at: url) }
}

@MainActor
final class RemoteControl {
    static let shared = RemoteControl()
    weak var browser: BrowserController?
    private var listener: NWListener?
    private var token = ""
    private var port: UInt16 = 0

    func update(enabled: Bool, port wanted: Int) {
        if !enabled { stop(); return }
        if listener != nil && Int(port) == wanted { return }
        stop()
        start(port: UInt16(clamping: max(1024, min(65535, wanted))))
    }

    private func start(port p: UInt16) {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return }
        token = bytes.map { String(format: "%02x", $0) }.joined()
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: p)!)
        params.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: params) else {
            Log.write("remote control: can't listen on 127.0.0.1:\(p)")
            browser?.showNotice("Remote control couldn’t start: port \(p) is in use. Set remote-control-port.")
            return
        }
        l.newConnectionHandler = { [weak self] c in MainActor.assumeIsolated { self?.accept(c) } }
        l.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self else { return }
                if case .ready = state {
                    self.port = p
                    RemoteControlFile.write(port: p, token: self.token)
                    Log.write("remote control: on, 127.0.0.1:\(p)")
                } else if case .failed(let e) = state {
                    Log.write("remote control: stopped: \(e)")
                    self.browser?.showNotice("Remote control stopped: \(e.localizedDescription)")
                    self.stop()
                }
            }
        }
        listener = l
        l.start(queue: .main)
    }

    func stop() {
        browser?.clearRemoteIndicators()
        guard let l = listener else { return }
        l.cancel()
        listener = nil
        token = ""
        RemoteControlFile.remove()
        Log.write("remote control: off")
    }

    private func accept(_ c: NWConnection) {
        c.start(queue: .main)
        receive(c, Data())
        // A client that never finishes its request is dropped.
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { c.cancel() }
    }

    private func receive(_ c: NWConnection, _ buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                var buf = buffer
                if let data { buf.append(data) }
                do {
                    if let req = try RemoteHTTP.parse(buf) { self.handle(req, on: c); return }
                } catch { self.send(c, 400, ["error": (error as? RemoteError)?.message ?? "bad request"]); return }
                if done || error != nil { c.cancel() } else { self.receive(c, buf) }
            }
        }
    }

    private func send(_ c: NWConnection, _ status: Int, _ json: Any) {
        c.send(content: RemoteHTTP.response(status, json), completion: .contentProcessed { _ in c.cancel() })
    }

    private func handle(_ r: RemoteHTTP.Request, on c: NWConnection) {
        if let (status, why) = RemoteHTTP.refusal(r, token: token, port: port) {
            Log.write("remote control: refused (\(why))")
            send(c, status, ["error": why]); return
        }
        guard let req = try? JSONDecoder().decode(RemoteRequest.self, from: r.body) else {
            send(c, 400, ["error": "body must be {\"method\": ..., \"params\": {...}}"]); return
        }
        guard let browser else { send(c, 400, ["error": "no browser window"]); return }
        Log.write("remote control: \(req.method)")
        Task { @MainActor in
            do { self.send(c, 200, ["result": try await browser.remote(req.method, req.params ?? [:])]) }
            catch let d as RemoteDialogOpened { self.send(c, 200, ["error": "a \(d.kind) dialog opened: “\(d.message)”. Answer it with arclite_dialog."]) }
            catch { self.send(c, 200, ["error": (error as? RemoteError)?.message ?? error.localizedDescription]) }
        }
    }
}

