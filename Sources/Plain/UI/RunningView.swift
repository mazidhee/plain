import SwiftUI

/// Pixel squares around a rounded frame, lit clockwise from the top centre.
/// Counting down, the lit part is the time left and it drains; it reads at a glance.
struct PixelRing: View {
    var fraction: Double
    var lit: Color
    var unlit: Color = Theme.line
    var cell: CGFloat = 6
    var gap: CGFloat = 3

    var body: some View {
        Canvas { ctx, size in
            let pts = Self.perimeter(size: size, step: cell + gap, inset: cell / 2)
            let n = pts.count
            let on = Int((Double(n) * min(1, max(0, fraction))).rounded())
            for (i, p) in pts.enumerated() {
                let r = CGRect(x: p.x - cell / 2, y: p.y - cell / 2, width: cell, height: cell)
                ctx.fill(Path(roundedRect: r, cornerRadius: 1.5), with: .color(i < on ? lit : unlit))
            }
        }
        .animation(.easeOut(duration: 0.4), value: fraction)
    }

    /// Cell centres along the frame, clockwise from top centre, skipping the corners for a rounded look.
    static func perimeter(size: CGSize, step: CGFloat, inset: CGFloat) -> [CGPoint] {
        let w = size.width - inset * 2, h = size.height - inset * 2
        let cols = max(2, Int(w / step)), rows = max(2, Int(h / step))
        let dx = w / CGFloat(cols), dy = h / CGFloat(rows)
        var top: [CGPoint] = [], right: [CGPoint] = [], bottom: [CGPoint] = [], left: [CGPoint] = []
        for c in 1..<cols { top.append(CGPoint(x: inset + CGFloat(c) * dx, y: inset)) }
        for r in 1..<rows { right.append(CGPoint(x: inset + w, y: inset + CGFloat(r) * dy)) }
        for c in stride(from: cols - 1, through: 1, by: -1) { bottom.append(CGPoint(x: inset + CGFloat(c) * dx, y: inset + h)) }
        for r in stride(from: rows - 1, through: 1, by: -1) { left.append(CGPoint(x: inset, y: inset + CGFloat(r) * dy)) }
        let mid = top.count / 2
        return Array(top[mid...]) + right + bottom + left + Array(top[..<mid])
    }
}

/// The calm focus screen: subtle header, a big pixel clock in its ring, Pause first.
struct RunningScreen: View {
    @ObservedObject var model: AppModel
    /// Opens the full Sound page; the session keeps running underneath.
    var openSound: () -> Void = {}
    @StateObject private var attachBox = Box(false)
    private var attaching: Bool { get { attachBox.value } nonmutating set { attachBox.value = newValue } }

    private var onBreak: Bool { model.phase == .breakTime }
    private var accent: Color { onBreak ? Theme.good : (model.plan.map { Theme.color($0.category) } ?? Theme.accent) }

    var body: some View {
        VStack(spacing: Space.l) {
            header
            if model.isTracker { countUp } else { countdown }
            controls
            NeedsYouCard()
            if !onBreak { AgendaCard(model: model, compact: true) }
            if model.isTracker || model.plan?.lockIn == true, model.plan?.taskID == nil, !onBreak { attach }
            soundRow
        }
        .frame(maxWidth: .infinity)
    }

    private var header: some View {
        VStack(spacing: Space.xs) {
            HStack(spacing: 6) {
                Image(systemName: onBreak ? "cup.and.saucer.fill" : (model.plan?.category.symbol ?? "bolt.fill"))
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(accent)
                Text(kicker).font(TypeScale.meta).foregroundStyle(Theme.muted)
            }
            if !onBreak, let plan = model.plan, !(plan.lockIn && plan.taskID == nil), !plan.title.isEmpty {
                Text(plan.displayTitle).font(TypeScale.heading).foregroundStyle(Theme.text)
                    .multilineTextAlignment(.center).lineLimit(2)
            }
        }
    }

    private var kicker: String {
        if onBreak {
            if let p = model.plan, p.hasNextRound { return "Break · \(model.breakMinutes) min · round \(p.round + 1) of \(p.rounds) next" }
            return "Break · \(model.breakMinutes) min"
        }
        guard let plan = model.plan else { return "" }
        var parts = [plan.category.label]
        if plan.rounds > 1 { parts.append("Round \(plan.round) of \(plan.rounds)") }
        if plan.lockIn && plan.taskID == nil { parts.append("Lock in") }
        if let t = model.trackedIncludingNow, t > 0 { parts.append("\(Duration.short(t)) on this to-do") }
        return parts.joined(separator: " · ")
    }

    private var countdown: some View {
        ZStack {
            PixelRing(fraction: 1 - model.progress, lit: model.isPaused ? Theme.muted : accent)
            VStack(spacing: Space.s) {
                PixelClock(text: model.clockText, pixel: 6, ink: model.isPaused ? Theme.pausedInk : Theme.textInk)
                Text(model.isPaused ? "Paused" : endsText)
                    .font(TypeScale.meta).foregroundStyle(model.isPaused ? accent : Theme.muted)
            }
        }
        .frame(width: 312, height: 120)
    }

