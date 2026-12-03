import Foundation

/// Plain's tools for bots, as an MCP server on stdio (`Plain --mcp <bot id>`). Claude Code starts it for
/// each run. Every call is handed to the running Plain app through a folder (a request file in, a
/// response file out), because the app holds the calendar, mail, Things and the approval cards.
enum MCPBridge {
    static var requests: URL { folder("harness/requests") }
    static var responses: URL { folder("harness/responses") }

    private static func folder(_ path: String) -> URL {
        let d = PlainPaths.directory.appendingPathComponent(path, isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// `Plain --mcp hermes`: Hermes Agent using Plain as its Mac hands (calendar, Things, mail, WhatsApp,
    /// Teams, school, the planner). Bot-only tools are left out for it.
    static let hermesID = "hermes"
    /// The one app's own bots (Plain's): the engine's tools, built in.
    static let rakazoID = "rakazo"
    static let externalIDs: Set<String> = [hermesID, rakazoID]
    static func tools(for bot: String) -> [Tool] {
        switch bot {
        case hermesID:
            return tools.filter { !["approve", "send_to_bot", "save_skill", "create_routine"].contains($0.name) && !$0.name.hasPrefix("screen_") }
        case rakazoID:
            // Plain has its own memory, messages, routines, skills, bots and computers; drafts would land in
            // a window that isn't there.
            return tools.filter { !["approve", "send_to_bot", "save_skill", "create_routine", "remember", "message_user", "draft_email", "browser_tabs", "browser_open", "browser_read", "browser_do"].contains($0.name) && !$0.name.hasPrefix("screen_") }
        default:
            return tools
        }
    }

    /// Whether a tool only looks. Everything else asks the user first in Plain.
    static func readOnly(_ name: String) -> Bool {
        if let w = WrenTools.named(name) { return w.effect == .read }
        return ["today", "mail_waiting"].contains(name)
    }

    /// The tools Plain's bots get, for its Mac connector: harness/tools.json beside the request folder.
    static func writeManifest() {
        let list: [[String: Any]] = tools(for: rakazoID).map {
            ["name": $0.name, "description": $0.description, "inputSchema": $0.schema, "readOnly": readOnly($0.name)]
        }
        guard let d = try? JSONSerialization.data(withJSONObject: ["bot": rakazoID, "tools": list], options: [.prettyPrinted, .sortedKeys]) else { return }
        let url = PlainPaths.directory.appendingPathComponent("harness/tools.json")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: url, options: .atomic)
    }

    /// `key`: the caller's idempotency key for a change (Nod sends one per action). A request with a key
    /// that already ran gets the first answer back instead of running again.
    struct Request: Codable { var id: String; var bot: String; var tool: String; var args: String; var key: String? = nil }
    struct Response: Codable { var id: String; var text: String; var error: Bool; var image: String? }

    struct Tool { var name: String; var description: String; var schema: [String: Any] }

    static func obj(_ props: [String: Any], _ required: [String] = []) -> [String: Any] {
        ["type": "object", "properties": props, "required": required]
    }
    static let str: [String: Any] = ["type": "string"]

    /// Plain's own tools, then Wren's (calendar, plan, to-dos, alarms, mail, Teams, classes, the Mac…).
    static let tools: [Tool] = base + WrenTools.all.filter { w in !base.contains { $0.name == w.name } }.map {
        Tool(name: $0.name, description: $0.summary, schema: $0.schema)
    }

    static let base: [Tool] = [
        Tool(name: "approve", description: "Permission check for an action. Called by Claude Code, not by you.",
             schema: obj(["tool_name": str, "input": ["type": "object"], "tool_use_id": str], ["tool_name", "input"])),
        Tool(name: "remember", description: "Save something lasting about the user or your job to your memory: a preference, a rule, a fact. One short line.",
             schema: obj(["line": str], ["line"])),
        Tool(name: "message_user", description: "Send the user a short message: a notification on the Mac, and a text to their phone when they're away. Use for results they asked to hear about and anything they need to act on.",
             schema: obj(["text": str], ["text"])),
        Tool(name: "send_to_bot", description: "Hand work to another of the user's bots, or ask it something. It works on it and its answer comes back to you later.",
             schema: obj(["bot": ["type": "string", "description": "The other bot's name"], "message": str], ["bot", "message"])),
        Tool(name: "create_routine", description: "Make a routine you'll run on a schedule. schedule: \"weekdays 08:00\", \"daily 21:00\", \"mon,thu 18:30\", \"every 2h\", \"every 30m\".",
             schema: obj(["title": str, "instruction": ["type": "string", "description": "What each run does, written to yourself"], "schedule": str], ["title", "instruction", "schedule"])),
        Tool(name: "save_skill", description: "Save a reusable way of doing a task as a skill every bot can use: when to use it, inputs, steps, checks, what to return, and what needs approval.",
             schema: obj(["name": ["type": "string", "description": "lowercase-with-dashes"], "description": ["type": "string", "description": "One line: when to use it"], "steps": ["type": "string", "description": "The skill body in Markdown"]], ["name", "description", "steps"])),
        Tool(name: "today", description: "The user's plan and calendar for a day: blocks, events and what's next. day: \"today\" or \"tomorrow\".",
             schema: obj(["day": str])),
        Tool(name: "mail_waiting", description: "Email waiting on the user (work and personal): who, what, why, and any drafted reply.",
             schema: obj([:])),
        Tool(name: "draft_email", description: "Draft an email for the user to send. It's held as a draft card with Send and Discard; it is never sent by you. from: \"work\" or \"personal\".",
             schema: obj(["to": ["type": "array", "items": str], "subject": str, "body": str, "from": str], ["to", "subject", "body"])),
        Tool(name: "screen_look", description: "See the Mac's screen: a screenshot of the main display. Coordinates for screen_click and screen_scroll are in this image's pixels. The user sees you working and can stop you.",
             schema: obj([:])),
        Tool(name: "screen_controls", description: "List the buttons, fields, menus and links in an app (the frontmost one, or app: name), numbered, with positions. Pressing by number is steadier than clicking pixels.",
             schema: obj(["app": str])),
        Tool(name: "screen_click", description: "Click: either element (a number from screen_controls) or x and y in screenshot pixels. double or right for those clicks. Returns a screenshot after.",
             schema: obj(["element": ["type": "integer"], "x": ["type": "number"], "y": ["type": "number"], "double": ["type": "boolean"], "right": ["type": "boolean"]])),
        Tool(name: "screen_type", description: "Type text where the cursor is. Returns a screenshot after.",
             schema: obj(["text": str], ["text"])),
        Tool(name: "screen_key", description: "Press a key or shortcut: \"return\", \"escape\", \"tab\", \"cmd+l\", \"cmd+shift+t\". Returns a screenshot after.",
             schema: obj(["keys": str], ["keys"])),
        Tool(name: "screen_scroll", description: "Scroll at x, y (screenshot pixels): amount lines, positive is down. Returns a screenshot after.",
             schema: obj(["x": ["type": "number"], "y": ["type": "number"], "amount": ["type": "integer"]], ["x", "y", "amount"])),
        Tool(name: "screen_open_app", description: "Open or bring forward a Mac app by name (\"Safari\", \"Notes\").",
             schema: obj(["app": str], ["app"])),
        Tool(name: "add_event", description: "Put an event on the user's calendar. day: \"today\", \"tomorrow\", \"YYYY-MM-DD\" or a weekday; start/end \"HH:MM\". Use this, never scripts, for anything calendar.",
             schema: obj(["title": str, "day": str, "start": str, "end": str, "notes": str], ["title", "day", "start"])),
        Tool(name: "add_todo", description: "Add a to-do to the user's Things. when: \"today\", \"tomorrow\" or empty for the inbox.",
             schema: obj(["title": str, "notes": str, "when": str], ["title"])),
    ]

    // MARK: The server

    /// Runs the stdio server until Claude Code closes it.
    static func serve(bot: String) -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        // If the Claude session that started this is gone, so is this: never linger as a stray "Plain".
        Thread.detachNewThread {
            while true { Thread.sleep(forTimeInterval: 2); if getppid() == 1 { exit(0) } }
        }
        while let line = readLine(strippingNewline: true) {
            guard let data = line.data(using: .utf8), let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let id = msg["id"]
            let method = msg["method"] as? String ?? ""
            let params = msg["params"] as? [String: Any] ?? [:]
            switch method {
            case "initialize":
                reply(id, ["protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
                           "capabilities": ["tools": [:]], "serverInfo": ["name": "plain", "version": "1.0"]])
            case "tools/list":
                reply(id, ["tools": tools(for: bot).map { ["name": $0.name, "description": $0.description, "inputSchema": $0.schema] }])
            case "tools/call":
                let name = params["name"] as? String ?? ""
                let args = params["arguments"] ?? [:]
                let argText = (try? JSONSerialization.data(withJSONObject: args)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
                let r = ask(bot: bot, tool: name, args: argText, timeout: name == "approve" ? 30 * 60 : 120)
                var content: [[String: Any]] = []
                if let path = r.image, let png = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                    content.append(["type": "image", "data": png.base64EncodedString(), "mimeType": "image/png"])
                }
                content.append(["type": "text", "text": r.text])
                reply(id, ["content": content, "isError": r.error])
            case "ping":
                reply(id, [:])
            default:
                if id != nil { send(["jsonrpc": "2.0", "id": id!, "error": ["code": -32601, "message": "No method \(method)"]]) }
            }
        }
        exit(0)
    }

