import SwiftUI

/// Everything Wren does on its own, and when: today's runs in time order (briefs, check-ins, heartbeats)
/// with what each one did, the standing ones as sentences with a switch, and what it changed without
/// asking. After OpenClaw's automations list and OpenWorker's "done without asking".
struct SchedulePage: View {
    @ObservedObject var planner: Planner
    @StateObject private var tick = Box(0)

    private struct Item: Identifiable {
        var id: String
        var at: Date
        var title: String
        var detail: String
        var status: String
        var tone: Tone
        var checkBack: String?
        enum Tone { case done, quiet, next, waiting, problem }
    }

    var body: some View {
        let items = today
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 46)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Schedule").font(.system(size: 26, weight: .bold)).tracking(-0.4).foregroundStyle(P.cream)
                Text("Everything \(planner.identity.displayName) does on its own, and when.").font(.system(size: 15)).foregroundStyle(P.dust)
                Spacer()
                PButton("Check in now", .normal) { CheckBacks.add(at: Date(), note: "You asked: look at how the day is going now."); tick.value += 1 }
            }
            .padding(.horizontal, 32).padding(.bottom, 16)
            Rectangle().fill(P.rule).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    group("Today") {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                            row(it)
                            if i < items.count - 1 { Rectangle().fill(P.rule).frame(height: 1) }
                        }
                    }
                    RitualsSection()
                    group("Every day") {
                        toggle("Heartbeat: a look at the day", "Every 2 hours, from waking to wind-down. Quiet when all is on track.", key: "heartbeatOn")
                        Rectangle().fill(P.rule).frame(height: 1)
                        toggle("Nightly dream: daily note and memory", "Daily after 3:00. Changes show on the morning brief with Undo.", key: "dreamOn")
                        Rectangle().fill(P.rule).frame(height: 1)
                        settingToggle("Morning brief", "Opens the first time you sit down after waking.", on: planner.settings.morningBrief) { planner.settings.morningBrief = $0 }
                        Rectangle().fill(P.rule).frame(height: 1)
                        toggle("Evening brief", "Half an hour before the wind-down: what got done, what carries over.", key: "eveningBriefOff", inverted: true)
                    }
                    let silent = CheckBacks.today().flatMap { $0.steps ?? [] }
                    if !silent.isEmpty {
                        group("Done without asking today · \(silent.count)") {
                            ForEach(Array(silent.enumerated()), id: \.offset) { _, s in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(P.free)
                                    Text(s).font(.system(size: 12.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(.vertical, 3)
                            }
                        }
                    }
                }
                .id(tick.value)
                .padding(.horizontal, 32).padding(.vertical, 26)
                .frame(maxWidth: 860, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.never)
        }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { _ in tick.value += 1 }
    }

    // MARK: Today's runs

    private var today: [Item] {
        let now = Date()
        let key = Day.key(now)
        var out: [Item] = []
        if let b = Briefs.load(.morning, key) {
            out.append(Item(id: "brief-m", at: b.made, title: "Morning brief", detail: "\(b.sections.filter { !$0.lines.isEmpty }.count) sections", status: "Done", tone: .done))
        } else if planner.settings.morningBrief {
            out.append(Item(id: "brief-m", at: Day.at(now, planner.dayStart) ?? now, title: "Morning brief", detail: "When you sit down after waking", status: "Waiting", tone: .waiting))
        }
        let next = CheckBacks.pending.first?.id
        for c in CheckBacks.today(now) {
            let beat = c.note.hasPrefix("Regular look")
            let title = beat ? "Heartbeat" : "Check-in: " + c.note
            if c.fired {
                let bad = c.outcome?.hasPrefix("Didn't run") == true
                out.append(Item(id: c.id, at: c.at, title: title, detail: c.outcome ?? "Ran", status: bad ? "Didn't run" : (c.outcome?.hasPrefix("Stayed quiet") == true ? "No change" : "Done"), tone: bad ? .problem : c.outcome?.hasPrefix("Stayed quiet") == true ? .quiet : .done))
            } else {
                let mins = Int(c.at.timeIntervalSince(now) / 60)
                out.append(Item(id: c.id, at: c.at, title: title, detail: beat ? "A look at the day; quiet if all is on track" : "Set by \(planner.identity.displayName) · quiet if it's fine",
                                status: c.id == next ? (mins <= 0 ? "Running" : "Next · in \(Day.duration(mins))") : "Waiting", tone: c.id == next ? .next : .waiting, checkBack: c.id))
            }
        }
        if UserDefaults.standard.bool(forKey: "eveningBriefOff") == false, let at = Briefs.eveningTime(planner, on: now) {
            let made = Briefs.load(.evening, key)
            out.append(Item(id: "brief-e", at: made?.made ?? at, title: "Evening brief", detail: "What got done, what carries to tomorrow", status: made == nil ? "Waiting" : "Done", tone: made == nil ? .waiting : .done))
        }
        if UserDefaults.standard.object(forKey: "dreamOn") as? Bool ?? true, let night = Calendar.current.date(byAdding: .day, value: 1, to: Day.at(now, 3, 0)) {
            out.append(Item(id: "dream", at: night, title: "Nightly dream", detail: "Writes today's note, updates memory", status: "Tonight", tone: .waiting))
        }
        return out.sorted { $0.at < $1.at }
    }

    private func row(_ it: Item) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(Day.time.string(from: it.at)).font(.system(size: 12.5).monospacedDigit())
                .foregroundStyle(it.tone == .next ? P.lamp : P.dust).frame(width: 70, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(it.title).font(.system(size: 13.5, weight: it.tone == .next ? .semibold : .regular)).foregroundStyle(P.cream).lineLimit(2)
                Text(it.detail).font(.system(size: 12)).foregroundStyle(P.dust).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            Text(it.status).font(.system(size: 11.5, weight: .medium)).foregroundStyle(color(it.tone)).fixedSize()
            if let id = it.checkBack {
                HStack(spacing: 10) {
                    Button("Run now") { CheckBacks.runNow(id); tick.value += 1 }.buttonStyle(.plain).foregroundStyle(P.lamp)
                    Button("Drop") { CheckBacks.cancel(id); tick.value += 1 }.buttonStyle(.plain).foregroundStyle(P.dim)
                }
                .font(.system(size: 12, weight: .medium))
            }
        }
        .padding(.vertical, 11)
    }

    private func color(_ t: Item.Tone) -> Color {
        switch t {
        case .done: return P.free
        case .quiet, .waiting: return P.dim
        case .next: return P.lamp
        case .problem: return P.busy
        }
    }

    // MARK: Pieces

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(P.dim)
            VStack(alignment: .leading, spacing: 0) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).fill(P.ink2))
                .overlay(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).strokeBorder(P.rule))
        }
    }

    private func toggle(_ title: String, _ detail: String, key: String, inverted: Bool = false) -> some View {
        let raw = UserDefaults.standard.object(forKey: key) as? Bool ?? inverted ? false : true
        let on = inverted ? !raw : raw
        return settingToggle(title, detail, on: on) { v in UserDefaults.standard.set(inverted ? !v : v, forKey: key); tick.value += 1 }
    }

    private func settingToggle(_ title: String, _ detail: String, on: Bool, set: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13.5)).foregroundStyle(P.cream)
                Text(detail).font(.system(size: 12)).foregroundStyle(P.dust)
            }
            Spacer()
            Toggle("", isOn: Binding(get: { on }, set: { set($0); tick.value += 1 })).toggleStyle(.switch).labelsHidden().tint(P.lamp)
        }
        .padding(.vertical, 11)
    }
}

