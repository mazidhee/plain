import Foundation

/// Alerts against a fake surface and a hand-driven clock: nothing here makes a sound, posts a
/// notification or shows a window.
extension SelfTest {
    final class FakeAlertSurface: AlertSurface {
        var notes: [(key: String, timeSensitive: Bool, sound: Bool)] = []
        var chimes = 0, alarmStarts = 0, alarmStops = 0
        var alarmOn = false
        var cards: [String: AlertItem] = [:]
        var acks: [String: () -> Void] = [:], snoozes: [String: () -> Void] = [:]
        var notificationsAllowed = true
        func notify(_ a: AlertItem, timeSensitive: Bool, sound: Bool, done: @escaping (Bool) -> Void) {
            if notificationsAllowed { notes.append((a.key, timeSensitive, sound)) }
            done(notificationsAllowed)
        }
        func chime() { chimes += 1 }
        func startAlarm() { alarmStarts += 1; alarmOn = true }
        func stopAlarm() { alarmStops += 1; alarmOn = false }
        func showCard(_ a: AlertItem, ringing: Bool, acknowledge: @escaping () -> Void, snooze: @escaping () -> Void) {
            cards[a.key] = a; acks[a.key] = acknowledge; snoozes[a.key] = snooze
        }
        func closeCard(_ key: String) { cards[key] = nil }
    }

    final class FakeAlertTimer: AlertTimer {
        let seconds: TimeInterval, fire: () -> Void
        var cancelled = false
        init(_ s: TimeInterval, _ f: @escaping () -> Void) { seconds = s; fire = f }
        func cancel() { cancelled = true }
    }

