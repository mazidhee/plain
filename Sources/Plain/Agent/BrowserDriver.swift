import AppKit
import Foundation

/// The owner's own browser, whichever it is. Every web tool speaks one dialect: `ardia browse`'s commands,
/// which are agent-browser's plus a few of Ardia's (read -s, read --scroll, open --read, links, query, form,
/// here). Ardia runs them itself; a Chromium browser with remote debugging on (Dia first) runs them through
/// agent-browser attached over CDP, translated where agent-browser has no such command. Either way Plain
/// works in tabs of its own and closes what it opened.
protocol BrowserDriver {
    var name: String { get }
    /// One command in the ardia dialect. `folder` keys the session (one tab per folder).
    func run(_ args: [String], input: String?, timeout: TimeInterval, folder: URL, cap: Int?) -> (ok: Bool, out: String)
    /// Sends this session's downloads into `dir` until disarmed.
    func downloads(into dir: URL, folder: URL) -> DownloadArm
}

/// Downloads aimed at Plain's folder: batch lines to run before the click (Ardia), the id of a download
/// that began (Chromium over CDP reports it as an event), and how to put the browser's setting back.
struct DownloadArm {
    var lines: [String] = []
    var problem: String?
    var guid: (TimeInterval) -> String? = { _ in nil }
    var disarm: () -> Void = {}
}

enum BrowserChoice: String, CaseIterable {
    case auto, ardia, dia, chrome
    var title: String {
        switch self {
        case .auto: return "Auto"
        case .ardia: return "Ardia"
        case .dia: return "Dia"
        case .chrome: return "Chrome"
        }
    }
}

enum Browser {
    static let defaultsKey = "browserDriver"
    static var choice: BrowserChoice {
        get { BrowserChoice(rawValue: UserDefaults.standard.string(forKey: defaultsKey) ?? "") ?? .auto }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: defaultsKey); lock.lock(); cached = nil; lock.unlock() }
    }
    /// Self-tests set a driver here (a fake ardia or a fake agent-browser behind it).
    static var override: BrowserDriver?

    private static let lock = NSLock()
    private static var cached: (at: Date, driver: BrowserDriver?, problem: String?)?

    /// The driver to use now, or exactly what to turn on.
    static func resolve() -> (driver: BrowserDriver?, problem: String?) {
        if let override { return (override, nil) }
        if ArdiaCLI.fake != nil { return (ArdiaDriver(), nil) }
        lock.lock()
        if let c = cached, Date().timeIntervalSince(c.at) < 20 { lock.unlock(); return (c.driver, c.problem) }
        lock.unlock()
        let r = pick(choice)
        lock.lock(); cached = (Date(), r.driver, r.problem); lock.unlock()
        return r
    }

    static func pick(_ choice: BrowserChoice) -> (driver: BrowserDriver?, problem: String?) {
        switch choice {
        case .ardia:
            return ArdiaCLI.binary == nil ? (nil, "The ardia command isn't installed (Settings › Agent › Browser can switch to Dia).") : (ArdiaDriver(), nil)
        case .dia:
            return chromium([ChromiumBrowser.dia])
        case .chrome:
            return chromium(ChromiumBrowser.all.filter { $0.name != "Dia" })
        case .auto:
            if ArdiaDriver.answers() { return (ArdiaDriver(), nil) }
            let r = chromium(ChromiumBrowser.all)
            if r.driver != nil { return r }
            return (nil, "Ardia isn't answering and no browser has remote debugging on. " + (r.problem ?? ""))
        }
    }

    /// The first of these browsers whose remote debugging answers; else what to do about the first one
    /// that's installed (Dia before the others).
    static func chromium(_ list: [ChromiumBrowser]) -> (driver: BrowserDriver?, problem: String?) {
        for b in list { if let ws = b.endpoint() { return (CDPDriver(browser: b, endpoint: ws), nil) } }
        guard AgentBrowser.binary != nil else { return (nil, AgentBrowser.missing) }
        let first = list.first(where: \.installed) ?? list.first ?? .dia
        return (nil, first.howToTurnOn)
    }

    static var name: String { resolve().driver?.name ?? "your browser" }
    static var problem: String? { let r = resolve(); return r.driver == nil ? (r.problem ?? "No browser is set up.") : nil }

    static func run(_ args: [String], input: String? = nil, timeout: TimeInterval = 120, directory: URL? = nil, cap: Int? = 14_000) -> (ok: Bool, out: String) {
        let r = resolve()
        guard let d = r.driver else { return (false, r.problem ?? "No browser is set up.") }
        return d.run(args, input: input, timeout: timeout, folder: directory ?? ArdiaCLI.session, cap: cap)
    }

    static func downloads(into dir: URL, folder: URL) -> DownloadArm {
        let r = resolve()
        guard let d = r.driver else { return DownloadArm(problem: r.problem) }
        return d.downloads(into: dir, folder: folder)
    }

    /// A line for Settings: which browser Plain uses now, or what to turn on.
    static func status() -> String {
        lock.lock(); cached = nil; lock.unlock()
        let r = resolve()
        if let d = r.driver { return "Using \(d.name)" + (d is CDPDriver ? " (remote debugging is on)." : ".") }
        return r.problem ?? "No browser is set up."
    }
}

