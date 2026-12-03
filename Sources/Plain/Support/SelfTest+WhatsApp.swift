import Foundation

/// whatsapp_download against a fake WhatsApp (an in-memory accessibility tree) and a fake database and
/// media folder: nothing here opens, reads or presses anything in the real WhatsApp.
extension SelfTest {
    final class FakeNode: WANode {
        let role: String, label: String
        var value: String
        var children: [WANode] = []
        var onPress: (() -> Void)?
        var presses = 0
        init(_ role: String, _ label: String = "", value: String = "", _ kids: [WANode] = [], press: (() -> Void)? = nil) {
            self.role = role; self.label = label; self.value = value; children = kids; onPress = press
        }
        func press() -> Bool { presses += 1; onPress?(); return true }
        func same(_ other: WANode) -> Bool { other === self }
    }

    final class FakeWAStore: WhatsAppStore {
        var chats: [(name: String, jid: String)] = []
        var items: [WAMedia] = []
        var files = Set<String>()
        /// After download is pressed: the file lands after this many looks.
        var landing: (path: String, message: String, after: Int)?
        func chat(_ q: String) -> (name: String, jid: String)? {
            chats.first { $0.jid == q || WhatsAppDownload.norm($0.name) == WhatsAppDownload.norm(q) }
                ?? chats.first { WhatsAppDownload.norm($0.name).contains(WhatsAppDownload.norm(q)) }
        }
        func media(chat: String) -> [WAMedia] {
            if var l = landing {
                l.after -= 1; landing = l
                if l.after <= 0, let i = items.firstIndex(where: { $0.message == l.message }) {
                    items[i].path = l.path; files.insert(l.path); landing = nil
                }
            }
            return items.filter { $0.chat == chat }
        }
        func exists(_ path: String) -> Bool { files.contains(path) }
        func arrived(jid: String, ext: String, since: Date) -> String? { nil }
    }

    final class FakeWhatsApp: WhatsAppAX {
        var root: FakeNode!
        var conversation = FakeNode("AXGroup", "Conversation")
        var search = FakeNode("AXTextField", "Search")
        var composer = FakeNode("AXTextArea", "Type a message")
        var typed: [(field: String, text: String)] = []
        var fronted = 0, scrolls = 0
        var opened: String?
        /// Messages per chat; `older` shows only after scrolling up.
        var bubbles: [String: [FakeNode]] = [:]
        var older: [String: [FakeNode]] = [:]
        var messages = FakeNode("AXScrollArea", "Messages")

        init(chats: [String], hasSearch: Bool = true) {
            let rows: [WANode] = chats.map { name in
                FakeNode("AXCell", name, [FakeNode("AXStaticText", name), FakeNode("AXStaticText", "📄 Course outline.pdf")])
            }
            let table = FakeNode("AXTable", "Chats", rows)
            for case let r as FakeNode in rows { r.onPress = { [unowned self] in self.show(r.label) } }
            let side = FakeNode("AXGroup", "Sidebar", (hasSearch ? [search] : []) + [FakeNode("AXScrollArea", "", [table])])
            root = FakeNode("AXWindow", "WhatsApp", [side, conversation])
        }

        func show(_ chat: String) {
            opened = chat
            messages.children = bubbles[chat] ?? []
            conversation.children = [FakeNode("AXStaticText", chat), messages, composer]
        }

        var unavailable: String? { nil }
        func front() async -> Bool { fronted += 1; return true }
        func window() -> WANode? { root }
        func type(_ text: String, into field: WANode) async -> Bool {
            typed.append((field.label, text)); return true
        }
        func scrollUp(_ area: WANode) -> Bool {
            scrolls += 1
            guard let chat = opened, let old = older[chat], !old.isEmpty else { return true }
            messages.children = old + messages.children
            older[chat] = []
            return true
        }
    }

