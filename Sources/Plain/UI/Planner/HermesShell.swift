import SwiftUI

// The window in Hermes Agent's layout (MIT, Nous Research; adapted): pinned and recent chats in the
// sidebar, the big wordmark on an empty chat, a butterbar for the one thing that can't wait, and
// School and Memory as their own pages.

/// Recent conversations, with pinned threads kept at the top.
struct SidebarChats: View {
    @ObservedObject var planner: Planner
    @ObservedObject var page: Box<PlannerPage>
    @StateObject private var query = Box("")
    @StateObject private var expanded = Box(false)

    private var chatCount: Int {
        planner.chats.count + (planner.chats.contains(where: { $0.id == planner.chatID }) ? 0 : 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                SectionLabel("Chats", count: "\(chatCount)")
                Spacer()
                HeaderIcon(symbol: "square.and.pencil", help: "New chat") {
                    planner.newChat()
                    page.value = .chat
                }
                .disabled(planner.messages.isEmpty)
            }
            .padding(.horizontal, 8).padding(.bottom, 4)

            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium)).foregroundStyle(P.dust)
                TextField("", text: $query.value, prompt: Text("Search chats").foregroundColor(P.dust))
                    .textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(P.cream)
                if !query.value.isEmpty {
                    Button { query.value = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(P.dust)
                    }
                    .buttonStyle(.plain)
                    .help("Clear search")
                }
            }
            .padding(.horizontal, 9).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: P.r(7), style: .continuous).fill(P.ink2))
            .overlay(RoundedRectangle(cornerRadius: P.r(7), style: .continuous).strokeBorder(P.rule))
            .padding(.bottom, 6)

            let groups = grouped
            if groups.isEmpty {
                Text(query.value.isEmpty ? "Your conversations will appear here." : "No chats match.")
                    .font(.system(size: 11.5)).foregroundStyle(P.dim)
                    .padding(.horizontal, 8).padding(.vertical, 8)
            } else {
                ForEach(groups, id: \.0) { title, chats in
                    SectionLabel(title, count: "\(chats.count)")
                        .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 2)
                    ForEach(chats) { chat in
                        ChatRow(chat: chat, on: page.value == .chat && planner.chatID == chat.id) {
                            planner.openChat(chat.id)
                            page.value = .chat
                        }
                        .contextMenu {
                            Button(chat.pinned ? "Unpin chat" : "Pin chat") { planner.pinChat(chat.id) }
                            Divider()
                            Button("Delete chat", role: .destructive) { planner.deleteChat(chat.id) }
                        }
                    }
                }
            }

            if query.value.isEmpty && conversations.count > 6 {
                Button(expanded.value ? "Show fewer" : "Show all chats") {
                    withAnimation(.snappy(duration: 0.2)) { expanded.value.toggle() }
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(P.dust)
                .buttonStyle(.plain)
                .padding(.horizontal, 8).padding(.top, 6)
            }
        }
        .onChange(of: query.value) { _, _ in expanded.value = false }
    }

    private var conversations: [WrenChat] {
        var chats = planner.chats
        if !chats.contains(where: { $0.id == planner.chatID }) {
            chats.insert(WrenChat(id: planner.chatID), at: 0)
        }
        let term = query.value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !term.isEmpty {
            chats = chats.filter {
                $0.displayTitle.localizedCaseInsensitiveContains(term)
                    || $0.messages.contains { $0.text.localizedCaseInsensitiveContains(term) }
            }
        }
        return chats.sorted { $0.updatedAt > $1.updatedAt }
    }

    private var grouped: [(String, [WrenChat])] {
        let chats = conversations
        let pinned = chats.filter(\.pinned)
        let rest = chats.filter { !$0.pinned }
        let visible = query.value.isEmpty && !expanded.value ? Array(rest.prefix(6)) : rest
        var groups: [(String, [WrenChat])] = []
        if !pinned.isEmpty { groups.append(("Pinned", pinned)) }
        for chat in visible {
            let title = WrenChat.group(chat)
            if let index = groups.firstIndex(where: { $0.0 == title }) {
                groups[index].1.append(chat)
            } else {
                groups.append((title, [chat]))
            }
        }
        return groups
    }

    private func row(_ c: WrenChat) -> some View {
        let on = page.value == .chat && planner.chatID == c.id
        let needs = c.messages.last.map { $0.role == .wren && $0.answered != true && !($0.questions ?? []).isEmpty } ?? false
        let working = planner.working != nil && planner.chatID == c.id
        return Button { planner.openChat(c.id); page.value = .chat } label: {
            HStack(spacing: 6) {
                Circle().fill(needs ? Color(hex: 0xF59E0B) : working ? P.lamp : P.dim)
                    .frame(width: needs || working ? 6 : 4, height: needs || working ? 6 : 4)
                    .frame(width: 14)
                Text(c.displayTitle).font(.system(size: 13)).foregroundStyle(on ? P.cream : P.dust).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(minHeight: 26)
            .background(RoundedRectangle(cornerRadius: P.r(4), style: .continuous).fill(on ? P.ink3 : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(c.pinned ? "Unpin" : "Pin") { planner.pinChat(c.id) }
            Button("Delete", role: .destructive) { planner.deleteChat(c.id) }
        }
    }
}

/// The big wordmark on an empty chat, with a line under it.
struct Wordmark: View {
    var name = "PLAIN"
    var line = "tell me what's on your mind and I'll fit it into your day: classes, study, work, and lunch you'll actually eat."
    var body: some View {
        VStack(spacing: 10) {
            Text(name.uppercased())
                .font(PlainFonts.stencil(132))
                .tracking(8)
                .foregroundStyle(P.current.dark ? P.cream.opacity(0.9) : P.lamp)
                .minimumScaleFactor(0.4).lineLimit(1)
            Text(line).font(.system(size: 14)).foregroundStyle(P.dim).multilineTextAlignment(.center).frame(maxWidth: 520)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One line across the top for the thing that can't wait: registration closing, an exam this week, a
/// question Wren is waiting on. Dismissed for the day with ×.
struct Butterbar: View {
    @ObservedObject var planner: Planner
    @StateObject private var hidden = Box(UserDefaults.standard.string(forKey: "butterbarHidden") ?? "")

    private var message: (String, String?)? {
        let today = Calendar.current.startOfDay(for: Date())
        if let t = School.load() {
            if let r = t.registrationBy, let d = Day.date(r), let n = Calendar.current.dateComponents([.day], from: today, to: d).day, (0...7).contains(n) {
                return ("Course registration closes about \(Day.dayLabel(d)), in \(n) day\(n == 1 ? "" : "s").", "Remind me tonight")
            }
            for c in t.courses { if let e = School.examDate(c), let n = Calendar.current.dateComponents([.day], from: today, to: e).day, (0...6).contains(n) {
                return ("\(c.code) exam \(n == 0 ? "today" : "in \(n) day\(n == 1 ? "" : "s")").", nil)
            } }
        }
        return nil
    }

    var body: some View {
        if let m = message, hidden.value != Day.key(Date()) + m.0 {
            HStack(spacing: 8) {
                Image(systemName: "info.circle").font(.system(size: 11.5))
                Text(m.0).font(.system(size: 11.5))
                if let action = m.1 {
                    Button(action) {
                        CheckBacks.add(at: Day.at(Date(), 20, 30), note: "Remind them: \(m.0)")
                        hide(m.0)
                    }
                    .buttonStyle(.plain).font(.system(size: 11.5, weight: .medium)).foregroundStyle(P.lamp).underline()
                }
                Spacer()
                Button { hide(m.0) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(P.dim) }.buttonStyle(.plain)
            }
            .foregroundStyle(P.cream)
            .padding(.horizontal, 14).frame(height: 26)
            .background(P.lamp.opacity(0.14))
            .overlay(alignment: .bottom) { Rectangle().fill(P.rule).frame(height: 1) }
        }
    }

    private func hide(_ text: String) {
        hidden.value = Day.key(Date()) + text
        UserDefaults.standard.set(hidden.value, forKey: "butterbarHidden")
    }
}

/// The semester: each course, when it meets, whether you go (Always, Sometimes, Never), its notes, and
/// the exam countdown.
struct SchoolPage: View {
    @StateObject private var tick = Box(0)
    private let days = ["", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    var body: some View {
        let t = School.load()
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 14)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("School").font(.system(size: 26, weight: .bold)).tracking(-0.4).foregroundStyle(P.cream)
                if let t, let n = School.daysToExams(t, from: Date()) {
                    Text(n >= 0 ? "Exams in \(n) days\(t.examsApprox ? ", from about \(t.examsFrom)" : "")" : "Exams have started").font(.system(size: 15)).foregroundStyle(P.dust)
                }
                Spacer()
            }
            .padding(.horizontal, 32).padding(.bottom, 16)
            Rectangle().fill(P.rule).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let t {
                        if let g = t.goal { Text(g).font(.system(size: 13)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true) }
                        SectionLabel(t.name)
                        VStack(spacing: 0) {
                            ForEach(Array(t.courses.enumerated()), id: \.element.code) { i, c in
                                course(c)
                                if i < t.courses.count - 1 { Rectangle().fill(P.rule).frame(height: 1) }
                            }
                        }
                        .padding(.horizontal, 16)
                        .background(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).fill(P.ink2))
                        .overlay(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).strokeBorder(P.rule))
                        Text("\"Sometimes\" means Wren asks on the morning brief. One-off skips from the chat or the brief change that day only.")
                            .font(.system(size: 12)).foregroundStyle(P.dim)
                    } else {
                        Text("No semester saved yet. Tell Wren your courses, or paste your timetable in the chat.").font(.system(size: 13)).foregroundStyle(P.dust)
                    }
                }
                .id(tick.value)
                .padding(.horizontal, 32).padding(.vertical, 24)
                .frame(maxWidth: 860, alignment: .leading).frame(maxWidth: .infinity)
            }
            .scrollIndicators(.never)
        }
    }

    private func course(_ c: SchoolTerm.Course) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(c.code).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(P.cream)
                    Text(c.title).font(.system(size: 13.5)).foregroundStyle(P.cream)
                    Text("\(c.units) units").font(.system(size: 11)).foregroundStyle(P.dim)
                    if c.risk >= 3 { Text("high risk").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(P.busy) }
                }
                Text(c.slots.map { "\(days[$0.weekday]) \($0.start)–\($0.end)\($0.room.map { " · \($0)" } ?? "")\($0.online == true ? " · online" : "")" }.joined(separator: "  ·  ")
                     + (c.exam.map { "  ·  exam \($0)" } ?? ""))
                    .font(.system(size: 11.5)).foregroundStyle(P.dust)
                ForEach(c.notes.prefix(3), id: \.self) { n in Text(n).font(.system(size: 11.5)).foregroundStyle(P.dim).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 10)
            HStack(spacing: 0) {
                ForEach(["always", "sometimes", "never"], id: \.self) { v in
                    let on = (c.attend ?? "always") == v
                    Button { _ = School.setSkip(c.code, day: nil, skip: false, always: v); tick.value += 1 } label: {
                        Text(v.capitalized).font(.system(size: 11.5, weight: on ? .semibold : .regular)).foregroundStyle(on ? P.cream : P.dim)
                            .padding(.horizontal, 9).frame(height: 24)
                            .background(RoundedRectangle(cornerRadius: P.r(6), style: .continuous).fill(on ? P.ink3 : .clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.ink0))
        }
        .padding(.vertical, 12)
    }
}

