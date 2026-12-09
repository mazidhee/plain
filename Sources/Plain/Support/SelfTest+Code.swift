import Foundation

extension SelfTest {
    /// Claude Code sessions in Ghostty: typed into only at an idle Claude Code prompt, never into a shell.
    static func codeSessionChecks() {
        check(CodeSessions.titleState("✳ Fix the revenue question") == "idle", "code: ✳ in the title is Claude Code idle")
        check(CodeSessions.titleState("◑ Codebase deep research") == "working", "code: a spinner mark is working")
        check(CodeSessions.titleState("zsh") == nil && CodeSessions.titleState("") == nil, "code: a plain title says nothing")
        let claude = "Ss   /usr/bin/login\nS    -/bin/zsh\nS+   claude\nS+   caffeinate"
        let shell = "Ss   /usr/bin/login\nSs+  -/bin/zsh"
        let path = "S+   /opt/homebrew/bin/claude"
        check(CodeSessions.claudeInForeground(claude) && CodeSessions.claudeInForeground(path), "code: claude in the foreground is found")
        check(!CodeSessions.claudeInForeground(shell) && !CodeSessions.claudeInForeground("S    claude"), "code: a shell, or claude in the background, is not")
        let idle = CodeSessions.session(id: "a", tty: "/dev/ttys1", repo: "/r/x", title: "✳ Fix it", ps: claude)
        let stale = CodeSessions.session(id: "b", tty: "/dev/ttys2", repo: "/r/x", title: "✳ Fix it", ps: shell)
        let busy = CodeSessions.session(id: "c", tty: "/dev/ttys3", repo: "/r/y", title: "◑ Working", ps: claude)
        check(idle.state == "idle" && idle.title == "Fix it", "code: an idle session, its title without the mark")
        check(stale.state == "shell", "code: a ✳ title over a plain shell (Claude Code exited) is a shell")
        check(CodeSessions.target("/r/x", in: [stale, idle])?.id == "a", "code: the idle Claude Code is chosen, never the shell")
        check(CodeSessions.target("/r/x", in: [stale]) == nil, "code: only a shell there means open a new tab")
        check(CodeSessions.target("/r/y/", in: [busy])?.state == "working", "code: a working session is the target to queue for")
        check(CodeSessions.quote("it's done") == "'it'\"'\"'s done'", "code: the instruction is one shell word")

        // The morning brief as Things 4 shows it.
        let md = BriefToThings.markdown(["summary": "A light Thursday.", "focus": [["title": "ECN 451 revision", "why": "exam in 5 weeks"]],
                                         "needsYou": [["from": "Kehinde", "what": "PR comments", "source": "teams"]], "comingUp": [["when": "2031-03-14", "what": "FYB form"]]])
        check(md.hasPrefix("A light Thursday.") && md.contains("## What matters today\n\n- **ECN 451 revision**: exam in 5 weeks"), "brief: summary first, then what matters", md)
        check(md.contains("- Kehinde: PR comments (teams)") && md.contains("## Coming up") && md.contains("FYB form"), "brief: who's waiting and what's coming up")
    }
}
