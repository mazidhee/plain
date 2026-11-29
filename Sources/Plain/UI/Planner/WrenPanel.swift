import SwiftUI

/// Wren, beside every page: who it is and what it's doing, what's on now, and the conversation.
/// Folds down to a slim rail with Wren's face (⌥⌘0), which shows when it's working or has said something.
struct WrenPanel: View {
    @ObservedObject var planner: Planner
    @ObservedObject var model: AppModel
    @ObservedObject var harness = Harness.shared
    var collapsed: Bool
    var toggle: () -> Void
    var openChats: () -> Void
    var openToday: () -> Void
    @StateObject private var teaching = Box(false)
    @AppStorage("wrenSeenMessages") private var seen = 0

    var body: some View {
        Group {
            if collapsed { rail } else { full }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(P.ink1)
        .onChange(of: planner.messages.count) { n in if !collapsed { seen = n } }
        .onChange(of: collapsed) { c in if !c { seen = planner.messages.count } }
    }

    // MARK: Open

    private var full: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 46)
            header.padding(.leading, 18).padding(.trailing, 10).padding(.bottom, 12)
            NowStrip(planner: planner, model: model, action: openToday)
                .padding(.horizontal, 14).padding(.bottom, 10)
            Rectangle().fill(P.rule).frame(height: 1)
            if teaching.value { TeachStart(planner: planner) { teaching.value = false } }
            WrenThread(planner: planner)
        }
    }

    private var header: some View {
        HStack(spacing: 11) {
            ZStack(alignment: .bottomTrailing) {
                WrenAvatar(size: 34)
                WrenStatusDot(state: state).offset(x: 3, y: 3)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(planner.identity.displayName).font(.system(size: 14, weight: .semibold)).foregroundStyle(P.cream)
                Text(statusLine).font(.system(size: 12)).foregroundStyle(state == .problem ? P.busy : state == .working ? P.lamp : P.dim)
                    .lineLimit(1).truncationMode(.tail)
                    .contentTransition(.opacity)
                    .animation(.snappy(duration: 0.2), value: statusLine)
            }
            .help(planner.claudeProblem ?? statusLine)
            Spacer(minLength: 6)
            Menu {
                Button("New chat") { planner.newChat() }.disabled(planner.messages.isEmpty)
                Button("All chats") { openChats() }
                Divider()
                Button("Teach a task by doing it") { teaching.value.toggle() }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 13, weight: .medium)).foregroundStyle(P.dust)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("Chats and more")
            HeaderIcon(symbol: "square.and.pencil", help: "New chat") { planner.newChat() }
                .disabled(planner.messages.isEmpty)
            HeaderIcon(symbol: "sidebar.right", help: "Hide \(planner.identity.displayName) (⌥⌘0)", action: toggle)
        }
    }

    // MARK: Folded

    private var rail: some View {
        VStack(spacing: 10) {
            Color.clear.frame(height: 46)
            Button(action: toggle) {
                ZStack(alignment: .bottomTrailing) {
                    WrenAvatar(size: 32)
                    WrenStatusDot(state: state).offset(x: 3, y: 3)
                }
                .overlay(alignment: .topTrailing) {
                    if unread { Circle().fill(P.lamp).frame(width: 9, height: 9).overlay(Circle().strokeBorder(P.ink1, lineWidth: 2)).offset(x: 4, y: -4) }
                }
            }
            .buttonStyle(.plain)
            .help(unread ? "\(planner.identity.displayName) said something. Open the chat (⌥⌘0)" : "Open \(planner.identity.displayName) (⌥⌘0)")
            RailIcon(symbol: "square.and.pencil", help: "New chat") { planner.newChat(); toggle() }
            RailIcon(symbol: "clock.arrow.circlepath", help: "All chats", action: openChats)
            Spacer()
            RailIcon(symbol: "sidebar.right", help: "Show \(planner.identity.displayName) (⌥⌘0)", action: toggle).padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: State

    enum Activity { case ready, working, problem }

    private var state: Activity {
        if planner.claudeProblem != nil { return .problem }
        if planner.working != nil || harness.isWorking(Harness.handsID) { return .working }
        return .ready
    }

    private var statusLine: String {
        if let p = planner.claudeProblem { return p }
        if let w = planner.working { return w + "…" }
        if harness.isWorking(Harness.handsID) { return "Working on your Mac…" }
        if let t = planner.chats.first(where: { $0.id == planner.chatID })?.displayTitle, !planner.messages.isEmpty { return t }
        return "Ready · on your Claude plan"
    }

    private var unread: Bool { planner.messages.count > seen && planner.messages.last?.role == .wren }
}

/// Wren's state as a small dot on its face: green when ready, a soft pulse while working, red on a problem.
struct WrenStatusDot: View {
    var state: WrenPanel.Activity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let color = state == .problem ? P.busy : state == .working ? P.lamp : P.free
        Circle().fill(color)
            .frame(width: 10, height: 10)
            .overlay(Circle().strokeBorder(P.ink1, lineWidth: 2))
            .phaseAnimator(state == .working && !reduceMotion ? [1.0, 0.45] : [1.0]) { v, o in v.opacity(o) } animation: { _ in .easeInOut(duration: 0.8) }
            .accessibilityLabel(state == .problem ? "Needs attention" : state == .working ? "Working" : "Ready")
    }
}

