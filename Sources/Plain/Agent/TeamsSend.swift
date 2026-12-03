import AppKit
import ApplicationServices
import Foundation

/// Teams messages from the owner's own account, never sent blind. Two steps, two tools:
/// `teams_draft` opens the chat or channel, types the message, turns each @Name into a real mention tag
/// by picking it from Teams' list, and reads the message box back; `teams_send` (which always asks the
/// owner, showing that exact text) checks the box still holds it, sends, and looks for it in the thread.
/// It goes through the Teams app first and Teams on the web in Ardia when the app can't do it.
/// Anything that can't be read back is never offered for sending: the tool says what failed instead.

/// What a message box holds, read back from Teams: its text (mention tags read as the person's name)
/// and the names shown as real mention tags.
struct ComposerReading: Equatable {
    var text: String
    var mentions: [String]
}

/// One way into Teams. Each step returns nil when it worked, else what went wrong in plain words.
protocol TeamsRoute: AnyObject {
    var name: String { get }
    /// Nil when this route can be tried now; otherwise why not.
    var unavailable: String? { get }
    func open(_ to: String) async -> String?
    func clear() async -> String?
    func type(_ text: String) async -> String?
    /// Types @ and the name, then picks the person from Teams' mention list.
    func mention(_ name: String) async -> String?
    func read() async -> ComposerReading?
    func send() async -> String?
    /// The texts of the latest messages in the open chat or channel.
    func thread() async -> [String]
}

struct TeamsComposed: Equatable {
    var id: String
    var to: String
    var text: String
    var mentions: [String]
    var route: String
    var at: Date
    var sent = false
}

enum TeamsSend {
    enum Piece: Equatable { case text(String), mention(String) }

    /// The routes tried in order: the Teams app, then Teams on the web in Ardia. Tests swap in fakes.
    static var routes: () -> [TeamsRoute] = { [TeamsApp(), TeamsWeb()] }
    static var pause: (Double) async -> Void = { s in try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }

    private static let lock = NSLock()
    private static var drafts: [String: TeamsComposed] = [:]

    static func saved(_ id: String) -> TeamsComposed? { lock.lock(); defer { lock.unlock() }; return drafts[id] }
    static func save(_ d: TeamsComposed) {
        lock.lock(); defer { lock.unlock() }
        drafts = drafts.filter { Date().timeIntervalSince($0.value.at) < 6 * 3600 }
        drafts[d.id] = d
    }

    // MARK: Text

