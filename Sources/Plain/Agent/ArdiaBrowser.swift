import CryptoKit
import Foundation

/// Wren using your own browser, Ardia, where you're already signed in: open a page in a new tab, read it
/// (text and its buttons, fields and links, numbered), and click, type or choose by number. Ardia exposes
/// this to scripts (its Ardia.sdef: tabs, URL, and running JavaScript in a page). Anything that submits,
/// pays, registers, sends or deletes waits for your yes.
enum ArdiaBrowser {
    static var installed: Bool { FileManager.default.fileExists(atPath: "/Applications/Ardia.app") }

    /// Runs AppleScript in its own process with a time limit, so a busy browser never hangs Plain.
    static func script(_ source: String, timeout: TimeInterval = 25) -> (ok: Bool, out: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", source]
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        do { try p.run() } catch { return (false, "\(error)") }
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        if p.isRunning { p.terminate(); return (false, "Ardia didn't answer in time.") }
        let o = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let e = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return p.terminationStatus == 0 ? (true, o) : (false, e.isEmpty ? o : e)
    }

    static func esc(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }

    /// "the active tab of the front window", or a tab by its id.
    static func tabRef(_ id: String?) -> String {
        guard let id, !id.isEmpty, id != "active" else { return "active tab of front window" }
        return "first tab of (every window) whose id is \"\(esc(id))\""
    }

    static func tabs() -> String {
        let r = script("""
        tell application "Ardia"
            set out to ""
            repeat with w in windows
                repeat with t in tabs of w
                    set out to out & (id of t) & tab & (title of t) & tab & (URL of t) & linefeed
                end repeat
            end repeat
            return out
        end tell
        """)
        guard r.ok else { return "Couldn't read Ardia: \(r.out)" }
        return r.out.split(separator: "\n").prefix(40).map { l -> String in
            let p = l.split(separator: "\t", maxSplits: 2).map(String.init)
            return p.count == 3 ? "- id=\(p[0]) \(p[1]) — \(p[2])" : "- \(l)"
        }.joined(separator: "\n")
    }

    static func open(_ url: String) -> (ok: Bool, id: String, text: String) {
        let r = script("""
        tell application "Ardia"
            if (count of windows) is 0 then make new window
            set t to make new tab with properties {URL:"\(esc(url))"}
            return id of t
        end tell
        """)
        guard r.ok else { return (false, "", "Ardia didn't open it: \(r.out)") }
        let id = r.out
        // Wait for it to load (up to 15 s).
        for _ in 0..<30 {
            Thread.sleep(forTimeInterval: 0.5)
            let l = script("tell application \"Ardia\" to return loading of (\(tabRef(id)))", timeout: 5)
            if l.ok && l.out == "false" { break }
        }
        return (true, id, read(id))
    }

    /// Page text plus every button, field, link and menu, numbered so act() can use them.
    static func read(_ id: String?) -> String {
        let js = """
        (() => {
          const vis = e => { const r = e.getBoundingClientRect(); const s = getComputedStyle(e); return r.width > 0 && r.height > 0 && s.visibility !== 'hidden' && s.display !== 'none'; };
          const label = e => (e.getAttribute('aria-label') || e.innerText || e.value || e.placeholder || e.title || e.name || (e.labels && e.labels[0] && e.labels[0].innerText) || '').trim().replace(/\\s+/g,' ').slice(0,80);
          const els = [...document.querySelectorAll('a[href],button,input,select,textarea,[role=button],[role=link],[role=checkbox],[role=option],[contenteditable=true]')].filter(vis).slice(0,120);
          els.forEach((e,i) => e.setAttribute('data-plain-i', i));
          const controls = els.map((e,i) => { const t = e.tagName.toLowerCase(); const ty = (e.type||'').toLowerCase(); return i + ' ' + t + (ty ? ':'+ty : '') + ' ' + JSON.stringify(label(e)) + (t==='select' ? ' options=' + JSON.stringify([...e.options].slice(0,15).map(o=>o.text.trim())) : '') + (e.value && t!=='a' && t!=='button' ? ' value=' + JSON.stringify(String(e.value).slice(0,40)) : ''); });
          const text = document.body ? document.body.innerText.replace(/\\n{3,}/g,'\\n\\n').slice(0,6000) : '';
          return 'TITLE: ' + document.title + '\\nURL: ' + location.href + '\\n\\nTEXT:\\n' + text + '\\n\\nCONTROLS (use the number):\\n' + controls.join('\\n');
        })()
        """
        let r = script("tell application \"Ardia\" to execute (\(tabRef(id))) javascript \"\(esc(js))\"")
        return r.ok ? r.out : "Couldn't read the page: \(r.out)"
    }

