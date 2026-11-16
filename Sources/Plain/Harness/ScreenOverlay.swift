import AppKit
import SwiftUI

/// The bar across the top of the screen while a bot is using it: who, and Stop.
enum ScreenOverlay {
    private static var panel: NSPanel?
    private static var border: NSPanel?

    static func show(bot: Bot, stop: @escaping () -> Void) {
        let view = ScreenBar(bot: bot) { stop(); hide() }
        let host = NSHostingView(rootView: view)
        host.frame.size = host.fittingSize
        let p = panel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.level = .statusBar; p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
            panel = p
            return p
        }()
        p.contentView = host
        if let screen = NSScreen.screens.first {
            let size = host.fittingSize
            let f = screen.visibleFrame
            p.setFrame(NSRect(x: f.midX - size.width / 2, y: f.maxY - size.height - 10, width: size.width, height: size.height), display: true)
        }
        p.orderFrontRegardless()
        if let screen = NSScreen.screens.first {
            let b = border ?? {
                let b = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                b.isOpaque = false; b.backgroundColor = .clear; b.level = .screenSaver; b.ignoresMouseEvents = true; b.hasShadow = false
                b.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
                let v = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
                v.wantsLayer = true
                v.layer?.borderWidth = 3
                v.layer?.borderColor = NSColor(red: 0.95, green: 0.77, blue: 0.43, alpha: 0.85).cgColor
                b.contentView = v
                border = b
                return b
            }()
            b.setFrame(screen.frame, display: true)
            b.orderFrontRegardless()
        }
    }

    static func hide() { panel?.orderOut(nil); border?.orderOut(nil) }
}

private struct ScreenBar: View {
    var bot: Bot
    var stop: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            BotAvatar(bot: bot, size: 22)
            Text("\(bot.name) is using your screen").font(.system(size: 13, weight: .medium)).foregroundStyle(P.cream)
            Button(action: stop) {
                Text("Stop").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(P.lampInk)
                    .padding(.horizontal, 12).frame(height: 26)
                    .background(Capsule().fill(P.lamp))
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 8).padding(.trailing, 6).padding(.vertical, 6)
        .background(Capsule().fill(P.ink2))
        .overlay(Capsule().strokeBorder(P.lamp.opacity(0.5)))
        .fixedSize()
        .padding(4)
    }
}