/// What Wren knows about you, line by line, with where each came from; delete what's wrong. The nightly
/// dream's changes sit on top with Undo.
struct MemoryPage: View {
    @ObservedObject var planner: Planner
    @StateObject private var tick = Box(0)
    @StateObject private var adding = Box("")

    var body: some View {
        let lines = planner.memory.lines
        let sources = planner.memory.sources
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 14)
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("Memory").font(.system(size: 26, weight: .bold)).tracking(-0.4).foregroundStyle(P.cream)
                Text("What \(planner.identity.displayName) has learned about you").font(.system(size: 15)).foregroundStyle(P.dust)
                Spacer()
            }
            .padding(.horizontal, 32).padding(.bottom, 16)
            Rectangle().fill(P.rule).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let d = DreamRecord.load(), !(d.added + d.dropped).isEmpty {
                        SectionLabel("Last night")
                        VStack(alignment: .leading, spacing: 8) {
                            ForEach(d.added + d.dropped, id: \.self) { l in
                                let added = d.added.contains(l), gone = d.undone.contains(l)
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text(added ? "+" : "−").font(.system(size: 13, weight: .bold).monospaced()).foregroundStyle(added ? P.free : P.dim)
                                    Text(l).font(.system(size: 13)).foregroundStyle(gone ? P.dim : P.cream).strikethrough(gone || !added).fixedSize(horizontal: false, vertical: true)
                                    Spacer()
                                    if !gone { Button("Undo") { DreamRecord.undo(l, memory: planner.memory); tick.value += 1 }.buttonStyle(.plain).font(.system(size: 11.5, weight: .medium)).foregroundStyle(P.lamp) }
                                }
                            }
                        }
                    }
                    SectionLabel("Remembered", count: "\(lines.count)")
                    VStack(spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(l).font(.system(size: 13)).foregroundStyle(P.cream).fixedSize(horizontal: false, vertical: true)
                                    if let s = sources[l] { Text(s).font(.system(size: 11)).foregroundStyle(P.dim) }
                                }
                                Spacer(minLength: 8)
                                Button { planner.memory.lines = lines.filter { $0 != l }; tick.value += 1 } label: {
                                    Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(P.dim)
                                }
                                .buttonStyle(.plain).help("Forget this")
                            }
                            .padding(.vertical, 10)
                            if i < lines.count - 1 { Rectangle().fill(P.rule).frame(height: 1) }
                        }
                    }
                    .padding(.horizontal, 16)
                    .background(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).fill(P.ink2))
                    .overlay(RoundedRectangle(cornerRadius: P.r(14), style: .continuous).strokeBorder(P.rule))
                    let people = People.load().filter { $0.relation != nil || !$0.aliases.isEmpty || !$0.notes.isEmpty || $0.lastTalked != nil }
                        .sorted { ($0.relation != nil ? 0 : 1, $1.lastTalked ?? .distantPast) < ($1.relation != nil ? 0 : 1, $0.lastTalked ?? .distantPast) }
                    if !people.isEmpty {
                        SectionLabel("People", count: "\(people.count)")
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(people.prefix(30)) { pr in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(pr.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(P.cream).lineLimit(1)
                                        if !pr.aliases.isEmpty { Text(pr.aliases.joined(separator: ", ")).font(.system(size: 11)).foregroundStyle(P.lamp).lineLimit(1) }
                                    }
                                    Text([pr.relation, pr.whatsapp != nil ? "WhatsApp" : nil, pr.email != nil ? "email" : nil, pr.lastTalked.map { "last \(Day.dayLabel($0))" }].compactMap { $0 }.joined(separator: " · "))
                                        .font(.system(size: 11.5)).foregroundStyle(P.dust).lineLimit(1)
                                    if let n = pr.notes.last ?? pr.lastTopic { Text(n).font(.system(size: 11.5)).foregroundStyle(P.dim).lineLimit(2) }
                                }
                                .padding(12).frame(maxWidth: .infinity, alignment: .topLeading)
                                .background(RoundedRectangle(cornerRadius: P.r(10), style: .continuous).fill(P.ink2))
                                .overlay(RoundedRectangle(cornerRadius: P.r(10), style: .continuous).strokeBorder(P.rule))
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        TextField("", text: $adding.value, prompt: Text("Tell Wren something to remember…").foregroundColor(P.dim))
                            .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(P.cream)
                            .onSubmit { add() }
                        PButton("Remember", .primary) { add() }.disabled(adding.value.isEmpty)
                    }
                    .padding(.horizontal, 12).frame(height: 38)
                    .background(RoundedRectangle(cornerRadius: P.r(10), style: .continuous).fill(P.ink0))
                    .overlay(RoundedRectangle(cornerRadius: P.r(10), style: .continuous).strokeBorder(P.rule2))
                }
                .id(tick.value)
                .padding(.horizontal, 32).padding(.vertical, 24)
                .frame(maxWidth: 860, alignment: .leading).frame(maxWidth: .infinity)
            }
            .scrollIndicators(.never)
        }
    }

    private func add() {
        let t = adding.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        planner.memory.learn([t], from: "you")
        adding.value = ""
        tick.value += 1
    }
}


