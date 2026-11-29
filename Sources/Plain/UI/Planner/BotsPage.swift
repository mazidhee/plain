import SwiftUI

/// A bot's square: its colour with its symbol.
struct BotAvatar: View {
    var bot: Bot
    var size: CGFloat = 32
    var body: some View {
        Image(systemName: bot.symbol)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundStyle(Color(hex: 0x1A1512))
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).fill(Color(hex: bot.color)))
    }
}

/// Starting points for a first bot, the way Grok offers templates.
struct BotTemplate: Identifiable {
    var id: String { name }
    var name: String
    var label: String
    var job: String
    var symbol: String
    var color: UInt32

    static let all: [BotTemplate] = [
        .init(name: "Scout", label: "Research", job: "Research anything I ask on the web and write it up as a short brief with sources in my Plain Bots folder.", symbol: "magnifyingglass", color: 0x6FA8DC),
        .init(name: "Penny", label: "Inbox", job: "Keep on top of my work and personal email: tell me what needs me, draft replies for me to send, and turn requests into to-dos.", symbol: "tray.full", color: 0xE07A64),
        .init(name: "Tidy", label: "Files", job: "Keep my Mac organised: Downloads, Desktop and Documents sorted into sensible folders, old installers cleared out (with my OK).", symbol: "folder", color: 0x8FBF7A),
        .init(name: "Sage", label: "Study", job: "Help me study: turn my lecture notes into summaries and practice questions, and plan revision around my calendar.", symbol: "graduationcap", color: 0xB48EDB),
    ]
}

/// A bot's chat: what it said, each step it took, and the questions waiting on you.
struct BotsPage: View {
    @ObservedObject var harness: Harness
    @ObservedObject var planner: Planner

    var body: some View {
        if let id = harness.selected, let b = harness.bot(id) {
            BotChat(harness: harness, planner: planner, bot: b).id(b.id)
        } else if let id = harness.selected, let g = harness.group(id) {
            GroupChat(harness: harness, group: g).id(g.id)
        } else {
            NewBotView(harness: harness)
        }
    }
}

struct NewBotView: View {
    @ObservedObject var harness: Harness
    @StateObject private var name = Box("")
    @StateObject private var job = Box("")
    @StateObject private var color = Box<UInt32>(Bot.colors[3])
    @StateObject private var symbol = Box("sparkle")

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: 52)
                Text("New bot").font(.system(size: 26, weight: .semibold)).foregroundStyle(P.cream).tracking(-0.3)
                Text("A bot owns a job: research, your inbox, your files, your studies. It works on your Mac with Claude Code, remembers what you teach it, runs routines on a schedule, and asks before anything risky.")
                    .foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true).padding(.top, 6)

                SCard(title: "Start from") {
                    ForEach(Array(BotTemplate.all.enumerated()), id: \.element.id) { i, t in
                        Button { make(t.name, t.label, t.job, t.color, t.symbol) } label: {
                            HStack(spacing: 12) {
                                BotAvatar(bot: Bot(name: t.name, color: t.color, symbol: t.symbol), size: 30)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(t.name) · \(t.label)").font(.system(size: 13, weight: .medium)).foregroundStyle(P.cream)
                                    Text(t.job).font(.system(size: 12)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 12)
                                Image(systemName: "plus").font(.system(size: 11, weight: .bold)).foregroundStyle(P.dim)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 12).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if i < BotTemplate.all.count - 1 { SDivider() }
                    }
                }
                .padding(.top, 24)

                SCard(title: "Or make your own", footer: "You can tell it more about its job in the chat; it remembers.") {
                    SRow(title: "Name") {
                        TextField("Name", text: $name.value).textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(P.cream)
                            .padding(.horizontal, 10).frame(width: 220, height: 28)
                            .background(RoundedRectangle(cornerRadius: P.r(7), style: .continuous).fill(P.ink3))
                    }
                    SDivider()
                    SRow(title: "Look") { look }
                    SDivider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("What it's for").font(.system(size: 13, weight: .medium)).foregroundStyle(P.cream)
                        TextEditor(text: $job.value).font(.system(size: 13)).foregroundStyle(P.cream).scrollContentBackground(.hidden)
                            .frame(height: 70).padding(6)
                            .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.ink2))
                    }
                    .padding(16)
                    HStack { Spacer(); PButton("Make bot", .primary) { make(name.value, "", job.value, color.value, symbol.value) }.disabled(name.value.trimmingCharacters(in: .whitespaces).isEmpty) }
                        .padding(.horizontal, 16).padding(.bottom, 14)
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(.horizontal, 28).padding(.bottom, 40)
            .frame(maxWidth: .infinity)
        }
    }

    private var look: some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(Bot.symbols, id: \.self) { s in Button { symbol.value = s } label: { Label(s, systemImage: s) } }
            } label: { BotAvatar(bot: Bot(name: "", color: color.value, symbol: symbol.value), size: 26) }
            .menuStyle(.borderlessButton).fixedSize()
            ForEach(Bot.colors, id: \.self) { c in
                Circle().fill(Color(hex: c)).frame(width: 16, height: 16)
                    .overlay(Circle().strokeBorder(P.cream, lineWidth: color.value == c ? 2 : 0))
                    .onTapGesture { color.value = c }
            }
        }
    }

    private func make(_ n: String, _ label: String, _ job: String, _ c: UInt32, _ s: String) {
        let b = harness.create(name: n, label: label, job: job, color: c, symbol: s)
        harness.selected = b.id
    }
}

