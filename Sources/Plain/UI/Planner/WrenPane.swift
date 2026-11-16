import SwiftUI

/// Wren's side of the window: the open chat, carried on from day to day, and a way to the others.
struct WrenPane: View {
    @ObservedObject var planner: Planner
    var openChats: () -> Void = {}
    @StateObject private var teaching = Box(false)

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 52)
            HStack(spacing: 12) {
                WrenAvatar(size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(planner.identity.displayName).font(.system(size: 14, weight: .semibold)).foregroundStyle(P.cream)
                    Text(planner.claudeProblem ?? (planner.messages.isEmpty ? "Runs on your Claude plan" : currentTitle))
                        .font(.system(size: 12)).foregroundStyle(planner.claudeProblem == nil ? P.dim : P.busy).lineLimit(planner.claudeProblem == nil ? 1 : 2)
                }
                Spacer()
                HeaderIcon(symbol: "record.circle", help: "Teach a task: do it once while \(planner.identity.displayName) watches") { teaching.value.toggle() }
                HeaderIcon(symbol: "square.and.pencil", help: "New chat") { planner.newChat() }
                    .disabled(planner.messages.isEmpty)
                HeaderIcon(symbol: "clock.arrow.circlepath", help: "All chats", action: openChats)
            }
            .padding(.leading, 20).padding(.trailing, 14).padding(.bottom, 14)
            Rectangle().fill(P.rule).frame(height: 1)
            if teaching.value { TeachStart(planner: planner) { teaching.value = false } }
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
    @StateObject private var listener = Listener()
    @ObservedObject private var harness = Harness.shared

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
                        if harness.isWorking(Harness.handsID) {
                            HandsCard(harness: harness)
                        } else if let w = planner.working {
                            HStack(alignment: .top, spacing: 10) { WrenAvatar(size: 24); StepList(steps: [], pending: w).padding(.top, 5) }
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(maxWidth: wide ? 680 : .infinity, alignment: .leading)
                    .padding(.horizontal, wide ? 32 : 18).padding(.vertical, wide ? 28 : 18)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(wide ? .automatic : .never)
                // Messages fade under the header instead of being cut by it.
                .mask(VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 14)
                    Color.black
                })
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
                Text("I'm \(planner.identity.displayName). I plan your days around your classes, work and study, read your work mail, and draft what needs sending.")
                Text("Tell me things as they happen: \"a friend's coming over at 6\", \"reply to Kenny saying Thursday works\", \"tidy my Downloads\", or paste your class timetable.")
                    .foregroundStyle(P.dust)
            }
            .font(.system(size: 13.5))
            .foregroundStyle(P.cream)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    chip("Something came up") { draft.value = "Something came up: " }
                    chip("Block time") { draft.value = "Block time for work from " }
                    chip("Reply to an email") { draft.value = "Reply to " }
                    chip("Routines") { planner.startProfileSetup() }
                }
                .padding(.horizontal, 2).padding(.vertical, 1)
            }
            .scrollIndicators(.never)
            .mask(HStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 24)
            })
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topLeading) {
                    if draft.value.isEmpty {
                        Text(listener.listening ? "Listening…" : "Ask \(planner.identity.displayName) anything, or paste a timetable").font(.system(size: 13.5)).foregroundStyle(P.dim).allowsHitTesting(false)
                    }
                    ComposerField(text: draft, placeholder: "") { send() }
                }
                .frame(height: 44)
                HStack(spacing: 6) {
                    Text(listener.problem ?? "Asks before it sends or moves").font(.system(size: 11.5)).foregroundStyle(listener.problem == nil ? P.dim : P.busy).lineLimit(1)
                    Spacer()
                    Button(action: toggleMic) {
                        Image(systemName: listener.listening ? "waveform" : "mic").font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(listener.listening ? P.lampInk : P.dust)
                            .frame(width: 28, height: 28)
                            .background(RoundedRectangle(cornerRadius: 8).fill(listener.listening ? P.lamp : P.ink3))
                    }
                    .buttonStyle(.plain)
                    .help(listener.listening ? "Stop listening" : "Talk instead of typing")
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
            Text(t).font(.system(size: 12)).foregroundStyle(P.dust).lineLimit(1).fixedSize()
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

    /// Talk, and what you say is sent when you stop.
    private func toggleMic() {
        if listener.listening { listener.stop(); return }
        Speaker.shared.stop()
        let before = draft.value
        listener.start(heard: { words in
            draft.value = before.isEmpty ? words : before + " " + words
        }, done: { _ in
            if !draft.value.trimmingCharacters(in: .whitespaces).isEmpty { send() }
        })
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

    /// Older raw errors ("I couldn't reach Claude: DecodingError…") shown in plain words.
    private var shown: String {
        guard message.text.hasPrefix("I couldn't reach Claude:") else { return message.text }
        if message.text.contains("didn't parse") { return "My answer came back in a shape I couldn't read. Say that again and I'll have another go." }
        if message.text.contains("limit") { return "Your Claude plan hit its limit, so I couldn't answer then." }
        return "I couldn't reach Claude just then. Try again."
    }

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
                    Text(shown).font(.system(size: 13.5)).foregroundStyle(P.cream).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if let classes = message.timetable { TimetableCard(planner: planner, message: message, classes: classes) }
                    if let e = message.email { EmailCard(planner: planner, message: message, draft: e) }
                    if let id = message.mailID, let item = planner.mail.first(where: { $0.id == id }) { MailReplyCard(planner: planner, item: item, compact: true) }
                    if let t = message.tidy { TidyCard(planner: planner, message: message, plan: t) }
                    if let r = message.teach { TeachReview(planner: planner, record: r) }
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
            Text("The dashed blocks in the day are \(planner.identity.displayName)'s change. Nothing has moved yet.")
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

/// A new email drafted in the chat: who, subject and body to edit, then Send.
struct EmailCard: View {
    @ObservedObject var planner: Planner
    var message: WrenMessage
    @StateObject private var to: Box<String>
    @StateObject private var subject: Box<String>
    @StateObject private var body_: Box<String>
    @StateObject private var sending = Box(false)
    let draft: EmailDraft

    init(planner: Planner, message: WrenMessage, draft: EmailDraft) {
        self.planner = planner
        self.message = message
        self.draft = draft
        _to = StateObject(wrappedValue: Box(draft.to.joined(separator: ", ")))
        _subject = StateObject(wrappedValue: Box(draft.subject))
        _body_ = StateObject(wrappedValue: Box(draft.body))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let sent = draft.sentAt {
                VStack(alignment: .leading, spacing: 4) {
                    Text(draft.subject).font(.system(size: 13, weight: .medium)).foregroundStyle(P.cream)
                    Text("To \(draft.toNames.joined(separator: ", "))").font(.system(size: 12)).foregroundStyle(P.dust)
                    StepList(steps: ["Sent \(Day.time.string(from: sent))"]).padding(.top, 6)
                }
                .padding(14)
            } else {
                field("To", $to.value, mono: true)
                SDivider()
                field("Subject", $subject.value)
                SDivider()
                TextEditor(text: $body_.value)
                    .font(.system(size: 13)).foregroundStyle(P.cream)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 110)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                if let p = draft.problem {
                    Text(p).font(.system(size: 12)).foregroundStyle(P.busy).padding(.horizontal, 14).padding(.bottom, 8).onAppear { sending.value = false }
                }
                HStack(spacing: 8) {
                    if sending.value { Spinner() } else {
                        PButton("Send", .primary) { sending.value = true; planner.sendEmail(message.id, edited) }
                            .disabled(!to.value.contains("@"))
                    }
                    PButton("Open in Mail") { planner.openEmail(edited) }
                    Spacer()
                }
                .padding(.horizontal, 12).padding(.bottom, 12).padding(.top, 2)
            }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(P.ink1))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(P.rule2))
    }

    private var edited: EmailDraft {
        var d = draft
        d.to = to.value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if d.to != draft.to { d.toNames = d.to }
        d.subject = subject.value
        d.body = body_.value
        d.problem = nil
        return d
    }

    private func field(_ label: String, _ value: Binding<String>, mono: Bool = false) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.system(size: 12)).foregroundStyle(P.dim).frame(width: 52, alignment: .leading)
            TextField("", text: value).textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(P.cream)
        }
        .padding(.horizontal, 14).frame(height: 36)
    }
}

