import SwiftUI

/// The right side of a bot: who it is, what it may do, its routines, memory and skills.
struct BotDetails: View {
    @ObservedObject var harness: Harness
    var bot: Bot
    @StateObject private var memory = Box("")
    @StateObject private var memoryDirty = Box(false)
    @StateObject private var newRule = Box("")
    @StateObject private var newRuleAsk = Box(true)
    @StateObject private var adding = Box(false)
    @StateObject private var rTitle = Box("")
    @StateObject private var rWhat = Box("")
    @StateObject private var rWhen = Box("weekdays 08:00")
    @StateObject private var confirmDelete = Box(false)

    private func bind<T>(_ kp: WritableKeyPath<Bot, T>) -> Binding<T> {
        Binding(get: { harness.bot(bot.id)?[keyPath: kp] ?? bot[keyPath: kp] }, set: { v in harness.update(bot.id) { $0[keyPath: kp] = v } })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Color.clear.frame(height: 30)
                section("About") {
                    field("Name", bind(\.name))
                    field("Label", bind(\.label), placeholder: "Research, Inbox…")
                    Text("Job").font(.system(size: 11.5)).foregroundStyle(P.dim)
                    TextEditor(text: bind(\.job)).font(.system(size: 12.5)).foregroundStyle(P.cream).scrollContentBackground(.hidden)
                        .frame(height: 76).padding(6)
                        .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.ink2))
                    HStack(spacing: 6) {
                        ForEach(Bot.colors, id: \.self) { c in
                            Circle().fill(Color(hex: c)).frame(width: 14, height: 14)
                                .overlay(Circle().strokeBorder(P.cream, lineWidth: harness.bot(bot.id)?.color == c ? 2 : 0))
                                .onTapGesture { harness.update(bot.id) { $0.color = c } }
                        }
                        Spacer()
                        Menu {
                            ForEach(Bot.symbols, id: \.self) { s in Button { harness.update(bot.id) { $0.symbol = s } } label: { Label(s, systemImage: s) } }
                        } label: { Image(systemName: bot.symbol).foregroundStyle(P.dust) }
                        .menuStyle(.borderlessButton).fixedSize()
                    }
                }

                section("What it can use") {
                    toggle("The web", "Search and read pages", bind(\.tools.web))
                    toggle("Files", "Write and edit in Plain Bots and where you point it", bind(\.tools.files))
                    toggle("Shell and Mac apps", "Commands, and AppleScript for other apps", bind(\.tools.shell))
                    toggle("Your day and mail", "Plan, calendar, email waiting on you, Things", bind(\.tools.plain))
                    toggle("Your screen", "Look, click and type in any app, after your OK each task", bind(\.tools.screen))
                }

                section("Asks first") {
                    toggle("Auto Review", "A second model checks each action: safe ones go ahead, anything risky asks you", bind(\.autoReview))
                    Text("Deleting, installing, controlling other apps and sending anything always ask.").font(.system(size: 11.5)).foregroundStyle(P.dim).fixedSize(horizontal: false, vertical: true)
                    ForEach(harness.bot(bot.id)?.rules ?? []) { r in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(r.effect == .ask ? "Ask" : "Allow").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(r.effect == .ask ? P.lamp : P.free).frame(width: 34, alignment: .leading)
                            Text(r.text).font(.system(size: 12)).foregroundStyle(P.cream).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            RemoveButton { harness.update(bot.id) { $0.rules.removeAll { $0.id == r.id } } }
                        }
                    }
                    HStack(spacing: 6) {
                        Button { newRuleAsk.value.toggle() } label: {
                            Text(newRuleAsk.value ? "Ask" : "Allow").font(.system(size: 11, weight: .semibold)).foregroundStyle(newRuleAsk.value ? P.lamp : P.free)
                                .frame(width: 42, height: 26).background(RoundedRectangle(cornerRadius: P.r(6)).fill(P.ink3))
                        }
                        .buttonStyle(.plain)
                        TextField("e.g. before anything touching Documents", text: $newRule.value, onCommit: addRule).textFieldStyle(.plain)
                            .font(.system(size: 12)).foregroundStyle(P.cream).padding(.horizontal, 8).frame(height: 26)
                            .background(RoundedRectangle(cornerRadius: P.r(6)).fill(P.ink2))
                    }
                }

                section("Routines") {
                    let list = harness.routines[bot.id] ?? []
                    if list.isEmpty && !adding.value {
                        Text("None yet. Ask in the chat (\"every weekday at 8, check…\") or add one.").font(.system(size: 12)).foregroundStyle(P.dim).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(list) { r in RoutineRow(harness: harness, bot: bot.id, routine: r) }
                    if adding.value {
                        VStack(alignment: .leading, spacing: 6) {
                            small("Title", $rTitle.value)
                            small("When", $rWhen.value)
                            Text(BotRoutine.Schedule.parse(rWhen.value)?.text ?? "Try \"weekdays 08:00\", \"daily 21:00\", \"every 2h\"").font(.system(size: 11)).foregroundStyle(BotRoutine.Schedule.parse(rWhen.value) == nil ? P.busy : P.dim)
                            TextEditor(text: $rWhat.value).font(.system(size: 12)).foregroundStyle(P.cream).scrollContentBackground(.hidden)
                                .frame(height: 60).padding(4).background(RoundedRectangle(cornerRadius: P.r(6)).fill(P.ink2))
                            HStack {
                                PButton("Cancel", .quiet) { adding.value = false }
                                Spacer()
                                PButton("Add", .primary) {
                                    guard let s = BotRoutine.Schedule.parse(rWhen.value) else { return }
                                    harness.addRoutine(bot.id, BotRoutine(title: rTitle.value.isEmpty ? "Routine" : rTitle.value, instruction: rWhat.value, schedule: s))
                                    adding.value = false; rTitle.value = ""; rWhat.value = ""
                                }
                                .disabled(rWhat.value.trimmingCharacters(in: .whitespaces).isEmpty || BotRoutine.Schedule.parse(rWhen.value) == nil)
                            }
                        }
                    } else {
                        PButton("Add routine", .quiet) { adding.value = true }
                    }
                }

                section("Memory") {
                    TextEditor(text: $memory.value).font(.system(size: 12)).foregroundStyle(P.cream).scrollContentBackground(.hidden)
                        .frame(height: 110).padding(6)
                        .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.ink2))
                        .onChange(of: memory.value) { _ in memoryDirty.value = memory.value != harness.memory(bot.id) }
                    HStack {
                        Text("Lines it keeps about you and its job. Edit freely.").font(.system(size: 11.5)).foregroundStyle(P.dim)
                        Spacer()
                        if memoryDirty.value { PButton("Save", .primary) { harness.setMemory(bot.id, memory.value); memoryDirty.value = false } }
                    }
                }

                section("Skills") {
                    let skills = harness.skills
                    if skills.isEmpty {
                        Text("Shared by every bot. Say \"save that as a skill\" after a task goes well.").font(.system(size: 12)).foregroundStyle(P.dim).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(skills) { s in
                        Button { NSWorkspace.shared.open(s.url) } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("/\(s.name)").font(.system(size: 12.5, weight: .medium, design: .monospaced)).foregroundStyle(P.cream)
                                if !s.description.isEmpty { Text(s.description).font(.system(size: 11.5)).foregroundStyle(P.dust).lineLimit(2) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                section("This week") {
                    let runs = harness.runs.filter { $0.bot == bot.id }
                    let week = Calendar.current.dateInterval(of: .weekOfYear, for: Date())?.start ?? Date()
                    let n = runs.filter { $0.start >= week }.count
                    Text("\(n) run\(n == 1 ? "" : "s") · about $\(String(format: "%.2f", harness.weekCost(bot.id))) of plan usage").font(.system(size: 12)).foregroundStyle(P.dust)
                    toggle("Notifications", "When it finishes, needs you, or a routine runs", bind(\.notify))
                }

                VStack(alignment: .leading, spacing: 8) {
                    if confirmDelete.value {
                        Text("Delete \(bot.name), its chat, memory and routines?").font(.system(size: 12)).foregroundStyle(P.cream)
                        HStack { PButton("Cancel", .quiet) { confirmDelete.value = false }; PButton("Delete") { harness.delete(bot.id) } }
                    } else {
                        PButton("Delete bot", .quiet) { confirmDelete.value = true }
                    }
                }
                .padding(.bottom, 24)
            }
            .padding(.horizontal, 18)
        }
        .background(P.ink1)
        .onAppear { memory.value = harness.memory(bot.id) }
        .onChange(of: bot.id) { _ in memory.value = harness.memory(bot.id) }
    }

    private func addRule() {
        let t = newRule.value.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        harness.update(bot.id) { $0.rules.append(.init(text: t, effect: newRuleAsk.value ? .ask : .allow)) }
        newRule.value = ""
    }

    @ViewBuilder private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(title.uppercased()).font(.system(size: 10.5, weight: .semibold)).tracking(0.7).foregroundStyle(P.dim)
            content()
        }
    }

    private func field(_ label: String, _ value: Binding<String>, placeholder: String = "") -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 12)).foregroundStyle(P.dim).frame(width: 44, alignment: .leading)
            TextField(placeholder, text: value).textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(P.cream)
                .padding(.horizontal, 8).frame(height: 26).background(RoundedRectangle(cornerRadius: P.r(6)).fill(P.ink2))
        }
    }

    private func small(_ label: String, _ value: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 11.5)).foregroundStyle(P.dim).frame(width: 38, alignment: .leading)
            TextField("", text: value).textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(P.cream)
                .padding(.horizontal, 8).frame(height: 24).background(RoundedRectangle(cornerRadius: P.r(6)).fill(P.ink2))
        }
    }

    private func toggle(_ title: String, _ detail: String, _ on: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(P.cream)
                Text(detail).font(.system(size: 11.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            PSwitch(on: on)
        }
    }
}

