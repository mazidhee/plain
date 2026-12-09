import EventKit
import AppKit
import Foundation
import UserNotifications

/// The planner's preferences, in UserDefaults next to Plain's own.
final class PlannerSettings: ObservableObject {
    private let d = UserDefaults.standard
    @Published var checkInTime: String { didSet { d.set(checkInTime, forKey: "plannerCheckIn") } }
    /// "every", "weekdays" (Sun–Thu evenings, planning Mon–Fri), or "off".
    @Published var checkInDays: String { didSet { d.set(checkInDays, forKey: "plannerCheckInDays") } }
    @Published var dayStart: String { didSet { d.set(dayStart, forKey: "plannerDayStart") } }
    @Published var dayEnd: String { didSet { d.set(dayEnd, forKey: "plannerDayEnd") } }
    @Published var lunch: String { didSet { d.set(lunch, forKey: "plannerLunch") } }
    @Published var focusMinutes: Int { didSet { d.set(focusMinutes, forKey: "plannerFocus") } }
    @Published var breakMinutes: Int { didSet { d.set(breakMinutes, forKey: "plannerBreak") } }
    @Published var nudgeMinutes: Int { didSet { d.set(nudgeMinutes, forKey: "plannerNudge") } }
    @Published var model: String { didSet { d.set(model, forKey: "plannerModel") } }
    @Published var notesFolder: String { didSet { d.set(notesFolder, forKey: "plannerNotesFolder") } }
    @Published var outlookClientID: String { didSet { d.set(outlookClientID, forKey: "outlookClientID") } }
    @Published var googleClientID: String { didSet { d.set(googleClientID, forKey: "googleClientID") } }
    @Published var googleClientSecret: String { didSet { d.set(googleClientSecret, forKey: "googleClientSecret") } }
    /// Minutes of warning before each block (0 is off).
    @Published var headsUpMinutes: Int { didSet { d.set(headsUpMinutes, forKey: "plannerHeadsUp") } }
    /// What's on now, or next, beside Wren in the menu bar.
    @Published var menuBarAgenda: Bool { didSet { d.set(menuBarAgenda, forKey: "plannerMenuBar") } }
    /// Start the timer by itself when a work or study block begins.
    @Published var autoStartTimers: Bool { didSet { d.set(autoStartTimers, forKey: "plannerAutoStart") } }
    /// "auto" plans tomorrow and puts it on the calendar, "draft" plans it for a look first, "off".
    @Published var autoPlan: String { didSet { d.set(autoPlan, forKey: "plannerAutoPlan") } }
    @Published var autoPlanTime: String { didSet { d.set(autoPlanTime, forKey: "plannerAutoPlanTime") } }
    /// Apple Mail's ids for the accounts the agent reads, comma-separated; empty is work and Gmail.
    @Published var mailAccounts: String { didSet { d.set(mailAccounts, forKey: "mailAccounts") } }
    /// Read new work email through the day and sort it: reply, to-do, FYI.
    @Published var mailTriage: Bool { didSet { d.set(mailTriage, forKey: "mailTriage") } }
    /// Tell the user when something urgent comes in, on the phone when they're away.
    @Published var mailAlerts: Bool { didSet { d.set(mailAlerts, forKey: "mailAlerts") } }
    /// A short brief on the day and the mail when the day starts.
    @Published var morningBrief: Bool { didSet { d.set(morningBrief, forKey: "morningBrief") } }
    /// How the day went, each evening: time by app, focus against the plan, what got done.
    @Published var dailyReview: Bool { didSet { d.set(dailyReview, forKey: "dailyReview") } }

    init() {
        d.register(defaults: [
            "plannerCheckIn": "22:00", "plannerCheckInDays": "every", "plannerDayStart": "07:30", "plannerDayEnd": "22:00",
            "plannerLunch": "12:30", "plannerFocus": 50, "plannerBreak": 10, "plannerNudge": 10, "plannerModel": "opus",
            "plannerNotesFolder": Self.defaultNotesFolder, "plannerHeadsUp": 5, "plannerMenuBar": true, "plannerAutoStart": false,
            "plannerAutoPlan": "auto", "plannerAutoPlanTime": "21:00", "mailTriage": true, "mailAlerts": true, "morningBrief": true, "dailyReview": true,
        ])
        checkInTime = d.string(forKey: "plannerCheckIn") ?? "22:00"
        checkInDays = d.string(forKey: "plannerCheckInDays") ?? "every"
        dayStart = d.string(forKey: "plannerDayStart") ?? "07:30"
        dayEnd = d.string(forKey: "plannerDayEnd") ?? "22:00"
        lunch = d.string(forKey: "plannerLunch") ?? "12:30"
        focusMinutes = d.integer(forKey: "plannerFocus")
        breakMinutes = d.integer(forKey: "plannerBreak")
        nudgeMinutes = max(3, d.integer(forKey: "plannerNudge"))
        model = d.string(forKey: "plannerModel") ?? "opus"
        notesFolder = d.string(forKey: "plannerNotesFolder") ?? Self.defaultNotesFolder
        outlookClientID = d.string(forKey: "outlookClientID") ?? ""
        googleClientID = d.string(forKey: "googleClientID") ?? ""
        googleClientSecret = d.string(forKey: "googleClientSecret") ?? ""
        headsUpMinutes = d.integer(forKey: "plannerHeadsUp")
        menuBarAgenda = d.bool(forKey: "plannerMenuBar")
        autoStartTimers = d.bool(forKey: "plannerAutoStart")
        autoPlan = d.string(forKey: "plannerAutoPlan") ?? "auto"
        autoPlanTime = d.string(forKey: "plannerAutoPlanTime") ?? "21:00"
        mailAccounts = d.string(forKey: "mailAccounts") ?? ""
        mailTriage = d.bool(forKey: "mailTriage")
        mailAlerts = d.bool(forKey: "mailAlerts")
        morningBrief = d.bool(forKey: "morningBrief")
        dailyReview = d.bool(forKey: "dailyReview")
    }

    /// A Daily folder inside Tide's Obsidian vault, when there is one.
    static var defaultNotesFolder: String {
        let settings = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Tide/settings.json")
        if let data = try? Data(contentsOf: settings), let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let vault = j["vaultPath"] as? String, !vault.isEmpty {
            return (vault as NSString).appendingPathComponent("Daily")
        }
        return (NSHomeDirectory() as NSString).appendingPathComponent("Documents/Plain Daily")
    }

    /// Whether the evening check-in runs tonight (planning tomorrow).
    func checkInTonight(_ now: Date) -> Bool {
        switch checkInDays {
        case "off": return false
        case "weekdays": return (1...5).contains(Calendar.current.component(.weekday, from: now))   // Sun–Thu
        default: return true
        }
    }
}

/// The evening check-in: a look back at today, a few questions, then a draft of tomorrow.
struct CheckIn: Equatable {
    enum Phase: Equatable { case review, asking, drafting, ready, failed(String) }
    struct Choice: Equatable, Identifiable { var id: String; var title: String; var detail: String }
    struct Question: Equatable, Identifiable {
        enum Key: String { case classes, blocks, energy, priorities, note }
        var key: Key
        var title: String
        var why: String
        var choices: [Choice]
        var multi = false
        var max = 1
        var id: String { key.rawValue }
    }

    var target: Date
    var phase: Phase
    var step = 0
    var questions: [Question]
    var picks: [Question.Key: [String]] = [:]
    /// Work and study blocks, as many as the user wants, with their own times.
    var windows: [CheckInAnswers.Window] = []
    /// "Not sure": Wren picks the times.
    var wrenDecides = false
    var note = ""
    var progress: [String] = []
    var draft: DayPlan?
    var review: DayReview?
}

/// How a day went against its plan.
struct DayReview: Equatable {
    var day: String
    var plannedFocus = 0
    var actualFocus = 0
    var studyMinutes = 0
    var done: [String] = []
    var slipped: [PlanBlock] = []
    var topApps: [(name: String, minutes: Int)] = []
    var sessions: [CompletedSession] = []

    static func == (a: DayReview, b: DayReview) -> Bool {
        a.day == b.day && a.plannedFocus == b.plannedFocus && a.actualFocus == b.actualFocus && a.done == b.done && a.slipped == b.slipped
    }
}

/// Wren: plans days with Claude, writes approved plans to the calendar and Things, nudges while
/// blocks run, and writes the evening summary.
final class Planner: ObservableObject {
    static let shared = Planner()

    let settings = PlannerSettings()
    let store: PlanStore
    let memory: WrenMemory
    let outlook = OutlookCalendar()
    let google = GoogleCalendar()
    /// The calendars already on this Mac, through Calendar.
    let mac = MacCalendar()
    let things = ThingsClient()
    weak var app: AppModel?
    /// Texting Wren from the phone.
    private(set) lazy var imessage = IMessageBridge(planner: self)
    private(set) lazy var telegram = TelegramBridge(planner: self)
    /// Dims and greys the screens at bedtime.
    private(set) lazy var bedtime = Bedtime(planner: self)

    @Published var day = Calendar.current.startOfDay(for: Date())
    @Published private(set) var plan: DayPlan
    @Published private(set) var events: [CalendarEvent] = []
    @Published private(set) var todos: [PlannerTodo] = []
    /// The current chat's messages, shown in the Wren pane and the Chat page.
    @Published private(set) var messages: [WrenMessage] = []
    /// Every chat, newest first, and which one is open.
    @Published private(set) var chats: [WrenChat] = []
    @Published private(set) var chatID = ""
    let chatStore = ChatStore()
    private var titling: Set<String> = []
    @Published var routines: [Routine] { didSet { JSONFiles.save(routines, to: PlainPaths.file("routines.json")) } }
    /// Sleep, routines, food and training.
    @Published var profile: WrenProfile { didSet { JSONFiles.save(profile, to: PlainPaths.file("profile.json")); Day.ownerWake = Self.wake(of: profile) } }
    /// When the owner's day starts for briefs and reviews: the profile's wake-up, else 05:00.
    static func wake(of p: WrenProfile) -> String { p.isEmpty ? "05:00" : p.wake }
    /// The agent's name, what it calls the user, how it talks and its voice.
    @Published var identity: AgentIdentity {
        didSet {
            JSONFiles.save(identity, to: PlainPaths.file("identity.json"))
            if identity.displayName != oldValue.displayName, imessage.asAgent { imessage.writeRelayConfig() }
        }
    }
    /// Work email the agent has read and sorted, newest first.
    @Published var mail: [MailItem] { didSet { JSONFiles.save(Array(mail.prefix(300)), to: PlainPaths.file("mail.json")) } }
    @Published var mailChecking = false
    @Published var mailProblem: String?
    @Published var lastMailCheck: Date?
    /// The email last offered over text, so "send" knows which one.
    var offered: Offer?
    var reviewing = false
    enum Offer { case reply(String), compose(UUID), whatsapp(UUID), teams(UUID) }
    /// Requirements for a day being planned ("90m Daniel prep before 12:00"), checked when it's approved.
    var planRules: [String: [PlanRequirement]] = [:]
    /// What the last check of each day found, for Wren to tell the user.
    var planChecks: [String: [String]] = [:]
    @Published var checkIn: CheckIn?
    /// A change Wren proposed from the chat, shown dashed until applied.
    @Published private(set) var pending: DayPlan?
    @Published var working: String?
    /// A check-back turn is running.
    var checkingBack = false
    /// Something sent from the phone is being read.
    var capturing = false
    /// A ritual is running.
    var ritualRunning = false
    @Published private(set) var problem: String?
    @Published private(set) var claudeProblem: String?
    @Published private(set) var thingsOK = false
    @Published private(set) var tideOK = false
    @Published var outlookCode: OutlookCalendar.DeviceCode?
    @Published var connecting: BlockSource?
    @Published private(set) var lastSync: Date?
    /// A block that wants attention now, for the pop-out reminder.
    @Published private(set) var nudge: PlanBlock?
    /// The latest morning or evening brief.
    @Published var brief: Briefs.Brief? = Briefs.latest()

    var onOpen: ((Bool) -> Void)?      // open the planner window; true starts the check-in
    /// Set while a message from the phone waits for Wren's answer.
    var onRemoteReply: ((WrenMessage) -> Void)?
    var onNudge: ((PlanBlock?) -> Void)?
    /// Shows a page in the planner window (Mail, from a notification).
    var pageRequest: ((PlannerPage) -> Void)?
    private var timer: Timer?
    private var promptedFor: String?

    init(store: PlanStore = PlanStore(), memory: WrenMemory = WrenMemory()) {
        self.store = store
        self.memory = memory
        let today = Day.key(Date())
        plan = store.load(today) ?? DayPlan(day: today)
        routines = JSONFiles.load([Routine].self, from: PlainPaths.file("routines.json")) ?? []
        let loadedProfile = JSONFiles.load(WrenProfile.self, from: PlainPaths.file("profile.json")) ?? WrenProfile()
        profile = loadedProfile
        Day.ownerWake = Self.wake(of: loadedProfile)
        identity = JSONFiles.load(AgentIdentity.self, from: PlainPaths.file("identity.json")) ?? AgentIdentity()
        mail = JSONFiles.load([MailItem].self, from: PlainPaths.file("mail.json")) ?? []
        loadChats()
    }

    /// The day's edges: wake and bedtime once the profile has them, else the settings.
    var dayStart: String { profile.morning.isEmpty ? settings.dayStart : profile.wake }
    var dayEnd: String { profile.windDown.isEmpty ? settings.dayEnd : profile.bed }

    /// The calendar Wren writes to: a direct Outlook sign-in when there is one, else the calendar
    /// picked from this Mac, else Google.
    /// A test run against a scratch data folder or with PLAIN_NO_SEND: reads real sources, changes nothing.
    static var testRun: Bool { Outbound.dryRun || ProcessInfo.processInfo.environment["PLAIN_DATA_DIR"] != nil }

    var writeAccount: CalendarAccount? {
        if outlook.isConnected { return outlook }
        if mac.isConnected, mac.writeCalendar != nil { return mac }
        if google.isConnected { return google }
        return nil
    }

    var accounts: [CalendarAccount] { [outlook, google, mac].filter(\.isConnected) }

    /// One copy of each event when the same account comes in two ways (signed in and on the Mac).
    static func dedupe(_ evs: [CalendarEvent]) -> [CalendarEvent] {
        var seen = Set<String>()
        return evs.filter { seen.insert("\($0.title.lowercased())|\(Int($0.start.timeIntervalSince1970))|\(Int($0.end.timeIntervalSince1970))").inserted }
    }

