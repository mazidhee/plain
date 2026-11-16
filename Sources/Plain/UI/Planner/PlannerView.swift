import SwiftUI

enum PlannerPage: String { case day, chat, mail, review, bots, tasks, connections, stats }

/// The planner window: what still needs a home on the left, the day in the middle, Wren on the right.
struct PlannerView: View {
    @ObservedObject var planner: Planner
    @ObservedObject var model: AppModel
    @ObservedObject var harness = Harness.shared
    @ObservedObject var theme = ThemeStore.shared
    var dashboard: DashboardData
    @StateObject private var page: Box<PlannerPage>

    init(planner: Planner, model: AppModel, dashboard: DashboardData, startPage: PlannerPage = .day) {
        self.planner = planner
        self.model = model
        self.dashboard = dashboard
        _page = StateObject(wrappedValue: Box(startPage))
    }

    @StateObject private var paneOpen = Box(false)

    var body: some View {
        GeometryReader { geo in layout(geo.size.width) }
            .ignoresSafeArea(.container, edges: .top)
    }

    /// Wide windows show everything; narrower ones slim the side panels, then tuck Wren behind a button.
    @ViewBuilder private func layout(_ width: CGFloat) -> some View {
        let sidebar: CGFloat = width < 1180 ? 212 : 248
        let side: CGFloat = width < 1320 ? 300 : 352
        let tucked = width < 1120
        ZStack(alignment: .bottomTrailing) {
            HStack(spacing: 0) {
                Sidebar(planner: planner, page: page)
                    .frame(width: sidebar)
                Rectangle().fill(P.rule).frame(width: 1)
                Group {
                    switch page.value {
                    case .day: DayPage(planner: planner, model: model)
                    case .chat: ChatPage(planner: planner)
                    case .mail: MailPage(planner: planner)
                    case .review: ReviewPage(planner: planner)
                    case .bots: BotsPage(harness: harness, planner: planner)
                    case .tasks: TasksPage(harness: harness) { id in harness.selected = id; page.value = .bots }
                    case .connections: ConnectionsPage(planner: planner)
                    case .stats: DashboardView(model: model, data: dashboard).onAppear { dashboard.load() }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if page.value == .chat {
                    Rectangle().fill(P.rule).frame(width: 1)
                    ChatHistory(planner: planner).frame(width: 300)
                } else if page.value == .bots {
                    if let id = harness.selected, let b = harness.bot(id) {
                        Rectangle().fill(P.rule).frame(width: 1)
                        BotDetails(harness: harness, bot: b).frame(width: 300)
                    } else if let id = harness.selected, let g = harness.group(id) {
                        Rectangle().fill(P.rule).frame(width: 1)
                        GroupDetails(harness: harness, group: g).frame(width: 300)
                    }
                } else if page.value != .stats && page.value != .tasks && !tucked {
                    Rectangle().fill(P.rule).frame(width: 1)
                    WrenPane(planner: planner) { page.value = .chat }.frame(width: side)
                }
            }
            .background(P.ink0)
            if tucked && page.value != .stats && page.value != .tasks && page.value != .chat && page.value != .bots {
                if paneOpen.value {
                    HStack(spacing: 0) {
                        Spacer()
                        WrenPane(planner: planner) { page.value = .chat; paneOpen.value = false }
                            .frame(width: min(360, width - 80))
                            .background(P.ink1)
                            .overlay(alignment: .leading) { Rectangle().fill(P.rule2).frame(width: 1) }
                            .shadow(color: .black.opacity(0.35), radius: 24, x: -6)
                            .overlay(alignment: .topTrailing) {
                                HeaderIcon(symbol: "xmark", help: "Close") { withAnimation(.snappy(duration: 0.2)) { paneOpen.value = false } }
                                    .padding(.top, 14).padding(.trailing, 10)
                            }
                    }
                    .transition(.move(edge: .trailing))
                } else {
                    Button { withAnimation(.snappy(duration: 0.2)) { paneOpen.value = true } } label: {
                        HStack(spacing: 8) {
                            WrenAvatar(size: 22)
                            Text("Ask \(planner.identity.displayName)").font(.system(size: 13, weight: .semibold)).foregroundStyle(P.cream)
                        }
                        .padding(.leading, 8).padding(.trailing, 14).frame(height: 40)
                        .background(Capsule().fill(P.ink2))
                        .overlay(Capsule().strokeBorder(P.rule2))
                        .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
                    }
                    .buttonStyle(.plain)
                    .padding(20)
                    .transition(.opacity)
                }
            }
            if planner.checkIn != nil {
                Color.black.opacity(0.62).ignoresSafeArea()
                    .transition(.opacity)
                CheckInSheet(planner: planner)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.scale(scale: 0.99).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.25), value: planner.checkIn != nil)
        .onAppear { planner.pageRequest = { [weak page] p in page?.value = p } }
        .preferredColorScheme(P.scheme)
        // A new theme redraws the whole window with its colours.
        .id(theme.theme.rawValue + (P.current.dark ? "d" : "l"))
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("AppleInterfaceThemeChangedNotification"))) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { theme.refresh() }
        }
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @ObservedObject var planner: Planner
    @ObservedObject var page: Box<PlannerPage>
    @ObservedObject var harness = Harness.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 52)
            VStack(spacing: 1) {
                NavRow(icon: "calendar", title: "Day", on: page.value == .day) { page.value = .day }
                NavRow(icon: "bubble.left.and.text.bubble.right", title: "Chat", on: page.value == .chat) { page.value = .chat }
                NavRow(icon: "tray", title: "Mail", detail: planner.mailToAnswer.isEmpty ? nil : "\(planner.mailToAnswer.count)", on: page.value == .mail) { page.value = .mail }
                NavRow(icon: "moon", title: "Plan tomorrow", detail: tomorrowDone ? "Done" : timeLabel(planner.settings.checkInTime), on: false) {
                    page.value = .day
                    planner.beginCheckIn()
                }
                NavRow(icon: "chart.pie", title: "Review", on: page.value == .review) { page.value = .review }
                NavRow(icon: "square.stack", title: "Tasks", detail: taskBadge, on: page.value == .tasks) { page.value = .tasks }
                NavRow(icon: "chart.bar", title: "Stats", on: page.value == .stats) { page.value = .stats }
                NavRow(icon: "gearshape", title: "Settings", on: page.value == .connections) { page.value = .connections }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 12)

            if harness.showBots {
                botList
                groupList
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    let placed = placedIDs
                    let open = planner.rankTodos(planner.todos, on: planner.day).filter { !placed.contains($0.id) }
                    HStack(alignment: .firstTextBaseline) {
                        Text("Not on the calendar").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(P.cream)
                        Spacer()
                        Text("\(open.count)").font(.system(size: 12).monospacedDigit()).foregroundStyle(P.dim)
                    }
                    .padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 6)
                    if !planner.thingsOK {
                        Text("Open Things 4 to see your to-dos here.").font(.system(size: 12)).foregroundStyle(P.dim).padding(.horizontal, 10)
                    }
                    let work = open.filter { !$0.isStudy }, study = open.filter(\.isStudy)
                    group("From Things 4", work.prefix(14), P.color(.todo))
                    if !study.isEmpty { group("To study", study.prefix(8), P.color(.study)) }
                    if !planner.routines.isEmpty {
                        Text("Routines").font(.system(size: 12)).foregroundStyle(P.dim).padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 4)
                        ForEach(planner.routines) { r in
                            HStack {
                                Circle().strokeBorder(P.color(.personal), lineWidth: 1.5).frame(width: 12, height: 12)
                                Text(r.title).font(.system(size: 13)).foregroundStyle(P.cream)
                                Spacer()
                                Text("\(Day.duration(r.minutes)), \(r.when.rawValue)").font(.system(size: 11.5)).foregroundStyle(P.dim)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }
            Rectangle().fill(P.rule).frame(height: 1)
            VStack(alignment: .leading, spacing: 6) {
                status(!planner.accounts.isEmpty, planner.accounts.isEmpty ? "No calendar connected" : "Calendar synced \(ago)")
                status(planner.thingsOK, planner.thingsOK ? (planner.tideOK ? "Things 4 and Tide are open" : "Things 4 is open") : "Things 4 isn't running")
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(P.ink1)
    }

    private var taskBadge: String? {
        let n = harness.runs.filter { $0.status == .running || $0.status == .needsYou }.count
        return n == 0 ? nil : "\(n)"
    }

    private var botList: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text("Bots").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(P.cream)
                Spacer()
                Button { harness.selected = nil; page.value = .bots } label: {
                    Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(P.dust).frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("New bot")
            }
            .padding(.horizontal, 10).padding(.bottom, 4)
            Button { page.value = .chat } label: {
                HStack(spacing: 10) {
                    WrenAvatar(size: 20)
                    Text(planner.identity.displayName).font(.system(size: 13.5)).foregroundStyle(page.value == .chat ? P.cream : P.dust)
                    Image(systemName: "star.fill").font(.system(size: 8)).foregroundStyle(P.lamp)
                    Spacer()
                }
                .padding(.horizontal, 10).padding(.vertical, 5).contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Your main agent: plans your days, mail and reminders")
            ForEach(harness.listed) { b in
                let on = page.value == .bots && harness.selected == b.id
                Button { harness.selected = b.id; page.value = .bots } label: {
                    HStack(spacing: 10) {
                        BotAvatar(bot: b, size: 20)
                        Text(b.name).font(.system(size: 13.5)).foregroundStyle(on ? P.cream : P.dust).lineLimit(1)
                        Spacer()
                        if harness.needsYou(b.id) { Circle().fill(P.lamp).frame(width: 7, height: 7).help("Needs you") }
                        else if harness.isWorking(b.id) { Spinner().scaleEffect(0.7).frame(width: 12, height: 12) }
                        else if harness.unread.contains(b.id) { Circle().fill(P.cream.opacity(0.7)).frame(width: 6, height: 6) }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7).fill(on ? P.ink3 : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10).padding(.bottom, 8)
    }

    private var groupList: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(harness.groups) { g in
                let on = page.value == .bots && harness.selected == g.id
                Button { harness.selected = g.id; page.value = .bots } label: {
                    HStack(spacing: 10) {
                        Stack(bots: g.members.compactMap { harness.bot($0) }, size: 14).fixedSize().frame(minWidth: 20, alignment: .leading)
                        Text(g.name).font(.system(size: 13.5)).foregroundStyle(on ? P.cream : P.dust).lineLimit(1)
                        Spacer()
                        if harness.groupWorking(g.id) { Spinner().scaleEffect(0.7).frame(width: 12, height: 12) }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 7).fill(on ? P.ink3 : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if harness.listed.count >= 2 {
                Button {
                    let g = harness.createGroup(name: "", members: harness.listed.map(\.id))
                    harness.selected = g.id; page.value = .bots
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "person.3").font(.system(size: 11)).foregroundStyle(P.dim).frame(width: 20)
                        Text("New group chat").font(.system(size: 12.5)).foregroundStyle(P.dim)
                        Spacer()
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10).padding(.bottom, 8)
    }

    private var tomorrowDone: Bool { planner.store.load(Day.key(Day.tomorrow()))?.isApproved == true }

    private var placedIDs: Set<String> {
        let bs = planner.blocks
        return Set(bs.compactMap(\.thingsID) + bs.flatMap { $0.items ?? [] }.map(\.thingsID))
    }

    private var ago: String {
        guard let t = planner.lastSync else { return "" }
        let m = Int(Date().timeIntervalSince(t) / 60)
        return m < 1 ? "just now" : "\(m) min ago"
    }

    private func timeLabel(_ hhmm: String) -> String { Day.at(Date(), hhmm).map { Day.time.string(from: $0) } ?? hhmm }

    private func status(_ ok: Bool, _ text: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(ok ? P.free : P.dim).frame(width: 6, height: 6)
            Text(text).font(.system(size: 12)).foregroundStyle(P.dim).lineLimit(1)
        }
    }

    @ViewBuilder private func group<S: Sequence>(_ title: String, _ list: S, _ color: Color) -> some View where S.Element == PlannerTodo {
        Text(title).font(.system(size: 12)).foregroundStyle(P.dim).padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 4)
        ForEach(Array(list)) { t in TodoRow(planner: planner, todo: t, color: color, day: planner.day) }
    }
}

struct NavRow: View {
    var icon: String
    var title: String
    var detail: String? = nil
    var on: Bool
    var action: () -> Void
    @StateObject private var hover = Box(false)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 13)).frame(width: 16)
                Text(title).font(.system(size: 13.5)).lineLimit(1)
                Spacer(minLength: 4)
                if let detail { Text(detail).font(.system(size: 12).monospacedDigit()).foregroundStyle(P.dim) }
            }
            .foregroundStyle(on || hover.value ? P.cream : P.dust)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(on || hover.value ? P.ink3 : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.value = $0 }
    }
}

