import AppKit
import ApplicationServices
import Foundation

/// `whatsapp_download`: gets a WhatsApp file that was shared but never downloaded to this Mac, so
/// docs_read can read it. If it's already here, that's the answer and WhatsApp isn't touched. Otherwise
/// Plain brings WhatsApp forward, opens the chat through WhatsApp's own search (typing only into the
/// search field, never the message box, and pressing nothing that sends), finds the file's bubble by its
/// name, presses its download button, and waits for the file to land in WhatsApp's media folder.
/// The database and folder sit behind `WhatsAppStore` and the app behind `WhatsAppAX`; tests use fakes.

/// A file in a WhatsApp chat, from WhatsApp's own database.
struct WAMedia: Equatable {
    var chat: String
    var jid: String
    var title: String
    var message: String     // the message's id (ZSTANZAID)
    var at: Date
    /// Where WhatsApp keeps it once downloaded (absolute), when it knows.
    var path: String?
}

protocol WhatsAppStore: AnyObject {
    /// The chat meant by a name (or part of it) or a jid: (name, jid).
    func chat(_ q: String) -> (name: String, jid: String)?
    /// Files in that chat, newest first.
    func media(chat: String) -> [WAMedia]
    func exists(_ path: String) -> Bool
    /// A file with this extension that appeared in the chat's media folder since `since`.
    func arrived(jid: String, ext: String, since: Date) -> String?
}

/// One element of an app's accessibility tree.
protocol WANode: AnyObject {
    var role: String { get }
    /// Title, description, placeholder or help: whatever names it.
    var label: String { get }
    var value: String { get }
    var children: [WANode] { get }
    /// AXPress (or a click in its middle). False when nothing could be pressed.
    func press() -> Bool
    func same(_ other: WANode) -> Bool
}

protocol WhatsAppAX: AnyObject {
    /// Nil when WhatsApp can be driven now; otherwise why not.
    var unavailable: String? { get }
    /// Opens or brings WhatsApp to the front; false when it never came.
    func front() async -> Bool
    func window() -> WANode?
    /// Focuses `field`, checks it really has focus, clears it and types `text`. False if focus went elsewhere.
    func type(_ text: String, into field: WANode) async -> Bool
    /// Scrolls `area` up a page (to older messages). False when it can't.
    func scrollUp(_ area: WANode) -> Bool
}