// MARK: - Ardia

struct ArdiaDriver: BrowserDriver {
    let name = "Ardia"
    func run(_ args: [String], input: String?, timeout: TimeInterval, folder: URL, cap: Int?) -> (ok: Bool, out: String) {
        ArdiaCLI.run(args, input: input, timeout: timeout, directory: folder, cap: cap)
    }
    func downloads(into dir: URL, folder: URL) -> DownloadArm {
        let params = String(data: try! JSONSerialization.data(withJSONObject: ["behavior": "allowAndName", "downloadPath": dir.path, "eventsEnabled": true]), encoding: .utf8)!
        return DownloadArm(lines: [ArdiaSteps.join(["cdp", "Browser.setDownloadBehavior", "--params", params, "--target", "browser"])],
                           disarm: { _ = ArdiaCLI.run(["cdp", "Browser.setDownloadBehavior", "--params", "{\"behavior\":\"default\"}", "--target", "browser"], timeout: 20, directory: folder) })
    }
    /// Whether the ardia command reaches Ardia now (its control socket answers).
    static func answers() -> Bool {
        guard let bin = ArdiaCLI.binary, FileManager.default.fileExists(atPath: "/Applications/Ardia.app") else { return false }
        return ArdiaCLI.spawn(bin, ["windows"], timeout: 4).ok
    }
}

// MARK: - Chromium browsers (Dia, Chrome, Brave, Arc, Edge)

struct ChromiumBrowser {
    let name: String
    let bundleID: String
    let app: String
    /// The profile folder under ~/Library/Application Support, where DevToolsActivePort appears.
    let dataDir: String
    var root: URL? = nil

    static let dia = ChromiumBrowser(name: "Dia", bundleID: "company.thebrowser.dia", app: "Dia.app", dataDir: "Dia/User Data")
    static var all: [ChromiumBrowser] {
        var list = [dia,
                    ChromiumBrowser(name: "Google Chrome", bundleID: "com.google.Chrome", app: "Google Chrome.app", dataDir: "Google/Chrome"),
                    ChromiumBrowser(name: "Brave", bundleID: "com.brave.Browser", app: "Brave Browser.app", dataDir: "BraveSoftware/Brave-Browser"),
                    ChromiumBrowser(name: "Arc", bundleID: "company.thebrowser.Browser", app: "Arc.app", dataDir: "Arc/User Data"),
                    ChromiumBrowser(name: "Microsoft Edge", bundleID: "com.microsoft.edgemac", app: "Microsoft Edge.app", dataDir: "Microsoft Edge"),
                    ChromiumBrowser(name: "Chromium", bundleID: "org.chromium.Chromium", app: "Chromium.app", dataDir: "Chromium")]
        // A throwaway browser for the live self-test: PLAIN_CDP_PROFILE=<its --user-data-dir>.
        if let p = ProcessInfo.processInfo.environment["PLAIN_CDP_PROFILE"], !p.isEmpty {
            list.insert(ChromiumBrowser(name: "Test Chromium", bundleID: "", app: "", dataDir: "", root: URL(fileURLWithPath: p)), at: 0)
        }
        return list
    }

    var profile: URL {
        root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(dataDir, isDirectory: true)
    }
    var installed: Bool {
        if root != nil { return true }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return FileManager.default.fileExists(atPath: "/Applications/" + app) || FileManager.default.fileExists(atPath: home + "/Applications/" + app)
            || NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }
    var running: Bool {
        if root != nil { return true }
        return NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID || $0.localizedName == name }
    }

    /// The browser's DevTools address from DevToolsActivePort (port, then path), when the port answers.
    /// Chrome 136+ ignores --remote-debugging-port on the real profile; the chrome://inspect switch writes
    /// this file instead, and only the WebSocket path works there, not /json.
    func endpoint() -> String? {
        guard let text = try? String(contentsOf: profile.appendingPathComponent("DevToolsActivePort"), encoding: .utf8) else { return nil }
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        guard let port = lines.first.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }), port > 0, port < 65536 else { return nil }
        guard Self.portOpen(port) else { return nil }
        let path = lines.count > 1 && lines[1].hasPrefix("/") ? lines[1] : "/devtools/browser"
        return "ws://127.0.0.1:\(port)\(path)"
    }

    var howToTurnOn: String {
        if !installed { return "\(name) isn't installed." }
        let steps = "In \(name), open chrome://inspect/#remote-debugging and turn on \"Allow remote debugging for this browser instance\" (it turns itself off when \(name) restarts), then try again and press Allow when \(name) asks to allow the debugging connection."
        return running ? "\(name)'s remote debugging is off. " + steps : "\(name) isn't open. Open it, then: " + steps
    }

    /// A quick TCP connect to 127.0.0.1:port.
    static func portOpen(_ port: Int, timeout: Int32 = 400) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let r = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        if r == 0 { return true }
        guard errno == EINPROGRESS else { return false }
        var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard poll(&p, 1, timeout) == 1 else { return false }
        var err: Int32 = 0
        var len = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_ERROR, &err, &len)
        return err == 0
    }
}

