import AppKit
import ApplicationServices
import ScreenCaptureKit

/// A bot using the Mac's screen: it looks (a screenshot, or the list of controls in an app through
/// Accessibility), then clicks, types, presses keys and scrolls. It runs in Plain, which holds the
/// Screen Recording and Accessibility permissions, and the user can see and stop it the whole time.
enum Computer {
    /// The longest side of screenshots the bot sees; clicks use this image's pixels.
    static let shotWidth: CGFloat = 1280

    static var canSee: Bool { CGPreflightScreenCaptureAccess() }
    static var canControl: Bool { AXIsProcessTrusted() }

    /// Asks macOS for whatever is missing, and says what's still needed.
    static func permissionProblem(prompt: Bool) -> String? {
        var missing: [String] = []
        if !canSee { if prompt { CGRequestScreenCaptureAccess() }; missing.append("Screen Recording") }
        if !canControl {
            if prompt { AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) }
            missing.append("Accessibility")
        }
        guard !missing.isEmpty else { return nil }
        return "Plain needs \(missing.joined(separator: " and ")) permission to use the screen. The user can allow it in System Settings → Privacy & Security, then try again."
    }

    static var display: CGRect { NSScreen.screens.first?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900) }
    /// Screenshot pixels → screen points.
    static var scale: CGFloat { display.width / shotWidth }

    // MARK: Looking

    /// The main display as a PNG, scaled to `shotWidth`, with Plain's own windows left out.
    static func screenshot() async -> Data? {
        guard canSee, let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let screen = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else { return nil }
        let mine = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: screen, excludingApplications: mine, exceptingWindows: [])
        let cfg = SCStreamConfiguration()
        cfg.width = Int(shotWidth)
        cfg.height = Int(shotWidth * CGFloat(screen.height) / CGFloat(screen.width))
        cfg.showsCursor = true
        guard let img = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) else { return nil }
        return NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])
    }

    struct Element { var role: String; var title: String; var frame: CGRect; var ref: AXUIElement }

    /// The controls in an app (the frontmost one by default), numbered, with where they are in the
    /// screenshot's pixels. Pressing one by number is steadier than clicking a pixel.
    static func elements(app name: String?) -> (app: String, list: [Element])? {
        guard canControl else { return nil }
        let running = NSWorkspace.shared.runningApplications
        let target = name.flatMap { n in running.first { ($0.localizedName ?? "").lowercased() == n.lowercased() } } ?? NSWorkspace.shared.frontmostApplication
        guard let app = target else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        var out: [Element] = []
        func attr(_ e: AXUIElement, _ k: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil }
        func walk(_ e: AXUIElement, depth: Int) {
            guard depth < 30, out.count < 250 else { return }
            let role = attr(e, kAXRoleAttribute) as? String ?? ""
            let useful: Set<String> = ["AXButton", "AXTextField", "AXTextArea", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuItem", "AXMenuBarItem",
                                       "AXLink", "AXTab", "AXComboBox", "AXSearchField", "AXCell", "AXRow", "AXStaticText", "AXImage", "AXDisclosureTriangle", "AXSlider"]
            if useful.contains(role), role != "AXSecureTextField" {
                let title = [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute]
                    .compactMap { attr(e, $0) as? String }.first { !$0.isEmpty } ?? ""
                var pos = CGPoint.zero, size = CGSize.zero
                if let p = attr(e, kAXPositionAttribute) { AXValueGetValue(p as! AXValue, .cgPoint, &pos) }
                if let s = attr(e, kAXSizeAttribute) { AXValueGetValue(s as! AXValue, .cgSize, &size) }
                if size.width > 1, size.height > 1, !(role == "AXStaticText" && title.isEmpty) {
                    out.append(Element(role: String(role.dropFirst(2)), title: String(title.prefix(80)), frame: CGRect(origin: pos, size: size), ref: e))
                }
            }
            for child in (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(child, depth: depth + 1) }
        }
        for w in ((attr(root, kAXWindowsAttribute) as? [AXUIElement]) ?? []).prefix(3) { walk(w, depth: 0) }
        if let bar = attr(root, kAXMenuBarAttribute) { walk(bar as! AXUIElement, depth: 0) }
        return (app.localizedName ?? "the app", out)
    }

    static func describe(_ list: [Element]) -> String {
        list.enumerated().map { i, e in
            let c = CGPoint(x: e.frame.midX / scale, y: e.frame.midY / scale)
            return "[\(i)] \(e.role) \"\(e.title)\" at (\(Int(c.x)), \(Int(c.y)))"
        }.joined(separator: "\n")
    }

    /// Presses a numbered control: its own action if it has one, else a click in its middle.
    static func press(_ e: Element) {
        if AXUIElementPerformAction(e.ref, kAXPressAction as CFString) != .success {
            click(CGPoint(x: e.frame.midX, y: e.frame.midY), points: true)
        }
    }

    // MARK: Acting

    /// A click at a point in the screenshot's pixels (or in screen points).
    static func click(_ p: CGPoint, points: Bool = false, double: Bool = false, right: Bool = false) {
        let at = points ? p : CGPoint(x: p.x * scale, y: p.y * scale)
        let src = CGEventSource(stateID: .hidSystemState)
        let (down, up, button): (CGEventType, CGEventType, CGMouseButton) = right ? (.rightMouseDown, .rightMouseUp, .right) : (.leftMouseDown, .leftMouseUp, .left)
        CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: at, mouseButton: .left)?.post(tap: .cghidEventTap)
        usleep(60_000)
        for n in 1...(double ? 2 : 1) {
            let d = CGEvent(mouseEventSource: src, mouseType: down, mouseCursorPosition: at, mouseButton: button)
            let u = CGEvent(mouseEventSource: src, mouseType: up, mouseCursorPosition: at, mouseButton: button)
            d?.setIntegerValueField(.mouseEventClickState, value: Int64(n))
            u?.setIntegerValueField(.mouseEventClickState, value: Int64(n))
            d?.post(tap: .cghidEventTap)
            usleep(30_000)
            u?.post(tap: .cghidEventTap)
            usleep(60_000)
        }
        Pointer.flash(at)
    }

    static func type(_ text: String) {
        let src = CGEventSource(stateID: .hidSystemState)
        for chunk in text.chunked(16) {
            let utf16 = Array(chunk.utf16)
            for down in [true, false] {
                let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down)
                e?.keyboardSetUnicodeString(stringLength: utf16.count, unicodeString: utf16)
                e?.post(tap: .cghidEventTap)
            }
            usleep(25_000)
        }
    }

    static let keyCodes: [String: CGKeyCode] = [
        "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
        "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119, "pageup": 116, "pagedown": 121, "forwarddelete": 117,
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
        "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29,
        "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44,
        "n": 45, "m": 46, ".": 47, "`": 50,
    ]

    /// "cmd+shift+t", "return", "escape".
    static func key(_ combo: String) -> Bool {
        let parts = combo.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let last = parts.last, let code = keyCodes[last] else { return false }
        var flags: CGEventFlags = []
        for m in parts.dropLast() {
            switch m {
            case "cmd", "command": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "opt", "option", "alt": flags.insert(.maskAlternate)
            case "ctrl", "control": flags.insert(.maskControl)
            default: return false
            }
        }
        let src = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down)
            e?.flags = flags
            e?.post(tap: .cghidEventTap)
            usleep(30_000)
        }
        return true
    }

    static func scroll(_ p: CGPoint, dy: Int) {
        let at = CGPoint(x: p.x * scale, y: p.y * scale)
        CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: at, mouseButton: .left)?.post(tap: .cghidEventTap)
        CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(-dy), wheel2: 0, wheel3: 0)?.post(tap: .cghidEventTap)
    }

    static func open(_ app: String) -> Bool {
        let ws = NSWorkspace.shared
        let candidates = ["/Applications/\(app).app", "/System/Applications/\(app).app", "/System/Applications/Utilities/\(app).app"]
        guard let path = candidates.first(where: { FileManager.default.fileExists(atPath: $0) }) else { return false }
        ws.openApplication(at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
        return true
    }
}

