import AppKit
import Foundation

/// Plain reads mail from Apple Mail's own database, which only stays current while Mail is running. This keeps
/// Mail open in the background (hidden, never in front) and says when its copy last synced.
enum MailKeeper {
    static let bundleID = "com.apple.mail"

    static var running: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty }

    static func ensureRunning() {
        guard !running, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.hides = true
        config.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    /// When the newest message in any mailbox arrived, as Mail's database knows it.
    static func lastSynced() -> Date? {
        guard let index = AppleMail.index,
              let rows = AppleMail.rows(index, "SELECT max(date_received) FROM messages", []),
              let v = rows.first?.first, let t = Double(v) else { return nil }
        return Date(timeIntervalSince1970: t)
    }

    static func start() {
        ensureRunning()
        Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { _ in ensureRunning() }
    }
}