// MARK: - agent-browser

/// Vercel's agent-browser (Apache-2.0), pinned in Plain's tools folder, in a namespace of Plain's own so
/// the owner's own agent-browser sessions and ~/.agent-browser/config.json never mix in.
enum AgentBrowser {
    static let version = "0.45.0"
    static var folder: URL { PlainPaths.directory.appendingPathComponent("tools/agent-browser", isDirectory: true) }
    static var missing: String {
        "Plain's browser helper isn't installed. In Terminal: npm install --prefix \"\(folder.path)\" agent-browser@\(version)"
    }
    static var binary: String? {
        #if arch(arm64)
        let native = "agent-browser-darwin-arm64"
        #else
        let native = "agent-browser-darwin-x64"
        #endif
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [folder.appendingPathComponent("node_modules/agent-browser/bin/" + native).path,
                home + "/.local/bin/agent-browser", "/opt/homebrew/bin/agent-browser", "/usr/local/bin/agent-browser"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    /// Self-tests stand in for agent-browser here: (arguments, stdin) → (exit 0, output).
    static var fake: (([String], String?) -> (ok: Bool, out: String))?

    /// An empty config, so only Plain's flags apply.
    static var config: String {
        let f = folder.appendingPathComponent("plain-config.json")
        if !FileManager.default.fileExists(atPath: f.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? Data("{}\n".utf8).write(to: f)
        }
        return f.path
    }

    static func run(_ args: [String], input: String? = nil, session: String, timeout: TimeInterval, folder: URL) -> (ok: Bool, out: String, timedOut: Bool) {
        if let fake { let r = fake(args, input); return (r.ok, r.out, false) }
        guard let bin = binary else { return (false, missing, false) }
        return ArdiaCLI.spawn(bin, args, env: ["AGENT_BROWSER_SESSION": session, "AGENT_BROWSER_NAMESPACE": "plain"], input: input, timeout: timeout, directory: folder)
    }
}

// MARK: - A Chromium browser over CDP

struct CDPDriver: BrowserDriver {
    let browser: ChromiumBrowser
    let endpoint: String
    var name: String { browser.name }

    struct Tabs: Codable { var endpoint: String; var own: String; var opened: [String] = [] }

    private func stateFile(_ folder: URL) -> URL { folder.appendingPathComponent("cdp-tabs.json") }
    private func load(_ folder: URL) -> Tabs? { (try? Data(contentsOf: stateFile(folder))).flatMap { try? JSONDecoder().decode(Tabs.self, from: $0) } }
    private func save(_ t: Tabs?, _ folder: URL) {
        if let t, let d = try? JSONEncoder().encode(t) { try? d.write(to: stateFile(folder)) } else { try? FileManager.default.removeItem(at: stateFile(folder)) }
    }

    private func flags(json: Bool) -> [String] {
        ["--config", AgentBrowser.config, "--cdp", endpoint, "--pin-tab", "--idle-timeout", "8h"] + (json ? ["--json"] : [])
    }

    private func ab(_ args: [String], json: Bool, input: String? = nil, timeout: TimeInterval, folder: URL) -> (ok: Bool, out: String, timedOut: Bool) {
        AgentBrowser.run(flags(json: json) + args, input: input, session: ArdiaCLI.sessionName(folder), timeout: timeout, folder: folder)
    }

    /// The JSON object agent-browser printed (`{"success":…,"data":…}`), if any.
    static func object(_ out: String) -> [String: Any]? {
        guard let start = out.firstIndex(of: "{"), let end = out.lastIndex(of: "}") else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(out[start...end].utf8))) as? [String: Any]
    }

