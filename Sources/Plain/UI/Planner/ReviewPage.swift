import SwiftUI

/// How a day went: time at the Mac by app and by hour, focus against the plan, the plan's blocks kept or
/// missed, what got done in Things, and what the agents did. Today builds as it goes.
struct ReviewPage: View {
    @ObservedObject var planner: Planner
    @StateObject private var day = Box(Calendar.current.startOfDay(for: Date()))
    @StateObject private var report = Box<DailyReport?>(nil)
    @StateObject private var writing = Box(false)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 14)
            HStack(alignment: .firstTextBaseline) {
                Text("Review").font(.system(size: 26, weight: .semibold)).foregroundStyle(P.cream).tracking(-0.3)
                Spacer()
                HStack(spacing: 4) {
                    HeaderIcon(symbol: "chevron.left", help: "Day before") { move(-1) }
                    Text(label).font(.system(size: 13, weight: .medium)).foregroundStyle(P.cream).frame(minWidth: 110)
                    HeaderIcon(symbol: "chevron.right", help: "Day after") { move(1) }.disabled(Calendar.current.isDateInToday(day.value))
                }
            }
            .padding(.horizontal, 28)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let r = report.value { content(r) } else { HStack(spacing: 8) { Spinner(); Text("Adding up the day").foregroundStyle(P.dust) }.padding(.top, 30) }
                }
                .frame(maxWidth: 760, alignment: .leading)
                .padding(.horizontal, 28).padding(.top, 18).padding(.bottom, 40)
            }
        }
        .task(id: day.value) { await load() }
    }

    private var label: String {
        if Calendar.current.isDateInToday(day.value) { return "Today" }
        if Calendar.current.isDateInYesterday(day.value) { return "Yesterday" }
        let f = DateFormatter(); f.setLocalizedDateFormatFromTemplate("EEE d MMM"); return f.string(from: day.value)
    }

    private func move(_ n: Int) {
        guard let d = Calendar.current.date(byAdding: .day, value: n, to: day.value), d <= Date(), Date().timeIntervalSince(d) < 35 * 86_400 else { return }
        report.value = nil
        day.value = d
    }

    /// Made-up numbers for screenshots.
    static var preview: DailyReport?

    private func load() async {
        if let p = Self.preview { report.value = p; return }
        let r = await planner.report(for: day.value)
        await MainActor.run { report.value = r }
    }

    @ViewBuilder private func content(_ r: DailyReport) -> some View {
        // The note, or a way to get one.
        if let note = r.note {
            HStack(alignment: .top, spacing: 10) {
                WrenAvatar(size: 24)
                Text(note).font(.system(size: 13.5)).foregroundStyle(P.cream).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            .padding(.bottom, 22)
        } else if r.screenMinutes > 0 {
            HStack(spacing: 10) {
                Text(Calendar.current.isDateInToday(day.value) ? "\(planner.identity.displayName) writes this up in the evening." : "No write-up for this day.")
                    .font(.system(size: 12.5)).foregroundStyle(P.dim)
                if writing.value { Spinner() } else {
                    PButton("Write it up now", .quiet) {
                        writing.value = true
                        Task {
                            var x = r
                            x.note = await planner.writeNote(r)
                            JSONFiles.save(x, to: Planner.reviewsDir.appendingPathComponent("\(r.day).json"))
                            await MainActor.run { report.value = x; writing.value = false }
                        }
                    }
                }
            }
            .padding(.bottom, 22)
        }

        HStack(spacing: 12) {
            tile("At the Mac", Day.duration(r.screenMinutes), r.first.map { "From \(Day.time.string(from: $0))" + (r.last.map { " to \(Day.time.string(from: $0))" } ?? "") } ?? "Nothing yet")
            tile("Focused", Day.duration(r.focusMinutes), r.plannedFocus > 0 ? "of \(Day.duration(r.plannedFocus)) planned" : (r.studyMinutes > 0 ? "\(Day.duration(r.studyMinutes)) studying" : "No plan"),
                 progress: r.plannedFocus > 0 ? Double(r.focusMinutes) / Double(r.plannedFocus) : nil)
            tile("Blocks kept", r.blocks.isEmpty ? "–" : "\(r.keptBlocks) of \(r.blocks.count)", r.blocks.isEmpty ? "No blocks yet" : "\(r.blocks.filter { $0.status == .missed }.count) missed")
            tile("To-dos done", "\(r.thingsDone.count)", r.mailHandled > 0 ? "\(r.mailHandled) email\(r.mailHandled == 1 ? "" : "s") sent" : "In Things")
        }
        .padding(.bottom, 28)

        if !r.apps.isEmpty {
            header("Where your time went")
            VStack(spacing: 8) {
                let top = Double(max(1, r.apps.first?.minutes ?? 1))
                ForEach(Array(r.apps.prefix(8).enumerated()), id: \.offset) { _, a in
                    HStack(spacing: 12) {
                        Text(a.name).font(.system(size: 12.5)).foregroundStyle(P.cream).lineLimit(1).frame(width: 140, alignment: .leading)
                        GeometryReader { g in
                            UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 0, bottomTrailingRadius: 4, topTrailingRadius: 4)
                                .fill(P.lamp.opacity(0.85))
                                .frame(width: max(3, g.size.width * Double(a.minutes) / top))
                        }
                        .frame(height: 12)
                        Text(Day.duration(a.minutes)).font(.system(size: 12).monospacedDigit()).foregroundStyle(P.dust).frame(width: 56, alignment: .trailing)
                    }
                    .help("\(a.name): \(Day.duration(a.minutes)), \(Int(Double(a.minutes) / Double(max(1, r.screenMinutes)) * 100))% of your time at the Mac")
                }
            }
            .padding(16).background(card).padding(.bottom, 28)

            header("Through the day")
            hours(r).padding(16).background(card).padding(.bottom, 28)
        }

        if !r.blocks.isEmpty {
            header("Your plan")
            VStack(spacing: 0) {
                ForEach(Array(r.blocks.enumerated()), id: \.offset) { i, b in
                    HStack(spacing: 12) {
                        status(b.status)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(b.title).font(.system(size: 13, weight: .medium)).foregroundStyle(P.cream).lineLimit(1)
                            Text(Day.time.string(from: b.start)).font(.system(size: 11.5)).foregroundStyle(P.dim)
                        }
                        Spacer()
                        Text("\(Day.duration(b.done)) of \(Day.duration(b.planned))").font(.system(size: 12).monospacedDigit()).foregroundStyle(P.dust)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    if i < r.blocks.count - 1 { SDivider() }
                }
            }
            .background(card).padding(.bottom, 28)
        }

        if !r.thingsDone.isEmpty {
            header("Done in Things")
            list(r.thingsDone, icon: "checkmark.circle.fill", tint: P.free)
        }
        if !r.sessions.isEmpty {
            header("Focus sessions")
            list(r.sessions.map { "\(Day.time.string(from: $0.start))  \($0.title) · \(Day.duration($0.minutes))" }, icon: "timer", tint: P.lamp)
        }
        if !r.botRuns.isEmpty {
            header("Your bots did")
            list(r.botRuns, icon: "sparkle", tint: P.dust)
        }
        if r.screenMinutes == 0 && r.blocks.isEmpty && r.thingsDone.isEmpty {
            Text("Nothing recorded for this day.").font(.system(size: 13)).foregroundStyle(P.dim)
        }
    }

    private var card: some View {
        RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink1).overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
    }

    private func header(_ t: String) -> some View {
        Text(t.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.7).foregroundStyle(P.dim).padding(.leading, 2).padding(.bottom, 10)
    }

    private func tile(_ title: String, _ value: String, _ sub: String, progress: Double? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(P.dim)
            Text(value).font(.system(size: 22, weight: .semibold).monospacedDigit()).foregroundStyle(P.cream)
            if let progress {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(P.ink3)
                        Capsule().fill(P.lamp).frame(width: g.size.width * min(1, progress))
                    }
                }
                .frame(height: 4)
            }
            Text(sub).font(.system(size: 11.5)).foregroundStyle(P.dust).lineLimit(1)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading).background(card)
    }

    private func hours(_ r: DailyReport) -> some View {
        let lo = max(0, min(7, r.hours.firstIndex { $0 > 0 } ?? 7)), hi = max(lo + 8, min(24, (r.hours.lastIndex { $0 > 0 } ?? 21) + 1))
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(lo..<hi, id: \.self) { h in
                    VStack(spacing: 0) {
                        Spacer(minLength: 0)
                        UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 0, bottomTrailingRadius: 0, topTrailingRadius: 4)
                            .fill(r.hours[h] > 0 ? P.lamp.opacity(0.85) : P.ink3)
                            .frame(height: max(2, 70 * Double(r.hours[h]) / 60))
                    }
                    .frame(maxWidth: .infinity).frame(height: 70)
                    .help("\(h):00 – \(h + 1):00 · \(r.hours[h]) min at the Mac")
                }
            }
            HStack(spacing: 4) {
                ForEach(lo..<hi, id: \.self) { h in
                    Text(h % 3 == 0 ? Day.time.string(from: Day.at(Date(), h)).replacingOccurrences(of: ":00", with: "") : "")
                        .font(.system(size: 10).monospacedDigit()).foregroundStyle(P.dim).frame(maxWidth: .infinity).lineLimit(1).fixedSize()
                        .frame(maxWidth: .infinity)
                }
            }
        }
    }

    private func status(_ s: DailyReport.Block.Status) -> some View {
        let (icon, tint, word): (String, Color, String) = {
            switch s {
            case .kept, .ahead: return ("checkmark.circle.fill", P.free, "Kept")
            case .partly: return ("circle.lefthalf.filled", P.lamp, "Partly")
            case .missed: return ("xmark.circle", P.busy, "Missed")
            }
        }()
        return HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 12)).foregroundStyle(tint)
            Text(word).font(.system(size: 11.5, weight: .medium)).foregroundStyle(P.dust)
        }
        .frame(width: 70, alignment: .leading)
    }

    private func list(_ items: [String], icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(items.prefix(20).enumerated()), id: \.offset) { i, t in
                HStack(spacing: 10) {
                    Image(systemName: icon).font(.system(size: 11)).foregroundStyle(tint)
                    Text(t).font(.system(size: 13)).foregroundStyle(P.cream).lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.vertical, 9)
                if i < min(items.count, 20) - 1 { SDivider() }
            }
        }
        .background(card).padding(.bottom, 28)
    }
}
