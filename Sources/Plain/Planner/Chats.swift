import Foundation

/// One conversation with Wren. The Wren pane carries on the current one from day to day; the Chat
/// page lists them all, newest first, the way Tide keeps its chats.
struct WrenChat: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var title: String?
    var createdAt = Date()
    var updatedAt = Date()
    var pinned = false
    var messages: [WrenMessage] = []

    var displayTitle: String { title ?? Self.fallbackTitle(messages) }

    var preview: String {
        guard let m = messages.last else { return "" }
        return String(m.text.replacingOccurrences(of: "\n", with: " ").prefix(140))
    }

    /// The first few words of the first question, until Claude names the chat.
    static func fallbackTitle(_ messages: [WrenMessage]) -> String {
        guard let first = messages.first(where: { $0.role == .me }) else { return "New chat" }
        let words = first.text.split(whereSeparator: \.isWhitespace).prefix(7)
        return words.joined(separator: " ") + (first.text.split(whereSeparator: \.isWhitespace).count > 7 ? "…" : "")
    }

    /// Groups for the history list: Pinned, Today, Yesterday, Previous 7 days, Previous 30 days, then months.
    static func group(_ c: WrenChat, now: Date = Date()) -> String {
        if c.pinned { return "Pinned" }
        let cal = Calendar.current
        if cal.isDate(c.updatedAt, inSameDayAs: now) { return "Today" }
        if cal.isDateInYesterday(c.updatedAt) || cal.isDate(c.updatedAt, inSameDayAs: cal.date(byAdding: .day, value: -1, to: now)!) { return "Yesterday" }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: c.updatedAt), to: cal.startOfDay(for: now)).day ?? 0
        if days < 7 { return "Previous 7 days" }
        if days < 30 { return "Previous 30 days" }
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate(cal.isDate(c.updatedAt, equalTo: now, toGranularity: .year) ? "MMMM" : "MMMM yyyy")
        return f.string(from: c.updatedAt)
    }
}

/// Each chat is one JSON file in chats/.
struct ChatStore {
    var dir: URL {
        let d = PlainPaths.directory.appendingPathComponent("chats", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    func all() -> [WrenChat] {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { JSONFiles.load(WrenChat.self, from: $0) }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func save(_ c: WrenChat) { JSONFiles.save(c, to: dir.appendingPathComponent("\(c.id).json")) }

    func delete(_ id: String) { try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(id).json")) }
}