    private var endsText: String {
        let t = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }
        let ends = Date().addingTimeInterval(model.remaining)
        guard let p = model.plan, p.rounds > 1 else { return "Ends \(t(ends))" }
        // The rest of the run: what's left now, then each remaining break and round.
        let left = p.rounds - p.round
        let more = onBreak ? Double((p.roundLength ?? p.minutes) * (left) + model.settings.shortBreak * max(0, left - 1))
                           : Double(((p.roundLength ?? p.minutes) + model.settings.shortBreak) * left)
        let runEnd = ends.addingTimeInterval(more * model.machine.secondsPerMinute)
        return left > 0 ? "Ends \(t(ends)) · run ends \(t(runEnd))" : "Ends \(t(ends)) · last round"
    }

    /// Count-up looks different on purpose: no frame to drain, a track that grows a cell a minute.
    private var countUp: some View {
        let minutes = Int(model.elapsed / model.machine.secondsPerMinute)
        let lap = minutes % 30
        return VStack(spacing: Space.m) {
            HStack(alignment: .center, spacing: Space.m) {
                Image(systemName: "arrow.up").font(.system(size: 20, weight: .heavy)).foregroundStyle(accent)
                PixelClock(text: model.clockText, pixel: 6, ink: model.isPaused ? Theme.pausedInk : Theme.textInk)
            }
            HStack(spacing: 3) {
                ForEach(0..<30, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1.5).fill(i < lap ? accent : (i == lap && !model.isPaused ? accent.opacity(0.45) : Theme.line))
                        .frame(width: 6, height: 6)
                }
            }
            Text(countUpCaption(minutes)).font(TypeScale.meta).foregroundStyle(model.isPaused ? accent : Theme.muted)
        }
        .frame(height: 120)
    }

    private func countUpCaption(_ minutes: Int) -> String {
        if model.isPaused { return "Paused" }
        let since = model.machine.startedAt.map { "Since \($0.formatted(date: .omitted, time: .shortened))" } ?? "Counting up"
        let laps = minutes >= 30 ? " · \(minutes / 30)×30 min" : ""
        return model.plan?.tiedToTide == true ? "\(since) · stops when you leave Tide" : "\(since)\(laps)"
    }

    private var controls: some View {
        HStack(alignment: .top, spacing: Space.m) {
            if onBreak, let p = model.plan, p.hasNextRound {
                PrimaryButton(label: "Start round \(p.round + 1)", symbol: "forward.fill", accent: accent, width: 180) { model.skipBreak() }
                GhostControl(symbol: "stop.fill", caption: "End run", tooltip: "Stop here; the rounds so far are saved.") { model.endRun() }
            } else if onBreak {
                PrimaryButton(label: "Skip break", symbol: "forward.fill", accent: accent, width: 160) { model.cancel() }
            } else if model.isTracker {
                PrimaryButton(label: model.isPaused ? "Resume" : "Pause", symbol: model.isPaused ? "play.fill" : "pause.fill", accent: accent, width: 140) { model.togglePause() }
                GhostControl(symbol: "stop.fill", caption: "Stop") { model.finishEarly() }
                GhostControl(symbol: "xmark", caption: "Cancel") { model.cancel() }
            } else {
                GhostControl(symbol: "plus", caption: "Add 5", label: "5") { model.extend() }
                PrimaryButton(label: model.isPaused ? "Resume" : "Pause", symbol: model.isPaused ? "play.fill" : "pause.fill", accent: accent, width: 140) { model.togglePause() }
                GhostControl(symbol: "checkmark", caption: "Finish") { model.finishEarly() }
                GhostControl(symbol: "xmark", caption: "Cancel", tooltip: "Cancel. A minute or more is still saved.") { model.cancel() }
            }
        }
        .labelsHiddenGhost()
    }

    private var attach: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if attaching {
                SearchBox(model: model)
                    .onChange(of: model.selectedTask) { _, t in
                        if let t { model.attach(t); model.pick(nil); attaching = false }
                    }
            } else {
                Button { attaching = true } label: {
                    Label("Attach a to-do", systemImage: "link").font(TypeScale.meta).foregroundStyle(Theme.muted)
                }
                .buttonStyle(PressableStyle())
                .help("The time goes onto that to-do in Things when you finish")
            }
        }
        .frame(maxWidth: .infinity, alignment: attaching ? .leading : .center)
    }

    private var soundRow: some View { SessionSoundCard(sound: model.sound, accent: accent, openSound: openSound) }
}

