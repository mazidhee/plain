import Foundation

/// Renaming files the agent calls directly: each file keeps its folder (a new name only), inside the
/// home folder, never in Library, a hidden folder or an app, never a symlink, and never over another
/// file. Every rename is logged as it happens so the whole batch can be undone. The common case is a
/// download Chrome or Safari left as "name.pdf.crdownload" / "name.pdf.download" though it finished:
/// the suffix comes off only when the file's own bytes show a complete PDF, Office file or image.
extension Tidy {
    struct RenameRecord: Codable {
        struct Done: Codable, Equatable { var from: String; var to: String }
        var id: String
        var created: Date
        var done: [Done] = []
        var undone: Bool = false
    }

    struct RenameItem { var path: String; var to: String }

    /// Browser suffixes on a download that may have finished after all.
    static let downloadSuffixes: Set<String> = ["crdownload", "download", "part", "partial", "opdownload"]

    // MARK: Files

    /// The file the agent named, checked like a tidy folder: its folder is inside home (symlinks
    /// resolved), not Library, hidden or an app; the file itself isn't hidden, a folder or a symlink.
    static func safeFile(_ text: String, home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> URL {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { throw Refusal(text: "Which file? Give its path, like ~/Downloads/offer.pdf.crdownload.") }
        let homeURL = home.resolvingSymlinksInPath().standardizedFileURL
        let raw: URL = t.hasPrefix("~/") ? homeURL.appendingPathComponent(String(t.dropFirst(2)))
            : t.hasPrefix("/") ? URL(fileURLWithPath: t) : homeURL.appendingPathComponent(t)
        let name = raw.standardizedFileURL.lastPathComponent
        guard !name.isEmpty, name != "..", name != "." else { throw Refusal(text: "\(t) isn't a file.") }
        if name.hasPrefix(".") { throw Refusal(text: "\(name) is a hidden file. Plain leaves those alone.") }
        let folder = try safeFolder(raw.standardizedFileURL.deletingLastPathComponent().path, home: homeURL, allowHome: true)
        let url = folder.appendingPathComponent(name)
        let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isRegularFileKey])
        guard let v else { throw Refusal(text: "There's no file at \(display(url, home: homeURL)).") }
        if v.isSymbolicLink == true { throw Refusal(text: "\(name) is a shortcut (symlink), not a file. Plain doesn't rename those.") }
        if v.isPackage == true { throw Refusal(text: "\(name) is an app or package. Plain doesn't rename those.") }
        if v.isDirectory == true { throw Refusal(text: "\(name) is a folder. files_rename renames files only.") }
        guard v.isRegularFile == true else { throw Refusal(text: "\(name) isn't an ordinary file.") }
        return url
    }

    /// The new name: a plain file name (a path is accepted only when it's the same folder), not hidden,
    /// not a folder name like "..", at most 255 bytes. Empty means "drop the download suffix".
    static func newName(_ to: String, for file: URL) throws -> String {
        var t = to.trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = file.pathExtension.lowercased()
        if t.isEmpty {
            guard downloadSuffixes.contains(ext) else { throw Refusal(text: "What should \(file.lastPathComponent) be called? Give the new name in to.") }
            t = file.deletingPathExtension().lastPathComponent
        }
        if t.contains("/") {
            let parent = URL(fileURLWithPath: (t as NSString).expandingTildeInPath).deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
            guard parent == file.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path else {
                throw Refusal(text: "files_rename only renames within the same folder. To move \(file.lastPathComponent) to another folder, use a tidy plan.")
            }
            t = (t as NSString).lastPathComponent
        }
        guard !t.isEmpty, t != ".", t != "..", !t.hasPrefix("."), !t.contains(":"), t.utf8.count <= 255,
              t.rangeOfCharacter(from: .controlCharacters) == nil else {
            throw Refusal(text: "\"\(t)\" isn't a name Plain will give a file (no hidden names, slashes, colons or names over 255 characters).")
        }
        return t
    }

    /// What a file's first and last bytes say it is, and whether it's whole: "pdf", "office" (a zip:
    /// docx, xlsx, pptx, pages…), "ole" (old .doc/.xls/.ppt), "png", "jpeg"; complete when the end
    /// marker is there too. nil when the bytes are none of these.
    static func sniff(_ url: URL) -> (kind: String, complete: Bool)? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let head = (try? h.read(upToCount: 8)) ?? Data()
        let size = (try? h.seekToEnd()) ?? 0
        let tailCount = UInt64(min(Int(size), 66_000))
        try? h.seek(toOffset: size - tailCount)
        let tail = (try? h.read(upToCount: Int(tailCount))) ?? Data()
        func starts(_ bytes: [UInt8]) -> Bool { head.count >= bytes.count && Array(head.prefix(bytes.count)) == bytes }
        func tailHas(_ bytes: [UInt8]) -> Bool { tail.range(of: Data(bytes)) != nil }
        if starts(Array("%PDF-".utf8)) { return ("pdf", tail.suffix(2048).range(of: Data("%%EOF".utf8)) != nil) }
        if starts([0x50, 0x4B, 0x03, 0x04]) { return ("office", tailHas([0x50, 0x4B, 0x05, 0x06])) }
        if starts([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) { return ("ole", size >= 1536 && size % 512 == 0) }
        if starts([0x89, 0x50, 0x4E, 0x47]) { return ("png", tail.suffix(16).range(of: Data("IEND".utf8)) != nil) }
        if starts([0xFF, 0xD8, 0xFF]) { return ("jpeg", tail.suffix(2) == Data([0xFF, 0xD9])) }
        return nil
    }

    static let sniffedExtensions: [String: Set<String>] = [
        "pdf": ["pdf"],
        "office": ["docx", "xlsx", "pptx", "zip", "epub", "pages", "key", "numbers", "odt", "ods", "odp"],
        "ole": ["doc", "xls", "ppt", "msg"],
        "png": ["png"],
        "jpeg": ["jpg", "jpeg"],
    ]

    /// When a rename takes a download suffix off, the file must really be the finished kind its new
    /// name says. Returns why not, or nil when it's fine (or no suffix comes off).
    static func unfinished(_ file: URL, to name: String) -> String? {
        guard downloadSuffixes.contains(file.pathExtension.lowercased()) else { return nil }
        let ext = (name as NSString).pathExtension.lowercased()
        guard !downloadSuffixes.contains(ext) else { return nil }
        guard let s = sniff(file) else {
            return "can't tell from its contents that this download finished (Plain checks PDFs, Word, Excel, PowerPoint and Pages files, zips and images); download it again"
        }
        guard sniffedExtensions[s.kind]?.contains(ext) == true else {
            return "its contents are \(s.kind == "office" ? "a zip-based file (docx, xlsx, pptx or zip)" : s.kind == "ole" ? "an old Office file" : "a \(s.kind.uppercased())"), not .\(ext)"
        }
        guard s.complete else { return "the download didn't finish (the file is cut short); download it again" }
        return nil
    }

    static func saveRename(_ r: RenameRecord) {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]; enc.dateEncodingStrategy = .iso8601
        guard let d = try? enc.encode(r) else { return }
        let url = store.appendingPathComponent("\(r.id).json")
        try? d.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    static func loadRename(_ id: String) -> RenameRecord? {
        let clean = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.range(of: #"^rename-[A-Za-z0-9-]+$"#, options: .regularExpression) != nil else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: store.appendingPathComponent("\(clean).json"))).flatMap { try? dec.decode(RenameRecord.self, from: $0) }
    }

    /// Renames without ever replacing anything: the kernel refuses if the new name is taken.
    private static func renameExclusive(_ from: String, _ to: String) -> Int32? {
        renamex_np(from, to, UInt32(RENAME_EXCL)) == 0 ? nil : errno
    }

    // MARK: Rename and undo

    /// Renames each file in its own folder. A refused or unsafe item is skipped with the reason, the
    /// others still go. The undo log is saved after every rename.
    static func rename(_ items: [RenameItem], home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> (record: RenameRecord, renamed: [RenameRecord.Done], skipped: [String]) {
        guard !items.isEmpty else { throw Refusal(text: "Nothing to rename. Send items: [{path, to}].") }
        guard items.count <= 200 else { throw Refusal(text: "That's \(items.count) files; rename up to 200 at a time.") }
        var r = RenameRecord(id: "rename-" + UUID().uuidString.prefix(8).lowercased(), created: Date())
        var skipped: [String] = []
        for item in items {
            let label = (item.path as NSString).lastPathComponent
            do {
                let file = try safeFile(item.path, home: home)
                let name = try newName(item.to, for: file)
                guard name != file.lastPathComponent else { skipped.append("\(label): already called that"); continue }
                if let why = unfinished(file, to: name) { skipped.append("\(label): \(why)"); continue }
                let target = file.deletingLastPathComponent().appendingPathComponent(name)
                // A change of case only ("cv.pdf" → "CV.pdf") is the same file on macOS's disks.
                let sameFile = name.lowercased() == file.lastPathComponent.lowercased()
                    && (try? FileManager.default.attributesOfItem(atPath: target.path)[.systemFileNumber] as? Int) == (try? FileManager.default.attributesOfItem(atPath: file.path)[.systemFileNumber] as? Int)
                if !sameFile, FileManager.default.fileExists(atPath: target.path) || (try? target.checkResourceIsReachable()) == true {
                    skipped.append("\(label): \(name) already exists there (Plain never replaces a file)"); continue
                }
                let failed = sameFile ? (Foundation.rename(file.path, target.path) == 0 ? nil : errno) : renameExclusive(file.path, target.path)
                if let e = failed { skipped.append("\(label): \(e == EEXIST ? "\(name) already exists there" : String(cString: strerror(e)))"); continue }
                r.done.append(.init(from: file.path, to: target.path))
                saveRename(r)
            } catch { skipped.append("\(label): \((error as? Refusal)?.text ?? "\(error)")") }
        }
        if r.done.isEmpty, !skipped.isEmpty, items.count == 1 { throw Refusal(text: "Didn't rename it: " + skipped[0]) }
        saveRename(r)
        return (r, r.done, skipped)
    }

    /// Gives every renamed file its old name back, when the old name is still free.
    static func undoRename(_ id: String) throws -> (record: RenameRecord, back: Int, stuck: [String]) {
        guard var r = loadRename(id) else { throw Refusal(text: "There's no rename \(id).") }
        guard !r.done.isEmpty else { throw Refusal(text: "Rename \(id) didn't rename anything, so there's nothing to undo.") }
        if r.undone { throw Refusal(text: "Rename \(id) was already undone.") }
        var back = 0, stuck: [String] = []
        for d in r.done.reversed() {
            let name = (d.to as NSString).lastPathComponent
            guard (d.from as NSString).deletingLastPathComponent == (d.to as NSString).deletingLastPathComponent else { stuck.append("\(name): not a same-folder rename"); continue }
            guard FileManager.default.fileExists(atPath: d.to) else { stuck.append("\(name): no longer there"); continue }
            let caseOnly = d.from.lowercased() == d.to.lowercased()
            if !caseOnly, FileManager.default.fileExists(atPath: d.from) { stuck.append("\(name): something else now has its old name"); continue }
            let failed = caseOnly ? (Foundation.rename(d.to, d.from) == 0 ? nil : errno) : renameExclusive(d.to, d.from)
            if let e = failed { stuck.append("\(name): \(String(cString: strerror(e)))") } else { back += 1 }
        }
        r.undone = true
        saveRename(r)
        return (r, back, stuck)
    }

    /// The items the agent sent: a JSON array (or its text) of {path, to?}.
    static func renameItems(_ raw: Any?) -> [RenameItem]? {
        var value = raw
        if let text = value as? String, let data = text.data(using: .utf8) { value = try? JSONSerialization.jsonObject(with: data) }
        if let one = value as? [String: Any] { value = [one] }
        guard let list = value as? [[String: Any]] else { return nil }
        return list.compactMap { x in
            guard let path = (x["path"] ?? x["file"] ?? x["from"]) as? String else { return nil }
            return RenameItem(path: path, to: (x["to"] ?? x["name"]) as? String ?? "")
        }
    }
}