struct RoutineRow: View {
    @ObservedObject var harness: Harness
    var bot: String
    var routine: BotRoutine
    @StateObject private var open = Box(false)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button { open.value.toggle() } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(routine.title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(routine.paused ? P.dim : P.cream).lineLimit(1)
                        Text(routine.paused ? "Paused" : routine.schedule.text + (routine.schedule.next(last: routine.runs.first?.start).map { " · next \(BotRoutine.Schedule.when($0))" } ?? ""))
                            .font(.system(size: 11.5)).foregroundStyle(P.dust).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // The last five runs, newest on the right.
                HStack(spacing: 3) {
                    ForEach(routine.runs.prefix(5).reversed()) { r in
                        Circle().fill(r.status == .succeeded ? P.free : r.status == .failed ? P.busy : P.lamp).frame(width: 6, height: 6)
                            .help("\(r.status.rawValue.capitalized) \(Day.dayLabel(r.start)) \(Day.time.string(from: r.start))")
                    }
                }
                icon("play.fill", "Test: run it now") { harness.runRoutine(bot, routine.id) }
                icon(routine.paused ? "playpause.fill" : "pause.fill", routine.paused ? "Resume" : "Pause") { harness.updateRoutine(bot, routine.id) { $0.paused.toggle() } }
                icon("trash", "Delete routine") { harness.deleteRoutine(bot, routine.id) }
            }
            if open.value {
                Text(routine.instruction).font(.system(size: 11.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                ForEach(routine.runs.prefix(5)) { r in
                    HStack(spacing: 6) {
                        Text("\(Day.dayLabel(r.start)) \(Day.time.string(from: r.start))").font(.system(size: 11).monospacedDigit()).foregroundStyle(P.dim)
                        Text(r.status.rawValue.capitalized).font(.system(size: 11, weight: .medium)).foregroundStyle(r.status == .failed ? P.busy : r.status == .succeeded ? P.free : P.lamp)
                    }
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.ink2))
    }

    private func icon(_ s: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: s).font(.system(size: 10, weight: .semibold)).foregroundStyle(P.dust).frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
    }
}

