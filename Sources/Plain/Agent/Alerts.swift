import AppKit
import SwiftUI
import UserNotifications

/// Alerts that reach the owner, for the server's agent (`alert`, `alert_ack`, `alert_status`). The server
/// has already decided how urgent it is, so Plain doesn't second-guess it with Focus or quiet hours:
/// - normal: a regular notification.
/// - important: a time-sensitive notification and one attention sound (the floating card instead when
///   notifications aren't allowed).
/// - urgent: all of that, a loud alarm repeating every couple of seconds and a card floating over
///   everything, on every Space and over full-screen apps, until the owner presses Acknowledge (or
///   Snooze 5 min, which rings again after five minutes), or the server calls `alert_ack`. One key rings
///   once: raising it again updates the card. Ringing stops by itself after 30 minutes.
/// Sound, card and notification sit behind `AlertSurface`; tests use a fake that never makes a sound.
protocol AlertSurface: AnyObject {
    /// Posts a notification; `done(false)` when notifications aren't allowed.
    func notify(_ a: AlertItem, timeSensitive: Bool, sound: Bool, done: @escaping (Bool) -> Void)
    /// One attention sound.
    func chime()
    /// The alarm, repeating until `stopAlarm`.
    func startAlarm()
    func stopAlarm()
    /// Shows (or updates) the floating card for `a.key`.
    func showCard(_ a: AlertItem, ringing: Bool, acknowledge: @escaping () -> Void, snooze: @escaping () -> Void)
    func closeCard(_ key: String)
}

/// Something that can be cancelled: a scheduled snooze or safety stop.
protocol AlertTimer: AnyObject { func cancel() }

struct AlertItem: Equatable {
    enum Level: String { case normal, important, urgent }
    enum State: String { case shown, ringing, snoozed, acknowledged, expired }
    var key: String
    var title: String
    var body: String
    var level: Level
    var link: String?
    var state: State = .shown
    var raised: Date
    var rings = 0
    var snoozedUntil: Date?
    var acknowledged: Date?
    /// "owner" (the card), "remote" (alert_ack) or "timeout" (the 30-minute stop).
    var acknowledgedBy: String?

    var json: [String: Any] {
        var d: [String: Any] = ["key": key, "level": level.rawValue, "state": state.rawValue, "title": title, "raisedAt": Self.iso(raised)]
        if let s = snoozedUntil, state == .snoozed { d["snoozedUntil"] = Self.iso(s) }
        if let a = acknowledged { d["acknowledgedAt"] = Self.iso(a) }
        if let b = acknowledgedBy { d["acknowledgedBy"] = b }
        return d
    }

    static func iso(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }
}

enum Alerts {
    static let snoozeSeconds: TimeInterval = 5 * 60
    static let maxRingSeconds: TimeInterval = 30 * 60

    static var surface: AlertSurface = LiveAlertSurface()
    static var now: () -> Date = { Date() }
    /// Runs `fire` on the main queue after `seconds`. Tests fire it by hand.
    static var schedule: (TimeInterval, @escaping () -> Void) -> AlertTimer = { seconds, fire in MainTimer(seconds, fire) }
    /// Where the surface is driven from: the main queue (tests run it in place).
    static var onMain: (@escaping () -> Void) -> Void = { work in
        if Thread.isMainThread { work() } else { DispatchQueue.main.async(execute: work) }
    }

    private static let lock = NSRecursiveLock()
    private static var items: [String: AlertItem] = [:]
    private static var timers: [String: AlertTimer] = [:]      // the snooze or the safety stop, per key
    private static var alarmOn = false

    /// Forgets every alert (tests).
    static func reset() {
        lock.lock(); defer { lock.unlock() }
        timers.values.forEach { $0.cancel() }
        items = [:]; timers = [:]; alarmOn = false
    }

    static func item(_ key: String) -> AlertItem? { lock.lock(); defer { lock.unlock() }; return items[key] }

    // MARK: Raise

