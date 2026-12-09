import Foundation

extension WrenTools {
    /// The owner's Claude Code sessions in Ghostty: see them, and hand one an instruction.
    static let codeTools: [WrenTool] = [
        WrenTool(name: "code_sessions", summary: "The owner's Claude Code sessions, open in Ghostty tabs (one per repo): each one's folder, title, and whether it's idle, working, or back at a plain shell. Writes nothing.",
                 args: []) { _, _ in
            let all = CodeSessions.list()
            let json = (try? String(decoding: JSONEncoder().encode(all), as: UTF8.self)) ?? "[]"
            return .read(all.isEmpty ? "No Ghostty tabs are open. [] " : json, step: "Looked at \(all.filter { $0.state != "shell" }.count) Claude Code sessions")
        },
        WrenTool(name: "code_send", summary: "Hand a Claude Code session an instruction, as the owner would type it: in the Ghostty tab running Claude Code in that repo. It's typed only when that tab is at Claude Code's idle prompt; if Claude Code is working it waits and is typed when it's idle; with no Claude Code in that folder, a new Ghostty tab opens there running claude with the instruction. Never typed into a plain shell. Answers sent, queued or opened, with the terminal.",
                 args: [("repo", "the project's folder, e.g. ~/Documents/code/things-4"), ("text", "the instruction, complete and self-contained"), ("name?", "a name for a new session, e.g. the project")], effect: .write) { _, a in
            let repo = a.s("repo"), text = a.s("text").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !repo.isEmpty, !text.isEmpty else { return .fail("Say which repo and what to tell it.") }
            switch CodeSessions.send(repo: repo, text: text, name: a.s("name").isEmpty ? nil : a.s("name")) {
            case .sent(let tty): return .done(#"{"result":"sent","tty":"\#(tty)"} Typed into Claude Code in \#(repo)."#)
            case .queued(let tty): return .done(#"{"result":"queued","tty":"\#(tty)"} Claude Code in \#(repo) is working; it gets this as soon as it's idle."#)
            case .opened(let tty): return .done(#"{"result":"opened","tty":"\#(tty)"} No Claude Code was open in \#(repo), so a new Ghostty tab started one with this."#)
            case .failed(let why): return .fail(why)
            }
        },
    ]
}