/// Wren's state at the top of the menu bar dropdown: working on what, or resting until when, and what
/// needs you.
struct WrenStatusCard: View {
    @ObservedObject var planner: Planner
    var open: () -> Void

    var body: some View {
        let next = CheckBacks.pending.first
        let asks = planner.messages.suffix(20).filter { $0.role == .wren && $0.answered != true && !($0.questions ?? []).isEmpty }.count
        let waiting = Harness.shared.openRequests.count + asks
        HStack(spacing: 10) {
            WrenAvatar(size: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(planner.working.map { "\(planner.identity.displayName): \($0)…" } ?? "\(planner.identity.displayName) is resting")
                    .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                Text(waiting > 0 ? "\(waiting) thing\(waiting == 1 ? "" : "s") need\(waiting == 1 ? "s" : "") you" : next.map { "Next check-in \(Day.time.string(from: $0.at))" } ?? "Nothing scheduled")
                    .font(.system(size: 11)).foregroundStyle(waiting > 0 ? P.busy : Theme.muted).lineLimit(1)
            }
            Spacer()
            Button("Open") { open() }.buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Theme.accent)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: P.r(10), style: .continuous).fill(Theme.line.opacity(0.5)))
    }
}


/// The top of the menu bar dropdown: what Wren is doing, what's on now and next, what needs you, and a box
/// to tell Wren something without opening the window.
struct WrenStrip: View {
    @ObservedObject var planner: Planner
    var open: () -> Void
    @StateObject private var draft = Box("")
    @StateObject private var sent = Box(false)