    // MARK: Starting and ticking

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.tick() }
        Task { await refresh() }
        Task { let p = await ClaudeCLI.status(); await MainActor.run { self.claudeProblem = p } }
        mac.onChange = { [weak self] in Task { await self?.refresh() } }
        imessage.start()
        telegram.start()
        Harness.shared.start(planner: self)
        bedtime.start()
        Task { await journalBackfill(days: 14) }
        Rituals.ensureDefaults()
        Task {
            // Read the class chat for today and tomorrow first, so the plans follow the latest word.
            for o in 0...1 { if let d = Calendar.current.date(byAdding: .day, value: o, to: Calendar.current.startOfDay(for: Date())) { _ = await Briefs.whatsappClasses(on: d, planner: self) } }
            await repairClasses()
        }
        Task.detached { People.refresh(mail: await MainActor.run { self.mail }) }
    }

    func tick(now: Date = Date()) {
        // Inside Plain the engine keeps the day's data and reminders current; Plain's own schedules and
        // proactive mode do the thinking, so Plain's check-ins, briefs, reviews and autopilot stay off.
        let own = !Host.isEngine
        if own { eveningPrompt(now); autopilot(now) }
        rebuildAgenda(now)
        checkHeadsUp(now)
        checkNudge(now)
        checkMailIfDue(now)
        if own { Heartbeat.tick(self, now: now) }
        checkBacksDue(now)
        captureTick()
        planWatchTick(now)
        if own { TeamsWatch.tick(self, now: now) }
        ritualsTick(now)
        Health.tickIfDue(self, now: now)
        if own {
            Dream.runIfDue(self, now: now)
            Briefs.tick(self, now: now)
            dailyReviewIfDue(now)
            agentDuties(now)
        }
        if now.timeIntervalSince(lastTickSync) >= 55 { lastTickSync = now; Task { await syncTicks(now: now) } }
        // Keep the calendar fresh without being asked.
        if now.timeIntervalSince(lastSync ?? .distantPast) > 5 * 60 { Task { await refresh() } }
    }

    // MARK: Loading a day

    func show(_ date: Date) {
        day = Calendar.current.startOfDay(for: date)
        plan = store.load(Day.key(day)) ?? DayPlan(day: Day.key(day))
        pending = nil
        Task { await refresh() }
    }

    func refresh() async {
        let from = day, to = Calendar.current.date(byAdding: .day, value: 1, to: day)!
        var evs: [CalendarEvent] = []
        var issue: String?
        for acct in accounts {
            do { evs += try await acct.events(from: from, to: to) } catch { issue = "\(error)" }
        }
        let tasks = await loadTodos()
        let tide = (try? await TideAPI.summary(days: 1)) != nil
        let viewingToday = Calendar.current.isDateInToday(from)
        let today = viewingToday ? evs : await events(on: Calendar.current.startOfDay(for: Date()))
        await MainActor.run {
            self.todayEvents = Self.dedupe(today.filter { !$0.isAllDay })
            self.events = Self.dedupe(evs.filter { !$0.isAllDay }).sorted { $0.start < $1.start }
            if let tasks { self.todos = tasks; self.thingsOK = true } else { self.thingsOK = false }
            self.tideOK = tide
            self.problem = issue
            self.lastSync = Date()
            self.rebuildAgenda()
        }
    }

    func loadTodos() async -> [PlannerTodo]? {
        guard let list = try? await things.request("GET", "tasks", query: ["status": "open", "limit": "500"]) as? [[String: Any]] else { return nil }
        return list.compactMap(PlannerTodo.init)
    }

    /// What the day view draws: the plan's own blocks (or a pending change), plus calendar events
    /// the plan doesn't already hold.
    var blocks: [PlanBlock] { merged(pending ?? plan, events) }

    func merged(_ base: DayPlan, _ events: [CalendarEvent]) -> [PlanBlock] {
        let held = Set(base.blocks.compactMap(\.eventID))
        let fixed = events.filter { !held.contains($0.id) && !$0.madeByPlain }.map(fixedBlock)
        // Events Plain wrote that this plan doesn't hold are leftovers from an earlier version of the day:
        // shown only when there's no plan here at all (planned on another Mac, say).
        let mine = base.blocks.isEmpty ? events.filter { $0.madeByPlain && !held.contains($0.id) }.map(fixedBlock) : []
        return (base.blocks + fixed + mine).sorted { $0.start < $1.start }
    }

    var knownClasses: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "plannerClasses") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "plannerClasses") }
    }

    func isClass(_ e: CalendarEvent) -> Bool {
        e.tags.contains("Class") || knownClasses.contains(e.title.lowercased())
            || e.title.range(of: #"^[A-Z]{2,4}\s?\d{3}"#, options: .regularExpression) != nil
            || e.title.lowercased().contains("lecture") || e.title.lowercased().contains("tutorial")
    }

    func fixedBlock(_ e: CalendarEvent) -> PlanBlock {
        let skipping = e.title.hasPrefix("Skipping: ")
        return PlanBlock(id: "ev-\(e.id)", kind: isClass(e) ? .class : .work, title: e.title, start: e.start, end: e.end,
                         note: e.location.flatMap { $0.isEmpty ? nil : $0 }, source: e.source, eventID: e.id,
                         busy: e.busy, state: skipping ? .removed : .kept)
    }

    // MARK: The evening check-in

    private func eveningPrompt(_ now: Date) {
        guard settings.checkInTonight(now), let at = Day.at(now, settings.checkInTime), now >= at,
              now < Day.at(now, 23, 59) else { return }
        let target = Day.key(Day.tomorrow(after: now))
        guard promptedFor != target, store.load(target)?.isApproved != true else { return }
        if app?.isRunning == true { return }       // wait for the session to end
        promptedFor = target
        let weekday = DateFormatter().weekdaySymbols[Calendar.current.component(.weekday, from: Day.tomorrow(after: now)) - 1]
        notify(id: "checkin", title: "Plan \(weekday) with \(identity.displayName)", body: "A look at today, a few quick questions, and tomorrow's ready.", action: "plain://plan?checkin=1")
    }

    func notify(id: String, title: String, body: String, action: String, block: String? = nil) {
        guard UserDefaults.standard.bool(forKey: "plannerProactiveAlerts"),
              Bundle.main.bundleIdentifier != nil else { return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        c.userInfo = ["url": action, "block": block ?? ""]
        c.categoryIdentifier = block != nil ? "plain.block" : "plain.planner"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "\(id)-\(UUID().uuidString)", content: c, trigger: nil))
    }

    static func requestAlertAuthorization() {
        guard UserDefaults.standard.bool(forKey: "plannerProactiveAlerts"),
              Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error {
                ClaudeCLI.log("notification permission failed: \(error)")
            } else if !granted {
                ClaudeCLI.log("notification permission wasn't granted")
            }
        }
    }

    /// Opens the check-in for tomorrow (or for `date`).
    func beginCheckIn(for date: Date? = nil) {
        let target = Calendar.current.startOfDay(for: date ?? Day.tomorrow())
        Task {
            await MainActor.run { self.working = "Looking at tomorrow" }
            let evs = await events(on: target)
            let tasks = await loadTodos() ?? todos
            let review = await reviewToday()
            await MainActor.run {
                self.todos = tasks
                self.working = nil
                let qs = self.questions(for: target, events: evs, todos: tasks)
                var c = CheckIn(target: target, phase: review != nil ? .review : .asking, questions: qs, review: review)
                for q in qs { c.picks[q.key] = self.defaultPicks(q) }
                c.windows = self.usualWindows(before: target)
                self.checkIn = c
                self.targetEvents = evs
            }
            if review != nil { Task { await self.writeSummary(for: Date()) } }
        }
    }

    /// Events on the check-in's day, kept while it runs.
    var targetEvents: [CalendarEvent] = []

    func events(on date: Date) async -> [CalendarEvent] {
        var out: [CalendarEvent] = []
        for acct in accounts {
            if let e = try? await acct.events(from: date, to: Calendar.current.date(byAdding: .day, value: 1, to: date)!) { out += e }
        }
        return Self.dedupe(out.filter { !$0.isAllDay }).sorted { $0.start < $1.start }
    }

    func questions(for target: Date, events: [CalendarEvent], todos: [PlannerTodo]) -> [CheckIn.Question] {
        let weekday = DateFormatter().weekdaySymbols[Calendar.current.component(.weekday, from: target) - 1]
        var qs: [CheckIn.Question] = []
        let classes = events.filter(isClass)
        if !classes.isEmpty {
            let list = classes.map { "\($0.title) at \(Day.time.string(from: $0.start))" }.joined(separator: ", ")
            qs.append(.init(key: .classes, title: classes.count == 1 ? "Going to \(classes[0].title) on \(weekday)?" : "Which classes are you going to on \(weekday)?",
                            why: "\(list). Any you skip, I'll take off the day and give the time to your work.",
                            choices: classes.map { .init(id: $0.id, title: $0.title, detail: Day.range($0.start, $0.end) + ($0.location.map { ", \($0)" } ?? "")) },
                            multi: true, max: classes.count))
        }
        qs.append(.init(key: .blocks, title: "When are you working and studying?",
                        why: "Add as many blocks as you like and set their times. I'll keep each one for that kind of work and sort your to-dos into it.",
                        choices: []))
        qs.append(.init(key: .energy, title: "How much energy do you expect?", why: "This sets how long focus runs before a break.",
                        choices: [.init(id: "plenty", title: "Plenty", detail: "Longer blocks, fewer breaks"),
                                  .init(id: "normal", title: "About normal", detail: "\(settings.focusMinutes) minutes, then a break"),
                                  .init(id: "low", title: "Running low", detail: "30 minute blocks and an earlier finish")]))
        let ranked = rankTodos(todos, on: target).prefix(6)
        if !ranked.isEmpty {
            qs.append(.init(key: .priorities, title: "What has to get done?", why: "Pick up to three. They get your best hours, in the order you pick them.",
                            choices: ranked.map { t in .init(id: t.id, title: t.title, detail: [t.context, t.deadline.map { "due \(Self.shortDate.string(from: $0))" }].compactMap { $0 }.joined(separator: ", ")) },
                            multi: true, max: 3))
        }
        qs.append(.init(key: .note, title: "Anything else I should know?", why: "Plans with friends, an appointment, a book you want to read. Or leave it blank.", choices: []))
        return qs
    }

    static let shortDate: DateFormatter = { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("d MMM"); return f }()

    func defaultPicks(_ q: CheckIn.Question) -> [String] {
        switch q.key {
        case .classes: return q.choices.map(\.id)
        case .energy: return ["normal"]
        case .blocks: return []
        case .priorities: return Array(q.choices.prefix(2).map(\.id))
        case .note: return []
        }
    }

    /// The blocks from the last planned day, so the usual pattern is already there to adjust.
    /// The times held for work and study on this weekday lately, else on the last planned day.
    func usualWindows(before day: Date) -> [CheckInAnswers.Window] {
        for w in 1...6 {
            if let d = Calendar.current.date(byAdding: .day, value: -7 * w, to: day), let p = store.load(Day.key(d)), p.isApproved, !p.answers.windows.isEmpty {
                return p.answers.windows
            }
        }
        if let last = store.recent(before: Day.key(day), count: 1).first, !last.answers.windows.isEmpty { return last.answers.windows }
        return [.init(kind: .work, start: "09:00", end: "12:00"), .init(kind: .study, start: "19:00", end: "20:30")]
    }

    // Editing the check-in's blocks.
    func addWindow(_ kind: BlockKind) {
        guard var c = checkIn else { return }
        let last = c.windows.filter { $0.kind == kind }.map(\.end).max() ?? (kind == .work ? "08:00" : "18:00")
        let start = Day.at(c.target, last) ?? Day.at(c.target, 9)
        let s = Calendar.current.date(byAdding: .minute, value: 60, to: start)!
        let e = Calendar.current.date(byAdding: .minute, value: kind == .work ? 120 : 60, to: s)!
        c.windows.append(.init(kind: kind, start: Day.hhmm(s), end: Day.hhmm(min(e, Day.at(c.target, 23, 30)))))
        checkIn = c
    }

    func updateWindow(_ i: Int, _ change: (inout CheckInAnswers.Window) -> Void) {
        guard var c = checkIn, c.windows.indices.contains(i) else { return }
        change(&c.windows[i])
        checkIn = c
    }

    func removeWindow(_ i: Int) {
        guard var c = checkIn, c.windows.indices.contains(i) else { return }
        c.windows.remove(at: i)
        checkIn = c
    }

    /// Blocks that end before they start, or overlap another block.
    static func windowProblems(_ ws: [CheckInAnswers.Window]) -> Set<Int> {
        var bad = Set<Int>()
        for (i, w) in ws.enumerated() {
            if w.end <= w.start { bad.insert(i) }
            for (j, o) in ws.enumerated() where j != i && w.start < o.end && o.start < w.end { bad.insert(i) }
        }
        return bad
    }

    /// Overdue first, then due soon, then important, then the rest by Things' order.
    func rankTodos(_ list: [PlannerTodo], on day: Date) -> [PlannerTodo] {
        func score(_ t: PlannerTodo) -> Double {
            var s = 0.0
            // Marked urgent or important in Things leads; overdue next; then deadlines.
            if t.isUrgent { s += 400 }
            if t.isImportant { s += 200 }
            if t.overdue(on: day) { s += 100 }
            if let d = t.deadline { s += min(50, max(0, 50 - d.timeIntervalSince(day) / 86_400 * 8)) }
            if let st = t.startDate, st <= day { s += 15 }
            return s
        }
        return list.sorted { score($0) > score($1) }
    }

    func pick(_ id: String) {
        guard var c = checkIn, c.step < c.questions.count else { return }
        let q = c.questions[c.step]
        var list = c.picks[q.key] ?? []
        if q.multi {
            if let i = list.firstIndex(of: id) { list.remove(at: i) } else if list.count < q.max { list.append(id) }
        } else { list = [id] }
        c.picks[q.key] = list
        checkIn = c
    }

    /// Skips the questions: Wren triages the day from the calendar, to-dos, memory and routines.
    func planForMe(_ date: Date? = nil) {
        let target = Calendar.current.startOfDay(for: date ?? Day.tomorrow())
        Task {
            await MainActor.run { self.working = "Looking at the day" }
            let evs = await events(on: target)
            let tasks = await loadTodos() ?? todos
            await MainActor.run {
                self.todos = tasks
                self.targetEvents = evs
                self.working = nil
                var c = CheckIn(target: target, phase: .drafting, questions: self.questions(for: target, events: evs, todos: tasks))
                for q in c.questions { c.picks[q.key] = self.defaultPicks(q) }
                c.picks[.priorities] = []
                c.wrenDecides = true
                self.checkIn = c
            }
            await self.draft()
        }
    }

    func setWrenDecides(_ on: Bool) {
        guard var c = checkIn else { return }
        c.wrenDecides = on
        checkIn = c
    }

    func nextQuestion() {
        guard var c = checkIn else { return }
        if c.phase == .review { c.phase = .asking; checkIn = c; return }
        if c.step < c.questions.count - 1 { c.step += 1; checkIn = c; return }
        c.phase = .drafting
        c.progress = []
        checkIn = c
        Task { await draft() }
    }

    func previousQuestion() {
        guard var c = checkIn else { return }
        if c.phase == .ready || c.phase == .drafting || { if case .failed = c.phase { return true }; return false }() {
            c.phase = .asking; c.step = max(0, c.questions.count - 1)
        } else { c.step = max(0, c.step - 1) }
        checkIn = c
    }

    func answers(_ c: CheckIn) -> CheckInAnswers {
        var a = CheckInAnswers()
        let classIDs = c.questions.first { $0.key == .classes }?.choices.map(\.id) ?? []
        let going = Set(c.picks[.classes] ?? classIDs)
        a.skippedClasses = classIDs.filter { !going.contains($0) }
        a.energy = CheckInAnswers.Energy(rawValue: c.picks[.energy]?.first ?? "normal") ?? .normal
        a.priorities = c.picks[.priorities] ?? []
        a.note = c.note
        if c.wrenDecides {
            a.wrenDecides = true
        } else {
            let bad = Self.windowProblems(c.windows)
            a.windows = c.windows.enumerated().filter { !bad.contains($0.offset) }.map(\.element).sorted { $0.start < $1.start }
        }
        return a
    }

    private func progress(_ line: String) async {
        await MainActor.run { self.checkIn?.progress.append(line) }
    }

    /// Builds tomorrow: Claude first, the local scheduler if Claude can't answer.
    func draft() async {
        guard let c = checkIn else { return }
        let a = answers(c)
        let evs = targetEvents
        await progress("Read \(evs.count) event\(evs.count == 1 ? "" : "s") from your calendar")
        await progress("Read \(todos.count) open to-dos from Things 4")
        let studyAvg = (try? await TideAPI.summary(days: 14))?.totals.averagePerStudyDay
        if let studyAvg { await progress("Checked Tide: about \(Day.duration(studyAvg)) a study day lately") }
        var result: DayPlan
        do {
            result = try await draftWithClaude(target: c.target, answers: a, events: evs, studyAvg: studyAvg, review: c.review)
            await progress("Placed everything around your fixed events")
        } catch {
            await progress("Claude couldn't plan (\(error)). Used Plain's own scheduler instead")
            result = LocalScheduler(settings: settings, routines: routines, profile: profile).plan(day: c.target, answers: a, events: evs.map(fixedBlock), todos: rankTodos(todos, on: c.target), studyAvg: studyAvg)
        }
        result.answers = a
        let final = result
        await MainActor.run {
            self.checkIn?.draft = final
            self.checkIn?.phase = .ready
        }
    }

    struct DraftAnswer: Decodable {
        struct Block: Decodable {
            var kind: String
            var title: String
            var start: String
            var end: String
            var note: String?
            var thingsId: String?
            var busy: Bool?
            var items: [Item]?
            var replaces: String?
        }
        struct Item: Decodable {
            var thingsId: String
            var title: String
            var minutes: Int?
            enum K: String, CodingKey { case thingsId, title, minutes }
            /// Claude sometimes lists an item as just its title; take that too.
            init(from d: Decoder) throws {
                if let t = try? d.singleValueContainer().decode(String.self) { thingsId = ""; title = t; minutes = nil; return }
                let c = try d.container(keyedBy: K.self)
                thingsId = (try? c.decode(String.self, forKey: .thingsId)) ?? ""
                title = (try? c.decode(String.self, forKey: .title)) ?? ""
                minutes = (try? c.decode(Int.self, forKey: .minutes)) ?? (try? c.decode(Double.self, forKey: .minutes)).map { Int($0) }
            }
        }
        var blocks: [Block]
        var skip: [String]?
        var reasoning: String?
        var learned: [String]?

        init(blocks: [Block], skip: [String]? = nil, reasoning: String? = nil, learned: [String]? = nil) {
            self.blocks = blocks; self.skip = skip; self.reasoning = reasoning; self.learned = learned
        }

        enum K: String, CodingKey { case blocks, skip, reasoning, learned }

        /// Forgiving like the chat answer: a bad block is dropped, a single string is a list of one.
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: K.self)
            func strings(_ k: K) -> [String]? {
                if let a = try? c.decode([String].self, forKey: k) { return a }
                return (try? c.decode(String.self, forKey: k)).map { [$0] }
            }
            blocks = ((try? c.decode([Lenient<Block>].self, forKey: .blocks)) ?? []).compactMap(\.value)
            skip = strings(.skip)
            reasoning = (try? c.decode(String.self, forKey: .reasoning)) ?? strings(.reasoning)?.joined(separator: " ")
            learned = strings(.learned)
        }
    }

    static let system = """
    You are Wren, the planning agent inside Plain, a focus app on the user's Mac. The user is a university \
    student who also works (mostly in Microsoft Teams) and studies in an app called Tide. You plan one day at \
    a time so their work, classes, study, rest and personal life fit together without overload.
    Rules:
    - Never overlap a fixed calendar event unless its id is in the skip list. Never move fixed events.
    - Every day needs rest: a break after each focus stretch, real meals, and some free time. Keep evenings \
      humane: at least an hour of unplanned or social time, and nothing demanding in the last hour of the day.
    - Protected windows are for that kind of work only. Fill a work window with one "work" block per stretch \
      of focus, each holding the to-dos that fit (items, in the order to do them), with short breaks between.
    - Use the user's focus length, then a break. Put lunch near the lunch time. Leave some slack; never fill \
      every minute. Stay inside the day's start and end.
    - Order of work: priorities picked tonight first, then everything marked URGENT, then IMPORTANT, then \
      overdue, then by deadline. URGENT and IMPORTANT to-dos always get time on the day, in the best hours, \
      before anything unmarked. Never leave out an URGENT one; if it truly can't fit, say so in reasoning.
    - Place routines (reading, gym) in their part of the day. Respect the note: plans with friends or going out \
      become "personal" blocks; move work away from them.
    - Use the user's memory lines to size and place things.
    - The user's profile, when given, shapes the whole day: start with the morning routine at wake time \
      (kind "routine"), end with the wind-down before bed (kind "routine", ending at bedtime), and nothing \
      demanding during wind-down. Meals are kind "meal" titled with the actual food ("Lunch: jollof rice and \
      eggs"), chosen from what they have and can cook, varied across the day, with cooking time included in \
      the block. Space meals and snacks so they never go longer than the stated gap awake without eating; \
      the first within an hour of waking. On training days add a "workout" block at their preferred time, \
      not within an hour after a big meal, with a snack or meal after. Respect the eating goal.
    - kinds: work, study, todo (short admin), focus (one deep task), rest (breaks, meals), personal.
    - busy is false for rest and short admin, true otherwise (it drives their Teams status).
    - Times are 24-hour "HH:MM" on the target day.
    - learned: 0 to 3 short, specific lines about how the user actually works, from how today went. Only \
      what the evidence shows.
    Answer with JSON only, no prose: {"blocks":[{"kind","title","start","end","note","thingsId","busy",\
    "items":[{"thingsId","title","minutes"}]}],"skip":["event ids"],"reasoning":"two or three plain sentences \
    to the user","learned":["…"]}
    """

    func context(target: Date, events: [CalendarEvent], studyAvg: Int?) -> String {
        let df = DateFormatter(); df.dateFormat = "EEEE d MMMM yyyy"
        var lines = ["Target day: \(df.string(from: target)) (\(Day.key(target)))",
                     "Day runs \(dayStart) to \(dayEnd). Focus \(settings.focusMinutes) min, break \(settings.breakMinutes) min. Lunch around \(settings.lunch)."]
        lines.append("\nFixed calendar events:")
        lines += events.isEmpty ? ["(none)"] : events.map {
            "- id=\($0.id) \(Day.hhmm($0.start))–\(Day.hhmm($0.end)) \($0.title)\(isClass($0) ? " [class]" : "")\($0.busy ? "" : " [free]")\($0.madeByPlain ? " [made by Plain earlier; replace it]" : "")"
        }
        if let school = School.text(on: target, store: store) {
            lines.append("\nSchool (classes below are FIXED and are put on the plan for you; never plan anything over them):\n" + school)
        }
        // Only today's real work is a candidate: in Things for this day, due within a week, or urgent.
        let weekOut = Calendar.current.date(byAdding: .day, value: 7, to: target)!
        func idea(_ t: PlannerTodo) -> Bool { let c = ((t.context ?? "") + " " + (t.area ?? "")).lowercased(); return ["writing", "ideas", "someday", "blog", "essay"].contains { c.contains($0) } }
        let candidates = todos.filter { t in !idea(t) && ((t.startDate.map { $0 <= target } ?? false) || t.isUrgent || (t.deadline.map { $0 <= weekOut } ?? false)) }
        let others = todos.filter { t in !idea(t) && !candidates.contains(t) }
        if !others.isEmpty { lines.append("\nOther open to-dos and long-running projects: NOT for this day unless the user chose them; a project only ever gets a time-boxed session on a named next step: " + others.prefix(15).map(\.title).joined(separator: "; ")) }
        let ideas = todos.filter(idea)
        if !ideas.isEmpty { lines.append("Writing ideas and someday (never plan): " + ideas.prefix(10).map(\.title).joined(separator: "; ")) }
        let ranked = rankTodos(candidates, on: target).prefix(25)
        lines.append("\nTo-dos for this day (Things 4), most pressing first:")
        lines += ranked.map { t in
            var bits = ["- thingsId=\(t.id) \"\(t.title)\""]
            if let c = t.context { bits.append("in \(c)") }
            if let a = t.area, a != t.context { bits.append("area \(a)") }
            if let d = t.deadline { bits.append(t.overdue(on: target) ? "OVERDUE since \(Day.key(d))" : "due \(Day.key(d))") }
            if t.isUrgent { bits.append("URGENT") } else if t.isImportant { bits.append("IMPORTANT") }
            if t.isStudy { bits.append("study") }
            if t.trackedMinutes > 0 { bits.append("\(t.trackedMinutes) min tracked so far") }
            return bits.joined(separator: ", ")
        }
        if let studyAvg { lines.append("\nTide: the user studies about \(studyAvg) minutes on a study day.") }
        let rs = routines.filter { $0.applies(to: target) }
        if !rs.isEmpty {
            lines.append("\nRoutines for this day:")
            lines += rs.map { "- \($0.title), \($0.minutes) min, \($0.when.rawValue)" }
        }
        lines += profileContext(for: target)
        let carried = Briefs.carried(for: target)
        if !carried.isEmpty {
            lines.append("\nCarried over from the day before (unfinished; plan these first, in the best hours):")
            lines += carried.map { "- \($0.title)\($0.thingsID.map { " (thingsId=\($0))" } ?? "")" }
        }
        let goals = Goals.load()
        if !goals.isEmpty {
            lines.append("\nThe user's goals (their habits are routines; keep them in the day):")
            lines += goals.map { "- \($0.title)\($0.target.isEmpty ? "" : ", target \($0.target)")" }
        }
        let mem = memory.lines
        if !mem.isEmpty { lines.append("\nWhat \(identity.displayName) has learned about the user:"); lines += mem.map { "- \($0)" } }
        return lines.joined(separator: "\n")
    }

    func profileContext(for target: Date) -> [String] {
        let p = profile
        guard !p.isEmpty else { return [] }
        var l = ["\nThe user's profile:", "- Wakes \(p.wake), in bed by \(p.bed). Wind-down starts \(p.windDownMinutes) min before bed."]
        if !p.morning.isEmpty { l.append("- Morning routine: " + p.morning.map { "\($0.title) (\($0.minutes) min)" }.joined(separator: ", ")) }
        if !p.windDown.isEmpty { l.append("- Wind-down: " + p.windDown.map { "\($0.title) (\($0.minutes) min)" }.joined(separator: ", ")) }
        if !p.eatingGoal.isEmpty { l.append("- Eating goal: \(p.eatingGoal)") }
        l.append("- \(p.mealsPerDay) meals and \(p.snacks) snack\(p.snacks == 1 ? "" : "s") a day; never more than \(String(format: "%g", p.maxGapHours)) hours awake without food.")
        if !p.pantry.isEmpty { l.append("- Food at home: " + p.pantry.joined(separator: ", ")) }
        if !p.dishes.isEmpty { l.append("- Can cook: " + p.dishes.map { "\($0.name) (\($0.minutes) min\($0.notes.map { ", \($0)" } ?? ""))" }.joined(separator: "; ")) }
        if !p.cookingSkill.isEmpty { l.append("- Cooking skill: \(p.cookingSkill)") }
        if let t = p.training {
            let today = Calendar.current.component(.weekday, from: target)
            let on = t.days.isEmpty || t.days.contains(today)
            l.append("- Training: \(t.kind), \(t.minutes) min, \(t.when.rawValue), on \(t.days.isEmpty ? "any day" : t.days.map { TimetableClass.dayNames[$0] }.joined(separator: " ")). \(on ? "Usually a training day, but only plan it if they've confirmed it for this day; otherwise ask." : "Not a training day.")")
        }
        return l
    }

    func draftWithClaude(target: Date, answers a: CheckInAnswers, events: [CalendarEvent], studyAvg: Int?, review: DayReview?) async throws -> DayPlan {
        var prompt = context(target: target, events: events, studyAvg: studyAvg)
        if Calendar.current.isDateInToday(target) {
            prompt += "\n\nIt is already \(Day.hhmm(Date())) today. Plan only from now on; nothing may start before \(Day.hhmm(Date().addingTimeInterval(600)))."
        }
        prompt += "\n\nThe user's answers:"
        prompt += "\n- Skipping these class ids: \(a.skippedClasses.isEmpty ? "none" : a.skippedClasses.joined(separator: ", "))"
        if a.wrenDecides {
            prompt += "\n- The user hasn't decided when to work or study. Triage the day for them: decide how much work and study it needs from deadlines, priorities and what's overdue; put deep work in their best hours (see memory, otherwise late morning); place study where it fits (Tide's usual length); batch small admin into one short block; protect breaks, meals, routines and free or social time. Group related to-dos into work or study blocks with items. Say briefly in reasoning why the day is shaped this way."
        } else {
            prompt += "\n- Protected windows: \(a.windows.isEmpty ? "none" : a.windows.map { "\($0.kind.rawValue) \($0.start)–\($0.end)" }.joined(separator: "; "))"
        }
        prompt += "\n- Energy: \(a.energy.rawValue)"
        let titles = a.priorities.compactMap { id in todos.first { $0.id == id }?.title }
        prompt += "\n- Priorities in order: \(titles.isEmpty ? "none" : titles.joined(separator: "; "))"
        if !a.note.isEmpty { prompt += "\n- Note from the user: \(a.note)" }
        if let r = review {
            prompt += "\n\nHow today went: planned \(r.plannedFocus) min of focus, did \(r.actualFocus). Finished: \(r.done.isEmpty ? "nothing logged" : r.done.joined(separator: "; ")). "
            prompt += "Slipped: \(r.slipped.isEmpty ? "nothing" : r.slipped.map { "\($0.title) (\($0.minutes) min planned)" }.joined(separator: "; ")). Carry slipped work into the plan."
        }
        let ans = try await ClaudeCLI.askJSON(prompt, system: identity.system(Self.system), as: DraftAnswer.self, model: settings.model, purpose: "plan")
        return build(ans, target: target, events: events, answers: a)
    }

    /// Turns Claude's answer into a checked plan: times parsed, fixed events respected, skips applied.
    func build(_ ans: DraftAnswer, target: Date, events: [CalendarEvent], answers a: CheckInAnswers) -> DayPlan {
        var plan = DayPlan(day: Day.key(target))
        let skip = Set((ans.skip ?? []) + a.skippedClasses)
        var fixed = events.filter { !$0.madeByPlain }.map(fixedBlock)
        for i in fixed.indices where skip.contains(fixed[i].eventID ?? "") { fixed[i].state = .removed; fixed[i].busy = false }
        let hard = fixed.filter { $0.state != .removed && $0.busy }
        var lo = Day.at(target, dayStart) ?? Day.at(target, 7)
        let hi = Day.at(target, dayEnd) ?? Day.at(target, 22)
        if Calendar.current.isDateInToday(target) { lo = max(lo, Date()) }
        var wanted: [PlanBlock] = []
        for b in ans.blocks {
            guard let s = Day.at(target, b.start), var e = Day.at(target, b.end) else { continue }
            if e <= s { e = s.addingTimeInterval(30 * 60) }
            let kind = BlockKind(rawValue: b.kind) ?? .focus
            var block = PlanBlock(kind: kind, title: b.title, start: s, end: e, note: b.note, source: .wren,
                                  thingsID: b.thingsId.flatMap { id in todos.contains { $0.id == id } ? id : nil },
                                  busy: b.busy ?? kind.busyByDefault, state: .draft)
            // Items given only by title are matched to the to-do with that title.
            block.items = b.items?.compactMap { i -> BlockItem? in
                let id = todos.contains { $0.id == i.thingsId } ? i.thingsId : todos.first { $0.title.lowercased() == i.title.lowercased() }?.id
                return id.map { BlockItem(thingsID: $0, title: i.title, minutes: i.minutes ?? 30) }
            }
            if block.items?.isEmpty == true { block.items = nil }
            wanted.append(block)
        }
        // Blocks that collide move to the nearest free time instead of vanishing; the rest is reported.
        let earliest = Calendar.current.isDateInToday(target) ? lo : lo.addingTimeInterval(-3600 * 2)
        let fit = PlanRepair(lo: earliest, hi: hi.addingTimeInterval(3600), walls: hard).place(wanted)
        var placed = fit.placed
        if !fit.didntFit.isEmpty { plan.didntFit = fit.didntFit.map(\.title) }
        // A replacement sits beside the class it replaces.
        for i in placed.indices {
            if let r = fixed.first(where: { $0.state == .removed && $0.start < placed[i].end && placed[i].start < $0.end }) { placed[i].replaces = r.id }
        }
        plan.blocks = (fixed + placed).sorted { $0.start < $1.start }
        plan.reasoning = ans.reasoning ?? ""
        if let missed = plan.didntFit {
            plan.reasoning += (plan.reasoning.isEmpty ? "" : " ") + "No room for: \(missed.joined(separator: ", ")). Tell me what to drop or move."
        }
        plan.learned = ans.learned ?? []
        // Classes from the timetable are fixed in the draft too, so the preview shows them and nothing sits on them.
        _ = PlanCheck.lockClasses(&plan, on: target)
        return plan
    }

    /// The day's edges for placing blocks: from wake (or now, today) to bedtime. Calendar events come
    /// in as the plan's own fixed blocks.
    func repairer(for day: Date, now: Date) -> PlanRepair {
        var lo = Day.at(day, dayStart) ?? Day.at(day, 7)
        let hi = Day.at(day, dayEnd) ?? Day.at(day, 22)
        if Calendar.current.isDate(day, inSameDayAs: now) { lo = max(lo, now) } else { lo = lo.addingTimeInterval(-3600 * 2) }
        return PlanRepair(lo: lo, hi: hi)
    }

    // MARK: Approving

    /// Writes the plan: calendar events for new blocks, skipped classes freed, times on Things to-dos.
    func approve(_ draft: DayPlan, quiet: Bool = false) async {
        await MainActor.run { self.working = "Putting it on your calendar" }
        var p = draft
        let old = store.load(p.day)
        // A day that already has a plan is replanned: what happened stays, what didn't is replaced.
        if let old, old.isApproved, let date = Day.date(p.day) { p = PlanRepair.replan(old: old, new: p, now: Date(), repair: repairer(for: date, now: Date())) }
        // Checked before it's called done: no second breakfast, everything the user asked for really there,
        // and the gaps known.
        var checks: [String] = []
        let dropped = PlanCheck.dedupe(&p)
        if !dropped.isEmpty { checks.append("Took off a second copy of \(dropped.joined(separator: ", "))") }
        if let date = Day.date(p.day) {
            let now = Date()
            let lo = max(Day.at(date, dayStart) ?? Day.at(date, 7), Calendar.current.isDateInToday(date) ? now : .distantPast)
            let hi = Day.at(date, dayEnd) ?? Day.at(date, 22)
            // Classes first: they don't move, and nothing sits on top of them.
            checks += PlanCheck.lockClasses(&p, on: date)
            let rules = await MainActor.run { self.planRules.removeValue(forKey: p.day) ?? [] }
            if !rules.isEmpty { checks += PlanCheck.enforce(&p, rules, from: lo, to: hi) }
            // Nothing but the wind-down runs into bedtime: late blocks move into free time earlier, or say so.
            let bed = Day.at(date, profile.bed) ?? Day.at(date, dayEnd) ?? hi
            let windStart = profile.windDown.isEmpty ? bed : bed.addingTimeInterval(-Double(profile.windDownMinutes) * 60)
            checks += PlanCheck.keepBeforeBed(&p, latestEnd: windStart, from: lo)
            // The referee, last: whoever wrote this day, nothing overlaps a class, event, meal or started block,
            // and nothing falls before waking or into the wind-down.
            let wake = Day.at(date, profile.wake) ?? lo
            checks += PlanCheck.settle(&p, wake: wake, windDown: windStart, now: now)
            // Free time from waking to the wind-down, said out loud: an hour or more is a question, not an accident.
            for g in PlanCheck.gaps(p, from: max(lo, wake), to: windStart, min: 45) { checks.append("Free \(Day.duration(Int(g.1.timeIntervalSince(g.0) / 60))), \(Day.range(g.0, g.1))") }
        }
        let finalChecks = checks
        await MainActor.run { self.planChecks[p.day] = finalChecks }
        p.approvedAt = Date()
        // Test runs never write the calendar.
        let acct = Self.testRun ? nil : writeAccount
        var written = 0, steps: [String] = [], failures: [String] = []
        // Remove what an earlier approval of this day wrote, so a replan moves instead of doubling.
        if let old, let acct {
            for b in old.blocks where b.source == .wren && b.eventID != nil && !p.blocks.contains(where: { $0.eventID == b.eventID }) {
                try? await acct.delete(b.eventID!)
            }
        }
        for i in p.blocks.indices {
            let b = p.blocks[i]
            if b.isFixed {
                if !Self.testRun, b.state == .removed, let id = b.eventID, !b.title.hasPrefix("Skipping: "),
                   let ev = (targetEvents + events).first(where: { $0.id == id }), let a = accounts.first(where: { $0.source == b.source }) {
                    do { try await a.skip(ev); steps.append("Freed \(ev.title) on the calendar") } catch { failures.append("\(error)") }
                }
                continue
            }
            p.blocks[i].state = .kept
            guard let acct else { continue }
            do {
                if let id = b.eventID { try await acct.update(id, p.blocks[i]) } else { p.blocks[i].eventID = try await acct.create(p.blocks[i]) }
                written += 1
            } catch { failures.append("\(error)") }
        }
        if acct != nil, written > 0 { steps.insert("Added \(written) block\(written == 1 ? "" : "s") to \(acct!.name)", at: 0) }
        if acct == nil { steps.append("Kept the plan in Plain. Connect a calendar to have it written there") }
        // Times on the Things to-dos, as reminders at the block's start.
        var timed = 0
        for b in p.blocks where b.source == .wren {
            for (id, at) in ([b.thingsID].compactMap { $0 }.map { ($0, b.start) } + (b.items ?? []).map { ($0.thingsID, b.start) }) {
                if (try? await things.request("PATCH", "tasks/\(id)", body: ["when": p.day, "reminder": HTTP.iso.string(from: at)])) != nil { timed += 1 }
            }
        }
        if timed > 0 { steps.append("Put times on \(timed) to-do\(timed == 1 ? "" : "s") in Things 4") }
        memory.learn(p.learned, from: "how your days went")
        if !p.learned.isEmpty { steps.append("Learned: \(p.learned.joined(separator: " "))") }
        store.save(p)
        // Sweep the calendar: anything Plain wrote for this day that isn't in the plan now goes, so replans
        // never leave a second breakfast behind.
        // (Never in a test run: a scratch plan doesn't know the real calendar's blocks.)
        if !Self.testRun, let date = Day.date(p.day) {
            let keep = Set(p.blocks.compactMap(\.eventID))
            var swept = 0
            for ev in await events(on: date) where ev.madeByPlain && !keep.contains(ev.id) {
                if let a = accounts.first(where: { $0.source == ev.source }) ?? writeAccount, (try? await a.delete(ev.id)) != nil { swept += 1 }
            }
            if swept > 0 { steps.append("Cleared \(swept) old block\(swept == 1 ? "" : "s") from your calendar") }
        }
        let saved = p
        await MainActor.run {
            self.working = nil
            if Day.key(self.day) == saved.day { self.plan = saved }
            self.pending = nil
            self.checkIn = nil
            let weekday = Day.date(saved.day).map { DateFormatter().weekdaySymbols[Calendar.current.component(.weekday, from: $0) - 1] } ?? "The day"
            if quiet { return }
            // Said from what was saved, never from what was meant.
            let checks = self.planChecks[saved.day] ?? []
            let lines = saved.blocks.filter { $0.state != .removed && $0.end > Date() && $0.kind != .rest }.sorted { $0.start < $1.start }
                .map { "\(Day.time.string(from: $0.start)) \($0.title)" }
            var text = failures.isEmpty ? "\(weekday) is saved:\n" + lines.joined(separator: "\n") : "\(weekday) is mostly saved, but \(failures.count) change\(failures.count == 1 ? "" : "s") didn't reach the calendar: \(failures.first!)"
            if !checks.isEmpty { text += "\n\n" + checks.joined(separator: "\n") }
            self.say(text, steps: steps)
        }
        await refresh()
    }

    // MARK: Plan vs actual

    func reviewToday(now: Date = Date()) async -> DayReview? {
        let key = Day.key(now)
        guard let p = store.load(key), p.isApproved else { return nil }
        let start = Calendar.current.startOfDay(for: now)
        let sessions = (app?.store.sessions ?? []).filter { $0.start >= start && !$0.canceled }
        let tide = (try? await TideAPI.sessions(from: start)) ?? []
        let completed = (try? await things.request("GET", "tasks", query: ["status": "completed", "completed-since": key, "limit": "200"]) as? [[String: Any]]) ?? []
        let doneIDs = Set(completed.compactMap { $0["id"] as? String })
        var r = DayReview(day: key)
        r.sessions = sessions
        r.done = completed.compactMap { $0["title"] as? String }
        r.studyMinutes = tide.filter { Calendar.current.isDate($0.start, inSameDayAs: now) }.reduce(0) { $0 + $1.minutes }
        for b in p.blocks where b.source == .wren && [.work, .focus, .study, .todo].contains(b.kind) {
            r.plannedFocus += b.minutes
            // Study counts what Tide logged in the block too.
            let did = sessions.reduce(0.0) { sum, s in sum + max(0, min(s.end, b.end).timeIntervalSince(max(s.start, b.start))) } / 60
                + (b.kind == .study ? Double(TideSync.studied(start: b.start, end: b.end, sessions: tide)) : 0)
            let ids = [b.thingsID].compactMap { $0 } + (b.items ?? []).map(\.thingsID)
            let finished = b.isDone || (!ids.isEmpty && ids.allSatisfy(doneIDs.contains))
            if !finished && did < Double(b.minutes) * 0.5 && b.end < now { r.slipped.append(b) }
        }
        r.actualFocus = sessions.reduce(0) { $0 + $1.minutes } + r.studyMinutes
        if let usage = app?.appUsage.allSegments(now: now) {
            var byApp: [String: TimeInterval] = [:]
            for s in usage where s.end > start { byApp[s.name, default: 0] += s.end.timeIntervalSince(max(s.start, start)) }
            r.topApps = byApp.sorted { $0.value > $1.value }.prefix(6).map { ($0.key, Int($0.value / 60)) }.filter { $0.1 >= 5 }
        }
        return r
    }

    // MARK: Daily summary note

    /// Writes "where my time and attention went" for `date` into the notes folder.
    @discardableResult
    func writeSummary(for date: Date) async -> URL? {
        let key = Day.key(date)
        let r = await reviewToday(now: date) ?? DayReview(day: key)
        let start = Calendar.current.startOfDay(for: date)
        let sessions = (app?.store.sessions ?? []).filter { $0.start >= start && $0.start < start.addingTimeInterval(86_400) && !$0.canceled }
        var facts = ["Date: \(key)"]
        facts.append("Focus sessions in Plain: " + (sessions.isEmpty ? "none" : sessions.map { "\($0.label) \($0.minutes) min (\(Day.hhmm($0.start)))" }.joined(separator: "; ")))
        facts.append("Study in Tide: \(r.studyMinutes) min")
        facts.append("Apps in front (min): " + (r.topApps.isEmpty ? "not tracked" : r.topApps.map { "\($0.name) \($0.minutes)" }.joined(separator: ", ")))
        facts.append("Finished in Things: " + (r.done.isEmpty ? "nothing" : r.done.joined(separator: "; ")))
        if r.plannedFocus > 0 { facts.append("Planned \(r.plannedFocus) min of focused work, did \(r.actualFocus)") }
        facts.append("Slipped: " + (r.slipped.isEmpty ? "nothing" : r.slipped.map(\.title).joined(separator: "; ")))
        let system = """
        You write the user's end-of-day note: where their time and attention went, what got done, what slipped, \
        and one or two honest observations. Second person, plain and warm, no hype, British spelling. Markdown with \
        these headings: ## Where the time went, ## Done, ## Slipped, ## Noticed. Under 220 words. Use only the facts given.
        """
        var body: String
        if let text = try? await ClaudeCLI.ask(facts.joined(separator: "\n"), system: system, model: settings.model, purpose: "report"), !text.isEmpty {
            body = text
        } else {
            body = "## Where the time went\n" + (r.topApps.map { "- \($0.name): \(Day.duration($0.minutes))" }.joined(separator: "\n"))
            body += "\n\n## Done\n" + (r.done.isEmpty ? "- Nothing ticked off in Things" : r.done.map { "- \($0)" }.joined(separator: "\n"))
            body += "\n\n## Slipped\n" + (r.slipped.isEmpty ? "- Nothing" : r.slipped.map { "- \($0.title)" }.joined(separator: "\n"))
        }
        let df = DateFormatter(); df.dateFormat = "EEEE d MMMM"
        let note = "---\ndate: \(key)\nfocus_minutes: \(r.actualFocus)\nstudy_minutes: \(r.studyMinutes)\n---\n\n# \(df.string(from: date))\n\n\(body)\n"
        let folder = URL(fileURLWithPath: (settings.notesFolder as NSString).expandingTildeInPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("\(key).md")
        do { try note.write(to: url, atomically: true, encoding: .utf8) } catch { return nil }
        if var p = store.load(key) { p.summaryPath = url.path; store.save(p) }
        // Rewritten whenever the check-in opens, but said in the chat once a day.
        await MainActor.run {
            let flag = "noteSaid-\(key)"
            guard !UserDefaults.standard.bool(forKey: flag) else { return }
            UserDefaults.standard.set(true, forKey: flag)
            self.say("Today's note is in \(folder.lastPathComponent).", steps: ["Wrote \(key).md"])
        }
        return url
    }

    // MARK: Reminders while blocks run

    func checkNudge(_ now: Date) {
        let alertsEnabled = UserDefaults.standard.bool(forKey: "plannerProactiveAlerts")
        if !alertsEnabled, nudge != nil { nudge = nil; onNudge?(nil) }
        let key = Day.key(now)
        guard var p = store.load(key), p.isApproved else { if nudge != nil { nudge = nil; onNudge?(nil) }; return }
        let active = p.blocks.firstIndex { b in
            b.source == .wren && ([.work, .focus, .study, .todo].contains(b.kind) || b.kind.isLife)
                && b.start <= now && now < b.end.addingTimeInterval(b.kind.isLife ? -60 : -300) && !b.skipped && !b.isDone && !(b.kind.isLife && b.started)
        }
        guard let i = active else { if nudge != nil { nudge = nil; onNudge?(nil) }; return }
        // Already studying in Tide: the study block has started, no reminder needed.
        if p.blocks[i].kind == .study, app?.tide.studyingNow != nil {
            if !p.blocks[i].started { p.blocks[i].started = true; store.save(p); if key == Day.key(day) { plan = p } }
            if nudge != nil { nudge = nil; onNudge?(nil) }
            return
        }
        if app?.isRunning == true && !p.blocks[i].kind.isLife {
            if !p.blocks[i].started { p.blocks[i].started = true; store.save(p); if key == Day.key(day) { plan = p } }
            if nudge != nil { nudge = nil; onNudge?(nil) }
            return
        }
        // Starts by itself when that's what the user wants.
        if settings.autoStartTimers, p.blocks[i].isFocusable, !p.blocks[i].started, app != nil {
            let b = p.blocks[i]
            startBlock(b)
            let todo = b.nextItem?.title ?? b.title
            let rest = (b.items ?? []).filter { $0.done != true }.dropFirst().prefix(3).map(\.title)
            notify(id: "nudge", title: "Timer on: \(todo)", body: rest.isEmpty ? "Until \(Day.time.string(from: b.end))." : "Then " + rest.joined(separator: ", ") + ".", action: "plain://plan")
            return
        }
        guard alertsEnabled else { return }
        let last = p.blocks[i].nudgedAt ?? .distantPast
        guard now.timeIntervalSince(last) >= Double(settings.nudgeMinutes * 60) else { return }
        p.blocks[i].nudgedAt = now
        store.save(p)
        if key == Day.key(day) { plan = p }
        let b = p.blocks[i]
        nudge = b
        onNudge?(b)
        let again = last != .distantPast
        // A study block's reminder opens Tide on its topic.
        let tide = b.kind == .study ? TideSync.link(b) : nil
        notify(id: "nudge", title: again ? "Still on \(b.title)?" : "\(b.title) starts now",
               body: tide != nil ? "Click to start it in Tide. Until \(Day.time.string(from: b.end))." : checklist(b) ?? b.note ?? "Until \(Day.time.string(from: b.end))",
               action: tide ?? "plain://plan", block: b.isFocusable ? b.id : nil)
        // Away from the Mac: the reminder goes to the phone instead (once per block).
        if !again, AppUsage.secondsIdle() > 300 {
            remoteNotify("\(b.title) starts now, until \(Day.time.string(from: b.end))." + (b.nextItem.map { " First up: \($0.title)." } ?? ""))
        }
    }

    /// Starts a Plain session for the reminder's block (its next unfinished item, if it holds several).
    func startNudged() {
        // Study starts in Tide: it times it, and it's where the topic is.
        if let b = nudge, b.kind == .study, TideSync.link(b) != nil { startInTide(b); return }
        guard let b = nudge, let app else { return }
        let item = b.nextItem
        let left = Int(b.end.timeIntervalSinceNow / 60)
        let minutes = max(10, min(settings.focusMinutes, left))
        let category: Category = b.kind == .study ? .study : .work
        app.start(SessionPlan(title: item?.title ?? b.title, category: category, minutes: minutes, taskID: item?.thingsID ?? b.thingsID))
        markBlock(b.id) { $0.started = true }
        nudge = nil
        onNudge?(nil)
    }

    /// Done with a meal, workout or routine.
    func doneNudged() {
        guard let b = nudge else { return }
        markBlock(b.id) { $0.started = true }
        nudge = nil
        onNudge?(nil)
    }

    /// "Start in Plain" on a block in the day view.
    func startBlock(_ b: PlanBlock) {
        guard let app else { return }
        let item = b.nextItem
        let left = Int(b.end.timeIntervalSince(max(Date(), b.start)) / 60)
        app.start(SessionPlan(title: item?.title ?? b.title, category: b.kind == .study ? .study : .work,
                              minutes: max(10, min(settings.focusMinutes, left)), taskID: item?.thingsID ?? b.thingsID))
        if Calendar.current.isDateInToday(b.start) { markBlock(b.id) { $0.started = true } }
        if nudge?.id == b.id { nudge = nil; onNudge?(nil) }
    }

    /// Opens a study block in Tide, where it belongs (the tutor, the course, the topic), and counts it as started.
    func startInTide(_ b: PlanBlock) {
        guard let l = TideSync.link(b), let url = URL(string: l) else { return }
        NSWorkspace.shared.open(url)
        if Calendar.current.isDateInToday(b.start) { markBlock(b.id) { $0.started = true } }
        if nudge?.id == b.id { nudge = nil; onNudge?(nil) }
    }

    /// From a notification's Start timer, or the menu bar.
    func startBlock(id: String) {
        rebuildAgenda()
        guard let b = agenda.first(where: { $0.id == id }) else { return }
        if b.kind == .study, TideSync.link(b) != nil { startInTide(b) } else { startBlock(b) }
    }

    /// Starts a timer on one to-do inside a block.
    func startItem(_ item: BlockItem, in b: PlanBlock) {
        guard let app else { return }
        let left = Int(b.end.timeIntervalSince(max(Date(), b.start)) / 60)
        app.start(SessionPlan(title: item.title, category: b.kind == .study ? .study : .work,
                              minutes: max(10, min(item.minutes, left > 0 ? left : item.minutes)), taskID: item.thingsID))
        if Calendar.current.isDateInToday(b.start) { markBlock(b.id) { $0.started = true } }
        if nudge?.id == b.id { nudge = nil; onNudge?(nil) }
    }

    /// Ticks a to-do inside a block off (or back on), here and in Things.
    func tickItem(_ item: BlockItem, in b: PlanBlock) {
        setDone(item.thingsID, done: item.done != true, title: item.title)
    }

    /// Ticks a whole block: its own to-do in Things, every to-do inside it, or a meal, workout or
    /// routine marked done here.
    func tickBlock(_ b: PlanBlock) {
        let done = !b.isDone
        if let items = b.items, !items.isEmpty {
            for it in items where (it.done == true) != done { setDone(it.thingsID, done: done, title: it.title) }
        } else if let id = b.thingsID {
            setDone(id, done: done, title: b.title)
        } else {
            markBlock(b.id, on: b.start) { $0.done = done; if done { $0.started = true } }
            rebuildAgenda()
        }
        if done, nudge?.id == b.id { nudge = nil; onNudge?(nil) }
    }

    /// Ticked here and not yet confirmed by Things: a read in the meantime mustn't undo it.
    private var localTicks: [String: Date] = [:]
    /// Snapshots and tests: nothing reaches Things.
    var isPreview = false
    private var lastTickSync = Date.distantPast
    private var lastTickRead: Date?
    private var lastFullTickRead = Date.distantPast
    private var tickSyncing = false

    /// One to-do, done or not, on every plan that holds it (today and the day on screen) and in Things.
    func setDone(_ id: String, done: Bool, title: String? = nil) {
        localTicks[id] = Date()
        applyDone(id, done: done)
        if done { todos.removeAll { $0.id == id } }
        Task {
            do {
                if done { try await things.complete(id) } else { try await things.request("POST", "tasks/\(id)/reopen") }
                await MainActor.run { self.localTicks[id] = Date() }
            } catch {
                await MainActor.run {
                    self.localTicks[id] = nil
                    self.applyDone(id, done: !done)
                    self.problem = "Couldn't \(done ? "tick off" : "reopen") \(title ?? "that to-do") in Things: \(error)"
                }
            }
        }
    }

    /// Writes a to-do's done state into the plans that hold it, without touching Things.
    func applyDone(_ id: String, done: Bool) {
        for key in Set([Day.key(Date()), Day.key(day)]) {
            guard let stored = store.load(key), let changed = TickSync.set(id, done: done, in: stored) else { continue }
            store.save(changed)
            if key == Day.key(day) { plan = changed }
        }
        if var pend = pending, let changed = TickSync.set(id, done: done, in: pend) { pend = changed; pending = pend }
        if var n = nudge, let i = n.items?.firstIndex(where: { $0.thingsID == id }) { n.items?[i].done = done; nudge = n; onNudge?(n) }
        rebuildAgenda()
    }

    /// Reads what's done and open in Things and mirrors it onto today's plan and the day on screen,
    /// so a to-do ticked in Things or on the phone shows as done here within a minute.
    func syncTicks(now: Date = Date()) async {
        guard !isPreview, !tickSyncing else { return }
        tickSyncing = true
        defer { tickSyncing = false }
        // Light most of the time: only what changed since the last read. A full read every ten minutes.
        var completed = Set<String>(), openIDs = Set<String>()
        if let last = lastTickRead, now.timeIntervalSince(last) < 10 * 60, now.timeIntervalSince(lastFullTickRead) < 10 * 60 {
            let stamp = ThingsPayload.iso.string(from: last.addingTimeInterval(-90))
            // Two small reads (open and completed, changed lately); "all" is slow in Things.
            guard let done = try? await things.request("GET", "tasks", query: ["status": "completed", "modified-since": stamp, "limit": "200"]) as? [[String: Any]],
                  let open = try? await things.request("GET", "tasks", query: ["status": "open", "modified-since": stamp, "limit": "200"]) as? [[String: Any]] else { return }
            completed = Set(done.compactMap { $0["id"] as? String })
            openIDs = Set(open.compactMap { $0["id"] as? String })
        } else {
            let since = Day.key(Calendar.current.date(byAdding: .day, value: -1, to: now) ?? now)
            guard let done = try? await things.request("GET", "tasks", query: ["status": "completed", "completed-since": since, "limit": "500"]) as? [[String: Any]],
                  let open = try? await things.request("GET", "tasks", query: ["status": "open", "limit": "1000"]) as? [[String: Any]] else { return }
            completed = Set(done.compactMap { $0["id"] as? String })
            openIDs = Set(open.compactMap { $0["id"] as? String })
            lastFullTickRead = now
        }
        lastTickRead = now
        await MainActor.run {
            self.lastTickSync = now
            // Local ticks older than two minutes have reached Things by now, one way or the other.
            self.localTicks = self.localTicks.filter { now.timeIntervalSince($0.value) < 120 }
            let pendingIDs = Set(self.localTicks.keys)
            var ticked: [String] = []
            for key in Set([Day.key(now), Day.key(self.day)]) {
                guard let stored = self.store.load(key) else { continue }
                let r = TickSync.reconcile(stored, completed: completed, open: openIDs, pending: pendingIDs)
                guard r.changed else { continue }
                self.store.save(r.plan)
                if key == Day.key(self.day) { self.plan = r.plan }
                if key == Day.key(now) { ticked += r.ticked }
            }
            if let pend = self.pending {
                let r = TickSync.reconcile(pend, completed: completed, open: openIDs, pending: pendingIDs)
                if r.changed { self.pending = r.plan }
            }
            self.todos.removeAll { completed.contains($0.id) && !pendingIDs.contains($0.id) }
            if !ticked.isEmpty { ClaudeCLI.log("ticks from Things: \(ticked.joined(separator: "; "))") }
            self.rebuildAgenda()
        }
    }

    // MARK: Acting on a to-do from the left panel

    /// Starts a Plain session on the to-do, which shows in the menu bar.
    func focus(on t: PlannerTodo, minutes: Int) {
        app?.start(SessionPlan(title: t.title, category: t.isStudy ? .study : .work, minutes: minutes, taskID: t.id))
    }

    func complete(_ t: PlannerTodo) {
        setDone(t.id, done: true, title: t.title)
    }

    /// Puts the to-do in the first free stretch of the day shown (from now, if it's today), as a
    /// change to approve.
    func findTime(for t: PlannerTodo) {
        var next = pending ?? plan
        let minutes = t.guessMinutes
        let busy = blocks.filter { $0.state != .removed }
        let lo = max(Day.at(day, dayStart) ?? Day.at(day, 8), Calendar.current.isDateInToday(day) ? roundUp(Date()) : .distantPast)
        let hi = Day.at(day, dayEnd) ?? Day.at(day, 22)
        var s = lo
        while s.addingTimeInterval(Double(minutes * 60)) <= hi {
            let e = s.addingTimeInterval(Double(minutes * 60))
            if !busy.contains(where: { $0.start < e && s < $0.end }) {
                next.blocks.append(PlanBlock(kind: minutes <= 20 ? .todo : t.isStudy ? .study : .focus, title: t.title, start: s, end: e,
                                             note: t.context, thingsID: t.id, busy: minutes > 20, state: .draft))
                next.blocks.sort { $0.start < $1.start }
                next.approvedAt = nil
                pending = next
                say("\(t.title) fits at \(Day.time.string(from: s)). It's dashed on the day until you put it on your calendar.")
                return
            }
            s = s.addingTimeInterval(15 * 60)
        }
        say("There's no free \(Day.duration(minutes)) left on this day for \(t.title). Tell me what to move, or try tomorrow.")
    }

    private func roundUp(_ d: Date) -> Date {
        let m = Calendar.current.component(.minute, from: d)
        return Calendar.current.date(byAdding: .minute, value: (15 - m % 15) % 15 + 5, to: d)!
    }

    func openInThings(_ t: PlannerTodo) {
        if let u = URL(string: "things4:///show?id=\(t.id)") { NSWorkspace.shared.open(u) }
    }

    func openTeams() {
        if let u = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.teams2")
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.teams") {
            NSWorkspace.shared.openApplication(at: u, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func snoozeNudge() { nudge = nil; onNudge?(nil) }

    func skipNudged() {
        guard let b = nudge else { return }
        markBlock(b.id) { $0.skipped = true }
        nudge = nil
        onNudge?(nil)
    }

    /// Shows a saved plan when it's the day on screen (tools edit plans on disk).
    func showSaved(_ p: DayPlan) { if p.day == Day.key(day) { plan = p } }

    func markBlock(_ id: String, on date: Date = Date(), _ change: (inout PlanBlock) -> Void) {
        let key = Day.key(date)
        guard var p = store.load(key), let i = p.blocks.firstIndex(where: { $0.id == id }) else { return }
        change(&p.blocks[i])
        store.save(p)
        if key == Day.key(day) { plan = p }
    }


    // MARK: Today, for the menu bar

    /// Today's blocks and events (not removed, no rests), kept fresh for the menu bar and the reminders.
    @Published private(set) var agenda: [PlanBlock] = []
    private var todayEvents: [CalendarEvent] = []

    func rebuildAgenda(_ now: Date = Date()) {
        let key = Day.key(now)
        let viewing = Day.key(day) == key
        let base = store.load(key) ?? (viewing ? plan : DayPlan(day: key))
        let list = merged(base, viewing ? events : todayEvents).filter { $0.state != .removed && $0.kind != .rest && !$0.skipped }
        if list != agenda { agenda = list }
    }

    /// What's on now: work you'd focus on first, then any event.
    func current(_ now: Date = Date()) -> PlanBlock? {
        let on = agenda.filter { $0.start <= now && now < $0.end }
        let open = on.filter { !$0.isDone }
        return open.first(where: \.isFocusable) ?? open.first(where: { !$0.kind.isLife }) ?? open.first ?? on.first
    }

    func upcoming(_ now: Date = Date()) -> PlanBlock? { agenda.first { $0.start > now } }

    /// "Reply to Veronica · 35m" while a block runs, "Risk AC in 12m" before the next one.
    func menuBarLine(_ now: Date = Date()) -> String? {
        guard settings.menuBarAgenda else { return nil }
        func short(_ t: String) -> String { t.count > 24 ? String(t.prefix(23)).trimmingCharacters(in: .whitespaces) + "…" : t }
        if let b = current(now) {
            let left = Int(ceil(b.end.timeIntervalSince(now) / 60))
            return "\(short(b.nextItem?.title ?? b.title)) · \(Day.duration(left))"
        }
        if let n = upcoming(now) {
            let m = Int(ceil(n.start.timeIntervalSince(now) / 60))
            if m <= 90 { return "\(short(n.title)) in \(Day.duration(m))" }
        }
        return nil
    }

    /// The to-dos in a block, as a short list for a notification.
    func checklist(_ b: PlanBlock) -> String? {
        let open = (b.items ?? []).filter { $0.done != true }
        guard !open.isEmpty else { return nil }
        if open.count == 1 { return open[0].title }
        return open.prefix(4).enumerated().map { "\($0.offset + 1). \($0.element.title)" }.joined(separator: "\n")
    }

    private var headsUpSent: Set<String> = []
    private var headsUpDay = ""

    /// A few minutes before each block: what it is and, for work, what to do in it, with Start timer.
    private func checkHeadsUp(_ now: Date) {
        let lead = Double(settings.headsUpMinutes * 60)
        guard lead > 0 else { return }
        if headsUpDay != Day.key(now) { headsUpDay = Day.key(now); headsUpSent = Set(UserDefaults.standard.stringArray(forKey: "headsUp-\(headsUpDay)") ?? []) }
        for b in agenda where b.start > now && b.start.timeIntervalSince(now) <= lead && !headsUpSent.contains(b.id) && !b.started && !b.isDone {
            headsUpSent.insert(b.id)
            UserDefaults.standard.set(Array(headsUpSent), forKey: "headsUp-\(headsUpDay)")
            let m = max(1, Int(ceil(b.start.timeIntervalSince(now) / 60)))
            let place = b.note.flatMap { $0.isEmpty ? nil : $0 }
            let body = b.isFocusable
                ? (checklist(b).map { "The plan:\n\($0)" } ?? "Until \(Day.time.string(from: b.end)).")
                : [Day.range(b.start, b.end), place].compactMap { $0 }.joined(separator: ", ")
            notify(id: "headsup", title: "In \(m) min: \(b.title)", body: body, action: "plain://plan", block: b.isFocusable ? b.id : nil)
        }
    }

    // MARK: Autopilot

    /// Plans tomorrow on its own in the evening (and today in the morning, if nothing was planned),
    /// from the calendar, the to-dos and how this weekday usually goes.
    private func autopilot(_ now: Date) {
        guard settings.autoPlan != "off", checkIn == nil, !autoPlanning else { return }
        let cal = Calendar.current
        var target: Date?
        // Plans at the earlier of its own time and the evening check-in, so moving one moves both.
        let times = [settings.autoPlanTime, settings.checkInTime].compactMap { Day.at(now, $0) }
        if settings.checkInTonight(now), let at = times.min(), now >= at, now < Day.at(now, 23, 59) {
            target = Day.tomorrow(after: now)
        } else if let wake = Day.at(now, profile.isEmpty ? settings.dayStart : profile.wake), now >= wake, cal.component(.hour, from: now) < 13,
                  (2...6).contains(cal.component(.weekday, from: now)) || settings.checkInDays == "every" {
            target = cal.startOfDay(for: now)
        }
        guard let target else { return }
        let key = Day.key(target)
        guard store.load(key)?.isApproved != true, autoDraft?.day != key else { return }
        // One go per day, and again after half an hour if it failed.
        if let last = autoTried[key], now.timeIntervalSince(last) < 30 * 60 { return }
        autoTried[key] = now
        // Plan with them, not for them: Wren looks at the day and asks its check-in questions first.
        Task { await startPlanning(target) }
    }

    /// A saved day missing a class it should have (an older bug could take them off) gets them back, with
    /// travel, and says so.
    func repairClasses() async {
        for offset in 0...1 {
            guard let date = Calendar.current.date(byAdding: .day, value: offset, to: Calendar.current.startOfDay(for: Date())),
                  var p = store.load(Day.key(date)), p.isApproved else { continue }
            func sig(_ d: DayPlan) -> [String] { d.blocks.filter { $0.state != .removed }.map { "\($0.title)@\($0.start.timeIntervalSince1970)-\($0.end.timeIntervalSince1970)" }.sorted() }
            let before = sig(p)
            var notes = PlanCheck.lockClasses(&p, on: date)
            // And the referee, so a day saved before it existed is made whole too.
            let bed = Day.at(date, profile.bed) ?? Day.at(date, 22)
            let windStart = profile.windDown.isEmpty ? bed : bed.addingTimeInterval(-Double(profile.windDownMinutes) * 60)
            notes += PlanCheck.settle(&p, wake: Day.at(date, profile.wake) ?? Day.at(date, 7), windDown: windStart, now: Date())
            guard sig(p) != before else { continue }
            await approve(p, quiet: true)
            let changes = notes.filter { !$0.hasPrefix("✗") }
            await MainActor.run {
                self.say("I tidied \(Day.dayLabel(date)) so nothing clashes with your classes or runs outside your day:\n" + changes.map { "• " + $0 }.joined(separator: "\n") + "\nAnything that clashed has moved off; tell me if you want it somewhere else.")
            }
        }
    }

    /// Wren opens planning a day in the chat: it reads everything and asks what it can't know (projects to push,
    /// the gym, plans, meals). Nothing is saved until they answer.
    func startPlanning(_ target: Date) async {
        let now = Date()
        let viewed = Calendar.current.startOfDay(for: now)
        let label = Calendar.current.isDateInToday(target) ? "today" : Calendar.current.isDateInTomorrow(target) ? "tomorrow" : Day.dayLabel(target)
        var prompt = await MainActor.run { self.chatPrompt(now: now, viewed: viewed) }
        prompt += "\n\nNo new message from the user. It's time to plan \(label) (\(Day.key(target))) WITH them. Call look_at_day for that day, "
            + "then open with one short line on the shape of the day (classes, anything fixed) and ask your check-in questions with \"ask\" "
            + "(which projects or tasks to move forward, the gym or training, plans you can't know, meals) that their earlier answers don't already settle. "
            + "If those answers already cover this day, don't ask: plan it with place_day and say what you used. Otherwise don't save anything yet."
        await MainActor.run { self.working = "Getting ready to plan \(label)" }
        do {
            let (a, steps) = try await agentTurn(prompt)
            await MainActor.run {
                self.working = nil
                self.apply(a, viewed: viewed, now: now, toolSteps: steps)
                self.notify(id: "plan-\(Day.key(target))", title: "Planning \(label)", body: a.reply, action: "plain://wren")
                if AppUsage.secondsIdle() > 300 { self.remoteNotify(a.reply + (a.ask.map { "\n\n" + $0.map(\.asText).joined(separator: "\n\n") } ?? "")) }
            }
        } catch {
            await MainActor.run { self.working = nil }
            ClaudeCLI.log("start planning failed: \(error)")
        }
    }

    private var autoTried: [String: Date] = [:]
    @Published private(set) var autoPlanning = false
    /// A plan made on its own, waiting for a look (when autopilot drafts rather than adds).
    @Published private(set) var autoDraft: DayPlan? = JSONFiles.load(DayPlan.self, from: PlainPaths.file("autodraft.json"))

    /// How this weekday has gone over the last six weeks, for Claude and for the default windows.
    func weekdayPattern(for target: Date) -> String {
        let cal = Calendar.current
        let name = DateFormatter().weekdaySymbols[cal.component(.weekday, from: target) - 1]
        var lines: [String] = []
        for w in 1...6 {
            guard let d = cal.date(byAdding: .day, value: -7 * w, to: target), let p = store.load(Day.key(d)), p.isApproved else { continue }
            let mine = p.blocks.filter { $0.source == .wren && $0.state != .removed }
            guard !mine.isEmpty else { continue }
            let kinds = Dictionary(grouping: mine, by: \.kind).map { k, bs in "\(k.label.lowercased()) " + bs.map { "\(Day.hhmm($0.start))–\(Day.hhmm($0.end))" }.joined(separator: ", ") }
            let started = mine.filter(\.isFocusable).filter(\.started).count, focus = mine.filter(\.isFocusable).count
            lines.append("- \(Day.key(d)): " + kinds.sorted().joined(separator: "; ") + (focus > 0 ? " (started \(started) of \(focus) work blocks)" : ""))
        }
        return lines.isEmpty ? "" : "How recent \(name)s went:\n" + lines.joined(separator: "\n")
    }

    func autoPlanDay(_ target: Date, note: String? = nil, quiet: Bool = false, rules: [PlanRequirement] = []) async {
        await MainActor.run { self.autoPlanning = true; if !rules.isEmpty { self.planRules[Day.key(target)] = rules } }
        let evs = await events(on: target)
        let tasks = await loadTodos() ?? todos
        let isToday = Calendar.current.isDateInToday(target)
        var a = CheckInAnswers()
        a.windows = usualWindows(before: target)
        a.wrenDecides = a.windows.isEmpty
        let pattern = weekdayPattern(for: target)
        a.note = "No check-in: plan this day on your own, the way this weekday usually goes, around the calendar. "
            + "Keep urgent and important to-dos first. " + (pattern.isEmpty ? "" : "\n" + pattern)
            + (note.map { "\nWhat the user just asked for this day, which comes first: \($0)" } ?? "")
            + (rules.isEmpty ? "" : "\nMust have, exactly as asked (these are checked): " + rules.map(\.label).joined(separator: "; "))
            + "\nDon't repeat a meal or block that's already done or under way today. Don't leave a gap over 30 minutes in the working day unless asked."
        await MainActor.run { self.todos = tasks; self.targetEvents = evs }
        let studyAvg = (try? await TideAPI.summary(days: 14))?.totals.averagePerStudyDay
        var result: DayPlan
        do {
            result = try await draftWithClaude(target: target, answers: a, events: evs, studyAvg: studyAvg, review: nil)
        } catch {
            result = LocalScheduler(settings: settings, routines: routines, profile: profile).plan(day: target, answers: a, events: evs.map(fixedBlock), todos: rankTodos(tasks, on: target), studyAvg: studyAvg)
        }
        result.answers = a
        let weekday = isToday ? "Today" : DateFormatter().weekdaySymbols[Calendar.current.component(.weekday, from: target) - 1]
        let mine = result.blocks.filter { !$0.isFixed && $0.state != .removed }
        let work = mine.filter(\.isFocusable)
        let todosPlaced = Set(mine.flatMap { ($0.items ?? []).map(\.thingsID) + [$0.thingsID].compactMap { $0 } }).count
        let first = work.first.map { "First: \($0.nextItem?.title ?? $0.title) at \(Day.time.string(from: $0.start))." } ?? ""
        if quiet {
            // Asked for through a tool: put it in place and let the tool report it.
            await approve(result, quiet: true)
            await MainActor.run { self.autoPlanning = false }
        } else if settings.autoPlan == "auto" {
            await approve(result)
            await MainActor.run {
                self.autoPlanning = false
                let blocksLine = "\(work.count) work and study block\(work.count == 1 ? "" : "s"), \(todosPlaced) to-do\(todosPlaced == 1 ? "" : "s") placed"
                let missed = result.didntFit.map { " No room for \($0.joined(separator: ", "))." } ?? ""
                // Asked for in the chat: it's their plan, not one made behind their back.
                self.say(note != nil
                    ? "Here's \(isToday ? "today" : weekday), planned from what you said: \(blocksLine). \(first)\(missed) Tell me if anything should move."
                    : "I planned \(isToday ? "today" : weekday) on my own: \(blocksLine), around \(evs.count) event\(evs.count == 1 ? "" : "s"). \(first)\(missed) Tell me if anything should move.")
                self.notify(id: "auto", title: "\(weekday) is planned", body: "\(work.count) work and study blocks, \(todosPlaced) to-dos. \(first) Tap to look or adjust.", action: isToday ? "plain://plan" : "plain://plan?day=tomorrow")
                self.remoteNotify("\(weekday) is planned. " + self.summaryForText(of: target))
            }
        } else {
            JSONFiles.save(result, to: PlainPaths.file("autodraft.json"))
            await MainActor.run {
                self.autoDraft = result
                self.autoPlanning = false
                self.notify(id: "auto", title: "\(weekday) is drafted", body: "\(work.count) work and study blocks, \(todosPlaced) to-dos. \(first) Tap to look it over and approve.", action: "plain://plan?draft=1")
            }
        }
    }

    /// Opens the autopilot's draft in the review sheet, ready to approve or adjust.
    func reviewAutoDraft() {
        guard let d = autoDraft, let target = Day.date(d.day) else { return }
        var c = CheckIn(target: target, phase: .ready, questions: [])
        c.draft = d
        checkIn = c
        autoDraft = nil
        try? FileManager.default.removeItem(at: PlainPaths.file("autodraft.json"))
    }

    // MARK: Away from the Mac

    /// Sends a line to the phone, over Telegram or iMessage, whichever is on.
    func remoteNotify(_ text: String) {
        guard UserDefaults.standard.bool(forKey: "plannerProactiveAlerts") else { return }
        if telegram.isConnected { telegram.send(text) } else if imessage.enabled { imessage.reply(text) }
    }

    /// A text from the phone: quick answers for today, tomorrow and next, yes and no for a pending change,
    /// anything else goes to Wren in the chat. `reply` sends the answer back.
    func handleRemote(_ text: String, via: String, reply: @escaping (String) -> Void) {
        let lower = text.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces))
        switch lower {
        case "today", "what's today", "whats today", "plan", "my day", "/today":
            reply(summaryForText(of: Date()))
        case "tomorrow", "/tomorrow":
            reply(summaryForText(of: Day.tomorrow()))
        case "next", "what's next", "whats next", "now", "/next":
            reply(nextForText())
        case "yes", "yep", "do it", "apply", "ok", "okay", "go ahead":
            if pending != nil { applyPending(); reply("Done. It's on your calendar.") } else { forwardRemote(text, via: via, reply: reply) }
        case "no", "discard", "cancel":
            if pending != nil { discardPending(); reply("Dropped that change.") } else { forwardRemote(text, via: via, reply: reply) }
        case "allow", "approve", "allow it", "deny", "don't", "dont":
            let ok = !lower.hasPrefix("d")
            if let r = Harness.shared.decideLatest(allow: ok) { reply(r) } else { forwardRemote(text, via: via, reply: reply) }
        case "mail", "inbox", "email", "emails":
            reply(mailForText())
        case "send", "send it", "yes send", "send now":
            sendOffered(reply: reply)
        case "help", "?", "/help", "/start":
            reply("Text me anything about your day: \"a friend's over at 6\", \"block 2 to 4 for work\", \"reply to Kenny saying Thursday works\". Or: today, tomorrow, next, mail. Reply yes to apply a change, send to send a drafted email.")
        default:
            forwardRemote(text, via: via, reply: reply)
        }
    }

    private func forwardRemote(_ text: String, via: String, reply: @escaping (String) -> Void) {
        onRemoteReply = { [weak self] message in
            guard let self else { return }
            var t = message.text
            if self.pending != nil { t += "\n\n" + self.pendingSummaryForText() + "\nReply yes to put it on your calendar." }
            reply(t)
        }
        send(text, via: via)
    }

    // MARK: Talking to Wren

    func say(_ text: String, steps: [String] = [], timetable: [TimetableClass]? = nil) {
        post(WrenMessage(role: .wren, text: text, steps: steps, timetable: timetable))
    }

    /// Adds a message to the open chat, reads it aloud when the agent speaks, and saves.
    func post(_ m: WrenMessage) {
        messages.append(m)
        saveThread()
        if m.role == .wren, identity.speaks, m.via == nil { Speaker.shared.say(m.text, voice: identity.voice) }
    }

    /// Changes a message in the open chat (an email sent, a tidy done).
    func updateMessage(_ id: UUID, _ change: (inout WrenMessage) -> Void) {
        guard let i = messages.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[i])
        saveThread()
    }

    /// Saves the open chat, and names it once it has a question and an answer.
    func saveThread() {
        guard !messages.isEmpty else { return }
        var c = chats.first { $0.id == chatID } ?? WrenChat(id: chatID)
        c.messages = Array(messages.suffix(400))
        c.updatedAt = Date()
        chatStore.save(c)
        chats.removeAll { $0.id == c.id }
        chats.insert(c, at: 0)
        if c.title == nil, messages.contains(where: { $0.role == .me }), messages.contains(where: { $0.role == .wren }) { nameChat(c) }
    }

    func setTodos(_ list: [PlannerTodo]) { todos = list }

    // MARK: Chats

    private func loadChats() {
        chats = chatStore.all()
        // The single thread from before chats becomes the first chat.
        let old = PlainPaths.file("wren-thread.json")
        if chats.isEmpty, let ms = JSONFiles.load([WrenMessage].self, from: old), !ms.isEmpty {
            let c = WrenChat(title: "Getting started", createdAt: ms.first!.at, updatedAt: ms.last!.at, messages: ms)
            chatStore.save(c)
            chats = [c]
            try? FileManager.default.removeItem(at: old)
        }
        let saved = UserDefaults.standard.string(forKey: "wrenChat")
        let open = chats.first { $0.id == saved } ?? chats.first
        chatID = open?.id ?? UUID().uuidString
        messages = open?.messages ?? []
    }

    /// A fresh conversation. The one before stays in the history.
    func newChat() {
        guard !messages.isEmpty else { return }
        chatID = UUID().uuidString
        messages = []
        pending = nil
        UserDefaults.standard.set(chatID, forKey: "wrenChat")
    }

    func openChat(_ id: String) {
        guard let c = chats.first(where: { $0.id == id }) else { return }
        chatID = id
        messages = c.messages
        UserDefaults.standard.set(id, forKey: "wrenChat")
    }

    func renameChat(_ id: String, _ title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let i = chats.firstIndex(where: { $0.id == id }), !t.isEmpty else { return }
        chats[i].title = t
        chatStore.save(chats[i])
    }

    func pinChat(_ id: String) {
        guard let i = chats.firstIndex(where: { $0.id == id }) else { return }
        chats[i].pinned.toggle()
        chatStore.save(chats[i])
    }

    func deleteChat(_ id: String) {
        chatStore.delete(id)
        chats.removeAll { $0.id == id }
        if id == chatID {
            if let next = chats.first { openChat(next.id) } else { chatID = UUID().uuidString; messages = [] }
        }
    }

    /// Two to six words from Claude (Haiku, on the Claude plan); the first words of the question until then.
    private func nameChat(_ c: WrenChat) {
        guard !titling.contains(c.id), Bundle.main.bundleIdentifier != nil else { return }
        titling.insert(c.id)
        let convo = c.messages.prefix(4).map { "\($0.role == .me ? "User" : "\(identity.displayName)"): \($0.text.prefix(400))" }.joined(separator: "\n")
        Task {
            let raw = try? await ClaudeCLI.ask(convo, system: "Name this conversation in two to six words, like a chat title. Answer with the title only: no quotes, no full stop.", model: "haiku", timeout: 60, purpose: "title")
            let title = raw?.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"'.")) ?? ""
            await MainActor.run {
                self.titling.remove(c.id)
                guard !title.isEmpty, title.count < 60 else { return }
                self.renameChat(c.id, title)
            }
        }
    }

    struct ChatAnswer: Decodable {
        struct Class: Decodable { var weekday: Int; var start: String; var end: String; var title: String; var room: String? }
        struct NewRoutine: Decodable { var title: String; var minutes: Int; var when: String?; var days: [Int]? }
        var reply: String
        var timetable: [Class]?
        var until: String?
        var routine: NewRoutine?
        var blocks: [DraftAnswer.Block]?
        var skip: [String]?
        var remember: [String]?
        var profile: WrenProfile.Update?
        var email: Email?
        var mailReply: MailReply?
        var tidy: String?
        var handoff: String?
        var planDay: String?
        var event: NewEvent?
        var bedtime: String?
        /// Questions for the user, answered with a tap; nothing is saved until they answer.
        var ask: [WrenQuestion]?
        /// A few short lines on how Wren decided, shown under "Why".
        var why: String?
        /// Wren said nothing (a check-back with nothing to say).
        var silent = false
        /// A WhatsApp message to draft: {to: a name or number, text}.
        var whatsapp: WA?
        struct WA: Decodable { var to: String; var text: String }
        /// A Teams reply drafted from the user's work.
        var teamsReply: TR?
        struct TR: Decodable { var to: String; var text: String; var question: String? }
        struct NewEvent: Decodable { var title: String; var day: String; var start: String; var end: String?; var notes: String?; var busy: Bool? }
        struct Email: Decodable { var to: [String]; var subject: String; var body: String; var from: String? }
        struct MailReply: Decodable { var id: String; var text: String }

        enum K: String, CodingKey { case reply, timetable, until, routine, blocks, skip, remember, profile, email, mailReply, tidy, handoff, planDay, event, bedtime, ask, questions, why, thinking, whatsapp, teamsReply }

        /// Forgiving: a field Claude shaped differently ("remember" as one sentence, a bad block) is taken as
        /// it can be or left out, instead of losing the whole answer.
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: K.self)
            func strings(_ k: K) -> [String]? {
                if let a = try? c.decode([String].self, forKey: k) { return a }
                if let one = try? c.decode(String.self, forKey: k), !one.isEmpty { return [one] }
                return nil
            }
            func list<T: Decodable>(_ k: K, _ t: T.Type) -> [T]? {
                guard let items = try? c.decode([Lenient<T>].self, forKey: k) else { return (try? c.decode(T.self, forKey: k)).map { [$0] } }
                let ok = items.compactMap(\.value)
                return ok.isEmpty ? nil : ok
            }
            reply = (try? c.decode(String.self, forKey: .reply)) ?? ""
            timetable = list(.timetable, Class.self)
            until = try? c.decode(String.self, forKey: .until)
            routine = try? c.decode(NewRoutine.self, forKey: .routine)
            blocks = list(.blocks, DraftAnswer.Block.self)
            skip = strings(.skip)
            remember = strings(.remember)
            profile = try? c.decode(WrenProfile.Update.self, forKey: .profile)
            if var e = try? c.decode(Email.self, forKey: .email) { e.to = e.to.filter { !$0.isEmpty }; email = e }
            else if let e = try? c.decode(EmailOne.self, forKey: .email) { email = Email(to: [e.to], subject: e.subject, body: e.body, from: e.from) }
            mailReply = try? c.decode(MailReply.self, forKey: .mailReply)
            tidy = try? c.decode(String.self, forKey: .tidy)
            handoff = try? c.decode(String.self, forKey: .handoff)
            planDay = try? c.decode(String.self, forKey: .planDay)
            event = try? c.decode(NewEvent.self, forKey: .event)
            bedtime = try? c.decode(String.self, forKey: .bedtime)
            ask = list(.ask, WrenQuestion.self) ?? list(.questions, WrenQuestion.self)
            if let w = strings(.why) ?? strings(.thinking) { why = w.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines); if why!.isEmpty { why = nil } }
            whatsapp = try? c.decode(WA.self, forKey: .whatsapp)
            teamsReply = try? c.decode(TR.self, forKey: .teamsReply)
            silent = reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if ask != nil && reply.isEmpty { reply = "A couple of things first:" }
            if reply.isEmpty && blocks == nil && handoff == nil && email == nil && event == nil { reply = "Done." }
        }
        private struct EmailOne: Decodable { var to: String; var subject: String; var body: String; var from: String? }
    }

    /// One element of a list that may fail to decode on its own, without failing the list.
    struct Lenient<T: Decodable>: Decodable {
        let value: T?
        init(from d: Decoder) throws { value = try? T(from: d) }
    }

    static let chatSystem = """
    You are Wren, the planning agent in Plain. You talk with the user about their day and change their plan \
    when they ask. Today is given with the current time, the day's plan, the calendar and their to-dos.
    - If they paste a class timetable, return it as "timetable" (weekday 1=Sunday … 7=Saturday, 24-hour times) \
      and "until" (YYYY-MM-DD, the end of term if they say it, else 14 weeks from today). Don't change the plan.
    - If they want something regular in their days (reading a novel, the gym), return "routine" \
      {title, minutes, when: morning|afternoon|evening|any, days: [weekday numbers] or []}.
    - To put an event on their calendar, move one or remove one, use the add_event, move_event and delete_event \
      tools; never hand calendar work off.
    - If they want bedtime mode off tonight (work to do, a late night), return "bedtime": "skip"; to turn it back on \
      tonight, "bedtime": "on". It's back on by itself tomorrow.
    - Planning is thinking, not guessing. When they ask you to plan a day, or to fix or rework one ("plan \
      tomorrow", "I need 1.5h prep before the demo", "fill the free hour"):
      1. Call look_at_day first: calendar, classes from their class chat, Tide study, to-dos, work waiting, food, \
         sleep and how the last days went. Don't plan from memory.
      2. Think it through: what's fixed (classes are locked in for you, with travel time, by Plain; meetings; meals), \
         what's actually due, what Tide says needs study, and energy. Only "To-dos for this day" are candidates. Long-running \
         projects are never "done" in a day: if they want to push one, it gets a time-boxed session on a named next step \
         ("Job site: 90 min on the sign-up flow"). Writing ideas and someday items are never planned unless they ask.
      3. Check in BEFORE laying out a new day, like a good assistant: one "ask" with 2-4 short questions, each with \
         options and your pick marked "recommended". Always cover: which projects or tasks to move forward (multi \
         select from the real candidates and projects), anything fixed you don't know (gym or training, plans, a class \
         they might skip), and meals if it matters (cook or buy). Save nothing in that turn. Skip the check-in only \
         when this conversation already answered it, or they said "you decide" or "just plan it" (then choose and say \
         what you chose). Never ask what a tool can tell you.
      4. Lay the day out with place_day: say WHAT should happen and let Plain do the clock. One item per thing: \
         title (the real task, study by course and topic, a project as a time-boxed session on a named next step), \
         kind, minutes, a loose window (morning, midday, afternoon, evening), a deadline if it has one, splittable \
         for long study or project work, priority, and the day's meals (from what they have, with a window). Use \
         "at" only for something truly fixed at a time. Plain adds the calendar, classes, the morning routine and the \
         wind-down, keeps what's started or done, places the rest with breaks, and tells you what didn't fit. Use \
         set_day only to restore an exact layout the user dictated. For one change, use move_block or remove_block.
      5. Answer ONLY from what the tool says was saved, including any ✗ or free time: the day in a few lines. Put \
         2-4 short lines in "why": the calls you made and the reason for each ("Organic chem first: lowest recall \
         in Tide and the quiz is Thursday"). Never describe a plan you didn't see saved.
      School: the user is a final-year student. look_at_day's School section gives the exam countdown, the \
         day's timetable and a study split by course (more as exams near; risky, neglected courses first). Use it: \
         name every study block with its course code and what to do ("ECN 451: timed past questions"), give it \
         their best hours. NEVER add class blocks or "Head to" blocks yourself: Plain puts each class on the plan from \
         the timetable, with travel. Plan around them. And \
         their best hours, guard it harder as exams near, and don't plan over a class (some need them early: \
         attendance rules are in the notes). For course details read school or school_file; record exam dates \
         and changes with set_course. When they say they're not going to a class ("skipping 455 Thursday", \
         "I never go to the 457 Zoom"), call skip_class and plan over that time; mention an attendance rule once.
      Done already? look_at_day lists "Signs of work already done" (Claude Code, git, terminal, pages, files). If a \
         to-do looks finished, don't plan it: ask once with "ask" ("Looks like you finished the engagement dashboard \
         in Claude Code yesterday. Tick it off?" options: Done / Still going / Not this one). If it's partly done, plan \
         only what's left and say so. Never remind them of work they've clearly done; check worked_on first.
      Rituals: when they want something done regularly, or ask for the same thing a second time ("check the \
         class chat every morning"), make it a ritual with create_ritual and confirm it as one sentence ("Every \
         weekday at 7:30 I'll read the class chat and fix today's plan").
      6. Set 1-3 check_back moments where the day can go wrong (before a meal you planned to cook, the end of \
         the main study block, mid-afternoon) so you can come back, see what happened and adjust.
      Still save routines and profile facts they gave.
    - If something came up (a friend is over, they're going out, a meeting appeared) or they ask to move things \
      on the viewed day, \
      return "blocks": the full new set of Wren's blocks for the rest of the viewed day from now on (same shape as \
      planning: kind, title, start, end, note, thingsId, busy, items). Add a "personal" block for the new thing. \
      Move displaced work later, or leave it out and say it goes to tomorrow.
    - If they tell you a lasting fact about how they work, return it in "remember".
    - "reply" is one to three short sentences to the user, plain and direct.
    - When they tell you about their sleep, routines, food, cooking or training, return "profile" with only \
      what they said: {wake, bed ("HH:MM"), morning: [{title, minutes}], windDown: [{title, minutes}], \
      windDownMinutes, pantry: [foods], dishes: [{name, minutes, notes}], cookingSkill, mealsPerDay, snacks, \
      maxGapHours, eatingGoal, training: {kind, minutes, days: [weekday numbers], when}, pantryRemove: [foods they've \
      run out of], noTraining: true when they say they don't train or go to the gym}. Do this the moment they say it, \
      also inside a check-in answer ("I have canned fish" adds it to pantry; "no fish at home" removes it), so the \
      planner never contradicts them later.
    - While setting up their profile ("Still to learn" is given), end your reply with one short, friendly \
      question about the next missing thing, so it feels like a conversation, not a form.
    - Their email waiting on them (work and personal) is listed under "Mail waiting", with ids. To reply to one, return \
      "mailReply": {"id", "text"}: the whole reply, in their voice, signed with their first name if you know it.
    - To email or follow up with someone, return "email": {"to": [names or addresses], "subject", "body", \
      "from": "work" or "personal"}. Work matters go from work; friends, family and their own life from personal.
    - Web tasks (registering courses, a form, checking a portal, booking): use the user's own browser with browser_open, \
      browser_read and browser_do; they're already signed in there. Read before you act, go step by step, and before any \
      click that submits, pays, registers or sends, ask them with "ask" and only then pass confirmed=true. If a page \
      needs a login or a code, ask them to do that part.
    - To answer someone on Teams (they asked the user something), return "teamsReply": {"to", "question", "text"}; \
      it's shown with one-click Send. Find the answer in the user's own work first (search_code_sessions, worked_on).
    - People: "Mom", "my manager" and the like are in the People list; use who_is to find them before messaging.
    - To message someone on WhatsApp, return "whatsapp": {"to": their name as in WhatsApp (or a number), "text": the \
      message in their voice}. It's shown with a Send button; say it's ready to send, never that it's sent.
    - Nothing is sent until they press Send or text "send", so say it's drafted, never that it's sent.
    - To tidy or clean up a folder on their Mac (Downloads, Desktop, Documents), return "tidy": the folder. \
      You'll look through it next; nothing moves until they approve.
    - For anything else to do on their Mac or the web (find what's taking up space, look for a file, play music, \
      open things, research something, check settings), return "handoff": a clear, complete instruction. Your hands \
      (a bot with the terminal, the web and the screen; not for calendar, mail or to-dos, which you do yourself) do it in the background and the answer comes back here. \
      Reading and looking run straight away; deleting, moving, installing or sending always ask them first. \
      In "reply" say you're on it, in a few words.
    - Be proactive like a good assistant: notice what they haven't asked about (a deadline tomorrow with no time \
      for it, no lunch planned, a class moved in the chat) and say it in one line, with what you'd do.
    Answer with JSON only: {"reply","why","ask","whatsapp","actions","timetable","until","routine","blocks","skip","remember","profile","email","mailReply","tidy","handoff","bedtime"} (omit what you don't use).
    """

    private var remoteVia: String?

    func send(_ text: String, via: String? = nil) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        if via == nil { onRemoteReply = nil }
        remoteVia = via
        messages.append(WrenMessage(role: .me, text: t, via: via))
        saveThread()
        working = "Thinking"
        Task { await reply(to: t) }
    }

    /// The owner's own message: a private topic is let through only when they name it themselves.
    func reply(to text: String) async {
        await PrivateTopics.$allowed.withValue(PrivateTopics.matches(text)) { await replyTurn(to: text) }
    }

    private func replyTurn(to text: String) async {
        let now = Date()
        let viewed = day
        let prompt = chatPrompt(now: now, viewed: viewed)
        do {
            let (answer, steps) = try await agentTurn(prompt)
            await MainActor.run { self.apply(answer, viewed: viewed, now: now, toolSteps: steps) }
        } catch let e as TurnFailure {
            ClaudeCLI.log("chat reply failed: \(e.error)")
            await MainActor.run {
                self.working = nil
                self.say(Self.plainError(e.error) + (e.steps.isEmpty ? "" : " What did happen: " + e.steps.joined(separator: "; ") + "."), steps: e.steps)
                if let m = self.messages.last { self.onRemoteReply?(m) }
                self.onRemoteReply = nil
            }
        } catch {}
    }

    /// What Wren reads each turn: the time, the day, its blocks, mail, recent days and the conversation.
    func chatPrompt(now: Date, viewed: Date) -> String {
        var prompt = "Now: \(Day.key(now)) \(Day.hhmm(now)). Viewing: \(Day.key(viewed)).\n"
        prompt += context(target: viewed, events: events, studyAvg: nil)
        let mine = (pending ?? plan).blocks.filter { !$0.isFixed }
        prompt += "\n\nWren's blocks on the viewed day:\n" + (mine.isEmpty ? "(none)" : mine.map { "- \(Day.hhmm($0.start))–\(Day.hhmm($0.end)) [\($0.kind.rawValue)] \($0.title)\($0.isDone ? " ✓done" : "")" }.joined(separator: "\n"))
        prompt += mailContext()
        let days = MacJournal.context(days: 3)
        if !days.isEmpty { prompt += "\n\n" + days }
        if settingUp { prompt += "\n\nSetting up the profile. Still to learn: " + (profile.missing.isEmpty ? "nothing; wrap up and say what you'll do with it." : profile.missing.joined(separator: "; ")) }
        let waiting = CheckBacks.pending.prefix(6)
        if !waiting.isEmpty { prompt += "\n\nCheck-backs you've set: " + waiting.map { "\(Day.dayLabel($0.at)) \(Day.hhmm($0.at)) \($0.note)" }.joined(separator: "; ") }
        prompt += AnswerLog.context(now: now)
        prompt += "\n\nConversation so far:\n" + messages.suffix(16).map { m in
            var line = "\(m.role == .me ? "User" : "\(identity.displayName)"): \(m.text)"
            if let qs = m.questions { line += "\n  (you asked: " + qs.map(\.asText).joined(separator: " | ") + ")" }
            return line
        }.joined(separator: "\n")
        return prompt
    }

    struct TurnFailure: Error { var error: Error; var steps: [String] }

    /// Active cancellation token for the current chat turn (Esc / Stop kills the subprocess immediately).
    var activeRunCancel: ClaudeCLI.RunCancel?

    func stopCurrentTurn() {
        activeRunCancel?.cancel()
        activeRunCancel = nil
        working = nil
    }

    /// Frontier multi-turn tool loop:
    /// - Domain-scoped progressive tool discovery (`AgentRuntime.scopedCatalog` + `tool_search`)
    /// - Persistent `agy` stream-json session across rounds when available (warm KV cache), falling back cleanly
    /// - Micro-compaction of bulky older tool outputs (`AgentRuntime.formatHistory`)
    /// - Hard Tier-2/Tier-3 SafetyGate enforcement (`WrenTools.$enforceSafetyWall = true`)
    /// - Live cancellation (`activeRunCancel`)
    func agentTurn(_ prompt: String, rounds: Int = 10) async throws -> (ChatAnswer, [String]) {
        let cancel = ClaudeCLI.RunCancel()
        await MainActor.run { self.activeRunCancel = cancel }
        defer { Task { @MainActor in if self.activeRunCancel === cancel { self.activeRunCancel = nil } } }

        var extraTools = Set<String>()
        let baseSystem = identity.system(Self.chatSystem + "\n" + Self.toolRules + AgentRuntime.scopedCatalog(for: prompt, planner: self, extraTools: extraTools))
        var toolRounds: [AgentRuntime.ToolRound] = []
        var steps: [String] = []

        // Keep one Antigravity process alive across rounds when running on Antigravity.
        let cfg = ClaudeCLI.config
        let modelName = cfg.backend == .antigravity ? ClaudeCLI.effectiveAgyModel(for: settings.model, configured: cfg.model, purpose: "chat") : settings.model
        let persistent = cfg.backend == .antigravity ? AgentRuntime.PersistentAgySession(model: modelName, purpose: "chat") : nil
        defer { persistent?.close() }
        var usedPersistent = persistent != nil

        do {
            for round in 0..<rounds {
                if cancel.isCancelled { throw ClaudeCLI.Failure.failed("Stopped.") }
                let raw: String
                if usedPersistent, let session = persistent {
                    let message: String
                    if round == 0 {
                        message = ClaudeCLI.agyMessage(prompt, system: baseSystem)
                    } else {
                        let latest = toolRounds.last.map { AgentRuntime.formatHistory([$0]) } ?? ""
                        message = "\(latest)\n\nContinue. Ask for more tools only if you still need them; otherwise give your final answer with \"reply\" and no \"actions\". Say something happened only if a result above says OK; if one FAILED, say plainly what didn't work."
                    }
                    do {
                        raw = try await session.send(message, cancel: cancel)
                    } catch {
                        if cancel.isCancelled { throw error }
                        usedPersistent = false
                        session.close()
                        let fallbackPrompt = toolRounds.isEmpty ? prompt : prompt + "\n\n" + AgentRuntime.formatHistory(toolRounds)
                            + "\n\nContinue. Ask for more tools only if you still need them; otherwise give your final answer with \"reply\" and no \"actions\"."
                        raw = try await ClaudeCLI.ask(fallbackPrompt, system: baseSystem, model: settings.model, purpose: "chat", cancel: cancel)
                    }
                } else {
                    let dynamicSystem = extraTools.isEmpty ? baseSystem
                        : identity.system(Self.chatSystem + "\n" + Self.toolRules + AgentRuntime.scopedCatalog(for: prompt, planner: self, extraTools: extraTools))
                    let turnPrompt = toolRounds.isEmpty ? prompt : prompt + "\n\n" + AgentRuntime.formatHistory(toolRounds)
                        + "\n\nContinue. Ask for more tools only if you still need them; otherwise give your final answer with \"reply\" and no \"actions\". Say something happened only if a result above says OK; if one FAILED, say plainly what didn't work."
                    raw = try await ClaudeCLI.ask(turnPrompt, system: dynamicSystem, model: settings.model, purpose: "chat", cancel: cancel)
                }

                guard let data = ClaudeCLI.extractJSON(raw) else { throw ClaudeCLI.Failure.badAnswer(String(raw.prefix(200))) }
                let answer: ChatAnswer
                do { answer = try JSONDecoder().decode(ChatAnswer.self, from: data) } catch { throw ClaudeCLI.Failure.badAnswer("\(error)") }
                let actions = Self.actions(in: data)
                if actions.isEmpty || round == rounds - 1 { return (answer, steps) }

                var entries: [(tool: String, args: String, ok: Bool, text: String)] = []
                for act in actions.prefix(8) {
                    if cancel.isCancelled { throw ClaudeCLI.Failure.failed("Stopped.") }
                    await MainActor.run { self.working = WrenTools.verb(act.tool) }
                    let r = await WrenTools.$enforceSafetyWall.withValue(true) {
                        await WrenTools.run(act.tool, act.args, planner: self)
                    }
                    if act.tool == "tool_search", r.ok {
                        // Promote discovered tool names into extraTools if fallback mode rebuilds system prompt.
                        for t in WrenTools.all where r.text.contains("- \(t.name)(") { extraTools.insert(t.name) }
                    }
                    if r.ok, let st = r.step { steps.append(st) }
                    entries.append((tool: act.tool, args: Self.argText(act.args), ok: r.ok, text: r.text))
                }
                toolRounds.append(AgentRuntime.ToolRound(round: round, entries: entries))
            }
        } catch { throw TurnFailure(error: error, steps: steps) }
        throw TurnFailure(error: ClaudeCLI.Failure.failed("No answer after the tools."), steps: steps)
    }

    struct Action { var tool: String; var args: [String: Any] }

    /// The tool calls in an answer: "actions": [{"tool": name, "args": {…}}].
    static func actions(in data: Data) -> [Action] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let list = obj["actions"] as? [[String: Any]] else { return [] }
        return list.compactMap { a in
            guard let name = (a["tool"] ?? a["name"]) as? String, !name.isEmpty else { return nil }
            return Action(tool: name, args: (a["args"] ?? a["input"] ?? a["arguments"]) as? [String: Any] ?? [:])
        }
    }

    static func argText(_ a: [String: Any]) -> String {
        a.keys.sorted().map { "\($0): \(a[$0].map { "\($0)" } ?? "")" }.joined(separator: ", ")
    }

    static let toolRules = """
    Tools. You can look things up and act through tools. To call tools, put "actions": [{"tool": "name", "args": {…}}] \
    in your JSON (several at once is fine) and leave "reply" empty. You get the results back and can call more; then give \
    your final answer with "reply" and no "actions". Rules:
    - Use tools for the calendar, plan blocks, to-dos, alarms, keeping the Mac awake, Claude Code sessions, what happened \
      on the Mac on recent days, searching or reading mail, Teams, classes, goals, routines and meal plans.
    - Look before you change: get_day before moving or removing anything; list_todos before ticking when unsure.
    - Moving or removing an event: only one the user clearly means; if several match, ask which.
    - Say you did something only when a tool result said OK. Never claim an action you didn't take through a tool.
    - Sending email or messages is never yours to do: draft with "email" or "mailReply"; the user presses Send.
    - To plan, replan or rework a day in the chat: look_at_day, then (after any questions) place_day with what \
      should happen (not set_day, plan_day, "planDay" or "blocks"). For moving one block, move_block.
    - check_back sets a time for you to come back and see how the day is going; use it after planning.
    Your tools:

    """

    func apply(_ a: ChatAnswer, viewed: Date, now: Date, toolSteps: [String] = []) {
        working = nil
        var steps: [String] = toolSteps
        var classes: [TimetableClass]?
        if let t = a.timetable, !t.isEmpty {
            classes = t.map { TimetableClass(weekday: $0.weekday, start: $0.start, end: $0.end, title: $0.title, room: $0.room) }
            UserDefaults.standard.set(a.until, forKey: "plannerTermEnd")
            steps.append("Read your timetable")
        }
        if let r = a.routine {
            routines.append(Routine(title: r.title, minutes: max(10, r.minutes), when: Routine.When(rawValue: r.when ?? "evening") ?? .evening, days: r.days ?? []))
            steps.append("Added \(r.title) to your routines")
        }
        if let rem = a.remember, !rem.isEmpty { memory.learn(rem); steps.append("Remembered: \(rem.joined(separator: " "))") }
        if let u = a.profile {
            profile.merge(u)
            steps.append("Saved to your profile")
            if profile.missing.isEmpty { settingUp = false }
        }
        // A whole day planned from the chat replaces any block-by-block change in the same answer,
        // so one request never makes two plans.
        if let blocks = a.blocks, !blocks.isEmpty, a.planDay == nil {
            // Keep what already happened; replace the rest of the day with Wren's new blocks.
            let base = pending ?? plan
            var next = build(DraftAnswer(blocks: blocks, skip: a.skip), target: viewed, events: events, answers: base.answers)
            next = PlanRepair.replan(old: base, new: next, now: now, repair: repairer(for: viewed, now: now))
            next.answers = base.answers
            next.approvedAt = nil
            // You asked for it in the chat, so it's saved straight away and checked, not left as a suggestion.
            pending = nil
            let toSave = next
            Task { await self.approve(toSave) }
            steps.append("Saving the change")
            if let missed = next.didntFit { steps.append("No room for \(missed.joined(separator: ", "))") }
        }
        // A save with no words is never "Done.": say what the day looks like.
        var said = a.reply
        if a.silent || said == "Done.", steps.contains(where: { $0.hasPrefix("Saved") }) {
            said = summaryForText(of: viewed)
        }
        var m = WrenMessage(role: .wren, text: said, steps: steps, timetable: classes, via: onRemoteReply != nil ? remoteVia : nil)
        m.questions = a.ask
        m.why = a.why
        var extra = a.ask.map { "\n\n" + $0.map(\.asText).joined(separator: "\n\n") + "\n\nAnswer in your own words, or \"you decide\"." } ?? ""
        if let e = a.email {
            let d = draftEmail(to: e.to, subject: e.subject, body: e.body, from: e.from)
            m.email = d
            offered = .compose(m.id)
            extra = "\n\nTo: \(d.toNames.joined(separator: ", "))\nSubject: \(d.subject)\n\n\(d.body)\n\nReply send to send it."
        }
        if let w = a.whatsapp {
            var hits = WhatsAppSend.find(w.to)
            if hits.isEmpty, let p = People.find(w.to).first, let wa = p.whatsapp { hits = [(p.name, wa)] }
            if hits.count == 1 || (hits.count > 1 && Set(hits.map(\.1)).count == 1) {
                m.whatsapp = WhatsAppDraft(name: hits[0].0.isEmpty ? w.to : hits[0].0, phone: hits[0].1, text: w.text)
                offered = .whatsapp(m.id)
                extra = "\n\nWhatsApp to \(m.whatsapp!.name):\n\n\(w.text)\n\nReply send to send it."
            } else if hits.isEmpty {
                m.text += "\n\nI couldn't find \(w.to) in your WhatsApp chats. Tell me their number or the name as it shows in WhatsApp."
            } else {
                m.text += "\n\nMore than one \(w.to) on WhatsApp: " + hits.prefix(4).map(\.0).joined(separator: ", ") + ". Which one?"
            }
        }
        if let r = a.mailReply, let i = mail.firstIndex(where: { $0.id == r.id || $0.id.hasPrefix(r.id) }) {
            mail[i].draft = r.text
            m.mailID = mail[i].id
            offered = .reply(mail[i].id)
            extra = "\n\nTo \(mail[i].from), re \(mail[i].subject):\n\n\(r.text)\n\nReply send to send it."
        }
        post(m)
        if var remote = onRemoteReply {
            if !extra.isEmpty { let base = remote; remote = { msg in var x = msg; x.text += extra; base(x) } }
            remote(m)
        }
        onRemoteReply = nil
        if let folder = a.tidy { proposeTidy(folder) }
        if let job = a.handoff?.trimmingCharacters(in: .whitespacesAndNewlines), !job.isEmpty { handOff(job) }
        if let d = a.planDay, let date = Self.dayFrom(d) { planFromChat(date) }
        if let e = a.event { addEvent(e) }
        if a.bedtime == "skip" { bedtime.skipTonight() } else if a.bedtime == "on" { bedtime.resumeTonight() }
    }

    /// Puts one event straight onto the calendar Wren writes to, and says so.
    func addEvent(_ e: ChatAnswer.NewEvent) {
        guard let date = Self.dayFrom(e.day), let start = Day.at(date, e.start) else {
            say("I couldn't tell when \(e.title) is. Tell me the day and time and I'll add it."); return
        }
        let end = e.end.flatMap { Day.at(date, $0) }.flatMap { $0 > start ? $0 : nil } ?? start.addingTimeInterval(3600)
        guard let account = writeAccount else {
            say("I can't write to a calendar yet. Pick one in Settings → Calendars and apps (\"Wren adds blocks to\"), then ask me again."); return
        }
        var b = PlanBlock(kind: .personal, title: e.title, start: start, end: end, note: e.notes, source: .wren, busy: e.busy ?? true, state: .kept)
        b.kind = .personal
        Task {
            do {
                _ = try await account.create(b)
                await MainActor.run {
                    self.say("Added \(e.title) on \(Day.dayLabel(start) == "today" ? "today" : Day.dayLabel(start)), \(Day.range(start, end)).", steps: ["Added to \(account.name)"])
                }
                await self.refresh()
            } catch {
                await MainActor.run { self.say("The calendar wouldn't take it: \(error.localizedDescription)") }
            }
        }
    }

    /// "today", "tomorrow", a weekday or "2026-11-18" → that day.
    static func dayFrom(_ s: String) -> Date? {
        let t = s.lowercased().trimmingCharacters(in: .whitespaces)
        let cal = Calendar.current
        if t == "today" { return cal.startOfDay(for: Date()) }
        if t == "tomorrow" { return Day.tomorrow() }
        if let d = Day.date(t) { return d }
        let names = DateFormatter().weekdaySymbols.map { $0.lowercased() }
        if let i = names.firstIndex(where: { t.hasPrefix($0.prefix(3)) }) {
            for k in 1...7 { if let d = cal.date(byAdding: .day, value: k, to: cal.startOfDay(for: Date())), cal.component(.weekday, from: d) == i + 1 { return d } }
        }
        return nil
    }

    /// Plans a whole day asked for in the chat, with what they said, then shows it.
    func planFromChat(_ date: Date) {
        let said = messages.last(where: { $0.role == .me })?.text
        let remote = remoteVia
        working = "Planning \(Calendar.current.isDateInToday(date) ? "today" : Calendar.current.isDateInTomorrow(date) ? "tomorrow" : Day.dayLabel(date))"
        Task {
            await autoPlanDay(date, note: said)
            await MainActor.run {
                self.working = nil
                self.show(date)
                if remote != nil { self.remoteNotify(self.summaryForText(of: date)) }
            }
        }
    }

    /// Gives a job to the hands bot, and brings its answer back into this chat (and to the phone if it came from there).
    func handOff(_ job: String) {
        let h = Harness.shared
        let hands = h.hands()
        let remote = remoteVia
        working = "Working on your Mac"
        h.whenDone(hands.id) { [weak self] ok, text in
            guard let self else { return }
            self.working = nil
            let steps = h.current(hands.id).filter { $0.kind == .tool }
            let verbs = steps.map { $0.text.components(separatedBy: CharacterSet(charactersIn: ":·")).first?.trimmingCharacters(in: .whitespaces) ?? "" }
            var seen: [String] = []
            for v in verbs where !v.isEmpty && !seen.contains(v) { seen.append(v) }
            let line = steps.isEmpty ? [] : ["\(steps.count) step\(steps.count == 1 ? "" : "s") · \(seen.prefix(3).joined(separator: ", ").lowercased())"]
            var m = WrenMessage(role: .wren, text: ok ? text : "That didn't finish: \(text)", steps: line)
            m.via = remote
            self.post(m)
            if remote != nil { self.remoteNotify(m.text) }
        }
        h.send(job + "\n\nAnswer for the user in a few short sentences or a short list; they'll read it in their chat.", to: hands.id)
    }

    /// An error as a person would say it; the details go to claude.log.
    static func plainError(_ error: Error) -> String {
        let google = ClaudeCLI.backend == .antigravity
        switch error as? ClaudeCLI.Failure {
        case .badAnswer?: return "My answer came back in a shape I couldn't read. Say that again and I'll have another go."
        case .limit?: return "\(google ? "Your Google AI plan" : "Your Claude plan") has hit its limit for now, so I can't answer until it resets."
        case .notSignedIn?, .notInstalled?: return (error as? ClaudeCLI.Failure)?.description ?? "\(ClaudeCLI.name) isn't ready."
        case .failed(let s)? where s.localizedCaseInsensitiveContains("authenticat") || s.localizedCaseInsensitiveContains("oauth") || s.localizedCaseInsensitiveContains("expired"):
            return google ? "My sign-in to Antigravity expired. Open Terminal, type agy, sign in with your personal Google account, then ask me again."
                : "My sign-in to your Claude plan expired. Open Terminal, type claude, sign in (or /login), then ask me again."
        case .failed(let s)?: return "\(google ? "Gemini" : "Claude") stopped before answering\(s.isEmpty ? "" : " (\(s.prefix(120)))"). Try again in a moment."
        case nil: return "Something went wrong reaching \(google ? "Gemini" : "Claude"). Try again in a moment."
        }
    }

    // MARK: Short answers for texts

    func summaryForText(of date: Date) -> String {
        let p = store.load(Day.key(date))
        let list = (Calendar.current.isDate(date, inSameDayAs: day) ? blocks : (p?.blocks ?? []))
            .filter { $0.state != .removed && $0.kind != .rest }
            .filter { !Calendar.current.isDateInToday(date) || $0.end > Date() }
        let name = Calendar.current.isDateInToday(date) ? "Today" : DateFormatter().weekdaySymbols[Calendar.current.component(.weekday, from: date) - 1]
        guard !list.isEmpty else { return p?.isApproved == true ? "\(name) has nothing left on it." : "\(name) isn't planned yet." }
        return "\(name):\n" + list.prefix(12).map { "\(Day.time.string(from: $0.start)) \($0.title)" }.joined(separator: "\n")
    }

    func nextForText() -> String {
        let now = Date()
        let list = (store.load(Day.key(now))?.blocks ?? []).filter { $0.state != .removed && $0.kind != .rest }
        if let cur = list.first(where: { $0.start <= now && now < $0.end }) {
            let after = list.first { $0.start >= cur.end }
            return "Now: \(cur.title) until \(Day.time.string(from: cur.end))." + (after.map { " Then \($0.title) at \(Day.time.string(from: $0.start))." } ?? "")
        }
        if let n = list.first(where: { $0.start > now }) { return "Next: \(n.title) at \(Day.time.string(from: n.start))." }
        return "Nothing else planned today."
    }

    func pendingSummaryForText() -> String {
        guard let p = pending else { return "" }
        let now = Date()
        return "The new plan:\n" + p.blocks.filter { $0.state != .removed && $0.kind != .rest && $0.end > now && !$0.isFixed }
            .prefix(10).map { "\(Day.time.string(from: $0.start)) \($0.title)" }.joined(separator: "\n")
    }

    /// True while Wren is asking about sleep, routines, food and training.
    @Published var settingUp = false

    /// Starts the set-up conversation in the chat.
    func startProfileSetup() {
        settingUp = true
        say(profile.isEmpty
            ? "Let's set up the rest of your life around the work. A few questions, one at a time, and you can answer in your own words. First: what time do you usually wake up, what time do you want to be in bed, and what do you do in the first hour of the morning?"
            : "Let's fill in what I don't know yet: \(profile.missing.first ?? "anything you'd like to change"). Tell me in your own words.")
    }

    func applyPending() {
        guard let p = pending else { return }
        Task { await approve(p) }
    }

    func discardPending() { pending = nil }

    /// Adds a pasted timetable's classes as weekly events.
    func addTimetable(_ messageID: UUID) {
        guard let i = messages.firstIndex(where: { $0.id == messageID }), let classes = messages[i].timetable else { return }
        guard let acct = writeAccount else { say("Connect a calendar in Connections first, then I'll add these."); return }
        working = "Adding your classes"
        let until = (UserDefaults.standard.string(forKey: "plannerTermEnd")).flatMap(Day.date)
            ?? Calendar.current.date(byAdding: .weekOfYear, value: 14, to: Date())!
        Task {
            var added = 0, failure: String?
            for c in classes {
                do { try await acct.addWeekly(c, from: Date(), until: until); added += 1 } catch { failure = "\(error)" }
            }
            await MainActor.run {
                self.working = nil
                self.knownClasses.formUnion(classes.map { $0.title.lowercased() })
                self.messages[i].timetableAdded = failure == nil
                self.saveThread()
                self.say(failure == nil ? "Added \(added) weekly classes. They show as busy, so Teams shows you in class." : "Added \(added) of \(classes.count). The rest failed: \(failure!)")
            }
            await self.refresh()
        }
    }

    // MARK: Connections

    func connectOutlook() {
        connecting = .outlook
        Task {
            do {
                let code = try await outlook.startSignIn()
                await MainActor.run {
                    self.outlookCode = code
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code.userCode, forType: .string)
                    NSWorkspace.shared.open(URL(string: code.url)!)
                }
                try await outlook.finishSignIn(code)
                await MainActor.run { self.outlookCode = nil; self.connecting = nil; self.say("Outlook is connected\(self.outlook.token?.email.map { " as \($0)" } ?? "").") }
                await refresh()
            } catch {
                await MainActor.run { self.outlookCode = nil; self.connecting = nil; self.problem = "\(error)" }
            }
        }
    }

    func connectGoogle() {
        connecting = .google
        Task {
            do {
                try await google.signIn()
                await MainActor.run { self.connecting = nil; self.say("Google is connected\(self.google.token?.email.map { " as \($0)" } ?? "").") }
                await refresh()
            } catch {
                await MainActor.run { self.connecting = nil; self.problem = "\(error)" }
            }
        }
    }

    /// Uses the calendars on this Mac: asks macOS once, then reads them all.
    func connectMac() {
        if mac.refused {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
            return
        }
        connecting = .mac
        Task {
            let ok = await mac.requestAccess()
            await MainActor.run {
                self.connecting = nil
                self.mac.enabled = ok
                self.objectWillChange.send()
                if !ok { self.problem = "Plain needs Calendar access. Turn it on in System Settings, Privacy and Security, Calendars." }
            }
            await refresh()
        }
    }

    func setWriteCalendar(_ c: EKCalendar) {
        mac.writeCalendar = c
        objectWillChange.send()
    }

    func showMacCalendar(_ c: EKCalendar, _ on: Bool) {
        if on { mac.hiddenIDs.remove(c.calendarIdentifier) } else { mac.hiddenIDs.insert(c.calendarIdentifier) }
        objectWillChange.send()
        Task { await refresh() }
    }

    func disconnect(_ s: BlockSource) {
        switch s {
        case .outlook: outlook.disconnect()
        case .mac: mac.enabled = false
        default: google.disconnect()
        }
        objectWillChange.send()
        Task { await refresh() }
    }

    func forgetMemory(_ line: String) { memory.lines = memory.lines.filter { $0 != line }; objectWillChange.send() }

    // MARK: Previews and tests

    /// Fills the planner with fixed data for snapshots, without touching disk or the network.
    func preview(plan p: DayPlan, events evs: [CalendarEvent], todos ts: [PlannerTodo], messages ms: [WrenMessage], day d: Date) {
        isPreview = true
        day = d; plan = p; events = evs; todos = ts; messages = ms; thingsOK = true; tideOK = true; lastSync = Date()
        agenda = merged(p, evs).filter { $0.state != .removed && $0.kind != .rest }
        let cal = Calendar.current
        func ago(_ days: Int, _ title: String, _ text: String, pinned: Bool = false) -> WrenChat {
            let at = cal.date(byAdding: .day, value: -days, to: Date())!
            return WrenChat(title: title, createdAt: at, updatedAt: at, pinned: pinned, messages: [WrenMessage(role: .me, text: text, at: at), WrenMessage(role: .wren, text: "Done.", at: at)])
        }
        chatID = UUID().uuidString
        chats = [WrenChat(id: chatID, title: "Timetable and evening reading", messages: ms),
                 ago(0, "Friend over at six", "Tobi's coming over at 6, move study"),
                 ago(1, "Moving Monday's study", "Can study go to the morning on Monday?"),
                 ago(3, "Meal plan for the week", "What can I cook with rice, eggs and plantain?"),
                 ago(12, "Gym on Tuesdays", "I want to start going to the gym on Tuesdays"),
                 ago(40, "Getting started", "Plan my week around my classes", pinned: true)]
    }

    func previewPending(_ p: DayPlan?) { pending = p }
}

