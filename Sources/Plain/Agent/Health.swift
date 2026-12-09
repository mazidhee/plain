import AppKit
import ApplicationServices
import EventKit
import Foundation
import Speech

/// Live health of every source and capability Plain relies on, checked cheaply (no writes, no prompts, no
/// Claude turn) every 15 minutes and on demand (`health`). Each check says ok, degraded, down or off (not set
/// up), when it last worked, and one line on how to fix it with a link to the right pane of System Settings.
/// The result goes to health.json in Plain's folder, which the server's Health page and daily self-check read.
/// The last `plain://diagnose` report counts too: a write test that failed there (Things, phone alarms) keeps
/// its source degraded until a later self-check passes.
struct HealthCheck: Codable, Equatable {
    enum Status: String, Codable { case ok, degraded, down, off }
    var id: String
    var label: String
    /// source, permission, capability or system.
    var group: String
    var status: Status
    var detail: String
    var fix: String?
    var link: String?
    var lastOK: Date?
    var checkedAt: Date
}

struct HealthReport: Codable, Equatable {
    var checkedAt: Date
    var checks: [HealthCheck]
}

/// Everything a check looks at, so self-tests can hand in a fake Mac.
struct HealthProbes {
    var now: () -> Date = Date.init
    var readable: (String) -> Bool = { FileManager.default.isReadableFile(atPath: $0) }
    var exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    var mailIndex: () -> String? = { AppleMail.index }
    var mailLastSynced: () -> Date? = { MailKeeper.lastSynced() }
    var mailRunning: () -> Bool = { MailKeeper.running }
    var whatsappNewest: () -> Date?? = { Channels.whatsappChats(limit: 1).map { $0.first?.last } }
    var notificationsReadable: () -> Bool = { Channels.notifications(app: "", since: Date().addingTimeInterval(-86_400), limit: 1) != nil }
    var teamsInstalled: () -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.teams2") != nil }
    var calendarAccess: () -> EKAuthorizationStatus = { EKEventStore.authorizationStatus(for: .event) }
    var remindersAccess: () -> EKAuthorizationStatus = { EKEventStore.authorizationStatus(for: .reminder) }
    var thingsConfigured: () -> Bool = { ThingsClient.loadConfig() != nil }
    var thingsReachable: () async -> String? = {
        do { _ = try await ThingsClient().request("GET", "lists/today"); return nil } catch { return "\(error)" }
    }
    var tideProblem: () async -> String? = {
        do { _ = try await TideAPI.summary(days: 1); return nil } catch { return "\(error)" }
    }
    /// Whether the Tide app is open. Closed is the owner's choice, not a breakage: plans use its last data.
    var tideOpen: () -> Bool = { !NSRunningApplication.runningApplications(withBundleIdentifier: "app.tide.study").isEmpty }
    var browserStatus: () -> String = { Browser.status() }
    var accessibility: () -> Bool = { AXIsProcessTrusted() }
    /// Full Disk Access as Plain uses it: Mail's or WhatsApp's database opens. (TCC.db itself stays
    /// unreadable on recent macOS even with the permission on, so it can't be the test.)
    var fullDiskAccess: () -> Bool = {
        let fm = FileManager.default
        let home = NSHomeDirectory() as NSString
        let mail = ((try? fm.contentsOfDirectory(atPath: home.appendingPathComponent("Library/Mail"))) ?? [])
            .filter { $0.hasPrefix("V") }.map { home.appendingPathComponent("Library/Mail/\($0)/MailData/Envelope Index") }
        let whatsapp = home.appendingPathComponent("Library/Group Containers/group.net.whatsapp.WhatsApp.shared/ChatStorage.sqlite")
        let tcc = home.appendingPathComponent("Library/Application Support/com.apple.TCC/TCC.db")
        return (mail + [whatsapp, tcc]).contains { fm.isReadableFile(atPath: $0) && (fm.contents(atPath: $0)?.isEmpty == false || $0 == tcc) }
    }
    /// macOS's Automation answer for one app, without ever asking: noErr allowed, -1743 refused,
    /// -1744 not asked yet, -600 the app isn't running.
    var automation: (String) -> OSStatus = { bundle in
        var target = AEAddressDesc()
        let id = Array(bundle.utf8)
        guard AECreateDesc(typeApplicationBundleID, id, id.count, &target) == noErr else { return OSStatus(procNotFound) }
        defer { AEDisposeDesc(&target) }
        return AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, false)
    }
    var speech: () -> SFSpeechRecognizerAuthorizationStatus = { SFSpeechRecognizer.authorizationStatus() }
    var claudeProblem: () async -> String?? = { await ClaudeCLI.status() }
    /// Which plan the model calls go to (ai.json): the login check follows it.
    var aiBackend: () -> AIBackend = { ClaudeCLI.backend }
    var relayConfigured: () -> Bool = { RelayLink.config != nil }
    var relayStatus: () -> (seen: Date, problem: String?)? = { RelayLink.status.map { ($0.seen, $0.problem) } }
    var freeBytes: () -> Int64? = {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        return (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
    }
    var diagnose: () -> String? = { try? String(contentsOf: PlainPaths.file("diagnose.txt"), encoding: .utf8) }
}