struct TodoRow: View {
    @ObservedObject var planner: Planner
    var todo: PlannerTodo
    var color: Color
    var day: Date
    @StateObject private var hover = Box(false)
    @StateObject private var open = Box(false)

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().strokeBorder(color, lineWidth: 1.5).frame(width: 12, height: 12).padding(.top, 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(todo.title).font(.system(size: 13)).foregroundStyle(P.cream).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 0) {
                    if let d = todo.deadline {
                        Text(todo.overdue(on: day) ? "Due \(Planner.shortDate.string(from: d))" : "Due \(Planner.shortDate.string(from: d))")
                            .foregroundStyle(todo.overdue(on: day) ? P.busy : P.dim)
                        if todo.context != nil { Text(", ").foregroundStyle(P.dim) }
                    }
                    if let c = todo.context { Text(c).foregroundStyle(P.dim) }
                }
                .font(.system(size: 11.5))
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(Day.duration(todo.guessMinutes)).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(P.dim).padding(.top, 2)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 7).fill(hover.value || open.value ? P.ink2 : .clear))
        .contentShape(Rectangle())
        .onHover { hover.value = $0 }
        .onTapGesture { open.value = true }
        .onDrag { NSItemProvider(object: todo.id as NSString) }
        .popover(isPresented: Binding(get: { open.value }, set: { open.value = $0 }), arrowEdge: .trailing) {
            TodoActions(planner: planner, todo: todo, day: day) { open.value = false }
        }
        .help("Click for actions")
    }
}