private extension String {
    func chunked(_ n: Int) -> [String] {
        var out: [String] = [], cur = ""
        for ch in self { cur.append(ch); if cur.count >= n { out.append(cur); cur = "" } }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
}

/// A brief ring where a bot clicked, so the user sees what it's doing.
enum Pointer {
    private static var panel: NSPanel?

    static func flash(_ at: CGPoint) {
        DispatchQueue.main.async {
            let size: CGFloat = 44
            // CGEvent points are top-left based; AppKit windows are bottom-left.
            let h = NSScreen.screens.first?.frame.height ?? 900
            let frame = NSRect(x: at.x - size / 2, y: h - at.y - size / 2, width: size, height: size)
            let p = panel ?? {
                let p = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                p.isOpaque = false; p.backgroundColor = .clear; p.level = .screenSaver; p.ignoresMouseEvents = true; p.hasShadow = false
                p.collectionBehavior = [.canJoinAllSpaces, .stationary]
                let ring = NSView(frame: NSRect(x: 0, y: 0, width: size, height: size))
                ring.wantsLayer = true
                ring.layer?.cornerRadius = size / 2
                ring.layer?.borderWidth = 3
                ring.layer?.borderColor = NSColor(red: 0.95, green: 0.77, blue: 0.43, alpha: 1).cgColor
                p.contentView = ring
                panel = p
                return p
            }()
            p.setFrame(frame, display: true)
            p.alphaValue = 1
            p.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup({ c in c.duration = 0.6; p.animator().alphaValue = 0 }, completionHandler: { p.orderOut(nil) })
        }
    }
}
