import EventKit
import Foundation

/// Health against a fake Mac, and the scheduler handover in a scratch data folder: nothing here reads the
/// owner's mail, asks macOS for a permission or touches the real rituals and check-backs.
extension SelfTest {
    static func healthChecks() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plain-health-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let savedDir = ProcessInfo.processInfo.environment["PLAIN_DATA_DIR"]
        setenv("PLAIN_DATA_DIR", dir.path, 1)
        let savedProbes = Health.probes, savedNow = SchedulerOwner.now
        defer {
            Health.probes = savedProbes; SchedulerOwner.now = savedNow
            if let savedDir { setenv("PLAIN_DATA_DIR", savedDir, 1) } else { unsetenv("PLAIN_DATA_DIR") }
            try? FileManager.default.removeItem(at: dir)
        }
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        let diagnose = """
        Plain self-check \(ISO8601DateFormatter().string(from: now.addingTimeInterval(-15 * 86_400))) — nothing is sent during this run
        ✓ Mail: read the inbox — Work: 9 in 3 days (0.0s)
        ✗ Things: add, tick and delete a to-do — took longer than 90s (waiting on a permission prompt?) (90.0s)
        ✗ Alarms on the phone: set, find, cancel — took longer than 60s (waiting on a permission prompt?) (60.0s)
        24 passed, 2 failed
        """
        func healthy() -> HealthProbes {
            var p = HealthProbes()
            p.now = { now }
            p.readable = { _ in true }; p.exists = { _ in true }
            p.mailIndex = { "/fake/Envelope Index" }; p.mailLastSynced = { now.addingTimeInterval(-600) }; p.mailRunning = { true }
            p.whatsappNewest = { .some(now.addingTimeInterval(-60)) }
            p.notificationsReadable = { true }; p.teamsInstalled = { true }
            p.calendarAccess = { .fullAccess }; p.remindersAccess = { .fullAccess }
            p.thingsConfigured = { true }; p.thingsReachable = { nil }; p.tideProblem = { nil }; p.tideOpen = { true }
            p.browserStatus = { "Using Ardia." }
            p.accessibility = { true }; p.fullDiskAccess = { true }; p.automation = { _ in noErr }; p.speech = { .authorized }
            p.claudeProblem = { .some(nil) }; p.aiBackend = { .antigravity }
            p.relayConfigured = { true }; p.relayStatus = { (now.addingTimeInterval(-120), nil) }
            p.freeBytes = { 120_000_000_000 }
            p.diagnose = { nil }
            return p
        }
        let ctx = HealthContext(mailAccounts: 2, thingsOK: true, calendarProblem: nil)
        func run(_ p: HealthProbes, previous: HealthReport? = nil, _ c: HealthContext = ctx) -> HealthReport {
            Health.probes = p
            let sem = DispatchSemaphore(value: 0)
            final class Box: @unchecked Sendable { var r: HealthReport? }
            let box = Box()
            Task.detached { box.r = await Health.check(c, previous: previous); sem.signal() }
            sem.wait()
            return box.r!
        }
        func status(_ r: HealthReport, _ id: String) -> HealthCheck? { r.checks.first { $0.id == id } }

        let good = run(healthy())
        let ids = Set(good.checks.map(\.id))
        check(["mail", "whatsapp", "teams", "calendar", "things", "tide", "alarms", "browser", "antigravity", "imessage", "full-disk", "accessibility", "automation", "speech", "disk"].allSatisfy(ids.contains),
              "health: every source, capability and permission is checked", "\(ids.sorted())")
        check(good.checks.allSatisfy { $0.status == .ok && $0.fix == nil && $0.lastOK == now }, "health: all fine is all ok, with no fix and lastOK now",
              good.checks.filter { $0.status != .ok }.map { "\($0.id): \($0.detail)" }.joined(separator: "; "))