enum WhatsAppDownload {
    static var store: () -> WhatsAppStore = { LiveWhatsAppStore() }
    static var app: () -> WhatsAppAX = { LiveWhatsAppAX() }
    static var pause: (Double) async -> Void = { s in try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
    static var now: () -> Date = { Date() }
    /// How long to wait for the file after pressing download, in one-second polls.
    static var waitSeconds = 60
    static let pagesBack = 12

    // MARK: Matching

    static func norm(_ s: String) -> String {
        s.precomposedStringWithCompatibilityMapping.lowercased()
            .replacingOccurrences(of: "\u{00a0}", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The file meant: by message id first, then exact file name, then a name that contains it.
    static func pick(_ list: [WAMedia], message: String, file: String) -> WAMedia? {
        if !message.isEmpty, let m = list.first(where: { $0.message == message }) { return m }
        let f = norm(file)
        guard !f.isEmpty else { return nil }
        return list.first { norm($0.title) == f }
            ?? list.first { norm(($0.title as NSString).deletingPathExtension) == norm((file as NSString).deletingPathExtension) }
            ?? list.first { norm($0.title).contains(f) }
    }

    static func local(_ m: WAMedia, _ s: WhatsAppStore) -> String? {
        guard let p = m.path, !p.isEmpty, s.exists(p) else { return nil }
        return p
    }

    static func json(_ d: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    static func ready(_ m: WAMedia, _ path: String, _ status: String) -> ToolResult {
        let out: [String: Any] = ["status": status, "chat": m.chat, "file": m.title, "message": m.message, "path": path,
                                  "next": "docs_read {\"path\": \"\(path)\"}"]
        return .done(status == "downloaded" ? "Downloaded \(m.title) from WhatsApp" : "\(m.title) is on this Mac", json(out))
    }

    /// The arguments that download `m`, for whatsapp_files and docs_read to hand on.
    static func call(chat: String, file: String, message: String) -> String {
        var d: [String: String] = ["chat": chat, "file": file]
        if !message.isEmpty { d["message"] = message }
        return "whatsapp_download " + ((try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? "")
    }

    // MARK: The tool

    static func run(chat q: String, message: String, file: String) async -> ToolResult {
        let s = store()
        guard !q.isEmpty else { return .fail("Say which chat: its name as WhatsApp shows it (or its jid).") }
        guard !message.isEmpty || !file.isEmpty else { return .fail("Say which file: its name (as whatsapp_files lists it) or its message id.") }
        guard let chat = s.chat(q) else { return .fail("No WhatsApp chat matches \"\(q)\". whatsapp_chats lists them.") }
        guard let m = pick(s.media(chat: chat.name), message: message, file: file) else {
            return .fail("No file \"\(file.isEmpty ? message : file)\" in \(chat.name) on WhatsApp. whatsapp_files {chat: \"\(chat.name)\"} lists what was shared there.")
        }
        // Already here: nothing to do in WhatsApp.
        if let p = local(m, s) { return ready(m, p, "already_downloaded") }

        let ax = app()
        if let why = ax.unavailable { return .fail("Couldn't download \(m.title): \(why).") }
        guard await ax.front(), ax.window() != nil else { return .fail("Couldn't download \(m.title): WhatsApp didn't open.") }
        let (why, chatList) = await open(chat.name, ax)
        if let why { return .fail("Couldn't download \(m.title): \(why).") }
        let started = now()
        if let why = await pressDownload(m.title, ax, avoid: chatList) { return .fail("Couldn't download \(m.title) from \(chat.name): \(why).") }

        let ext = (m.title as NSString).pathExtension.lowercased()
        for _ in 0..<waitSeconds {
            await pause(1)
            if let fresh = pick(s.media(chat: chat.name), message: m.message, file: m.title), let p = local(fresh, s) { return ready(fresh, p, "downloaded") }
            if !ext.isEmpty, let p = s.arrived(jid: chat.jid, ext: ext, since: started) { return ready(m, p, "downloaded") }
        }
        return .fail(json(["status": "timeout", "chat": chat.name, "file": m.title, "message": m.message,
                           "error": "Pressed download for \(m.title) in WhatsApp, but it hadn't arrived after \(waitSeconds) seconds. It may be large or WhatsApp may be offline. Call whatsapp_download again in a minute with the same arguments (it won't press again if the file is already here), or ask the owner to open it in WhatsApp."]))
    }

    // MARK: Driving WhatsApp

    static let composerNames = try! NSRegularExpression(pattern: "type a message|message composer|compose|write a message|^message$", options: .caseInsensitive)
    static let searchRoles: Set<String> = ["AXTextField", "AXSearchField", "AXComboBox"]

    static func name(_ n: WANode) -> String { n.label.isEmpty ? n.value : n.label }

    static func isComposer(_ n: WANode) -> Bool {
        let l = n.label
        return n.role == "AXTextArea" || composerNames.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) != nil
    }

    /// Every element under `root`, breadth first, with its ancestors (nearest last).
    static func walk(_ root: WANode, limit: Int = 6000) -> [(node: WANode, up: [WANode])] {
        var out: [(WANode, [WANode])] = [], queue: [(WANode, [WANode])] = [(root, [])]
        while !queue.isEmpty, out.count < limit {
            let (n, up) = queue.removeFirst()
            out.append((n, up))
            queue.append(contentsOf: n.children.map { ($0, up + [n]) })
        }
        return out
    }

    /// The chat list's search field: a text or search field named like search, never the message box.
    static func searchField(_ w: WANode) -> WANode? {
        walk(w).map(\.node).first { searchRoles.contains($0.role) && !isComposer($0) && norm($0.label).contains("search") }
    }

    static let lists: Set<String> = ["AXScrollArea", "AXList", "AXTable", "AXOutline", "AXCollection"]

    /// Opens the chat by searching for it and pressing its row. Types into the search field only.
    /// Returns what went wrong, and the chat list (so its previews aren't taken for the file's bubble).
    static func open(_ chat: String, _ ax: WhatsAppAX) async -> (String?, WANode?) {
        guard let w = ax.window() else { return ("WhatsApp has no window", nil) }
        guard let field = searchField(w) else { return ("Plain couldn't find WhatsApp's search field", nil) }
        guard !isComposer(field) else { return ("Plain stopped: the field it found is the message box", nil) }
        guard await ax.type(chat, into: field) else { return ("WhatsApp's search field didn't take focus, so nothing was typed", nil) }
        await pause(1.5)
        guard let w2 = ax.window() else { return ("WhatsApp closed", nil) }
        let want = norm(chat)
        let tree = walk(w2)
        let rows = tree.map(\.node).filter { n in
            guard ["AXCell", "AXRow", "AXButton", "AXStaticText", "AXGroup", "AXLink"].contains(n.role), !searchRoles.contains(n.role), !isComposer(n) else { return false }
            let l = norm(name(n))
            return l == want || l.hasPrefix(want + ",") || l.hasPrefix(want + " ") || l.hasPrefix(want + "\n")
        }
        // Rows that can be pressed first; a label inside a row presses the row.
        guard let row = rows.first(where: { ["AXCell", "AXRow", "AXButton"].contains($0.role) }) ?? rows.first else {
            return ("WhatsApp's search didn't find the chat \(chat)", nil)
        }
        let list = tree.first { $0.node.same(row) }?.up.last { lists.contains($0.role) }
        guard row.press() else { return ("Plain couldn't press the chat \(chat) in WhatsApp's list", list) }
        await pause(2)
        guard let w3 = ax.window(), walk(w3).contains(where: { e in
            norm(name(e.node)).contains(want) && !searchRoles.contains(e.node.role) && !e.node.same(row) && !(list.map { l in e.up.contains { $0.same(l) } } ?? false)
        }) else { return ("Plain couldn't tell that \(chat) opened in WhatsApp", list) }
        return (nil, list)
    }

    static let downloadNames = try! NSRegularExpression(pattern: "download", options: .caseInsensitive)

    static func isDownload(_ n: WANode) -> Bool {
        let l = n.label
        return n.role == "AXButton" && downloadNames.firstMatch(in: l, range: NSRange(l.startIndex..., in: l)) != nil
    }

    /// Finds the file's bubble in the open chat (scrolling back a page at a time) and presses its
    /// download button. Never presses anything in or near the message box.
    static func pressDownload(_ title: String, _ ax: WhatsAppAX, avoid list: WANode? = nil) async -> String? {
        let want = norm(title), stem = norm((title as NSString).deletingPathExtension)
        for page in 0...pagesBack {
            guard let w = ax.window() else { return "WhatsApp closed" }
            let all = walk(w)
            let bubbles = all.filter { e in
                guard !searchRoles.contains(e.node.role), !isComposer(e.node), !e.up.contains(where: isComposer) else { return false }
                if let list, list.same(e.node) || e.up.contains(where: { $0.same(list) }) { return false }
                let l = norm(e.node.label) + " " + norm(e.node.value)
                return l.contains(want) || (stem.count >= 4 && l.contains(stem))
            }
            // The latest bubble with that name (lowest on screen comes last in the tree).
            for b in bubbles.reversed() {
                // Its download button: inside the bubble, else inside the message row around it, never
                // in the list holding every message.
                var scopes: [WANode] = [b.node]
                for a in b.up.reversed() {
                    if lists.contains(a.role) || a.role == "AXWindow" { break }
                    scopes.append(a)
                    if scopes.count > 3 { break }
                }
                for scope in scopes {
                    if let button = walk(scope, limit: 200).map(\.node).first(where: isDownload) {
                        return button.press() ? nil : "Plain found the download button but couldn't press it"
                    }
                }
            }
            // The bubble is there with no separate button: WhatsApp downloads a document when it's pressed.
            if let b = bubbles.last {
                return b.node.press() ? nil : "Plain found \(title) in the chat but no download button for it"
            }
            // Not on screen: older messages.
            guard page < pagesBack, let area = messageArea(all, avoid: list) else { break }
            guard ax.scrollUp(area) else { break }
            await pause(0.8)
        }
        return "Plain couldn't find \(title) in the chat's messages in WhatsApp (looked back \(pagesBack) pages). Ask the owner to scroll to it in WhatsApp, then call whatsapp_download again"
    }

    /// The scrolling list of messages: the scroll area holding the most elements that isn't the chat list.
    static func messageArea(_ all: [(node: WANode, up: [WANode])], avoid list: WANode?) -> WANode? {
        let areas = all.filter { $0.node.role == "AXScrollArea" }
        return areas.filter { a in !(list.map { l in a.node.same(l) || a.up.contains { $0.same(l) } || walk(a.node, limit: 3000).contains { $0.node.same(l) } } ?? false) }
            .map(\.node)
            .max { walk($0, limit: 3000).count < walk($1, limit: 3000).count }
    }
}

// MARK: - The real WhatsApp

final class LiveWhatsAppStore: WhatsAppStore {
    var db: String { Channels.whatsappDB }
    var base: String { (db as NSString).deletingLastPathComponent + "/Message/" }

    func chat(_ q: String) -> (name: String, jid: String)? {
        let rows = AppleMail.query(db, "SELECT IFNULL(ZPARTNERNAME,''), IFNULL(ZCONTACTJID,'') FROM ZWACHATSESSION WHERE ZPARTNERNAME IS NOT NULL AND ZPARTNERNAME != '' ORDER BY ZLASTMESSAGEDATE DESC LIMIT 800", [])
            .filter { $0.count == 2 }
        let t = q.trimmingCharacters(in: .whitespaces)
        if t.contains("@"), let r = rows.first(where: { $0[1] == t }) { return (r[0], r[1]) }
        let n = WhatsAppDownload.norm(t)
        guard !n.isEmpty else { return nil }
        let r = rows.first { WhatsAppDownload.norm($0[0]) == n } ?? rows.first { WhatsAppDownload.norm($0[0]).hasPrefix(n) } ?? rows.first { WhatsAppDownload.norm($0[0]).contains(n) }
        return r.map { ($0[0], $0[1]) }
    }

    func media(chat: String) -> [WAMedia] {
        AppleMail.query(db, """
            SELECT IFNULL(i.ZTITLE,''), IFNULL(i.ZMEDIALOCALPATH,''), IFNULL(m.ZSTANZAID,''), m.ZMESSAGEDATE, IFNULL(c.ZCONTACTJID,'')
            FROM ZWAMEDIAITEM i JOIN ZWAMESSAGE m ON m.Z_PK = i.ZMESSAGE JOIN ZWACHATSESSION c ON c.Z_PK = m.ZCHATSESSION
            WHERE c.ZPARTNERNAME = ? AND (i.ZMEDIALOCALPATH IS NOT NULL OR i.ZTITLE IS NOT NULL)
            ORDER BY m.ZMESSAGEDATE DESC LIMIT 400
            """, [chat]).filter { $0.count == 5 }.compactMap { r in
            let title = r[0].isEmpty ? (r[1] as NSString).lastPathComponent : r[0]
            guard !title.isEmpty else { return nil }
            return WAMedia(chat: chat, jid: r[4], title: title, message: r[2], at: Channels.coreDate(r[3]), path: r[1].isEmpty ? nil : base + r[1])
        }
    }

    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }

    func arrived(jid: String, ext: String, since: Date) -> String? {
        guard !jid.isEmpty else { return nil }
        let dir = URL(fileURLWithPath: base + "Media/" + jid, isDirectory: true)
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.creationDateKey, .isRegularFileKey]) else { return nil }
        var best: (String, Date)?
        for case let url as URL in e where url.pathExtension.lowercased() == ext {
            guard let v = try? url.resourceValues(forKeys: [.creationDateKey, .isRegularFileKey]), v.isRegularFile == true,
                  let made = v.creationDate, made >= since.addingTimeInterval(-2) else { continue }
            if best == nil || made > best!.1 { best = (url.path, made) }
        }
        return best?.0
    }
}

/// An element of a real app, through Accessibility.
final class AXNode: WANode {
    let e: AXUIElement
    init(_ e: AXUIElement) { self.e = e }