    /// Plain's own tab in this browser for this folder: the blank tab agent-browser opens when it attaches,
    /// or a new one. Never a tab the owner had open.
    func ensureTab(_ folder: URL) -> String? {
        if let t = load(folder), t.endpoint == endpoint { return nil }
        let list = ab(["tab", "list"], json: true, timeout: 60, folder: folder)
        guard let obj = Self.object(list.out), (obj["success"] as? Bool) == true else { return explain(list.out, timedOut: list.timedOut) }
        let tabs = ((obj["data"] as? [String: Any])?["tabs"] as? [[String: Any]]) ?? []
        if let active = tabs.first(where: { ($0["active"] as? Bool) == true }), let id = active["targetId"] as? String,
           (active["url"] as? String ?? "") == "about:blank" {
            save(Tabs(endpoint: endpoint, own: id), folder)
            return nil
        }
        let made = ab(["tab", "new"], json: true, timeout: 30, folder: folder)
        guard let o = Self.object(made.out), let id = (o["data"] as? [String: Any])?["targetId"] as? String else { return explain(made.out, timedOut: made.timedOut) }
        save(Tabs(endpoint: endpoint, own: id), folder)
        return nil
    }

    /// What went wrong, in words that say what to turn on when the browser can't be reached.
    func explain(_ out: String, timedOut: Bool) -> String {
        let l = out.lowercased()
        if timedOut || ["connect", "refused", "websocket", "handshake", "403"].contains(where: l.contains) && !l.contains("unknown ref") {
            return "Plain couldn't reach \(name) (\(String(out.prefix(160)).trimmingCharacters(in: .whitespacesAndNewlines))). " + browser.howToTurnOn
        }
        return out
    }

    func run(_ args: [String], input: String?, timeout: TimeInterval, folder: URL, cap: Int?) -> (ok: Bool, out: String) {
        let r = runOnce(args, input: input, timeout: timeout, folder: folder)
        // The owner closed Plain's tab: open another and run it again, once.
        if !r.ok, r.out.contains("tab_gone") || r.out.lowercased().contains("tab is gone") {
            save(nil, folder)
            let again = runOnce(args, input: input, timeout: timeout, folder: folder)
            return (again.ok, cap.map { String(again.out.prefix($0)) } ?? again.out)
        }
        return (r.ok, cap.map { String(r.out.prefix($0)) } ?? r.out)
    }

    private func runOnce(_ args: [String], input: String?, timeout: TimeInterval, folder: URL) -> (ok: Bool, out: String) {
        guard let cmd = args.first?.lowercased() else { return (false, "No command.") }
        if ["close", "quit", "exit"].contains(cmd) { return close(folder) }
        if let problem = ensureTab(folder) { return (false, problem) }
        if cmd == "batch" {
            let lines = (input ?? "").components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let words = lines.map { l -> [String] in
                if l.hasPrefix("["), let a = (try? JSONSerialization.jsonObject(with: Data(l.utf8))) as? [Any] { return a.map { "\($0)" } }
                return ArdiaSteps.shellSplit(l)
            }
            let (steps, error) = batch(words, bail: args.contains("--bail"), timeout: timeout, folder: folder)
            if let error { return (false, error) }
            return args.contains("--json") ? (steps.allSatisfy { ($0["success"] as? Bool) == true }, Self.json(steps)) : text(steps)
        }
        if cmd == "download", args.count >= 3 { return download(args[1], to: args[2], folder: folder, timeout: timeout) }
        let json = args.contains("--json")
        let words = args.filter { $0 != "--json" }
        switch CDPDialect.translate(words, browser: name) {
        case .failure(let e): return (false, e.message)
        case .success(let plan):
            if plan.count == 1, !plan[0].evalRead {
                let r = ab(plan[0].words, json: json, timeout: timeout, folder: folder)
                if r.timedOut { return (false, "\(name) didn't finish in \(Int(timeout))s.") }
                if json, var o = Self.object(r.out) {
                    if var d = o["data"] as? [String: Any] { d.removeValue(forKey: "lifecycle"); o["data"] = d }
                    if !r.ok || (o["success"] as? Bool) == false { return (false, explain(r.out, timedOut: false)) }
                    return (true, Self.json(o))
                }
                if !r.ok { return (false, explain(r.out, timedOut: false)) }
                if cmd == "tab", words.count >= 2, words[1] == "new" { record(r.out, folder) }
                return (true, CDPDialect.showsPage(cmd) ? ArdiaSteps.wrap(r.out) : r.out)
            }
            let (steps, error) = batch([words], bail: true, timeout: timeout, folder: folder)
            if let error { return (false, error) }
            if json, let s = steps.first {
                return ((s["success"] as? Bool) == true, Self.json(["success": s["success"] ?? false, "data": s["result"] ?? NSNull(), "error": s["error"] ?? NSNull()]))
            }
            let t = text(steps)
            return (t.ok, t.ok && CDPDialect.showsPage(cmd) ? ArdiaSteps.wrap(t.out) : t.out)
        }
    }

