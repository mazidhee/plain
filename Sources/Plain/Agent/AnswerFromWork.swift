import AppKit
import SwiftUI

/// Questions people ask you on Teams, answered from your own work. When someone asks "how come we have
/// unknown genders?", Plain finds where you dealt with it (your Claude Code sessions, commits, pages),
/// Wren drafts the answer in your voice with where it came from, and you send it with one click.
extension ClaudeSessions {
    struct Snippet { var project: String; var at: Date; var role: String; var text: String }

    /// What you and Claude said about something in the last days: only real turns (not system text or tool
    /// output), scored by how many of the words appear, best first, with the text around the match.
    static func search(_ query: String, days: Int = 10, limit: Int = 6) -> [Snippet] {
        let words = WorkEvidence.keywords(query)
        guard !words.isEmpty else { return [] }
        let fm = FileManager.default
        let since = Date().addingTimeInterval(-Double(days) * 86400)
        var found: [(Int, Snippet)] = []
        let dirs = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        for dir in dirs where !isPlainOwn(projectDir: dir.lastPathComponent) {
            let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
            for f in files where f.pathExtension == "jsonl" {
                guard let m = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, m >= since,
                      let data = try? Data(contentsOf: f) else { continue }
                let project = projectName(dir.lastPathComponent)
                for line in data.split(separator: UInt8(ascii: "\n")) {
                    // Cheap pre-check before parsing.
                    let low = String(decoding: line.prefix(200_000), as: UTF8.self).lowercased()
                    guard words.contains(where: { low.contains($0) }),
                          let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                          let type = o["type"] as? String, type == "user" || type == "assistant", o["isMeta"] as? Bool != true,
                          let msg = o["message"] as? [String: Any] else { continue }
                    var texts: [String] = []
                    if let s = msg["content"] as? String { texts = [s] }
                    else if let parts = msg["content"] as? [[String: Any]] { texts = parts.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil } }
                    for t in texts where t.count < 40_000 && !t.contains("<system-reminder>") {
                        let lt = t.lowercased()
                        let score = words.filter { lt.contains($0) }.count
                        guard score >= min(2, words.count), let r = lt.range(of: words.first { lt.contains($0) }!) else { continue }
                        let i = lt.distance(from: lt.startIndex, to: r.lowerBound)
                        let s = t.index(t.startIndex, offsetBy: max(0, i - 300)), e = t.index(t.startIndex, offsetBy: min(t.count, i + 700))
                        let when = (o["timestamp"] as? String).flatMap(iso) ?? m
                        found.append((score, Snippet(project: project, at: when, role: type, text: String(t[s..<e]).replacingOccurrences(of: "\n", with: " "))))
                    }
                }
            }
        }
        return found.sorted { $0.0 != $1.0 ? $0.0 > $1.0 : $0.1.at > $1.1.at }.prefix(limit).map(\.1)
    }
}

/// A reply drafted for someone on Teams, waiting for one click.
struct TeamsDraft: Codable, Equatable {
    var to: String
    var email: String?
    var question: String?
    var text: String
    var sent: Date?
}

enum TeamsReply {
    /// After the owner pressed Send on the card showing this exact reply to a person: types it in their
    /// Teams chat, reads the box back and sends only what was checked (TeamsSend). When Teams can't be driven, the reply goes
    /// on the clipboard and Teams opens for the owner to paste it; nothing is sent blind.
    static func send(_ d: TeamsDraft, done: @escaping (Bool, String) -> Void) {
        guard Outbound.allow("Teams", to: d.to, d.text) else { done(true, "Test run: not sent"); return }
        Task.detached {
            // Only a one-to-one chat (a person with an address): a channel thread's reply would become a new post.
            let (draft, _, failure) = d.email == nil
                ? (nil, nil, "It's a reply in a channel thread, which Plain doesn't post itself.")
                : await TeamsSend.prepare(to: d.to, text: d.text, mentions: [])
            var outcome: (Bool, String)
            if let draft {
                let r = await TeamsSend.send(draft: draft.id, to: draft.to, text: draft.text)
                outcome = (r.ok && !r.text.hasPrefix("Not sent"), r.step ?? r.text)
            } else {
                outcome = (false, "")
            }
            let result = outcome
            await MainActor.run {
                if draft != nil { done(result.0, result.1); return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(d.text, forType: .string)
                let teams = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.teams2") ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.teams")
                if let teams { NSWorkspace.shared.openApplication(at: teams, configuration: .init()) }
                done(false, "\(failure) The reply to \(d.to) is on your clipboard and Teams is open: paste it in the thread (⌘V) and send.")
            }
        }
    }
}

/// Watches Teams for questions to you and has Wren draft the answer from your work.
enum TeamsWatch {
    static var seenURL: URL { PlainPaths.file("teams-seen.json") }
    static var lastScan = Date.distantPast

    /// A message that asks you something: a question mark, or "can you", "how come", "why", "what's".
    static func isQuestion(_ text: String) -> Bool {
        let t = text.lowercased()
        return t.contains("?") || ["can you", "could you", "how come", "why ", "what's", "what is", "do we", "is there", "please share", "let me know"].contains { t.contains($0) }
    }

    static func tick(_ p: Planner, now: Date = Date()) {
        guard now.timeIntervalSince(lastScan) > 4 * 60, p.working == nil, !p.checkingBack, !p.capturing, !p.ritualRunning else { return }
        lastScan = now
        var seen = Set(JSONFiles.load([String].self, from: seenURL) ?? [])
        let notes = Channels.teams(since: now.addingTimeInterval(-6 * 3600), accounts: p.mailAccounts).notes
        guard let q = notes.first(where: { isQuestion($0.text) && !seen.contains(key($0)) }) else { return }
        seen.insert(key(q))
        JSONFiles.save(Array(seen.suffix(400)), to: seenURL)
        p.answerFromWork(from: q.from, text: q.text, at: q.at)
    }

