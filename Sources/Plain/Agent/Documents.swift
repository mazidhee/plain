import Foundation
import PDFKit
import Vision

/// The user's documents, known without being asked: a folder is read once (and again when files change),
/// each document summarised in a few lines by a small model, kept in docs-index.json next to Plain's data.
/// Recall searches those summaries and Spotlight's full-text index; reading extracts a file's text.
enum Documents {
    struct Entry: Codable { var path: String; var modified: Date; var summary: String }

    static var indexURL: URL { PlainPaths.file("docs-index.json") }
    static let readable: Set<String> = ["pdf", "docx", "doc", "rtf", "txt", "md", "markdown", "odt", "html", "pages", "jpg", "jpeg", "png", "heic"]

    static func load() -> [String: Entry] { JSONFiles.load([String: Entry].self, from: indexURL) ?? [:] }
    static func save(_ index: [String: Entry]) { JSONFiles.save(index, to: indexURL) }

    /// A file's text, up to `limit` characters; nil for a file about a private topic unless the owner asked.
    static func text(_ path: String, limit: Int = 20_000) -> String? {
        guard let t = rawText(path, limit: limit) else { return nil }
        return PrivateTopics.keep(path, t) ? t : nil
    }

    /// A file's text, unfiltered.
    static func rawText(_ path: String, limit: Int = 20_000) -> String? {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        let ext = url.pathExtension.lowercased()
        var out: String?
        switch ext {
        case "pdf":
            guard let doc = PDFDocument(url: url) else { return nil }
            var s = ""
            for i in 0..<doc.pageCount { s += (doc.page(at: i)?.string ?? "") + "\n"; if s.count > limit { break } }
            out = s
        case "txt", "md", "markdown":
            out = try? String(contentsOf: url, encoding: .utf8)
        case "docx", "doc", "rtf", "odt", "html", "pages":
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
            p.arguments = ["-convert", "txt", "-stdout", url.path]
            let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
            try? p.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            out = String(decoding: data, as: UTF8.self)
        case "jpg", "jpeg", "png", "heic":
            out = ocr(url)
        default:
            return nil
        }
        guard let t = out?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return String(t.prefix(limit))
    }