    /// Runs ardia-dialect commands as one agent-browser batch and answers one ardia-shaped step per
    /// command that ran: its own command, success, result (without agent-browser's lifecycle noise) and a
    /// code for the errors Plain retries (an unknown ref). An error instead when nothing could run.
    func batch(_ commands: [[String]], bail: Bool, timeout: TimeInterval, folder: URL) -> (steps: [[String: Any]], error: String?) {
        var out: [[String: Any]] = []
        var segment: [(index: Int, plan: [CDPDialect.Step])] = []
        /// Runs what's queued; false when the batch should stop (a failure under --bail, or no answer).
        func flush() -> (go: Bool, error: String?) {
            guard !segment.isEmpty else { return (true, nil) }
            defer { segment = [] }
            let flat = segment.flatMap(\.plan).map(\.words)
            let r = ab(["batch"] + (bail ? ["--bail"] : []), json: true, input: Self.json(flat), timeout: timeout, folder: folder)
            guard let start = r.out.firstIndex(of: "["), let got = (try? JSONSerialization.jsonObject(with: Data(r.out[start...].utf8))) as? [[String: Any]] else {
                return (false, r.timedOut ? "\(name) didn't finish in \(Int(timeout))s." : explain(r.out, timedOut: false))
            }
            var k = 0
            for (i, plan) in segment {
                guard k < got.count else { break }
                let part = Array(got[k..<min(k + plan.count, got.count)])
                k += plan.count
                let step = Self.merge(commands[i], plan, part)
                out.append(step)
                if bail, (step["success"] as? Bool) != true { return (false, nil) }
            }
            return (true, nil)
        }
        for (i, c) in commands.enumerated() {
            switch CDPDialect.translate(c, browser: name) {
            case .success(let plan) where plan.first?.words.first == "__close":
                let f = flush()
                if !f.go { return (out, out.isEmpty ? f.error : nil) }
                let r = close(folder)
                out.append(["command": c, "success": r.ok, "result": ["closed": true], "error": NSNull()])
            case .success(let plan):
                segment.append((i, plan))
            case .failure(let e):
                let f = flush()
                if !f.go { return (out, out.isEmpty ? f.error : nil) }
                out.append(["command": c, "success": false, "result": NSNull(), "error": e.message, "code": "not_available"])
                if bail { return (out, nil) }
            }
        }
        let f = flush()
        if out.isEmpty, let e = f.error { return ([], e) }
        for s in out where (s["command"] as? [String])?.prefix(2) == ["tab", "new"] {
            if let id = (s["result"] as? [String: Any])?["targetId"] as? String { add(id, folder) }
        }
        return (out, nil)
    }

    /// One ardia step from the agent-browser steps a command became.
    static func merge(_ command: [String], _ plan: [CDPDialect.Step], _ part: [[String: Any]]) -> [String: Any] {
        let failed = part.first { ($0["success"] as? Bool) != true }
        let ok = failed == nil && part.count == plan.count
        let last = part.last ?? [:]
        var result = (last["result"] as? [String: Any]) ?? [:]
        result.removeValue(forKey: "lifecycle")
        if plan.last?.evalRead == true, let v = result["result"] {
            result = ["content": v is String ? v as! String : (String(data: (try? JSONSerialization.data(withJSONObject: v, options: [.fragmentsAllowed])) ?? Data(), encoding: .utf8) ?? "\(v)")]
        }
        var step: [String: Any] = ["command": command, "success": ok, "result": ok ? result as Any : NSNull()]
        if let failed {
            let err = failed["error"] as? String ?? "failed"
            step["error"] = err
            let l = err.lowercased()
            if l.contains("unknown ref") || l.contains("stale") { step["code"] = "unknown_ref"; step["remedy"] = "snapshot -i" }
            else if l.contains("tab_gone") { step["code"] = "tab_gone" }
            else if l.contains("not found") || l.contains("no element") || l.contains("matched 0") { step["code"] = "not_found" }
        } else if !ok { step["error"] = "didn't run" }
        return step
    }

    static func json(_ o: Any) -> String {
        String(data: (try? JSONSerialization.data(withJSONObject: o, options: [.fragmentsAllowed])) ?? Data(), encoding: .utf8) ?? ""
    }

    /// The steps as text, the way ardia prints a batch.
    func text(_ steps: [[String: Any]]) -> (ok: Bool, out: String) {
        let parsed = ArdiaSteps.parse(Self.json(steps)) ?? []
        let out = parsed.map { s -> String in
            if s.ok, let c = s.result?["content"] as? String { return c }
            return ArdiaSteps.render(s)
        }
        return (parsed.allSatisfy(\.ok) && !parsed.isEmpty, out.joined(separator: "\n\n"))
    }