    /// Words that mean the click commits something.
    static let commits = ["submit", "pay", "purchase", "buy", "order", "register", "confirm", "send", "delete", "remove", "checkout", "place", "book", "apply", "sign up", "transfer", "save changes"]

    /// Click, type into, choose or press Enter on control number `i`.
    static func act(_ id: String?, index: Int, action: String, text: String, confirmed: Bool) -> (ok: Bool, text: String) {
        if action == "click" && !confirmed {
            let lab = script("tell application \"Ardia\" to execute (\(tabRef(id))) javascript \"(() => { const e = document.querySelector('[data-plain-i=\\\"\(index)\\\"]'); return e ? (e.innerText || e.value || e.getAttribute('aria-label') || '').trim().slice(0,80) : '' })()\"")
            let l = lab.out.lowercased()
            if let w = commits.first(where: { l.contains($0) }) {
                return (false, "This click (\"\(lab.out)\") would \(w) something. Ask the user first; call again with confirmed=true only after they say yes.")
            }
        }
        let t = esc(text).replacingOccurrences(of: "'", with: "\\'")
        let body: String
        switch action {
        case "type":
            body = "e.focus(); const set = Object.getOwnPropertyDescriptor(e.__proto__, 'value'); if (set && set.set) set.set.call(e, '\(t)'); else e.value = '\(t)'; e.dispatchEvent(new Event('input', {bubbles:true})); e.dispatchEvent(new Event('change', {bubbles:true})); return 'typed';"
        case "select":
            body = "const o = [...e.options].find(o => o.text.trim().toLowerCase().includes('\(t.lowercased())')); if (!o) return 'no option like that'; e.value = o.value; e.dispatchEvent(new Event('change', {bubbles:true})); return 'chose ' + o.text.trim();"
        case "enter":
            body = "e.focus(); e.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter', bubbles:true})); if (e.form) e.form.requestSubmit ? e.form.requestSubmit() : e.form.submit(); return 'pressed Enter';"
        default:
            body = "e.scrollIntoView({block:'center'}); e.click(); return 'clicked';"
        }
        let js = "(() => { const e = document.querySelector('[data-plain-i=\"\(index)\"]'); if (!e) return 'no control \(index); read the page again'; \(body) })()"
        let r = script("tell application \"Ardia\" to execute (\(tabRef(id))) javascript \"\(esc(js))\"")
        guard r.ok else { return (false, "Ardia didn't do it: \(r.out)") }
        Thread.sleep(forTimeInterval: 1.2)
        return (true, r.out + "\n\nThe page now:\n" + read(id))
    }
}