/// Where the agent would move things in a folder: the new subfolders with what goes in each.
struct TidyCard: View {
    @ObservedObject var planner: Planner
    var message: WrenMessage
    var plan: TidyPlan
    @StateObject private var expanded = Box<String?>(nil)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 0) {
                let groups = plan.groups
                ForEach(Array(groups.enumerated()), id: \.element.folder) { i, g in
                    Button { expanded.value = expanded.value == g.folder ? nil : g.folder } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "folder").font(.system(size: 12)).foregroundStyle(P.lamp)
                            Text(g.folder).font(.system(size: 12.5, weight: .medium)).foregroundStyle(P.cream).lineLimit(1)
                            Spacer(minLength: 8)
                            Text("\(g.files.count) file\(g.files.count == 1 ? "" : "s")").font(.system(size: 12).monospacedDigit()).foregroundStyle(P.dim)
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(P.dim)
                                .rotationEffect(.degrees(expanded.value == g.folder ? 90 : 0))
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if expanded.value == g.folder {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(g.files.prefix(30), id: \.self) { f in Text(f).font(.system(size: 12)).foregroundStyle(P.dust).lineLimit(1) }
                            if g.files.count > 30 { Text("and \(g.files.count - 30) more").font(.system(size: 12)).foregroundStyle(P.dim) }
                        }
                        .padding(.leading, 34).padding(.trailing, 12).padding(.bottom, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if i < groups.count - 1 { Rectangle().fill(P.rule).frame(height: 1) }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(P.rule2))
            if plan.undone == true {
                StepList(steps: ["Put everything back"])
            } else if let done = plan.done {
                HStack(spacing: 10) {
                    StepList(steps: ["Moved \(done.count) of \(plan.moves.count) into \(plan.groups.count) folders in \(plan.name)"])
                    Spacer()
                    PButton("Show in Finder", .quiet) { NSWorkspace.shared.open(URL(fileURLWithPath: plan.folder)) }
                    PButton("Undo", .quiet) { planner.undoTidy(message.id) }
                }
            } else {
                HStack(spacing: 8) {
                    PButton("Move them", .primary) { planner.applyTidy(message.id) }.fixedSize()
                    PButton("Not now", .quiet) { planner.updateMessage(message.id) { $0.tidy = nil } }.fixedSize()
                    Spacer(minLength: 0)
                }
                Text("\(plan.moves.count) moves. Nothing is deleted, and you can undo it.").font(.system(size: 11.5)).foregroundStyle(P.dim)
            }
        }
    }
}