    private func record(_ out: String, _ folder: URL) {
        if let id = out.range(of: #"[0-9A-F]{32}"#, options: .regularExpression).map({ String(out[$0]) }) { add(id, folder) }
    }
    private func add(_ id: String, _ folder: URL) {
        guard var t = load(folder), t.own != id, !t.opened.contains(id) else { return }
        t.opened.append(id); save(t, folder)
    }

    /// Closes the tabs this session opened and lets go of the browser. Never the owner's tabs.
    func close(_ folder: URL) -> (ok: Bool, out: String) {
        if let t = load(folder), t.endpoint == endpoint {
            for id in t.opened + [t.own] { _ = ab(["tab", "close", id], json: false, timeout: 15, folder: folder) }
        }
        save(nil, folder)
        let r = ab(["close"], json: false, timeout: 20, folder: folder)
        return (true, r.ok ? "✓ Closed Plain's tab" : "✓ Closed Plain's tab (\(r.out.prefix(120)))")
    }

    // MARK: Downloads

    func downloads(into dir: URL, folder: URL) -> DownloadArm {
        if AgentBrowser.fake != nil, let fake = CDPSocket.fake { return fake(dir) }
        guard let socket = CDPSocket(endpoint) else {
            return DownloadArm(problem: "Plain couldn't open a DevTools connection to \(name) to save the download in its own folder. " + browser.howToTurnOn)
        }
        let set = socket.call("Browser.setDownloadBehavior", ["behavior": "allowAndName", "downloadPath": dir.path, "eventsEnabled": true])
        guard set != nil else {
            socket.close()
            return DownloadArm(problem: "\(name) didn't let Plain direct the download (press Allow if \(name) asked). Nothing was downloaded.")
        }
        return DownloadArm(lines: [], problem: nil,
                           guid: { wait in socket.waitEvent("Browser.downloadWillBegin", wait)?["guid"] as? String },
                           disarm: { _ = socket.call("Browser.setDownloadBehavior", ["behavior": "default"]); socket.close() })
    }

    /// `download <sel> <path>`: clicks, and saves what it starts to path (agent-browser can't over CDP).
    func download(_ sel: String, to path: String, folder: URL, timeout: TimeInterval) -> (ok: Bool, out: String) {
        let tmp = folder.appendingPathComponent("download-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let arm = downloads(into: tmp, folder: folder)
        if let p = arm.problem { return (false, p) }
        defer { arm.disarm() }
        let c = ab(["click", sel], json: false, timeout: 30, folder: folder)
        guard c.ok else { return (false, explain(c.out, timedOut: c.timedOut)) }
        guard let file = Self.waitForDownload(in: tmp, guid: arm.guid(10), limit: max(timeout, 60)) else { return (false, "The click didn't finish a download.") }
        let dest = URL(fileURLWithPath: path)
        try? FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: dest)
        do { try FileManager.default.moveItem(at: file, to: dest) } catch { return (false, "Downloaded, but couldn't move it to \(path): \(error.localizedDescription)") }
        return (true, "✓ Downloaded to \(path)")
    }

    /// The finished file in `dir` (named by its guid; `<guid>.crdownload` while it's coming), waiting while it grows.
    static func waitForDownload(in dir: URL, guid: String?, stall: TimeInterval = 60, limit: TimeInterval) -> URL? {
        let started = Date()
        var lastSize = -1, lastGrowth = Date()
        while Date().timeIntervalSince(started) < limit {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
            let done = names.first { n in !n.hasSuffix(".crdownload") && (guid == nil || n == guid) && !names.contains(n + ".crdownload") }
            if let done { return dir.appendingPathComponent(done) }
            let partial = names.first { $0.hasSuffix(".crdownload") }
            let size = partial.flatMap { ((try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent($0).path))?[.size] as? Int) } ?? 0
            if size != lastSize { lastSize = size; lastGrowth = Date() }
            if partial == nil && Date().timeIntervalSince(started) > 15 { return nil }
            if Date().timeIntervalSince(lastGrowth) > stall { return nil }
            Thread.sleep(forTimeInterval: 0.3)
        }
        return nil
    }
}

// MARK: - The ardia dialect in agent-browser's words

enum CDPDialect {
    struct Step { var words: [String]; var evalRead = false }
    struct Unavailable: Error { let message: String }

    /// Commands whose output is page content (marked as data for the model).
    static func showsPage(_ cmd: String) -> Bool {
        ["read", "read-urls", "snapshot", "snap", "get", "text", "links", "query", "form", "here", "open", "goto", "navigate", "visit"].contains(cmd)
    }

    static let aliases = ["goto": "open", "navigate": "open", "visit": "open", "refresh": "reload", "snap": "snapshot", "shot": "screenshot",
                          "key": "press", "evaluate": "eval", "js": "eval"]