/// What the planner knows, read on the main actor before the checks run.
struct HealthContext {
    var mailAccounts: Int
    var thingsOK: Bool
    var calendarProblem: String?
}

enum Health {
    nonisolated(unsafe) static var probes = HealthProbes()
    nonisolated(unsafe) static var busy = false
    static var url: URL { PlainPaths.file("health.json") }
    static let every: TimeInterval = 15 * 60

    enum Pane: String {
        case fullDisk = "Privacy_AllFiles", accessibility = "Privacy_Accessibility", automation = "Privacy_Automation"
        case calendars = "Privacy_Calendars", reminders = "Privacy_Reminders", speech = "Privacy_SpeechRecognition"
        var link: String { "x-apple.systempreferences:com.apple.preference.security?\(rawValue)" }
    }
    static let storageLink = "x-apple.systempreferences:com.apple.settings.Storage"

    static func load() -> HealthReport? { JSONFiles.load(HealthReport.self, from: url) }

    /// From the planner's tick: a fresh report every 15 minutes, in the background.
    static func tickIfDue(_ p: Planner, now: Date) {
        guard !busy, !p.isPreview else { return }
        if let last = load()?.checkedAt, now.timeIntervalSince(last) < every, now >= last { return }
        busy = true
        Task { _ = await run(p); busy = false }
    }

    @discardableResult
    static func run(_ p: Planner) async -> HealthReport {
        let ctx = await MainActor.run { () -> HealthContext in
            let accounts: [AppleMail.Account] = p.mailAccounts
            return HealthContext(mailAccounts: accounts.count, thingsOK: p.thingsOK, calendarProblem: p.problem)
        }
        let report = await check(ctx, previous: load())
        JSONFiles.save(report, to: url)
        return report
    }