/// The `ardia browse` command: the agent-browser command set driving the user's Ardia, in background tabs
/// of its own session (keyed on the working folder, so Wren keeps one session and its tab across calls).
enum ArdiaCLI {
    static var binary: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [home + "/.local/bin/ardia", "/opt/homebrew/bin/ardia", "/usr/local/bin/ardia"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }
    /// Self-tests keep their session state in a folder of their own.
    static var sessionOverride: URL?
    /// The chat or background task a call comes from (the app passes it as `_session`): each one gets its
    /// own session folder, so its own tab, and two tasks never drive the same tab.
    @TaskLocal static var sessionKey: String?
    static var session: URL {
        if let sessionOverride { return sessionOverride }
        var d = PlainPaths.directory.appendingPathComponent("ardia-session", isDirectory: true)
        if let key = sessionKey?.filter({ $0.isLetter || $0.isNumber || $0 == "-" }).prefix(64), !key.isEmpty {
            d = d.appendingPathComponent(String(key), isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    /// Commands that only look: navigating to a page, reading it, listing its controls or tabs.
    static let looks: Set<String> = ["open", "goto", "navigate", "visit", "read", "read-urls", "snapshot", "snap", "links", "query", "form",
                                     "get", "text", "tab", "back", "forward", "reload", "refresh", "scroll", "wait", "is", "find", "a11y", "here"]

    static func sessionName(_ folder: URL) -> String {
        "plain-" + String(SHA256.hash(data: Data(folder.standardizedFileURL.path.utf8)).prefix(5).map { String(format: "%02x", $0) }.joined())
    }

    /// Self-tests stand in for the ardia command here: (arguments, stdin) → (exit 0, output).
    static var fake: (([String], String?) -> (ok: Bool, out: String))?

    /// Runs `ardia browse <args>` against Ardia itself. Everything else goes through `Browser.run`, which
    /// picks Ardia or a Chromium browser (Dia) by the owner's setting. Output is cut at `cap` characters
    /// (nil keeps all of it, for --json).
    static func run(_ args: [String], input: String? = nil, timeout: TimeInterval = 120, directory: URL? = nil, cap: Int? = 14_000) -> (ok: Bool, out: String) {
        if let fake { let r = fake(args, input); return (r.ok, cap.map { String(r.out.prefix($0)) } ?? r.out) }
        guard let bin = binary else { return (false, "The ardia command isn't installed.") }
        let folder = directory ?? session
        // A named session per folder: left out, ardia picks one per calling process, so a test run or a
        // restarted engine would lose its tab, and Media's own download session could share Wren's.
        let r = spawn(bin, ["browse"] + args, env: ["AGENT_BROWSER_SESSION": sessionName(folder)], input: input, timeout: timeout, directory: folder)
        if r.timedOut { return (false, "Ardia didn't finish in \(Int(timeout))s.") }
        return (r.ok, cap.map { String(r.out.prefix($0)) } ?? r.out)
    }

    /// Runs a program with a time limit, stdout then stderr in one text.
    static func spawn(_ bin: String, _ args: [String], env extra: [String: String] = [:], input: String? = nil, timeout: TimeInterval, directory: URL? = nil) -> (ok: Bool, out: String, timedOut: Bool) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = args
        if let directory { p.currentDirectoryURL = directory }
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = (env["PATH"] ?? "") + ":/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin"
        for (k, v) in extra { env[k] = v }
        p.environment = env
        let out = Pipe(), err = Pipe(), inp = Pipe()
        p.standardOutput = out; p.standardError = err; p.standardInput = inp
        do { try p.run() } catch { return (false, "\(error)", false) }
        if let input { inp.fileHandleForWriting.write(Data(input.utf8)) }
        try? inp.fileHandleForWriting.close()
        var data = Data(), errData = Data()
        let reader = Thread { data = out.fileHandleForReading.readDataToEndOfFile() }
        let errReader = Thread { errData = err.fileHandleForReading.readDataToEndOfFile() }
        reader.start(); errReader.start()
        let deadline = Date().addingTimeInterval(timeout)
        while p.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        if p.isRunning { p.terminate(); return (false, "", true) }
        while !reader.isFinished || !errReader.isFinished { Thread.sleep(forTimeInterval: 0.02) }
        let o = String(decoding: data, as: UTF8.self)
        let e = String(decoding: errData, as: UTF8.self)
        let text = (o + (e.isEmpty ? "" : "\n" + e)).trimmingCharacters(in: .whitespacesAndNewlines)
        return (p.terminationStatus == 0, text, false)
    }
}
