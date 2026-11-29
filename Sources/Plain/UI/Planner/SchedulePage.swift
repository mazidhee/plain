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
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(P.ink2))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(P.rule))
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
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.line.opacity(0.5)))
    }
}
