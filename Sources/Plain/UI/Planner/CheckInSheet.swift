import SwiftUI

/// The evening check-in: how today went, a few questions, then tomorrow's draft to approve.
struct CheckInSheet: View {
    @ObservedObject var planner: Planner

    var body: some View {
        if let c = planner.checkIn {
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    NightScene(date: c.target)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .bottom, spacing: 8) {
                            PixelClock(text: clock.digits, pixel: 5, ink: RGBA(0xF4F1DC))
                            if !clock.suffix.isEmpty { Text(clock.suffix).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(hex: 0xC9CBE0)) }
                        }
                        if c.phase != .ready { Text(subtitle(c)).font(.system(size: 13)).foregroundStyle(Color(hex: 0xC9CBE0)) }
                    }
                    .padding(.leading, 32).padding(.top, c.phase == .ready ? 30 : 34)
                    HStack { Spacer()
                        Button { planner.checkIn = nil } label: {
                            Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(hex: 0xC9CBE0))
                                .frame(width: 30, height: 30).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).keyboardShortcut(.cancelAction).help("Close")
                    }
                    .padding(14)
                }
                .frame(height: c.phase == .ready ? 96 : 196)
                .clipped()

                Group {
                    switch c.phase {
                    case .review: ReviewStep(planner: planner, review: c.review)
                    case .asking: QuestionStep(planner: planner, checkIn: c)
                    case .drafting: DraftingStep(checkIn: c)
                    case .ready: DraftReview(planner: planner, checkIn: c)
                    case .failed(let why): failed(why)
                    }
                }
                .padding(.horizontal, 32).padding(.top, 26).padding(.bottom, 28)
            }
            .frame(width: 760)
            .background(P.ink1)
            .clipShape(RoundedRectangle(cornerRadius: P.r(18), style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: P.r(18), style: .continuous).strokeBorder(P.rule2))
            .shadow(color: .black.opacity(0.6), radius: 60, y: 30)
            .animation(.easeOut(duration: 0.25), value: c.phase)
        }
    }

    /// "10:00" in the pixel font, with "pm" beside it in type.
    private var clock: (digits: String, suffix: String) {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("j:mm")
        let s = f.string(from: Date())
        let digits = String(s.filter { $0.isNumber || $0 == ":" })
        let suffix = s.filter { $0.isLetter }.lowercased()
        return (digits, suffix)
    }

    private func subtitle(_ c: CheckIn) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEE d MMMM")
        let today = DateFormatter().weekdaySymbols[Calendar.current.component(.weekday, from: Date()) - 1]
        if Calendar.current.isDateInToday(c.target) { return "Planning the rest of today." }
        let evening = Calendar.current.component(.hour, from: Date()) >= 17
        return evening ? "\(today) night. Setting up \(f.string(from: c.target))." : "Setting up \(f.string(from: c.target))."
    }

    private func failed(_ why: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("\(planner.identity.displayName) couldn't draft the day").font(.system(size: 20, weight: .semibold)).foregroundStyle(P.cream)
            Text(why).foregroundStyle(P.dust)
            HStack { PButton("Back", .quiet) { planner.previousQuestion() }; Spacer(); PButton("Try again", .primary) { planner.nextQuestion() } }
        }
    }
}

// MARK: - Steps

