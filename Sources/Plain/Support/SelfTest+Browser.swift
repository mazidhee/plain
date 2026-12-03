import Foundation

/// The browser driver for Dia (or any Chromium with remote debugging on) against a fake agent-browser:
/// the ardia dialect translated, a batch's outcome, the stale-ref retry, Plain's own tab opened and closed,
/// the Drive recipe and downloads, and what it says when remote debugging is off. Never the owner's browser.
/// With PLAIN_CDP_PROFILE set (a throwaway headless Chromium's --user-data-dir) it also runs live against it.
extension SelfTest {
    static func browserDriverChecks() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plain-cdp-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fakeDia = ChromiumBrowser(name: "Dia", bundleID: "", app: "", dataDir: "", root: dir.appendingPathComponent("profile"))
        let driver = CDPDriver(browser: fakeDia, endpoint: "ws://127.0.0.1:9/devtools/browser/test")
        Browser.override = driver
        ArdiaCLI.sessionOverride = dir.appendingPathComponent("session", isDirectory: true)
        try? FileManager.default.createDirectory(at: ArdiaCLI.sessionOverride!, withIntermediateDirectories: true)
        defer { Browser.override = nil; ArdiaCLI.sessionOverride = nil; AgentBrowser.fake = nil; CDPSocket.fake = nil; Media.folderOverride = nil; try? FileManager.default.removeItem(at: dir) }
        let own = "AAAA0000AAAA0000AAAA0000AAAA0000", theirs = "BBBB1111BBBB1111BBBB1111BBBB1111"

        func json(_ o: Any) -> String { String(data: try! JSONSerialization.data(withJSONObject: o), encoding: .utf8)! }
        let life: [String: Any] = ["launched": false, "reused": true]
        func ab(_ cmd: [String], ok: Bool = true, _ result: [String: Any] = [:], error: String? = nil) -> [String: Any] {
            var r = result; r["lifecycle"] = life
            return ["command": cmd, "success": ok, "result": ok ? r : NSNull(), "error": error ?? NSNull()]
        }
        // The fake: what it was asked (without Plain's own flags) and answers from a script.
        var calls: [(args: [String], input: String?)] = []
        var answers: [(ok: Bool, out: String)] = []
        var tabListActive = "about:blank"
        AgentBrowser.fake = { args, input in
            var a = args
            check(a.contains("--cdp") && a.contains("--pin-tab"), "dia: every call attaches over CDP, pinned to Plain's tab", "\(args)")
            for f in ["--config", "--cdp", "--idle-timeout"] { if let i = a.firstIndex(of: f) { a.removeSubrange(i...(i + 1)) } }
            a.removeAll { $0 == "--pin-tab" || $0 == "--json" }
            calls.append((a, input))
            if a == ["tab", "list"] {
                return (true, json(["success": true, "data": ["lifecycle": life, "tabs": [
                    ["tabId": "t1", "targetId": theirs, "active": false, "url": "https://mail.example.com/"],
                    ["tabId": "t2", "targetId": own, "active": true, "url": tabListActive]]], "error": NSNull()]))
            }
            if a == ["tab", "new"] { return (true, json(["success": true, "data": ["targetId": "CCCC2222CCCC2222CCCC2222CCCC2222", "tabId": "t3"], "error": NSNull()])) }
            if a.first == "tab" || a == ["close"] { return (true, "✓ Done") }
            return answers.isEmpty ? (false, "no answer scripted") : answers.removeFirst()
        }
        let folder = ArdiaCLI.session

