import SwiftUI

/// Every open to-do in one place, sorted by what needs you: overdue and urgent, on today's plan, due soon,
/// and the rest. Tick it, find it a time, focus on it now, push it to later, or have Wren get it ready.
/// Where Wren sees signs you've already done it (Claude Code, git, the browser), it says so.
struct TasksBoard: View {
    @ObservedObject var planner: Planner
    var go: (PlannerPage) -> Void
    @StateObject private var filter = Box("all")
    @StateObject private var query = Box("")
    @StateObject private var newTask = Box("")
    @StateObject private var evidence = Box<[String: String]>([:])
    @StateObject private var ticked = Box(Set<String>())

    var body: some View {
        let today = Calendar.current.startOfDay(for: Date())
        let blocks = planner.store.load(Day.key(today))?.blocks ?? []
        let onPlan = Dictionary(blocks.flatMap { b in (b.thingsIDs).map { ($0, b.start) } }, uniquingKeysWith: { a, _ in a })
        let all = planner.rankTodos(planner.todos, on: today).filter { !ticked.value.contains($0.id) }
        let shown = all.filter { t in
            let f = filter.value
            let okF = f == "all" || (f == "study" && t.isStudy) || (f == "work" && !t.isStudy && t.area != nil) || (f == "personal" && t.area == nil && !t.isStudy)
            let q = query.value.lowercased()
            return okF && (q.count < 2 || t.title.lowercased().contains(q) || (t.context ?? "").lowercased().contains(q))
        }
        let urgent = shown.filter { $0.overdue(on: today) || $0.isUrgent }
        let planned = shown.filter { !urgent.contains($0) && onPlan[$0.id] != nil }
        let soon = shown.filter { t in !urgent.contains(t) && onPlan[t.id] == nil && ((t.deadline.map { $0 <= Calendar.current.date(byAdding: .day, value: 3, to: today)! } ?? false) || t.isImportant) }
        let rest = shown.filter { t in !urgent.contains(t) && onPlan[t.id] == nil && !soon.contains(t) }

        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 14)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Tasks").font(.system(size: 26, weight: .bold)).tracking(-0.4).foregroundStyle(P.cream)
                Text("\(all.count) open, all in one place").font(.system(size: 15)).foregroundStyle(P.dust)
                Spacer()
                PButton("Plan them into my day", .normal) { planner.newChat(); planner.send("Plan the rest of today for me properly, fitting in the most pressing of my open to-dos."); go(.chat) }
            }
            .padding(.horizontal, 32).padding(.bottom, 16)
            Rectangle().fill(P.rule).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    addRow
                    HStack(spacing: 6) {
                        ForEach([("all", "All"), ("work", "Work"), ("study", "Study"), ("personal", "Personal")], id: \.0) { k, label in
                            Button { filter.value = k } label: {
                                Text(label).font(.system(size: 12, weight: filter.value == k ? .semibold : .regular))
                                    .foregroundStyle(filter.value == k ? P.cream : P.dust)
                                    .padding(.horizontal, 11).frame(height: 26)
                                    .background(RoundedRectangle(cornerRadius: Radius.pill, style: .continuous).fill(filter.value == k ? P.ink3 : .clear))
                                    .overlay(RoundedRectangle(cornerRadius: Radius.pill, style: .continuous).strokeBorder(filter.value == k ? P.rule2 : P.rule))
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(P.dim)
                            TextField("", text: $query.value, prompt: Text("Find a task").foregroundColor(P.dim)).textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(P.cream)
                        }
                        .padding(.horizontal, 10).frame(width: 220, height: 28)
                        .background(RoundedRectangle(cornerRadius: P.r(8)).fill(P.ink2))
                        .overlay(RoundedRectangle(cornerRadius: P.r(8)).strokeBorder(P.rule))
                    }
                    if !planner.thingsOK {
                        Text("Things 4 isn't open. Open it and your to-dos appear here.").font(.system(size: 13)).foregroundStyle(P.dust)
                    } else if shown.isEmpty {
                        Text(all.isEmpty ? "Nothing open. A clear desk." : "Nothing matches.").font(.system(size: 13)).foregroundStyle(P.dust)
                    }
                    section("Needs attention", urgent, onPlan, tint: P.busy)
                    section("On today's plan", planned, onPlan, tint: P.lamp)
                    section("Due soon", soon, onPlan, tint: Color(hex: 0xD97706))
                    section("Anytime", rest, onPlan, tint: P.dim)
                }
                .padding(.horizontal, 32).padding(.vertical, 22)
                .frame(maxWidth: 920, alignment: .leading).frame(maxWidth: .infinity)
            }
            .scrollIndicators(.never)
        }
        .task(id: planner.todos.count) { await lookForDoneWork(Array(all.prefix(30))) }
    }

    // MARK: New task

    private var addRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus").font(.system(size: 13, weight: .semibold)).foregroundStyle(P.lamp)
            TextField("", text: $newTask.value, prompt: Text("New task, e.g. \"Send Leke the report tomorrow\"").foregroundColor(P.dim))
                .textFieldStyle(.plain).font(.system(size: 14)).foregroundStyle(P.cream)
                .onSubmit { add() }
            if !newTask.value.isEmpty { Text("Return to add").font(.system(size: 11)).foregroundStyle(P.dim) }
        }
        .padding(.horizontal, 14).frame(height: 44)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule2))
    }

    private func add() {
        let t = newTask.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        newTask.value = ""
        var body: [String: Any] = ["title": t]
        let low = t.lowercased()
        if low.contains("tomorrow") { body["when"] = "tomorrow" } else if low.contains("today") || low.contains("tonight") { body["when"] = "today" }
        Task { _ = try? await planner.things.create(body); _ = await planner.refreshTodos() }
    }

    // MARK: Sections

    @ViewBuilder private func section(_ title: String, _ list: [PlannerTodo], _ onPlan: [String: Date], tint: Color) -> some View {
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    SectionLabel(title, count: "\(list.count)")
                    Spacer()
                    Circle().fill(tint).frame(width: 6, height: 6)
                }
                VStack(spacing: 0) {
                    ForEach(Array(list.prefix(60).enumerated()), id: \.element.id) { i, t in
                        TaskLine(planner: planner, todo: t, plannedAt: onPlan[t.id], done: evidence.value[t.id], go: go) {
                            ticked.value.insert(t.id)
                        }
                        if i < min(list.count, 60) - 1 { Rectangle().fill(P.rule).frame(height: 1).padding(.leading, 40) }
                    }
                }
                .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
                .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
            }
        }
    }

    /// Signs of work already done, looked up once in the background for the top tasks.
    private func lookForDoneWork(_ list: [PlannerTodo]) async {
        let found = await Task.detached { () -> [String: String] in
            var out: [String: String] = [:]
            for t in list {
                if let h = WorkEvidence.find(t.title, days: 5).first { out[t.id] = "\(h.source), \(Day.dayLabel(h.when))" }
            }
            return out
        }.value
        await MainActor.run { evidence.value = found }
    }
}