struct ReviewStep: View {
    @ObservedObject var planner: Planner
    var review: DayReview?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                WrenAvatar(size: 36)
                VStack(alignment: .leading, spacing: 6) {
                    Text("How today went").font(.system(size: 20, weight: .semibold)).foregroundStyle(P.cream)
                    if let r = review {
                        Text(headline(r)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                        HStack(alignment: .top, spacing: 28) {
                            column("Finished", r.done.isEmpty ? ["Nothing ticked off in Things"] : Array(r.done.prefix(5)), P.free)
                            column("Moves to tomorrow", r.slipped.isEmpty ? ["Nothing slipped"] : r.slipped.prefix(5).map(\.title), P.lamp)
                            if !r.topApps.isEmpty { column("Where your attention went", r.topApps.prefix(4).map { "\($0.name), \(Day.duration($0.minutes))" }, P.dust) }
                        }
                        .padding(.top, 14)
                        Text("I'm writing today's note to \(URL(fileURLWithPath: planner.settings.notesFolder).lastPathComponent).")
                            .font(.system(size: 12)).foregroundStyle(P.dim).padding(.top, 14)
                    }
                }
            }
            HStack { Spacer(); PButton("Plan tomorrow", .primary) { planner.nextQuestion() }.keyboardShortcut(.defaultAction) }
                .padding(.top, 22)
        }
    }

    private func headline(_ r: DayReview) -> String {
        guard r.plannedFocus > 0 else { return "No plan today, so here's what happened." }
        let pct = Int(Double(r.actualFocus) / Double(max(1, r.plannedFocus)) * 100)
        return "You planned \(Day.duration(r.plannedFocus)) of focused work and did \(Day.duration(r.actualFocus)), about \(pct)%."
            + (r.studyMinutes > 0 ? " \(Day.duration(r.studyMinutes)) of that was in Tide." : "")
    }

    private func column(_ title: String, _ lines: [String], _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(P.cream)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Circle().fill(c).frame(width: 5, height: 5).offset(y: -2)
                    Text(l).font(.system(size: 12.5)).foregroundStyle(P.dust).lineLimit(2)
                }
            }
        }
        .frame(maxWidth: 220, alignment: .leading)
    }
}

struct QuestionStep: View {
    @ObservedObject var planner: Planner
    var checkIn: CheckIn
    @StateObject private var note = Box("")

    var body: some View {
        let q = checkIn.questions[checkIn.step]
        let picks = checkIn.picks[q.key] ?? []
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                ForEach(0...checkIn.questions.count, id: \.self) { i in
                    Capsule().fill(i <= checkIn.step ? P.lamp : P.rule2).frame(height: 3)
                }
            }
            .padding(.bottom, 22)
            HStack(alignment: .top, spacing: 14) {
                WrenAvatar(size: 36)
                VStack(alignment: .leading, spacing: 0) {
                    Text(q.title).font(.system(size: 20, weight: .semibold)).foregroundStyle(P.cream).padding(.top, 2)
                    Text(q.why).foregroundStyle(P.dust).padding(.top, 6).padding(.bottom, 18).fixedSize(horizontal: false, vertical: true)
                    if q.key == .blocks {
                        BlocksEditor(planner: planner, checkIn: checkIn)
                    } else if q.key == .note {
                        ZStack(alignment: .topLeading) {
                            if note.value.isEmpty {
                                Text("Seeing Ada at 7, gym after work, want to read for an hour…").foregroundStyle(P.dim).allowsHitTesting(false)
                            }
                            ComposerField(text: note, placeholder: "") { finish() }
                        }
                        .font(.system(size: 13.5))
                        .frame(height: 64)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: P.r(10)).fill(P.ink2))
                        .overlay(RoundedRectangle(cornerRadius: P.r(10)).strokeBorder(P.rule2))
                        .onAppear { note.value = checkIn.note }
                    } else {
                        VStack(spacing: 8) {
                            ForEach(Array(q.choices.enumerated()), id: \.element.id) { i, ch in
                                ChoiceRow(choice: ch, index: i, multi: q.multi, order: q.multi ? (picks.firstIndex(of: ch.id).map { $0 + 1 }) : nil,
                                          on: picks.contains(ch.id)) { planner.pick(ch.id) }
                            }
                        }
                    }
                    HStack {
                        if checkIn.step > 0 { PButton("Back", .quiet) { planner.previousQuestion() } }
                        else { PButton("Skip the questions, just plan it", .quiet) { planner.checkIn = nil; planner.planForMe(checkIn.target) } }
                        Spacer()
                        Text(hint(q, picks)).font(.system(size: 12)).foregroundStyle(P.dim)
                        Spacer()
                        PButton(checkIn.step == checkIn.questions.count - 1 ? "Draft the day" : "Next", .primary) { finish() }
                            .keyboardShortcut(.defaultAction)
                            .disabled(q.key == .blocks && !checkIn.wrenDecides && !Planner.windowProblems(checkIn.windows).isEmpty)
                    }
                    .padding(.top, 22)
                }
            }
        }
        .background(KeyCatcher { key in
            guard q.key != .note, q.key != .blocks, let n = Int(key), n >= 1, n <= q.choices.count else { return false }
            planner.pick(q.choices[n - 1].id)
            return true
        })
    }

    private func finish() {
        if checkIn.questions[checkIn.step].key == .note { planner.checkIn?.note = note.value }
        planner.nextQuestion()
    }

    private func hint(_ q: CheckIn.Question, _ picks: [String]) -> String {
        if q.key == .note { return "Optional" }
        if q.key == .blocks {
            if checkIn.wrenDecides { return "\(planner.identity.displayName) will pick the times" }
            let w = checkIn.windows
            if !Planner.windowProblems(w).isEmpty { return "Fix the highlighted block first" }
            let work = w.filter { $0.kind == .work }.count, study = w.filter { $0.kind == .study }.count
            if w.isEmpty { return "No fixed blocks. I'll fit things around your day" }
            return [work > 0 ? "\(work) work block\(work == 1 ? "" : "s")" : nil, study > 0 ? "\(study) study block\(study == 1 ? "" : "s")" : nil].compactMap { $0 }.joined(separator: ", ")
        }
        if q.multi { return q.key == .classes ? "\(picks.count) of \(q.choices.count) going" : "\(picks.count) of \(q.max) picked" }
        return "Press a number to answer"
    }
}