/// What you can do with a to-do straight from the left panel.
struct TodoActions: View {
    @ObservedObject var planner: Planner
    var todo: PlannerTodo
    var day: Date
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(todo.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(P.cream).fixedSize(horizontal: false, vertical: true)
                Text(meta).font(.system(size: 12)).foregroundStyle(todo.overdue(on: day) ? P.busy : P.dim)
                if !todo.notes.isEmpty {
                    Text(todo.notes).font(.system(size: 12.5)).foregroundStyle(P.dust).lineLimit(4).padding(.top, 4)
                }
            }
            .padding(16)
            Rectangle().fill(P.rule).frame(height: 1)
            VStack(alignment: .leading, spacing: 8) {
                Text("Focus now").font(.system(size: 12)).foregroundStyle(P.dim)
                HStack(spacing: 8) {
                    ForEach([25, 50], id: \.self) { m in
                        PButton("\(m) min", m == 50 ? .primary : .normal) { planner.focus(on: todo, minutes: m); close() }
                    }
                    Text("Runs in the menu bar").font(.system(size: 11.5)).foregroundStyle(P.dim)
                }
            }
            .padding(16)
            Rectangle().fill(P.rule).frame(height: 1)
            VStack(spacing: 2) {
                ActionRow(icon: "checkmark.circle", title: "Mark as done") { planner.complete(todo); close() }
                ActionRow(icon: "calendar.badge.plus", title: Calendar.current.isDateInToday(day) ? "Find a time today" : "Find a time on this day") { planner.findTime(for: todo); close() }
                ActionRow(icon: "arrow.up.forward.square", title: "Open in Things") { planner.openInThings(todo); close() }
                if !todo.isStudy { ActionRow(icon: "bubble.left.and.bubble.right", title: "Open Teams") { planner.openTeams(); close() } }
            }
            .padding(8)
        }
        .frame(width: 300)
        .background(P.ink1)
        .preferredColorScheme(P.scheme)
    }

    private var meta: String {
        var bits: [String] = []
        if let c = todo.context { bits.append(c) }
        if let d = todo.deadline { bits.append((todo.overdue(on: day) ? "Overdue since " : "Due ") + Planner.shortDate.string(from: d)) }
        bits.append("about \(Day.duration(todo.guessMinutes))")
        return bits.joined(separator: ", ")
    }
}

