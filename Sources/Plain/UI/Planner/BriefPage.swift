import SwiftUI

/// The morning and evening briefs as one readable column: a lead line, then a fixed set of sections,
/// each line marked with where it came from. The evening one ends with carrying what's left to tomorrow.
struct BriefPage: View {
    @ObservedObject var planner: Planner
    var openToday: () -> Void
    enum BriefTab: String { case morning, evening, weekly }
    @StateObject private var tabMode = Box(BriefTab.morning)
    @StateObject private var weekly = Box<WeeklyBrief.Report?>(WeeklyBrief.latest())
    @StateObject private var making = Box(false)
    @StateObject private var unticked = Box(Set<String>())
    @StateObject private var carriedNow = Box<[String]?>(nil)

    private var activeDailyKind: Briefs.Kind { tabMode.value == .evening ? .evening : .morning }

    var body: some View {
        let brief = tabMode.value == .weekly ? nil : shown
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 14)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Brief").font(.system(size: 26, weight: .bold)).tracking(-0.4).foregroundStyle(P.cream)
                if tabMode.value == .weekly, let w = weekly.value {
                    Text("Week of \(w.weekOf) · made \(Day.dayLabel(w.madeAt))").font(.system(size: 14)).foregroundStyle(P.dust).lineLimit(1)
                } else if let b = brief {
                    Text("\(b.kind.title), made \(Day.time.string(from: b.made))").font(.system(size: 14)).foregroundStyle(P.dust).lineLimit(1)
                }
                Spacer(minLength: 10)
                HStack(spacing: 0) {
                    tab("Morning", .morning)
                    tab("Evening", .evening)
                    tab("Weekly", .weekly)
                }
                .padding(2).background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.ink2))
                PButton(making.value ? "Putting it together…" : "Run now", .normal) { run() }
                    .disabled(making.value)
            }
            .padding(.horizontal, 32).padding(.bottom, 16)
            Rectangle().fill(P.rule).frame(height: 1)
            if tabMode.value == .weekly {
                weeklyBody
            } else if let b = brief {
                ScrollView {
                  if b.kind == .morning {
                    MorningSheet(planner: planner, brief: b, openToday: openToday)
                        .padding(.horizontal, 32).padding(.vertical, 26)
                        .frame(maxWidth: 760, alignment: .leading)
                        .frame(maxWidth: .infinity)
                  } else {
                    VStack(alignment: .leading, spacing: 26) {
                        Text(b.lead).font(.system(size: 19, weight: .medium)).foregroundStyle(P.cream).lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                        if b.kind == .morning {
                            HStack(spacing: 8) {
                                PButton("Get started", .primary) { openToday() }
                                if !(planner.store.load(Day.key(Date()))?.isApproved ?? false) { PButton("Plan today", .normal) { planner.planForMe(Date()); openToday() } }
                            }
                        }
                        ForEach(b.sections) { s in section(s) }
                        if b.kind == .evening, !b.carry.isEmpty { carryCard(b) }
                    }
                    .padding(.horizontal, 32).padding(.vertical, 26)
                    .frame(maxWidth: 720, alignment: .leading)
                    .frame(maxWidth: .infinity)
                  }
                }
                .scrollIndicators(.never)
            } else {
                VStack(spacing: 12) {
                    WrenAvatar(size: 40)
                    Text("No \(activeDailyKind.rawValue) brief yet").font(.system(size: 17, weight: .semibold)).foregroundStyle(P.cream)
                    Text(activeDailyKind == .morning ? "It comes when you sit down after waking: what came in overnight, yesterday, today's classes and study, mail and Teams, and what Plain learned."
                                               : "It comes half an hour before you wind down: what got done, what's left to carry over, and tomorrow.")
                        .font(.system(size: 13)).foregroundStyle(P.dust).multilineTextAlignment(.center).frame(maxWidth: 380)
                    PButton("Make it now", .primary) { run() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onAppear {
            weekly.value = WeeklyBrief.latest()
            let k = planner.brief?.kind ?? (Calendar.current.component(.hour, from: Date()) >= 17 ? .evening : .morning)
            tabMode.value = k == .evening ? .evening : .morning
        }
    }

    @ViewBuilder private var weeklyBody: some View {
        if let w = weekly.value {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text(w.headline)
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(P.cream)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(w.throughputSummary)
                        .font(.system(size: 13.5))
                        .foregroundStyle(P.dust)
                        .fixedSize(horizontal: false, vertical: true)
                    weeklySection("Calibration & Rhythm", symbol: "gauge.with.needle", lines: w.calibrationNotes)
                    weeklySection("Tide Study Pacing", symbol: "graduationcap", lines: w.studyStatus)
                    weeklySection("Next 14 Days' Deadlines", symbol: "calendar.badge.exclamationmark", lines: w.upcomingDeadlines)
                    weeklySection("Stale Open Loops (>48h)", symbol: "arrow.triangle.2.circlepath", lines: w.staleLoops)
                    weeklySection("People To Check In With", symbol: "person.2", lines: w.neglectedPeople)
                }
                .padding(.horizontal, 32).padding(.vertical, 26)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.never)
        } else {
            VStack(spacing: 12) {
                WrenAvatar(size: 40)
                Text("No weekly briefing yet").font(.system(size: 17, weight: .semibold)).foregroundStyle(P.cream)
                Text("Your weekly brief brings together last week's real throughput, calibration, Tide study pacing, next 14 days' deadlines, stale open loops, and neglected contacts.")
                    .font(.system(size: 13)).foregroundStyle(P.dust).multilineTextAlignment(.center).frame(maxWidth: 420)
                PButton("Build weekly brief", .primary) { run() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder private func weeklySection(_ title: String, symbol: String, lines: [String]) -> some View {
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label(title, systemImage: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(P.dust)
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(lines, id: \.self) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            Circle().fill(P.lamp.opacity(0.8)).frame(width: 5, height: 5).offset(y: -2)
                            Text(line).font(.system(size: 13.5)).foregroundStyle(P.cream).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
                .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
            }
        }
    }

    private var shown: Briefs.Brief? {
        let day = Day.ownerDay()
        let today = Day.key(day)
        let k = activeDailyKind
        if let b = planner.brief, b.kind == k, b.day == today || k == .evening { return b }
        let yesterday = Day.key(Calendar.current.date(byAdding: .day, value: -1, to: day)!)
        return Briefs.load(k, today) ?? (k == .evening ? Briefs.load(.evening, yesterday) : nil)
    }

    private func run() {
        making.value = true
        let mode = tabMode.value
        Task {
            if mode == .weekly {
                _ = await WrenTools.run("weekly_brief", [:], planner: planner, recordUndo: false)
                await MainActor.run {
                    weekly.value = WeeklyBrief.latest()
                    making.value = false
                }
            } else {
                _ = await Briefs.build(mode == .evening ? .evening : .morning, planner: planner, post: false)
                await MainActor.run { making.value = false }
            }
        }
    }

    private func tab(_ title: String, _ t: BriefTab) -> some View {
        Button { withAnimation(.snappy(duration: 0.2)) { tabMode.value = t } } label: {
            Text(title).font(.system(size: 12.5, weight: tabMode.value == t ? .semibold : .regular))
                .foregroundStyle(tabMode.value == t ? P.cream : P.dim)
                .padding(.horizontal, 12).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: P.r(6), style: .continuous).fill(tabMode.value == t ? P.ink3 : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func section(_ s: Briefs.Section) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(s.title, systemImage: s.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(P.dust)
                .labelStyle(.titleAndIcon)
            VStack(alignment: .leading, spacing: 9) {
                ForEach(s.lines) { l in lineView(l) }
            }
        }
    }

    private func lineView(_ l: Briefs.Line) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle().fill(l.warn ? P.busy : P.rule2).frame(width: 5, height: 5).offset(y: -2)
            VStack(alignment: .leading, spacing: 2) {
                Text(l.text).font(.system(size: 14)).foregroundStyle(P.cream).fixedSize(horizontal: false, vertical: true)
                if let d = l.detail, !d.isEmpty { Text(d).font(.system(size: 12.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true).lineLimit(3) }
            }
            Spacer(minLength: 8)
            if let src = l.source {
                Text(src).font(.system(size: 11, weight: .medium)).foregroundStyle(P.dim)
                    .padding(.horizontal, 7).frame(height: 18).background(Capsule().fill(P.ink2))
                    .fixedSize()
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if let u = l.url.flatMap(URL.init(string:)) { NSWorkspace.shared.open(u) } }
        .help(l.url == nil ? "" : "Open the story")
    }

    private func carryCard(_ b: Briefs.Brief) -> some View {
        let done = b.carried || carriedNow.value != nil
        return VStack(alignment: .leading, spacing: 12) {
            Text(done ? "Carried to tomorrow" : "Carry to tomorrow").font(.system(size: 14, weight: .semibold)).foregroundStyle(P.cream)
            Text(done ? "They're on tomorrow in Things and come first when tomorrow is planned." : "Untick anything that can wait longer. The rest moves to tomorrow in Things and goes first in tomorrow's plan.")
                .font(.system(size: 12.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
            ForEach(b.carry, id: \.self) { c in
                let key = c.thingsID ?? c.title
                HStack(spacing: 10) {
                    TickBox(done: done || !unticked.value.contains(key), color: P.lamp, size: 15) {
                        guard !done else { return }
                        if unticked.value.contains(key) { unticked.value.remove(key) } else { unticked.value.insert(key) }
                    }
                    Text(c.title).font(.system(size: 13.5)).foregroundStyle(unticked.value.contains(key) && !done ? P.dim : P.cream)
                    Spacer()
                }
            }
            if !done {
                HStack(spacing: 8) {
                    let picked = b.carry.filter { !unticked.value.contains($0.thingsID ?? $0.title) }
                    PButton("Carry \(picked.count) to tomorrow", .primary) {
                        let which = picked.map { $0.thingsID ?? $0.title }
                        Task {
                            let moved = await Briefs.carry(which, planner: planner)
                            await MainActor.run { withAnimation(.smooth(duration: 0.3)) { carriedNow.value = moved } }
                        }
                    }
                    .disabled(picked.isEmpty)
                    PButton("Plan tomorrow", .quiet) { planner.beginCheckIn() }
                }
            } else if let moved = carriedNow.value {
                StepList(steps: ["Moved \(moved.count) to tomorrow"])
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.lamp.opacity(0.3)))
    }
}