    private static func reply(_ id: Any?, _ result: [String: Any]) {
        guard let id else { return }
        send(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private static func send(_ obj: [String: Any]) {
        guard let d = try? JSONSerialization.data(withJSONObject: obj) else { return }
        FileHandle.standardOutput.write(d + Data("\n".utf8))
    }

    /// Hands a call to the app and waits for its answer.
    static func ask(bot: String, tool: String, args: String, timeout: TimeInterval) -> Response {
        let id = UUID().uuidString
        let req = Request(id: id, bot: bot, tool: tool, args: args)
        guard let d = try? JSONEncoder().encode(req) else { return Response(id: id, text: "Couldn't encode the call.", error: true) }
        try? d.write(to: requests.appendingPathComponent("\(id).json"), options: .atomic)
        let out = responses.appendingPathComponent("\(id).json")
        let start = Date()
        while Date().timeIntervalSince(start) < timeout {
            if let d = try? Data(contentsOf: out), let r = try? JSONDecoder().decode(Response.self, from: d) {
                try? FileManager.default.removeItem(at: out)
                return r
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        try? FileManager.default.removeItem(at: requests.appendingPathComponent("\(id).json"))
        if tool == "approve" { return Response(id: id, text: #"{"behavior":"deny","message":"The user didn't answer in time. Stop and tell them what you wanted to do."}"#, error: false) }
        return Response(id: id, text: "Plain didn't answer. Is it running?", error: true)
    }

    // MARK: The app's side

    /// Takes the calls waiting for the app.
    /// Also the engine's heartbeat: whoever takes requests says it's alive. A request whose key already
    /// ran (or is running) is answered from the ledger and not handed out again.
    static func pending() -> [Request] {
        EngineEvents.beat()
        let fm = FileManager.default
        let taken = ((try? fm.contentsOfDirectory(atPath: requests.path)) ?? []).filter { $0.hasSuffix(".json") }.compactMap { f -> Request? in
            let url = requests.appendingPathComponent(f)
            defer { try? fm.removeItem(at: url) }
            return (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Request.self, from: $0) }
        }
        return taken.filter { r in
            switch ledger.admit(id: r.id, key: r.key, tool: r.tool) {
            case .run: return true
            case .wait: return false
            case .replay(let text, let error): write(r.id, text, error: error, image: nil); return false
            }
        }
    }

    /// Drops calls left over from before that their caller has long given up on (it waits up to three
    /// minutes). Newer ones stay, so a call made while the engine was restarting is still answered.
    static func discardStale(olderThan seconds: TimeInterval = 180) {
        let fm = FileManager.default
        for f in (try? fm.contentsOfDirectory(atPath: requests.path)) ?? [] where f.hasSuffix(".json") {
            let url = requests.appendingPathComponent(f)
            let at = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date ?? .distantPast
            if Date().timeIntervalSince(at) > seconds { try? fm.removeItem(at: url) }
        }
    }

    static func answer(_ id: String, _ text: String, error: Bool = false, image: String? = nil) {
        write(id, text, error: error, image: image)
        for other in ledger.finish(id: id, text: text, error: error) { write(other, text, error: error, image: image) }
    }

    private static func write(_ id: String, _ text: String, error: Bool, image: String?) {
        guard let d = try? JSONEncoder().encode(Response(id: id, text: text, error: error, image: image)) else { return }
        try? d.write(to: responses.appendingPathComponent("\(id).json"), options: .atomic)
    }

    static let ledger = RequestLedger(url: PlainPaths.directory.appendingPathComponent("harness/completed.json"))
}