    static func tidy(_ s: String) -> String {
        s.precomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: "\u{200b}", with: "")
            .replacingOccurrences(of: "\u{feff}", with: "")
            .replacingOccurrences(of: "[‘’]", with: "'", options: .regularExpression)
            .replacingOccurrences(of: "[“”]", with: "\"", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Spacing between text runs differs between the app and the web, so it doesn't count.
    static func squash(_ s: String) -> String { tidy(s).replacingOccurrences(of: " ", with: "") }

    /// The message as it should read once each @Name is a tag (Teams shows a tag as the name alone).
    static func expected(_ text: String, mentions: [String]) -> String {
        mentions.reduce(tidy(text)) { $0.replacingOccurrences(of: "@" + tidy($1), with: tidy($1)) }
    }

    /// The text split into what is typed and which @mentions are picked, in order. A mention named in
    /// `mentions` but not written as @Name in the text goes at the start.
    static func pieces(_ text: String, mentions: [String]) -> [Piece] {
        var out: [Piece] = []
        var rest = Substring(text)
        let names = mentions.map(tidy).filter { !$0.isEmpty }
        let missing = names.filter { !text.contains("@" + $0) }
        for m in missing { out.append(.mention(m)); out.append(.text(" ")) }
        while !rest.isEmpty {
            let next = names.compactMap { n in rest.range(of: "@" + n).map { (n, $0) } }.min { $0.1.lowerBound < $1.1.lowerBound }
            guard let (name, range) = next else { out.append(.text(String(rest))); break }
            if range.lowerBound > rest.startIndex { out.append(.text(String(rest[rest.startIndex..<range.lowerBound]))) }
            out.append(.mention(name))
            rest = rest[range.upperBound...]
        }
        return out
    }

    /// Why the box doesn't hold the message, or nil when it does, with every mention a real tag.
    static func problem(_ r: ComposerReading?, text: String, mentions: [String]) -> String? {
        guard let r else { return "Plain couldn't read the message box back" }
        if squash(r.text).isEmpty { return "the message box is empty, so the message was never typed in" }
        let want = expected(text, mentions: mentions)
        if squash(r.text) != squash(want) && squash(r.text) != squash(text) {
            return "the message box holds \"\(tidy(r.text).prefix(300))\", not \"\(want.prefix(300))\""
        }
        let tags = Set(r.mentions.map { squash($0).lowercased() })
        for m in mentions.map(tidy) where !tags.contains(squash(m).lowercased()) || tidy(r.text).contains("@" + m) {
            return "@\(m) is plain text, not a mention tag: Teams didn't turn it into a tag"
        }
        return nil
    }

    // MARK: Draft

    /// Types the message on one route and reads it back. Tries a second time from an empty box.
    static func compose(_ route: TeamsRoute, to: String, text: String, mentions: [String]) async -> (ComposerReading?, String?) {
        if let why = route.unavailable { return (nil, why) }
        if let why = await route.open(to) { return (nil, why) }
        var last: String?
        for _ in 0..<2 {
            if let why = await route.clear() { return (nil, why) }
            var failed: String?
            for piece in pieces(text, mentions: mentions) {
                switch piece {
                case .text(let t): failed = await route.type(t)
                case .mention(let m): failed = await route.mention(m)
                }
                if failed != nil { break }
            }
            await pause(0.6)
            let reading = await route.read()
            last = failed ?? problem(reading, text: text, mentions: mentions)
            if last == nil { return (reading, nil) }
        }
        _ = await route.clear()
        return (nil, last)
    }

    /// Types and reads back on the first route that can: the saved draft, or every route's failure.
    static func prepare(to: String, text: String, mentions: [String]) async -> (draft: TeamsComposed?, reading: ComposerReading?, failure: String) {
        let to = tidy(to), text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !to.isEmpty else { return (nil, nil, "Say who or which chat or channel it goes to.") }
        guard !text.isEmpty else { return (nil, nil, "The message is empty.") }
        guard text.count <= 10_000 else { return (nil, nil, "That's too long for one Teams message.") }
        let mentions = mentions.map(tidy).filter { !$0.isEmpty }
        var failures: [String] = []
        for route in routes() {
            let (reading, why) = await compose(route, to: to, text: text, mentions: mentions)
            guard let reading else { failures.append("\(route.name): \(why ?? "it didn't work")."); continue }
            let d = TeamsComposed(id: "t" + UUID().uuidString.prefix(8).lowercased(), to: to, text: text, mentions: mentions, route: route.name, at: Date())
            save(d)
            return (d, reading, "")
        }
        return (nil, nil, "Couldn't compose it in Teams, so nothing was offered for sending and nothing was sent. " + failures.joined(separator: " "))
    }

    static func draft(to: String, text: String, mentions: [String]) async -> ToolResult {
        let (d, reading, failure) = await prepare(to: to, text: text, mentions: mentions)
        guard let d, let reading else { return .fail(failure) }
        let tags = reading.mentions.isEmpty ? "" : " Mention tags: \(reading.mentions.joined(separator: ", "))."
        return .done("Typed it in Teams for \(d.to), not sent",
                     "Typed in \(d.route) for \(d.to) and read back. Not sent.\nThe box holds: \(tidy(reading.text))\(tags)\nDraft id: \(d.id)\nTo send, call teams_send {draft: \"\(d.id)\", to: \"\(d.to)\", text} with exactly this text: \(d.text)\nThe owner then sees it and approves it.")
    }

    // MARK: Send

    static func send(draft id: String, to: String, text: String) async -> ToolResult {
        guard let d = saved(id) else { return .fail("Not sent: there's no Teams draft \(id). Compose it with teams_draft first.") }
        guard !d.sent else { return .fail("Not sent again: draft \(id) was already sent.") }
        guard tidy(to) == d.to, squash(text) == squash(d.text) else {
            return .fail("Not sent: that isn't the message typed and checked in Teams (draft \(id) is to \(d.to): \"\(d.text.prefix(200))\"). Compose it again with teams_draft.")
        }
        guard let route = routes().first(where: { $0.name == d.route }) else { return .fail("Not sent: \(d.route) isn't available now.") }
        let reading = await route.read()
        if let why = problem(reading, text: d.text, mentions: d.mentions) {
            return .fail("Not sent: the message box changed since it was checked (\(why)). Compose it again with teams_draft.")
        }
        guard Outbound.allow("Teams", to: d.to, d.text) else { return .done("Test run: not sent to \(d.to) on Teams") }
        let before = await route.thread()
        let mark = squash(expected(d.text, mentions: d.mentions)).lowercased()
        let seen = { (list: [String]) in list.filter { squash($0).lowercased().contains(mark.prefix(120)) }.count }
        if let why = await route.send() { return .fail("Not sent: \(why).") }
        var updated = d; updated.sent = true; save(updated)
        for _ in 0..<10 {
            await pause(1)
            let after = await route.thread()
            if seen(after) > seen(before) { return .done("Sent on Teams to \(d.to)", "Sent on Teams to \(d.to) and it shows in the thread: \(d.text)") }
        }
        return .done("Sent on Teams to \(d.to), not yet seen in the thread",
                     "Pressed Send in \(d.route) for \(d.to), but the message didn't show in the thread within 10 seconds. Tell the owner to check Teams; don't send it again.")
    }
}

// MARK: - The Teams app, through Accessibility

/// Drives the Teams app through Accessibility, in Plain (which holds the permission). Typing needs
/// Teams in front, so each step brings it forward first.
final class TeamsApp: TeamsRoute {
    static let bundle = "com.microsoft.teams2"
    let name = "the Teams app"

    var unavailable: String? {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundle) != nil else { return "Teams isn't installed" }
        return Computer.canControl ? nil : "Plain needs Accessibility permission (System Settings → Privacy & Security → Accessibility)"
    }

    private func attr(_ e: AXUIElement, _ k: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil }
    private func str(_ e: AXUIElement, _ k: String) -> String { (attr(e, k) as? String) ?? "" }
    private func children(_ e: AXUIElement) -> [AXUIElement] { (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
    private func label(_ e: AXUIElement) -> String {
        [kAXTitleAttribute, kAXDescriptionAttribute, "AXPlaceholderValue", kAXHelpAttribute].map { str(e, $0) }.first { !$0.isEmpty } ?? ""
    }

    private var running: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundle).first }

    private func window() -> AXUIElement? {
        guard let app = running else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        if let w = attr(root, kAXFocusedWindowAttribute) { return (w as! AXUIElement) }
        return (attr(root, kAXWindowsAttribute) as? [AXUIElement])?.first
    }

    private func all(_ root: AXUIElement, limit: Int = 4000) -> [AXUIElement] {
        var out: [AXUIElement] = [], queue = [root]
        while !queue.isEmpty, out.count < limit {
            let e = queue.removeFirst()
            out.append(e)
            queue.append(contentsOf: children(e))
        }
        return out
    }

    private func front() async -> Bool {
        if running == nil, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundle) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        }
        for _ in 0..<30 {
            if let app = running {
                app.activate()
                if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.bundle, window() != nil { return true }
            }
            await TeamsSend.pause(0.5)
        }
        return false
    }