    /// One command of the ardia dialect as the agent-browser commands that do it.
    static func translate(_ w0: [String], browser: String) -> Result<[Step], Unavailable> {
        guard var cmd = w0.first?.lowercased() else { return .failure(Unavailable(message: "No command.")) }
        cmd = aliases[cmd] ?? cmd
        var w = [cmd] + w0.dropFirst()
        func flag(_ name: String) -> Bool { if let i = w.firstIndex(of: name) { w.remove(at: i); return true }; return false }
        func value(_ names: String...) -> String? {
            for n in names { if let i = w.firstIndex(of: n), i + 1 < w.count { let v = w[i + 1]; w.removeSubrange(i...(i + 1)); return v } }
            return nil
        }
        switch cmd {
        case "open":
            let read = flag("--read")
            return .success([Step(words: w)] + (read ? [Step(words: ["read"])] : []))
        case "read", "read-urls":
            let sel = value("-s", "--selector"), scroll = flag("--scroll")
            let ms = value("--timeout").flatMap(Int.init) ?? 30_000
            let links = value("--links"); _ = flag("--list")
            let urls = w.dropFirst().filter { !$0.hasPrefix("-") && ($0.contains("://") || $0.hasPrefix("www.")) }
            let rest = w.filter { !urls.contains($0) }
            let one: Step
            if let links { one = Step(words: ["eval", "-b", b64(linksJS(links))], evalRead: true) }
            else if sel != nil || scroll { one = Step(words: ["eval", "-b", b64(readJS(sel, scroll: scroll, ms: ms))], evalRead: true) }
            else { one = Step(words: cmd == "read-urls" ? ["read"] : rest) }
            if urls.isEmpty { return .success([one]) }
            return .success(urls.flatMap { [Step(words: ["open", $0]), one] })
        case "links":
            return .success([Step(words: ["eval", "-b", b64(linksJS(w.count > 1 ? w[1] : ""))], evalRead: true)])
        case "query":
            guard w.count > 1 else { return .failure(Unavailable(message: "query needs a CSS selector.")) }
            let limit = value("--limit").flatMap(Int.init) ?? 50; _ = value("--fields")
            return .success([Step(words: ["eval", "-b", b64(queryJS(w[1], limit: limit))], evalRead: true)])
        case "form":
            let sel = value("-s", "--selector"); _ = flag("--all")
            return .success([Step(words: ["snapshot", "-i"] + (sel.map { ["-s", $0] } ?? []))])
        case "text":
            return .success([Step(words: ["get", "text", w.count > 1 ? w[1] : "body"])])
        case "here":
            let read = flag("--read")
            return .success([Step(words: ["snapshot", "-i"])] + (read ? [Step(words: ["read"])] : []))
        case "find":
            // ardia takes `find role button --name X --exact click`; agent-browser wants the flags last.
            let name = value("--name"), exact = flag("--exact"); _ = value("--nth")
            return .success([Step(words: w + (name.map { ["--name", $0] } ?? []) + (exact ? ["--exact"] : []))])
        case "press":
            if w.count == 3 { return .success([Step(words: ["focus", w[1]]), Step(words: ["press", w[2]])]) }
            return .success([Step(words: w)])
        case "tab":
            let op = w.count > 1 ? w[1].lowercased() : "list"
            if ["list", "new"].contains(op) { return .success([Step(words: w.count > 1 ? w : ["tab", "list"])]) }
            if op == "close" && w.count == 2 { return .success([Step(words: w)]) }
            return .failure(Unavailable(message: "In \(browser) Plain works only in its own tab: it can list tabs and open new ones, not switch to or close yours."))
        case "window":
            return .failure(Unavailable(message: "In \(browser) Plain works in its own tab; open a page with open <url>."))
        case "cdp":
            return .failure(Unavailable(message: "Raw DevTools commands aren't available in \(browser)."))
        case "close", "quit", "exit":
            return .success([Step(words: ["__close"])])
        default:
            return .success([Step(words: w)])
        }
    }

    static func b64(_ s: String) -> String { Data(s.utf8).base64EncodedString() }
    static func js(_ s: String) -> String { String(String(data: try! JSONSerialization.data(withJSONObject: [s]), encoding: .utf8)!.dropFirst().dropLast()) }

