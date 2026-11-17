import AppKit
import SwiftUI

/// Keeps bedtime. From the start of the wind-down the screens dim a little more every few minutes,
/// at bedtime they turn grey, and reminders keep coming until the Mac goes quiet. Two "15 more
/// minutes" a night are allowed. Everything lifts at wake time.
final class Bedtime: ObservableObject {
    enum Stage: Equatable { case off, windDown, bedtime, late }

    @Published private(set) var stage: Stage = .off
    @Published private(set) var dim: Double = 0
    @Published private(set) var snoozedUntil: Date?
    @Published private(set) var snoozesTonight = 0
    static let maxSnoozes = 2

    private let planner: Planner
    private var overlays: [NSWindow] = []
    private var pill: NSPanel?
    private var timer: Timer?
    private var lastReminder: Date?
    private var grey = false
    private var night: String?

    init(planner: Planner) {
        self.planner = planner
        // "Not tonight" survives a restart.
        if let until = UserDefaults.standard.object(forKey: "bedtimeSkipUntil") as? Date, until > Date() {
            snoozedUntil = until
            snoozesTonight = Self.maxSnoozes
        }
    }

    /// Bedtime mode is off for tonight (until the morning).
    var skippedTonight: Bool { (UserDefaults.standard.object(forKey: "bedtimeSkipUntil") as? Date).map { $0 > Date() } ?? false }

    /// Tonight's bedtime, for the menu bar: nil when bedtime mode is off in Settings.
    var tonight: Date? {
        guard planner.profile.enforceBedtime, !planner.profile.isEmpty else { return nil }
        return Self.window(planner.profile, now: Date())?.bed
    }

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.tick() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.rebuildOverlays()
        }
        tick()
    }

    /// The night around `now`: wind-down start, bedtime and the next wake. Bedtime after midnight
    /// works too. When `now` isn't in a night, the next one.
    static func window(_ p: WrenProfile, now: Date) -> (windStart: Date, bed: Date, wake: Date)? {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        var nights: [(Date, Date, Date)] = []
        for offset in -1...1 {
            let d = cal.date(byAdding: .day, value: offset, to: today)!
            guard let bed = Day.at(d, p.bed), var wake = Day.at(d, p.wake) else { continue }
            while wake <= bed { wake = cal.date(byAdding: .day, value: 1, to: wake)! }
            nights.append((bed.addingTimeInterval(Double(-p.windDownMinutes * 60)), bed, wake))
        }
        return nights.first { now >= $0.0 && now < $0.2 } ?? nights.first { $0.0 > now }
    }

    /// The stage and dimming for a moment: 0 to 0.35 over the wind-down, 0.5 at bed, 0.6 after.
    static func stage(_ p: WrenProfile, now: Date, snoozedUntil: Date?) -> (Stage, Double) {
        guard p.enforceBedtime, !p.isEmpty, let w = window(p, now: now), now >= w.windStart, now < w.wake else { return (.off, 0) }
        // "Not tonight": fully off, no dimming and no bar, until the morning.
        if let skip = UserDefaults.standard.object(forKey: "bedtimeSkipUntil") as? Date, now < skip { return (.off, 0) }
        if let s = snoozedUntil, now < s { return (.windDown, 0.1) }
        if now < w.bed {
            let f = now.timeIntervalSince(w.windStart) / max(60, w.bed.timeIntervalSince(w.windStart))
            return (.windDown, 0.08 + 0.27 * f)
        }
        return now.timeIntervalSince(w.bed) < 30 * 60 ? (.bedtime, 0.5) : (.late, 0.6)
    }

    func tick(now: Date = Date()) {
        let p = planner.profile
        let (st, d) = Self.stage(p, now: now, snoozedUntil: snoozedUntil)
        if let w = Self.window(p, now: now) {
            let key = Day.key(w.bed)
            if night != key { night = key; snoozesTonight = 0; snoozedUntil = nil }
        }
        let was = stage
        stage = st
        dim = d
        apply(dim: d, grey: (st == .bedtime || st == .late) && p.grayAtBedtime)
        if st == .off { hidePill(); return }
        showPill()
        // Reminders: at the start of each stage, then every 10 minutes after bedtime.
        let due = st != was || (st != .windDown && now.timeIntervalSince(lastReminder ?? .distantPast) > 600)
        if due, AppUsage.secondsIdle() < 600 {
            lastReminder = now
            let bedText = Day.time.string(from: Self.window(p, now: now)?.bed ?? now)
            switch st {
            case .windDown:
                planner.notify(id: "bed", title: "Time to wind down", body: "Bed at \(bedText). " + p.windDown.map(\.title).joined(separator: ", "), action: "plain://plan")
            case .bedtime:
                planner.notify(id: "bed", title: "It's bedtime", body: "Save what you're doing and head to bed. Tomorrow is planned.", action: "plain://plan")
            case .late:
                planner.notify(id: "bed", title: "Still up?", body: "It's past \(bedText). Sleep makes tomorrow's plan work.", action: "plain://plan")
            case .off: break
            }
        }
    }

    func snooze() {
        guard snoozesTonight < Self.maxSnoozes else { return }
        snoozesTonight += 1
        snoozedUntil = Date().addingTimeInterval(15 * 60)
        tick()
    }

    /// Off until the morning, for a night with work to do. Works before wind-down starts too.
    func skipTonight() {
        guard let w = Self.window(planner.profile, now: Date()) else { return }
        snoozedUntil = w.wake
        snoozesTonight = Self.maxSnoozes
        UserDefaults.standard.set(w.wake, forKey: "bedtimeSkipUntil")
        objectWillChange.send()
        tick()
    }

    /// Back on for tonight.
    func resumeTonight() {
        UserDefaults.standard.removeObject(forKey: "bedtimeSkipUntil")
        snoozedUntil = nil
        snoozesTonight = 0
        objectWillChange.send()
        tick()
    }

    // MARK: Screens

    private func rebuildOverlays() {
        overlays.forEach { $0.orderOut(nil) }
        overlays = NSScreen.screens.map { screen in
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.ignoresMouseEvents = true
            w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)))
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            w.hasShadow = false
            w.setFrame(screen.frame, display: false)
            w.contentView = NSHostingView(rootView: DimView(bedtime: self))
            return w
        }
        apply(dim: dim, grey: grey)
    }

    private func apply(dim: Double, grey wantGrey: Bool) {
        if dim > 0 {
            if overlays.isEmpty { rebuildOverlays() }
            overlays.forEach { $0.orderFrontRegardless() }
        } else {
            overlays.forEach { $0.orderOut(nil) }
        }
        if wantGrey != grey { grey = wantGrey; Grayscale.set(wantGrey) }
    }

    // MARK: The pill

    private func showPill() {
        if pill == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 64), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.overlayWindow)) + 1)
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.contentView = NSHostingView(rootView: BedtimePill(bedtime: self, planner: planner))
            pill = p
        }
        guard let pill, let screen = NSScreen.main else { return }
        let size = pill.contentView?.fittingSize ?? NSSize(width: 460, height: 64)
        pill.setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: screen.visibleFrame.minY + 18, width: size.width, height: size.height), display: true)
        pill.orderFrontRegardless()
    }

    private func hidePill() { pill?.orderOut(nil) }
}