/// What Wren is doing on the Mac right now: each step with how long it took, questions for you inline, Stop.
struct HandsCard: View {
    @ObservedObject var harness: Harness
    @StateObject private var pulse = Box(false)

    var body: some View {
        let events = harness.current(Harness.handsID)
        let steps = events.filter { $0.kind == .tool }
        let asks = events.filter { $0.kind == .approval && $0.decision == nil }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                WrenAvatar(size: 24)
                Text(asks.isEmpty ? "Working on it" : "Needs your OK").font(.system(size: 13, weight: .semibold)).foregroundStyle(asks.isEmpty ? P.cream : P.lamp)
                Spacer()
                PButton("Stop", .quiet) { harness.stop(Harness.handsID) }
            }
            if steps.count > 6 { Text("and \(steps.count - 6) earlier steps").font(.system(size: 11.5)).foregroundStyle(P.dim).padding(.leading, 34) }
            ForEach(Array(steps.suffix(6).enumerated()), id: \.element.id) { i, e in
                let last = i == min(steps.count, 6) - 1 && asks.isEmpty
                HStack(spacing: 8) {
                    Image(systemName: last ? "circle.dotted" : "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(last ? P.lamp : P.free).frame(width: 12)
                    Text(e.text).font(.system(size: 12.5)).foregroundStyle(last ? P.cream : P.dust).lineLimit(1)
                        .opacity(last && pulse.value ? 0.55 : 1)
                    Spacer(minLength: 6)
                    Text(duration(e, in: events)).font(.system(size: 11).monospacedDigit()).foregroundStyle(P.dim)
                }
                .padding(.leading, 34)
            }
            if harness.driving == Harness.handsID, let shot = harness.screens[Harness.handsID], let img = NSImage(contentsOfFile: shot) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(maxHeight: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(P.rule2))
                    .padding(.leading, 34)
            }
            ForEach(asks) { a in ApprovalCard(harness: harness, event: a).padding(.leading, 34) }
        }
        .onAppear { withAnimation(.easeInOut(duration: 0.8).repeatForever()) { pulse.value = true } }
    }

    /// How long a step took: until the next thing happened, or "…" while it's the one running.
    private func duration(_ e: BotEvent, in all: [BotEvent]) -> String {
        guard let i = all.firstIndex(where: { $0.id == e.id }), i + 1 < all.count else { return "…" }
        let s = Int(all[i + 1].at.timeIntervalSince(e.at).rounded())
        return s < 1 ? "<1s" : Harness.seconds(s)
    }
}