struct BotChat: View {
    @ObservedObject var harness: Harness
    @ObservedObject var planner: Planner
    var bot: Bot
    @StateObject private var draft = Box("")
    @StateObject private var teaching = Box(false)
    @StateObject private var goal = Box("")
    @StateObject private var countdown = Box(0)
    @ObservedObject private var recorder = TeachRecorder.shared

    private var events: [BotEvent] { harness.threads[bot.id] ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 52)
            HStack(spacing: 12) {
                BotAvatar(bot: bot, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(bot.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(P.cream)
                    Text(status).font(.system(size: 12)).foregroundStyle(harness.needsYou(bot.id) ? P.lamp : P.dim).lineLimit(1)
                }
                Spacer()
                if harness.isWorking(bot.id) { PButton("Stop", .quiet) { harness.stop(bot.id) } }
                HeaderIcon(symbol: "record.circle", help: "Teach a task: do it once while \(bot.name) watches") { teaching.value.toggle() }
                    .disabled(recorder.recording)
                HeaderIcon(symbol: "square.and.pencil", help: "New conversation (keeps memory, routines and skills)") { harness.reset(bot.id) }
                    .disabled(events.isEmpty || harness.isWorking(bot.id))
                HeaderIcon(symbol: "folder", help: "Open the Plain Bots folder") { NSWorkspace.shared.open(BotFiles.workspace) }
            }
            .padding(.horizontal, 28).padding(.bottom, 14)
            Rectangle().fill(P.rule).frame(height: 1)
            if teaching.value { teach }
            if harness.driving == bot.id, let shot = harness.screens[bot.id] { LiveScreen(path: shot, name: bot.name) { harness.stop(bot.id) } }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if events.isEmpty { intro }
                        ForEach(items, id: \.id) { item in
                            switch item {
                            case .event(let e): BotEventView(harness: harness, bot: bot, event: e)
                            case .steps(_, let list): StepGroup(harness: harness, bot: bot, steps: list)
                            }
                        }
                        if harness.isWorking(bot.id) && !harness.needsYou(bot.id) {
                            HStack(spacing: 10) { BotAvatar(bot: bot, size: 22); Spinner(); Text("Working").font(.system(size: 12.5)).foregroundStyle(P.dust) }
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(maxWidth: 680, alignment: .leading)
                    .padding(.horizontal, 32).padding(.vertical, 24)
                    .frame(maxWidth: .infinity)
                }
                .onAppear { proxy.scrollTo("end", anchor: .bottom); harness.unread.remove(bot.id) }
                .onChange(of: events.count) { _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) }; harness.unread.remove(bot.id) }
            }
            composer.frame(maxWidth: 712).frame(maxWidth: .infinity)
        }
    }

    private var teach: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Teach \(bot.name) a task").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(P.cream)
            Text("Do it once, the normal way. Plain notes each app, what you click and what you type (never passwords), with a screenshot at each click, for up to ten minutes. \(bot.name) turns it into a skill you can check.")
                .font(.system(size: 12.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                TextField("What will you show it? e.g. \"export last week's Mixpanel events\"", text: $goal.value).textFieldStyle(.plain)
                    .font(.system(size: 13)).foregroundStyle(P.cream).padding(.horizontal, 10).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: P.r(8)).fill(P.ink2))
                if countdown.value > 0 {
                    Text("\(countdown.value)").font(.system(size: 18, weight: .semibold).monospacedDigit()).foregroundStyle(P.lamp).frame(width: 60)
                } else {
                    PButton("Start", .primary) { begin() }.disabled(goal.value.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                PButton("Cancel", .quiet) { teaching.value = false }
            }
        }
        .padding(.horizontal, 28).padding(.vertical, 16)
        .background(P.ink1)
        .overlay(alignment: .bottom) { Rectangle().fill(P.rule).frame(height: 1) }
    }

    /// 3, 2, 1, then recording starts and the window gets out of the way.
    private func begin() {
        countdown.value = 3
        func tick() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                countdown.value -= 1
                if countdown.value > 0 { tick(); return }
                teaching.value = false
                NSApp.hide(nil)
                TeachRecorder.shared.start(bot: bot.id, goal: goal.value)
                goal.value = ""
            }
        }
        tick()
    }

    enum Item { case event(BotEvent), steps(String, [BotEvent])
        var id: String { switch self { case .event(let e): return e.id; case .steps(let id, _): return id } }
    }

    /// A finished run's steps fold into one line; a run still going shows each step.
    private var items: [Item] {
        let finished = Set(events.filter { $0.kind == .result || $0.kind == .error }.compactMap(\.runID))
        var out: [Item] = []
        var group: [BotEvent] = []
        func flush() {
            if group.count >= 2 { out.append(.steps("steps-" + group[0].id, group)) } else { out += group.map { .event($0) } }
            group = []
        }
        for e in events {
            if e.kind == .tool, let r = e.runID, finished.contains(r) { group.append(e) } else { flush(); out.append(.event(e)) }
        }
        flush()
        return out
    }

    private var status: String {
        if harness.needsYou(bot.id) { return "Waiting for your OK" }
        if harness.isWorking(bot.id) { return "Working" }
        return bot.label.isEmpty ? "On your Claude plan" : bot.label
    }

    private var intro: some View {
        HStack(alignment: .top, spacing: 10) {
            BotAvatar(bot: bot, size: 24)
            VStack(alignment: .leading, spacing: 8) {
                Text(bot.job.isEmpty ? "I'm \(bot.name). What should I own for you?" : "I'm \(bot.name). \(bot.job)")
                Text("Ask me for something, or set up a routine: \"every weekday at 8, check …\". I'll ask before anything risky.").foregroundStyle(P.dust)
            }
            .font(.system(size: 13.5)).foregroundStyle(P.cream).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                if draft.value.isEmpty {
                    Text("Ask \(bot.name) to do something").font(.system(size: 13.5)).foregroundStyle(P.dim).allowsHitTesting(false)
                }
                ComposerField(text: draft, placeholder: "") { send() }
            }
            .frame(height: 44)
            HStack {
                Text(harness.isWorking(bot.id) ? "Messages wait until it's done" : "Return to send · Shift-Return for a new line").font(.system(size: 11.5)).foregroundStyle(P.dim)
                Spacer()
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)).foregroundStyle(P.lampInk)
                        .frame(width: 28, height: 28).background(RoundedRectangle(cornerRadius: P.r(8)).fill(draft.value.isEmpty ? P.dim : P.lamp))
                }
                .buttonStyle(.plain)
                .disabled(draft.value.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: P.r(12)).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(12)).strokeBorder(P.rule2))
        .padding(.horizontal, 14).padding(.bottom, 14)
    }

    private func send() {
        let t = draft.value
        draft.value = ""
        harness.send(t, to: bot.id)
    }
}

