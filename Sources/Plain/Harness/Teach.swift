import AppKit
import ApplicationServices
import SwiftUI

/// "Teach a task": the user does it once while Plain watches — which app, which control was clicked,
/// what was typed (never passwords), a screenshot at each click — then the bot turns that into a skill.
/// Up to ten minutes. A bar at the top shows it's recording, with Finish and Cancel.
final class TeachRecorder: ObservableObject {
    static let shared = TeachRecorder()
    static let limit: TimeInterval = 10 * 60

    @Published private(set) var recording = false
    @Published private(set) var started = Date()
    @Published private(set) var steps: [String] = []
    private var bot: String?
    private var goal = ""
    private var monitors: [Any] = []
    private var typed = ""
    private var dir: URL?
    private var shots = 0
    private var timer: Timer?
    private var panel: NSPanel?

    func start(bot: String, goal: String) {
        guard !recording else { return }
        if let p = Computer.permissionProblem(prompt: true) {
            Harness.shared.add(bot, BotEvent(kind: .error, text: p))
            return
        }
        self.bot = bot
        self.goal = goal
        steps = []; typed = ""; shots = 0
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let d = BotFiles.workspace.appendingPathComponent("Teach/\(stamp)", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        dir = d
        started = Date()
        recording = true
        showBar()
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in self?.click(e) } as Any)
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: [.keyDown]) { [weak self] e in self?.key(e) } as Any)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.objectWillChange.send()
            if Date().timeIntervalSince(self.started) >= Self.limit { self.finish() }
        }
        note("Started in \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "an app")")
    }

    func cancel() { stop(); bot = nil }

    /// Sends what was recorded to the bot, asking for a skill.
    func finish() {
        guard let bot, let dir else { stop(); return }
        flushTyping()
        stop()
        let list = steps.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        let message = """
        Teach a task: \(goal.isEmpty ? "the task I just did" : goal)
        I just did it once while Plain watched. My steps:
        \(list)

        Screenshots from the moments I clicked are in \(dir.path) (shot-N.png is step N). Look at the ones you need.
        Turn this into a skill with save_skill: when to use it, what it needs from me, the steps (use AppleScript where an \
        app supports it, the screen tools where it doesn't), how to check it worked, what to give back, and what must ask \
        me first. Then show me the draft in a few short lines.
        """
        if bot == Harness.handsID {
            // Wren's own: shown in the chat to check, then turned into a skill in the background.
            var m = WrenMessage(role: .wren, text: "I watched \(steps.count) steps. I'm writing them up as a skill; check them below.")
            m.teach = TeachRecord(goal: goal, steps: steps, dir: dir.path)
            Planner.shared.post(m)
            Planner.shared.handOff(message)
        } else {
            Harness.shared.send(message, to: bot)
        }
        self.bot = nil
    }

    private func stop() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors = []
        timer?.invalidate()
        recording = false
        panel?.orderOut(nil)
    }

    private var clock: String {
        let s = Int(Date().timeIntervalSince(started))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private func note(_ s: String) { steps.append("[\(clock)] \(s)") }

    private func click(_ e: NSEvent) {
        flushTyping()
        // AppKit's screen is bottom-left; Accessibility's is top-left.
        let h = NSScreen.screens.first?.frame.height ?? 900
        let p = NSEvent.mouseLocation
        let at = CGPoint(x: p.x, y: h - p.y)
        // Clicks on Plain's own recording bar aren't part of the task.
        if let bar = panel, bar.frame.contains(p) { return }
        var el: AXUIElement?
        AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(at.x), Float(at.y), &el)
        var what = "somewhere"
        if let el {
            func a(_ k: String) -> String? { var v: AnyObject?; return AXUIElementCopyAttributeValue(el, k as CFString, &v) == .success ? v as? String : nil }
            let role = (a(kAXRoleDescriptionAttribute) ?? a(kAXRoleAttribute) ?? "").lowercased()
            let title = [a(kAXTitleAttribute), a(kAXDescriptionAttribute), a(kAXValueAttribute)].compactMap { $0 }.first { !$0.isEmpty && $0.count < 80 } ?? ""
            what = title.isEmpty ? "a \(role.isEmpty ? "spot" : role)" : "the \(role) \u{201C}\(title)\u{201D}"
        }
        let app = NSWorkspace.shared.frontmostApplication?.localizedName ?? "an app"
        shots += 1
        let n = steps.count + 1
        note("In \(app), \(e.type == .rightMouseDown ? "right-clicked" : "clicked") \(what) at (\(Int(at.x)), \(Int(at.y)))")
        guard shots <= 40, let dir else { return }
        Task {
            if let png = await Computer.screenshot() { try? png.write(to: dir.appendingPathComponent("shot-\(n).png")) }
        }
    }

    private func key(_ e: NSEvent) {
        // Nothing typed into a password field is kept.
        if focusedIsSecure() { if !typed.hasSuffix("•") { flushTyping(); note("Typed a password (not recorded)") ; typed = "•" }; return }
        if typed == "•" { typed = "" }
        let mods = e.modifierFlags.intersection([.command, .control, .option])
        let special: [UInt16: String] = [36: "Return", 48: "Tab", 53: "Escape", 51: "Delete", 123: "Left", 124: "Right", 125: "Down", 126: "Up"]
        if !mods.isEmpty || special[e.keyCode] != nil {
            flushTyping()
            var combo = ""
            if mods.contains(.control) { combo += "⌃" }
            if mods.contains(.option) { combo += "⌥" }
            if e.modifierFlags.contains(.shift) && !mods.isEmpty { combo += "⇧" }
            if mods.contains(.command) { combo += "⌘" }
            combo += special[e.keyCode] ?? (e.charactersIgnoringModifiers ?? "").uppercased()
            note("Pressed \(combo)")
        } else if let c = e.characters {
            typed += c
        }
    }

    private func flushTyping() {
        guard !typed.isEmpty, typed != "•" else { typed = ""; return }
        note("Typed \u{201C}\(typed)\u{201D}")
        typed = ""
    }

    private func focusedIsSecure() -> Bool {
        var el: AnyObject?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &el) == .success, let el else { return false }
        var role: AnyObject?
        AXUIElementCopyAttributeValue(el as! AXUIElement, kAXSubroleAttribute as CFString, &role)
        return (role as? String) == "AXSecureTextField"
    }

    private func showBar() {
        let host = NSHostingView(rootView: TeachBar(rec: self))
        host.frame.size = host.fittingSize
        let p = panel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.level = .statusBar; p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
            panel = p
            return p
        }()
        p.contentView = host
        if let f = NSScreen.screens.first?.visibleFrame {
            let size = NSSize(width: 360, height: 44)
            p.setFrame(NSRect(x: f.midX - size.width / 2, y: f.maxY - size.height - 10, width: size.width, height: size.height), display: true)
        }
        p.orderFrontRegardless()
    }
}

private struct TeachBar: View {
    @ObservedObject var rec: TeachRecorder
    var body: some View {
        let s = Int(Date().timeIntervalSince(rec.started))
        HStack(spacing: 10) {
            Circle().fill(P.busy).frame(width: 8, height: 8)
            Text("Recording").font(.system(size: 13, weight: .semibold)).foregroundStyle(P.cream)
            Text(String(format: "%d:%02d / 10:00", s / 60, s % 60)).font(.system(size: 12).monospacedDigit()).foregroundStyle(P.dust)
            Text("\(rec.steps.count) steps").font(.system(size: 12)).foregroundStyle(P.dim)
            Spacer(minLength: 4)
            Button("Cancel") { rec.cancel() }.buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(P.dust)
            Button { rec.finish() } label: {
                Text("Finish").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(P.lampInk)
                    .padding(.horizontal, 12).frame(height: 26).background(Capsule().fill(P.lamp))
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 14).padding(.trailing, 6)
        .frame(width: 360, height: 40)
        .background(Capsule().fill(P.ink2))
        .overlay(Capsule().strokeBorder(P.busy.opacity(0.5)))
        .preferredColorScheme(P.scheme)
    }
}
