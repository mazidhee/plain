import EventKit
import Foundation

/// Every calendar already on this Mac (Outlook, Google, iCloud, whatever is in Calendar), through
/// EventKit, the way Things does it: one permission, no developer console. Wren writes approved
/// blocks into the calendar the user picks.
final class MacCalendar: CalendarAccount {
    let source = BlockSource.mac
    let token: OAuthToken? = nil
    let store = EKEventStore()
    static let marker = "Planned with Plain"
    private let d = UserDefaults.standard

    var onChange: (() -> Void)?

    init() {
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            self?.onChange?()
        }
    }

    var enabled: Bool {
        get { d.bool(forKey: "macCalendarOn") }
        set { d.set(newValue, forKey: "macCalendarOn") }
    }

    var status: EKAuthorizationStatus { EKEventStore.authorizationStatus(for: .event) }
    var hasAccess: Bool { status == .fullAccess }
    /// Turned down in System Settings, so asking again does nothing.
    var refused: Bool { status == .denied || status == .restricted || status == .writeOnly }
    var isConnected: Bool { enabled && hasAccess }

    func requestAccess() async -> Bool {
        let ok = (try? await store.requestFullAccessToEvents()) ?? false
        if ok { store.refreshSourcesIfNecessary() }
        return ok
    }

    // MARK: Which calendars

    var calendars: [EKCalendar] { hasAccess ? store.calendars(for: .event) : [] }

    /// Calendars grouped by account, for Connections.
    var byAccount: [(account: String, calendars: [EKCalendar])] {
        let grouped = Dictionary(grouping: calendars) { $0.source?.title ?? "Other" }
        return grouped.keys.sorted().map { ($0, grouped[$0]!.sorted { $0.title < $1.title }) }
    }

    var hiddenIDs: Set<String> {
        get { Set(d.stringArray(forKey: "macHiddenCalendars") ?? []) }
        set { d.set(Array(newValue), forKey: "macHiddenCalendars") }
    }

    var writeCalendar: EKCalendar? {
        get {
            if let id = d.string(forKey: "macWriteCalendar"), let c = store.calendar(withIdentifier: id), c.allowsContentModifications { return c }
            return hasAccess ? store.defaultCalendarForNewEvents : nil
        }
        set { d.set(newValue?.calendarIdentifier, forKey: "macWriteCalendar") }
    }

    /// Teams reads busy and free from an Exchange calendar.
    var writesToExchange: Bool { writeCalendar?.source?.sourceType == .exchange }

    var name: String { writeCalendar.map { "\($0.title) (\($0.source?.title ?? "Calendar"))" } ?? "Calendar" }

    // MARK: Reading

    func events(from: Date, to: Date) async throws -> [CalendarEvent] {
        guard isConnected else { return [] }
        let shown = calendars.filter { !hiddenIDs.contains($0.calendarIdentifier) }
        guard !shown.isEmpty else { return [] }
        return store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: shown))
            .filter { $0.status != .canceled }
            .map(Self.event)
    }

    static func event(_ e: EKEvent) -> CalendarEvent {
        CalendarEvent(id: id(e), title: e.title ?? "Untitled", start: e.startDate, end: e.endDate, location: e.location,
                      busy: e.availability != .free, source: .mac, isAllDay: e.isAllDay, recurring: e.hasRecurrenceRules,
                      madeByPlain: e.url?.scheme == "plain" || (e.notes ?? "").contains(marker))
    }

    /// Repeating events share an identifier, so the occurrence's start rides along.
    static func id(_ e: EKEvent) -> String {
        "\(e.eventIdentifier ?? e.calendarItemIdentifier)@\(Int((e.occurrenceDate ?? e.startDate).timeIntervalSince1970))"
    }

    private func find(_ id: String) throws -> EKEvent {
        guard hasAccess else { throw CalendarFailure.notConnected }
        let parts = id.split(separator: "@")
        let ident = String(parts.dropLast().joined(separator: "@"))
        guard let t = parts.last.flatMap({ TimeInterval($0) }) else { throw CalendarFailure.denied("That event is gone from the calendar.") }
        let at = Date(timeIntervalSince1970: t)
        if let e = store.event(withIdentifier: ident), !e.hasRecurrenceRules { return e }
        let near = store.predicateForEvents(withStart: at.addingTimeInterval(-86400), end: at.addingTimeInterval(86400), calendars: nil)
        if let e = store.events(matching: near).first(where: { ($0.eventIdentifier ?? $0.calendarItemIdentifier) == ident && abs(($0.occurrenceDate ?? $0.startDate).timeIntervalSince(at)) < 1 }) { return e }
        throw CalendarFailure.denied("That event is gone from the calendar.")
    }

    // MARK: Writing

    private func fill(_ e: EKEvent, _ b: PlanBlock) {
        e.title = b.title
        e.startDate = b.start
        e.endDate = b.end
        e.notes = [b.note, (b.items ?? []).map { "• \($0.title)" }.joined(separator: "\n"), Self.marker]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        e.url = URL(string: "plain://plan")
        let want: EKEventAvailability = b.busy ? .busy : .free
        if e.calendar.supportedEventAvailabilities.contains(b.busy ? .busy : .free) { e.availability = want }
    }

    func create(_ b: PlanBlock) async throws -> String {
        guard isConnected, let cal = writeCalendar else { throw CalendarFailure.notConnected }
        let e = EKEvent(eventStore: store)
        e.calendar = cal
        fill(e, b)
        do { try store.save(e, span: .thisEvent, commit: true) } catch { throw CalendarFailure.denied("Calendar wouldn't save \(b.title): \(error.localizedDescription)") }
        return Self.id(e)
    }

    func update(_ id: String, _ b: PlanBlock) async throws {
        let e = try find(id)
        fill(e, b)
        try store.save(e, span: .thisEvent, commit: true)
    }

    /// Moves an event to new times and nothing else: its notes, links, invitees and calendar stay.
    func move(_ id: String, start: Date, end: Date) throws -> String {
        let e = try find(id)
        guard e.calendar.allowsContentModifications else { throw CalendarFailure.denied("\(e.title ?? "That event") is on a calendar this Mac can't change.") }
        e.startDate = start
        e.endDate = end
        try store.save(e, span: .thisEvent, commit: true)
        return Self.id(e)
    }

    /// Removes one occurrence; a repeating event keeps its other days.
    func remove(_ id: String) throws {
        let e = try find(id)
        guard e.calendar.allowsContentModifications else { throw CalendarFailure.denied("\(e.title ?? "That event") is on a calendar this Mac can't change.") }
        try store.remove(e, span: .thisEvent, commit: true)
    }

    func delete(_ id: String) async throws {
        guard let e = try? find(id) else { return }
        try store.remove(e, span: .thisEvent, commit: true)
    }

    func skip(_ event: CalendarEvent) async throws {
        let e = try find(event.id)
        guard e.calendar.allowsContentModifications else { throw CalendarFailure.denied("\(event.title) is on a calendar Plain can't change. It stays in your plan as skipped.") }
        e.title = "Skipping: \(event.title)"
        if e.calendar.supportedEventAvailabilities.contains(.free) { e.availability = .free }
        try store.save(e, span: .thisEvent, commit: true)
    }

    func addWeekly(_ c: TimetableClass, from: Date, until: Date) async throws {
        guard isConnected, let cal = writeCalendar else { throw CalendarFailure.notConnected }
        var day = Calendar.current.startOfDay(for: from)
        while Calendar.current.component(.weekday, from: day) != c.weekday { day = Calendar.current.date(byAdding: .day, value: 1, to: day)! }
        guard let s = Day.at(day, c.start), let end = Day.at(day, c.end) else { return }
        let e = EKEvent(eventStore: store)
        e.calendar = cal
        e.title = c.title
        e.location = c.room
        e.startDate = s
        e.endDate = end
        e.notes = Self.marker
        if cal.supportedEventAvailabilities.contains(.busy) { e.availability = .busy }
        e.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: .weekly, interval: 1,
                                             daysOfTheWeek: [EKRecurrenceDayOfWeek(EKWeekday(rawValue: c.weekday)!)], daysOfTheMonth: nil,
                                             monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil,
                                             end: EKRecurrenceEnd(end: until)))
        try store.save(e, span: .futureEvents, commit: true)
    }
}
