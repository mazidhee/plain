import AppKit
import SwiftUI

/// The pop-out reminder: when a planned block starts and no session is running, a small card slides
/// in at the top right with what's next and a Start button. It comes back every few minutes until
/// the block is started or skipped.
final class NudgePanel {
    private var panel: NSPanel?
    private let planner: Planner

    init(planner: Planner) { self.planner = planner }

    func show(_ block: PlanBlock?) {
        guard let block else { hide(); return }
        let host = NSHostingView(rootView: NudgeCard(planner: planner, block: block))
        host.frame = NSRect(x: 0, y: 0, width: 360, height: 10)
        let size = host.fittingSize
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.isFloatingPanel = true
            p.level = .statusBar
            p.backgroundColor = .clear
            p.isOpaque = false
            p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.hidesOnDeactivate = false
            panel = p
        }
        guard let panel, let screen = NSScreen.main else { return }
        panel.contentView = host
        let vf = screen.visibleFrame
        let end = NSRect(x: vf.maxX - size.width - 14, y: vf.maxY - size.height - 10, width: size.width, height: size.height)
        if !panel.isVisible {
            panel.setFrame(end.offsetBy(dx: size.width + 30, dy: 0), display: false)
            panel.orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.45
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
                panel.animator().setFrame(end, display: true)
            }
        } else {
            panel.setFrame(end, display: true)
        }
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            panel.animator().alphaValue = 0
        }, completionHandler: { panel.orderOut(nil); panel.alphaValue = 1 })
    }
}

struct NudgeCard: View {
    @ObservedObject var planner: Planner
    var block: PlanBlock

    var body: some View {
        let again = block.nudgedAt.map { Date().timeIntervalSince($0) > 30 } ?? false || block.started
        let left = max(0, Int(block.end.timeIntervalSinceNow / 60))
        let minutes = max(10, min(planner.settings.focusMinutes, left))
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                if block.kind.isLife {
                    BlockBadge(block: block, size: 38)
                } else {
                    WrenAvatar(size: 38)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(heading(again)).font(.system(size: 12)).foregroundStyle(P.dust)
                        Spacer()
                        Text("until \(Day.time.string(from: block.end))").font(.system(size: 12).monospacedDigit()).foregroundStyle(P.dim)
                    }
                    Text(block.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(P.cream)
                        .fixedSize(horizontal: false, vertical: true)
                    if block.kind.isLife, let n = block.note, !n.isEmpty {
                        Text(n).font(.system(size: 12)).foregroundStyle(P.dim).lineLimit(2)
                    }
                }
            }
            if let items = block.items, !items.isEmpty {
                let next = block.nextItem?.thingsID
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(items.prefix(5).enumerated()), id: \.element.id) { i, item in
                        let done = item.done == true
                        HStack(spacing: 9) {
                            Button { planner.tickItem(item, in: block) } label: {
                                Image(systemName: done ? "checkmark.circle.fill" : "circle").font(.system(size: 14))
                                    .foregroundStyle(done ? P.free : item.thingsID == next ? P.lamp : P.dim)
                            }
                            .buttonStyle(.plain)
                            Text(item.title).font(.system(size: 12.5, weight: item.thingsID == next ? .semibold : .regular))
                                .foregroundStyle(done ? P.dim : P.cream).strikethrough(done, color: P.dim).lineLimit(1)
                            Spacer(minLength: 6)
                            Text(Day.duration(item.minutes)).font(.system(size: 11.5)).foregroundStyle(P.dim)
                        }
                    }
                }
                .padding(.leading, 50)
            }
            HStack(spacing: 8) {
                if block.kind.isLife {
                    PButton(block.kind == .meal ? "Eating now" : "Done", .primary) { planner.doneNudged() }
                } else {
                    PButton("Start timer · \(minutes) min", .primary) { planner.startNudged() }
                }
                PButton("In \(planner.settings.nudgeMinutes) min") { planner.snoozeNudge() }
                Spacer()
                PButton(block.kind.isLife ? "Skip" : "Skip block", .quiet) { planner.skipNudged() }
            }
        }
        .padding(14)
        .frame(width: 360)
        .background(RoundedRectangle(cornerRadius: P.r(16), style: .continuous).fill(Color(hex: 0x2C2520).opacity(0.97)))
        .overlay(RoundedRectangle(cornerRadius: P.r(16), style: .continuous).strokeBorder(Color.white.opacity(0.08)))
        .preferredColorScheme(P.scheme)
    }

    private func heading(_ again: Bool) -> String {
        switch block.kind {
        case .meal: return again ? "Have you eaten?" : "Time to eat"
        case .workout: return again ? "Still time to train" : "Workout time"
        case .routine: return again ? "Still on your routine?" : (Day.hours(block.start) >= 15 ? "Wind-down" : "Morning routine")
        default: return again ? "Still on it?" : "\(block.kind.label) block"
        }
    }
}