    private func press(_ e: AXUIElement) {
        if AXUIElementPerformAction(e, kAXPressAction as CFString) == .success { return }
        var pos = CGPoint.zero, size = CGSize.zero
        if let p = attr(e, kAXPositionAttribute) { AXValueGetValue(p as! AXValue, .cgPoint, &pos) }
        if let s = attr(e, kAXSizeAttribute) { AXValueGetValue(s as! AXValue, .cgSize, &size) }
        Computer.click(CGPoint(x: pos.x + size.width / 2, y: pos.y + size.height / 2), points: true)
    }

    private static let boxNames = try! NSRegularExpression(pattern: "type a (new )?message|reply|start a post|post in|new conversation", options: .caseInsensitive)

    /// The message box: a text area named like Teams' composer, the focused one first.
    private func composer() -> AXUIElement? {
        guard let w = window() else { return nil }
        let boxes = all(w).filter { e in
            let role = str(e, kAXRoleAttribute)
            let l = label(e)
            return ["AXTextArea", "AXTextField"].contains(role) && Self.boxNames.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) != nil
        }
        return boxes.first { (attr($0, kAXFocusedAttribute) as? Bool) == true } ?? boxes.last
    }

    private func focusBox() async -> AXUIElement? {
        guard await front(), let box = composer() else { return nil }
        AXUIElementSetAttributeValue(box, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        press(box)
        await TeamsSend.pause(0.2)
        return box
    }

    func open(_ to: String) async -> String? {
        guard await front(), let w = window() else { return "Teams didn't open" }
        let want = TeamsSend.tidy(to).lowercased()
        guard let search = all(w).first(where: { e in
            ["AXTextField", "AXSearchField", "AXComboBox"].contains(str(e, kAXRoleAttribute)) && label(e).lowercased().contains("search")
        }) else { return "Plain couldn't find Teams' search box" }
        AXUIElementSetAttributeValue(search, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        press(search)
        _ = Computer.key("cmd+a"); _ = Computer.key("delete")
        Computer.type(to)
        await TeamsSend.pause(1.8)
        guard let w2 = window() else { return "Teams closed" }
        let picks = all(w2).filter { e in
            let role = str(e, kAXRoleAttribute)
            guard ["AXMenuItem", "AXCell", "AXRow", "AXButton", "AXLink", "AXGroup", "AXStaticText"].contains(role), e != search else { return false }
            let l = TeamsSend.tidy(label(e).isEmpty ? str(e, kAXValueAttribute) : label(e)).lowercased()
            return l == want || l.hasPrefix(want + " ") || l.hasPrefix(want + ",")
        }
        guard let pick = picks.first else { _ = Computer.key("escape"); return "Teams' search didn't offer \(to)" }
        press(pick)
        await TeamsSend.pause(2.5)
        guard composer() != nil, let w3 = window(),
              all(w3).contains(where: { TeamsSend.tidy(label($0).isEmpty ? str($0, kAXValueAttribute) : label($0)).lowercased().contains(want) })
        else { return "Plain couldn't tell that \(to) opened, or it has no message box" }
        return nil
    }

    func clear() async -> String? {
        guard await focusBox() != nil else { return "Plain couldn't find the message box" }
        _ = Computer.key("cmd+a"); _ = Computer.key("delete")
        return nil
    }

    func type(_ text: String) async -> String? {
        guard await focusBox() != nil else { return "Plain couldn't find the message box" }
        // A typed Return would send, so new lines go in with Shift-Return.
        for (i, line) in text.components(separatedBy: "\n").enumerated() {
            if i > 0 { _ = Computer.key("shift+return") }
            if !line.isEmpty { Computer.type(line) }
        }
        return nil
    }

    func mention(_ name: String) async -> String? {
        guard await focusBox() != nil else { return "Plain couldn't find the message box" }
        Computer.type("@" + name)
        await TeamsSend.pause(1.8)
        guard let w = window() else { return "Teams closed" }
        let want = TeamsSend.tidy(name).lowercased()
        let options = all(w).filter { e in
            ["AXMenuItem", "AXCell", "AXRow", "AXButton", "AXGroup"].contains(str(e, kAXRoleAttribute))
                && TeamsSend.tidy(label(e)).lowercased().hasPrefix(want)
        }
        guard let option = options.first else { return "Teams didn't offer \(name) in its mention list" }
        press(option)
        await TeamsSend.pause(0.6)
        return nil
    }

    func read() async -> ComposerReading? {
        guard let box = composer() else { return nil }
        let inside = all(box, limit: 600).dropFirst()
        var text = str(box, kAXValueAttribute)
        if text.isEmpty {
            text = inside.filter { str($0, kAXRoleAttribute) == "AXStaticText" }.map { str($0, kAXValueAttribute) }.joined()
        }
        // A tag is an element inside the box that calls itself a mention.
        let tags = inside.compactMap { e -> String? in
            let marks = [str(e, kAXRoleDescriptionAttribute), str(e, "AXDOMClassList"), str(e, kAXSubroleAttribute), str(e, "AXDOMIdentifier")]
                + ((attr(e, "AXDOMClassList") as? [String]) ?? [])
            guard marks.contains(where: { $0.lowercased().contains("mention") }) else { return nil }
            let own = label(e).isEmpty ? str(e, kAXValueAttribute) : label(e)
            let t = own.isEmpty ? all(e, limit: 40).map { str($0, kAXValueAttribute) }.joined() : own
            return t.isEmpty ? nil : TeamsSend.tidy(t)
        }
        return ComposerReading(text: text, mentions: tags)
    }

    func send() async -> String? {
        guard await front(), let w = window() else { return "Teams isn't open" }
        if let button = all(w).first(where: { str($0, kAXRoleAttribute) == "AXButton" && label($0).lowercased().hasPrefix("send") }) {
            press(button); return nil
        }
        guard await focusBox() != nil else { return "Plain couldn't find the message box" }
        return Computer.key("return") ? nil : "Plain couldn't press Return"
    }

    func thread() async -> [String] {
        guard let w = window() else { return [] }
        let skip = Set(composer().map { all($0, limit: 600) } ?? [])
        return Array(all(w).filter { str($0, kAXRoleAttribute) == "AXStaticText" && !skip.contains($0) }
            .map { str($0, kAXValueAttribute) }.filter { !$0.isEmpty }.suffix(300))
    }
}

// MARK: - Teams on the web, in the owner's Ardia

/// Teams on the web in a background tab of the owner's own Ardia (signed in), through `ardia browse`.
final class TeamsWeb: TeamsRoute {
    let name = "Teams on the web (Ardia)"
    static let box = #"[data-tid="ckeditor"][contenteditable="true"], div[role="textbox"][contenteditable="true"]"#
    var unavailable: String? { ArdiaCLI.binary == nil ? "the ardia command isn't installed" : nil }

    private func run(_ args: [String], timeout: TimeInterval = 40) -> (ok: Bool, out: String) { ArdiaCLI.run(args, timeout: timeout) }
    private func eval(_ js: String) -> String? {
        let r = run(["eval", "-b", Data(js.utf8).base64EncodedString()])
        return r.ok ? r.out : nil
    }
    private func js(_ s: String) -> String {
        let d = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
        return String(String(decoding: d, as: UTF8.self).dropFirst().dropLast())
    }

    func open(_ to: String) async -> String? {
        if !(eval("location.host") ?? "").contains("teams.microsoft") {
            guard run(["open", "https://teams.microsoft.com/v2/"], timeout: 60).ok else { return "Ardia couldn't open Teams" }
            _ = run(["wait", Self.box.components(separatedBy: ",")[0], "--timeout", "30000"], timeout: 45)
        }
        let search = #"#ms-searchux-input, input[type="search"], input[placeholder^="Search"]"#
        guard run(["fill", search, to]).ok else { return "Plain couldn't find Teams' search box (is the owner signed in to Teams in Ardia?)" }
        await TeamsSend.pause(1.8)
        let pick = run(["find", "role", "option", "click", "--name", to])
        if !pick.ok, !run(["find", "text", to, "click", "--exact"]).ok { return "Teams' search didn't offer \(to)" }
        await TeamsSend.pause(2.5)
        guard run(["is", "visible", Self.box]).ok else { return "\(to) opened without a message box" }
        return nil
    }

    func clear() async -> String? {
        guard run(["focus", Self.box]).ok else { return "Plain couldn't find the message box" }
        _ = run(["press", "Meta+a"]); _ = run(["press", "Backspace"])
        return nil
    }

    func type(_ text: String) async -> String? {
        guard run(["focus", Self.box]).ok else { return "Plain couldn't find the message box" }
        for (i, line) in text.components(separatedBy: "\n").enumerated() {
            if i > 0, !run(["press", "Shift+Enter"]).ok { return "Plain couldn't start a new line" }
            if !line.isEmpty, !run(["keyboard", "type", line]).ok { return "Plain couldn't type in the message box" }
        }
        return nil
    }

    func mention(_ name: String) async -> String? {
        guard run(["keyboard", "type", "@" + name]).ok else { return "Plain couldn't type in the message box" }
        await TeamsSend.pause(1.8)
        if run(["find", "role", "option", "click", "--name", name]).ok { await TeamsSend.pause(0.6); return nil }
        return "Teams didn't offer \(name) in its mention list"
    }

    func read() async -> ComposerReading? {
        let script = """
        (() => { const boxes = [...document.querySelectorAll(\(js(Self.box)))]; const b = boxes[boxes.length - 1];
          if (!b) return null;
          const tags = [...b.querySelectorAll('[itemtype*="Mention" i], [data-itemtype*="mention" i], [class*="mention" i]')].map(e => e.innerText.trim()).filter(Boolean);
          return JSON.stringify({ text: b.innerText, mentions: tags }); })()
        """
        guard let out = eval(script), let start = out.firstIndex(of: "{"), let end = out.lastIndex(of: "}") else { return nil }
        var raw = String(out[start...end])
        if let unquoted = try? JSONSerialization.jsonObject(with: Data(("[" + out.trimmingCharacters(in: .whitespacesAndNewlines) + "]").utf8)) as? [String], let first = unquoted.first { raw = first }
        guard let obj = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else { return nil }
        return ComposerReading(text: obj["text"] as? String ?? "", mentions: obj["mentions"] as? [String] ?? [])
    }

    func send() async -> String? {
        let button = #"[data-tid="newMessageCommands-send"], button[name="send"], button[aria-label^="Send"]"#
        return run(["click", button]).ok ? nil : "Plain couldn't press Teams' Send button"
    }

    func thread() async -> [String] {
        let script = #"JSON.stringify([...document.querySelectorAll('[data-tid="chat-pane-message"], [data-tid="message-body"], [id^="content-"]')].slice(-40).map(e => e.innerText))"#
        guard let out = eval(script) else { return [] }
        let raw = (try? JSONSerialization.jsonObject(with: Data(("[" + out + "]").utf8)) as? [String])?.first ?? out
        return (try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String]) ?? []
    }
}