/// What's on now and what's next, wherever you are in the window. Clicking it goes to Today.
struct NowStrip: View {
    @ObservedObject var planner: Planner
    @ObservedObject var model: AppModel
    var action: () -> Void
    @StateObject private var hover = Box(false)

    var body: some View {
        let now = model.now
        if let line = content(now) {
            Button(action: action) {
                HStack(spacing: 10) {
                    Circle().fill(line.color).frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(line.label).font(.system(size: 11, weight: .semibold)).foregroundStyle(P.dim)
                        Text(line.title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(P.cream).lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Text(line.trailing).font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(line.color)
                        .contentTransition(.numericText(countsDown: true))
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: P.r(10), style: .continuous).fill(hover.value ? P.ink3 : P.ink2))
                .overlay(alignment: .bottom) {
                    if let f = line.fraction {
                        GeometryReader { g in
                            Capsule().fill(line.color.opacity(0.85)).frame(width: max(3, g.size.width * f), height: 2)
                        }
                        .frame(height: 2).padding(.horizontal, 12).padding(.bottom, 1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { h in withAnimation(.snappy(duration: 0.15)) { hover.value = h } }
            .help("Open Today")
        }
    }

    private struct Line { var label: String; var title: String; var trailing: String; var color: Color; var fraction: Double? }

    private func content(_ now: Date) -> Line? {
        if let b = planner.current(now), !b.isDone {
            let total = b.end.timeIntervalSince(b.start)
            let left = max(1, Int(ceil(b.end.timeIntervalSince(now) / 60)))
            return Line(label: "Now", title: b.nextItem?.title ?? b.title, trailing: "\(Day.duration(left)) left", color: P.lamp,
                        fraction: total > 0 ? min(1, now.timeIntervalSince(b.start) / total) : nil)
        }
        if let n = planner.upcoming(now) {
            let m = max(1, Int(ceil(n.start.timeIntervalSince(now) / 60)))
            return Line(label: "Next · \(Day.time.string(from: n.start))", title: n.title, trailing: "in \(Day.duration(m))", color: P.dust, fraction: nil)
        }
        return nil
    }
}

/// The steps Wren took for an answer, folded to one line until you want them.
struct StepsDisclosure: View {
    var steps: [String]
    @StateObject private var open = Box(false)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(.snappy(duration: 0.25)) { open.value.toggle() } } label: {
                HStack(spacing: 7) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(P.free)
                    Text(summary).font(.system(size: 12)).foregroundStyle(P.dust).lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(P.dim)
                        .rotationEffect(.degrees(open.value ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(open.value ? "Hide the steps" : "Show what \(steps.count == 1 ? "it" : "they") did")
            if open.value {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(steps.enumerated()), id: \.offset) { _, s in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: "checkmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(P.free)
                            Text(s).font(.system(size: 12)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.leading, 4).padding(.vertical, 2)
                .overlay(alignment: .leading) { Rectangle().fill(P.rule2).frame(width: 1).offset(x: -6) }
                .padding(.leading, 6)
                .transition(.opacity)
            }
        }
    }

    private var summary: String {
        if steps.count == 1 { return steps[0] }
        return "\(steps.count) steps · " + steps.prefix(2).map { $0.components(separatedBy: CharacterSet(charactersIn: ":")).first ?? $0 }.joined(separator: ", ")
    }
}
