import SwiftUI

/// Rituals: things Wren does for you on a rhythm ("Every weekday at 7:00, check the class chat for changes
/// and fix today's plan"), each run a Wren turn in the chat that stays quiet when there's nothing to say.
/// After Almanac's rituals (name, what to do, when; next run; history; run now, pause).
enum Rituals {
    static var url: URL { PlainPaths.file("rituals.json") }
    static func load() -> [BotRoutine] { JSONFiles.load([BotRoutine].self, from: url) ?? [] }
    static func save(_ r: [BotRoutine]) { JSONFiles.save(r, to: url) }

    static func add(title: String, instruction: String, schedule: BotRoutine.Schedule) -> BotRoutine {
        var all = load()
        let r = BotRoutine(title: title, instruction: instruction, schedule: schedule)
        all.append(r)
        save(all)
        return r
    }

    static func update(_ id: String, _ change: (inout BotRoutine) -> Void) {
        var all = load()
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        change(&all[i])
        save(all)
    }

    static func delete(_ id: String) { save(load().filter { $0.id != id }) }

    /// The rituals Plain starts you with, once.
    static func ensureDefaults() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "ritualsSeededMacCheck") else { return }
        d.set(true, forKey: "ritualsSeededMacCheck")
        guard !load().contains(where: { $0.title == "Weekly Mac check" }), let s = BotRoutine.Schedule.parse("sun 18:00") else { return }
        _ = add(title: "Weekly Mac check", instruction: """
        Look over the Mac and tell me what's worth cleaning, without deleting anything. Use handoff to have your hands \
        measure: free disk space; the biggest files and folders in Downloads, Desktop, Documents and Movies; old \
        installers (.dmg, .pkg, .zip) in Downloads; caches over 1 GB in ~/Library/Caches; Xcode or simulator data; \
        duplicate downloads; and anything untouched for 6 months that's over 500 MB. Then reply in 4-6 lines: how much \
        space is free, the top things taking space, and what you'd clean, with how much it frees. Offer to tidy \
        Downloads (moves only, undoable) and to delete the rest only after I say yes.
        """, schedule: s)
    }

    /// Marks a run started now so it isn't picked twice.
    static func start(_ id: String, now: Date) -> String {
        let run = BotRoutine.Run(start: now)
        update(id) { $0.runs.insert(run, at: 0); $0.runs = Array($0.runs.prefix(30)) }
        return run.id
    }

    static func finish(_ id: String, run: String, ok: Bool, summary: String) {
        update(id) { r in
            if let i = r.runs.firstIndex(where: { $0.id == run }) {
                r.runs[i].end = Date(); r.runs[i].status = ok ? .succeeded : .failed; r.runs[i].summary = summary
            }
        }
    }

    /// Run now: due on the next tick.
    static func runNow(_ id: String) { update(id) { $0.runs.removeAll { $0.status == .running }; $0.forceNext = true } }
}

extension BotRoutine {
    /// Set by "Run now"; cleared when it runs.
    var forceNext: Bool {
        get { runs.first?.summary == "__run_now__" && runs.first?.status == .running }
        set { if newValue { runs.insert(Run(start: .distantPast, status: .running, summary: "__run_now__"), at: 0) } }
    }
}

extension Planner {
    /// Runs one due ritual at a time, as a quiet Wren turn.
    func ritualsTick(_ now: Date) {
        guard working == nil, !checkingBack, !capturing, !ritualRunning else { return }
        // Plain's server runs rituals as its own schedules (EngineJobs): never here too.
        guard !SchedulerOwner.serverOwns else { return }
        var all = Rituals.load()
        guard let i = all.firstIndex(where: { r in
            !r.paused && r.movedTo == nil && (r.forceNext || (r.schedule.due(now, last: r.runs.first(where: { $0.summary != "__run_now__" })?.start) && r.runs.first?.status != .running))
        }) else { return }
        if all[i].forceNext { all[i].runs.removeFirst(); Rituals.save(all) }
        let ritual = all[i]
        let runID = Rituals.start(ritual.id, now: now)
        ritualRunning = true
        Task {
            defer { Task { @MainActor in self.ritualRunning = false } }
            let viewed = Calendar.current.startOfDay(for: now)
            var prompt = await MainActor.run { self.chatPrompt(now: now, viewed: viewed) }
            prompt += "\n\nNo new message from the user. It's \(Day.hhmm(now)) and your ritual \"\(ritual.title)\" (\(ritual.schedule.text)) is due: \(ritual.instruction)\n"
                + "Do it now with your tools. Then reply in one to three short lines with what you found or did, from what the tools said. "
                + "If there's nothing worth telling them, answer with an empty \"reply\"."
            await MainActor.run { self.working = "Running \(ritual.title)" }
            do {
                let (a, steps) = try await agentTurn(prompt)
                await MainActor.run {
                    self.working = nil
                    let said = a.silent ? (steps.isEmpty ? "Nothing new" : steps.joined(separator: "; ")) : a.reply
                    Rituals.finish(ritual.id, run: runID, ok: true, summary: said)
                    guard !(a.silent && steps.isEmpty && a.ask == nil) else { return }
                    self.apply(a, viewed: viewed, now: now, toolSteps: steps)
                    self.notify(id: "ritual-\(ritual.id)", title: ritual.title, body: said, action: "plain://wren")
                }
            } catch {
                await MainActor.run { self.working = nil }
                Rituals.finish(ritual.id, run: runID, ok: false, summary: "This run didn't finish: \(error)")
            }
        }
    }
}