/// The clear strip along the top of the window: room for the traffic lights and somewhere to drag it.
struct TopTabs: View {
    @ObservedObject var page: Box<PlannerPage>
    var body: some View { Color.clear.frame(maxWidth: .infinity).frame(height: 30) }
}

/// Secondary tools tucked cleanly below the 6 primary workspaces: School, Mail, Memory, Review.
struct SidebarViews: View {
    @ObservedObject var planner: Planner
    @ObservedObject var page: Box<PlannerPage>
    var body: some View {
        let items: [(PlannerPage, String, String, Int)] = [(.school, "graduationcap", "School", 0), (.mail, "tray", "Mail", planner.mailToAnswer.count),
                                                           (.memory, "brain", "Memory", 0), (.stats, "chart.bar", "Stats", 0)]
        HStack(spacing: 4) {
            ForEach(items, id: \.0) { p, icon, title, badge in
                let on = page.value == p
                Button { page.value = p } label: {
                    VStack(spacing: 3) {
                        Image(systemName: icon).font(.system(size: 13)).foregroundStyle(on ? P.lamp : P.dust)
                            .overlay(alignment: .topTrailing) {
                                if badge > 0 { Circle().fill(P.lamp).frame(width: 6, height: 6).offset(x: 5, y: -2) }
                            }
                        Text(title).font(.system(size: 10.5, weight: .medium)).foregroundStyle(on ? P.cream : P.dim).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity).frame(height: 42)
                    .background(RoundedRectangle(cornerRadius: P.r(6), style: .continuous).fill(on ? P.ink3 : P.ink2.opacity(0.6)))
                    .overlay(RoundedRectangle(cornerRadius: P.r(6), style: .continuous).strokeBorder(on ? P.rule2 : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(badge > 0 ? "\(title): \(badge) waiting" : title)
            }
        }
    }
}
