import AppKit
import Carbon
import SwiftUI

/// A global shortcut the user records: the key, Carbon modifiers, and how it reads ("⌃⌥W").
struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var label: String

    static let voiceDefault = Shortcut(keyCode: 13, modifiers: UInt32(controlKey | optionKey), label: "⌃⌥W")

    init(keyCode: UInt32, modifiers: UInt32, label: String) { self.keyCode = keyCode; self.modifiers = modifiers; self.label = label }

    /// From a key press while recording. Needs ⌘, ⌃ or ⌥, unless it's a function key.
    init?(event e: NSEvent) {
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods: UInt32 = 0
        var label = ""
        if f.contains(.control) { mods |= UInt32(controlKey); label += "⌃" }
        if f.contains(.option) { mods |= UInt32(optionKey); label += "⌥" }
        if f.contains(.shift) { mods |= UInt32(shiftKey); label += "⇧" }
        if f.contains(.command) { mods |= UInt32(cmdKey); label += "⌘" }
        let names: [UInt16: String] = [49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 53: "Esc", 123: "←", 124: "→", 125: "↓", 126: "↑",
                                       122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
        let isF = (names[e.keyCode] ?? "").hasPrefix("F") && names[e.keyCode] != nil
        guard mods & UInt32(cmdKey | controlKey | optionKey) != 0 || isF else { return nil }
        label += names[e.keyCode] ?? (e.charactersIgnoringModifiers ?? "?").uppercased()
        self.init(keyCode: UInt32(e.keyCode), modifiers: mods, label: label)
    }

    /// macOS's own shortcuts, by their default keys, unless turned off or moved in System Settings.
    private static let systemDefaults: [(id: String, name: String, key: UInt32, mods: UInt32)] = [
        ("64", "Spotlight", 49, UInt32(cmdKey)), ("65", "Finder search", 49, UInt32(cmdKey | optionKey)),
        ("60", "Switch input source", 49, UInt32(controlKey)), ("61", "Next input source", 49, UInt32(controlKey | optionKey)),
        ("28", "Screenshot", 20, UInt32(cmdKey | shiftKey)), ("30", "Screenshot area", 21, UInt32(cmdKey | shiftKey)),
        ("184", "Screenshot tools", 23, UInt32(cmdKey | shiftKey)), ("32", "Mission Control", 126, UInt32(controlKey)),
        ("33", "App windows", 125, UInt32(controlKey)), ("79", "Move a space left", 123, UInt32(controlKey)), ("81", "Move a space right", 124, UInt32(controlKey)),
    ]

    /// Usual shortcuts of apps found in Applications. They don't announce them, so this is a good guess, not a check.
    private static let appDefaults: [(app: String, key: UInt32, mods: UInt32)] = [
        ("ChatGPT", 49, UInt32(optionKey)), ("Raycast", 49, UInt32(optionKey)), ("Alfred 5", 49, UInt32(optionKey)),
        ("Claude", 49, UInt32(optionKey)), ("Perplexity", 49, UInt32(optionKey | shiftKey)),
    ]

    /// Who else is likely to answer these keys: macOS, or an installed app.
    var conflict: String? {
        let overrides = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys") ?? [:]
        func cocoa(_ m: UInt32) -> Int {
            var c = 0
            if m & UInt32(cmdKey) != 0 { c |= 1 << 20 }
            if m & UInt32(shiftKey) != 0 { c |= 1 << 17 }
            if m & UInt32(optionKey) != 0 { c |= 1 << 19 }
            if m & UInt32(controlKey) != 0 { c |= 1 << 18 }
            return c
        }
        for d in Self.systemDefaults {
            if let entry = overrides[d.id] as? [String: Any] {
                guard entry["enabled"] as? Bool == true else { continue }
                if let p = (entry["value"] as? [String: Any])?["parameters"] as? [Int], p.count == 3 {
                    if p[1] == Int(keyCode) && (p[2] & 0x1E0000) == cocoa(modifiers) { return "macOS uses \(label) for \(d.name)" }
                    continue
                }
            }
            if d.key == keyCode && d.mods == modifiers { return "macOS uses \(label) for \(d.name)" }
        }
        let installed = (try? FileManager.default.contentsOfDirectory(atPath: "/Applications")) ?? []
        let apps = Self.appDefaults.filter { $0.key == keyCode && $0.mods == modifiers && installed.contains("\($0.app).app") }.map(\.app)
        if !apps.isEmpty {
            let who = apps.count == 1 ? apps[0] : apps.dropLast().joined(separator: ", ") + " or " + apps.last!
            return "\(who) \(apps.count == 1 ? "usually uses" : "usually use") \(label)"
        }
        return nil
    }
}

/// Click, press the keys you want, done. Esc cancels; Delete turns it off.
struct ShortcutRecorder: View {
    var current: Shortcut?
    /// Tries the new shortcut; returns why it can't be used, or nil when it took.
    var set: (Shortcut?) -> String?
    @StateObject private var recording = Box(false)
    @StateObject private var problem = Box<String?>(nil)
    @StateObject private var monitor = Box<Any?>(nil)

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            Button { recording.value ? stop() : start() } label: {
                Text(recording.value ? "Press keys…" : (current?.label ?? "Off"))
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(recording.value ? P.lamp : P.cream)
                    .padding(.horizontal, 10).frame(minWidth: 84).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: 6).fill(P.ink3))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(recording.value ? P.lamp.opacity(0.7) : .clear))
            }
            .buttonStyle(.plain)
            .help("Click, then press the shortcut you want. Esc cancels, Delete turns it off.")
            if let p = problem.value { Text(p).font(.system(size: 11)).foregroundStyle(P.busy).fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.trailing).frame(maxWidth: 260, alignment: .trailing) }
        }
        .onDisappear { stop() }
    }

    private func start() {
        problem.value = nil
        recording.value = true
        monitor.value = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { stop(); return nil }                       // Esc
            if e.keyCode == 51 && e.modifierFlags.intersection([.command, .control, .option]).isEmpty { _ = set(nil); stop(); return nil }
            guard let s = Shortcut(event: e) else { problem.value = "Use ⌘, ⌃ or ⌥ with a key, or a function key."; return nil }
            problem.value = set(s)
            stop()
            return nil
        }
    }

    private func stop() {
        if let m = monitor.value { NSEvent.removeMonitor(m) }
        monitor.value = nil
        recording.value = false
    }
}