/// One task: tick, the title and what it belongs to, when it's due or planned, and actions on hover.
struct TaskLine: View {
    @ObservedObject var planner: Planner
    var todo: PlannerTodo
    var plannedAt: Date?
    var done: String?
    var go: (PlannerPage) -> Void
    var ticked: () -> Void
    @StateObject private var hover = Box(false)

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            TickBox(done: false, color: todo.isStudy ? P.color(.study) : P.color(.todo), size: 16) {
                ticked()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { planner.complete(todo) }
            }
            .padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(todo.title).font(.system(size: 13.5)).foregroundStyle(P.cream).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    if let c = todo.context { chip(c, P.dust) }
                    if let d = todo.deadline {
                        chip(todo.overdue(on: Date()) ? "Overdue \(Day.dayLabel(d))" : "Due \(Day.dayLabel(d))", todo.overdue(on: Date()) ? P.busy : Color(hex: 0xD97706))
                    }
                    if let p = plannedAt { chip("Planned \(Day.time.string(from: p))", P.lamp) }
                    if todo.trackedMinutes > 0 { chip("\(Day.duration(todo.trackedMinutes)) so far", P.dim) }
                    if let done {
                        Button { planner.newChat(); planner.send("Is \"\(todo.title)\" done? I see signs of it in \(done)."); go(.chat) } label: {
                            Label("Looks done? \(done)", systemImage: "checkmark.seal").font(.system(size: 11)).foregroundStyle(P.free)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Spacer(minLength: 8)
            if hover.value {
                HStack(spacing: 2) {
                    act("calendar.badge.plus", "Find a time today") { planner.findTime(for: todo) }
                    act("play.fill", "Focus on it for 25 minutes") { planner.focus(on: todo, minutes: 25) }
                    act("sparkles", "Have Wren get it ready: gather context and draft what it can") {
                        planner.newChat()
                        planner.send("Get \"\(todo.title)\" ready for me: gather what's relevant (mail, Teams, chats, files, my notes) and draft what you can, so it's ready when I start. Don't send anything.")
                        go(.chat)
                    }
                    Menu {
                        Button("Tomorrow") { snooze(1) }
                        Button("This weekend") { snooze(weekend()) }
                        Button("Next week") { snooze(7) }
                    } label: { Image(systemName: "moon.zzz").font(.system(size: 12)).foregroundStyle(P.dust) }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 28).help("Not now")
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(hover.value ? P.ink3.opacity(0.5) : .clear)
        .contentShape(Rectangle())
        .onHover { hover.value = $0 }
    }

    private func chip(_ t: String, _ c: Color) -> some View {
        Text(t).font(.system(size: 11)).foregroundStyle(c).lineLimit(1)
            .padding(.horizontal, 7).frame(height: 18)
            .background(RoundedRectangle(cornerRadius: P.r(5)).fill(c.opacity(0.10)))
    }

    private func act(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(P.dust).frame(width: 28, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
    }

    private func weekend() -> Int {
        let wd = Calendar.current.component(.weekday, from: Date())
        return wd == 7 ? 7 : (7 - wd)
    }

    /// Moves it to a later day in Things.
    private func snooze(_ days: Int) {
        guard let d = Calendar.current.date(byAdding: .day, value: days, to: Calendar.current.startOfDay(for: Date())) else { return }
        ticked()
        Task {
            _ = try? await planner.things.request("PATCH", "tasks/\(todo.id)", body: ["when": Day.key(d)])
            _ = await planner.refreshTodos()
        }
    }
}