        // No Full Disk Access: Mail, WhatsApp and Teams go down, each saying how to fix it with a deep link.
        var noFDA = healthy()
        noFDA.fullDiskAccess = { false }; noFDA.readable = { _ in false }; noFDA.whatsappNewest = { .none }; noFDA.notificationsReadable = { false }
        let blind = run(noFDA, previous: good)
        check(["mail", "whatsapp", "teams", "full-disk"].allSatisfy { status(blind, $0)?.status == .down }, "health: no Full Disk Access takes Mail, WhatsApp and Teams down")
        check(status(blind, "full-disk")?.fix == "Turn on Full Disk Access for Plain." && status(blind, "mail")?.link?.contains("Privacy_AllFiles") == true,
              "health: the fix names the switch and links to System Settings")
        check(status(blind, "mail")?.lastOK == now, "health: a down check keeps when it last worked")

        // The stale self-check failures: Things and alarms stay degraded until a later self-check passes.
        var stale = healthy(); stale.diagnose = { diagnose }
        let r = run(stale)
        check(status(r, "things")?.status == .degraded && status(r, "things")?.detail.contains("took longer than 90s") == true && status(r, "things")?.detail.contains("15 days ago") == true,
              "health: Things' failed write test from the last self-check shows, with its age", status(r, "things")?.detail ?? "")
        check(status(r, "alarms")?.status == .degraded && status(r, "alarms")?.link == "plain://diagnose", "health: alarms' failed self-check shows, with a link to run it again")
        check(status(r, "selfcheck")?.status == .ok, "health: the self-check row counts only failures not shown elsewhere")
        let parsed = Health.selfCheckFailures(diagnose)
        check(parsed.items.count == 2 && parsed.items[0].detail == "took longer than 90s (waiting on a permission prompt?)", "health: diagnose.txt failures parsed without their timings")

        // Other states.
        var odd = healthy()
        odd.mailLastSynced = { now.addingTimeInterval(-9 * 3600) }; odd.mailRunning = { false }
        odd.calendarAccess = { .writeOnly }; odd.remindersAccess = { .denied }
        odd.thingsConfigured = { false }; odd.tideProblem = { "Tide refused the token." }
        odd.browserStatus = { "Ardia isn't open." }
        odd.automation = { $0 == "com.apple.mail" ? OSStatus(errAEEventNotPermitted) : OSStatus(procNotFound) }
        odd.speech = { .notDetermined }; odd.claudeProblem = { .some(ClaudeCLI.Failure.notSignedIn.description(for: .antigravity)) }
        odd.relayConfigured = { false }; odd.freeBytes = { 6_000_000_000 }
        let o = run(odd)
        check(status(o, "mail")?.status == .degraded && status(o, "mail")?.detail.contains("Mail isn't open") == true, "health: Mail not syncing is degraded")
        check(status(o, "calendar")?.status == .down && status(o, "calendar")?.link?.contains("Privacy_Calendars") == true, "health: write-only Calendar is down")
        check(status(o, "alarms")?.status == .down && status(o, "things")?.status == .down && status(o, "tide")?.status == .down, "health: Reminders off, Things API off and Tide refused are down")
        check(status(o, "automation")?.status == .down && status(o, "automation")?.detail.contains("Mail") == true, "health: a refused Automation target is named")
        check(status(o, "speech")?.status == .degraded && status(o, "antigravity")?.status == .down && status(o, "imessage")?.status == .off && status(o, "disk")?.status == .degraded,
              "health: speech not asked, Antigravity signed out, no relay and low disk")
        var closed = healthy(); closed.tideProblem = { TideAPI.Failure.notRunning.description }; closed.tideOpen = { false }
        check(status(run(closed), "tide")?.status == .off, "health: Tide simply closed is off, not an alert")
        var stuck = healthy(); stuck.tideProblem = { TideAPI.Failure.notRunning.description }; stuck.tideOpen = { true }
        check(status(run(stuck), "tide")?.status == .down, "health: Tide open but not answering is down")
        var spent = healthy(); spent.claudeProblem = { .some(ClaudeCLI.Failure.limit("It resets 9:00 PM.").description(for: .antigravity)) }
        let sp = run(spent)
        check(status(sp, "antigravity")?.status == .degraded && status(sp, "antigravity")?.fix?.contains("reset") == true, "health: a spent Google quota is degraded, not down")
        var onClaude = healthy(); onClaude.aiBackend = { .claude }; onClaude.claudeProblem = { .some("Claude Code isn't signed in.") }
        let oc = run(onClaude)
        check(status(oc, "claude")?.status == .down && status(oc, "claude")?.label == "Claude Code login" && status(oc, "antigravity") == nil,
              "health: with Claude chosen in ai.json, Claude Code's login is checked instead")

