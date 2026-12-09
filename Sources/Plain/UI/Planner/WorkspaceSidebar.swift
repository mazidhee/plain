import SwiftUI

/// The window's left side: where to go, and the to-dos that don't have a time yet. It folds down to a
/// rail of icons (⌃⌘S) when you want the day to have the room.
struct WorkspaceSidebar: View {
    @ObservedObject var planner: Planner
    @ObservedObject var page: Box<PlannerPage>
    @ObservedObject var harness = Harness.shared
    var collapsed: Bool
    var toggle: () -> Void
    @AppStorage("backlogFilter") private var filter = "all"
    @StateObject private var query = Box("")
    @StateObject private var moreOpen = Box(false)

    var body: some View {
        Group {
            if collapsed { rail } else { full }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(P.ink1)
    }

    // MARK: Expanded

    private var full: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 50)
            SectionLabel("Your day").padding(.horizontal, 18).padding(.bottom, 4)
            VStack(spacing: 1) {
                ForEach(planDestinations, id: \.page.rawValue) { d in
                    SideNavRow(icon: d.icon, title: d.title, badge: d.badge, on: page.value == d.page) { page.value = d.page }
                }
            }
            .padding(.horizontal, 10)
            Button {
                withAnimation(.snappy(duration: 0.2)) { moreOpen.value.toggle() }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)).frame(width: 16)
                    Text("More").font(.system(size: 13, weight: .medium))
                    Spacer()
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(moreOpen.value ? 180 : 0))
                }
                .foregroundStyle(moreOpen.value || isMorePage ? P.cream : P.dust)
                .padding(.horizontal, 8).frame(height: 32)
                .background(RoundedRectangle(cornerRadius: P.r(6), style: .continuous).fill(isMorePage ? P.ink3 : .clear))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 10).padding(.top, 4)
            if moreOpen.value {
                VStack(spacing: 1) {
                    ForEach(moreDestinations, id: \.page.rawValue) { d in
                        SideNavRow(icon: d.icon, title: d.title, badge: d.badge, on: page.value == d.page) { page.value = d.page }
                    }
                }
                .padding(.horizontal, 10)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            Button("", action: { planner.newChat(); page.value = .chat }).keyboardShortcut("n", modifiers: .command).opacity(0).frame(width: 0, height: 0)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SidebarChats(planner: planner, page: page).padding(.horizontal, 10).padding(.top, 10)
                    if harness.showBots { agents.padding(.top, 14) }
                }
            }
            .scrollIndicators(.never).padding(.top, 4)
            .frame(maxHeight: .infinity)
            footer
        }
        .onAppear { if isMorePage { moreOpen.value = true } }
        .onChange(of: page.value) { _, p in
            if moreDestinations.contains(where: { $0.page == p }) { moreOpen.value = true }
        }
    }

    private var planTomorrow: some View {
        Button {
            page.value = .day
            if tomorrowDone { planner.show(Day.tomorrow()) } else { planner.beginCheckIn() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: tomorrowDone ? "checkmark.circle.fill" : "moon.stars").font(.system(size: 13, weight: .medium))
                    .foregroundStyle(tomorrowDone ? P.free : P.lamp).frame(width: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tomorrowDone ? "Tomorrow is planned" : "Plan tomorrow").font(.system(size: 13, weight: .medium)).foregroundStyle(P.cream)
                    Text(tomorrowDone ? "Open it" : "Check-in at \(timeLabel(planner.settings.checkInTime))").font(.system(size: 11.5)).foregroundStyle(P.dim)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(P.dim)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: P.r(9), style: .continuous).fill(P.ink2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Agents

    private var agents: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Agents").font(.system(size: 12, weight: .semibold)).foregroundStyle(P.dust)
                Spacer()
                Button { harness.selected = nil; page.value = .bots } label: {
                    Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(P.dim).frame(width: 22, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("New bot")
            }
            .padding(.horizontal, 10).padding(.bottom, 2)
            ForEach(harness.listed) { b in
                let on = page.value == .bots && harness.selected == b.id
                Button { harness.selected = b.id; page.value = .bots } label: {
                    HStack(spacing: 10) {
                        BotAvatar(bot: b, size: 18)
                        Text(b.name).font(.system(size: 13)).foregroundStyle(on ? P.cream : P.dust).lineLimit(1)
                        Spacer()
                        if harness.needsYou(b.id) { Circle().fill(P.lamp).frame(width: 7, height: 7).help("Needs you") }
                        else if harness.isWorking(b.id) { Spinner().scaleEffect(0.7).frame(width: 12, height: 12) }
                        else if harness.unread.contains(b.id) { Circle().fill(P.cream.opacity(0.7)).frame(width: 6, height: 6) }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: P.r(7), style: .continuous).fill(on ? P.ink3 : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            ForEach(harness.groups) { g in
                let on = page.value == .bots && harness.selected == g.id
                Button { harness.selected = g.id; page.value = .bots } label: {
                    HStack(spacing: 10) {
                        Stack(bots: g.members.compactMap { harness.bot($0) }, size: 13).fixedSize().frame(minWidth: 18, alignment: .leading)
                        Text(g.name).font(.system(size: 13)).foregroundStyle(on ? P.cream : P.dust).lineLimit(1)
                        Spacer()
                        if harness.groupWorking(g.id) { Spinner().scaleEffect(0.7).frame(width: 12, height: 12) }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: P.r(7), style: .continuous).fill(on ? P.ink3 : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
    }

    // MARK: Unscheduled to-dos

    private var backlog: some View {
        let open = unscheduled
        let shown = open.filter { t in
            (filter == "all" || (filter == "study") == t.isStudy)
                && (query.value.count < 2 || t.title.localizedCaseInsensitiveContains(query.value) || (t.context ?? "").localizedCaseInsensitiveContains(query.value))
        }
        let overdue = shown.filter { $0.overdue(on: planner.day) || $0.isUrgent }
        let soon = shown.filter { t in !overdue.contains(t) && (t.deadline.map { $0 <= Calendar.current.date(byAdding: .day, value: 3, to: planner.day)! } ?? false || t.isImportant) }
        let rest = shown.filter { t in !overdue.contains(t) && !soon.contains(t) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Unscheduled").font(.system(size: 13, weight: .semibold)).foregroundStyle(P.cream)
                Text("\(open.count)").font(.system(size: 12).monospacedDigit()).foregroundStyle(P.dim)
                Spacer()
            }
            .padding(.horizontal, 20).padding(.top, 14)
            Text("Open to-dos without a time on \(Calendar.current.isDateInToday(planner.day) ? "today" : Day.dayLabel(planner.day))")
                .font(.system(size: 11.5)).foregroundStyle(P.dim)
                .padding(.horizontal, 20).padding(.top, 2)
            HStack(spacing: 6) {
                FilterTab(title: "All", on: filter == "all") { filter = "all" }
                FilterTab(title: "Work", on: filter == "work") { filter = "work" }
                FilterTab(title: "Study", on: filter == "study") { filter = "study" }
                Spacer()
            }
            .padding(.horizontal, 18).padding(.top, 10)
            SearchField(text: query).padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 4)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !planner.thingsOK {
                        hint("Things 4 isn't open", "Open it and your to-dos appear here.", symbol: "exclamationmark.circle")
                    } else if open.isEmpty {
                        hint("Everything has a time", "New to-dos from Things land here until they're planned.", symbol: "checkmark.seal")
                    } else if shown.isEmpty {
                        hint("Nothing matches", "Try another word or filter.", symbol: "magnifyingglass")
                    }
                    section("Needs attention", overdue, tint: P.busy)
                    section("Due soon", soon, tint: P.lamp)
                    section("Anytime", rest, tint: P.dim)
                    if filter != "study", !planner.routines.isEmpty, query.value.count < 2 {
                        SidebarHeading(title: "Routines", count: planner.routines.count, tint: P.color(.personal))
                        ForEach(planner.routines) { r in LifeRoutineRow(routine: r) }
                    }
                }
                .padding(.horizontal, 10).padding(.bottom, 14)
                .animation(.smooth(duration: 0.3), value: shown.map(\.id))
            }
            .scrollIndicators(.never)
        }
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder private func section(_ title: String, _ list: [PlannerTodo], tint: Color) -> some View {
        if !list.isEmpty {
            SidebarHeading(title: title, count: list.count, tint: tint)
            ForEach(list.prefix(30)) { t in BacklogRow(planner: planner, todo: t, day: planner.day) }
        }
    }

    private func hint(_ title: String, _ body: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).font(.system(size: 13)).foregroundStyle(P.dim).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(P.dust)
                Text(body).font(.system(size: 12)).foregroundStyle(P.dim).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 12)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Text(String(planner.identity.displayName.prefix(1)).uppercased())
                .font(.system(size: 9, weight: .semibold)).foregroundStyle(P.lamp)
                .frame(width: 20, height: 20).background(RoundedRectangle(cornerRadius: 3).fill(P.lamp.opacity(0.22)))
                .help(planner.identity.displayName)
            Rectangle().fill(P.rule2).frame(width: 1, height: 12)
            Circle().fill(planner.accounts.isEmpty || !planner.thingsOK ? P.dim : P.free).frame(width: 6, height: 6).help(syncHelp + "\n" + syncLine)
            Spacer()
            RailIcon(symbol: P.current.dark ? "sun.max" : "moon", help: P.current.dark ? "Light" : "Dark") { flipTheme() }
            RailIcon(symbol: "gearshape", help: "Settings", on: page.value == .connections) { page.value = .connections }
            RailIcon(symbol: "sidebar.left", help: "Hide the sidebar (⌃⌘S)", action: toggle)
        }
        .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 8)
    }

    /// Light ↔ dark within the same look.
    private func flipTheme() {
        let s = ThemeStore.shared
        let pairs: [(PTheme, PTheme)] = [(.nous, .nousDark), (.hearth, .hearthDark), (.almanac, .almanacDark), (.paper, .ember), (.daylight, .graphite)]
        if let p = pairs.first(where: { $0.0 == s.theme }) { s.theme = p.1 }
        else if let p = pairs.first(where: { $0.1 == s.theme }) { s.theme = p.0 }
        else { s.theme = P.current.dark ? .nous : .nousDark }
    }

    // MARK: Collapsed

    private var rail: some View {
        VStack(spacing: 6) {
            Color.clear.frame(height: 50)
            ForEach(destinations, id: \.page.rawValue) { d in
                RailIcon(symbol: d.icon, help: d.title, on: page.value == d.page, badge: d.badge) { page.value = d.page }
            }
            Rectangle().fill(P.rule).frame(width: 28, height: 1).padding(.vertical, 6)
            RailIcon(symbol: "ellipsis", help: "Show more pages", action: toggle)
            RailIcon(symbol: tomorrowDone ? "checkmark.circle" : "moon.stars", help: tomorrowDone ? "Tomorrow is planned" : "Plan tomorrow") {
                page.value = .day
                if tomorrowDone { planner.show(Day.tomorrow()) } else { planner.beginCheckIn() }
            }
            RailIcon(symbol: "tray.full", help: "\(unscheduled.count) unscheduled to-dos", badge: unscheduled.isEmpty ? nil : "\(unscheduled.count)", action: toggle)
            Spacer()
            RailIcon(symbol: "gearshape", help: "Settings", on: page.value == .connections) { page.value = .connections }
            RailIcon(symbol: "sidebar.left", help: "Show the sidebar (⌃⌘S)", action: toggle).padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Data

    private struct Destination { var page: PlannerPage; var icon: String; var title: String; var badge: String? }

    private var planDestinations: [Destination] {
        let overdueCount = planner.todos.filter { $0.overdue(on: Date()) }.count
        let delegatedCount = ThingsDelegation.partition(planner.todos).forPlain.count
        let tasksBadge: String? = overdueCount > 0 ? "\(overdueCount)" : (delegatedCount > 0 ? "\(delegatedCount)" : nil)
        return [
            Destination(page: .day, icon: "calendar", title: "Today", badge: nil),
            Destination(page: .schedule, icon: "calendar.day.timeline.left", title: "Schedule", badge: nil),
            Destination(page: .todos, icon: "checklist", title: "Tasks", badge: tasksBadge),
        ]
    }

    private var moreDestinations: [Destination] {
        let needsCount = NeedsYouPage.cachedBadgeCount()
        var items = [
            Destination(page: .brief, icon: "newspaper", title: "Brief", badge: nil),
            Destination(page: .needsYou, icon: "checkmark.shield", title: "Needs You", badge: needsCount == 0 ? nil : "\(needsCount)"),
            Destination(page: .people, icon: "person.2", title: "People", badge: nil),
            Destination(page: .school, icon: "graduationcap", title: "School", badge: nil),
            Destination(page: .mail, icon: "tray", title: "Mail", badge: planner.mailToAnswer.isEmpty ? nil : "\(planner.mailToAnswer.count)"),
            Destination(page: .memory, icon: "brain", title: "Memory", badge: nil),
            Destination(page: .stats, icon: "chart.bar", title: "Stats", badge: nil),
            Destination(page: .review, icon: "checkmark.rectangle", title: "Review", badge: nil),
            Destination(page: .home, icon: "house", title: "Home", badge: nil),
            Destination(page: .connections, icon: "gearshape", title: "Settings", badge: nil),
        ]
        if harness.showBots || taskBadge != nil {
            items.append(Destination(page: .bots, icon: "square.stack", title: "Bots", badge: taskBadge))
            items.append(Destination(page: .tasks, icon: "list.bullet.rectangle", title: "Agent runs", badge: taskBadge))
        }
        return items
    }

    private var destinations: [Destination] { planDestinations + [Destination(page: .chat, icon: "bubble.left.and.bubble.right", title: "Chats", badge: nil)] }
    private var isMorePage: Bool { moreDestinations.contains { $0.page == page.value } }

    private var unscheduled: [PlannerTodo] {
        let bs = planner.blocks
        let placed = Set(bs.compactMap(\.thingsID) + bs.flatMap { $0.items ?? [] }.map(\.thingsID))
        return planner.rankTodos(planner.todos, on: planner.day).filter { !placed.contains($0.id) }
    }

    private var taskBadge: String? {
        let n = harness.runs.filter { $0.status == .running || $0.status == .needsYou }.count
        return n == 0 ? nil : "\(n)"
    }

    private var tomorrowDone: Bool { planner.store.load(Day.key(Day.tomorrow()))?.isApproved == true }
    private func timeLabel(_ hhmm: String) -> String { Day.at(Date(), hhmm).map { Day.time.string(from: $0) } ?? hhmm }

    private var syncLine: String {
        if planner.accounts.isEmpty { return planner.thingsOK ? "No calendar yet" : "Not connected" }
        guard let t = planner.lastSync else { return "Syncing" }
        let m = Int(Date().timeIntervalSince(t) / 60)
        return m < 1 ? "Synced just now" : "Synced \(m) min ago"
    }

    private var syncHelp: String {
        [planner.accounts.isEmpty ? "No calendar connected" : "Calendar connected",
         planner.thingsOK ? (planner.tideOK ? "Things 4 and Tide are open" : "Things 4 is open") : "Things 4 isn't running"].joined(separator: "\n")
    }
}

// MARK: - Pieces

struct SideNavRow: View {
    var icon: String
    var title: String
    var badge: String?
    var on: Bool
    var keys: String? = nil
    var action: () -> Void
    @StateObject private var hover = Box(false)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 13)).frame(width: 16)
                    .foregroundStyle((on ? P.cream : P.dust).opacity(0.8))
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(on || hover.value ? P.cream : P.dust)
                Spacer(minLength: 4)
                if let keys {
                    Text(keys).font(.system(size: 10, weight: .medium)).foregroundStyle(P.dim)
                        .padding(.horizontal, 4).frame(height: 15)
                        .background(RoundedRectangle(cornerRadius: 3).fill(P.ink3))
                        .opacity(0.8)
                }
                if let badge {
                    Text(badge).font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(P.lampInk)
                        .padding(.horizontal, 6).frame(minWidth: 18, minHeight: 16).background(RoundedRectangle(cornerRadius: Radius.pill).fill(P.lamp))
                }
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: P.r(5), style: .continuous).fill(on ? P.ink3 : hover.value ? P.ink2 : .clear))
            .overlay(RoundedRectangle(cornerRadius: P.r(5), style: .continuous).strokeBorder(on ? P.rule2 : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.snappy(duration: 0.1)) { hover.value = h } }
    }
}