/// Sound during a session: the radio and the background (place + ambience) each play, pause and change
/// on their own, and the full picker is one tap away.
struct SessionSoundCard: View {
    @ObservedObject var sound: SoundController
    var accent: Color
    var openSound: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                Image(systemName: "radio").font(.system(size: 11)).frame(width: 16)
                    .foregroundStyle(sound.musicOn ? accent : Theme.muted)
                Text(sound.currentStation?.name ?? "No music").font(TypeScale.meta).foregroundStyle(Theme.text).lineLimit(1)
                if sound.musicOn && !sound.status.isEmpty {
                    Text(sound.status).font(Theme.rounded(10)).foregroundStyle(Theme.good).lineLimit(1)
                }
                Spacer(minLength: 0)
                IconButton(symbol: "backward.end.fill", size: 26, help: "Previous station") { sound.previousStation() }
                IconButton(symbol: sound.musicOn ? "pause.fill" : "play.fill", tint: sound.musicOn ? accent : nil, size: 26,
                           help: sound.musicOn ? "Pause the music" : "Play the music") { sound.toggleMusic() }
                IconButton(symbol: "forward.end.fill", size: 26, help: "Next station") { sound.nextStation() }
            }
            .frame(height: 32)
            HStack(spacing: Space.s) {
                Image(systemName: sound.currentPlace?.symbol ?? (sound.ambience == nil ? "speaker.slash" : "leaf.fill"))
                    .font(.system(size: 11)).frame(width: 16)
                    .foregroundStyle(sound.backgroundOn ? Theme.good : Theme.muted)
                Text(sound.backgroundSummary).font(TypeScale.meta)
                    .foregroundStyle(sound.hasBackground ? Theme.text : Theme.muted).lineLimit(1)
                if sound.backgroundOn && !sound.placeStatus.isEmpty {
                    Text(sound.placeStatus).font(Theme.rounded(10)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                if sound.hasBackground {
                    IconButton(symbol: sound.backgroundOn ? "pause.fill" : "play.fill", tint: sound.backgroundOn ? Theme.good : nil, size: 26,
                               help: sound.backgroundOn ? "Pause the background sounds" : "Play the background sounds") { sound.toggleBackground() }
                    IconButton(symbol: "stop.fill", size: 26, help: "Stop the background sounds (the music keeps going)") { sound.stopBackground() }
                }
            }
            .frame(height: 32)
            Divider().overlay(Theme.line).padding(.vertical, Space.xs)
            Button(action: openSound) {
                HStack(spacing: Space.xs) {
                    Image(systemName: "slider.horizontal.3").font(.system(size: 11))
                    Text("Change stations, places and volume").font(TypeScale.meta)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(Theme.muted)
                .frame(height: 22)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.xs)
        .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(Theme.card))
    }
}

private extension View {
    /// Ghost controls carry their meaning in tooltips, so the row stays one clean line.
    func labelsHiddenGhost() -> some View { self }
}

/// After a block: what happened, what was logged, and what next.
struct SummaryScreen: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let s = model.lastCompleted
        let accent = s.map { Theme.color($0.category) } ?? Theme.accent
        VStack(alignment: .leading, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(headline(s)).font(TypeScale.title).foregroundStyle(Theme.text)
                if let s {
                    Text("\(Duration.short(s.minutes)) · \(s.label == s.title && s.lockIn != true ? "\(s.category.label) · \(s.title)" : s.label)")
                        .font(TypeScale.body).foregroundStyle(Theme.muted).lineLimit(2)
                }
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                if let note = model.summaryNote {
                    Label(note, systemImage: "tray.and.arrow.down").font(TypeScale.meta).foregroundStyle(Theme.muted)
                }
                if let tracked = model.summaryTracked, tracked > 0 {
                    Label("\(Duration.short(tracked)) tracked on this to-do", systemImage: "clock").font(TypeScale.meta).foregroundStyle(accent)
                }
                if model.markedDone {
                    Label("Marked done in Things", systemImage: "checkmark.circle.fill").font(TypeScale.meta).foregroundStyle(Theme.good)
                }
            }
            HStack(spacing: Space.m) {
                if model.summaryTaskID != nil && !model.markedDone {
                    PrimaryButton(label: "Mark done in Things", symbol: "checkmark.circle.fill", accent: accent) { model.markDoneInThings() }
                } else {
                    PrimaryButton(label: "Go again", symbol: "arrow.clockwise", accent: accent) { model.again() }
                }
                GhostControl(symbol: "cup.and.saucer.fill", caption: "Break") { model.startBreak() }
                GhostControl(symbol: "house.fill", caption: "Home") { model.dismissSummary() }
            }
        }
    }

    private func headline(_ s: CompletedSession?) -> String {
        guard let s else { return "Done." }
        if s.openEnded == true { return "Tracked." }
        if let n = s.rounds, !s.endedEarly, s.round == n { return "All \(n) rounds done." }
        return s.endedEarly ? "Wrapped up early." : "Nice work."
    }
}