    @discardableResult
    static func raise(title: String, body: String, level: AlertItem.Level, key: String?, link: String?) -> AlertItem {
        lock.lock(); defer { lock.unlock() }
        let key = (key?.isEmpty == false ? key! : "a" + UUID().uuidString.prefix(8).lowercased())
        let link = link?.isEmpty == false ? link : nil
        var a = items[key] ?? AlertItem(key: key, title: title, body: body, level: level, link: link, raised: now())
        a.title = title; a.body = body; a.link = link
        // An urgent alert that's already ringing isn't stacked: its card takes the new words.
        if a.state == .ringing {
            items[key] = a
            onMain { surface.showCard(a, ringing: true, acknowledge: { acknowledge(key, by: "owner") }, snooze: { snooze(key) }) }
            return a
        }
        a.level = level
        a.raised = now(); a.acknowledged = nil; a.acknowledgedBy = nil; a.snoozedUntil = nil
        timers.removeValue(forKey: key)?.cancel()
        switch level {
        case .normal:
            a.state = .shown
            items[key] = a
            onMain { surface.notify(a, timeSensitive: false, sound: true) { _ in } }
        case .important:
            a.state = .shown
            items[key] = a
            onMain {
                surface.chime()
                surface.notify(a, timeSensitive: true, sound: false) { delivered in
                    // Notifications are off for Plain: the card still gets it in front of the owner, quietly.
                    guard !delivered else { return }
                    onMain { surface.showCard(a, ringing: false, acknowledge: { acknowledge(key, by: "owner") }, snooze: { snooze(key) }) }
                }
            }
        case .urgent:
            items[key] = a
            ring(key)
        }
        return items[key] ?? a
    }

    /// Starts (or restarts after a snooze) the alarm and card for `key`, with the safety stop.
    private static func ring(_ key: String) {
        lock.lock(); defer { lock.unlock() }
        guard var a = items[key] else { return }
        a.state = .ringing
        a.rings += 1
        a.snoozedUntil = nil
        items[key] = a
        timers.removeValue(forKey: key)?.cancel()
        timers[key] = schedule(maxRingSeconds) { stop(key, state: .expired, by: "timeout") }
        let start = !alarmOn
        alarmOn = true
        onMain {
            surface.notify(a, timeSensitive: true, sound: false) { _ in }
            if start { surface.startAlarm() }
            surface.showCard(a, ringing: true, acknowledge: { acknowledge(key, by: "owner") }, snooze: { snooze(key) })
        }
    }

    /// Stops `key` ringing (or waiting to ring again) and records how it ended.
    @discardableResult
    private static func stop(_ key: String, state: AlertItem.State, by: String?) -> AlertItem? {
        lock.lock(); defer { lock.unlock() }
        guard var a = items[key] else { return nil }
        timers.removeValue(forKey: key)?.cancel()
        a.state = state
        a.snoozedUntil = state == .snoozed ? a.snoozedUntil : nil
        if state == .acknowledged || state == .expired { a.acknowledged = now(); a.acknowledgedBy = by }
        items[key] = a
        let silence = alarmOn && !items.values.contains { $0.state == .ringing }
        if silence { alarmOn = false }
        onMain {
            if silence { surface.stopAlarm() }
            surface.closeCard(key)
        }
        return a
    }

    // MARK: Acknowledge, snooze, status

    /// The owner saw it: from the card ("owner") or from elsewhere through `alert_ack` ("remote").
    @discardableResult
    static func acknowledge(_ key: String, by: String) -> AlertItem? {
        lock.lock(); defer { lock.unlock() }
        guard let a = items[key] else { return nil }
        if a.state == .acknowledged { return a }
        return stop(key, state: .acknowledged, by: by)
    }

    /// Quiet now, ringing again after five minutes.
    @discardableResult
    static func snooze(_ key: String) -> AlertItem? {
        lock.lock(); defer { lock.unlock() }
        guard var a = items[key], a.state == .ringing || a.state == .shown else { return items[key] }
        a.snoozedUntil = now().addingTimeInterval(snoozeSeconds)
        items[key] = a
        stop(key, state: .snoozed, by: nil)
        timers[key] = schedule(snoozeSeconds) {
            lock.lock(); defer { lock.unlock() }
            guard items[key]?.state == .snoozed else { return }
            if items[key]?.level == .urgent { ring(key) } else { _ = raise(title: a.title, body: a.body, level: a.level, key: key, link: a.link) }
        }
        return items[key]
    }

    static func status(_ key: String) -> AlertItem? { item(key) }

    static func recent(limit: Int = 20) -> [AlertItem] {
        lock.lock(); defer { lock.unlock() }
        return items.values.sorted { $0.raised > $1.raised }.prefix(limit).map { $0 }
    }