struct BotEventView: View {
    @ObservedObject var harness: Harness
    var bot: Bot
    var event: BotEvent
    @StateObject private var open = Box(false)

    var body: some View {
        switch event.kind {
        case .user:
            HStack {
                Spacer(minLength: 60)
                Text(event.text).font(.system(size: 13.5)).foregroundStyle(P.cream).textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 12, bottomTrailingRadius: 4, topTrailingRadius: 12).fill(P.ink3))
            }
        case .handoff:
            VStack(alignment: .leading, spacing: 4) {
                Text("From \(event.detail ?? "another bot")").font(.system(size: 11.5, weight: .medium)).foregroundStyle(P.dim)
                Text(event.text).font(.system(size: 13)).foregroundStyle(P.dust).textSelection(.enabled).lineLimit(open.value ? nil : 6)
                    .onTapGesture { open.value.toggle() }
            }
            .padding(12)
            .overlay(RoundedRectangle(cornerRadius: P.r(10)).strokeBorder(P.rule2, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        case .text:
            HStack(alignment: .top, spacing: 10) {
                BotAvatar(bot: bot, size: 22)
                VStack(alignment: .leading, spacing: 10) {
                    Text(.init(event.text)).font(.system(size: 13.5)).foregroundStyle(P.cream).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    if let d = event.email { BotEmailCard(harness: harness, bot: bot.id, event: event.id, draft: d) }
                }
            }
        case .tool:
            VStack(alignment: .leading, spacing: 4) {
                Button { if event.detail != nil || event.image != nil { open.value.toggle() } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(P.dim).frame(width: 14)
                        Text(event.text).font(.system(size: 12.5)).foregroundStyle(P.dust).lineLimit(1)
                        if event.image != nil { Image(systemName: "photo").font(.system(size: 9)).foregroundStyle(P.dim) }
                        if event.detail != nil || event.image != nil { Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(P.dim).rotationEffect(.degrees(open.value ? 90 : 0)) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if open.value, let d = event.detail {
                    Text(d).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(P.dust).textSelection(.enabled)
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: P.r(8)).fill(P.ink2))
                }
                if open.value, let path = event.image, let img = NSImage(contentsOfFile: path) {
                    Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(maxHeight: 260)
                        .clipShape(RoundedRectangle(cornerRadius: P.r(8))).overlay(RoundedRectangle(cornerRadius: P.r(8)).strokeBorder(P.rule2))
                }
            }
            .padding(.leading, 32).padding(.vertical, -5)
        case .approval:
            ApprovalCard(harness: harness, event: event).padding(.leading, 32)
        case .result:
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(P.free)
                Text(event.text).font(.system(size: 11.5)).foregroundStyle(P.dim)
                let shots = (harness.threads[bot.id] ?? []).filter { $0.runID == event.runID && $0.image != nil }
                if shots.count > 1 {
                    Button { open.value.toggle() } label: {
                        Text(open.value ? "Hide replay" : "Replay \(shots.count) screen steps").font(.system(size: 11.5, weight: .medium)).foregroundStyle(P.lamp)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.leading, 32)
            if open.value { Replay(steps: (harness.threads[bot.id] ?? []).filter { $0.runID == event.runID && $0.image != nil }).padding(.leading, 32) }
        case .error:
            Notice(text: event.text, tone: P.busy).padding(.leading, 32)
        case .routine:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "clock.arrow.circlepath").font(.system(size: 11, weight: .semibold)).foregroundStyle(P.lamp)
                    Text("Routine · \(event.detail ?? "")").font(.system(size: 12, weight: .semibold)).foregroundStyle(P.cream)
                    Spacer()
                    Text(Day.time.string(from: event.at)).font(.system(size: 11.5)).foregroundStyle(P.dim)
                }
                Text(.init(event.text)).font(.system(size: 13)).foregroundStyle(P.cream).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink1))
            .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule2))
        }
    }

    private var icon: String {
        switch event.tool ?? "" {
        case "Bash": return "terminal"
        case "WebSearch", "WebFetch": return "globe"
        case "Write", "Edit", "MultiEdit": return "pencil"
        case "Read", "Glob", "Grep": return "doc.text.magnifyingglass"
        case let t where t.hasPrefix("mcp__plain__"): return "sparkle"
        default: return "circle.fill"
        }
    }
}