    static func alertChecks() {
        let saved = (Alerts.surface, Alerts.schedule, Alerts.onMain, Alerts.now)
        defer { Alerts.reset(); Alerts.surface = saved.0; Alerts.schedule = saved.1; Alerts.onMain = saved.2; Alerts.now = saved.3 }
        let fake = FakeAlertSurface()
        var timers: [FakeAlertTimer] = []
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        Alerts.reset()
        Alerts.surface = fake
        Alerts.onMain = { $0() }
        Alerts.now = { clock }
        Alerts.schedule = { s, f in let t = FakeAlertTimer(s, f); timers.append(t); return t }
        func live(_ s: TimeInterval) -> [FakeAlertTimer] { timers.filter { !$0.cancelled && $0.seconds == s } }
        func obj(_ r: ToolResult) -> [String: Any] { (try? JSONSerialization.jsonObject(with: Data(r.text.utf8)) as? [String: Any]) ?? [:] }
        func run(_ name: String, _ args: [String: Any]) -> ToolResult {
            switch name {
            case "alert": return Alerts.raiseTool(Args(raw: args))
            case "alert_ack": return Alerts.ackTool(Args(raw: args))
            default: return Alerts.statusTool(Args(raw: args))
            }
        }

        // Normal: a plain notification, no ringing, no card.
        let normal = obj(run("alert", ["title": "Parcel", "body": "Delivered", "level": "normal", "key": "n1"]))
        check(normal["shown"] as? Bool == true && normal["state"] as? String == "shown" && fake.notes.last?.timeSensitive == false
              && fake.alarmStarts == 0 && fake.cards.isEmpty && fake.chimes == 0, "alerts: normal is a plain notification and never rings", "\(normal)")

        // Important: time-sensitive with one sound; no alarm.
        _ = run("alert", ["title": "Bank", "body": "Card used abroad", "level": "important", "key": "i1"])
        check(fake.notes.last?.key == "i1" && fake.notes.last?.timeSensitive == true && fake.chimes == 1 && fake.alarmStarts == 0 && fake.cards["i1"] == nil,
              "alerts: important is time-sensitive with one sound")
        fake.notificationsAllowed = false
        _ = run("alert", ["title": "Bank", "body": "Again", "level": "important", "key": "i2"])
        check(fake.cards["i2"] != nil && fake.alarmStarts == 0, "alerts: important falls back to the quiet card when notifications are off")
        fake.notificationsAllowed = true
        _ = Alerts.acknowledge("i2", by: "owner")

        // Urgent: rings, shows the card, and returns at once.
        let first = obj(run("alert", ["title": "Server down", "body": "nod is not answering", "level": "urgent", "key": "u1", "link": "https://example.com"]))
        check(first["state"] as? String == "ringing" && first["key"] as? String == "u1" && first["shown"] as? Bool == true
              && fake.alarmOn && fake.alarmStarts == 1 && fake.cards["u1"]?.title == "Server down" && fake.notes.last?.timeSensitive == true,
              "alerts: urgent rings and shows the card", "\(first)")
        check(live(Alerts.maxRingSeconds).count == 1, "alerts: urgent has a 30-minute safety stop")

        // The same key again: no second alarm, the card takes the new words.
        let again = obj(run("alert", ["title": "Server still down", "body": "10 minutes now", "level": "urgent", "key": "u1"]))
        check(fake.alarmStarts == 1 && again["deduped"] as? Bool == true && fake.cards["u1"]?.title == "Server still down" && fake.cards.count == 1,
              "alerts: the same key doesn't stack a second alarm, it updates the card", "\(again)")

        // Snooze: quiet now, rings again after five minutes.
        fake.snoozes["u1"]?()
        check(!fake.alarmOn && fake.cards["u1"] == nil && Alerts.status("u1")?.state == .snoozed, "alerts: snooze stops the alarm and closes the card")
        check(obj(run("alert_status", ["key": "u1"]))["state"] as? String == "snoozed", "alerts: status reports snoozed")
        let snoozeTimer = live(Alerts.snoozeSeconds)
        check(snoozeTimer.count == 1 && live(Alerts.maxRingSeconds).isEmpty, "alerts: snooze waits five minutes, the safety stop is off meanwhile")
        clock = clock.addingTimeInterval(Alerts.snoozeSeconds)
        snoozeTimer.first?.fire()
        check(fake.alarmOn && fake.alarmStarts == 2 && fake.cards["u1"] != nil && Alerts.status("u1")?.state == .ringing && Alerts.status("u1")?.rings == 2,
              "alerts: after the snooze it rings again")

        // Acknowledge on the card: stops, closes, and is recorded.
        fake.acks["u1"]?()
        let ack = obj(run("alert_status", ["key": "u1"]))
        check(!fake.alarmOn && fake.cards["u1"] == nil && ack["state"] as? String == "acknowledged" && ack["acknowledgedBy"] as? String == "owner" && ack["acknowledgedAt"] != nil,
              "alerts: acknowledge stops the alarm and is recorded", "\(ack)")
        check(live(Alerts.maxRingSeconds).isEmpty && live(Alerts.snoozeSeconds).isEmpty, "alerts: nothing left scheduled after acknowledge")

        // Two ringing at once share one alarm, which stops only when both are answered.
        _ = run("alert", ["title": "A", "body": "", "level": "urgent", "key": "u2"])
        _ = run("alert", ["title": "B", "body": "", "level": "urgent", "key": "u3"])
        check(fake.alarmStarts == 3 && fake.cards.count == 2, "alerts: two urgent alerts, one alarm, two cards")
        let remote = obj(run("alert_ack", ["key": "u2"]))
        check(fake.alarmOn && remote["stopped"] as? Bool == true && remote["acknowledgedBy"] as? String == "remote", "alerts: alert_ack stops one; the other keeps ringing", "\(remote)")
        // The safety stop.
        live(Alerts.maxRingSeconds).first?.fire()
        check(!fake.alarmOn && Alerts.status("u3")?.state == .expired && Alerts.status("u3")?.acknowledgedBy == "timeout", "alerts: ringing stops by itself after 30 minutes")

        check(!run("alert", ["title": "x", "body": "y", "level": "loud"]).ok, "alerts: an unknown level is refused")
        check(obj(run("alert_status", ["key": "nope"]))["state"] as? String == "unknown", "alerts: an unknown key reads as unknown")
        check(!run("alert_ack", ["key": "nope"]).ok, "alerts: acking an unknown key fails")
        check(MCPBridge.tools(for: MCPBridge.rakazoID).contains { $0.name == "alert" } && MCPBridge.readOnly("alert_status") && !MCPBridge.readOnly("alert"),
              "alerts: the tools are in the manifest")
    }
}