/// Plans a day without Claude: protected windows filled with matching to-dos, priorities in the
/// first free hours, breaks after each focus block, lunch, routines and study in the evening.
struct LocalScheduler {
    var settings: PlannerSettings
    var routines: [Routine]
    var profile = WrenProfile()

    struct MealSlot { var at: Date; var title: String; var minutes: Int; var note: String? }

    /// Meals and snacks from waking to the wind-down, evenly spaced and never further apart than the
    /// profile's gap; dishes rotate so the day isn't the same food three times.
    func mealTimes(from: Date, to: Date) -> [MealSlot] {
        let meals = max(1, profile.mealsPerDay), total = meals + profile.snacks
        let span = max(1, to.timeIntervalSince(from) - 1800)
        let step = min(profile.maxGapHours * 3600, span / Double(max(1, total - 1)))
        let names = meals >= 3 ? ["Breakfast", "Lunch", "Dinner", "Supper", "Late meal", "Meal"] : ["Breakfast", "Dinner", "Meal"]
        let dishes = profile.dishes
        var out: [MealSlot] = []
        var mealIndex = 0
        // Snacks go between meals, spread through the day.
        let snackAfter = Set((0..<profile.snacks).map { (($0 + 1) * total) / (profile.snacks + 1) })
        for i in 0..<total {
            let at = from.addingTimeInterval(min(1800, span) + Double(i) * step)
            if snackAfter.contains(i) && out.count > 0 && profile.snacks > 0 && i < total - 1 {
                out.append(MealSlot(at: at, title: "Snack", minutes: 15, note: profile.pantry.first.map { "From what you have: \($0)" }))
                continue
            }
            let name = names[min(mealIndex, names.count - 1)]
            let dish = dishes.isEmpty ? nil : dishes[mealIndex % dishes.count]
            out.append(MealSlot(at: at, title: dish.map { "\(name): \($0.name)" } ?? name, minutes: max(20, dish?.minutes ?? 30) + 15,
                                note: dish.map { "\($0.minutes) min to cook" }))
            mealIndex += 1
        }
        return out
    }