    /// Runs every check. `previous` carries each check's last good time forward.
    static func check(_ ctx: HealthContext, previous: HealthReport?) async -> HealthReport {
        let pr = probes
        let now = pr.now()
        var out: [HealthCheck] = []
        func add(_ id: String, _ label: String, _ group: String, _ status: HealthCheck.Status, _ detail: String, fix: String? = nil, link: String? = nil) {
            let before = previous?.checks.first { $0.id == id }?.lastOK
            out.append(HealthCheck(id: id, label: label, group: group, status: status, detail: detail,
                                   fix: status == .ok ? nil : fix, link: status == .ok ? nil : link,
                                   lastOK: status == .ok ? now : before, checkedAt: now))
        }
        let failures = selfCheckFailures(pr.diagnose())
        func ago(_ d: Date) -> String {
            let s = max(0, now.timeIntervalSince(d))
            return s < 3600 ? "\(Int(s / 60)) min ago" : s < 2 * 86_400 ? "\(Int(s / 3600)) h ago" : "\(Int(s / 86_400)) days ago"
        }
        let fda = pr.fullDiskAccess()

        // Mail: Apple Mail's database, fresh, with accounts picked.
        if let index = pr.mailIndex(), pr.readable(index) {
            let synced = pr.mailLastSynced()
            if ctx.mailAccounts == 0 {
                add("mail", "Mail", "source", .degraded, "Mail's database reads, but no accounts are picked.", fix: "Pick your Mail accounts in Plain's settings.")
            } else if let s = synced, now.timeIntervalSince(s) > 6 * 3600 {
                add("mail", "Mail", "source", .degraded, "Newest mail arrived \(ago(s)); Mail may not be syncing\(pr.mailRunning() ? "" : " (Mail isn't open)").",
                    fix: "Open Mail and check it's online and signed in to every account.")
            } else {
                add("mail", "Mail", "source", .ok, "\(ctx.mailAccounts) account\(ctx.mailAccounts == 1 ? "" : "s"); newest mail \(synced.map(ago) ?? "unknown").")
            }
        } else {
            add("mail", "Mail", "source", .down, "Mail's database can't be read.", fix: "Turn on Full Disk Access for Plain.", link: Pane.fullDisk.link)
        }

        // WhatsApp: its database on this Mac.
        let waDB = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Group Containers/group.net.whatsapp.WhatsApp.shared/ChatStorage.sqlite")
        if !pr.exists(waDB) {
            add("whatsapp", "WhatsApp", "source", .down, "WhatsApp's database isn't on this Mac.", fix: "Install WhatsApp for Mac and sign in.")
        } else if let newest = pr.whatsappNewest() {
            add("whatsapp", "WhatsApp", "source", .ok, "Chats read; newest \(newest.map(ago) ?? "unknown").")
        } else {
            add("whatsapp", "WhatsApp", "source", .down, "WhatsApp's database can't be read.", fix: "Turn on Full Disk Access for Plain.", link: Pane.fullDisk.link)
        }

        // Teams: what macOS notifications show (and Teams emails).
        if !pr.notificationsReadable() {
            add("teams", "Teams", "source", .down, "Notification history can't be read, so Teams messages are missed.", fix: "Turn on Full Disk Access for Plain.", link: Pane.fullDisk.link)
        } else if !pr.teamsInstalled() {
            add("teams", "Teams", "source", .degraded, "Microsoft Teams isn't installed; only Teams emails are read.", fix: "Install Microsoft Teams and allow its notifications.")
        } else {
            add("teams", "Teams", "source", .ok, "Teams notifications are read.")
        }

        // Calendar.
        switch pr.calendarAccess() {
        case .fullAccess, .authorized:
            if let problem = ctx.calendarProblem {
                add("calendar", "Calendar", "source", .degraded, "A calendar didn't load: \(problem.prefix(140))", fix: "Open Calendar and check every account is signed in.")
            } else {
                add("calendar", "Calendar", "source", .ok, "Full access.")
            }
        case .writeOnly:
            add("calendar", "Calendar", "source", .down, "Plain can add events but not read them.", fix: "Give Plain full Calendar access.", link: Pane.calendars.link)
        case .notDetermined:
            add("calendar", "Calendar", "source", .down, "Plain hasn't been allowed to read calendars yet.", fix: "Allow Calendars for Plain.", link: Pane.calendars.link)
        default:
            add("calendar", "Calendar", "source", .down, "Calendar access is off for Plain.", fix: "Turn on Calendars for Plain.", link: Pane.calendars.link)
        }

        // Things: its local API, and the last self-check's write test.
        if !pr.thingsConfigured() {
            add("things", "Things", "source", .down, "Things' API isn't on.", fix: "In Things › Settings › General, turn on Enable Things API.")
        } else if let problem = await pr.thingsReachable() {
            add("things", "Things", "source", .down, "Things' API didn't answer: \(problem.prefix(120))", fix: "Open Things; if it asks to allow Plain, press Allow.")
        } else if let f = failures.items.first(where: { $0.name.hasPrefix("Things") }) {
            add("things", "Things", "source", .degraded, "Reads work, but the last self-check (\(failures.date.map(ago) ?? "earlier")) couldn't add a to-do: \(f.detail)",
                fix: "Open Things, allow Plain if it asks, then run the self-check again.", link: "plain://diagnose")
        } else {
            add("things", "Things", "source", .ok, ctx.thingsOK ? "To-dos read." : "API answers.")
        }

        // Tide.
        let tide = await pr.tideProblem()
        if let problem = tide, problem == TideAPI.Failure.notRunning.description, !pr.tideOpen() {
            add("tide", "Tide", "source", .off, "Tide is closed, so study data is from when it was last open.", fix: "Open Tide when you study.")
        } else if let problem = tide {
            add("tide", "Tide", "source", .down, "Tide's study API didn't answer: \(problem.prefix(120))", fix: "Open Tide; if the token changed, paste it again from Tide › Settings › Tools.")
        } else {
            add("tide", "Tide", "source", .ok, "Study data reads.")
        }

        // Alarms on the phone (Reminders).
        let rem = pr.remindersAccess()
        if rem != .fullAccess && rem != .authorized {
            add("alarms", "Phone alarms", "capability", .down, rem == .notDetermined ? "Plain hasn't been allowed Reminders yet." : "Reminders access is off for Plain.",
                fix: "Turn on Reminders for Plain.", link: Pane.reminders.link)
        } else if let f = failures.items.first(where: { $0.name.hasPrefix("Alarms") }) {
            add("alarms", "Phone alarms", "capability", .degraded, "The last self-check (\(failures.date.map(ago) ?? "earlier")) couldn't set an alarm: \(f.detail)",
                fix: "Open Reminders, allow Plain if it asks, then run the self-check again.", link: "plain://diagnose")
        } else {
            add("alarms", "Phone alarms", "capability", .ok, "Reminders allowed.")
        }

        // Your browser.
        let browser = pr.browserStatus()
        if browser.hasPrefix("Using") {
            add("browser", "Browser control", "capability", .ok, browser)
        } else {
            add("browser", "Browser control", "capability", .down, browser.prefix(200) + "", fix: "In Ardia, turn on Settings › Let the ardia command control Ardia (in Dia: chrome://inspect/#remote-debugging).")
        }

        // The plan Plain thinks with: Antigravity on the owner's Google AI plan, or Claude Code when chosen.
        if pr.aiBackend() == .antigravity {
            switch await pr.claudeProblem() {
            case .some(nil): add("antigravity", "Antigravity login", "system", .ok, "Signed in with your Google AI plan, with quota left.")
            case .some(.some(let problem)):
                let spent = problem.localizedCaseInsensitiveContains("limit")
                add("antigravity", "Antigravity login", "system", spent ? .degraded : .down, problem,
                    fix: spent ? "Wait for the reset, or switch to a lighter model in Settings." : "Run agy in Terminal and sign in with your personal Google account.")
            case .none: add("antigravity", "Antigravity login", "system", .degraded, "Antigravity's login status couldn't be read.", fix: "Run agy in Terminal to check it starts.")
            }
        } else {
            switch await pr.claudeProblem() {
            case .some(nil): add("claude", "Claude Code login", "system", .ok, "Signed in with your Claude plan.")
            case .some(.some(let problem)): add("claude", "Claude Code login", "system", .down, problem, fix: "Run claude in Terminal and sign in with your Claude account.")
            case .none: add("claude", "Claude Code login", "system", .degraded, "Claude Code's login status couldn't be read.", fix: "Run claude in Terminal to check it starts.")
            }
        }

        // iMessage channel (the relay user).
        if !pr.relayConfigured() {
            add("imessage", "iMessage channel", "capability", .off, "Not set up.")
        } else if let s = pr.relayStatus(), now.timeIntervalSince(s.seen) < 30 * 60 {
            if let problem = s.problem { add("imessage", "iMessage channel", "capability", .degraded, problem, fix: "Log in to the relay's Mac user and open Messages.") }
            else { add("imessage", "iMessage channel", "capability", .ok, "Relay seen \(ago(s.seen)).") }
        } else if pr.relayStatus() == nil {
            add("imessage", "iMessage channel", "capability", .off, "Set up but never started: the relay's Mac user hasn't run Plain yet.",
                fix: "Optional. To text Plain as its own contact, log in to the relay's Mac user once.")
        } else {
            add("imessage", "iMessage channel", "capability", .down, "The relay hasn't been seen\(pr.relayStatus().map { " since \(ago($0.seen))" } ?? "").",
                fix: "Log in to the relay's Mac user (fast user switching) so Plain runs there.")
        }

        // Permissions.
        add("full-disk", "Full Disk Access", "permission", fda ? .ok : .down, fda ? "On." : "Off: Mail, WhatsApp and notifications can't be read.",
            fix: "Turn on Full Disk Access for Plain.", link: Pane.fullDisk.link)
        let ax = pr.accessibility()
        add("accessibility", "Accessibility", "permission", ax ? .ok : .down, ax ? "On." : "Off: Teams and WhatsApp can't be driven.",
            fix: "Turn on Accessibility for Plain.", link: Pane.accessibility.link)
        var refused: [String] = [], unasked: [String] = [], checked: [String] = []
        for (bundle, name) in [("com.apple.systemevents", "System Events"), ("com.apple.mail", "Mail")] {
            switch pr.automation(bundle) {
            case noErr: checked.append(name)
            case OSStatus(errAEEventNotPermitted): refused.append(name)
            case OSStatus(errAEEventWouldRequireUserConsent): unasked.append(name)
            default: break // not running: checked next time
            }
        }
        if !refused.isEmpty {
            add("automation", "Automation", "permission", .down, "Plain may not control \(refused.joined(separator: " and ")).", fix: "Turn on Automation for Plain › \(refused.joined(separator: ", ")).", link: Pane.automation.link)
        } else if !unasked.isEmpty {
            add("automation", "Automation", "permission", .degraded, "macOS hasn't asked about \(unasked.joined(separator: " and ")) yet; the first send will wait on a prompt.",
                fix: "Allow Plain when macOS asks, or turn it on under Automation.", link: Pane.automation.link)
        } else {
            add("automation", "Automation", "permission", .ok, checked.isEmpty ? "Nothing refused." : "Allowed for \(checked.joined(separator: " and ")).")
        }
        switch pr.speech() {
        case .authorized: add("speech", "Speech Recognition", "permission", .ok, "On.")
        case .notDetermined: add("speech", "Speech Recognition", "permission", .degraded, "Not asked yet: voice notes can't be transcribed on this Mac.", fix: "Turn on Speech Recognition for Plain.", link: Pane.speech.link)
        default: add("speech", "Speech Recognition", "permission", .down, "Off: voice notes can't be transcribed on this Mac.", fix: "Turn on Speech Recognition for Plain.", link: Pane.speech.link)
        }

        // Disk space.
        if let free = pr.freeBytes() {
            let gb = Double(free) / 1e9
            let text = String(format: "%.0f GB free.", gb)
            add("disk", "Disk space", "system", gb < 2 ? .down : gb < 10 ? .degraded : .ok, text, fix: "Free some space: empty the Bin and clear Downloads.", link: storageLink)
        }

        // Anything else the last self-check failed.
        let other = failures.items.filter { !$0.name.hasPrefix("Things") && !$0.name.hasPrefix("Alarms") }
        if failures.date != nil {
            add("selfcheck", "Last full self-check", "system", other.isEmpty ? .ok : .degraded,
                other.isEmpty ? "Passed \(failures.date.map(ago) ?? "")." : "\(other.count) failed \(failures.date.map(ago) ?? ""): " + other.map { $0.name }.joined(separator: "; "),
                fix: "Run the self-check again.", link: "plain://diagnose")
        }
        return HealthReport(checkedAt: now, checks: out)
    }

    /// The ✗ lines of the last diagnose.txt and when it ran.
    static func selfCheckFailures(_ text: String?) -> (date: Date?, items: [(name: String, detail: String)]) {
        guard let text else { return (nil, []) }
        let lines = text.components(separatedBy: "\n")
        var date: Date?
        if let first = lines.first, let r = first.range(of: #"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z"#, options: .regularExpression) {
            date = ISO8601DateFormatter().date(from: String(first[r]))
        }
        let items = lines.filter { $0.hasPrefix("✗") }.map { line -> (String, String) in
            let body = line.dropFirst(2)
            let parts = body.components(separatedBy: " — ")
            var detail = parts.dropFirst().joined(separator: " — ")
            if let r = detail.range(of: #" \(\d+(\.\d+)?s\)$"#, options: .regularExpression) { detail.removeSubrange(r) }
            return (parts.first ?? String(body), detail)
        }
        return (date, items)
    }

    static var tools: [WrenTool] {
        [
            WrenTool(name: "health", summary: "Health of every source and capability: Mail, WhatsApp, Teams, Calendar, Things, Tide, phone alarms, browser control, the AI login (Antigravity, or Claude Code when chosen), the iMessage channel, Full Disk Access, Accessibility, Automation, Speech Recognition and disk space. Each has status ok, degraded, down or off, detail, lastOK, and a one-line fix with a System Settings link. Cheap and read-only. Returns JSON {checkedAt, checks}.",
                     args: [("fresh?", "true to check now instead of the last report (at most 15 minutes old)")]) { p, a in
                let report: HealthReport
                if !a.bool("fresh", default: false), let r = load(), Date().timeIntervalSince(r.checkedAt) < every { report = r }
                else { report = await run(p) }
                guard let data = try? JSONFiles.encoder.encode(report), let text = String(data: data, encoding: .utf8) else { return .fail("Couldn't write the health report.") }
                return .read(text)
            },
            WrenTool(name: "self_check", summary: "Run Plain's full self-check (plain://diagnose) in the background: every feature end to end with nothing sent; test items it puts on the calendar, Things or Reminders weeks ahead are removed again. Takes a few minutes; health shows the result. Only when the owner asked for it.",
                     effect: .write) { p, _ in
                guard !Diagnose.running else { return .read("The self-check is already running.") }
                await MainActor.run { Diagnose.run(planner: p, model: AppModel.shared) }
                return .done("Started the self-check", "Started. It takes a few minutes; health shows the result when it's done.")
            },
        ]
    }
}
