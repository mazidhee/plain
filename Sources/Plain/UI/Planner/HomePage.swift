import SwiftUI

/// The first thing in the window: a greeting with a read on the day, one big box to tell Wren anything
/// (its prompt moves with the day), a few starting points, what needs you, and what's coming with the
/// context that matters. The structure follows Almanac's home (studied from its interface text only);
/// the words and the data are Plain's.
struct HomeDeskPage: View {
    @ObservedObject var planner: Planner
    var go: (PlannerPage) -> Void
    @StateObject private var draft = Box("")
    @StateObject private var tick = Box(0)

    private var hour: Int { Calendar.current.component(.hour, from: Date()) }

    private var greeting: String {
        let name = planner.identity.userName.split(separator: " ").first.map(String.init) ?? ""
        let part = hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening"
        return name.isEmpty ? part : "\(part), \(name)"
    }

    private var prompt: String {
        if hour < 11 { return "What should we start with?" }
        if hour < 17 { return "What's next?" }
        return "Anything left for today?"
    }

    var body: some View {
        let today = Calendar.current.startOfDay(for: Date())
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                header(today)
                composer
                starters
                HStack(alignment: .top, spacing: 18) {
                    attention.frame(maxWidth: .infinity, alignment: .topLeading)
                    comingUp(today).frame(maxWidth: .infinity, alignment: .topLeading)
                }
                DayStrip(planner: planner, day: today)
            }
            .id(tick.value)
            .padding(.horizontal, 40).padding(.top, 30).padding(.bottom, 40)
            .frame(maxWidth: 880, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.never)
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in tick.value += 1 }
    }

    // MARK: Greeting

    private func header(_ today: Date) -> some View {
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEEE d MMMM")
        return VStack(alignment: .leading, spacing: 8) {
            SectionLabel(f.string(from: today))
            Text(greeting).font(.system(size: 34, weight: .semibold)).tracking(-0.8).foregroundStyle(P.cream)
            Text(readOnTheDay(today)).font(.system(size: 15)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// One line on the shape of the day, from the plan, classes and exams.
    private func readOnTheDay(_ today: Date) -> String {
        var bits: [String] = []
        let plan = planner.store.load(Day.key(today)) ?? (Calendar.current.isDate(planner.day, inSameDayAs: today) ? planner.plan : nil)
        let left = (plan?.blocks ?? []).filter { !$0.isFixed && $0.kind != .rest && $0.end > Date() && $0.state != .removed }
        if let t = School.load() {
            let classes = School.slots(t, on: today).filter { !School.skipping(t, $0.course.code, on: today) }
            if !classes.isEmpty { bits.append("\(classes.count) class\(classes.count == 1 ? "" : "es")") }
            let f = School.focus(t, on: today, history: School.history(t, before: today, store: planner.store))
            if f.minutes > 0 { bits.append("\(Day.duration(f.minutes)) of study, mostly \(f.picks.first?.code ?? "")") }
            if let n = School.daysToExams(t, from: today), n >= 0 { bits.append("exams in \(n) days") }
        }
        if left.isEmpty { return (bits.isEmpty ? "A clear day so far." : bits.joined(separator: " · ").capitalizedFirst + ".") + " Nothing's planned yet; I can lay it out." }
        return (bits.isEmpty ? "" : bits.joined(separator: " · ").capitalizedFirst + ". ") + "Next up: \(left[0].title) at \(Day.time.string(from: left[0].start))."
    }

    // MARK: Ask

    private var composer: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkle").font(.system(size: 14)).foregroundStyle(P.lamp)
            TextField("", text: $draft.value, prompt: Text(prompt).foregroundColor(P.dim), axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 15)).foregroundStyle(P.cream).lineLimit(1...4)
                .onSubmit { send(draft.value) }
            Button { send(draft.value) } label: {
                Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)).foregroundStyle(P.ink0)
                    .frame(width: 28, height: 28).background(Circle().fill(draft.value.isEmpty ? P.dim : P.cream))
            }
            .buttonStyle(.plain).disabled(draft.value.isEmpty)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).strokeBorder(P.lamp.opacity(0.35)))
        .shadow(color: .black.opacity(P.current.dark ? 0.3 : 0.06), radius: 14, y: 4)
    }

    private func send(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        draft.value = ""
        planner.newChat()
        planner.send(t)
        go(.chat)
    }

    // MARK: Starting points

    private var starters: some View {
        let items: [(String, String, String, () -> Void)] = [
            ("calendar.badge.clock", "Plan my day", "Classes, study, work and real meals, around what's fixed", { send("Plan today for me properly.") }),
            ("tray.full", "Catch me up", "Mail, Teams and the class chat since you last looked, with where each came from", {
                send("Catch me up on what's come in since I last looked: mail, Teams and the class chat. Say where each thing came from and what, if anything, I need to do.") }),
            ("book", "What to study", "Today's split by course, and how", { send("What should I study today, for how long, and how?") }),
            ("paperplane", "Message someone", "Email or WhatsApp, in your voice, sent only when you say", { planner.newChat(); go(.chat) }),
        ]
        return LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(items, id: \.1) { icon, title, detail, action in
                Button(action: action) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: icon).font(.system(size: 14)).foregroundStyle(P.lamp).frame(width: 20).padding(.top, 1)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(P.cream)
                            Text(detail).font(.system(size: 12)).foregroundStyle(P.dust).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
                    .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
                    .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Needs you

    private struct Item: Identifiable { var id = UUID(); var icon: String; var tint: Color; var text: String; var detail: String?; var action: () -> Void }

    private var attentionItems: [Item] {
        var out: [Item] = []
        for m in planner.messages.suffix(30) where m.role == .wren && m.answered != true && !(m.questions ?? []).isEmpty {
            out.append(Item(icon: "questionmark.bubble", tint: P.lamp, text: m.questions?.first?.question ?? "Wren asked you something", detail: "Wren is waiting on this") { go(.chat) })
        }
        if let t = School.load(), let r = t.registrationBy, let d = Day.date(r), let n = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: d).day, (0...10).contains(n) {
            out.append(Item(icon: "graduationcap", tint: P.busy, text: "Course registration closes in \(n) day\(n == 1 ? "" : "s")", detail: "about \(Day.dayLabel(d))") { go(.school) })
        }
        for m in planner.mailToAnswer.prefix(3) where m.urgent {
            out.append(Item(icon: "envelope", tint: P.busy, text: "\(m.from): \(m.subject)", detail: m.why.isEmpty ? nil : m.why) { go(.mail) })
        }
        for t in planner.todos.filter({ $0.overdue(on: Date()) }).prefix(3) {
            out.append(Item(icon: "exclamationmark.circle", tint: P.busy, text: t.title, detail: "Overdue in Things") { go(.day) })
        }
        let n = Capture.waiting().count
        if n > 0 { out.append(Item(icon: "tray.and.arrow.down", tint: P.lamp, text: "\(n) thing\(n == 1 ? "" : "s") from your phone", detail: "Wren is reading them") { go(.chat) }) }
        return out
    }

    private var attention: some View {
        let items = attentionItems
        return VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Needs you", count: items.isEmpty ? nil : "\(items.count)")
            VStack(alignment: .leading, spacing: 0) {
                if items.isEmpty {
                    Text("Nothing needs you right now. Room to think.").font(.system(size: 13)).foregroundStyle(P.dust).padding(.vertical, 14)
                }
                ForEach(Array(items.prefix(6).enumerated()), id: \.element.id) { i, it in
                    Button(action: it.action) {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: it.icon).font(.system(size: 12)).foregroundStyle(it.tint).frame(width: 16).padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(it.text).font(.system(size: 13)).foregroundStyle(P.cream).lineLimit(2).multilineTextAlignment(.leading)
                                if let d = it.detail { Text(d).font(.system(size: 11.5)).foregroundStyle(P.dim).lineLimit(1) }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 10).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if i < min(items.count, 6) - 1 { Rectangle().fill(P.rule).frame(height: 1) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
            .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
        }
    }

    // MARK: Coming up

    private struct Up: Identifiable { var id = UUID(); var at: Date; var title: String; var context: String?; var color: Color }

    private func comingUp(_ today: Date) -> some View {
        let now = Date()
        var ups: [Up] = []
        for e in planner.events.filter({ $0.end > now && Calendar.current.isDate($0.start, inSameDayAs: today) && !$0.madeByPlain }) {
            ups.append(Up(at: e.start, title: e.title, context: e.location, color: P.color(planner.isClass(e) ? .class : .work)))
        }
        if let t = School.load() {
            for (c, s) in School.slots(t, on: today) where !School.skipping(t, c.code, on: today) {
                guard let at = Day.at(today, s.start), at > now.addingTimeInterval(-3600) else { continue }
                let note = School.attendanceWarning(c).map { _ in "Attendance counts" } ?? (s.online == true ? "Online" : s.room)
                ups.append(Up(at: at, title: "\(c.code) \(c.title)", context: note, color: P.color(.class)))
            }
        }
        for b in ((planner.store.load(Day.key(today)) ?? (Calendar.current.isDate(planner.day, inSameDayAs: today) ? planner.plan : nil))?.blocks ?? []) where !b.isFixed && b.start > now && b.kind != .rest && b.state != .removed {
            ups.append(Up(at: b.start, title: b.title, context: b.note, color: P.color(b.kind)))
        }
        let list = Array(ups.sorted { $0.at < $1.at }.prefix(6))
        return VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Coming up")
            VStack(alignment: .leading, spacing: 0) {
                if list.isEmpty { Text("Nothing else today.").font(.system(size: 13)).foregroundStyle(P.dust).padding(.vertical, 14) }
                ForEach(Array(list.enumerated()), id: \.element.id) { i, u in
                    HStack(alignment: .top, spacing: 10) {
                        Text(Day.time.string(from: u.at)).font(.system(size: 12).monospacedDigit()).foregroundStyle(P.dust).frame(width: 64, alignment: .leading)
                        RoundedRectangle(cornerRadius: 1).fill(u.color).frame(width: 3, height: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(u.title).font(.system(size: 13)).foregroundStyle(P.cream).lineLimit(1)
                            if let c = u.context, !c.isEmpty { Text(c).font(.system(size: 11.5)).foregroundStyle(P.dim).lineLimit(1) }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 8)
                    if i < list.count - 1 { Rectangle().fill(P.rule).frame(height: 1) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
            .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