    var body: some View {
        let now = Date()
        let blocks = (planner.store.load(Day.key(now))?.blocks ?? []).filter { $0.state != .removed && $0.kind != .rest }.sorted { $0.start < $1.start }
        let current = blocks.first { $0.start <= now && $0.end > now }
        let next = blocks.first { $0.start > now }
        let asks = planner.messages.suffix(20).filter { $0.role == .wren && $0.answered != true && !($0.questions ?? []).isEmpty }
        let waiting = Harness.shared.openRequests.count + asks.count
        let check = CheckBacks.pending.first
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                WrenAvatar(size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(planner.working.map { "\(planner.identity.displayName): \($0)…" } ?? "\(planner.identity.displayName) is resting")
                        .font(.system(size: 12.5, weight: .semibold)).foregroundStyle(P.cream).lineLimit(1)
                    Text(check.map { "Next check-in \(Day.time.string(from: $0.at))" } ?? "Nothing scheduled")
                        .font(.system(size: 11)).foregroundStyle(P.dust)
                }
                Spacer()
                if waiting > 0 {
                    Text("\(waiting) need\(waiting == 1 ? "s" : "") you").font(.system(size: 11, weight: .semibold)).foregroundStyle(P.busy)
                        .padding(.horizontal, 7).frame(height: 20)
                        .background(RoundedRectangle(cornerRadius: Radius.pill, style: .continuous).fill(P.busy.opacity(0.12)))
                }
                Button("Open") { open() }.buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(P.lamp)
            }
            if current != nil || next != nil {
                VStack(alignment: .leading, spacing: 4) {
                    if let c = current {
                        HStack(spacing: 6) {
                            Text("NOW").font(.system(size: 9.5, weight: .semibold)).tracking(1).foregroundStyle(P.color(c.kind))
                            Text(c.title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(P.cream).lineLimit(1)
                            Spacer(minLength: 4)
                            Text("\(max(1, Int(c.end.timeIntervalSince(now) / 60))) min left").font(.system(size: 11).monospacedDigit()).foregroundStyle(P.lamp)
                        }
                    }
                    if let n = next {
                        HStack(spacing: 6) {
                            Text("NEXT").font(.system(size: 9.5, weight: .semibold)).tracking(1).foregroundStyle(P.dim)
                            Text(n.title).font(.system(size: 12)).foregroundStyle(P.dust).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(Day.time.string(from: n.start)).font(.system(size: 11).monospacedDigit()).foregroundStyle(P.dim)
                        }
                    }
                }
            }
            if let q = asks.last?.questions?.first {
                Button { open() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "questionmark.bubble").font(.system(size: 11)).foregroundStyle(P.lamp)
                        Text(q.question).font(.system(size: 12)).foregroundStyle(P.cream).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 6) {
                TextField("", text: $draft.value, prompt: Text(sent.value ? "Sent to \(planner.identity.displayName)" : "Tell \(planner.identity.displayName) anything…").foregroundColor(P.dim))
                    .textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(P.cream)
                    .onSubmit { send() }
                Button { send() } label: {
                    Image(systemName: "arrow.up").font(.system(size: 10, weight: .bold)).foregroundStyle(P.ink0)
                        .frame(width: 20, height: 20).background(Circle().fill(draft.value.isEmpty ? P.dim : P.cream))
                }
                .buttonStyle(.plain).disabled(draft.value.isEmpty)
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(P.ink0))
            .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(P.rule2))
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(P.rule))
    }

    private func send() {
        let t = draft.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        planner.send(t)
        draft.value = ""
        sent.value = true
    }
}


/// The thin bar along the bottom of the window (after Hermes): Wren's state, the next check-in, the exam
/// countdown, anything waiting from the phone, and which Claude is answering.
struct PlainStatusBar: View {
    @ObservedObject var planner: Planner
    var open: (PlannerPage) -> Void
    @StateObject private var tick = Box(0)

    var body: some View {
        let next = CheckBacks.pending.first
        let exams = School.load().flatMap { School.daysToExams($0, from: Date()) }
        let inbox = Capture.waiting().count
        HStack(spacing: 0) {
            item(planner.working == nil ? "waveform.path.ecg" : "ellipsis", planner.working.map { "\(planner.identity.displayName): \($0)" } ?? "\(planner.identity.displayName) ready",
                 tint: planner.claudeProblem == nil ? nil : P.busy) { open(.chat) }
            item("clock", next.map { "Next check-in \(Day.time.string(from: $0.at))" } ?? "No check-ins") { open(.schedule) }
            if let exams, exams >= 0 { item("graduationcap", "\(exams) days to exams") { open(.day) } }
            if inbox > 0 { item("tray.and.arrow.down", "\(inbox) from your phone") { open(.chat) } }
            Spacer()
            item("sparkles", planner.settings.model.capitalized + " · your Claude plan") {}
        }
        .padding(.horizontal, 4)
        .frame(height: 22)
        .background(P.ink1)
        .overlay(alignment: .top) { Rectangle().fill(P.rule).frame(height: 1) }
        .id(tick.value)
        .onReceive(Timer.publish(every: 20, on: .main, in: .common).autoconnect()) { _ in tick.value += 1 }
    }

    private func item(_ symbol: String, _ text: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 10, weight: .medium))
                Text(text).font(.system(size: 11)).lineLimit(1)
            }
            .foregroundStyle(tint ?? P.dust)
            .padding(.horizontal, 7).frame(height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