    static func key(_ n: Channels.Note) -> String { "\(n.from)|\(n.text.prefix(80))" }
}

extension Planner {
    /// Looks at your work for the answer, and drafts a reply with one-click Send.
    func answerFromWork(from: String, text: String, at: Date) {
        let sender = from.components(separatedBy: CharacterSet(charactersIn: "·@")).first?.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: " replied in a thread", with: "").replacingOccurrences(of: " sent a message", with: "") ?? from
        let snippets = ClaudeSessions.search(text)
        let work = snippets.map { "- [\($0.project), \(Day.dayLabel($0.at)) \(Day.hhmm($0.at)), \($0.role == "user" ? "you" : "Claude")] \($0.text)" }.joined(separator: "\n")
        let evidence = WorkEvidence.summary(text) ?? ""
        let viewed = Calendar.current.startOfDay(for: Date())
        working = "Answering \(sender)"
        Task {
            var prompt = await MainActor.run { self.chatPrompt(now: Date(), viewed: viewed) }
            prompt += """


            No new message from the user. On Teams, \(from) wrote at \(Day.hhmm(at)): "\(text)"
            If it asks the user something work-related that their own work can answer, draft the reply. Here is what the \
            user and Claude said about it in their code sessions (the most relevant first):
            \(work.isEmpty ? "(nothing found)" : work)
            \(evidence.isEmpty ? "" : "Other signs of the work: \(evidence)")
            Use search_code_sessions or worked_on if you need more. Then answer with "teamsReply": {"to": "\(sender)", \
            "question": the question in a few words, "text": the reply in the user's voice, short, plain and specific (numbers \
            and the reason; no filler), signed off naturally}, and in "reply" one line to the user like "Leke asked why some \
            genders are unknown; here's an answer from your rank-monitoring session." and in "why" where the answer came from. \
            If it isn't a question for them, or their work doesn't answer it, answer with an empty "reply" and nothing else.
            """
            do {
                let (a, steps) = try await self.agentTurn(prompt)
                await MainActor.run {
                    self.working = nil
                    guard let r = a.teamsReply, !r.text.isEmpty else { return }
                    var m = WrenMessage(role: .wren, text: a.reply.isEmpty ? "\(sender) asked you something on Teams. I drafted an answer." : a.reply, steps: steps)
                    m.why = a.why
                    m.teams = TeamsDraft(to: r.to.isEmpty ? sender : r.to, email: People.find(r.to.isEmpty ? sender : r.to).first?.email, question: r.question ?? text, text: r.text)
                    self.post(m)
                    self.offered = .teams(m.id)
                    self.notify(id: "teams-\(m.id)", title: "Reply to \(sender)?", body: r.text, action: "plain://wren")
                    if AppUsage.secondsIdle() > 300 { self.remoteNotify("\(sender) asked: \(text)\n\nDraft:\n\(r.text)\n\nReply send to send it.") }
                }
            } catch {
                await MainActor.run { self.working = nil }
                ClaudeCLI.log("answer from work failed: \(error)")
            }
        }
    }

    func sendTeams(_ messageID: UUID, reply: ((String) -> Void)? = nil) {
        guard let m = messages.first(where: { $0.id == messageID }), let d = m.teams, d.sent == nil else { reply?("There's no Teams reply waiting."); return }
        TeamsReply.send(d) { ok, text in
            if ok { self.updateMessage(messageID) { $0.teams?.sent = Date() } }
            self.say(text, steps: ok ? [text] : [])
            reply?(text)
        }
        offered = nil
    }
}

/// The drafted Teams reply: the question, the answer to edit, and one-click Send.
struct TeamsCard: View {
    @ObservedObject var planner: Planner
    var message: WrenMessage
    var draft: TeamsDraft
    @StateObject private var text = Box("")

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "bubble.left.and.bubble.right.fill").font(.system(size: 12)).foregroundStyle(Color(hex: 0x6264A7))
                Text("Teams reply to \(draft.to)").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(P.cream)
                Spacer()
            }
            if let q = draft.question { Text("“\(q)”").font(.system(size: 12, design: .serif)).italic().foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true) }
            if let sent = draft.sent {
                Text(draft.text).font(.system(size: 13)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                StepList(steps: ["Sent \(Day.time.string(from: sent))"])
            } else {
                TextEditor(text: Binding(get: { text.value.isEmpty ? draft.text : text.value }, set: { text.value = $0 }))
                    .font(.system(size: 13)).scrollContentBackground(.hidden).frame(minHeight: 70, maxHeight: 180)
                    .padding(6).background(RoundedRectangle(cornerRadius: P.r(8)).fill(P.ink0))
                    .overlay(RoundedRectangle(cornerRadius: P.r(8)).strokeBorder(P.rule2))
                HStack(spacing: 8) {
                    PButton("Send the reply", .primary) {
                        if !text.value.isEmpty, text.value != draft.text { planner.updateMessage(message.id) { $0.teams?.text = text.value } }
                        planner.sendTeams(message.id)
                    }
                    PButton("Discard", .quiet) { planner.updateMessage(message.id) { $0.teams = nil } }
                    Spacer()
                    Text(draft.email == nil ? "Goes to your clipboard + Teams" : "Leaves this Mac → Teams").font(.system(size: 11)).foregroundStyle(P.busy)
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(Color(hex: 0x6264A7).opacity(0.5)))
    }
}