/// The day's work and study blocks: as many as the user wants, each with its own times.
struct BlocksEditor: View {
    @ObservedObject var planner: Planner
    var checkIn: CheckIn

    var body: some View {
        let bad = Planner.windowProblems(checkIn.windows)
        VStack(alignment: .leading, spacing: 8) {
            Button { planner.setWrenDecides(!checkIn.wrenDecides) } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Not sure? Let \(planner.identity.displayName) decide").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(P.cream)
                        Text("\(planner.identity.displayName) looks at your calendar and to-dos and picks the best times, with breaks and free time")
                            .font(.system(size: 12.5)).foregroundStyle(P.dust)
                    }
                    Spacer()
                    RoundedRectangle(cornerRadius: P.r(5)).fill(checkIn.wrenDecides ? P.lamp : .clear)
                        .overlay(RoundedRectangle(cornerRadius: P.r(5)).strokeBorder(checkIn.wrenDecides ? P.lamp : P.rule2, lineWidth: 1.5))
                        .overlay(Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(P.lampInk).opacity(checkIn.wrenDecides ? 1 : 0))
                        .frame(width: 16, height: 16)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: P.r(10)).fill(checkIn.wrenDecides ? P.lamp.opacity(0.08) : P.ink2))
                .overlay(RoundedRectangle(cornerRadius: P.r(10)).strokeBorder(checkIn.wrenDecides ? P.lamp : P.rule2))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if !checkIn.wrenDecides {
                rows(bad).frame(height: checkIn.windows.count > 4 ? 4 * 60 : nil)
                HStack(spacing: 8) {
                    PButton("Add a work block") { planner.addWindow(.work) }
                    PButton("Add a study block") { planner.addWindow(.study) }
                    Spacer()
                }
                .padding(.top, 4)
            }
        }
    }

    /// Scrolls once there are more than four, so the sheet keeps its size.
    @ViewBuilder private func rows(_ bad: Set<Int>) -> some View {
        if checkIn.windows.count > 4 { ScrollView { list(bad) } } else { list(bad) }
    }

    private func list(_ bad: Set<Int>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(checkIn.windows.enumerated()), id: \.offset) { i, w in
                HStack(spacing: 12) {
                    KindToggle(kind: w.kind) { k in planner.updateWindow(i) { $0.kind = k } }
                    TimeField(value: Binding(get: { w.start }, set: { v in planner.updateWindow(i) { $0.start = v } }))
                    Text("to").font(.system(size: 13)).foregroundStyle(P.dim)
                    TimeField(value: Binding(get: { w.end }, set: { v in planner.updateWindow(i) { $0.end = v } }))
                    Text(length(w)).font(.system(size: 12.5).monospacedDigit()).foregroundStyle(bad.contains(i) ? P.busy : P.dim)
                    Spacer()
                    Button { planner.removeWindow(i) } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(P.dim)
                            .frame(width: 26, height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Remove this block")
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: P.r(10)).fill(P.ink2))
                .overlay(RoundedRectangle(cornerRadius: P.r(10)).strokeBorder(bad.contains(i) ? P.busy.opacity(0.8) : P.rule2))
            }
        }
    }

    private func length(_ w: CheckInAnswers.Window) -> String {
        guard let s = Day.at(Date(), w.start), let e = Day.at(Date(), w.end) else { return "" }
        if e <= s { return "Ends before it starts" }
        return Day.duration(Int(e.timeIntervalSince(s) / 60))
    }
}