/// An icon button for the rails, with an optional count.
struct RailIcon: View {
    var symbol: String
    var help: String
    var on = false
    var badge: String? = nil
    var action: () -> Void
    @StateObject private var hover = Box(false)

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? P.lamp : hover.value ? P.cream : P.dust)
                .frame(width: 34, height: 32)
                .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(on ? P.ink3 : hover.value ? P.ink2 : .clear))
                .overlay(alignment: .topTrailing) {
                    if let badge {
                        Text(badge).font(.system(size: 9.5, weight: .bold).monospacedDigit()).foregroundStyle(P.lampInk)
                            .padding(.horizontal, 4).frame(minWidth: 15, minHeight: 15).background(Capsule().fill(P.lamp))
                            .offset(x: 4, y: -3)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.snappy(duration: 0.15)) { hover.value = h } }
        .help(help)
    }
}

struct FilterTab: View {
    var title: String
    var on: Bool
    var action: () -> Void
    var body: some View {
        Button(action: { withAnimation(.snappy(duration: 0.2)) { action() } }) {
            Text(title).font(.system(size: 12, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? P.cream : P.dim)
                .padding(.horizontal, 10).frame(height: 24)
                .background(Capsule().fill(on ? P.ink3 : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct SearchField: View {
    @ObservedObject var text: Box<String>
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(P.dim)
            TextField("Filter to-dos", text: $text.value)
                .textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(P.cream)
            if !text.value.isEmpty {
                Button { text.value = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(P.dim) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9).frame(height: 28)
        .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.ink2))
    }
}

/// A sidebar group heading: in the caps style, Hermes' dithered square and small capitals (the group's
/// colour stays as a dot on the right), else a dot and the title.
struct SidebarHeading: View {
    var title: String
    var count: Int
    var tint: Color
    var body: some View {
        HStack(spacing: 6) {
            if P.style.capsLabels {
                SectionLabel(title, count: "\(count)")
                Spacer()
                Circle().fill(tint).frame(width: 6, height: 6)
            } else {
                Circle().fill(tint).frame(width: 6, height: 6)
                Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(P.dust)
                Text("\(count)").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(P.dim)
                Spacer()
            }
        }
        .padding(.horizontal, 10).padding(.top, 14).padding(.bottom, 4)
    }
}

/// One unscheduled to-do: tick it off, see when it's due, find it a time or focus on it now.
struct BacklogRow: View {
    @ObservedObject var planner: Planner
    var todo: PlannerTodo
    var day: Date
    @StateObject private var hover = Box(false)
    @StateObject private var open = Box(false)
    @StateObject private var ticked = Box(false)

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            TickBox(done: ticked.value, color: todo.isStudy ? P.color(.study) : P.color(.todo), size: 15) {
                ticked.value = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { planner.complete(todo) }
            }
            .padding(.top, -2)
            VStack(alignment: .leading, spacing: 4) {
                Text(todo.title).font(.system(size: 13)).foregroundStyle(ticked.value ? P.dim : P.cream)
                    .strikethrough(ticked.value, color: P.dim)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    // One flag at most: overdue says more than important.
                    if let d = todo.deadline, todo.overdue(on: day) {
                        tag("Overdue \(Planner.shortDate.string(from: d))", P.busy)
                    } else {
                        if todo.isUrgent { tag("Urgent", P.busy) } else if todo.isImportant { tag("Important", P.lamp) }
                        if let d = todo.deadline { tag("Due \(Planner.shortDate.string(from: d))", P.dust) }
                    }
                    if let c = todo.context { Text(c).font(.system(size: 11.5)).foregroundStyle(P.dim).lineLimit(1).layoutPriority(-1) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 4)
            if hover.value && !ticked.value {
                HStack(spacing: 2) {
                    mini("calendar.badge.plus", "Find a time") { planner.findTime(for: todo) }
                    mini("play.fill", "Focus for 25 minutes") { planner.focus(on: todo, minutes: 25) }
                }
                .transition(.opacity)
            } else {
                Text(Day.duration(todo.guessMinutes)).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(P.dim).padding(.top, 1)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: P.r(9), style: .continuous).fill(hover.value || open.value ? P.ink2 : .clear))
        .contentShape(Rectangle())
        .onHover { h in withAnimation(.snappy(duration: 0.15)) { hover.value = h } }
        .onTapGesture { open.value = true }
        .onDrag { NSItemProvider(object: todo.id as NSString) }
        .popover(isPresented: Binding(get: { open.value }, set: { open.value = $0 }), arrowEdge: .trailing) {
            TodoActions(planner: planner, todo: todo, day: day) { open.value = false }
        }
        .opacity(ticked.value ? 0.7 : 1)
    }

    private func tag(_ s: String, _ c: Color) -> some View {
        Text(s).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(c)
            .padding(.horizontal, 6).frame(height: 17)
            .background(Capsule().fill(c.opacity(0.13)))
            .fixedSize()
    }

    private func mini(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(P.cream)
                .frame(width: 24, height: 24).background(RoundedRectangle(cornerRadius: P.r(6), style: .continuous).fill(P.ink3))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
    }
}

struct LifeRoutineRow: View {
    var routine: Routine
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: routine.when == .morning ? "sunrise" : routine.when == .evening ? "moon" : "repeat")
                .font(.system(size: 11)).foregroundStyle(P.color(.personal)).frame(width: 15)
            Text(routine.title).font(.system(size: 13)).foregroundStyle(P.cream).lineLimit(1)
            Spacer()
            Text("\(Day.duration(routine.minutes)) · \(routine.when.rawValue)").font(.system(size: 11.5)).foregroundStyle(P.dim)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
    }
}