/// Every run across the bots: running, waiting on you, done, failed.
struct TasksPage: View {
    @ObservedObject var harness: Harness
    var open: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 52)
            VStack(alignment: .leading, spacing: 6) {
                Text("Tasks").font(.system(size: 26, weight: .semibold)).foregroundStyle(P.cream).tracking(-0.3)
                Text("What \(Planner.shared.identity.displayName) and its helpers are doing and have done. About $\(String(format: "%.2f", harness.weekCost())) of plan usage this week.").foregroundStyle(P.dust)
            }
            .padding(.horizontal, 28)
            let all = harness.bots.flatMap { b in (harness.routines[b.id] ?? []).map { (b.id, $0) } }
            if !all.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("ROUTINES").font(.system(size: 11, weight: .semibold)).tracking(0.7).foregroundStyle(P.dim)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 10)], spacing: 10) {
                        ForEach(all, id: \.1.id) { pair in RoutineRow(harness: harness, bot: pair.0, routine: pair.1) }
                    }
                }
                .padding(.horizontal, 28).padding(.top, 20)
            }
            HStack(alignment: .top, spacing: 14) {
                column("Running", .running)
                column("Needs you", .needsYou)
                column("Done", .done)
                column("Didn't finish", .failed)
            }
            .padding(.horizontal, 28).padding(.top, 22)
        }
    }

    private func column(_ title: String, _ status: Harness.RunRecord.Status) -> some View {
        let list = harness.runs.filter { $0.status == status }.prefix(status == .done || status == .failed ? 30 : 100)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.7).foregroundStyle(P.dim)
                Text("\(list.count)").font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(P.dim.opacity(0.7))
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(Array(list)) { r in
                        Button { open(r.bot) } label: { card(r) }.buttonStyle(.plain)
                    }
                    if list.isEmpty { Text("Nothing").font(.system(size: 12)).foregroundStyle(P.dim).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4) }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func card(_ r: Harness.RunRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                if let b = harness.bot(r.bot) { BotAvatar(bot: b, size: 18); Text(b.name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(P.dust) }
                Spacer()
                Text(r.status == .running || r.status == .needsYou ? "\(r.status == .running ? "Working" : "Waiting") · \(Harness.seconds(Int(Date().timeIntervalSince(r.start))))" : mailWhen(r.start))
                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(r.status == .needsYou ? P.lamp : P.dim)
            }
            Text(r.title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(P.cream).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            if !r.summary.isEmpty { Text(r.summary).font(.system(size: 11.5)).foregroundStyle(P.dust).lineLimit(3) }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: P.r(10), style: .continuous).fill(P.ink1))
        .overlay(RoundedRectangle(cornerRadius: P.r(10), style: .continuous).strokeBorder(r.status == .needsYou ? P.lamp.opacity(0.45) : P.rule))
    }
}
