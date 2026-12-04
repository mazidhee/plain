import Foundation

extension SelfTest {
    /// Renaming on a made-up home folder in a temp directory: finished downloads get their name back
    /// (checked by their bytes), names are never taken over, the same path refusals as tidying, a batch
    /// with a bad item still does the rest, and undo gives every name back.
    static func renameChecks() {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent("plain-rename-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: home) }
        let dl = home.appendingPathComponent("Downloads", isDirectory: true)
        func put(_ path: String, _ data: Data) {
            let url = home.appendingPathComponent(path)
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url)
        }
        let pdf = Data("%PDF-1.7\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF\n".utf8)
        let cutPDF = Data("%PDF-1.7\n1 0 obj\n<<>>\nendobj\nstream\n".utf8)
        var docx = Data([0x50, 0x4B, 0x03, 0x04]); docx.append(Data(repeating: 7, count: 200)); docx.append(Data([0x50, 0x4B, 0x05, 0x06])); docx.append(Data(repeating: 0, count: 18))
        put("Downloads/BofA Onboarding Checklist.pdf.crdownload", pdf)
        put("Downloads/Benefits Guide.pdf.download", pdf)
        put("Downloads/Offer Letter.docx.crdownload", docx)
        put("Downloads/Half.pdf.crdownload", cutPDF)
        put("Downloads/Mismatch.docx.crdownload", pdf)
        put("Downloads/Unconfirmed 81234.crdownload", pdf)
        put("Downloads/notes.txt", Data("mine".utf8))
        put("Downloads/taken.txt", Data("already here".utf8))
        put("Downloads/cv.pdf", pdf)
        put("Library/Mail/x.txt", Data("x".utf8))
        put("Downloads/.hidden.txt", Data("h".utf8))
        put("Downloads/Folder/inner.txt", Data("i".utf8))
        try? fm.createSymbolicLink(at: dl.appendingPathComponent("link.txt"), withDestinationURL: URL(fileURLWithPath: "/private/etc/hosts"))
        try? fm.createSymbolicLink(at: dl.appendingPathComponent("etc"), withDestinationURL: URL(fileURLWithPath: "/private/etc"))
        func exists(_ p: String) -> Bool { fm.fileExists(atPath: home.appendingPathComponent(p).path) }
        func text(_ p: String) -> String? { try? String(contentsOf: home.appendingPathComponent(p), encoding: .utf8) }
        func refused(_ path: String, _ to: String = "renamed.txt") -> Bool { (try? Tidy.rename([.init(path: path, to: to)], home: home)) == nil }

        // The bytes decide whether a download finished.
        check(Tidy.sniff(dl.appendingPathComponent("Benefits Guide.pdf.download")).map { $0.kind == "pdf" && $0.complete } == true, "rename: a whole PDF is seen as whole")
        check(Tidy.sniff(dl.appendingPathComponent("Half.pdf.crdownload")).map { $0.kind == "pdf" && !$0.complete } == true, "rename: a cut-off PDF is seen as unfinished")
        check(Tidy.sniff(dl.appendingPathComponent("Offer Letter.docx.crdownload")).map { $0.kind == "office" && $0.complete } == true, "rename: a whole docx (zip) is seen as whole")
        check(Tidy.sniff(dl.appendingPathComponent("notes.txt")) == nil, "rename: plain text isn't a known kind")

        // Refusals: the same rules as tidying, plus no hidden names, no other folder, no overwrite.
        check(refused("/etc/hosts") && refused("/private/etc/hosts") && refused("~/Library/Mail/x.txt"), "rename: outside home and Library are refused")
        check(refused("~/Downloads/.hidden.txt") && refused("~/Downloads/link.txt") && refused("~/Downloads/etc/hosts"), "rename: hidden files and symlinks (in or out of home) are refused")
        check(refused("~/Downloads/Folder") && refused("~/Downloads/nope.txt"), "rename: folders and missing files are refused")
        check(refused("~/Downloads/notes.txt", "../notes.txt") && refused("~/Downloads/notes.txt", "~/Desktop/notes.txt") && refused("~/Downloads/notes.txt", ".notes"),
              "rename: no moving to another folder and no hidden names")
        check(refused("~/Downloads/notes.txt", "taken.txt") && text("Downloads/taken.txt") == "already here" && text("Downloads/notes.txt") == "mine", "rename: never overwrites")
        check(refused("~/Downloads/notes.txt", ""), "rename: an ordinary file needs a new name")

        // A batch: finished downloads get their names back, the rest are skipped with a reason.
        let batch: [Tidy.RenameItem] = [
            .init(path: "~/Downloads/BofA Onboarding Checklist.pdf.crdownload", to: ""),
            .init(path: dl.appendingPathComponent("Benefits Guide.pdf.download").path, to: "Benefits Guide.pdf"),
            .init(path: "Downloads/Offer Letter.docx.crdownload", to: ""),
            .init(path: "~/Downloads/Half.pdf.crdownload", to: ""),
            .init(path: "~/Downloads/Mismatch.docx.crdownload", to: ""),
            .init(path: "~/Downloads/Unconfirmed 81234.crdownload", to: "Tax Form.pdf"),
            .init(path: "~/Downloads/cv.pdf", to: "CV.pdf"),
            .init(path: "~/Downloads/notes.txt", to: "taken.txt"),
        ]
        guard let done = try? Tidy.rename(batch, home: home) else { check(false, "rename: the batch ran"); return }
        check(exists("Downloads/BofA Onboarding Checklist.pdf") && exists("Downloads/Benefits Guide.pdf") && exists("Downloads/Offer Letter.docx") && exists("Downloads/Tax Form.pdf"),
              "rename: finished downloads lose the suffix", "\(done.renamed)")
        check(((try? fm.contentsOfDirectory(atPath: dl.path)) ?? []).contains("CV.pdf"), "rename: a change of case works")
        check(exists("Downloads/Half.pdf.crdownload") && done.skipped.contains { $0.hasPrefix("Half.pdf.crdownload") && $0.contains("didn't finish") }, "rename: an unfinished download keeps its suffix", "\(done.skipped)")
        check(exists("Downloads/Mismatch.docx.crdownload") && done.skipped.contains { $0.hasPrefix("Mismatch") && $0.contains("not .docx") }, "rename: a file whose bytes don't match the new name stays", "\(done.skipped)")
        check(done.renamed.count == 5 && done.skipped.count == 3 && text("Downloads/taken.txt") == "already here", "rename: the rest of a batch still runs", "\(done.skipped)")
        check(Tidy.loadRename(done.record.id)?.done.count == 5, "rename: the undo log has every rename")

        // Undo.
        let undo = try? Tidy.undoRename(done.record.id)
        check(undo?.back == 5 && exists("Downloads/BofA Onboarding Checklist.pdf.crdownload") && exists("Downloads/Unconfirmed 81234.crdownload")
              && ((try? fm.contentsOfDirectory(atPath: dl.path)) ?? []).contains("cv.pdf") && !exists("Downloads/Benefits Guide.pdf"),
              "rename: undo gives every name back", "\(String(describing: undo))")
        check((try? Tidy.undoRename(done.record.id)) == nil && (try? Tidy.undoRename("rename-nope")) == nil && (try? Tidy.undoRename("../x")) == nil, "rename: no second undo, no unknown id")

        // The tools change things (so the app always asks) and reach Plain's manifest.
        check(WrenTools.named("files_rename")?.effect == .write && WrenTools.named("files_rename_undo")?.effect == .write, "rename: the tools change things")
        check(WrenTools.named("files_rename")?.summary.contains(".crdownload") == true, "rename: the summary names the common download case")
        check(MCPBridge.tools(for: MCPBridge.rakazoID).contains { $0.name == "files_rename" } && !MCPBridge.readOnly("files_rename") && !MCPBridge.readOnly("files_rename_undo"),
              "rename: the tools reach Plain's manifest as changes")
        check(Tidy.renameItems(#"[{"path":"~/Downloads/a.pdf.crdownload"}]"#)?.first?.to == "" && Tidy.renameItems(["path": "x", "to": "y"])?.count == 1, "rename: items as JSON text or one object")
    }
}
