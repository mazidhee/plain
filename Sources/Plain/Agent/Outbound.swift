import Foundation

/// The one gate every outgoing message passes: email through Mail, iMessage, Telegram and the relay.
/// With PLAIN_NO_SEND=1 (or `Outbound.dryRun` set by a self-check) nothing leaves the Mac: the would-be
/// message is written to outbound-dry-run.log instead, so sending can be tested without reaching anyone.
enum Outbound {
    static var dryRun = ProcessInfo.processInfo.environment["PLAIN_NO_SEND"] == "1"

    /// A time-limited no-send window (defaults key "noSendUntil", a date), for testing the installed app.
    static var quietWindow: Bool {
        (UserDefaults.standard.object(forKey: "noSendUntil") as? Date).map { $0 > Date() } ?? false
    }

    /// True when the message may go. Otherwise it's logged and the caller stops.
    static func allow(_ channel: String, to: String, _ text: String) -> Bool {
        guard dryRun || quietWindow else { return true }
        let url = PlainPaths.file("outbound-dry-run.log")
        let line = "\(ISO8601DateFormatter().string(from: Date())) NOT SENT via \(channel) to \(to): \(text.replacingOccurrences(of: "\n", with: " ").prefix(300))\n"
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close() }
        else { try? line.write(to: url, atomically: true, encoding: .utf8) }
        return false
    }
}