/// Work or Study, as a two-way switch tinted by the block's colour.
struct KindToggle: View {
    var kind: BlockKind
    var onChange: (BlockKind) -> Void
    var body: some View {
        HStack(spacing: 0) {
            ForEach([BlockKind.work, .study], id: \.self) { k in
                Button { onChange(k) } label: {
                    HStack(spacing: 6) {
                        Circle().fill(P.color(k)).frame(width: 6, height: 6)
                        Text(k == .work ? "Work" : "Study").font(.system(size: 12.5, weight: kind == k ? .semibold : .regular))
                    }
                    .foregroundStyle(kind == k ? P.cream : P.dim)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: P.r(6)).fill(kind == k ? P.ink3 : .clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: P.r(8)).fill(P.ink1))
    }
}

struct ChoiceRow: View {
    var choice: CheckIn.Choice
    var index: Int
    var multi: Bool
    var order: Int?
    var on: Bool
    var action: () -> Void
    @StateObject private var hover = Box(false)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(P.cream)
                    if !choice.detail.isEmpty { Text(choice.detail).font(.system(size: 12.5)).foregroundStyle(P.dust) }
                }
                Spacer()
                if multi {
                    RoundedRectangle(cornerRadius: P.r(5)).fill(on ? P.lamp : .clear)
                        .overlay(RoundedRectangle(cornerRadius: P.r(5)).strokeBorder(on ? P.lamp : P.rule2, lineWidth: 1.5))
                        .overlay(Text(order.map(String.init) ?? "").font(.system(size: 10, weight: .bold)).foregroundStyle(P.lampInk))
                        .frame(width: 16, height: 16)
                } else if index < 9 {
                    Text("\(index + 1)").font(.system(size: 11.5)).foregroundStyle(P.dim)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .overlay(RoundedRectangle(cornerRadius: P.r(5)).strokeBorder(P.rule2))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: P.r(10)).fill(on ? P.lamp.opacity(0.08) : P.ink2))
            .overlay(RoundedRectangle(cornerRadius: P.r(10)).strokeBorder(on ? P.lamp : hover.value ? Color(hex: 0x5a4a3d) : P.rule2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.value = $0 }
    }
}

