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

    /// The Drive recipe and the download against a fake ardia that plays Drive's part: never the owner's browser.
    static func fakeDriveChecks() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plain-fakedrive-\(UUID().uuidString)", isDirectory: true)
        Media.folderOverride = dir
        var calls: [String] = []
        var downloadDir: String?
        defer { Media.folderOverride = nil; ArdiaCLI.fake = nil; try? FileManager.default.removeItem(at: dir) }
        func json(_ o: Any) -> String { String(data: try! JSONSerialization.data(withJSONObject: o), encoding: .utf8)! }
        func ok(_ cmd: String, _ result: [String: Any] = [:]) -> [String: Any] { ["command": [cmd], "success": true, "result": result, "error": NSNull()] }
        let video = Data([0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x6d, 0x70, 0x34, 0x32] + [UInt8](repeating: 7, count: 500))
        // Drive's side: what each page does when clicked. `kind` picks the case.
        var kind = "small"
        func startDownload(slow: Bool) -> [String: Any] {
            let guid = UUID().uuidString.lowercased()
            if let d = downloadDir {
                let partial = URL(fileURLWithPath: d).appendingPathComponent(guid + ".crdownload")
                try? Data(video.prefix(10)).write(to: partial)
                DispatchQueue.global().asyncAfter(deadline: .now() + (slow ? 1.5 : 0.1)) {
                    try? video.write(to: partial); try? FileManager.default.moveItem(atPath: partial.path, toPath: d + "/" + guid)
                }
            }
            return ["clicked": "x", "changes": ["document": "same", "downloads": [["guid": guid, "name": "meeting.mp4", "state": "inProgress"]]]]
        }
        ArdiaCLI.fake = { args, input in
            calls.append(args.joined(separator: " ") + (input.map { " <<" + $0.replacingOccurrences(of: "\n", with: " | ") } ?? ""))
            if args.first == "batch" {
                let lines = (input ?? "").split(separator: "\n").map(String.init)
                var out: [[String: Any]] = []
                for l in lines {
                    if l.contains("setDownloadBehavior") {
                        if let words = try? JSONSerialization.jsonObject(with: Data(l.utf8)) as? [String], let pi = words.firstIndex(of: "--params"),
                           let params = try? JSONSerialization.jsonObject(with: Data(words[pi + 1].utf8)) as? [String: Any] {
                            downloadDir = params["downloadPath"] as? String
                        }
                        out.append(ok("cdp")); continue
                    }
                    if l.contains("#plain-media-download") {
                        if kind == "small" || kind == "slow" { out.append(ok("click", startDownload(slow: kind == "slow"))) }
                        else { out.append(ok("click", ["clicked": "x", "changes": ["document": "new", "downloads": []]])) }
                        continue
                    }
                    if l.contains("#uc-download-link") {
                        if kind == "big" { out.append(ok("click", startDownload(slow: false))) }
                        else { out.append(["command": ["click"], "success": false, "result": NSNull(), "error": "No element matches", "code": "not_found"]) }
                        continue
                    }
                    if l.contains("Download anyway") { out.append(["command": ["find"], "success": false, "result": NSNull(), "error": "no match", "code": "no_match"]); continue }
                    if l.hasPrefix("get title") { out.append(ok("get", ["title": "Google Drive - Access denied"])); continue }
                    if l.hasPrefix("get text") { out.append(ok("get", ["text": "You need access\nAsk for access, or switch to an account with access."])); continue }
                    if l.contains("Transcript click") { out.append(kind == "notranscript" ? ["command": ["find"], "success": false, "result": NSNull(), "error": "no match", "code": "no_match"] : ok("find")); continue }
                    out.append(ok(String(l.prefix(8))))
                }
                return (true, json(out))
            }
            if args.first == "read" && args.contains("--scroll") {
                if kind == "notranscript" { return (false, "✗ No scroll box (not_found)") }
                // Drive's panel: a time on its own line, then the words.
                return (true, (0..<137).map { "\($0 / 2):\(String(format: "%02d", ($0 % 2) * 30))\nLine \($0) of the bridge session\($0 == 136 ? " and that is the end." : ".")" }.joined(separator: "\n"))
            }
            if args.first == "read" { return (true, "Meeting.mp4\nShare") }
            return (true, "✓ Done")
        }
        let tr = Media.driveTranscript(page: "https://drive.google.com/file/d/abc/view")
        check(tr.lines.count == 137 && tr.lines[1].start == 30 && tr.lines.last?.text.contains("the end") == true, "drive: the whole transcript panel is read", "\(tr.lines.count) \(tr.problem ?? "")")
        let setup = calls.first { $0.hasPrefix("batch") } ?? ""
        check(setup.contains("Mute (m)") && setup.contains("--name Play") && setup.contains("--name Transcript")
              && setup.range(of: "Mute")!.lowerBound < setup.range(of: "--name Play")!.lowerBound, "drive: muted, then Play, then Transcript, in one call", setup)
        check(calls.last == "close", "drive: its own tab is closed after")
        kind = "notranscript"
        check(Media.driveTranscript(page: "https://drive.google.com/file/d/n/view").lines.isEmpty, "drive: no transcript is said, not invented")
        for (k, what) in [("small", "a direct download"), ("big", "past Drive's virus-scan page"), ("slow", "a download that outlasts a browser command")] {
            kind = k; calls = []
            let into = dir.appendingPathComponent(k, isDirectory: true)
            try? FileManager.default.createDirectory(at: into, withIntermediateDirectories: true)
            let r = Media.fetch(page: "https://drive.google.com/file/d/\(k)/view", link: "https://drive.usercontent.google.com/download?id=\(k)", into: into)
            check(r.path?.lastPathComponent == "source.mp4" && (try? Data(contentsOf: r.path!)) == video, "drive: \(what) comes through", r.problem ?? "")
            check(calls.contains { $0.contains("\"behavior\":\"default\"") } && calls.last == "close", "drive: the browser's download setting is put back after \(k)", calls.joined(separator: "\n"))
        }
        kind = "denied"
        let denied = dir.appendingPathComponent("denied", isDirectory: true)
        try? FileManager.default.createDirectory(at: denied, withIntermediateDirectories: true)
        let d = Media.fetch(page: "https://drive.google.com/file/d/x/view", link: "https://drive.usercontent.google.com/download?id=x", into: denied)
        check(d.path == nil && d.problem?.contains("You need access") == true, "drive: a refusal says what the page said", d.problem ?? "")
        check(Media.transcriptLines("[00:05] Hello there\n0:10\nNext one\ncontinued\n1:02:03 Late").map(\.start) == [5, 10, 3723], "drive: transcript times in either layout")
    }
}
