import Foundation

/// `ArcLite --mcp`: a Model Context Protocol server on stdin/stdout that forwards tool calls to the
/// running ArcLite's remote control. Claude Code, Codex and other MCP clients start it themselves.
enum MCPBridge {
    struct Tool { let name: String; let method: String; let description: String; let properties: [String: Any]; let required: [String] }

    static let tabParam: [String: Any] = ["type": "string", "description": "Tab id from arclite_tabs. Leave out for the active tab."]
    static let frameParam: [String: Any] = ["type": "string", "description": "Frame prefix from arclite_snapshot (like f1) when using selector or text inside an embedded frame. Refs already include it."]
    static let realParam: [String: Any] = ["type": "boolean", "description": "true (default): real mouse and keyboard events, which sites treat as you. false: simulated page events, for elements that are covered or off screen."]

    static let tools: [Tool] = [
        Tool(name: "arclite_tabs", method: "tabs", description: "List open tabs in ArcLite (id, title, url, Space, pinned, active).",
             properties: ["space": ["type": "string", "description": "Only this Space"]], required: []),
        Tool(name: "arclite_spaces", method: "spaces", description: "List ArcLite's Spaces.", properties: [:], required: []),
        Tool(name: "arclite_open", method: "open", description: "Open a URL in a new tab and bring it to the front. Waits for the page to load.",
             properties: ["url": ["type": "string"], "space": ["type": "string", "description": "Space name; default the current one"]], required: ["url"]),
        Tool(name: "arclite_navigate", method: "navigate", description: "Load a URL in an existing tab.",
             properties: ["url": ["type": "string"], "tab": tabParam], required: ["url"]),
        Tool(name: "arclite_back", method: "back", description: "Go back in a tab.", properties: ["tab": tabParam], required: []),
        Tool(name: "arclite_forward", method: "forward", description: "Go forward in a tab.", properties: ["tab": tabParam], required: []),
        Tool(name: "arclite_reload", method: "reload", description: "Reload a tab.", properties: ["tab": tabParam], required: []),
        Tool(name: "arclite_select", method: "select", description: "Bring a tab to the front.", properties: ["tab": tabParam], required: ["tab"]),
        Tool(name: "arclite_close", method: "close", description: "Close a tab (pinned tabs are unloaded, not removed).",
             properties: ["tab": tabParam], required: ["tab"]),
        Tool(name: "arclite_snapshot", method: "snapshot",
             description: "List the page's visible links, buttons and fields, each with a ref to use in arclite_click and arclite_fill. Take a new one after the page changes.",
             properties: ["tab": tabParam, "limit": ["type": "number", "description": "Most elements to list (default 250)"]], required: []),
        Tool(name: "arclite_text", method: "text", description: "The page's visible text.",
             properties: ["tab": tabParam, "frame": frameParam, "max": ["type": "number", "description": "Most characters (default 20000)"]], required: []),
        Tool(name: "arclite_click", method: "click", description: "Click an element by ref (from arclite_snapshot), CSS selector or visible text.",
             properties: ["tab": tabParam, "ref": ["type": "string"], "selector": ["type": "string"], "text": ["type": "string"],
                          "frame": frameParam, "real": realParam], required: []),
        Tool(name: "arclite_fill", method: "fill",
             description: "Type into a field (or choose a select option, or check a box with \"true\") by ref or CSS selector. submit: true submits its form.",
             properties: ["tab": tabParam, "ref": ["type": "string"], "selector": ["type": "string"], "value": ["type": "string"],
                          "submit": ["type": "boolean"], "frame": frameParam, "real": realParam], required: ["value"]),
        Tool(name: "arclite_type", method: "type", description: "Type text into whatever has focus, as real key presses.",
             properties: ["tab": tabParam, "text": ["type": "string"]], required: ["text"]),
        Tool(name: "arclite_dialog", method: "dialog",
             description: "See or answer a page dialog (alert, confirm, prompt, leave-page). Without action it reports whether one is open.",
             properties: ["tab": tabParam, "action": ["type": "string", "enum": ["accept", "dismiss"]],
                          "text": ["type": "string", "description": "Answer for a prompt"]], required: []),
        Tool(name: "arclite_upload", method: "upload",
             description: "Attach files to a file input (or the button that opens its picker). Files must be in the user's upload folder (remote-control-upload-folder, default ~/Downloads/ArcLite Uploads); give names relative to it.",
             properties: ["tab": tabParam, "ref": ["type": "string"], "selector": ["type": "string"], "text": ["type": "string"], "frame": frameParam,
                          "files": ["type": "array", "items": ["type": "string"]]], required: ["files"]),
        Tool(name: "arclite_frames", method: "frames", description: "List the page's embedded frames that tools can reach.",
             properties: ["tab": tabParam], required: []),
        Tool(name: "arclite_hover", method: "hover", description: "Move the pointer over an element by ref, selector or text.",
             properties: ["tab": tabParam, "ref": ["type": "string"], "selector": ["type": "string"], "text": ["type": "string"],
                          "frame": frameParam, "real": realParam], required: []),
        Tool(name: "arclite_press", method: "press", description: "Press a key in the focused element: Enter, Tab, Escape, ArrowDown, a character, or with modifiers like Shift+Tab. Command shortcuts are refused except Meta+a.",
             properties: ["tab": tabParam, "key": ["type": "string"], "real": realParam], required: ["key"]),
        Tool(name: "arclite_wait", method: "wait", description: "Wait for a CSS selector or text to appear, or for loading to finish. Up to 30 seconds.",
             properties: ["tab": tabParam, "selector": ["type": "string"], "text": ["type": "string"], "frame": frameParam,
                          "timeout": ["type": "number", "description": "Seconds (default 10)"]],
             required: []),
        Tool(name: "arclite_eval", method: "eval",
             description: "Run JavaScript in the page and return the result as JSON. Give an expression, or a function body that uses return. Runs isolated from the page's own scripts unless world is \"page\". Refused on pages with password or card fields.",
             properties: ["tab": tabParam, "script": ["type": "string"], "frame": frameParam, "world": ["type": "string", "enum": ["isolated", "page"]]], required: ["script"]),
        Tool(name: "arclite_screenshot", method: "screenshot", description: "Screenshot of the visible part of a tab.",
             properties: ["tab": tabParam, "width": ["type": "number", "description": "Pixels wide, 320 to 1600 (default 1280)"]], required: []),
    ]