struct DraftingStep: View {
    var checkIn: CheckIn
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            WrenAvatar(size: 36)
            VStack(alignment: .leading, spacing: 4) {
                Text(checkIn.wrenDecides ? "Working out your day" : "Drafting the day").font(.system(size: 20, weight: .semibold)).foregroundStyle(P.cream)
                Text("Nothing changes on your calendar until you approve it.").foregroundStyle(P.dust)
                StepList(steps: checkIn.progress, pending: "Thinking it through with Claude").padding(.top, 14)
            }
            Spacer()
        }
        .frame(minHeight: 180, alignment: .top)
    }
}

/// The draft: a compact timeline on the left, what changes and why on the right.
struct DraftReview: View {
    @ObservedObject var planner: Planner
    var checkIn: CheckIn

    var body: some View {
        let d = checkIn.draft ?? DayPlan(day: Day.key(checkIn.target))
        let new = d.blocks.filter { !$0.isFixed && $0.kind != .rest }
        let breaks = d.blocks.filter { $0.kind == .rest }
        let skipped = d.blocks.filter { $0.isFixed && $0.state == .removed }
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 28) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Here's \(weekday)").font(.system(size: 20, weight: .semibold)).foregroundStyle(P.cream)
                    Text("Dashed blocks are new. Solid ones are already on your calendar.").foregroundStyle(P.dust).padding(.bottom, 14)
                    MiniDay(blocks: d.blocks, day: checkIn.target).frame(height: 500)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("What changes").font(.system(size: 13, weight: .semibold)).foregroundStyle(P.cream)
                    change("+", P.free, "\(new.count) work and study blocks\(planner.writeAccount != nil ? ", busy in Teams" : "")")
                    if !breaks.isEmpty { change("+", P.free, "\(breaks.count) breaks, shown as free") }
                    ForEach(skipped) { s in change("−", P.busy, "\(s.title) taken off the day. The series stays.") }
                    let timed = new.reduce(0) { $0 + ($1.thingsID != nil ? 1 : 0) + ($1.items?.count ?? 0) }
                    if timed > 0 { change("↻", P.lamp, "Times added to \(timed) to-do\(timed == 1 ? "" : "s") in Things 4") }
                    if planner.writeAccount == nil { change("i", P.dim, "No calendar connected, so this stays in Plain") }
                    if !d.reasoning.isEmpty {
                        Text("\(planner.identity.displayName)'s reasoning").font(.system(size: 13, weight: .semibold)).foregroundStyle(P.cream).padding(.top, 12)
                        Text(d.reasoning).font(.system(size: 12.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                    }
                    if !d.learned.isEmpty {
                        Text("\(planner.identity.displayName) will remember").font(.system(size: 13, weight: .semibold)).foregroundStyle(P.cream).padding(.top, 12)
                        ForEach(d.learned, id: \.self) { Text($0).font(.system(size: 12.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true) }
                    }
                }
                .frame(width: 250, alignment: .leading)
            }
            HStack(spacing: 8) {
                PButton("Change answers", .quiet) { planner.previousQuestion() }
                Spacer()
                PButton("Tell \(planner.identity.displayName) what to change") {
                    planner.checkIn = nil
                    planner.previewPending(d)
                }
                PButton("Put it on my calendar", .primary) { Task { await planner.approve(d) } }.keyboardShortcut(.defaultAction)
            }
            .padding(.top, 22)
        }
    }

    private var weekday: String { DateFormatter().weekdaySymbols[Calendar.current.component(.weekday, from: checkIn.target) - 1] }

    private func change(_ sign: String, _ c: Color, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(sign).font(.system(size: 12.5, weight: .bold)).foregroundStyle(c).frame(width: 12)
            Text(text).font(.system(size: 12.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The draft's day, squeezed to fit the sheet.
struct MiniDay: View {
    var blocks: [PlanBlock]
    var day: Date

    var body: some View {
        let lo = min(7.5, blocks.map { Day.hours($0.start) }.min() ?? 7.5)
        let hi = max(21.0, blocks.map { Day.hours($0.end) }.max() ?? 21)
        GeometryReader { geo in
            let scale = geo.size.height / CGFloat(hi - lo)
            ZStack(alignment: .topLeading) {
                Rectangle().fill(P.rule).frame(width: 1, height: geo.size.height).offset(x: 44)
                ForEach(Array(stride(from: Int(lo.rounded(.up)), through: Int(hi), by: 2)), id: \.self) { h in
                    Rectangle().fill(P.rule).frame(width: geo.size.width - 44, height: 1).offset(x: 44, y: CGFloat(Double(h) - lo) * scale)
                    Text(DayTimelineLabel.hour(h)).font(.system(size: 10.5).monospacedDigit()).foregroundStyle(P.dim)
                        .frame(width: 36, alignment: .trailing).offset(y: CGFloat(Double(h) - lo) * scale - 7)
                }
                let w = geo.size.width - 52
                ForEach(blocks) { b in
                    let removedWithReplacement = b.state == .removed && blocks.contains { $0.replaces == b.id }
                    let x: CGFloat = b.replaces != nil ? w / 2 + 4 : 0
                    let bw: CGFloat = b.replaces != nil || removedWithReplacement ? w / 2 - 4 : w
                    MiniBlock(block: b)
                        .frame(width: bw, height: max(6, CGFloat(b.minutes) / 60 * scale - 2))
                        .offset(x: 52 + x, y: CGFloat(Day.hours(b.start) - lo) * scale)
                }
            }
        }
    }
}

enum DayTimelineLabel {
    static func hour(_ h: Int) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("j")
        return f.string(from: Day.at(Date(), h % 24)).lowercased()
    }
}

struct MiniBlock: View {
    var block: PlanBlock
    var body: some View {
        let c = P.color(block.kind)
        let shape = RoundedRectangle(cornerRadius: P.r(5), style: .continuous)
        let tall = CGFloat(block.minutes) >= 26
        ZStack(alignment: .leading) {
            if block.kind == .rest {
                shape.fill(Color.clear).overlay(Hatch().stroke(Color(hex: 0x2a221d), lineWidth: 1).clipShape(shape)).overlay(shape.strokeBorder(P.rule2, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            } else if block.state == .removed {
                shape.strokeBorder(P.rule2, style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            } else if block.isFixed {
                shape.fill(c.opacity(0.16)).overlay(shape.strokeBorder(c.opacity(0.3)))
            } else {
                shape.fill(c.opacity(0.09)).overlay(shape.strokeBorder(c.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            }
            if tall || block.kind != .rest {
                HStack(spacing: 6) {
                    if block.kind != .rest {
                        BlockBadge(block: block, size: 12)
                    }
                    Text(block.title).font(.system(size: 11.5, weight: block.kind == .rest ? .regular : .semibold))
                        .foregroundStyle(block.state == .removed ? P.dim : block.kind == .rest ? P.dust : P.cream)
                        .strikethrough(block.state == .removed).lineLimit(1)
                    Text(Day.time.string(from: block.start)).font(.system(size: 11).monospacedDigit()).foregroundStyle(P.dim).lineLimit(1)
                }
                .padding(.horizontal, 8)
                .opacity(CGFloat(block.minutes) < 14 ? 0 : 1)
            }
        }
    }
}

/// Number keys for the check-in's choices.
struct KeyCatcher: NSViewRepresentable {
    var handle: (String) -> Bool
    func makeNSView(context: Context) -> NSView {
        let v = KeyView(); v.handle = handle
        DispatchQueue.main.async { v.window?.makeFirstResponder(v) }
        return v
    }
    func updateNSView(_ v: NSView, context: Context) { (v as? KeyView)?.handle = handle }

    final class KeyView: NSView {
        var handle: ((String) -> Bool)?
        override var acceptsFirstResponder: Bool { true }
        override func keyDown(with e: NSEvent) {
            if let c = e.charactersIgnoringModifiers, handle?(c) == true { return }
            super.keyDown(with: e)
        }
    }
}

// MARK: - The night scene

/// A pixel night sky: banded blue, stars that blink now and then, the real moon for the night, and a
/// low skyline with a palm.
struct NightScene: View {
    var date: Date
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.6)) { ctx in
            Canvas { g, size in
                let cols = 190, rows = 49
                let px = size.width / CGFloat(cols)
                let rowsShown = Int(ceil(size.height / px))
                func dot(_ x: Int, _ y: Int, _ c: Color) {
                    g.fill(Path(CGRect(x: CGFloat(x) * px, y: CGFloat(y) * px, width: px + 0.5, height: px + 0.5)), with: .color(c))
                }
                let bands: [UInt32] = [0x10162e, 0x131a35, 0x161e3c, 0x1a2343, 0x1e284a, 0x222c51, 0x253058]
                let bh = max(1, rows / bands.count)
                g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: bands[0])))
                for (i, c) in bands.enumerated() {
                    g.fill(Path(CGRect(x: 0, y: CGFloat(i * bh) * px, width: size.width, height: CGFloat(bh) * px + 1)), with: .color(Color(hex: c)))
                    if i > 0 { for x in stride(from: i % 2, to: cols, by: 2) { dot(x, i * bh - 1, Color(hex: c)) } }
                }
                // Stars, seeded so they stay put; a few blink.
                var seed: UInt64 = 7
                func rnd() -> Double { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Double(seed >> 33) / Double(1 << 31) }
                let tick = Int(ctx.date.timeIntervalSinceReferenceDate / 0.6)
                for i in 0..<70 {
                    let x = Int(rnd() * Double(cols)), y = Int(rnd() * Double(rows - 18)), bright = rnd() > 0.85
                    if (tick + i) % 23 != 0 { dot(x, y, Color(hex: 0xF4F1DC, opacity: bright ? 1 : 0.55)) }
                }
                // The moon tonight.
                let phase = Solar.moonPhase(at: Day.at(Date(), 22)), t = cos(2 * .pi * phase)
                for y in -5...5 { for x in -5...5 where x * x + y * y <= 26 {
                    let w = sqrt(max(0, 1 - pow(Double(y) / 5, 2))), xn = Double(x) / 5
                    let lit = phase < 0.5 ? xn >= t * w : xn <= -t * w
                    dot(150 + x, 12 + y, lit ? Color(hex: 0xF4F1DC) : Color(hex: 0x2f3757))
                } }
                // Skyline along the bottom of whatever height is shown.
                seed = 3
                var x = 0
                let base = rowsShown
                while x < cols {
                    let w = 6 + Int(rnd() * 12), h = 4 + Int(rnd() * 8)
                    g.fill(Path(CGRect(x: CGFloat(x) * px, y: CGFloat(base - h) * px, width: CGFloat(w) * px, height: CGFloat(h) * px)), with: .color(Color(hex: 0x0b0f22)))
                    var wy = base - h + 2
                    while wy < base - 2 {
                        var wx = x + 2
                        while wx < x + w - 2 { if rnd() > 0.82 { dot(wx, wy, Color(hex: rnd() > 0.5 ? 0xF2C46D : 0xc99a4f)) }; wx += 3 }
                        wy += 3
                    }
                    x += w + (rnd() > 0.7 ? 1 : 0)
                }
                for i in 0..<14 { dot(176 + Int(Double(i) * 0.15), base - 14 + i, Color(hex: 0x0b0f22)) }
                for (dx, dy) in [(-5, 0), (-4, -1), (-3, -1), (-2, -1), (-1, 0), (1, 0), (2, -1), (3, -1), (4, -1), (5, 0), (-3, 1), (3, 1), (-6, 1), (6, 1)] {
                    dot(176 + dx, base - 15 + dy, Color(hex: 0x0b0f22))
                }
            }
        }
    }
}
