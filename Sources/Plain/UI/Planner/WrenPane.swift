import SwiftUI

/// Wren's side of the window: the open chat, carried on from day to day, and a way to the others.
struct WrenPane: View {
    @ObservedObject var planner: Planner
    var openChats: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 52)
            HStack(spacing: 12) {
                WrenAvatar(size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Wren").font(.system(size: 14, weight: .semibold)).foregroundStyle(P.cream)
                    Text(planner.claudeProblem ?? (planner.messages.isEmpty ? "Runs on your Claude plan" : currentTitle))
                        .font(.system(size: 12)).foregroundStyle(planner.claudeProblem == nil ? P.dim : P.busy).lineLimit(planner.claudeProblem == nil ? 1 : 2)
                }
                Spacer()
                HeaderIcon(symbol: "square.and.pencil", help: "New chat") { planner.newChat() }
                    .disabled(planner.messages.isEmpty)
                HeaderIcon(symbol: "clock.arrow.circlepath", help: "All chats", action: openChats)
            }
            .padding(.leading, 20).padding(.trailing, 14).padding(.bottom, 14)
            Rectangle().fill(P.rule).frame(height: 1)
            WrenThread(planner: planner)
        }
        .background(P.ink1)
    }

    private var currentTitle: String { planner.chats.first { $0.id == planner.chatID }?.displayTitle ?? WrenChat.fallbackTitle(planner.messages) }
}

struct HeaderIcon: View {
    var symbol: String
    var help: String
    var action: () -> Void
    @StateObject private var hover = Box(false)
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(enabled ? (hover.value ? P.cream : P.dust) : P.dim.opacity(0.5))
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(hover.value && enabled ? P.ink3 : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.value = $0 }
        .help(help)
    }
}

/// The conversation and the box to talk to Wren in. `wide` for the Chat page.
struct WrenThread: View {
    @ObservedObject var planner: Planner
    var wide = false
    @StateObject private var draft = Box("")

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: wide ? 22 : 18) {
                        if planner.messages.isEmpty { intro }
                        ForEach(Array(planner.messages.enumerated()), id: \.element.id) { i, m in
                            if i == 0 || !Calendar.current.isDate(m.at, inSameDayAs: planner.messages[i - 1].at) || m.at.timeIntervalSince(planner.messages[i - 1].at) > 3 * 3600 {
                                Text(stamp(m.at)).font(.system(size: 11.5)).foregroundStyle(P.dim).frame(maxWidth: .infinity)
                            }
                            MessageView(planner: planner, message: m)
                        }
                        if planner.pending != nil { PendingCard(planner: planner) }
                        if let w = planner.working {
                            HStack(alignment: .top, spacing: 10) { WrenAvatar(size: 24); StepList(steps: [], pending: w).padding(.top, 5) }
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(maxWidth: wide ? 680 : .infinity, alignment: .leading)
                    .padding(.horizontal, wide ? 32 : 20).padding(.vertical, wide ? 28 : 18)
                    .frame(maxWidth: .infinity)
                }
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: planner.chatID) { _ in proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: planner.messages.count) { _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
                .onChange(of: planner.working) { _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
            }
            composer
                .frame(maxWidth: wide ? 712 : .infinity)
                .frame(maxWidth: .infinity)
        }
    }

    private var intro: some View {
        HStack(alignment: .top, spacing: 10) {
            WrenAvatar(size: 24)
            VStack(alignment: .leading, spacing: 8) {
                Text("I'm Wren. Each evening I'll ask about tomorrow and plan it around your classes, work and study.")
                Text("You can also tell me things as they happen: \"a friend's coming over at 6\", \"block 10 to 12 for work\", \"I want to read a novel this month\", or paste your class timetable.")
                    .foregroundStyle(P.dust)
            }
            .font(.system(size: 13.5))
            .foregroundStyle(P.cream)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                chip("Something came up") { draft.value = "Something came up: " }
                chip("Block time") { draft.value = "Block time for work from " }
                chip("Meals and routines") { planner.startProfileSetup() }
            }
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topLeading) {
                    if draft.value.isEmpty {
                        Text("Tell Wren what changed, or paste a timetable").font(.system(size: 13.5)).foregroundStyle(P.dim).allowsHitTesting(false)
                    }
                    ComposerField(text: draft, placeholder: "") { send() }
                }
                .frame(height: 44)
                HStack {
                    Text("Wren asks before changing your calendar").font(.system(size: 11.5)).foregroundStyle(P.dim)
                    Spacer()
                    Button(action: send) {
                        Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)).foregroundStyle(P.lampInk)
                            .frame(width: 28, height: 28).background(RoundedRectangle(cornerRadius: 8).fill(draft.value.isEmpty ? P.dim : P.lamp))
                    }
                    .buttonStyle(.plain)
                    .disabled(draft.value.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help("Send (Return)")
                }
            }
            .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 12).fill(P.ink2))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(P.rule2))
        }
        .padding(.horizontal, 14).padding(.bottom, 14)
    }

    private func chip(_ t: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.system(size: 12)).foregroundStyle(P.dust)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(Capsule().fill(P.ink2)).overlay(Capsule().strokeBorder(P.rule2))
        }
        .buttonStyle(.plain)
    }

    private func send() {
        let t = draft.value
        draft.value = ""
        planner.send(t)
    }

    private func stamp(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return "Today, " + Day.time.string(from: d) }
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEE d MMM")
        return f.string(from: d) + ", " + Day.time.string(from: d)
    }
}