    static func text(_ d: [String: Any]) -> String {
        (try? JSONSerialization.data(withJSONObject: d, options: [.sortedKeys])).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    // MARK: Tools

    static func raiseTool(_ a: Args) -> ToolResult {
        let title = a.s("title"), body = a.s("body")
        guard !title.isEmpty || !body.isEmpty else { return .fail("An alert needs a title or a body.") }
        let raw = a.s("level").lowercased()
        guard let level = raw.isEmpty ? .normal : AlertItem.Level(rawValue: raw) else {
            return .fail("level is normal, important or urgent, not \"\(raw)\".")
        }
        let was = item(a.s("key"))?.state
        let item = raise(title: title.isEmpty ? "Plain" : title, body: body, level: level, key: a.s("key"), link: a.s("link"))
        var out: [String: Any] = ["key": item.key, "level": item.level.rawValue, "state": item.state.rawValue, "shown": true]
        if was == .ringing && item.state == .ringing { out["deduped"] = true }
        return .done(level == .urgent ? "Alarm: \(item.title)" : "Alerted: \(item.title)", text(out))
    }

    static func ackTool(_ a: Args) -> ToolResult {
        let key = a.s("key")
        if key.isEmpty {
            let ringing = recent(limit: 200).filter { $0.state == .ringing || $0.state == .snoozed }
            let done = ringing.compactMap { acknowledge($0.key, by: "remote") }
            return .done("Stopped \(done.count) alert\(done.count == 1 ? "" : "s")", text(["acknowledged": done.map(\.key)]))
        }
        guard let was = item(key) else { return .fail(text(["key": key, "error": "no alert with that key"])) }
        let wasRinging = was.state == .ringing || was.state == .snoozed
        let after = acknowledge(key, by: "remote") ?? was
        var out = after.json
        out["stopped"] = wasRinging
        return .done("Stopped the alert: \(after.title)", text(out))
    }

    static func statusTool(_ a: Args) -> ToolResult {
        let key = a.s("key")
        if key.isEmpty { return .read(text(["alerts": recent().map(\.json)])) }
        guard let it = status(key) else { return .read(text(["key": key, "state": "unknown"])) }
        return .read(text(it.json))
    }
}

/// A one-shot timer on the main queue.
final class MainTimer: AlertTimer {
    private let work: DispatchWorkItem
    init(_ seconds: TimeInterval, _ fire: @escaping () -> Void) {
        work = DispatchWorkItem(block: fire)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
    func cancel() { work.cancel() }
}

// MARK: - The real thing

/// Notifications through the user notification center, sounds through NSSound, and the floating card.
final class LiveAlertSurface: AlertSurface {
    private var alarm: Timer?
    private var sound: NSSound?
    private var cards: [String: NSPanel] = [:]
    private var policy: NSApplication.ActivationPolicy?
    private var volumeBefore: (Int, Bool)?

    static let alarmSound = "/System/Library/Sounds/Sosumi.aiff"
    static let chimeSound = "/System/Library/Sounds/Glass.aiff"

    func notify(_ a: AlertItem, timeSensitive: Bool, sound: Bool, done: @escaping (Bool) -> Void) {
        guard Bundle.main.bundleIdentifier != nil else { done(false); return }
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { s in
            guard [.authorized, .provisional].contains(s.authorizationStatus) else { done(false); return }
            let c = UNMutableNotificationContent()
            c.title = a.title
            c.body = a.body
            c.sound = sound ? .default : nil
            c.userInfo = ["url": a.link ?? "", "alert": a.key]
            c.threadIdentifier = "plain.alert"
            if timeSensitive { c.interruptionLevel = .timeSensitive }
            // The same key replaces its banner rather than piling up.
            center.add(UNNotificationRequest(identifier: "alert-\(a.key)", content: c, trigger: nil)) { error in done(error == nil) }
        }
    }

    func chime() {
        let s = NSSound(contentsOfFile: Self.chimeSound, byReference: true) ?? NSSound(named: "Glass")
        s?.volume = 1
        s?.play()
    }

    func startAlarm() {
        stopAlarm()
        raiseVolume()
        let s = NSSound(contentsOfFile: Self.alarmSound, byReference: true) ?? NSSound(named: "Sosumi")
        s?.volume = 1
        sound = s
        let ring = { [weak self] in
            guard let s = self?.sound else { return }
            s.stop(); s.play()
        }
        ring()
        alarm = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in ring() }
    }

