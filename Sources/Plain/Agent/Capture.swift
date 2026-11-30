import Foundation
import PDFKit
import Vision
import AppKit

/// Things sent from the phone while away from the Mac: a note, a screenshot of the class chat, a photo of
/// the board, an email or a link, shared to "Send to Plain" (an iPhone Shortcut that saves to iCloud Drive's
/// Plain Inbox). Plain reads each one (text recognition on images, the text of PDFs), and Wren turns it into
/// a to-do, an event, an exam date or a note for planning, and says so. Nothing needs a server.
enum Capture {
    static var inbox: URL {
        let d = PlainPaths.overrideOr(URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/Plain Inbox", isDirectory: true), test: "capture-inbox")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static var done: URL {
        let d = inbox.appendingPathComponent("Done", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    struct Item: Equatable {
        var url: URL
        var sent: Date
        var kind: String        // "note", "image", "pdf", "link"
        var text: String
    }

    /// Files waiting (fully downloaded from iCloud), oldest first.
    static func waiting() -> [URL] {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: inbox, includingPropertiesForKeys: [.creationDateKey, .isDirectoryKey, .ubiquitousItemDownloadingStatusKey], options: [.skipsHiddenFiles])) ?? []
        // iCloud placeholders (".name.icloud") are asked to download and picked up next time.
        if let all = try? fm.contentsOfDirectory(atPath: inbox.path) {
            for f in all where f.hasPrefix(".") && f.hasSuffix(".icloud") { try? fm.startDownloadingUbiquitousItem(at: inbox.appendingPathComponent(f)) }
        }
        return files.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true }
            .sorted { created($0) < created($1) }
    }

    static func created(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast }

    /// Reads one file into text Wren can act on.
    static func read(_ url: URL) -> Item {
        let ext = url.pathExtension.lowercased()
        let sent = created(url)
        switch ext {
        case "png", "jpg", "jpeg", "heic", "heif", "tiff", "gif", "webp":
            return Item(url: url, sent: sent, kind: "image", text: ocr(url) ?? "(an image with no readable text)")
        case "pdf":
            let t = PDFDocument(url: url).map { d in (0..<min(d.pageCount, 6)).compactMap { d.page(at: $0)?.string }.joined(separator: "\n") } ?? ""
            return Item(url: url, sent: sent, kind: "pdf", text: String(t.prefix(6000)))
        case "url", "webloc":
            let raw = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            let link = raw.components(separatedBy: .whitespacesAndNewlines).first { $0.hasPrefix("http") } ?? raw
            return Item(url: url, sent: sent, kind: "link", text: link.replacingOccurrences(of: "<string>", with: "").replacingOccurrences(of: "</string>", with: ""))
        case "rtf", "rtfd":
            let t = (try? NSAttributedString(url: url, options: [:], documentAttributes: nil))?.string ?? ""
            return Item(url: url, sent: sent, kind: "note", text: t)
        default:
            let t = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) ?? ""
            return Item(url: url, sent: sent, kind: t.hasPrefix("http") ? "link" : "note", text: String(t.prefix(6000)))
        }
    }

    /// The text in a screenshot or photo, read on the Mac (Vision), never sent anywhere to read.
    static func ocr(_ url: URL) -> String? {
        guard let img = NSImage(contentsOf: url), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: cg).perform([req])
        let lines = (req.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return lines.isEmpty ? nil : String(lines.joined(separator: "\n").prefix(6000))
    }

    /// Moved out of the inbox once handled, kept for a while in Done.
    static func finish(_ url: URL) {
        let dest = done.appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.removeItem(at: dest)
        try? FileManager.default.moveItem(at: url, to: dest)
    }

    static let prompt = """
    The user sent this to you from their phone (a note, a screenshot, an email or a link they shared to "Send to \
    Plain"), probably in class or out. Work out what it is and act on it with your tools, without asking unless it's \
    truly unclear:
    - something to do ("assignment due Friday", "send Leke the report"): add_todo with the right "when"; if it has a \
      deadline, put the date in the notes, and plan time for it on the right day if that day is already planned.
    - a test, exam, class change or deadline for a course: set_course (exam date, or a note) and, for a dated event, \
      add_event. A class moved or cancelled: say how that day changes.
    - an event or plan ("dinner with Tolu Sat 7pm"): add_event.
    - something that changes today or tomorrow: fix that day with move_block, remove_block or place_day.
    - anything lasting about them: remember.
    Then reply in ONE or two short lines starting "Got it:", saying exactly what you did (from what the tools said), \
    like a calm assistant. If you can't tell what they want, ask with "ask".
    """
}

extension PlainPaths {
    /// The real folder, or one inside PLAIN_DATA_DIR when testing.
    static func overrideOr(_ real: URL, test: String) -> URL {
        if let o = ProcessInfo.processInfo.environment["PLAIN_DATA_DIR"], !o.isEmpty { return URL(fileURLWithPath: o).appendingPathComponent(test, isDirectory: true) }
        return real
    }
}

extension Planner {
    /// Picks up what came in from the phone and hands it to Wren, one at a time.
    func captureTick() {
        guard working == nil, !checkingBack, !capturing else { return }
        guard let file = Capture.waiting().first else { return }
        capturing = true
        let item = Capture.read(file)
        Task {
            defer { Task { @MainActor in self.capturing = false } }
            let now = Date()
            let viewed = Calendar.current.startOfDay(for: now)
            var prompt = await MainActor.run { self.chatPrompt(now: now, viewed: viewed) }
            prompt += "\n\n" + Capture.prompt + "\n\nSent \(Day.dayLabel(item.sent)) \(Day.hhmm(item.sent)) · \(item.kind)\(item.kind == "image" ? " (text read from the picture)" : ""):\n\"\"\"\n\(item.text)\n\"\"\""
            await MainActor.run {
                self.working = "Reading what you sent"
                var m = WrenMessage(role: .me, text: (item.kind == "image" ? "📷 " : "") + ClaudeSessions.clean(item.text, 160), via: "Phone")
                m.at = item.sent
                self.post(m)
            }
            do {
                let (a, steps) = try await self.agentTurn(prompt)
                await MainActor.run {
                    self.apply(a, viewed: viewed, now: now, toolSteps: steps)
                    self.notify(id: "capture-\(Int(now.timeIntervalSince1970))", title: self.identity.displayName, body: a.reply, action: "plain://wren")
                    if AppUsage.secondsIdle() > 300 { self.remoteNotify(a.reply) }
                    Capture.finish(file)
                }
            } catch {
                ClaudeCLI.log("capture failed: \(error)")
                await MainActor.run { self.working = nil }
            }
        }
    }
}