    static func run() -> Int32 {
        while let line = readLine(strippingNewline: true) {
            guard let data = line.data(using: .utf8), !line.isEmpty,
                  let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            guard let id = msg["id"] else { continue } // notifications need no answer
            let method = msg["method"] as? String ?? ""
            let params = msg["params"] as? [String: Any] ?? [:]
            switch method {
            case "initialize":
                reply(id, ["protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                           "capabilities": ["tools": [:]],
                           "serverInfo": ["name": "arclite", "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"],
                           "instructions": "Controls the user's own ArcLite browser, signed in to their accounts. Use arclite_snapshot to find elements (including inside embedded frames), then arclite_click / arclite_fill by ref. If an action reports a dialog, answer it with arclite_dialog. Some Spaces and sites may be off limits; that is the user's choice, don't try to get around it. Don't submit purchases, posts, messages or account changes unless the user asked for that."])
            case "ping":
                reply(id, [:])
            case "tools/list":
                reply(id, ["tools": tools.map { t in
                    ["name": t.name, "description": t.description,
                     "inputSchema": ["type": "object", "properties": t.properties, "required": t.required]] as [String: Any]
                }])
            case "tools/call":
                let name = params["name"] as? String ?? ""
                guard let tool = tools.first(where: { $0.name == name }) else { fail(id, -32602, "unknown tool \(name)"); continue }
                reply(id, call(tool, params["arguments"] as? [String: Any] ?? [:]))
            default:
                fail(id, -32601, "method not found: \(method)")
            }
        }
        return 0
    }

    private static func call(_ tool: Tool, _ args: [String: Any]) -> [String: Any] {
        func text(_ s: String, error: Bool = false) -> [String: Any] { ["content": [["type": "text", "text": s]], "isError": error] }
        guard let d = try? Data(contentsOf: RemoteControlFile.url),
              let info = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let port = info["port"] as? Int, let token = info["token"] as? String else {
            return text("ArcLite's remote control is off or ArcLite isn't running. Turn it on with remote-control = true in \(ConfigManager.configFile.path), or Settings in the command bar.", error: true)
        }
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/rpc")!, timeoutInterval: 60)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["method": tool.method, "params": args])
        let done = DispatchSemaphore(value: 0)
        var result: [String: Any] = text("no answer from ArcLite", error: true)
        URLSession.shared.dataTask(with: req) { data, _, error in
            defer { done.signal() }
            if let error { result = text("Couldn't reach ArcLite (\(error.localizedDescription)). Is it running with remote-control on?", error: true); return }
            guard let data, let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            if let e = body["error"] as? String { result = text(e, error: true); return }
            let r = body["result"] ?? NSNull()
            if tool.method == "screenshot", let img = r as? [String: Any], let b64 = img["data"] as? String {
                result = ["content": [["type": "image", "data": b64, "mimeType": img["mimeType"] as? String ?? "image/png"]]]
            } else if let s = r as? String {
                result = text(s)
            } else if let j = try? JSONSerialization.data(withJSONObject: r, options: [.fragmentsAllowed, .prettyPrinted, .withoutEscapingSlashes]) {
                result = text(String(decoding: j, as: UTF8.self))
            }
        }.resume()
        done.wait()
        return result
    }

    private static func write(_ obj: [String: Any]) {
        guard var d = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
        d.append(0x0A)
        FileHandle.standardOutput.write(d)
    }
    private static func reply(_ id: Any, _ result: Any) { write(["jsonrpc": "2.0", "id": id, "result": result]) }
    private static func fail(_ id: Any, _ code: Int, _ message: String) {
        write(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }
}
