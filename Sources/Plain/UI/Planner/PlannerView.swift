import SwiftUI

enum PlannerPage: String { case home, todos, day, brief, schedule, school, memory, chat, mail, review, bots, tasks, connections, stats, needsYou, people }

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

    @AppStorage("sidebarCollapsed") private var sidebarCollapsed = false
    @AppStorage("wrenCollapsed") private var wrenCollapsed = false
    /// On a narrow window Wren starts tucked and floats over the page when opened.
    @StateObject private var narrowOpen = Box(false)

    var body: some View {
        GeometryReader { geo in layout(geo.size.width) }
            .ignoresSafeArea(.container, edges: .top)
    }

    private func toggleSidebar() { withAnimation(.smooth(duration: 0.32)) { sidebarCollapsed.toggle() } }
    private func toggleWren() { withAnimation(.smooth(duration: 0.32)) { wrenCollapsed.toggle() } }

    /// The sidebar, the page, and Wren. Either side folds to a rail; on a narrow window an open Wren
    /// floats over the page instead of squeezing it.
    @ViewBuilder private func layout(_ width: CGFloat) -> some View {
        let sidebar: CGFloat = sidebarCollapsed ? 60 : (width < 1180 ? 236 : 264)
        let side: CGFloat = width < 1320 ? 320 : 368
        let narrow = width < 1120
        let wrenHere = page.value != .home && page.value != .todos && page.value != .school && page.value != .stats && page.value != .tasks && page.value != .chat && page.value != .bots && page.value != .needsYou && page.value != .people
        ZStack(alignment: .trailing) {
            HStack(spacing: 0) {
                WorkspaceSidebar(planner: planner, page: page, collapsed: sidebarCollapsed, toggle: toggleSidebar)
                    .frame(width: sidebar)
                    .clipped()
                Rectangle().fill(P.rule).frame(width: 1)
                VStack(spacing: 0) {
                TopTabs(page: page)
                if page.value != .chat { Butterbar(planner: planner) }
                Group {
                    switch page.value {
                    case .home: HomeDeskPage(planner: planner) { page.value = $0 }
                    case .todos: TasksBoard(planner: planner) { page.value = $0 }
                    case .day: TodayPage(planner: planner, model: model)
                    case .brief: BriefPage(planner: planner) { page.value = .day }
                    case .schedule: SchedulePage(planner: planner)
                    case .school: LearningPage(planner: planner) { q in planner.newChat(); planner.send(q); page.value = .chat }
                    case .memory: MemoryPage(planner: planner)
                    case .chat: ChatPage(planner: planner)
                    case .mail: MailPage(planner: planner)
                    case .review: ReviewPage(planner: planner)
                    case .bots: BotsPage(harness: harness, planner: planner)
                    case .tasks: TasksPage(harness: harness) { id in harness.selected = id; page.value = .bots }
                    case .connections: ConnectionsPage(planner: planner)
                    case .stats: DashboardView(model: model, data: dashboard).onAppear { dashboard.load() }
                    case .needsYou: NeedsYouPage(planner: planner) { q in planner.newChat(); planner.send(q); page.value = .chat }
                    case .people: PeoplePage(planner: planner) { q in planner.newChat(); planner.send(q); page.value = .chat }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if page.value == .chat {
                    // Chats live in the sidebar now, as in Hermes.
                } else if page.value == .bots {
                    if let id = harness.selected, let b = harness.bot(id) {
                        Rectangle().fill(P.rule).frame(width: 1)
                        BotDetails(harness: harness, bot: b).frame(width: 300)
                    } else if let id = harness.selected, let g = harness.group(id) {
                        Rectangle().fill(P.rule).frame(width: 1)
                        GroupDetails(harness: harness, group: g).frame(width: 300)
                    }
                } else if wrenHere {
                    Rectangle().fill(P.rule).frame(width: 1)
                    wren(collapsed: wrenCollapsed || narrow, narrow: narrow).frame(width: wrenCollapsed || narrow ? 56 : side).clipped()
                }
            }
            .background(P.ink0)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if page.value != .chat {
                    PlainStatusBar(planner: planner, open: { page.value = $0 })
                }
            }
            if narrow && wrenHere && narrowOpen.value {
                wren(collapsed: false, narrow: true)
                    .frame(width: min(360, width - 120))
                    .overlay(alignment: .leading) { Rectangle().fill(P.rule2).frame(width: 1) }
                    .shadow(color: .black.opacity(0.35), radius: 24, x: -6)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            // Keyboard: ⌃⌘S folds the sidebar, ⌥⌘0 folds Wren.
            Group {
                Button("", action: toggleSidebar).keyboardShortcut("s", modifiers: [.control, .command])
                Button("", action: toggleWren).keyboardShortcut("0", modifiers: [.option, .command])
            }
            .opacity(0).frame(width: 0, height: 0).allowsHitTesting(false)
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
        .id(theme.key)
        .onReceive(DistributedNotificationCenter.default().publisher(for: Notification.Name("AppleInterfaceThemeChangedNotification"))) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { theme.refresh() }
        }
    }
}

extension PlannerView {
    fileprivate func wren(collapsed: Bool, narrow: Bool = false) -> some View {
        WrenPanel(planner: planner, model: model, collapsed: collapsed,
                  toggle: { withAnimation(.smooth(duration: 0.32)) { if narrow { narrowOpen.value.toggle() } else { wrenCollapsed.toggle() } } },
                  openChats: { page.value = .chat }, openToday: { page.value = .day })
    }
}

// MARK: - To-do actions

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
            .background(RoundedRectangle(cornerRadius: P.r(7)).fill(hover.value ? P.ink3 : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.value = $0 }
    }
}

// MARK: - The day page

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