    private func attr(_ k: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil }
    private func str(_ k: String) -> String { (attr(k) as? String) ?? "" }

    var role: String { str(kAXRoleAttribute) }
    var label: String { [kAXTitleAttribute, kAXDescriptionAttribute, "AXPlaceholderValue", kAXHelpAttribute].map { str($0) }.first { !$0.isEmpty } ?? "" }
    var value: String { str(kAXValueAttribute) }
    var children: [WANode] { ((attr(kAXChildrenAttribute) as? [AXUIElement]) ?? []).map(AXNode.init) }
    func same(_ other: WANode) -> Bool { (other as? AXNode).map { CFEqual($0.e, e) } ?? false }

    var frame: CGRect? {
        guard let p = attr(kAXPositionAttribute), let s = attr(kAXSizeAttribute) else { return nil }
        var pos = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(p as! AXValue, .cgPoint, &pos); AXValueGetValue(s as! AXValue, .cgSize, &size)
        return CGRect(origin: pos, size: size)
    }

    func press() -> Bool {
        if AXUIElementPerformAction(e, kAXPressAction as CFString) == .success { return true }
        guard let f = frame, f.width > 0 else { return false }
        Computer.click(CGPoint(x: f.midX, y: f.midY), points: true)
        return true
    }

    func focus() { AXUIElementSetAttributeValue(e, kAXFocusedAttribute as CFString, kCFBooleanTrue) }
    var focused: Bool { (attr(kAXFocusedAttribute) as? Bool) == true }
}

final class LiveWhatsAppAX: WhatsAppAX {
    static let bundle = "net.whatsapp.WhatsApp"
    private var running: NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundle).first }

    var unavailable: String? {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundle) != nil else { return "WhatsApp isn't installed" }
        return Computer.canControl ? nil : "Plain needs Accessibility permission (System Settings → Privacy & Security → Accessibility)"
    }

    private var root: AXUIElement? { running.map { AXUIElementCreateApplication($0.processIdentifier) } }

    func window() -> WANode? {
        guard let root else { return nil }
        var v: AnyObject?
        if AXUIElementCopyAttributeValue(root, kAXFocusedWindowAttribute as CFString, &v) == .success, let w = v { return AXNode(w as! AXUIElement) }
        if AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &v) == .success, let ws = v as? [AXUIElement], let w = ws.first { return AXNode(w) }
        return nil
    }

    func front() async -> Bool {
        if running == nil, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundle) {
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
        }
        for _ in 0..<30 {
            if let app = running {
                app.activate()
                if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.bundle, window() != nil { return true }
            }
            await WhatsAppDownload.pause(0.5)
        }
        return false
    }

    /// The element with keyboard focus right now.
    private func focusedElement() -> AXUIElement? {
        guard let root else { return nil }
        var v: AnyObject?
        guard AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &v) == .success, let f = v else { return nil }
        return (f as! AXUIElement)
    }

    func type(_ text: String, into field: WANode) async -> Bool {
        guard let node = field as? AXNode, !WhatsAppDownload.isComposer(node) else { return false }
        node.focus()
        _ = node.press()
        await WhatsAppDownload.pause(0.3)
        // Keys go wherever focus is, so type only when it's provably the search field: a stray Return in
        // the message box would send.
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.bundle,
              let f = focusedElement() else { return false }
        let now = AXNode(f)
        guard CFEqual(f, node.e) || (!WhatsAppDownload.isComposer(now) && WhatsAppDownload.norm(now.label).contains("search")) else { return false }
        _ = Computer.key("cmd+a"); _ = Computer.key("delete")
        Computer.type(text)
        return true
    }

    func scrollUp(_ area: WANode) -> Bool {
        guard let a = area as? AXNode else { return false }
        // The scroll bar when it takes a value, else the wheel over the list.
        var v: AnyObject?
        if AXUIElementCopyAttributeValue(a.e, kAXVerticalScrollBarAttribute as CFString, &v) == .success, let bar = v {
            let b = bar as! AXUIElement
            var cur: AnyObject?
            if AXUIElementCopyAttributeValue(b, kAXValueAttribute as CFString, &cur) == .success, let n = cur as? NSNumber, n.doubleValue > 0 {
                let next = NSNumber(value: max(0, n.doubleValue - 0.15))
                if AXUIElementSetAttributeValue(b, kAXValueAttribute as CFString, next) == .success { return true }
            }
        }
        guard let f = a.frame, f.width > 0 else { return false }
        let at = CGPoint(x: f.midX, y: f.midY)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: at, mouseButton: .left)?.post(tap: .cghidEventTap)
        CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: 25, wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
        return true
    }
}