    func plan(day: Date, answers a: CheckInAnswers, events fixed: [PlanBlock], todos: [PlannerTodo], studyAvg: Int?) -> DayPlan {
        var plan = DayPlan(day: Day.key(day))
        var fixedBlocks = fixed
        for i in fixedBlocks.indices where a.skippedClasses.contains(fixedBlocks[i].eventID ?? "") { fixedBlocks[i].state = .removed; fixedBlocks[i].busy = false }
        var taken: [(Date, Date)] = fixedBlocks.filter { $0.state != .removed && $0.busy }.map { ($0.start, $0.end) }
        var out: [PlanBlock] = []
        let focus = a.energy == .low ? 30 : a.energy == .plenty ? max(settings.focusMinutes, 75) : settings.focusMinutes
        let brk = settings.breakMinutes
        let usesProfile = !profile.isEmpty
        let wake = Day.at(day, usesProfile ? profile.wake : settings.dayStart) ?? Day.at(day, 7, 30)
        let bed = Day.at(day, usesProfile ? profile.bed : settings.dayEnd) ?? Day.at(day, 22)
        var lo = wake
        if Calendar.current.isDateInToday(day) {
            let now = Date().addingTimeInterval(600)
            lo = max(lo, Calendar.current.date(bySetting: .second, value: 0, of: now) ?? now)
        }
        // Work stops when the wind-down starts.
        let windStart = bed.addingTimeInterval(Double(-(profile.windDown.isEmpty ? 0 : profile.windDownMinutes) * 60))
        let hi = windStart.addingTimeInterval(a.energy == .low ? -3600 : 0)

        func free(_ s: Date, _ e: Date) -> Bool { !taken.contains { $0.0 < e && s < $0.1 } }
        func take(_ b: PlanBlock) { out.append(b); taken.append((b.start, b.end)) }
        /// The first free stretch of `minutes` inside [from, to).
        func slot(_ minutes: Int, from: Date, to: Date) -> Date? {
            var t = from
            while t.addingTimeInterval(Double(minutes * 60)) <= to {
                let e = t.addingTimeInterval(Double(minutes * 60))
                if free(t, e) { return t }
                t = t.addingTimeInterval(5 * 60)
            }
            return nil
        }

        let byID = Dictionary(todos.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var queue: [PlannerTodo] = a.priorities.compactMap { byID[$0] } + todos.filter { !a.priorities.contains($0.id) }
        var used = Set<String>()

        // The day's frame first: morning routine, wind-down, meals and training, so work flows around them.
        var firstFree = lo
        if !profile.morning.isEmpty, wake >= lo {
            let m = profile.morning.reduce(0) { $0 + $1.minutes }
            take(PlanBlock(kind: .routine, title: "Morning routine", start: wake, end: wake.addingTimeInterval(Double(m * 60)),
                           note: profile.morning.map(\.title).joined(separator: ", "), busy: false))
            firstFree = wake.addingTimeInterval(Double(m * 60))
        }
        if !profile.windDown.isEmpty, windStart > lo {
            take(PlanBlock(kind: .routine, title: "Wind down", start: windStart, end: bed,
                           note: profile.windDown.map(\.title).joined(separator: ", "), busy: false))
        }
        if usesProfile {
            for meal in mealTimes(from: firstFree, to: windStart) {
                if let s = slot(meal.minutes, from: meal.at.addingTimeInterval(-1800), to: meal.at.addingTimeInterval(2700)) {
                    take(PlanBlock(kind: .meal, title: meal.title, start: s, end: s.addingTimeInterval(Double(meal.minutes * 60)), note: meal.note, busy: false))
                }
            }
            if let t = profile.training, t.days.isEmpty || t.days.contains(Calendar.current.component(.weekday, from: day)) {
                let range: (Date, Date) = {
                    switch t.when {
                    case .morning: return (firstFree, Day.at(day, 12))
                    case .afternoon: return (Day.at(day, 13), Day.at(day, 18))
                    case .evening: return (Day.at(day, 17), hi)
                    case .any: return (firstFree, hi)
                    }
                }()
                if let s = slot(t.minutes, from: max(range.0, lo), to: range.1) {
                    take(PlanBlock(kind: .workout, title: t.kind, start: s, end: s.addingTimeInterval(Double(t.minutes * 60)), busy: true))
                }
            }
        } else if let l = Day.at(day, settings.lunch), let s = slot(45, from: l.addingTimeInterval(-1800), to: l.addingTimeInterval(5400)) {
            take(PlanBlock(kind: .rest, title: "Lunch", start: s, end: s.addingTimeInterval(45 * 60), busy: false))
        }

        // Wren decides: a morning work stretch if there's work, study in the evening if there's study,
        // and an hour kept free after dinner.
        var windows = a.windows
        if a.wrenDecides {
            if todos.contains(where: { !$0.isStudy }) { windows.append(.init(kind: .work, start: Day.hhmm(lo.addingTimeInterval(3600)), end: "12:15")) }
            if todos.contains(where: \.isStudy) || (studyAvg ?? 0) > 0 { windows.append(.init(kind: .study, start: "19:00", end: "20:15")) }
        }
        for w in windows {
            guard let ws = Day.at(day, w.start), let we = Day.at(day, w.end) else { continue }
            var t = ws
            let pool = queue.filter { w.kind == .study ? $0.isStudy : !$0.isStudy }
            var idx = 0
            while t.addingTimeInterval(Double(25 * 60)) <= we {
                let len = min(focus, Int(we.timeIntervalSince(t) / 60))
                let e = t.addingTimeInterval(Double(len * 60))
                guard free(t, e) else { t = t.addingTimeInterval(5 * 60); continue }
                var items: [BlockItem] = []
                var budget = len
                while idx < pool.count, budget >= 10 {
                    let todo = pool[idx]; idx += 1
                    if used.contains(todo.id) { continue }
                    let m = min(todo.guessMinutes, budget)
                    items.append(BlockItem(thingsID: todo.id, title: todo.title, minutes: m)); used.insert(todo.id); budget -= m
                }
                let title = w.kind == .study ? (items.first?.title ?? "Study in Tide") : (items.count == 1 ? items[0].title : "Work")
                var b = PlanBlock(kind: w.kind, title: title, start: t, end: e, note: w.kind == .study ? "Study block" : "Work block", busy: true)
                b.items = items.isEmpty ? nil : items
                take(b)
                t = e
                let be = t.addingTimeInterval(Double(brk * 60))
                if be < we, free(t, be) { take(PlanBlock(kind: .rest, title: "Break", start: t, end: be, busy: false)); t = be }
            }
        }
        queue.removeAll { used.contains($0.id) }

        // Priorities not yet placed get the first free focus slots.
        var cursor = lo
        for todo in queue.prefix(windows.isEmpty ? 5 : 2) where a.priorities.contains(todo.id) || windows.isEmpty {
            let m = min(focus, todo.guessMinutes)
            guard let s = slot(m, from: cursor, to: hi) else { break }
            take(PlanBlock(kind: m <= 20 ? .todo : .focus, title: todo.title, start: s, end: s.addingTimeInterval(Double(m * 60)),
                           note: todo.context, thingsID: todo.id, busy: m > 20))
            let be = s.addingTimeInterval(Double((m + brk) * 60))
            if free(s.addingTimeInterval(Double(m * 60)), be) { take(PlanBlock(kind: .rest, title: "Break", start: s.addingTimeInterval(Double(m * 60)), end: be, busy: false)) }
            cursor = be
        }

        // Study in the evening when there's no study window.
        if !windows.contains(where: { $0.kind == .study }), let m = studyAvg, m > 0,
           let s = slot(min(m, 60), from: Day.at(day, 19), to: hi) {
            take(PlanBlock(kind: .study, title: "Study in Tide", start: s, end: s.addingTimeInterval(Double(min(m, 60) * 60)), note: "Tide", busy: true))
        }

        for r in routines where r.applies(to: day) {
            let (from, to): (Date, Date) = {
                switch r.when {
                case .morning: return (lo, Day.at(day, 12))
                case .afternoon: return (Day.at(day, 13), Day.at(day, 18))
                case .evening: return (Day.at(day, 18), hi)
                case .any: return (lo, hi)
                }
            }()
            if let s = slot(r.minutes, from: from, to: to) {
                take(PlanBlock(kind: .personal, title: r.title, start: s, end: s.addingTimeInterval(Double(r.minutes * 60)), note: "Routine", busy: false))
            }
        }

        if a.wrenDecides, let s = slot(60, from: Day.at(day, 20, 15), to: hi) {
            take(PlanBlock(kind: .personal, title: "Free time", start: s, end: s.addingTimeInterval(3600), note: "Nothing planned", busy: false))
        }

        plan.blocks = (fixedBlocks + out).sorted { $0.start < $1.start }
        plan.reasoning = (usesProfile ? "Meals are spaced so you're never more than \(String(format: "%g", profile.maxGapHours)) hours without food. " : "") + "Planned by Plain's own scheduler: your windows first, then priorities in the free hours, with breaks after each block."
        return plan
    }
}