    /// The readable files under a folder (skipping hidden, package and dependency folders), newest first.
    static func files(in folder: String, max: Int = 400) -> [(String, Date)] {
        let root = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath)
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey, .fileSizeKey],
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [(String, Date)] = []
        for case let url as URL in e {
            let name = url.lastPathComponent
            if ["node_modules", ".git", "build", "dist", ".build", "venv", "__pycache__"].contains(name) { e.skipDescendants(); continue }
            guard readable.contains(url.pathExtension.lowercased()) else { continue }
            let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            if (v?.fileSize ?? 0) > 40_000_000 { continue }
            out.append((url.path, v?.contentModificationDate ?? .distantPast))
            if out.count >= max * 3 { break }
        }
        return Array(out.sorted { $0.1 > $1.1 }.prefix(max))
    }

    /// Reads new and changed files in `folder` and summarises each. Returns (learned, skipped, total).
    static func learn(_ folder: String, max: Int = 120) async -> (Int, Int, Int) {
        var index = load()
        let list = files(in: folder, max: max)
        var learned = 0, skipped = 0
        for (path, modified) in list {
            if let e = index[path], abs(e.modified.timeIntervalSince(modified)) < 1 { continue }
            guard let body = text(path, limit: 9000), body.count > 80 else { skipped += 1; continue }
            let prompt = """
            File: \(path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))

            \(body)
            """
            let system = "Summarise this document for the owner's personal assistant in at most 3 short lines: what it is, the key facts (course, project, people, numbers), and any dates or deadlines. Plain text, no preamble."
            guard let summary = try? await ClaudeCLI.ask(prompt, system: system, model: "haiku", timeout: 90, purpose: "documents") else { skipped += 1; continue }
            index[path] = Entry(path: path, modified: modified, summary: summary.trimmingCharacters(in: .whitespacesAndNewlines))
            learned += 1
            if learned % 10 == 0 { save(index) }
        }
        save(index)
        return (learned, skipped, list.count)
    }

    /// Documents about `query`: summaries that match its words, then Spotlight's full-text matches.
    static func recall(_ query: String, folder: String?, limit: Int = 12) -> String {
        let words = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init).filter { $0.count > 2 }
        let scope = folder.map { ($0 as NSString).expandingTildeInPath }
        let index = load().values.filter { (scope == nil || $0.path.hasPrefix(scope!)) && PrivateTopics.keep($0.path, $0.summary) }
        let scored = index.map { e -> (Entry, Int) in
            let hay = (e.path + " " + e.summary).lowercased()
            return (e, words.filter { hay.contains($0) }.count)
        }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }.prefix(limit)
        var lines = scored.map { "- \($0.0.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")) (\(Day.dayLabel($0.0.modified)))\n  \($0.0.summary.replacingOccurrences(of: "\n", with: "\n  "))" }
        let seen = Set(scored.map(\.0.path))
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind")
        p.arguments = ["-onlyin", scope ?? NSHomeDirectory() + "/Documents", query]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        try? p.run()
        let found = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        let spot = found.split(separator: "\n").map(String.init)
            .filter { !seen.contains($0) && PrivateTopics.keep($0) && readable.contains(($0 as NSString).pathExtension.lowercased()) && !$0.contains("/node_modules/") }
            .prefix(limit)
        if !spot.isEmpty { lines.append("Also mentioned in:\n" + spot.map { "- " + $0.replacingOccurrences(of: NSHomeDirectory(), with: "~") }.joined(separator: "\n")) }
        return lines.isEmpty ? "Nothing in the documents about \"\(query)\"." : lines.joined(separator: "\n")
    }

    /// Text in a photo (an outline, a timetable, a whiteboard), read on this Mac with Vision.
    static func ocr(_ url: URL) -> String? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: image).perform([request])
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.isEmpty ? nil : "(text read from the image)\n" + lines.joined(separator: "\n")
    }

    /// Photos transcribed by Claude (handwriting included), cached by path so each photo is read once.
    static var photoCacheURL: URL { PlainPaths.file("photo-text.json") }

    static func transcribe(_ paths: [String]) async -> [(path: String, text: String)] {
        var cache = JSONFiles.load([String: String].self, from: photoCacheURL) ?? [:]
        let todo = paths.filter { cache[$0] == nil }
        let batches = stride(from: 0, to: todo.count, by: 5).map { Array(todo[$0..<min($0 + 5, todo.count)]) }
        let system = "You transcribe photos of handwritten or printed notes for the owner's assistant. For each file, read it with Read and write its text faithfully, keeping headings, numbering and lists. Mark unreadable words as [?]. Output exactly, for each file in order: a line '=== <full path>' then the transcription. No commentary."
        await withTaskGroup(of: [(String, String)].self) { group in
            var running = 0
            var it = batches.makeIterator()
            func add() -> Bool {
                guard let b = it.next() else { return false }
                group.addTask {
                    guard let out = try? await ClaudeCLI.askAboutFiles("Transcribe these photos.", paths: b, system: system) else { return [] }
                    var found: [(String, String)] = []
                    for part in out.components(separatedBy: "=== ").dropFirst() {
                        let lines = part.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                        let path = String(lines.first ?? "").trimmingCharacters(in: .whitespaces)
                        if b.contains(path) { found.append((path, lines.count > 1 ? String(lines[1]).trimmingCharacters(in: .whitespacesAndNewlines) : "")) }
                    }
                    return found
                }
                return true
            }
            while running < 4, add() { running += 1 }
            for await found in group {
                for (p, t) in found where !t.isEmpty { cache[p] = t }
                _ = add()
            }
        }
        JSONFiles.save(cache, to: photoCacheURL)
        return paths.compactMap { p in cache[p].map { (p, $0) } }
    }
}
