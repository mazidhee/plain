import CryptoKit
import Foundation

/// The folder tools the agent calls directly: list a folder, propose a tidy (worked out in code, no
/// Claude call), apply it after the owner's yes, and undo it. Only folders inside the home folder,
/// never Library or hidden folders. Moves only: nothing is renamed, deleted or overwritten, folders
/// already there (and what's in them) stay as they are, and every move is logged so it can be undone.
extension Tidy {
    struct Refusal: Error { var text: String }

    /// What a tidy keeps about itself: the plan, what it flagged, and the undo log as moves happen.
    struct Record: Codable {
        struct Flag: Codable, Equatable { var kind: String; var files: [String]; var note: String }
        var id: String
        var created: Date
        var plan: TidyPlan
        var flags: [Flag]
        /// Left where they are, and why.
        var kept: [String]
        /// Folders the tidy made (undo removes only these, and only when empty).
        var made: [String] = []
        var skipped: [String] = []
    }

    enum Kind: String, CaseIterable {
        case school = "School", work = "Work", installers = "Installers", images = "Images", videos = "Videos"
        case documents = "Documents", archives = "Archives", other = "Other"
    }

    static let extensions: [Kind: Set<String>] = [
        .installers: ["dmg", "pkg", "mpkg", "exe", "msi", "apk", "deb", "rpm", "appimage", "app", "xip"],
        .images: ["jpg", "jpeg", "png", "gif", "heic", "heif", "webp", "svg", "tif", "tiff", "bmp", "raw", "cr2", "nef", "dng", "ico", "psd"],
        .videos: ["mp4", "mov", "m4v", "avi", "mkv", "webm", "wmv", "flv", "3gp"],
        .archives: ["zip", "rar", "7z", "tar", "gz", "tgz", "bz2", "xz", "zst"],
        .documents: ["pdf", "doc", "docx", "txt", "rtf", "md", "pages", "key", "numbers", "ppt", "pptx", "xls", "xlsx", "csv", "tsv", "odt", "ods", "odp", "epub", "json", "html", "xml"],
    ]
    static let partial: Set<String> = ["crdownload", "download", "part", "partial", "opdownload"]
    static let schoolWords = ["lecture", "assignment", "exam", "past question", "pastquestion", "semester", "tutorial", "syllabus",
                              "course outline", "courseoutline", "timetable", "coursework", "handout", "matric", "faculty", "transcript", "school fees", "registration"]
    static let schoolSources = [".edu", ".ac.", "moodle", "classroom.google", "canvas", "blackboard", "lms."]
    static let workWords = ["invoice", "contract", "payslip", "pay slip", "offer letter", "nda", "proposal", "prd", "roadmap", "okr",
                            "meeting", "minutes", "agenda", "quarterly", "receipt", "statement"]
    static let workSources = ["sharepoint", "teams.microsoft", "slack", "notion.so", "atlassian", "jira", "metabase", "office.com", "onedrive", "outlook"]
    static let bigBytes = 500 * 1_000_000
    static let recentDays = 2.0
    static let oldInstallerDays = 14.0

    // MARK: Folders

