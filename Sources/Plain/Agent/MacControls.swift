import AppKit
import EventKit
import Foundation
import IOKit.pwr_mgt

/// Keeps the Mac from sleeping while work runs: Claude Code sessions, Wren's bots, or for as long as
/// asked. It stops idle sleep; closing the lid still sleeps the Mac unless it's on power with an
/// external display (macOS only allows more with an admin change, which Wren never makes on its own).
final class KeepAwake: ObservableObject {
    static let shared = KeepAwake()

    @Published private(set) var until: Date?
    @Published private(set) var reason: String?
    @Published var auto: Bool { didSet { UserDefaults.standard.set(auto, forKey: "keepAwakeAuto") } }
    private var assertion: IOPMAssertionID = 0
    private var held = false

    init() { auto = UserDefaults.standard.object(forKey: "keepAwakeAuto") as? Bool ?? true }

    var isOn: Bool { held }

    /// Holds the Mac awake for `minutes` (or until turned off, when nil).
    @discardableResult
    func hold(minutes: Int?, reason: String) -> Bool {
        until = minutes.map { Date().addingTimeInterval(Double($0) * 60) }
        self.reason = reason
        guard !held else { return true }
        let r = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                            IOPMAssertionLevel(kIOPMAssertionLevelOn), "Plain: \(reason)" as CFString, &assertion)
        held = r == kIOReturnSuccess
        return held
    }

    func release() {
        if held { IOPMAssertionRelease(assertion) }
        held = false
        until = nil
        reason = nil
    }

    /// Called every half minute: holds while agents work (when on auto), lets go when a timed hold runs out.
    func tick(now: Date = Date(), agentsWorking: [String]) {
        if let u = until, now >= u { release() }
        guard auto else { return }
        if !agentsWorking.isEmpty {
            if !held || reason?.hasPrefix("While ") == true { hold(minutes: nil, reason: "While \(agentsWorking.prefix(2).joined(separator: " and ")) work\(agentsWorking.count == 1 ? "s" : "")") }
        } else if held, until == nil, reason?.hasPrefix("While ") == true {
            release()
        }
    }

    /// Lid closed: only on power with an external display, unless an admin changes sleep settings.
    static var lidNote: String {
        "Closing the lid still sleeps the Mac unless it's plugged in with an external display. Keeping it awake with the lid shut needs an admin change (sudo pmset -a disablesleep 1), which I won't make without you."
    }
}

/// Alarms and reminders that reach the phone: a reminder with an alarm in Reminders syncs through
/// iCloud and rings on the iPhone and Watch. Plain keeps them in a "Wren" list.
final class Alarms {
    static let shared = Alarms()
    let store = EKEventStore()
    static let listName = "Wren"

    var hasAccess: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }

    func requestAccess() async -> Bool {
        if hasAccess { return true }
        return (try? await store.requestFullAccessToReminders()) ?? false
    }

    /// The "Wren" list, made in iCloud when there is one (so it reaches the phone).
    func list() -> EKCalendar? {
        if let c = store.calendars(for: .reminder).first(where: { $0.title == Self.listName }) { return c }
        let c = EKCalendar(for: .reminder, eventStore: store)
        c.title = Self.listName
        let sources = store.sources
        c.source = sources.first(where: { $0.sourceType == .calDAV && $0.title.lowercased().contains("icloud") })
            ?? store.defaultCalendarForNewReminders()?.source ?? sources.first(where: { $0.sourceType == .local })
        do { try store.saveCalendar(c, commit: true); return c } catch { return store.defaultCalendarForNewReminders() }
    }

    enum Failure: Error, CustomStringConvertible {
        case noAccess, noList, failed(String)
        var description: String {
            switch self {
            case .noAccess: return "Plain isn't allowed to use Reminders. Allow it in System Settings → Privacy & Security → Reminders."
            case .noList: return "There's no Reminders list to put alarms in."
            case .failed(let s): return s
            }
        }
    }

    /// A reminder that rings at `at`. Returns its id.
    func set(_ title: String, at: Date, notes: String? = nil) async throws -> String {
        guard await requestAccess() else { throw Failure.noAccess }
        guard let cal = list() else { throw Failure.noList }
        let r = EKReminder(eventStore: store)
        r.calendar = cal
        r.title = title
        r.notes = notes ?? "Set by Wren"
        r.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
        r.addAlarm(EKAlarm(absoluteDate: at))
        do { try store.save(r, commit: true) } catch { throw Failure.failed("Reminders wouldn't take it: \(error.localizedDescription)") }
        return r.calendarItemIdentifier
    }

    /// Alarms still to ring in the Wren list.
    func upcoming() async -> [EKReminder] {
        // Listing never asks for permission; only setting an alarm does.
        guard hasAccess, let cal = store.calendars(for: .reminder).first(where: { $0.title == Self.listName }) else { return [] }
        let pred = store.predicateForIncompleteReminders(withDueDateStarting: Date().addingTimeInterval(-3600), ending: Date().addingTimeInterval(14 * 86_400), calendars: [cal])
        return await withCheckedContinuation { cont in
            store.fetchReminders(matching: pred) { cont.resume(returning: ($0 ?? []).sorted { ($0.dueDateComponents?.date ?? .distantFuture) < ($1.dueDateComponents?.date ?? .distantFuture) }) }
        }
    }

    func remove(id: String) -> Bool {
        guard let r = store.calendarItem(withIdentifier: id) as? EKReminder else { return false }
        return (try? store.remove(r, commit: true)) != nil
    }

    /// Removes Wren's alarms whose title matches.
    func remove(matching text: String) async -> Int {
        var n = 0
        for r in await upcoming() where (r.title ?? "").localizedCaseInsensitiveContains(text) {
            if (try? store.remove(r, commit: true)) != nil { n += 1 }
        }
        return n
    }

    /// Tomorrow's wake alarm from the profile, set once each evening (and moved if wake changes).
    func setWakeAlarm(wake: String, for day: Date) async -> String? {
        guard let at = Day.at(day, wake), at > Date() else { return nil }
        let key = "wakeAlarm-\(Day.key(day))"
        if let old = UserDefaults.standard.string(forKey: key) {
            if UserDefaults.standard.string(forKey: key + "-at") == wake { return nil }
            _ = remove(id: old)
        }
        guard let id = try? await set("Wake up", at: at, notes: "Your wake time. Set by Wren from your sleep plan.") else { return nil }
        UserDefaults.standard.set(id, forKey: key)
        UserDefaults.standard.set(wake, forKey: key + "-at")
        return id
    }
}