    /// The text of an element; with scroll, the whole of a scrolling list read to its end, rows kept as
    /// they go by (virtual lists drop the rows scrolled past).
    static func readJS(_ sel: String?, scroll: Bool, ms: Int) -> String {
        """
        (async () => {
          const root = \(sel.map { "document.querySelector(\(js($0)))" } ?? "document.body");
          if (!root) throw new Error('No element matches ' + \(js(sel ?? "body")));
          if (!\(scroll)) return root.innerText;
          const scrollable = e => e && e.scrollHeight > e.clientHeight + 4 && /(auto|scroll)/.test(getComputedStyle(e).overflowY);
          let box = scrollable(root) ? root : [...root.querySelectorAll('*')].find(scrollable);
          for (let e = root; !box && e; e = e.parentElement) if (scrollable(e)) box = e;
          let acc = root.innerText.split('\\n');
          if (!box) return acc.join('\\n');
          const merge = next => { let k = Math.min(acc.length, next.length);
            for (; k > 0; k--) { let same = true; for (let j = 0; j < k; j++) if (acc[acc.length - k + j] !== next[j]) { same = false; break } if (same) break }
            acc = acc.concat(next.slice(k)); };
          const end = Date.now() + \(ms); let still = 0;
          while (Date.now() < end && still < 4) {
            const before = box.scrollTop; box.scrollTop = before + Math.max(20, Math.floor(box.clientHeight * 0.8));
            await new Promise(r => setTimeout(r, 150));
            merge(root.innerText.split('\\n'));
            still = box.scrollTop === before ? still + 1 : 0;
          }
          if (still < 4) acc.push('[read stopped at the time limit; there may be more]');
          return acc.join('\\n');
        })()
        """
    }

    static func linksJS(_ pattern: String) -> String {
        "[...document.querySelectorAll('a[href]')].filter(a => a.href.includes(\(js(pattern)))).slice(0, 300).map(a => (a.innerText.trim().replace(/\\s+/g, ' ').slice(0, 100) || '(no text)') + ' — ' + a.href).join('\\n')"
    }

    static func queryJS(_ sel: String, limit: Int) -> String {
        "[...document.querySelectorAll(\(js(sel)))].slice(0, \(limit)).map((e, i) => (i + 1) + '. ' + e.innerText.trim().replace(/\\n+/g, ' | ').slice(0, 400)).join('\\n')"
    }
}

// MARK: - A small CDP connection, for what agent-browser can't do over CDP (downloads into a folder)

final class CDPSocket: NSObject, URLSessionWebSocketDelegate {
    /// Self-tests: a stand-in for arming downloads.
    static var fake: ((URL) -> DownloadArm)?

    private var session: URLSession!
    private var task: URLSessionWebSocketTask!
    private let lock = NSLock()
    private var nextID = 0
    private var replies: [Int: [String: Any]] = [:]
    private var events: [[String: Any]] = []
    private let opened = DispatchSemaphore(value: 0)
    private var failed = false

    /// Connects; waits up to `timeout` (the browser may ask the owner to allow it first).
    init?(_ url: String, timeout: TimeInterval = 60) {
        super.init()
        guard let u = URL(string: url) else { return nil }
        let q = OperationQueue(); q.maxConcurrentOperationCount = 1
        session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: q)
        task = session.webSocketTask(with: u)
        task.maximumMessageSize = 64 << 20
        task.resume()
        receive()
        if opened.wait(timeout: .now() + timeout) == .timedOut || failed { close(); return nil }
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) { opened.signal() }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) { failed = true; opened.signal() }

    private func receive() {
        task.receive { [weak self] result in
            guard let self else { return }
            guard case .success(let m) = result else { return }
            let text: String? = { switch m { case .string(let s): return s; case .data(let d): return String(data: d, encoding: .utf8); @unknown default: return nil } }()
            if let text, let o = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] {
                self.lock.lock()
                if let id = o["id"] as? Int { self.replies[id] = o } else if o["method"] != nil { self.events.append(o) }
                self.lock.unlock()
            }
            self.receive()
        }
    }

    /// Sends a method and waits for its result (nil on error or no answer).
    func call(_ method: String, _ params: [String: Any], timeout: TimeInterval = 15) -> [String: Any]? {
        lock.lock(); nextID += 1; let id = nextID; lock.unlock()
        guard let d = try? JSONSerialization.data(withJSONObject: ["id": id, "method": method, "params": params]) else { return nil }
        task.send(.string(String(decoding: d, as: UTF8.self))) { _ in }
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            lock.lock(); let r = replies.removeValue(forKey: id); lock.unlock()
            if let r { return r["error"] == nil ? (r["result"] as? [String: Any] ?? [:]) : nil }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return nil
    }

    /// The params of the first event with this method, waiting up to `timeout`.
    func waitEvent(_ method: String, _ timeout: TimeInterval) -> [String: Any]? {
        let end = Date().addingTimeInterval(timeout)
        repeat {
            lock.lock(); let e = events.first { ($0["method"] as? String) == method }; lock.unlock()
            if let e { return e["params"] as? [String: Any] }
            Thread.sleep(forTimeInterval: 0.1)
        } while Date() < end
        return nil
    }

    func close() {
        task?.cancel(with: .normalClosure, reason: nil)
        session?.invalidateAndCancel()
    }
}