    /// The folder the agent named ("Downloads", "~/Documents/school", a full path), checked: inside the
    /// home folder once symlinks are resolved, not Library or a hidden folder, not inside an app, a folder.
    static func safeFolder(_ text: String, home: URL = FileManager.default.homeDirectoryForCurrentUser, allowHome: Bool = false) throws -> URL {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw Refusal(text: "Which folder? For example Downloads, Desktop, Documents or ~/Documents/school.") }
        let homeURL = home.resolvingSymlinksInPath().standardizedFileURL
        var url: URL
        if t == "~" { url = homeURL }
        else if t.hasPrefix("~/") { url = homeURL.appendingPathComponent(String(t.dropFirst(2))) }
        else if t.hasPrefix("/") { url = URL(fileURLWithPath: t) }
        else if t.contains("/") { url = homeURL.appendingPathComponent(t) }
        else if let name = ["Downloads", "Desktop", "Documents", "Pictures", "Movies", "Music"].first(where: { t.lowercased().contains($0.lowercased()) }) {
            url = homeURL.appendingPathComponent(name)   // "Downloads", "my downloads folder"
        } else { url = homeURL.appendingPathComponent(t) }
        url = url.resolvingSymlinksInPath().standardizedFileURL
        let path = url.path, root = homeURL.path
        guard path == root || path.hasPrefix(root + "/") else {
            throw Refusal(text: "\(t) is outside the home folder. I only look at and tidy folders in your home folder (Downloads, Desktop, Documents and the like).")
        }
        if path == root, !allowHome { throw Refusal(text: "I won't tidy the whole home folder. Pick a folder in it, like Downloads or Desktop.") }
        let parts = path == root ? [] : String(path.dropFirst(root.count + 1)).split(separator: "/").map(String.init)
        if parts.first == "Library" || parts.contains(where: { $0.hasPrefix(".") }) {
            throw Refusal(text: "\(t) is a system or hidden folder (Library, or a folder starting with a dot). Those hold apps' own data, so I leave them alone.")
        }
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        guard v?.isDirectory == true else { throw Refusal(text: "There's no folder at \(display(url, home: homeURL)).") }
        if v?.isPackage == true || parts.contains(where: { ["app", "bundle", "photoslibrary", "framework"].contains(($0 as NSString).pathExtension.lowercased()) }) {
            throw Refusal(text: "\(display(url, home: homeURL)) is an app or package, not a folder to list or tidy.")
        }
        return url
    }

    static func display(_ url: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let root = home.resolvingSymlinksInPath().standardizedFileURL.path
        return url.path == root ? "~" : url.path.hasPrefix(root + "/") ? "~" + url.path.dropFirst(root.count) : url.path
    }

    // MARK: Kinds

    /// Where a download came from (the browser's "Where from"), when macOS kept it.
    static func whereFrom(_ url: URL) -> [String] {
        let attr = "com.apple.metadata:kMDItemWhereFroms"
        let n = getxattr(url.path, attr, nil, 0, 0, 0)
        guard n > 0 else { return [] }
        var data = Data(count: n)
        let read = data.withUnsafeMutableBytes { getxattr(url.path, attr, $0.baseAddress, n, 0, 0) }
        guard read == n else { return [] }
        return (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String] ?? []
    }

    /// School or work by the name or where it came from, else by what kind of file it is.
    static func kind(_ name: String, from sources: [String] = []) -> Kind {
        let ext = (name as NSString).pathExtension.lowercased()
        if extensions[.installers]!.contains(ext) { return .installers }
        let lower = name.lowercased(), src = sources.joined(separator: " ").lowercased()
        let stem = (lower as NSString).deletingPathExtension
        let course = stem.range(of: #"(^|[^a-z])(?!img|dsc|vid|scr|pxl)[a-z]{3}[ _-]?\d{3}([^0-9]|$)"#, options: .regularExpression) != nil
        if course || schoolWords.contains(where: { lower.contains($0) }) || schoolSources.contains(where: { src.contains($0) }) { return .school }
        if workWords.contains(where: { word($0, in: stem) }) || workSources.contains(where: { src.contains($0) }) { return .work }
        for k in [Kind.images, .videos, .archives, .documents] where extensions[k]!.contains(ext) { return k }
        return .other
    }

    /// A whole word (so "nda" isn't found in "calendar").
    private static func word(_ w: String, in text: String) -> Bool {
        text.range(of: "(^|[^a-z])" + NSRegularExpression.escapedPattern(for: w) + "([^a-z]|$)", options: .regularExpression) != nil
    }

    // MARK: Listing

    static func size(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
    static let dayFormat: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f }()

    static func sorted(_ entries: [Entry], by sort: String) -> [Entry] {
        switch sort.lowercased() {
        case "name": return entries.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case "size": return entries.sorted { $0.bytes > $1.bytes }
        case "kind": return entries.sorted { ($0.folder ? "" : kind($0.name).rawValue, $0.name.lowercased()) < ($1.folder ? "" : kind($1.name).rawValue, $1.name.lowercased()) }
        default: return entries.sorted { $0.modified > $1.modified }
        }
    }

    /// A folder for the agent: totals, kinds, then entries (and subfolders' entries down to `depth`),
    /// capped so a folder of thousands stays readable.
    static func listText(_ folder: URL, depth: Int = 1, sort: String = "date", home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let all = listing(folder, limit: 100_000)
        let files = all.filter { !$0.folder }, folders = all.filter(\.folder)
        let total = files.reduce(0) { $0 + $1.bytes }
        var out = ["\(display(folder, home: home)): \(all.count) item\(all.count == 1 ? "" : "s"): \(files.count) file\(files.count == 1 ? "" : "s") (\(size(total))), \(folders.count) folder\(folders.count == 1 ? "" : "s"). Hidden files left out."]
        if all.isEmpty { return out[0] + "\nIt's empty, or macOS didn't let Plain see into it." }
        if !files.isEmpty {
            var kinds: [Kind: (n: Int, bytes: Int)] = [:]
            for f in files { let k = kind(f.name); kinds[k, default: (0, 0)].n += 1; kinds[k]!.bytes += f.bytes }
            out.append("Kinds: " + Kind.allCases.compactMap { k in kinds[k].map { "\($0.n) \(k.rawValue.lowercased()) (\(size($0.bytes)))" } }.joined(separator: ", ") + ".")
            let dates = files.map(\.modified)
            out.append("Newest \(dayFormat.string(from: dates.max()!)), oldest \(dayFormat.string(from: dates.min()!)).")
        }
        let shown = sort.isEmpty ? "date" : sort.lowercased()
        out.append("Sorted by \(["name", "size", "kind"].contains(shown) ? shown : "date, newest first"):")
        var lines = 0
        func add(_ entries: [Entry], in dir: URL, level: Int) {
            let cap = level == 1 ? 80 : level == 2 ? 20 : 10
            let pad = String(repeating: "  ", count: level - 1)
            for e in sorted(entries, by: sort).prefix(cap) {
                guard lines < 300 else { return }
                lines += 1
                if e.folder {
                    let inside = listing(dir.appendingPathComponent(e.name), limit: 100_000)
                    out.append("\(pad)[folder] \(e.name)/  \(inside.count) item\(inside.count == 1 ? "" : "s")  \(dayFormat.string(from: e.modified))")
                    if level < depth { add(inside, in: dir.appendingPathComponent(e.name), level: level + 1) }
                } else {
                    out.append("\(pad)\(e.name)  \(kind(e.name).rawValue.lowercased())  \(size(e.bytes))  \(dayFormat.string(from: e.modified))")
                }
            }
            if entries.count > cap { out.append("\(pad)… and \(entries.count - cap) more here (list a subfolder, or sort by name, size or kind, to see others).") }
        }
        add(all, in: folder, level: 1)
        if lines >= 300 { out.append("(Stopped at 300 lines; list a subfolder for the rest.)") }
        return out.joined(separator: "\n")
    }

    // MARK: Plans

    static var store: URL {
        let d = PlainPaths.directory.appendingPathComponent("tidy", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return d
    }

    static func save(_ r: Record) {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601
        guard let d = try? enc.encode(r) else { return }
        let url = store.appendingPathComponent("\(r.id).json")
        try? d.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func load(_ id: String) -> Record? {
        let clean = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.range(of: #"^tidy-[A-Za-z0-9-]+$"#, options: .regularExpression) != nil else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: store.appendingPathComponent("\(clean).json"))).flatMap { try? dec.decode(Record.self, from: $0) }
    }

    /// Same content: same size, then the same SHA-256 (whole file up to 200 MB; past that its first
    /// and last 4 MB).
    static func fingerprint(_ url: URL, bytes: Int) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var sha = SHA256()
        if bytes <= 200_000_000 {
            while let chunk = try? h.read(upToCount: 4_000_000), !chunk.isEmpty { sha.update(data: chunk) }
        } else {
            if let a = try? h.read(upToCount: 4_000_000) { sha.update(data: a) }
            try? h.seek(toOffset: UInt64(bytes - 4_000_000))
            if let b = try? h.read(upToCount: 4_000_000) { sha.update(data: b) }
        }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// A proposal for a folder: loose files into folders by school, work or kind (folders already
    /// there are reused by name), with duplicates, old installers and big files flagged. Nothing moves.
    static func plan(_ folderText: String, home: URL = FileManager.default.homeDirectoryForCurrentUser, now: Date = Date()) throws -> Record {
        let folder = try safeFolder(folderText, home: home)
        let all = listing(folder, limit: 100_000)
        let existing = Dictionary(all.filter(\.folder).map { ($0.name.lowercased(), $0.name) }, uniquingKeysWith: { a, _ in a })
        let files = all.filter { !$0.folder }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        var moves: [TidyPlan.Move] = [], kept: [String] = [], flags: [Record.Flag] = []
        var unfinished: [String] = [], recent: [String] = []
        for f in files {
            let ext = (f.name as NSString).pathExtension.lowercased()
            if partial.contains(ext) { unfinished.append(f.name); continue }
            if now.timeIntervalSince(f.modified) < recentDays * 86400 { recent.append(f.name); continue }
            let k = kind(f.name, from: whereFrom(folder.appendingPathComponent(f.name)))
            let name = existing[k.rawValue.lowercased()] ?? existing[String(k.rawValue.dropLast()).lowercased()] ?? k.rawValue
            guard name != f.name else { continue }
            moves.append(.init(file: f.name, to: name, id: "m\(moves.count + 1)"))
        }
        if !recent.isEmpty { kept.append("\(recent.count) changed in the last two days (maybe still in use): " + recent.prefix(10).joined(separator: ", ") + (recent.count > 10 ? ", …" : "")) }
        if !unfinished.isEmpty {
            kept.append("\(unfinished.count) unfinished download\(unfinished.count == 1 ? "" : "s")")
            flags.append(.init(kind: "unfinished", files: unfinished, note: "Downloads that may never have finished. Plain leaves them; the owner can delete them. One that did finish can get its real name back with files_rename (it checks the file is whole first)."))
        }
        let subfolders = all.filter(\.folder).count
        if subfolders > 0 { kept.append("\(subfolders) folder\(subfolders == 1 ? "" : "s") already there, with everything in them") }
        // Duplicates.
        let bySize = Dictionary(grouping: files.filter { $0.bytes > 0 && !partial.contains(($0.name as NSString).pathExtension.lowercased()) }, by: \.bytes).filter { $0.value.count > 1 }
        for (bytes, group) in bySize.sorted(by: { $0.key > $1.key }) {
            let byHash = Dictionary(grouping: group, by: { fingerprint(folder.appendingPathComponent($0.name), bytes: bytes) ?? UUID().uuidString }).filter { $0.value.count > 1 }
            for (_, same) in byHash {
                let names = same.sorted { $0.modified < $1.modified }.map(\.name)
                flags.append(.init(kind: "duplicates", files: names, note: "Same content (\(size(bytes)) each); \(names[0]) is the oldest. Plain moves them like any file and deletes none."))
            }
        }
        let oldInstallers = files.filter { kind($0.name) == .installers && now.timeIntervalSince($0.modified) > oldInstallerDays * 86400 }
        if !oldInstallers.isEmpty {
            flags.append(.init(kind: "old installers", files: oldInstallers.map(\.name), note: "Installers more than two weeks old (\(size(oldInstallers.reduce(0) { $0 + $1.bytes })) in all); once installed they're usually safe to delete. Plain doesn't delete them."))
        }
        let big = files.filter { $0.bytes >= bigBytes }.sorted { $0.bytes > $1.bytes }
        if !big.isEmpty { flags.append(.init(kind: "big files", files: big.map { "\($0.name) (\(size($0.bytes)))" }, note: "500 MB or more each.")) }
        let tp = TidyPlan(folder: folder.path, summary: "", moves: moves)
        let groups = tp.groups
        let summary = moves.isEmpty ? "Nothing to move in \(folder.lastPathComponent)."
            : "Move \(moves.count) file\(moves.count == 1 ? "" : "s") in \(folder.lastPathComponent) into \(groups.count) folder\(groups.count == 1 ? "" : "s"): " + groups.map { "\($0.folder) \($0.files.count)" }.joined(separator: ", ") + "."
        var record = Record(id: "tidy-" + UUID().uuidString.prefix(8).lowercased(), created: now, plan: tp, flags: flags, kept: kept)
        record.plan.summary = summary
        save(record)
        return record
    }

    static func planText(_ r: Record, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let folder = URL(fileURLWithPath: r.plan.folder)
        let existing = Set(listing(folder, limit: 100_000).filter(\.folder).map(\.name))
        var out = ["Tidy plan \(r.id) for \(display(folder, home: home)). Nothing has moved; nothing is ever deleted or renamed.", r.plan.summary]
        for g in r.plan.groups {
            let ids = Dictionary(r.plan.moves.map { ($0.file, $0.id ?? "") }, uniquingKeysWith: { a, _ in a })
            let names = g.files.prefix(25).map { "\(ids[$0] ?? "") \($0)" }
            out.append("\(g.folder)\(existing.contains(g.folder) ? " (already there)" : " (new folder)"), \(g.files.count): " + names.joined(separator: "; ") + (g.files.count > 25 ? "; and \(g.files.count - 25) more" : ""))
        }
        if !r.kept.isEmpty { out.append("Left where they are: " + r.kept.joined(separator: "; ") + ".") }
        if !r.flags.isEmpty {
            out.append("Flagged for the owner to decide (Plain won't delete anything):")
            for f in r.flags { out.append("- \(f.kind): " + f.files.prefix(12).joined(separator: ", ") + (f.files.count > 12 ? ", and \(f.files.count - 12) more" : "") + ". \(f.note)") }
        }
        if !r.plan.moves.isEmpty {
            out.append("Show the owner this plan. Only after they say yes: tidy_apply {id: \"\(r.id)\"} for all of it, or with ids (move ids like m1,m4, file names or folder names like Installers) for part. tidy_undo {id: \"\(r.id)\"} puts everything back.")
        }
        return out.joined(separator: "\n")
    }

    // MARK: Apply and undo

    /// Does the approved moves (all, or those picked by move id, file name or folder name). A name
    /// already taken where it's going is skipped, never renamed or overwritten. The undo log is saved
    /// after every move.
    static func applyPlan(_ id: String, ids: [String] = [], home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> (record: Record, moved: [TidyPlan.Done], skipped: [String]) {
        guard var r = load(id) else { throw Refusal(text: "There's no tidy plan \(id). Make one with tidy_plan first.") }
        if r.plan.undone == true { throw Refusal(text: "Tidy \(id) was undone. Make a new plan with tidy_plan.") }
        let base = try safeFolder(r.plan.folder, home: home)
        guard base.path == URL(fileURLWithPath: r.plan.folder).resolvingSymlinksInPath().standardizedFileURL.path else { throw Refusal(text: "The folder for \(id) moved. Make a new plan.") }
        let want = Set(ids.map { $0.lowercased() })
        let already = Set((r.plan.done ?? []).map { ($0.from as NSString).lastPathComponent })
        let picked = r.plan.moves.filter { m in
            !already.contains(m.file) && (want.isEmpty || want.contains((m.id ?? "").lowercased()) || want.contains(m.file.lowercased()) || want.contains(m.to.lowercased()))
        }
        if !want.isEmpty, picked.isEmpty, already.isEmpty { throw Refusal(text: "None of \(ids.joined(separator: ", ")) is in plan \(id). Use its move ids (m1…), file names or folder names.") }
        let fm = FileManager.default
        var moved: [TidyPlan.Done] = [], skipped: [String] = []
        for m in picked {
            guard let to = clean(m.to), !m.file.contains("/"), !m.file.hasPrefix(".") else { skipped.append("\(m.file): not a safe move"); continue }
            let from = base.appendingPathComponent(m.file)
            let v = try? from.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey])
            guard fm.fileExists(atPath: from.path) || v?.isSymbolicLink == true else { skipped.append("\(m.file): not there any more"); continue }
            if v?.isDirectory == true, v?.isPackage != true { skipped.append("\(m.file): a folder, left alone"); continue }
            let dir = base.appendingPathComponent(to, isDirectory: true)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: dir.path, isDirectory: &isDir) {
                guard isDir.boolValue else { skipped.append("\(m.file): \(to) is a file, not a folder"); continue }
            } else {
                do { try fm.createDirectory(at: dir, withIntermediateDirectories: true) } catch { skipped.append("\(m.file): couldn't make \(to)"); continue }
                var made = base
                for part in to.split(separator: "/") {
                    made.appendPathComponent(String(part))
                    if !r.made.contains(made.path) { r.made.append(made.path) }
                }
            }
            let target = dir.appendingPathComponent(m.file)
            if fm.fileExists(atPath: target.path) { skipped.append("\(m.file): \(to) already has a file by that name"); continue }
            do {
                try fm.moveItem(at: from, to: target)
                let d = TidyPlan.Done(from: from.path, to: target.path)
                moved.append(d)
                r.plan.done = (r.plan.done ?? []) + [d]
                r.plan.doneAt = Date()
                save(r)
            } catch { skipped.append("\(m.file): \(error.localizedDescription)") }
        }
        r.skipped += skipped
        save(r)
        return (r, moved, skipped)
    }

    /// Puts back everything the tidy moved, when the old place is still free, and removes the folders
    /// it made if they're empty again (a Finder .DS_Store aside).
    static func undoPlan(_ id: String) throws -> (record: Record, back: Int, stuck: [String], removed: [String]) {
        guard var r = load(id) else { throw Refusal(text: "There's no tidy \(id).") }
        guard let done = r.plan.done, !done.isEmpty else { throw Refusal(text: "Tidy \(id) hasn't moved anything, so there's nothing to undo.") }
        if r.plan.undone == true { throw Refusal(text: "Tidy \(id) was already undone.") }
        let fm = FileManager.default
        let base = r.plan.folder
        var back = 0, stuck: [String] = [], removed: [String] = []
        for d in done.reversed() {
            let name = (d.from as NSString).lastPathComponent
            guard d.from.hasPrefix(base + "/"), d.to.hasPrefix(base + "/") else { stuck.append("\(name): outside the folder"); continue }
            if fm.fileExists(atPath: d.from) { stuck.append("\(name): something is in its old place"); continue }
            if !fm.fileExists(atPath: d.to) { stuck.append("\(name): no longer in \((d.to as NSString).deletingLastPathComponent.replacingOccurrences(of: base + "/", with: ""))"); continue }
            do { try fm.moveItem(atPath: d.to, toPath: d.from); back += 1 } catch { stuck.append("\(name): \(error.localizedDescription)") }
        }
        for dir in r.made.sorted(by: { $0.count > $1.count }) where dir.hasPrefix(base + "/") {
            let left = ((try? fm.contentsOfDirectory(atPath: dir)) ?? ["?"]).filter { $0 != ".DS_Store" }
            if left.isEmpty, (try? fm.removeItem(atPath: dir)) != nil { removed.append((dir as NSString).lastPathComponent) }
        }
        r.plan.undone = true
        save(r)
        return (r, back, stuck, removed)
    }
}