/// Notices drift during work: a video site in front while a work block or timer runs. It nudges once,
/// gently, and offers the way back; it never closes anything.
final class DriftGuard: ObservableObject {
    static let shared = DriftGuard()

    @Published var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: "driftGuard") } }
    private(set) var lastDrift: (site: String, since: Date)?
    private var lastNudge = Date.distantPast
    private var checking = false

    init() { enabled = UserDefaults.standard.object(forKey: "driftGuard") as? Bool ?? true }

    static let browsers: [String: String] = [
        "com.apple.Safari": "Safari", "com.google.Chrome": "Google Chrome", "company.thebrowser.Browser": "Arc",
        "com.brave.Browser": "Brave Browser", "com.microsoft.edgemac": "Microsoft Edge", "com.vivaldi.Vivaldi": "Vivaldi",
    ]

    /// Sites that pull you out of work. Matched on the host.
    static let distracting = ["youtube.com", "youtu.be", "tiktok.com", "instagram.com", "x.com", "twitter.com", "netflix.com", "twitch.tv", "reddit.com"]

    /// The site a URL belongs to, if it's a distracting one. Watching a lecture or tutorial (when the
    /// title says so) doesn't count.
    static func distraction(url: String, title: String = "") -> String? {
        guard let host = URL(string: url)?.host?.lowercased() else { return nil }
        guard let site = distracting.first(where: { host == $0 || host.hasSuffix("." + $0) }) else { return nil }
        let t = title.lowercased()
        let study = ["lecture", "tutorial", "course", "lesson", "explained", "how to", "documentation", "conference talk"]
        if (site == "youtube.com" || site == "youtu.be"), study.contains(where: t.contains) { return nil }
        return site
    }

    /// The front browser tab's URL and title (asks for Automation permission the first time).
    static func frontTab(bundleID: String) -> (url: String, title: String)? {
        guard let app = browsers[bundleID] else { return nil }
        let script = bundleID == "com.apple.Safari"
            ? "tell application \"Safari\" to if (count of windows) > 0 then return (URL of front document) & \"\\n\" & (name of front document)"
            : "tell application \"\(app)\" to if (count of windows) > 0 then return (URL of active tab of front window) & \"\\n\" & (title of active tab of front window)"
        var err: NSDictionary?
        guard let out = NSAppleScript(source: script)?.executeAndReturnError(&err).stringValue else { return nil }
        let parts = out.components(separatedBy: "\n")
        return (parts.first ?? "", parts.dropFirst().joined(separator: " "))
    }

    /// Called every few seconds with what's in front and whether work is on. Returns a nudge to show.
    func check(frontBundleID: String?, working: String?, now: Date = Date()) -> String? {
        guard enabled, let working, let id = frontBundleID, Self.browsers[id] != nil, !checking else {
            if frontBundleID.map({ Self.browsers[$0] == nil }) ?? true { lastDrift = nil }
            return nil
        }
        checking = true
        defer { checking = false }
        guard let tab = Self.frontTab(bundleID: id), let site = Self.distraction(url: tab.url, title: tab.title) else { lastDrift = nil; return nil }
        if lastDrift?.site != site { lastDrift = (site, now) }
        // A minute on it, and at most one nudge every ten minutes.
        guard let since = lastDrift?.since, now.timeIntervalSince(since) >= 60, now.timeIntervalSince(lastNudge) >= 600 else { return nil }
        lastNudge = now
        let name = site.replacingOccurrences(of: ".com", with: "").capitalized
        return "\(name) during \(working). Back to it?"
    }
}