/// The dimming layer: warm and dark, so the screen feels like the evening rather than an error.
struct DimView: View {
    @ObservedObject var bedtime: Bedtime
    var body: some View {
        Color(hex: 0x0E0805).opacity(bedtime.dim)
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 2), value: bedtime.dim)
    }
}

struct BedtimePill: View {
    @ObservedObject var bedtime: Bedtime
    @ObservedObject var planner: Planner

    var body: some View {
        let p = planner.profile
        let bed = Bedtime.window(p, now: Date())?.bed ?? Date()
        HStack(spacing: 12) {
            Image(systemName: "moon.fill").font(.system(size: 14)).foregroundStyle(Color(hex: 0xF4F1DC))
                .frame(width: 32, height: 32).background(Circle().fill(Color(hex: 0x253058)))
            VStack(alignment: .leading, spacing: 1) {
                Text(title(bed)).font(.system(size: 13, weight: .semibold)).foregroundStyle(P.cream)
                Text(p.windDown.isEmpty ? "Wind down and get ready for bed" : p.windDown.map(\.title).joined(separator: ", "))
                    .font(.system(size: 12)).foregroundStyle(P.dust).lineLimit(1)
            }
            Spacer(minLength: 8)
            if bedtime.snoozesTonight < Bedtime.maxSnoozes {
                PButton("15 more minutes") { bedtime.snooze() }
            }
            PButton("Not tonight", .quiet) { bedtime.skipTonight() }
                .help("Bedtime mode stays off until the morning")
        }
        .padding(.leading, 10).padding(.trailing, 12).padding(.vertical, 10)
        .frame(width: 460)
        .background(Capsule().fill(Color(hex: 0x1D1714).opacity(0.97)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08)))
        .preferredColorScheme(.dark)
    }

    private func title(_ bed: Date) -> String {
        switch bedtime.stage {
        case .windDown:
            let m = max(0, Int(bed.timeIntervalSinceNow / 60))
            return m > 0 ? "Bed in \(m) min" : "Bedtime"
        case .bedtime: return "It's bedtime"
        case .late: return "Past bedtime, \(Day.time.string(from: bed))"
        case .off: return ""
        }
    }
}

/// Turns the whole display grey through Core Graphics' own switch (the same one Accessibility's
/// greyscale filter uses). Looked up at run time; if it isn't there, nothing happens.
enum Grayscale {
    private typealias Fn = @convention(c) (Bool) -> Void
    private static let fn: Fn? = {
        guard let h = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let sym = dlsym(h, "CGDisplayForceToGray") else { return nil }
        return unsafeBitCast(sym, to: Fn.self)
    }()

    static var available: Bool { fn != nil }

    /// Only undoes grey that Plain itself turned on, so a greyscale set in Accessibility is left alone.
    static func set(_ on: Bool) {
        let mine = UserDefaults.standard.bool(forKey: "plainTurnedGrey")
        if on { fn?(true); UserDefaults.standard.set(true, forKey: "plainTurnedGrey") }
        else if mine { fn?(false); UserDefaults.standard.set(false, forKey: "plainTurnedGrey") }
    }
}