    func stopAlarm() {
        alarm?.invalidate(); alarm = nil
        sound?.stop(); sound = nil
        restoreVolume()
    }

    /// A muted or nearly silent Mac would swallow the alarm: up to 75% while it rings, put back after.
    private func raiseVolume() {
        guard volumeBefore == nil, let r = NSAppleScript(source: "get volume settings")?.executeAndReturnError(nil) else { return }
        let vol = Int(r.forKeyword(AEKeyword(fourCharCode("ouvl")))?.int32Value ?? 100)
        let muted = r.forKeyword(AEKeyword(fourCharCode("mute")))?.booleanValue ?? false
        guard muted || vol < 50 else { return }
        volumeBefore = (vol, muted)
        NSAppleScript(source: "set volume output volume 75 without output muted")?.executeAndReturnError(nil)
    }

    private func restoreVolume() {
        guard let (vol, muted) = volumeBefore else { return }
        volumeBefore = nil
        NSAppleScript(source: "set volume output volume \(vol)\(muted ? " with output muted" : "")")?.executeAndReturnError(nil)
    }

    private func fourCharCode(_ s: String) -> FourCharCode { s.utf8.reduce(0) { ($0 << 8) | FourCharCode($1) } }

    func showCard(_ a: AlertItem, ringing: Bool, acknowledge: @escaping () -> Void, snooze: @escaping () -> Void) {
        // The engine runs without windows; a card needs it to be allowed one.
        if NSApp.activationPolicy() == .prohibited { policy = .prohibited; NSApp.setActivationPolicy(.accessory) }
        let view = AlertCard(alert: a, ringing: ringing, acknowledge: acknowledge, snooze: snooze,
                             open: a.link.flatMap { URL(string: $0) }.map { url in { NSWorkspace.shared.open(url); return () } })
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 520, height: 10)
        let size = host.fittingSize
        let panel = cards[a.key] ?? {
            let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.isFloatingPanel = true
            // Above full-screen apps and the menu bar.
            p.level = .screenSaver
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            return p
        }()
        cards[a.key] = panel
        panel.contentView = host
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            panel.setFrame(NSRect(x: vf.midX - size.width / 2, y: vf.midY - size.height / 2 + vf.height * 0.08, width: size.width, height: size.height), display: true)
        }
        panel.orderFrontRegardless()
    }

    func closeCard(_ key: String) {
        cards.removeValue(forKey: key)?.orderOut(nil)
        if cards.isEmpty, let p = policy { policy = nil; NSApp.setActivationPolicy(p) }
    }
}

/// The floating card: what happened, large, and the two ways to answer it.
struct AlertCard: View {
    var alert: AlertItem
    var ringing: Bool
    var acknowledge: () -> Void
    var snooze: () -> Void
    var open: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Circle().fill(alert.level == .urgent ? Color.red : Color.orange).frame(width: 9, height: 9)
                Text(alert.level == .urgent ? "Urgent" : "Important")
                    .font(.system(size: 12, weight: .semibold)).textCase(.uppercase).tracking(0.6)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(Day.hhmm(alert.raised)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
            }
            Text(alert.title).font(.system(size: 26, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            if !alert.body.isEmpty {
                Text(alert.body).font(.system(size: 16)).foregroundStyle(.primary.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true).lineLimit(12)
            }
            HStack(spacing: 10) {
                Button(action: acknowledge) { Text("Acknowledge").frame(minWidth: 120) }
                    .keyboardShortcut(.defaultAction).controlSize(.large).buttonStyle(.borderedProminent)
                if ringing || alert.level == .urgent {
                    Button(action: snooze) { Text("Snooze 5 min") }.controlSize(.large)
                }
                Spacer()
                if let open { Button("Open", action: open).controlSize(.large).buttonStyle(.borderless) }
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 520)
        .background(VisualEffect().clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
    }

    private struct VisualEffect: NSViewRepresentable {
        func makeNSView(context: Context) -> NSVisualEffectView {
            let v = NSVisualEffectView()
            v.material = .hudWindow; v.blendingMode = .behindWindow; v.state = .active
            return v
        }
        func updateNSView(_ v: NSVisualEffectView, context: Context) {}
    }
}
