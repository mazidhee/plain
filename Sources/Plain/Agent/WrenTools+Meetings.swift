import Foundation

/// The owner's meetings, from Wispr Flow on this Mac: its database lists them (title, when, who, its own
/// summary, the share link's slug) and each meeting's folder holds the transcript (who said what, when).
/// Reading is local and read-only; nothing is sent to Wispr Flow. A meeting's brief (what the owner has to do,
/// what others were asked, what was decided) goes to the project's Meetings in Things 4.
enum WisprMeetings {
    static let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Wispr Flow")
    static var db: String { root.appendingPathComponent("flow.sqlite").path }

    struct Meeting { let id, title, created, participants, summary, slug: String; let minutes: Int }

    static func list(days: Int, query: String = "") -> [Meeting] {
        let since = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-Double(days) * 86_400)).prefix(10)
        let rows = AppleMail.query(db, """
            SELECT id, coalesce(title,''), createdAt, coalesce(participantNames,''), coalesce(nullif(deliveredSummary,''), coalesce(summary,'')),
                   coalesce(shareSlug,''), coalesce(recordedMs,0)
            FROM Meetings WHERE isDeleted=0 AND isTourDemo IS NOT 1 AND createdAt >= ? AND (? = '' OR title LIKE '%' || ? || '%')
            ORDER BY createdAt DESC LIMIT 60
            """, [String(since), query, query])
        return rows.map { Meeting(id: $0[0], title: $0[1].isEmpty ? "Untitled meeting" : $0[1], created: $0[2], participants: $0[3], summary: $0[4], slug: $0[5], minutes: (Int($0[6]) ?? 0) / 60_000) }
    }

    /// A meeting by its id, a Wispr Flow link (the share slug in it) or a title.
    static func find(_ ref: String) -> Meeting? {
        let r = ref.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !r.isEmpty else { return nil }
        let all = list(days: 3650)
        if let m = all.first(where: { $0.id == r || (!$0.slug.isEmpty && r.contains($0.slug)) }) { return m }
        return all.first { $0.title.localizedCaseInsensitiveCompare(r) == .orderedSame } ?? all.first { $0.title.localizedCaseInsensitiveContains(r) }
    }

    /// The transcript as "[mm:ss] Speaker: words", consecutive lines by one speaker joined; the refined
    /// transcript when Wispr Flow has made one, else the live one.
    static func transcript(_ id: String, limit: Int = 60_000) -> String? {
        let dir = root.appendingPathComponent("meetings/\(id)")
        let file = ["refined.ndjson", "live.ndjson"].map { dir.appendingPathComponent($0) }.first { FileManager.default.fileExists(atPath: $0.path) }
        guard let file, let raw = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        var out: [String] = [], who = "", line = ""
        for row in raw.split(separator: "\n") {
            guard let o = try? JSONSerialization.jsonObject(with: Data(row.utf8)) as? [String: Any],
                  let text = (o["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { continue }
            let speaker = ((o["speaker"] as? [String: Any])?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Someone"
            let at = (o["timestamp"] as? String).map { String($0.prefix(8)) } ?? ""
            if speaker == who { line += " " + text } else {
                if !line.isEmpty { out.append(line) }
                who = speaker; line = "[\(at)] \(speaker): \(text)"
            }
        }
        if !line.isEmpty { out.append(line) }
        let joined = out.joined(separator: "\n")
        return joined.count > limit ? String(joined.prefix(limit)) + "\n[…transcript cut at \(limit) characters]" : joined
    }
}

extension WrenTools {
    static let meetingTools: [WrenTool] = [
        WrenTool(name: "meetings", summary: "The owner's recent meetings recorded in Wispr Flow on this Mac: title, when, length, who was there, whether Wispr Flow summarised it, and its id. Reads only.",
                 args: [("days?", "how far back, default 14"), ("query?", "words in the title")]) { _, a in
            guard FileManager.default.fileExists(atPath: WisprMeetings.db) else { return .fail("Wispr Flow isn't on this Mac (no flow.sqlite).") }
            let all = WisprMeetings.list(days: a.int("days") ?? 14, query: a.s("query"))
            // A private topic (BofA by default) hides only its own meetings, not the whole list.
            let list = all.filter { !PrivateTopics.hides("\($0.title) \($0.participants) \($0.summary)") }
            let hidden = all.count - list.count
            guard !list.isEmpty else { return .read(hidden > 0 ? "\(hidden) meeting\(hidden == 1 ? "" : "s") in that time \(hidden == 1 ? "is" : "are") on a private topic, so left out." : "No Wispr Flow meetings in that time.", step: "Looked at your meetings") }
            let lines = list.map { m in
                "\(m.title) · \(String(m.created.prefix(16))) · \(m.minutes) min\(m.participants.isEmpty ? "" : " · \(m.participants)")\(m.summary.isEmpty ? "" : " · summarised") · id \(m.id)"
            }
            let note = hidden > 0 ? "\n(\(hidden) more on a private topic, left out.)" : ""
            return .read(lines.joined(separator: "\n") + note, step: "Looked at \(list.count) meetings in Wispr Flow")
        },
        WrenTool(name: "meeting_read", summary: "Read one Wispr Flow meeting: its title, when, who, Wispr Flow's summary and the transcript (\"[mm:ss] Speaker: words\"). Give a Wispr Flow link, the meeting id or its title. Use it before writing a meeting brief; quote and time-stamp what you take from it. Reads only.",
                 args: [("meeting", "a Wispr Flow link, the meeting id or its title"), ("transcript?", "false for the summary only")]) { _, a in
            guard let m = WisprMeetings.find(a.s("meeting")) else { return .fail("No Wispr Flow meeting matches \"\(a.s("meeting"))\". List them with meetings.") }
            var out = "# \(m.title)\n\(String(m.created.prefix(16))) · \(m.minutes) min\(m.participants.isEmpty ? "" : " · \(m.participants)") · id \(m.id)"
            if !m.summary.isEmpty { out += "\n\n## Wispr Flow's summary\n\(m.summary)" }
            if a.bool("transcript", default: true) {
                out += "\n\n## Transcript\n" + (WisprMeetings.transcript(m.id) ?? "(No transcript on this Mac yet: Wispr Flow may still be processing it.)")
            }
            return .read(out, step: "Read the \(m.title) meeting")
        },
        WrenTool(name: "meeting_save", summary: "Put a meeting brief on a project's Meetings in Things 4. Give project (id or title), title, date (YYYY-MM-DD), url (the Wispr Flow link, if any), summary (two or three sentences), and items: JSON [{\"kind\": \"action\" (the owner's to-do), \"asked\" (someone else was asked) or \"decided\", \"text\", \"who\"?: for asked, the person, \"quote\"?: the words it came from, \"at\"?: mm:ss, \"sure\": false when it was only floated (\"maybe\")}]. Only what was said: never invent an item. Nothing becomes a to-do until the owner ticks it in Things 4.",
                 args: [("project", "the project id or title"), ("title", "the meeting title"), ("date?", "YYYY-MM-DD"), ("url?", "the Wispr Flow link"), ("summary", "two or three sentences"), ("items?", "the JSON list")], effect: .write) { _, a in
            let ref = a.s("project").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? a.s("project")
            guard !a.s("project").isEmpty, !a.s("title").isEmpty, !a.s("summary").isEmpty else { return .fail("Give project, title and summary.") }
            let raw = a.raw["items"]
            let items: Any = (raw as? [[String: Any]]) ?? (raw as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) } ?? []
            var body: [String: Any] = ["title": a.s("title"), "summary": a.s("summary"), "status": "ready", "source": "Wispr Flow", "items": items]
            if !a.s("date").isEmpty { body["date"] = a.s("date") }
            if !a.s("url").isEmpty { body["url"] = a.s("url") }
            do {
                let c = ThingsClient()
                // The same link twice returns its row: update it rather than add another.
                let made = try await c.request("POST", "projects/\(ref)/meetings", body: body) as? [String: Any]
                if let id = made?["id"] as? String { _ = try? await c.request("PATCH", "meetings/\(id)", body: body) }
                return .done("Put the \(a.s("title")) brief on \(a.s("project"))'s Meetings in Things 4.")
            } catch { return .fail("Things 4 didn't take it: \(error)") }
        },
    ]
}