/// A bot asking before it acts: Allow once, Always allow, or Deny.
struct ApprovalCard: View {
    @ObservedObject var harness: Harness
    var event: BotEvent

    var body: some View {
        if let d = event.decision {
            HStack(spacing: 6) {
                Image(systemName: d == "Denied" ? "xmark" : "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(d == "Denied" ? P.busy : P.free)
                Text("\(d): \(event.text)\(event.detail.map { " · \($0.prefix(60))" } ?? "")").font(.system(size: 11.5)).foregroundStyle(P.dim).lineLimit(1)
                Text(Day.time.string(from: event.at)).font(.system(size: 11.5)).foregroundStyle(P.dim)
            }
        } else { card }
    }

    @ViewBuilder private func buttons(_ rid: String) -> some View {
        PButton("Allow once", .primary) { harness.decide(rid, allow: true) }.keyboardShortcut(.return, modifiers: .command).fixedSize()
        PButton("Always allow") { harness.decide(rid, allow: true, always: true) }.fixedSize()
        PButton("Deny", .quiet) { harness.decide(rid, allow: false) }.keyboardShortcut(.escape, modifiers: []).fixedSize()
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill").font(.system(size: 11)).foregroundStyle(P.lamp)
                Text("OK to \(event.text)?").font(.system(size: 13, weight: .semibold)).foregroundStyle(P.cream)
            }
            if let d = event.detail, !d.isEmpty {
                Text(d).font(.system(size: 12, design: .monospaced)).foregroundStyle(P.cream).textSelection(.enabled)
                    .lineLimit(12).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: P.r(8)).fill(P.ink0))
            }
            if let r = event.reason, !r.isEmpty { Text(r).font(.system(size: 12)).foregroundStyle(P.dust) }
            if let d = event.decision {
                Text(d).font(.system(size: 12, weight: .medium)).foregroundStyle(d == "Denied" ? P.busy : P.free)
            } else if let rid = event.request {
                // Wide: one row with the shortcuts. Narrow (the chat pane): buttons only, never cut short.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        buttons(rid)
                        Spacer(minLength: 8)
                        Text("⌘↩ allow · ⎋ deny").font(.system(size: 11)).foregroundStyle(P.dim).fixedSize()
                    }
                    HStack(spacing: 6) { buttons(rid); Spacer(minLength: 0) }
                    VStack(alignment: .leading, spacing: 6) {
                        PButton("Allow once", .primary) { harness.decide(rid, allow: true) }.fixedSize()
                        HStack(spacing: 6) {
                            PButton("Always allow") { harness.decide(rid, allow: true, always: true) }.fixedSize()
                            PButton("Deny", .quiet) { harness.decide(rid, allow: false) }.fixedSize()
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(event.decision == nil ? P.lamp.opacity(0.45) : P.rule2))
    }
}