    static func whatsappDownloadChecks() {
        let saved = (WhatsAppDownload.store, WhatsAppDownload.app, WhatsAppDownload.pause, WhatsAppDownload.waitSeconds)
        defer { WhatsAppDownload.store = saved.0; WhatsAppDownload.app = saved.1; WhatsAppDownload.pause = saved.2; WhatsAppDownload.waitSeconds = saved.3 }
        WhatsAppDownload.pause = { _ in }
        WhatsAppDownload.waitSeconds = 60
        let media = "/fake/Message/Media/123@g.us/a/b/"
        let at = Date(timeIntervalSince1970: 1_800_000_000)

        func setup() -> (FakeWAStore, FakeWhatsApp, FakeNode) {
            let store = FakeWAStore()
            store.chats = [("Class of 2026", "123@g.us"), ("Old group", "999@g.us")]
            store.items = [WAMedia(chat: "Class of 2026", jid: "123@g.us", title: "Course outline.pdf", message: "MSG1", at: at, path: nil),
                           WAMedia(chat: "Class of 2026", jid: "123@g.us", title: "Timetable.docx", message: "MSG2", at: at, path: media + "t.docx")]
            store.files = [media + "t.docx"]
            let wa = FakeWhatsApp(chats: ["Mum", "Class of 2026"])
            let download = FakeNode("AXButton", "Download")
            let bubble = FakeNode("AXGroup", "Document, Course outline.pdf, 2 MB", [FakeNode("AXStaticText", "Course outline.pdf"), download])
            download.onPress = { store.landing = (media + "c.pdf", "MSG1", 3) }
            wa.bubbles["Class of 2026"] = [FakeNode("AXGroup", "Good morning class"), FakeNode("AXGroup", "", [bubble])]
            WhatsAppDownload.store = { store }
            WhatsAppDownload.app = { wa }
            return (store, wa, download)
        }
        func obj(_ r: ToolResult) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(r.text.utf8)) as? [String: Any]) ?? [:] }

        // Already here: the path, and WhatsApp untouched.
        var (_, wa, download) = setup()
        let here = wait { await WhatsAppDownload.run(chat: "Class of 2026", message: "", file: "Timetable.docx") }
        check(here.ok && obj(here)["status"] as? String == "already_downloaded" && obj(here)["path"] as? String == media + "t.docx" && wa.fronted == 0 && wa.typed.isEmpty,
              "whatsapp download: a file already here short-circuits without touching WhatsApp", here.text)

        // Not here: opens the chat by search, presses the bubble's download, waits, returns the path.
        (_, wa, download) = setup()
        let got = wait { await WhatsAppDownload.run(chat: "class of 2026", message: "MSG1", file: "Course outline.pdf") }
        check(got.ok && obj(got)["status"] as? String == "downloaded" && obj(got)["path"] as? String == media + "c.pdf" && download.presses == 1 && wa.opened == "Class of 2026",
              "whatsapp download: opens the chat, presses download and returns the path", got.text)
        check(wa.typed.count == 1 && wa.typed[0].field == "Search" && wa.typed[0].text == "Class of 2026" && wa.composer.presses == 0,
              "whatsapp download: types only the chat name, only into the search field, never the message box", "\(wa.typed)")
        check((obj(got)["next"] as? String)?.contains("docs_read") == true, "whatsapp download: says to docs_read the path")

        // By file name alone, from further back: scrolls up to find it.
        (_, wa, download) = setup()
        wa.older["Class of 2026"] = wa.bubbles["Class of 2026"]
        wa.bubbles["Class of 2026"] = [FakeNode("AXGroup", "Newer message")]
        let back = wait { await WhatsAppDownload.run(chat: "Class of 2026", message: "", file: "course outline.pdf") }
        check(back.ok && wa.scrolls == 1 && download.presses == 1, "whatsapp download: scrolls back to an older file", back.text)

        // Pressed, but nothing arrives: a clean timeout that says what to do.
        (_, wa, download) = setup()
        download.onPress = {}
        WhatsAppDownload.waitSeconds = 5
        let late = wait { await WhatsAppDownload.run(chat: "Class of 2026", message: "MSG1", file: "Course outline.pdf") }
        WhatsAppDownload.waitSeconds = 60
        check(!late.ok && obj(late)["status"] as? String == "timeout" && (obj(late)["error"] as? String)?.contains("whatsapp_download again") == true && download.presses == 1,
              "whatsapp download: times out cleanly with what to do next", late.text)

        // Chats that can't be found.
        (_, wa, _) = setup()
        let nobody = wait { await WhatsAppDownload.run(chat: "Nobody", message: "", file: "x.pdf") }
        check(!nobody.ok && nobody.text.contains("No WhatsApp chat matches") && wa.fronted == 0, "whatsapp download: an unknown chat is an error before WhatsApp opens", nobody.text)
        (_, wa, _) = setup()
        wa.bubbles["Old group"] = []
        let old = wait { await WhatsAppDownload.run(chat: "Old group", message: "", file: "Course outline.pdf") }
        check(!old.ok && old.text.contains("No file"), "whatsapp download: a file not in that chat says so", old.text)
        let store3 = FakeWAStore()
        store3.chats = [("Old group", "999@g.us")]
        store3.items = [WAMedia(chat: "Old group", jid: "999@g.us", title: "Notes.pdf", message: "M9", at: at, path: nil)]
        WhatsAppDownload.store = { store3 }
        let missing = wait { await WhatsAppDownload.run(chat: "Old group", message: "", file: "Notes.pdf") }
        check(!missing.ok && missing.text.contains("search didn't find the chat Old group") && wa.composer.presses == 0,
              "whatsapp download: a chat WhatsApp's search doesn't offer is a clear error", missing.text)

        // No search field: nothing is typed anywhere, least of all the message box.
        (_, _, _) = setup()
        let blind = FakeWhatsApp(chats: ["Class of 2026"], hasSearch: false)
        blind.show("Class of 2026")
        WhatsAppDownload.app = { blind }
        let noSearch = wait { await WhatsAppDownload.run(chat: "Class of 2026", message: "MSG1", file: "Course outline.pdf") }
        check(!noSearch.ok && blind.typed.isEmpty && noSearch.text.contains("search field"), "whatsapp download: without a search field nothing is typed", noSearch.text)

        check(WhatsAppDownload.call(chat: "Class of 2026", file: "Course outline.pdf", message: "MSG1") == "whatsapp_download {\"chat\":\"Class of 2026\",\"file\":\"Course outline.pdf\",\"message\":\"MSG1\"}",
              "whatsapp download: whatsapp_files hands on the exact call")
        check(WrenTools.named("whatsapp_download")?.effect == .read && MCPBridge.tools(for: MCPBridge.rakazoID).contains { $0.name == "whatsapp_download" },
              "whatsapp download: in the manifest")
    }
}
