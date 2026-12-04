import Foundation

extension SelfTest {
    /// The folder tools on a made-up home folder in a temp directory: list, plan, apply, undo, path
    /// refusals, and that nothing is ever deleted, renamed or taken out of a folder that was there.
    static func tidyChecks() {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("plain-tidy-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: home) }
        let dl = home.appendingPathComponent("Downloads", isDirectory: true)
        let old = Date().addingTimeInterval(-30 * 86400)
        func put(_ path: String, _ text: String, date: Date = old) {
            let url = dl.appendingPathComponent(path)
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? Data(text.utf8).write(to: url)
            try? fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        put("ECN 453 lecture 3.pdf", "school notes")
        put("Invoice March.pdf", "work invoice")
        put("export-2611.csv", "from the work dashboard")
        put("Dia.dmg", "installer")
        put("photo.png", "png one")
        put("b.png", "loose b")
        put("clip.mp4", "video")
        put("backup.zip", "zip")
        put("notes.txt", "same content")
        put("notes (1).txt", "same content")
        put("mystery.bin", "?")
        put("today.pdf", "fresh", date: Date())
        put("half.crdownload", "partial")
        put("images/b.png", "the b already filed")
        put("Projects/plan.md", "a project's own file")
        put("Projects/inner/deep.txt", "deep")
        try? fm.createDirectory(at: home.appendingPathComponent("Library/Mail"), withIntermediateDirectories: true)
        try? fm.createDirectory(at: home.appendingPathComponent(".secret"), withIntermediateDirectories: true)
        try? fm.createSymbolicLink(at: dl.appendingPathComponent("outside"), withDestinationURL: URL(fileURLWithPath: "/private/etc"))
        // Where-from, the way a browser leaves it: the CSV came from SharePoint.
        if let plist = try? PropertyListSerialization.data(fromPropertyList: ["https://acme.sharepoint.com/x/export-2611.csv"], format: .binary, options: 0) {
            _ = plist.withUnsafeBytes { setxattr(dl.appendingPathComponent("export-2611.csv").path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, plist.count, 0, 0) }
        }
        func snapshot() -> [String: Data] {
            var out: [String: Data] = [:]
            let base = dl.resolvingSymlinksInPath().path
            for case let u as URL in fm.enumerator(at: dl, includingPropertiesForKeys: nil, options: [], errorHandler: nil) ?? FileManager.DirectoryEnumerator() {
                let p = u.resolvingSymlinksInPath().path
                guard p.hasPrefix(base + "/"), (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                out[String(p.dropFirst(base.count + 1))] = try? Data(contentsOf: u)
            }
            return out
        }
        let before = snapshot()
        let projects = Set(before.filter { $0.key.hasPrefix("Projects/") }.map { "\($0.key)=\($0.value.count)" })

        // Refusals.
        func refused(_ text: String, allowHome: Bool = true) -> Bool { (try? Tidy.safeFolder(text, home: home, allowHome: allowHome)) == nil }
        check(refused("/etc") && refused("/private/etc") && refused("/System/Library"), "tidy: a folder outside home is refused")
        check(refused("~/Library/Mail") && refused("Library") && refused("~/.secret"), "tidy: Library and hidden folders are refused")
        check(refused("~/Downloads/../../") && refused("Downloads/outside"), "tidy: .. and a symlink out of home are refused")
        check(refused("~", allowHome: false) && !refused("~"), "tidy: home can be listed but not tidied")
        check(refused("~/Nope"), "tidy: a missing folder is refused")
        check((try? Tidy.safeFolder("/etc")) == nil && (try? Tidy.safeFolder("~/Library/Mail")) == nil, "tidy: the real home's Library and /etc are refused before any listing")
        check((try? Tidy.plan("/etc", home: home)) == nil, "tidy: no plan for a folder outside home")

        // Listing.
        let folder = try? Tidy.safeFolder("my downloads folder", home: home)
        check(folder?.lastPathComponent == "Downloads", "tidy: \"my downloads folder\" is ~/Downloads")
        let list = folder.map { Tidy.listText($0, depth: 2, sort: "name", home: home) } ?? ""
        check(list.contains("~/Downloads: 16 items") && list.contains("[folder] Projects/  2 items") && list.contains("  plan.md")
              && list.contains("Dia.dmg  installers") && list.contains("ECN 453 lecture 3.pdf  school") && !list.contains("deep.txt"), "tidy: list shows totals, kinds and subfolders to the depth asked", list)
        let one = folder.map { Tidy.listText($0, home: home) } ?? ""
        check(!one.contains("  plan.md") && one.contains("Kinds:") && one.contains("Sorted by date"), "tidy: depth 1 stays at the top", one)

        // Plan: nothing moves.
        guard let plan = try? Tidy.plan("Downloads", home: home) else { check(false, "tidy: plan made"); return }
        check(snapshot() == before, "tidy: planning moves nothing")
        let to = Dictionary(plan.plan.moves.map { ($0.file, $0.to) }, uniquingKeysWith: { a, _ in a })
        check(to["ECN 453 lecture 3.pdf"] == "School" && to["Invoice March.pdf"] == "Work" && to["export-2611.csv"] == "Work" && to["Dia.dmg"] == "Installers"
              && to["photo.png"] == "images" && to["clip.mp4"] == "Videos" && to["backup.zip"] == "Archives" && to["notes.txt"] == "Documents" && to["mystery.bin"] == "Other",
              "tidy: grouped by school, work (name or where it came from) and kind, reusing a folder already there", "\(to)")
        check(to["today.pdf"] == nil && to["half.crdownload"] == nil && to["Projects"] == nil && to["images"] == nil && to["outside"] == nil,
              "tidy: recent files, unfinished downloads and folders stay put", "\(to)")
        check(plan.flags.contains { $0.kind == "duplicates" && Set($0.files) == ["notes.txt", "notes (1).txt"] }
              && plan.flags.contains { $0.kind == "old installers" && $0.files == ["Dia.dmg"] } && plan.flags.contains { $0.kind == "unfinished" },
              "tidy: duplicates, old installers and unfinished downloads flagged", "\(plan.flags)")
        let text = Tidy.planText(plan, home: home)
        check(text.contains(plan.id) && text.contains("Nothing has moved") && text.contains("tidy_apply") && text.contains("images (already there)"), "tidy: the plan says it's only a plan", text)
        check(Tidy.load(plan.id)?.plan.moves.count == plan.plan.moves.count, "tidy: the plan is saved under its id")

        // Apply part, then the rest.
        let m = plan.plan.moves.first { $0.file == "Dia.dmg" }?.id ?? "?"
        let part = try? Tidy.applyPlan(plan.id, ids: [m, "School"], home: home)
        check(part?.moved.count == 2 && fm.fileExists(atPath: dl.appendingPathComponent("Installers/Dia.dmg").path)
              && fm.fileExists(atPath: dl.appendingPathComponent("School/ECN 453 lecture 3.pdf").path) && fm.fileExists(atPath: dl.appendingPathComponent("photo.png").path),
              "tidy: apply with ids moves only those", "\(String(describing: part?.moved))")
        let rest = try? Tidy.applyPlan(plan.id, home: home)
        check(rest?.skipped.contains { $0.hasPrefix("b.png") } == true && fm.fileExists(atPath: dl.appendingPathComponent("b.png").path)
              && (try? String(contentsOf: dl.appendingPathComponent("images/b.png"), encoding: .utf8)) == "the b already filed",
              "tidy: a name already taken is skipped, never renamed or overwritten", "\(String(describing: rest?.skipped))")
        let after = snapshot()
        check(after.count == before.count && Set(after.values) == Set(before.values), "tidy: apply deletes nothing", "\(before.count) → \(after.count)")
        check(Set(after.filter { $0.key.hasPrefix("Projects/") }.map { "\($0.key)=\($0.value.count)" }) == projects, "tidy: a folder already there keeps its contents")
        check(after["Work/export-2611.csv"] != nil && after["Other/mystery.bin"] != nil && after["today.pdf"] != nil, "tidy: the rest moved, the recent file didn't")
        let log = Tidy.load(plan.id)
        check(log?.plan.done?.count == (part?.moved.count ?? 0) + (rest?.moved.count ?? 0) && log?.made.contains { $0.hasSuffix("/Installers") } == true && log?.made.contains { $0.hasSuffix("/images") } == false,
              "tidy: the undo log has every move and only the folders it made")

        // Undo.
        let undo = try? Tidy.undoPlan(plan.id)
        check(snapshot() == before, "tidy: undo puts everything back as it was")
        check(undo?.stuck.isEmpty == true && undo?.removed.contains("Installers") == true && !fm.fileExists(atPath: dl.appendingPathComponent("Installers").path)
              && fm.fileExists(atPath: dl.appendingPathComponent("images").path), "tidy: undo removes only the folders it made", "\(String(describing: undo))")
        check((try? Tidy.undoPlan(plan.id)) == nil && (try? Tidy.applyPlan(plan.id, home: home)) == nil && (try? Tidy.applyPlan("tidy-nope", home: home)) == nil,
              "tidy: no second undo, no apply after undo, no unknown plan")

        // The tools: listing and planning only read; apply and undo change things (so they ask first).
        check(WrenTools.named("files_list")?.effect == .read && WrenTools.named("tidy_plan")?.effect == .read
              && WrenTools.named("tidy_apply")?.effect == .write && WrenTools.named("tidy_undo")?.effect == .write,
              "tidy: list and plan read; apply and undo change things")
        check(MCPBridge.tools(for: MCPBridge.rakazoID).contains { $0.name == "tidy_apply" } && !MCPBridge.readOnly("tidy_apply") && MCPBridge.readOnly("files_list"),
              "tidy: the tools reach Plain's manifest with the right read/change mark")
    }
}