/// A multi-line text box where Return sends and Shift-Return adds a line. Paste works through the
/// app's Edit menu.
struct ComposerField: NSViewRepresentable {
    @ObservedObject var text: Box<String>
    var placeholder: String
    var onSubmit: () -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let tv = scroll.documentView as! NSTextView
        tv.delegate = context.coordinator
        tv.font = .systemFont(ofSize: 13.5)
        tv.textColor = NSColor(P.cream)
        tv.insertionPointColor = NSColor(P.lamp)
        tv.backgroundColor = .clear
        tv.drawsBackground = false
        tv.isRichText = false
        tv.allowsUndo = true
        tv.textContainerInset = .zero
        tv.textContainer?.lineFragmentPadding = 0
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        context.coordinator.placeholder = placeholder
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let tv = scroll.documentView as! NSTextView
        if tv.string != text.value {
            tv.string = text.value
            tv.setSelectedRange(NSRange(location: (text.value as NSString).length, length: 0))
            if !text.value.isEmpty { tv.window?.makeFirstResponder(tv) }
        }
        context.coordinator.parent = self
        tv.needsDisplay = true
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerField
        var placeholder = ""
        init(_ p: ComposerField) { parent = p }

        func textDidChange(_ n: Notification) {
            guard let tv = n.object as? NSTextView else { return }
            parent.text.value = tv.string
        }

        func textView(_ tv: NSTextView, doCommandBy sel: Selector) -> Bool {
            if sel == #selector(NSResponder.insertNewline(_:)) {
                if NSEvent.modifierFlags.contains(.shift) { tv.insertNewlineIgnoringFieldEditor(nil); return true }
                parent.onSubmit()
                return true
            }
            return false
        }
    }
}

struct MessageView: View {
    @ObservedObject var planner: Planner
    var message: WrenMessage

    var body: some View {
        if message.role == .me {
            HStack {
                Spacer(minLength: 40)
                Text(message.text)
                    .font(.system(size: 13.5)).foregroundStyle(P.cream)
                    .lineLimit(message.text.count > 400 ? 8 : nil)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12, bottomTrailingRadius: 4, topTrailingRadius: 12).fill(P.ink3))
                    .overlay(alignment: .bottomTrailing) {
                        if let via = message.via {
                            Text("from \(via)").font(.system(size: 10.5)).foregroundStyle(P.dim).offset(y: 16)
                        }
                    }
            }
            .padding(.bottom, message.via == nil ? 0 : 12)
        } else {
            HStack(alignment: .top, spacing: 10) {
                WrenAvatar(size: 24)
                VStack(alignment: .leading, spacing: 10) {
                    if !message.steps.isEmpty { StepList(steps: message.steps) }
                    Text(message.text).font(.system(size: 13.5)).foregroundStyle(P.cream).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if let classes = message.timetable { TimetableCard(planner: planner, message: message, classes: classes) }
                }
            }
        }
    }
}

struct TimetableCard: View {
    @ObservedObject var planner: Planner
    var message: WrenMessage
    var classes: [TimetableClass]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                ForEach(Array(classes.enumerated()), id: \.offset) { i, c in
                    HStack(alignment: .top, spacing: 8) {
                        Text(c.dayName).foregroundStyle(P.dust).frame(width: 30, alignment: .leading)
                        Text("\(c.start) – \(c.end)").font(.system(size: 12.5).monospacedDigit()).foregroundStyle(P.dust).frame(width: 92, alignment: .leading)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.title).foregroundStyle(P.cream)
                            if let r = c.room, !r.isEmpty { Text(r).font(.system(size: 11.5)).foregroundStyle(P.dim) }
                        }
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    if i < classes.count - 1 { Rectangle().fill(P.rule).frame(height: 1) }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(P.rule2))
            if message.timetableAdded {
                StepList(steps: ["Added \(classes.count) weekly classes"])
            } else {
                PButton("Add \(classes.count) classes to your calendar", .primary) { planner.addTimetable(message.id) }
            }
        }
    }
}

/// A change Wren drafted from the chat, waiting for a yes.
struct PendingCard: View {
    @ObservedObject var planner: Planner
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("The dashed blocks in the day are Wren's change. Nothing has moved yet.")
                .font(.system(size: 12.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                PButton("Put it on my calendar", .primary) { planner.applyPending() }
                PButton("Discard", .quiet) { planner.discardPending() }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(P.lamp.opacity(0.35)))
        .padding(.leading, 34)
    }
}