struct BotEmailCard: View {
    @ObservedObject var harness: Harness
    var bot: String
    var event: String
    var draft: EmailDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(draft.subject).font(.system(size: 13, weight: .semibold)).foregroundStyle(P.cream)
            Text("To \(draft.toNames.joined(separator: ", "))").font(.system(size: 12)).foregroundStyle(P.dust)
            Text(draft.body).font(.system(size: 12.5)).foregroundStyle(P.cream).textSelection(.enabled).padding(.top, 4).fixedSize(horizontal: false, vertical: true)
            if let p = draft.problem { Text(p).font(.system(size: 12)).foregroundStyle(P.busy) }
            if let sent = draft.sentAt {
                StepList(steps: ["Sent \(Day.time.string(from: sent))"]).padding(.top, 4)
            } else {
                HStack(spacing: 8) {
                    PButton("Send", .primary) { harness.sendDraft(bot, event, draft) }.disabled(!draft.to.contains { $0.contains("@") })
                    PButton("Discard", .quiet) { harness.discardDraft(bot, event) }
                }
                .padding(.top, 6)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink1))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule2))
    }
}

/// The screen as the bot last saw it, while it's working there.
struct LiveScreen: View {
    var path: String
    var name: String
    var stop: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if let img = NSImage(contentsOfFile: path) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: P.r(8))).overlay(RoundedRectangle(cornerRadius: P.r(8)).strokeBorder(P.rule2))
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle().fill(P.busy).frame(width: 7, height: 7)
                    Text("Live").font(.system(size: 11, weight: .semibold)).foregroundStyle(P.busy)
                }
                Text("\(name) is using your screen. Leave the mouse and keyboard to it, or take over.").font(.system(size: 12.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                PButton("Take over", .normal, action: stop)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 28).padding(.vertical, 14)
        .background(P.ink1)
        .overlay(alignment: .bottom) { Rectangle().fill(P.rule).frame(height: 1) }
    }
}

