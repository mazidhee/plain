import SwiftUI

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
                .background(RoundedRectangle(cornerRadius: P.r(7), style: .continuous).fill(hover.value && enabled ? P.ink3 : .clear))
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
                        if planner.messages.isEmpty {
                            if wide { Wordmark().frame(minHeight: 340).padding(.top, 40) } else { intro }
                        }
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
                            WorkingLine(name: planner.identity.displayName, text: w)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(maxWidth: wide ? 700 : .infinity, alignment: .leading)
                    .padding(.horizontal, wide ? 24 : 18).padding(.vertical, wide ? 28 : 18)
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
            Group { if wide { slimComposer } else { composer } }
                .frame(maxWidth: wide ? 760 : .infinity)
                .frame(maxWidth: .infinity)
        }
    }

    /// The full chat gets a roomier writing surface than the compact side panel.
    private var slimComposer: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let w = planner.working {
                HStack(spacing: 8) {
                    BrailleSpinner()
                    Image(systemName: "diamond").font(.system(size: 9)).foregroundStyle(P.dim)
                    Text("\(planner.identity.displayName) is \(w.prefix(1).lowercased() + w.dropFirst())").font(.system(size: 11)).foregroundStyle(P.dust).lineLimit(1)
                    Spacer()
                }
                .padding(.horizontal, 6).padding(.bottom, 8)
            }
            HStack(alignment: .bottom, spacing: 8) {
                Menu {
                    Button("Something came up") { draft.value = "Something came up: " }
                    Button("Plan the rest of today") { planner.send("Plan the rest of today for me.") }
                    Button("Plan tomorrow") { planner.send("Plan tomorrow for me.") }
                    Button("Reply to an email") { draft.value = "Reply to " }
                    Divider()
                    Button("My routines and goals") { planner.startProfileSetup() }
                } label: {
                    Image(systemName: "plus").font(.system(size: 13, weight: .medium)).foregroundStyle(P.dust)
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Add a prompt")
                ZStack(alignment: .leading) {
                    if draft.value.isEmpty {
                        Text(listener.listening ? "Listening…" : "Message \(planner.identity.displayName)")
                            .font(.system(size: 14)).foregroundStyle(P.dim).allowsHitTesting(false)
                    }
                    ComposerField(text: draft, placeholder: "") { send() }.frame(height: 42)
                }
                .padding(.horizontal, 4)
                Button(action: toggleMic) {
                    Image(systemName: listener.listening ? "waveform" : "mic").font(.system(size: 13, weight: .medium))
                        .foregroundStyle(listener.listening ? P.lamp : P.dust)
                        .frame(width: 30, height: 30).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(listener.listening ? "Stop listening" : "Talk instead of typing")
                let empty = draft.value.trimmingCharacters(in: .whitespaces).isEmpty
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold))
                        .foregroundStyle(empty ? P.dim : P.lampInk)
                        .frame(width: 30, height: 30).background(Circle().fill(empty ? P.ink3 : P.lamp))
                }
                .buttonStyle(.plain).disabled(empty)
                .help("Send (Return). Shift-Return for a new line")
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: P.r(13), style: .continuous).fill(P.ink2))
            .overlay(RoundedRectangle(cornerRadius: P.r(13), style: .continuous).strokeBorder(P.rule2))
            .shadow(color: .black.opacity(P.current.dark ? 0.22 : 0.05), radius: 12, y: 3)
            Text("Return to send · Shift-Return for a new line")
                .font(.system(size: 10.5)).foregroundStyle(P.dim)
                .padding(.horizontal, 8).padding(.top, 7)
        }
        .padding(.horizontal, 24).padding(.bottom, 16).padding(.top, 8)
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                WrenAvatar(size: 28)
                Text("What should we sort out?").font(.system(size: 15, weight: .semibold)).foregroundStyle(P.cream)
            }
            Text("I plan your days around classes, work and study, keep your to-dos honest, read your mail and draft what needs sending. Tell me things as they happen.")
                .font(.system(size: 13)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 6) {
                starter("calendar.badge.clock", "Plan the rest of today") { planner.send("Plan the rest of today for me.") }
                starter("exclamationmark.bubble", "Something came up") { draft.value = "Something came up: " }
                starter("arrow.turn.down.right", "What should I do next?") { planner.send("What should I do next?") }
                starter("envelope", "Reply to an email") { draft.value = "Reply to " }
            }
        }
        .padding(.top, 6)
    }

    private func starter(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(P.lamp).frame(width: 18)
                Text(title).font(.system(size: 13)).foregroundStyle(P.cream)
                Spacer()
                Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(P.dim)
            }
            .padding(.horizontal, 12).frame(height: 36)
            .background(RoundedRectangle(cornerRadius: P.r(10), style: .continuous).fill(P.ink2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                if draft.value.isEmpty {
                    Text(listener.listening ? "Listening…" : "Message \(planner.identity.displayName)")
                        .font(.system(size: 13.5)).foregroundStyle(P.dim).allowsHitTesting(false)
                }
                ComposerField(text: draft, placeholder: "") { send() }
            }
            .frame(height: 40)
            .padding(.horizontal, 14).padding(.top, 12)
            HStack(spacing: 4) {
                Menu {
                    Button("Something came up") { draft.value = "Something came up: " }
                    Button("Block time for work") { draft.value = "Block time for work from " }
                    Button("Reply to an email") { draft.value = "Reply to " }
                    Button("Plan tomorrow") { planner.send("Plan tomorrow for me.") }
                    Divider()
                    Button("My routines and goals") { planner.startProfileSetup() }
                } label: {
                    Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).foregroundStyle(P.dust)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Quick starts")
                Button(action: toggleMic) {
                    Image(systemName: listener.listening ? "waveform" : "mic").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(listener.listening ? P.lamp : P.dust)
                        .symbolEffect(.variableColor.iterative, isActive: listener.listening)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(listener.listening ? "Stop listening" : "Talk instead of typing")
                Text(listener.problem ?? "Asks before it sends or moves anything")
                    .font(.system(size: 11)).foregroundStyle(listener.problem == nil ? P.dim : P.busy).lineLimit(1)
                    .padding(.leading, 4)
                Spacer(minLength: 6)
                let empty = draft.value.trimmingCharacters(in: .whitespaces).isEmpty
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)).foregroundStyle(empty ? P.dim : P.lampInk)
                        .frame(width: 28, height: 28).background(Circle().fill(empty ? P.ink3 : P.lamp))
                }
                .buttonStyle(.plain)
                .disabled(empty)
                .animation(.snappy(duration: 0.15), value: empty)
                .help("Send (Return). Shift-Return for a new line")
            }
            .padding(.horizontal, 8).padding(.bottom, 8).padding(.top, 2)
        }
        .background(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).strokeBorder(P.rule2))
        .shadow(color: .black.opacity(P.current.dark ? 0.25 : 0.06), radius: 10, y: 3)
        .padding(.horizontal, 14).padding(.bottom, 14).padding(.top, 6)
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
                Spacer(minLength: 48)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(message.text)
                        .font(.system(size: 13.5)).foregroundStyle(P.cream)
                        .textSelection(.enabled)
                        .padding(.horizontal, 13).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: P.r(16), style: .continuous).fill(P.ink3))
                    if let via = message.via {
                        Label("from \(via)", systemImage: "iphone").font(.system(size: 10.5)).foregroundStyle(P.dim)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    WrenAvatar(size: 18)
                    Text(planner.identity.displayName).font(.system(size: 12, weight: .semibold)).foregroundStyle(P.dust)
                    Text(Day.time.string(from: message.at)).font(.system(size: 11)).foregroundStyle(P.dim)
                    if let via = message.via { Label(via, systemImage: "iphone").font(.system(size: 10.5)).foregroundStyle(P.dim) }
                }
                if !message.steps.isEmpty { StepsDisclosure(steps: message.steps) }
                Text(shown).font(.system(size: 13.5)).foregroundStyle(P.cream).textSelection(.enabled)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let why = message.why { WhyDisclosure(text: why) }
                if let qs = message.questions, !qs.isEmpty { QuestionsCard(planner: planner, message: message, questions: qs) }
                if let classes = message.timetable { TimetableCard(planner: planner, message: message, classes: classes) }
                if let e = message.email { EmailCard(planner: planner, message: message, draft: e) }
                if let w = message.whatsapp { WhatsAppCard(planner: planner, message: message, draft: w) }
                if let t = message.teams { TeamsCard(planner: planner, message: message, draft: t) }
                if let id = message.mailID, let item = planner.mail.first(where: { $0.id == id }) { MailReplyCard(planner: planner, item: item, compact: true) }
                if let t = message.tidy { TidyCard(planner: planner, message: message, plan: t) }
                if let r = message.teach { TeachReview(planner: planner, record: r) }
            }
        }
    }
}

