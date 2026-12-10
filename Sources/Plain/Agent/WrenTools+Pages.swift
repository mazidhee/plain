import Foundation

extension WrenTools {
    /// Things 4's pages: each agent keeps a page per project it works on (what it is, where it stands, key
    /// facts, what's done, open questions, next steps), under its own parent page, so the owner can follow
    /// everything in Things 4.
    static let pageTools: [WrenTool] = [
        WrenTool(name: "pages", summary: "The owner's Things 4 pages: title, id, section (work or private) and parent for each, so you can find your own project pages before writing. Writes nothing.",
                 args: []) { _, _ in
            do {
                let raw = try await ThingsClient().request("GET", "pages")
                let list = (raw as? [[String: Any]]) ?? ((raw as? [String: Any])?["pages"] as? [[String: Any]]) ?? []
                guard !list.isEmpty else { return .read("No pages in Things 4 yet.", step: "Looked at Things 4's pages") }
                let lines = list.map { p in
                    "\(p["title"] as? String ?? "Untitled") · id \(p["id"] as? String ?? "?") · \(p["section"] as? String ?? "")\((p["parent"] as? String).map { " · under \($0)" } ?? "")"
                }
                return .read(lines.joined(separator: "\n"), step: "Looked at \(list.count) pages in Things 4")
            } catch { return .fail("Things 4 didn't answer: \(error)") }
        },
        WrenTool(name: "page_read", summary: "Read one Things 4 page as Markdown, by id or exact title. Writes nothing.",
                 args: [("page", "the page's id or title")]) { _, a in
            let ref = a.s("page").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? a.s("page")
            guard !a.s("page").isEmpty else { return .fail("Say which page.") }
            do {
                let raw = try await ThingsClient().request("GET", "pages/\(ref)") as? [String: Any]
                let title = raw?["title"] as? String ?? a.s("page")
                return .read("# \(title)\n\n\(raw?["markdown"] as? String ?? "")", step: "Read \(title) in Things 4")
            } catch { return .fail("Couldn't read that page: \(error)") }
        },
        WrenTool(name: "page_write", summary: "Keep a project page in Things 4 up to date. With `page` (id or title) it updates that page: `markdown` replaces the body, `append` adds to the end (for a dated update). Without `page` it creates one: `title`, `markdown`, `section` (work for the owner's job, private otherwise), `parent` (your own parent page's id or title, e.g. \"School\") and an `icon` emoji. Titles are plain words: never put an emoji, your name or \"kept by\" in a title (the icon shows the emoji, Things shows who wrote it). A coding project already has its own home in Things 4: put notes under it (parent = the project) instead of making a second page with the project's name. A page says what it is and where it stands, key facts (people, dates, links), what's done, open questions and next steps. Never invent facts.",
                 args: [("page?", "id or title of the page to update"), ("title?", "for a new page"), ("markdown?", "the whole body"), ("append?", "text to add at the end"),
                        ("section?", "work or private (new pages)"), ("parent?", "parent page id or title (new pages)"), ("icon?", "an emoji (new pages)")], effect: .write) { _, a in
            let c = ThingsClient()
            do {
                if !a.s("page").isEmpty {
                    var body: [String: Any] = [:]
                    if !a.s("markdown").isEmpty { body["markdown"] = a.s("markdown") }
                    if !a.s("append").isEmpty { body["append-markdown"] = a.s("append") }
                    if !a.s("title").isEmpty { body["title"] = a.s("title") }
                    guard !body.isEmpty else { return .fail("Give markdown, append or a new title.") }
                    let ref = a.s("page").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? a.s("page")
                    try await c.request("PATCH", "pages/\(ref)", body: body)
                    return .done("Updated the page \(a.s("page")) in Things 4.")
                }
                guard !a.s("title").isEmpty else { return .fail("A new page needs a title.") }
                var body: [String: Any] = ["title": a.s("title"), "markdown": a.s("markdown"), "section": a.s("section") == "work" ? "work" : "private"]
                if !a.s("parent").isEmpty { body["parent"] = a.s("parent") }
                if !a.s("icon").isEmpty { body["icon"] = a.s("icon") }
                let made = try await c.request("POST", "pages", body: body) as? [String: Any]
                return .done("Made the page \(a.s("title")) in Things 4 (id \(made?["id"] as? String ?? "?")).")
            } catch { return .fail("Things 4 didn't take it: \(error)") }
        },
        WrenTool(name: "project_update", summary: "Keep a project's home in Things 4 current: it's the agents' shared workspace, so call it every time you work on a project. standing is where it stands in two to four sentences: what's done, where you stopped, what's blocked and on what, and what you need from the owner. Things 4 shows it with your face and the time. Never invent progress.",
                 args: [("project", "the project id or title"), ("standing", "where it stands now"), ("agent?", "who you are: Dee, Work, School or Career")], effect: .write) { _, a in
            guard !a.s("project").isEmpty, !a.s("standing").isEmpty else { return .fail("Give project and standing.") }
            let ref = a.s("project").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? a.s("project")
            var body: [String: Any] = ["standing": a.s("standing")]
            if !a.s("agent").isEmpty { body["agent"] = a.s("agent") }
            do {
                try await ThingsClient().request("PATCH", "projects/\(ref)/home", body: body)
                return .done("Updated where \(a.s("project")) stands in Things 4.")
            } catch { return .fail("Things 4 didn't take it: \(error)") }
        },
    ]
}