/// Every screen step of a run, to scrub through.
struct Replay: View {
    var steps: [BotEvent]
    @StateObject private var index = Box(0.0)
    var body: some View {
        let i = min(steps.count - 1, max(0, Int(index.value.rounded())))
        VStack(alignment: .leading, spacing: 8) {
            if let path = steps[i].image, let img = NSImage(contentsOfFile: path) {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(maxHeight: 300)
                    .clipShape(RoundedRectangle(cornerRadius: P.r(8))).overlay(RoundedRectangle(cornerRadius: P.r(8)).strokeBorder(P.rule2))
            }
            HStack(spacing: 10) {
                Text("\(i + 1)/\(steps.count)").font(.system(size: 11.5).monospacedDigit()).foregroundStyle(P.dim)
                Text(steps[i].text).font(.system(size: 12)).foregroundStyle(P.cream).lineLimit(1)
                Spacer()
                Text(Day.time.string(from: steps[i].at)).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(P.dim)
            }
            if steps.count > 1 { Slider(value: $index.value, in: 0...Double(steps.count - 1), step: 1).tint(P.lamp) }
        }
        .focusable()
        .onKeyPress(.leftArrow) { index.value = max(0, index.value - 1); return .handled }
        .onKeyPress(.rightArrow) { index.value = min(Double(steps.count - 1), index.value + 1); return .handled }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink1))
    }
}

/// "6 steps · searched the web, wrote a file", opening to every step.
struct StepGroup: View {
    @ObservedObject var harness: Harness
    var bot: Bot
    var steps: [BotEvent]
    @StateObject private var open = Box(false)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.snappy(duration: 0.2)) { open.value.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checklist").font(.system(size: 10, weight: .semibold)).foregroundStyle(P.dim).frame(width: 14)
                    Text("\(steps.count) steps · \(summary)").font(.system(size: 12.5)).foregroundStyle(P.dim).lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)).foregroundStyle(P.dim).rotationEffect(.degrees(open.value ? 90 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.leading, 32)
            if open.value { ForEach(steps) { BotEventView(harness: harness, bot: bot, event: $0) } }
        }
    }

    private var summary: String {
        var seen: [String] = []
        for s in steps {
            let verb = s.text.components(separatedBy: CharacterSet(charactersIn: ":")).first?.split(separator: " ").prefix(2).joined(separator: " ").lowercased() ?? ""
            if !seen.contains(verb) { seen.append(verb) }
        }
        return seen.prefix(3).joined(separator: ", ")
    }
}
