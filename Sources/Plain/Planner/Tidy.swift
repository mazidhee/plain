import Foundation

/// Tidying a folder: the agent proposes moves into a few subfolders, the user approves, Plain moves
/// them. Nothing is deleted or overwritten, everything stays inside the folder, and it can all be undone.
struct TidyPlan: Codable, Equatable {
    struct Move: Codable, Equatable { var file: String; var to: String; var id: String? = nil }
    struct Done: Codable, Equatable { var from: String; var to: String }

    /// The folder, as a full path.
    var folder: String
    var summary: String
    var moves: [Move]
    var done: [Done]?
    var doneAt: Date?
    var undone: Bool?

    var name: String { (folder as NSString).lastPathComponent }

    /// Subfolders and what goes into each, biggest first.
    var groups: [(folder: String, files: [String])] {
        var order: [String] = []
        var map: [String: [String]] = [:]
        for m in moves {
            if map[m.to] == nil { order.append(m.to) }
            map[m.to, default: []].append(m.file)
        }
        return order.map { ($0, map[$0]!) }.sorted { $0.files.count > $1.files.count }
    }
}

enum Tidy {
    struct Entry { var name: String; var folder: Bool; var bytes: Int; var modified: Date }

    /// "Downloads", "~/Desktop", "my documents" → the folder in the user's home.
    static func resolve(_ text: String) -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("/") || t.hasPrefix("~") {
            let url = URL(fileURLWithPath: (t as NSString).expandingTildeInPath)
            return url.path.hasPrefix(home.path + "/") ? url : nil
        }
        let lower = t.lowercased()
        for name in ["Downloads", "Desktop", "Documents", "Pictures", "Movies", "Music"] where lower.contains(name.lowercased()) {
            return home.appendingPathComponent(name)
        }
        return nil
    }

    /// What's at the top of a folder, newest first, without hidden files.
    static func listing(_ folder: URL, limit: Int = 400) -> [Entry] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey, .isPackageKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return urls.compactMap { u in
            let v = try? u.resourceValues(forKeys: Set(keys))
            return Entry(name: u.lastPathComponent, folder: (v?.isDirectory ?? false) && !(v?.isPackage ?? false), bytes: v?.fileSize ?? 0, modified: v?.contentModificationDate ?? .distantPast)
        }
        .sorted { $0.modified > $1.modified }
        .prefix(limit).map { $0 }
    }

    static func describe(_ entries: [Entry]) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return entries.map { e in
            e.folder ? "[folder] \(e.name)" : "\(e.name)  \(ByteCountFormatter.string(fromByteCount: Int64(e.bytes), countStyle: .file))  \(f.string(from: e.modified))"
        }.joined(separator: "\n")
    }

    /// A subfolder name the agent gave, made safe: relative, no "..", at most two levels.
    static func clean(_ to: String) -> String? {
        let parts = to.split(separator: "/").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && $0 != "." }
        guard !parts.isEmpty, parts.count <= 2, !parts.contains(".."), !parts.contains(where: { $0.hasPrefix(".") }) else { return nil }
        return parts.joined(separator: "/")
    }

    /// Keeps only moves of files that are really there, into safe subfolders, and not a folder into itself.
    static func checked(_ moves: [TidyPlan.Move], in folder: URL) -> [TidyPlan.Move] {
        let names = Set(listing(folder, limit: 2000).map(\.name))
        var seen: Set<String> = []
        return moves.compactMap { m in
            guard names.contains(m.file), !m.file.contains("/"), !seen.contains(m.file), let to = clean(m.to),
                  to.split(separator: "/").first.map(String.init) != m.file else { return nil }
            seen.insert(m.file)
            return .init(file: m.file, to: to, id: m.id)
        }
    }

    /// Does the moves. Never overwrites: a name that's taken gets " 2".
    static func apply(_ plan: TidyPlan) -> [TidyPlan.Done] {
        let fm = FileManager.default
        let base = URL(fileURLWithPath: plan.folder)
        var done: [TidyPlan.Done] = []
        for m in checked(plan.moves, in: base) {
            let from = base.appendingPathComponent(m.file)
            let dir = base.appendingPathComponent(m.to, isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let to = free(dir.appendingPathComponent(m.file))
            if (try? fm.moveItem(at: from, to: to)) != nil { done.append(.init(from: from.path, to: to.path)) }
        }
        return done
    }

    /// Puts everything back where it was, and removes the folders it made if they're empty again.
    static func undo(_ done: [TidyPlan.Done]) -> Int {
        let fm = FileManager.default
        var n = 0
        for d in done.reversed() where !fm.fileExists(atPath: d.from) {
            if (try? fm.moveItem(atPath: d.to, toPath: d.from)) != nil { n += 1 }
        }
        for dir in Set(done.map { ($0.to as NSString).deletingLastPathComponent }) where ((try? fm.contentsOfDirectory(atPath: dir)) ?? ["x"]).filter({ $0 != ".DS_Store" }).isEmpty {
            try? fm.removeItem(atPath: dir)
        }
        return n
    }

    static func free(_ url: URL) -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return url }
        let ext = url.pathExtension, stem = url.deletingPathExtension().lastPathComponent, dir = url.deletingLastPathComponent()
        var i = 2
        while true {
            let c = dir.appendingPathComponent(ext.isEmpty ? "\(stem) \(i)" : "\(stem) \(i).\(ext)")
            if !fm.fileExists(atPath: c.path) { return c }
            i += 1
        }
    }

    static let system = """
    You are Wren, tidying a folder on the user's Mac. You get its top-level contents (newest first, with size \
    and last-changed date). Propose moving loose files into a few clear subfolders (3 to 8), named the way a \
    person would: "Invoices", "Screenshots", "Installers", "Bank statements", "Course notes/Distributed systems". \
    Rules: never delete anything; only move top-level items into subfolders of this folder (at most two levels \
    deep); put files into folders that already exist when they fit; leave alone anything changed in the last \
    two days, folders that are already organised, and anything you're unsure about. Answer with JSON only: \
    {"summary": one or two sentences on what you'd do, "moves": [{"file": exact name, "to": subfolder}]}.
    """
}
