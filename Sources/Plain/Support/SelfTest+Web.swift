import Foundation

/// web_look and web_act against a fake ardia command: how steps are read, how a batch's outcome is
/// decided, the stale-ref retry and what the model reads back. Never the owner's browser.
extension SelfTest {
    static func webChecks() {
        // Steps in whatever shape the model sends them.
        check(ArdiaSteps.lines("click @e6\nfill @e7 \"Ana\"\n\n# note\nread") == ["click @e6", "fill @e7 \"Ana\"", "read"], "web: steps one per line")
        check(ArdiaSteps.lines("click @e6\\nclick @e7") == ["click @e6", "click @e7"], "web: \\n written out splits steps")
        check(ArdiaSteps.lines(["click @e6", "press Enter"]) == ["click @e6", "press Enter"], "web: a list of steps")
        check(ArdiaSteps.lines(["click", "@e6"]) == ["[\"click\",\"@e6\"]"], "web: a list of one command's words is one step", "\(ArdiaSteps.lines(["click", "@e6"]))")
        check(ArdiaSteps.lines(["fill", "@e3", "Ana Ruiz"]) == ["[\"fill\",\"@e3\",\"Ana Ruiz\"]"], "web: words with a ref second are one step")
        check(ArdiaSteps.lines([["click", "@e6"], ["fill", "@e7", "a b"]]) == ["[\"click\",\"@e6\"]", "[\"fill\",\"@e7\",\"a b\"]"], "web: a list of word lists")
        check(ArdiaSteps.lines([["action": "click", "ref": "e6"], ["action": "fill", "ref": "@e7", "text": "hi"]]) == ["[\"click\",\"@e6\"]", "[\"fill\",\"@e7\",\"hi\"]"], "web: step objects", "\(ArdiaSteps.lines([["action": "click", "ref": "e6"]]))")
        check(ArdiaSteps.lines("1. ardia browse click @e6\n- `press Enter`\n$ read") == ["click @e6", "press Enter", "read"], "web: numbering, bullets, backticks and `ardia browse` are dropped")
        check(ArdiaSteps.lines("[\"click @e6\", \"read\"]") == ["click @e6", "read"], "web: a JSON list sent as text")
        check(ArdiaSteps.lines(nil).isEmpty && ArdiaSteps.lines("  \n ").isEmpty, "web: nothing given is no steps")
        check(ArdiaSteps.words("read --scroll -s '[aria-label=\"Transcript\"]'") == ["read", "--scroll", "-s", "[aria-label=\"Transcript\"]"], "web: a command line splits like a shell")
        check(ArdiaSteps.words(["open", "https://x.edu", "--read"]) == ["open", "https://x.edu", "--read"], "web: command words as a list")
        check(ArdiaSteps.words("ardia browse open https://x.edu") == ["open", "https://x.edu"], "web: `ardia browse` before a command is dropped")

        // A fake ardia: records what it was asked and answers from a script.
        var calls: [(args: [String], input: String?)] = []
        var answers: [(ok: Bool, out: String)] = []
        ArdiaCLI.fake = { args, input in
            calls.append((args, input))
            return answers.isEmpty ? (false, "no answer scripted") : answers.removeFirst()
        }
        defer { ArdiaCLI.fake = nil }
        func json(_ o: Any) -> String { String(data: try! JSONSerialization.data(withJSONObject: o), encoding: .utf8)! }
        func step(_ cmd: [String], ok: Bool = true, result: [String: Any]? = nil, error: String? = nil, code: String? = nil) -> [String: Any] {
            var e: [String: Any] = ["command": cmd, "success": ok, "result": result ?? NSNull(), "error": error ?? NSNull()]
            if let code { e["code"] = code; e["remedy"] = "ardia browse snapshot -i" }
            return e
        }
        let pause: [String: Any] = ["clicked": "@e6", "changes": ["document": "same", "added": [], "removed": [],
            "changed": [["ref": "e6", "from": ["ref": "e6", "role": "button", "name": "Play", "value": "", "attrs": []],
                         "to": ["ref": "e6", "role": "button", "name": "Pause", "value": "", "attrs": []]]]]]
        let snap: [String: Any] = ["refs": ["e6": ["role": "button", "name": "Pause"], "e7": ["role": "button", "name": "Transcript"]],
                                   "snapshot": "- button \"Pause\" [ref=e6]\n- button \"Transcript\" [ref=e7]"]

        // All steps done; the page's controls come back without asking.
        answers = [(true, json([step(["click", "@e6"], result: pause), step(["snapshot", "-i"], result: snap)]))]
        var r = ArdiaSteps.act(["click @e6"])
        check(r.ok && r.text.contains("Done.") && r.text.contains("(was named 'Play')") && r.text.contains("Page now:") && r.text.contains("button \"Transcript\" [ref=e7]"),
              "web: a step's changes and the page after it come back in one call", r.text)
        check(calls.last?.args == ["batch", "--bail", "--json"] && calls.last?.input == "click @e6\nsnapshot -i\n", "web: one batch, with the snapshot added at the end", "\(calls.last.map { "\($0.args) \($0.input ?? "")" } ?? "")")

        // Page text with ✗ in it is not a failure: ardia's own result decides.
        calls = []
        answers = [(true, json([step(["read", "-s", "main"], result: ["content": "✗ Payment failed last month\nAll fine now"])]))]
        r = ArdiaSteps.act(["read -s main"])
        check(r.ok && r.text.contains("✗ Payment failed last month") && calls.count == 1, "web: ✗ in page text doesn't fail a step, and a read needs no snapshot after it", r.text)

        // A step that fails says which, what was done before it, and shows the page now.
        answers = [(false, json([step(["click", "@e6"], result: pause), step(["click", "@e30"], ok: false, error: "No element matches", code: "not_found")])),
                   (true, "- button \"Pause\" [ref=e6]")]
        r = ArdiaSteps.act(["click @e6", "click @e30", "read"])
        check(!r.ok && r.text.contains("Step 2 of 3 failed: click @e30 → No element matches (not_found). Step 1 was done. Later steps didn't run.")
              && r.text.contains("Page now:\n- button \"Pause\" [ref=e6]") && r.text.contains("Fix: web_look snapshot -i"), "web: a failed step is named, with what ran before it and the page now", r.text)

        // A ref that went stale is matched by role and name on a fresh snapshot and the rest runs again.
        ArdiaSteps.remember(["e5": ("button", "Save draft"), "e4": ("textbox", "Title")])
        calls = []
        answers = [(false, json([step(["fill", "@e4", "Hi"], result: ["filled": "@e4"]), step(["click", "@e5"], ok: false, error: "Stale ref @e5: the page redrew it", code: "stale_ref")])),
                   (true, json(["success": true, "data": ["refs": ["e9": ["role": "button", "name": "Save draft"], "e8": ["role": "textbox", "name": "Title"]], "snapshot": "- button \"Save draft\" [ref=e9]"]])),
                   (true, json([step(["click", "@e9"], result: ["clicked": "@e9"]), step(["snapshot", "-i"], result: ["refs": [:], "snapshot": "- button \"Save draft\" [ref=e9]"])]))]
        r = ArdiaSteps.act(["fill @e4 \"Hi\"", "click @e5"])
        check(r.ok && calls.count == 3 && calls[2].input == "click @e9\nsnapshot -i\n" && r.text.contains("↻ step 2"), "web: a stale ref is retried once on the fresh page", "\(calls.map { $0.input ?? $0.args.joined(separator: " ") }) \(r.text)")

        // The error naming the new ref is used even when the old one was never seen.
        calls = []
        answers = [(false, json([step(["click", "@e40"], ok: false, error: "Stale ref @e40: the new page has the same button \"Next\" as @e52, if it is the one you meant", code: "vocab_superseded")])),
                   (true, json(["success": true, "data": ["refs": ["e52": ["role": "button", "name": "Next"]], "snapshot": "- button \"Next\" [ref=e52]"]])),
                   (true, json([step(["click", "@e52"], result: ["clicked": "@e52"]), step(["snapshot", "-i"], result: ["snapshot": "- button \"Next\" [ref=e52]"])]))]
        r = ArdiaSteps.act(["click @e40"])
        check(r.ok && calls.count == 3 && calls[2].input == "click @e52\nsnapshot -i\n", "web: the ref ardia names is used", "\(calls.map { $0.input ?? "" })")

        // Two elements with that role and name: nothing is guessed.
        ArdiaSteps.remember(["e60": ("button", "Delete")])
        calls = []
        answers = [(false, json([step(["click", "@e60"], ok: false, error: "Stale ref @e60", code: "stale_ref")])),
                   (true, json(["success": true, "data": ["refs": ["e61": ["role": "button", "name": "Delete"], "e62": ["role": "button", "name": "Delete"]], "snapshot": ""]])),
                   (true, "- button \"Delete\" [ref=e61]\n- button \"Delete\" [ref=e62]")]
        r = ArdiaSteps.act(["click @e60"])
        check(!r.ok && calls.count == 3 && calls[2].args == ["snapshot", "-i"], "web: an ambiguous stale ref isn't guessed", "\(calls.map { $0.args })")

        // ardia not answering at all.
        answers = [(false, "✗ Ardia can't be reached (daemon_unreachable)")]
        r = ArdiaSteps.act(["click @e1"])
        check(!r.ok && r.text.contains("can't be reached"), "web: ardia not reachable says so")
        check(ArdiaSteps.refs(inText: "- button \"Play (k)\" [ref=e6]\n  - link \"Docs\" [ref=f1e7]")["f1e7"]?.name == "Docs", "web: refs read from snapshot text, frames too")
        check(ArdiaSteps.trim((1...300).map { "line \($0)" }.joined(separator: "\n"), lines: 80).contains("… 220 more lines"), "web: long output is cut and says so")
    }
}