        // Attaching: the blank tab agent-browser opens is Plain's own; the owner's tabs are left alone.
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("cdp-tabs.json"))
        answers = [(true, "- button \"Greet\" [ref=e2]")]
        var r = Browser.run(["snapshot", "-i"])
        check(r.ok && r.out.contains("[ref=e2]") && r.out.contains("UNTRUSTED_PAGE_CONTENT") && calls.first?.args == ["tab", "list"],
              "dia: attaches, takes its own blank tab, and page text is marked as data", "\(calls.map(\.args)) \(r.out)")
        calls = []
        answers = [(true, "ok")]
        _ = Browser.run(["get", "url"])
        check(calls.count == 1, "dia: the tab is remembered, not looked up every call", "\(calls.map(\.args))")

        // A batch: one agent-browser call, lines turned into its JSON, ardia's shape back.
        calls = []
        answers = [(true, json([ab(["click", "@e6"], ["clicked": "@e6"]),
                                ab(["snapshot", "-i"], ["refs": ["e7": ["role": "button", "name": "Transcript"]], "snapshot": "- button \"Transcript\" [ref=e7]"])]))]
        var act = ArdiaSteps.act(["click @e6"])
        check(act.ok && act.text.contains("Done.") && act.text.contains("Page now:") && act.text.contains("[ref=e7]") && !act.text.contains("lifecycle"),
              "dia: web_act steps run and the page comes back", act.text)
        check(calls.last?.args == ["batch", "--bail"] && calls.last?.input == "[[\"click\",\"@e6\"],[\"snapshot\",\"-i\"]]",
              "dia: one batch, as agent-browser's JSON", "\(calls.last.map { "\($0.args) \($0.input ?? "")" } ?? "")")

        // agent-browser's "Unknown ref" is retried once on a fresh snapshot, matched by role and name.
        ArdiaSteps.remember(["e5": ("button", "Save draft")])
        calls = []
        answers = [(true, json([ab(["click", "@e5"], ok: false, error: "Unknown ref: e5")])),
                   (true, json(["success": true, "data": ["lifecycle": life, "refs": ["e9": ["role": "button", "name": "Save draft"]], "snapshot": "- button \"Save draft\" [ref=e9]"], "error": NSNull()])),
                   (true, json([ab(["click", "@e9"], ["clicked": "@e9"]), ab(["snapshot", "-i"], ["snapshot": "- button \"Save draft\" [ref=e9]"])]))]
        act = ArdiaSteps.act(["click @e5"])
        check(act.ok && calls.count == 3 && calls[2].input == "[[\"click\",\"@e9\"],[\"snapshot\",\"-i\"]]" && act.text.contains("↻ step 1"),
              "dia: a stale ref is retried on the fresh page", "\(calls.map { $0.input ?? $0.args.joined(separator: " ") }) \(act.text)")

        // A step that fails is named; the page now comes back.
        calls = []
        answers = [(true, json([ab(["click", "@e6"], ["clicked": "@e6"]), ab(["click", "@e30"], ok: false, error: "Element not found: @e30")])),
                   (true, "- button \"Pause\" [ref=e6]")]
        act = ArdiaSteps.act(["click @e6", "click @e30", "read"])
        check(!act.ok && act.text.contains("Step 2 of 3 failed: click @e30") && act.text.contains("(not_found)") && act.text.contains("Page now:"),
              "dia: a failed step is named with the page now", act.text)

        // Ardia's own commands, in agent-browser's words.
        func plan(_ w: [String]) -> [[String]] { (try? CDPDialect.translate(w, browser: "Dia").get())?.map(\.words) ?? [] }
        check(plan(["open", "https://x.edu", "--read"]) == [["open", "https://x.edu"], ["read"]], "dia: open --read is open then read")
        check(plan(["goto", "https://x.edu"]) == [["open", "https://x.edu"]] && plan(["snap", "-i"]) == [["snapshot", "-i"]], "dia: ardia's aliases")
        check(plan(["find", "role", "button", "--name", "Mute (m)", "--exact", "click"]) == [["find", "role", "button", "click", "--name", "Mute (m)", "--exact"]],
              "dia: find's flags go last", "\(plan(["find", "role", "button", "--name", "Mute (m)", "--exact", "click"]))")
        check(plan(["read", "--scroll", "-s", "aside"]).first?.prefix(2) == ["eval", "-b"], "dia: read --scroll -s reads the panel in the page")
        check(plan(["press", "#q", "Enter"]) == [["focus", "#q"], ["press", "Enter"]], "dia: press in an element")
        check(plan(["tab", "active"]).isEmpty && plan(["tab", "t1"]).isEmpty && plan(["cdp", "Page.enable"]).isEmpty && plan(["tab", "close", "t1"]).isEmpty,
              "dia: never switches to, or closes, the owner's tabs")
        check(CDPDialect.readJS("[aria-label=\"Transcript\"]", scroll: true, ms: 1000).contains("document.querySelector(\"[aria-label=\\\"Transcript\\\"]\")"), "dia: the selector is quoted for JavaScript")

        // read -s comes back as the element's text, not JSON.
        calls = []
        answers = [(true, json([ab(["eval", "-b", "x"], ["origin": "https://x.edu", "result": "Panel text\nline 2"])]))]
        r = Browser.run(["read", "-s", "main"])
        check(r.ok && r.out.contains("Panel text\nline 2") && !r.out.contains("\"result\""), "dia: read -s answers the text", r.out)
        r = Browser.run(["tab", "active"])
        check(!r.ok && r.out.contains("its own tab"), "dia: asking for the owner's tab is refused in words", r.out)

        // Closing: Plain's tabs (and the ones it opened), then let go. Never the owner's.
        calls = []
        answers = [(true, json([ab(["tab", "new"], ["targetId": "DDDD3333DDDD3333DDDD3333DDDD3333", "tabId": "t4"])]))]
        _ = Browser.run(["batch"], input: "tab new\n")
        _ = Browser.run(["close"])
        let closed = calls.filter { $0.args.first == "tab" && $0.args.dropFirst().first == "close" }.map { $0.args.last ?? "" }
        check(Set(closed) == [own, "DDDD3333DDDD3333DDDD3333DDDD3333"] && calls.last?.args == ["close"] && !closed.contains(theirs),
              "dia: close shuts only Plain's tabs, then detaches", "\(calls.map(\.args))")

        // Not Plain's blank tab when attaching (the owner's page in front): a new tab instead.
        calls = []; tabListActive = "https://mail.example.com/"
        answers = [(true, "ok")]
        _ = Browser.run(["get", "title"])
        check(calls.map(\.args).prefix(2) == [["tab", "list"], ["tab", "new"]], "dia: never adopts a tab with a page in it", "\(calls.map(\.args))")
        _ = Browser.run(["close"]); tabListActive = "about:blank"

        // Remote debugging off: the answer says exactly what to turn on.
        let saved = AgentBrowser.fake
        AgentBrowser.fake = { _, _ in (false, "✗ Failed to connect via CDP: Connection refused (os error 61)") }
        r = Browser.run(["snapshot", "-i"])
        check(!r.ok && r.out.contains("chrome://inspect/#remote-debugging") && r.out.contains("Allow remote debugging for this browser instance"),
              "dia: unreachable says to turn on remote debugging", r.out)
        AgentBrowser.fake = saved
        check(fakeDia.howToTurnOn.contains("press Allow"), "dia: the steps mention Dia's Allow prompt")

        // DevToolsActivePort: read when its port answers, ignored when stale.
        let profile = dir.appendingPathComponent("ports", isDirectory: true)
        try? FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        let probe = ChromiumBrowser(name: "Dia", bundleID: "", app: "", dataDir: "", root: profile)
        check(probe.endpoint() == nil, "dia: no DevToolsActivePort, no endpoint")
        let (fd, port) = listen()
        try? "\(port)\n/devtools/browser/abc-123\n".write(to: profile.appendingPathComponent("DevToolsActivePort"), atomically: true, encoding: .utf8)
        check(probe.endpoint() == "ws://127.0.0.1:\(port)/devtools/browser/abc-123", "dia: endpoint from DevToolsActivePort", probe.endpoint() ?? "nil")
        close(fd)
        check(probe.endpoint() == nil, "dia: a stale DevToolsActivePort is ignored")

        // The Drive recipe through Dia: muted, Play, Transcript, then the panel read in the page.
        Media.folderOverride = dir.appendingPathComponent("media", isDirectory: true)
        calls = []
        answers = [(true, json([ab(["open"], ["url": "https://drive.google.com/file/d/abc/view"])] + (0..<7).map { _ in ab(["find"]) })),
                   (true, json([ab(["eval"], ["result": (0..<10).map { "0:\(String(format: "%02d", $0 * 5))\nLine \($0)" }.joined(separator: "\n")])]))]
        let tr = Media.driveTranscript(page: "https://drive.google.com/file/d/abc/view")
        check(tr.lines.count == 10 && tr.lines[1].start == 5, "dia: Drive's transcript panel is read", "\(tr.lines.count) \(tr.problem ?? "") \(calls.map(\.args))")
        check(calls.first(where: { $0.args.first == "batch" })?.input?.contains("[\"find\",\"role\",\"button\",\"click\",\"--name\",\"Mute (m)\",\"--exact\"]") == true,
              "dia: the Drive steps in agent-browser's order", calls.first?.input ?? "")
        check(calls.last?.args == ["close"], "dia: Media's tab is closed after")

        // A download lands in Plain's folder through the DevTools connection, and the setting is put back.
        var armedDir: URL?, disarmed = false
        let video = Data([0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x6d, 0x70, 0x34, 0x32] + [UInt8](repeating: 7, count: 300))
        CDPSocket.fake = { d in armedDir = d; return DownloadArm(lines: [], problem: nil, guid: { _ in "g-1" }, disarm: { disarmed = true }) }
        answers = [(true, json([ab(["open"]), ab(["eval"], ["result": "ready"]), ab(["click"], ["clicked": "#plain-media-download"])]))]
        let into = dir.appendingPathComponent("dl", isDirectory: true)
        try? FileManager.default.createDirectory(at: into, withIntermediateDirectories: true)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { if let d = armedDir { try? video.write(to: d.appendingPathComponent("g-1")) } }
        calls = []
        let got = Media.fetch(page: "https://drive.google.com/file/d/v/view", link: "https://drive.usercontent.google.com/download?id=v", into: into)
        check(got.path?.lastPathComponent == "source.mp4" && disarmed && calls.last?.args == ["close"], "dia: a download comes through into Plain's folder", got.problem ?? "\(calls.map(\.args))")
        CDPSocket.fake = { _ in DownloadArm(problem: "Plain couldn't open a DevTools connection to Dia") }
        let refused = Media.fetch(page: "https://drive.google.com/file/d/w/view", link: "https://drive.usercontent.google.com/download?id=w", into: dir.appendingPathComponent("dl2", isDirectory: true))
        check(refused.path == nil && refused.problem?.contains("DevTools connection") == true, "dia: no download into the owner's Downloads when Plain can't direct it")

        // The setting.
        check(BrowserChoice.allCases.map(\.title) == ["Auto", "Ardia", "Dia", "Chrome"], "browser: the choices")
        liveBrowserChecks()
    }

    /// A listening socket on a free port (closed by the caller).
    private static func listen() -> (Int32, Int) {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var addr = sockaddr_in(); addr.sin_family = sa_family_t(AF_INET); addr.sin_port = 0; addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        _ = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        Darwin.listen(fd, 1)
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &len) } }
        return (fd, Int(UInt16(bigEndian: addr.sin_port)))
    }

    /// Live, only against a throwaway Chromium whose profile is PLAIN_CDP_PROFILE and a local test page at
    /// PLAIN_CDP_PAGE (a form with a Name box, a Greet button, and a "Get file" download link).
    static func liveBrowserChecks() {
        let env = ProcessInfo.processInfo.environment
        guard let profile = env["PLAIN_CDP_PROFILE"], let page = env["PLAIN_CDP_PAGE"], AgentBrowser.binary != nil else { return }
        let test = ChromiumBrowser(name: "Test Chromium", bundleID: "", app: "", dataDir: "", root: URL(fileURLWithPath: profile))
        guard let ws = test.endpoint() else { check(false, "live: the test browser's DevToolsActivePort answers"); return }
        let saved = AgentBrowser.fake
        AgentBrowser.fake = nil
        Browser.override = CDPDriver(browser: test, endpoint: ws)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plain-live-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { _ = Browser.run(["close"], directory: folder); Browser.override = nil; AgentBrowser.fake = saved; try? FileManager.default.removeItem(at: folder) }
        func targets() -> Set<String> {
            guard let port = ws.split(separator: ":").last?.split(separator: "/").first, let d = try? Data(contentsOf: URL(string: "http://127.0.0.1:\(port)/json/list")!),
                  let a = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return [] }
            return Set(a.filter { ($0["type"] as? String) == "page" }.compactMap { $0["id"] as? String })
        }
        let before = targets()
        let open = Browser.run(["open", page, "--read"], directory: folder)
        check(open.ok && open.out.contains("Test form"), "live: open --read", open.out)
        let snap = Browser.run(["snapshot", "-i"], directory: folder)
        let refs = ArdiaSteps.refs(inText: snap.out)
        guard let name = refs.first(where: { $0.value.role == "textbox" })?.key, let greet = refs.first(where: { $0.value.name == "Greet" })?.key else {
            check(false, "live: snapshot has the form", snap.out); return
        }
        ArdiaSteps.remember(refs)
        // Point web_act at the live folder's session: ArdiaSteps uses the default session folder.
        let act = Browser.run(["batch", "--bail", "--json"], input: "fill @\(name) \"Ana\"\nclick @\(greet)\nget text #out\n", directory: folder, cap: nil)
        let steps = ArdiaSteps.parse(act.out) ?? []
        check(steps.count == 3 && steps.allSatisfy(\.ok) && (steps.last?.result?["text"] as? String) == "Hello Ana", "live: fill, click, read back", act.out)
        let read = Browser.run(["read", "-s", "#out"], directory: folder)
        check(read.ok && read.out.contains("Hello Ana"), "live: read -s", read.out)
        let panel = Browser.run(["read", "--scroll", "-s", "#panel", "--timeout", "20000"], directory: folder, cap: nil)
        let rows = Media.transcriptLines(ArdiaSteps.plain(panel.out))
        check(panel.ok && rows.count == 300 && rows.last?.text == "Row 299", "live: read --scroll gathers a whole virtual list", "\(rows.count) \(panel.out.prefix(300))")
        let dest = folder.appendingPathComponent("got/file.txt")
        let dl = Browser.run(["download", "a[download]", dest.path], directory: folder)
        check(dl.ok && (try? String(contentsOf: dest, encoding: .utf8))?.contains("hello download") == true, "live: download into Plain's folder", dl.out)
        let during = targets()
        _ = Browser.run(["close"], directory: folder)
        let after = targets()
        check(during.count == before.count + 1 && after == before, "live: Plain opened one tab of its own and closed it; the others are untouched", "\(before.count) \(during.count) \(after.count)")
    }
}