/// The rituals on the Schedule page: each with its rhythm in words, the days it runs, the next run and the
/// last result; Run now, Pause and Delete; and a short form to make a new one.
struct RitualsSection: View {
    @StateObject private var tick = Box(0)
    @StateObject private var making = Box(false)
    @StateObject private var name = Box("")
    @StateObject private var what = Box("")
    @StateObject private var when = Box("weekdays 07:30")

    var body: some View {
        let all = Rituals.load()
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                SectionLabel("Rituals", count: "\(all.count)")
                Spacer()
                Button(making.value ? "Cancel" : "New ritual") { making.value.toggle() }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(P.lamp)
            }
            VStack(alignment: .leading, spacing: 0) {
                if all.isEmpty && !making.value {
                    Text("Things Wren takes care of regularly. Try \"Every weekday at 7:30, read the class chat for changes and fix today's plan\", or just ask Wren in the chat.")
                        .font(.system(size: 12.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true).padding(.vertical, 12)
                }
                ForEach(Array(all.enumerated()), id: \.element.id) { i, r in
                    row(r)
                    if i < all.count - 1 || making.value { Rectangle().fill(P.rule).frame(height: 1) }
                }
                if making.value { form }
            }
            .padding(.horizontal, 16)
            .background(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).fill(P.ink2))
            .overlay(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).strokeBorder(P.rule))
        }
        .id(tick.value)
    }

    private func row(_ r: BotRoutine) -> some View {
        let last = r.runs.first { $0.summary != "__run_now__" }
        let next = r.schedule.next(last: last?.start)
        return HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(r.title).font(.system(size: 13.5, weight: .medium)).foregroundStyle(r.paused ? P.dim : P.cream)
                Text(r.instruction).font(.system(size: 12)).foregroundStyle(P.dust).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    WeekdayLetters(days: r.schedule.everyMinutes != nil ? Array(1...7) : (r.schedule.weekdays.isEmpty ? Array(1...7) : r.schedule.weekdays))
                    Text(r.schedule.text).font(.system(size: 11.5)).foregroundStyle(P.dust)
                    Text(r.paused ? "Paused" : next.map { "Next \(BotRoutine.Schedule.when($0))" } ?? "").font(.system(size: 11.5)).foregroundStyle(r.paused ? P.dim : P.lamp)
                }
                if let l = last {
                    Text("\(l.status == .failed ? "Didn't finish" : "Last") \(BotRoutine.Schedule.when(l.start)): \(l.summary)")
                        .font(.system(size: 11.5)).foregroundStyle(l.status == .failed ? P.busy : P.dim).lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 10) {
                Button("Run now") { Rituals.runNow(r.id); tick.value += 1 }.foregroundStyle(P.lamp)
                Button(r.paused ? "Resume" : "Pause") { Rituals.update(r.id) { $0.paused.toggle() }; tick.value += 1 }.foregroundStyle(P.dust)
                Button("Delete") { Rituals.delete(r.id); tick.value += 1 }.foregroundStyle(P.dim)
            }
            .buttonStyle(.plain).font(.system(size: 12, weight: .medium))
        }
        .padding(.vertical, 12)
    }

    private var form: some View {
        let parsed = BotRoutine.Schedule.parse(when.value)
        return VStack(alignment: .leading, spacing: 8) {
            field("Name", name, "Class chat sweep")
            field("What should Wren do?", what, "Read the class chat for changes and fix today's plan")
            field("When", when, "weekdays 07:30, daily 21:00, mon,thu 18:30, every 2h")
            HStack {
                Text(parsed.map { $0.text } ?? "Try \"weekdays 07:30\" or \"every 2h\"").font(.system(size: 11.5)).foregroundStyle(parsed == nil ? P.busy : P.dust)
                Spacer()
                PButton("Save ritual", .primary) {
                    guard let s = parsed, !what.value.isEmpty else { return }
                    _ = Rituals.add(title: name.value.isEmpty ? String(what.value.prefix(40)) : name.value, instruction: what.value, schedule: s)
                    name.value = ""; what.value = ""; making.value = false; tick.value += 1
                }
                .disabled(parsed == nil || what.value.isEmpty)
            }
        }
        .padding(.vertical, 12)
    }

    private func field(_ label: String, _ box: Box<String>, _ hint: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 11.5, weight: .medium)).foregroundStyle(P.dust)
            TextField("", text: Binding(get: { box.value }, set: { box.value = $0 }), prompt: Text(hint).foregroundColor(P.dim))
                .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(P.cream)
                .padding(.horizontal, 10).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.ink0))
                .overlay(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).strokeBorder(P.rule2))
        }
    }
}

/// S M T W T F S, with the days it runs lit.
struct WeekdayLetters: View {
    var days: [Int]
    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...7, id: \.self) { d in
                Text(["S", "M", "T", "W", "T", "F", "S"][d - 1])
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(days.contains(d) ? P.lampInk : P.dim)
                    .frame(width: 14, height: 14)
                    .background(RoundedRectangle(cornerRadius: 3).fill(days.contains(d) ? P.lamp : P.ink3))
            }
        }
    }
}