        // One scheduler: rituals become cron lines, and the engine stays off while the server owns them.
        check(EngineJobs.cron(BotRoutine.Schedule.parse("sun 18:00")!) == "0 18 * * 0", "scheduler: Sundays 18:00 is 0 18 * * 0")
        check(EngineJobs.cron(BotRoutine.Schedule.parse("weekdays 07:30")!) == "30 7 * * 1,2,3,4,5", "scheduler: weekdays 07:30")
        check(EngineJobs.cron(BotRoutine.Schedule.parse("daily 21:00")!) == "0 21 * * *" && EngineJobs.cron(BotRoutine.Schedule.parse("every 2h")!) == "0 */2 * * *"
              && EngineJobs.cron(BotRoutine.Schedule.parse("every 15m")!) == "*/15 * * * *" && EngineJobs.cron(BotRoutine.Schedule(everyMinutes: 45)) == "*/30 * * * *" && EngineJobs.cron(BotRoutine.Schedule(everyMinutes: 300)) == "0 */4 * * *",
              "scheduler: daily, every 2h, every 15m; every 45m and 5h round to what cron can say")
        SchedulerOwner.now = { now }
        check(!SchedulerOwner.serverOwns, "scheduler: no flag, the engine runs its own")
        JSONFiles.save(SchedulerOwner.Flag(owner: "nod", updatedAt: now.addingTimeInterval(-60)), to: SchedulerOwner.url)
        check(SchedulerOwner.serverOwns, "scheduler: a fresh flag from the server turns the engine's rituals and check-backs off")
        // The server writes ISO dates with milliseconds; they must still read.
        try? #"{"owner":"nod","updatedAt":"2030-03-17T17:45:00.123Z"}"#.write(to: SchedulerOwner.url, atomically: true, encoding: .utf8)
        SchedulerOwner.now = { ISO8601DateFormatter().date(from: "2030-03-17T17:50:00Z")! }
        check(SchedulerOwner.serverOwns, "scheduler: the server's millisecond dates read")
        SchedulerOwner.now = { ISO8601DateFormatter().date(from: "2030-03-17T18:05:00Z")! }
        check(!SchedulerOwner.serverOwns, "scheduler: a flag 20 minutes stale hands the unmoved jobs back to the engine")

        Rituals.save([])
        let ritual = Rituals.add(title: "Weekly Mac check", instruction: "Look over the Mac", schedule: BotRoutine.Schedule.parse("sun 18:00")!)
        let moved = EngineJobs.handoff(kind: "ritual", id: ritual.id, to: "sched-1")
        let after = Rituals.load().first
        check(moved.ok && after?.movedTo == "sched-1" && after?.paused == true, "scheduler: a handed-over ritual is paused and points at its schedule")
        CheckBacks.save([])
        let cb = CheckBacks.add(at: now.addingTimeInterval(1800), note: "lunch cooked?", now: now)
        _ = EngineJobs.handoff(kind: "check_back", id: cb.id, to: "sched-2")
        check(CheckBacks.pending.isEmpty && CheckBacks.takeDue(now.addingTimeInterval(3600)).isEmpty, "scheduler: a handed-over check-back never runs here")
        check(!EngineJobs.handoff(kind: "nap", id: "x", to: "y").ok && !EngineJobs.handoff(kind: "ritual", id: "missing", to: "y").ok, "scheduler: an unknown kind or id is refused")
    }
}