struct ActionRow: View {
    var icon: String
    var title: String
    var action: () -> Void
    @StateObject private var hover = Box(false)
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 13)).frame(width: 18).foregroundStyle(P.dust)
                Text(title).font(.system(size: 13)).foregroundStyle(P.cream)
                Spacer()
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 7).fill(hover.value ? P.ink3 : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.value = $0 }
    }
}

// MARK: - The day page

struct DayPage: View {
    @ObservedObject var planner: Planner
    @ObservedObject var model: AppModel

    var body: some View {
        let blocks = planner.blocks
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 52)
            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    (Text(weekday).font(.system(size: 26, weight: .semibold)).foregroundColor(P.cream)
                     + Text(" " + dateText).font(.system(size: 26)).foregroundColor(P.dust))
                        .tracking(-0.3)
                    Text(summary(blocks)).font(.system(size: 13)).foregroundStyle(P.dust)
                }
                Spacer()
                HStack(spacing: 2) {
                    iconButton("chevron.left", "Previous day") { planner.show(Calendar.current.date(byAdding: .day, value: -1, to: planner.day)!) }
                    iconButton("chevron.right", "Next day") { planner.show(Calendar.current.date(byAdding: .day, value: 1, to: planner.day)!) }
                }
                if !Calendar.current.isDateInToday(planner.day) {
                    PButton("Today", .quiet) { planner.show(Date()) }
                }
                PButton("Plan it for me", .quiet) { planner.planForMe(planner.day) }
                    .help("\(planner.identity.displayName) picks the times from your calendar and to-dos, with breaks and free time. You approve it first.")
                if isFuture && !planner.plan.isApproved {
                    PButton("Plan \(weekday)", .primary) { planner.beginCheckIn(for: planner.day) }
                } else {
                    PButton("Replan with \(planner.identity.displayName)") { planner.beginCheckIn(for: planner.day) }
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 16)

            HStack(spacing: 18) {
                legend(.work, "Work"); legend(.class, "Class"); legend(.study, "Tide"); legend(.todo, "To-do"); legend(.personal, "Personal")
                HStack(spacing: 7) {
                    RoundedRectangle(cornerRadius: 2).fill(.clear).frame(width: 8, height: 8)
                        .overlay(Hatch().stroke(P.dim, lineWidth: 1).clipShape(RoundedRectangle(cornerRadius: 2)))
                    Text("Break")
                }
                HStack(spacing: 7) {
                    VStack(spacing: 0) { P.busy.frame(width: 3, height: 6); P.free.frame(width: 3, height: 6) }.clipShape(RoundedRectangle(cornerRadius: 1.5))
                    Text("Teams status")
                }
                Spacer()
                if let p = planner.problem { Text(p).foregroundStyle(P.busy).lineLimit(1).help(p) }
            }
            .font(.system(size: 12))
            .foregroundStyle(P.dust)
            .padding(.horizontal, 28)
            .padding(.bottom, 14)
            Rectangle().fill(P.rule).frame(height: 1)

            if blocks.isEmpty {
                EmptyDay(planner: planner, future: isFuture).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                DayTimeline(planner: planner, blocks: blocks, day: planner.day, now: model.now) { b in planner.startBlock(b) }
            }
        }
    }

    private var isFuture: Bool { planner.day > Calendar.current.startOfDay(for: Date()) }

    private var weekday: String { DateFormatter().weekdaySymbols[Calendar.current.component(.weekday, from: planner.day) - 1] }
    private var dateText: String { let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("d MMMM"); return f.string(from: planner.day) }

    private func summary(_ blocks: [PlanBlock]) -> String {
        let live = blocks.filter { $0.state != .removed }
        func mins(_ k: Set<BlockKind>) -> Int { live.filter { k.contains($0.kind) }.reduce(0) { $0 + $1.minutes } }
        let classes = live.filter { $0.kind == .class }.count
        let meetings = live.filter { $0.isFixed && $0.kind == .work }.count
        var parts: [String] = []
        if mins([.work, .focus, .todo]) > 0 { parts.append("\(Day.duration(mins([.work, .focus, .todo]))) of work") }
        if classes > 0 { parts.append("\(classes) class\(classes == 1 ? "" : "es")") }
        if meetings > 0 { parts.append("\(meetings) meeting\(meetings == 1 ? "" : "s")") }
        if mins([.study]) > 0 { parts.append("\(Day.duration(mins([.study]))) with Tide") }
        if mins([.rest]) > 0 { parts.append("\(Day.duration(mins([.rest]))) of breaks") }
        if parts.isEmpty { return isFuture ? "Nothing planned yet." : "Nothing on the calendar." }
        let last = parts.removeLast()
        let sentence = parts.isEmpty ? last : parts.joined(separator: ", ") + " and " + last
        return sentence.prefix(1).uppercased() + sentence.dropFirst() + "."
    }

    private func legend(_ k: BlockKind, _ t: String) -> some View {
        HStack(spacing: 7) { RoundedRectangle(cornerRadius: 2).fill(P.color(k)).frame(width: 8, height: 8); Text(t) }
    }

    private func iconButton(_ name: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 12, weight: .semibold)).foregroundStyle(P.dust).frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct EmptyDay: View {
    @ObservedObject var planner: Planner
    var future: Bool
    var body: some View {
        VStack(spacing: 14) {
            WrenAvatar(size: 44)
            Text(future ? "Nothing planned yet" : "A clear day").font(.system(size: 17, weight: .semibold)).foregroundStyle(P.cream)
            Text(future ? "\(planner.identity.displayName) can work out the day from your calendar, to-dos and routines, with breaks and free time. Or answer a few questions to steer it."
                        : "\(planner.identity.displayName) can plan the rest of today around what's left, with breaks and free time.")
                .font(.system(size: 13)).foregroundStyle(P.dust).multilineTextAlignment(.center).frame(maxWidth: 340)
            HStack(spacing: 8) {
                PButton("Plan it for me", .primary) { planner.planForMe(planner.day) }
                PButton("Answer a few questions first") { planner.beginCheckIn(for: planner.day) }
            }
        }
    }
}