/// Wren at work: its face, what it's doing, and a soft shimmer while it thinks.
struct WorkingLine: View {
    var name: String
    var text: String
    var body: some View {
        HStack(spacing: 9) {
            WrenAvatar(size: 18)
            Spinner()
            Text(text).font(.system(size: 12.5)).foregroundStyle(P.dust)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(name) is working: \(text)")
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
            .overlay(RoundedRectangle(cornerRadius: P.r(10)).strokeBorder(P.rule2))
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
        .background(RoundedRectangle(cornerRadius: P.r(12)).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(12)).strokeBorder(P.lamp.opacity(0.35)))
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
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink1))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule2))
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
            .overlay(RoundedRectangle(cornerRadius: P.r(10)).strokeBorder(P.rule2))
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
                    .clipShape(RoundedRectangle(cornerRadius: P.r(8))).overlay(RoundedRectangle(cornerRadius: P.r(8)).strokeBorder(P.rule2))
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
                .padding(.horizontal, 10).frame(height: 30).background(RoundedRectangle(cornerRadius: P.r(8)).fill(P.ink2))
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
                .background(RoundedRectangle(cornerRadius: P.r(8)).fill(P.lamp.opacity(0.12)))
                .overlay(RoundedRectangle(cornerRadius: P.r(8)).strokeBorder(P.lamp.opacity(0.3)))
            VStack(spacing: 0) {
                ForEach(Array(record.steps.prefix(12).enumerated()), id: \.offset) { i, step in
                    let parts = step.split(separator: "]", maxSplits: 1)
                    let text = parts.count == 2 ? parts[1].trimmingCharacters(in: .whitespaces) : step
                    HStack(spacing: 10) {
                        Text("\(i + 1)").font(.system(size: 12, weight: .bold).monospacedDigit()).foregroundStyle(P.lamp).frame(width: 18, alignment: .leading)
                        if let img = NSImage(contentsOfFile: (record.dir as NSString).appendingPathComponent("shot-\(i + 1).png")) {
                            Image(nsImage: img).resizable().aspectRatio(contentMode: .fill).frame(width: 54, height: 34).clipShape(RoundedRectangle(cornerRadius: P.r(5)))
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


/// How Wren decided: a quiet line that opens to its reasons.
struct WhyDisclosure: View {
    var text: String
    @StateObject private var open = Box(false)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { withAnimation(.snappy(duration: 0.25)) { open.value.toggle() } } label: {
                HStack(spacing: 6) {
                    Image(systemName: "lightbulb").font(.system(size: 10.5)).foregroundStyle(P.lamp)
                    Text("Why this").font(.system(size: 12)).foregroundStyle(P.dust)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(P.dim)
                        .rotationEffect(.degrees(open.value ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open.value {
                Text(text).font(.system(size: 12)).foregroundStyle(P.dust).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) { Rectangle().fill(P.rule2).frame(width: 1) }
                    .transition(.opacity)
            }
        }
    }
}

/// Wren's questions: tap an answer (the recommended one is first and marked), or let Wren decide.
/// One single-choice question sends on tap; several are sent together.
struct QuestionsCard: View {
    @ObservedObject var planner: Planner
    var message: WrenMessage
    var questions: [WrenQuestion]
    @StateObject private var picks = Box<[Int: [String]]>([:])
    @StateObject private var others = Box<[Int: String]>([:])
    @StateObject private var note = Box("")

    private var answered: Bool { message.answered == true }
    private var instant: Bool { questions.count == 1 && !questions[0].multi }
    private var complete: Bool {
        questions.indices.allSatisfy { !(picks.value[$0] ?? []).isEmpty || !(others.value[$0] ?? "").trimmingCharacters(in: .whitespaces).isEmpty || questions[$0].options.isEmpty }
    }
    private var answerText: String { WrenQuestion.answer(questions, picks.value, others: others.value, note: note.value) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(questions.enumerated()), id: \.offset) { i, q in
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        if !q.header.isEmpty {
                            Text(q.header.uppercased()).font(.system(size: 9.5, weight: .semibold)).tracking(0.7).foregroundStyle(P.lamp)
                        }
                        if q.multi { Text("pick any").font(.system(size: 10.5)).foregroundStyle(P.dim) }
                    }
                    Text(q.question).font(.system(size: 13)).foregroundStyle(P.cream).fixedSize(horizontal: false, vertical: true)
                    if q.options.isEmpty {
                        Text("Answer below.").font(.system(size: 11.5)).foregroundStyle(P.dim)
                    }
                    VStack(spacing: 5) {
                        ForEach(q.options) { o in option(i, q, o) }
                    }
                    if !answered {
                        field(q.options.isEmpty ? "Your answer…" : "Something else…", Binding(get: { others.value[i] ?? "" }, set: { others.value[i] = $0 }))
                    } else if let typed = others.value[i], !typed.isEmpty {
                        Text(typed).font(.system(size: 12)).foregroundStyle(P.dust)
                    }
                }
            }
            if !answered {
                field("Anything else \(planner.identity.displayName) should know?", $note.value)
            }
            if answered {
                StepList(steps: ["Answered"])
            } else {
                HStack(spacing: 8) {
                    if !instant || !note.value.isEmpty || !(others.value[0] ?? "").isEmpty {
                        PButton("Send", .primary) { send(answerText) }
                            .disabled(!complete).opacity(complete ? 1 : 0.45).fixedSize()
                    }
                    PButton("You decide", .quiet) { send(note.value.isEmpty ? WrenQuestion.youDecide : WrenQuestion.youDecide + "\nAlso: " + note.value) }.fixedSize()
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule2))
    }

    private func option(_ i: Int, _ q: WrenQuestion, _ o: WrenQuestion.Option) -> some View {
        let on = (picks.value[i] ?? []).contains(o.label)
        return Button {
            guard !answered else { return }
            var cur = picks.value[i] ?? []
            if q.multi { if on { cur.removeAll { $0 == o.label } } else { cur.append(o.label) } } else { cur = [o.label] }
            picks.value[i] = cur
            if instant && note.value.isEmpty && (others.value[0] ?? "").isEmpty { send(answerText) }
        } label: {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: q.multi ? (on ? "checkmark.square.fill" : "square") : (on ? "largecircle.fill.circle" : "circle"))
                    .font(.system(size: 12)).foregroundStyle(on ? P.lamp : P.dim).padding(.top, 1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(o.label).font(.system(size: 12.5, weight: .medium)).foregroundStyle(P.cream)
                    if let d = o.description, !d.isEmpty {
                        Text(d).font(.system(size: 11.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 6)
                if o.recommended == true {
                    Text("My pick").font(.system(size: 10, weight: .semibold)).foregroundStyle(P.free)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Capsule().fill(P.free.opacity(0.14)))
                }
            }
            .padding(.horizontal, 11).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: P.r(9), style: .continuous).fill(on ? P.lamp.opacity(0.10) : P.ink3.opacity(0.5)))
            .overlay(RoundedRectangle(cornerRadius: P.r(9), style: .continuous).strokeBorder(on ? P.lamp.opacity(0.55) : P.rule))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(answered && !on ? 0.5 : 1)
    }

    private func field(_ hint: String, _ text: Binding<String>) -> some View {
        TextField("", text: text, prompt: Text(hint).foregroundColor(P.dim), axis: .vertical)
            .textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(P.cream).lineLimit(1...4)
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: P.r(9), style: .continuous).fill(P.ink0))
            .overlay(RoundedRectangle(cornerRadius: P.r(9), style: .continuous).strokeBorder(P.rule))
    }

    private func send(_ text: String) {
        guard !answered, !text.isEmpty else { return }
        planner.answer(message.id, text)
    }
}


/// Hermes' braille spinner: ten frames, 80 ms each.
struct BrailleSpinner: View {
    @StateObject private var i = Box(0)
    private let frames = Array("⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏")
    var body: some View {
        Text(String(frames[i.value % frames.count])).font(.system(size: 12, design: .monospaced)).foregroundStyle(P.lamp)
            .onReceive(Timer.publish(every: 0.08, on: .main, in: .common).autoconnect()) { _ in i.value += 1 }
    }
}