/// Say what you'll show, then 3, 2, 1, and Plain watches you do it.
struct TeachStart: View {
    @ObservedObject var planner: Planner
    var close: () -> Void
    @StateObject private var goal = Box("")
    @StateObject private var count = Box(0)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Teach \(planner.identity.displayName) a task").font(.system(size: 13, weight: .semibold)).foregroundStyle(P.cream)
            Text("Do it once, the normal way. Plain notes each app, what you click and what you type (never passwords), for up to ten minutes.")
                .font(.system(size: 12)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
            TextField("", text: $goal.value, prompt: Text("What will you show? e.g. export last week's Mixpanel events").foregroundColor(P.dim))
                .textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(P.cream)
                .padding(.horizontal, 10).frame(height: 30).background(RoundedRectangle(cornerRadius: 8).fill(P.ink2))
            HStack(spacing: 8) {
                if count.value > 0 {
                    Text("\(count.value)").font(.system(size: 18, weight: .semibold).monospacedDigit()).foregroundStyle(P.lamp)
                } else {
                    PButton("Start", .primary) { begin() }.disabled(goal.value.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                PButton("Cancel", .quiet, action: close)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .background(P.ink2.opacity(0.5))
        .overlay(alignment: .bottom) { Rectangle().fill(P.rule).frame(height: 1) }
    }

    private func begin() {
        count.value = 3
        func tick() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                count.value -= 1
                if count.value > 0 { tick(); return }
                let g = goal.value
                close()
                NSApp.hide(nil)
                TeachRecorder.shared.start(bot: Harness.shared.hands().id, goal: g)
            }
        }
        tick()
    }
}

/// The recorded steps, numbered, each with the screenshot from its click, to check before the skill is used.
struct TeachReview: View {
    @ObservedObject var planner: Planner
    var record: TeachRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Check the steps, and tell me anything that should ask you first.")
                .font(.system(size: 12)).foregroundStyle(P.cream)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(P.lamp.opacity(0.12)))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(P.lamp.opacity(0.3)))
            VStack(spacing: 0) {
                ForEach(Array(record.steps.prefix(12).enumerated()), id: \.offset) { i, step in
                    let parts = step.split(separator: "]", maxSplits: 1)
                    let text = parts.count == 2 ? parts[1].trimmingCharacters(in: .whitespaces) : step
                    HStack(spacing: 10) {
                        Text("\(i + 1)").font(.system(size: 12, weight: .bold).monospacedDigit()).foregroundStyle(P.lamp).frame(width: 18, alignment: .leading)
                        if let img = NSImage(contentsOfFile: (record.dir as NSString).appendingPathComponent("shot-\(i + 1).png")) {
                            Image(nsImage: img).resizable().aspectRatio(contentMode: .fill).frame(width: 54, height: 34).clipShape(RoundedRectangle(cornerRadius: 5))
                        }
                        Text(text).font(.system(size: 12.5)).foregroundStyle(P.cream).lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 6)
                    if i < min(record.steps.count, 12) - 1 { Rectangle().fill(P.rule).frame(height: 1) }
                }
            }
            if record.steps.count > 12 { Text("and \(record.steps.count - 12) more").font(.system(size: 11.5)).foregroundStyle(P.dim) }
            HStack(spacing: 8) {
                PButton("Try it on a safe example", .primary) {
                    planner.handOff("Try the skill you just saved from my recording (\(record.goal)) on a safe example. Ask before anything that changes or sends things, and tell me how it went.")
                }
                PButton("Open skills", .quiet) { NSWorkspace.shared.open(BotFiles.skills) }
            }
        }
    }
}
