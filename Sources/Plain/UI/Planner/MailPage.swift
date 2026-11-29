import SwiftUI

/// Work email, sorted by the agent: replies drafted and waiting for Send, to-dos already in Things,
/// and what's only worth knowing.
struct MailPage: View {
    @ObservedObject var planner: Planner
    @StateObject private var showDone = Box(false)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 14)
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Mail").font(.system(size: 26, weight: .semibold)).foregroundStyle(P.cream).tracking(-0.3)
                    Text(subtitle).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 20)
                if planner.mailChecking {
                    HStack(spacing: 8) { Spinner(); Text("Reading").font(.system(size: 12.5)).foregroundStyle(P.dust) }.frame(height: 30)
                } else {
                    PButton("Check now") { Task { await planner.checkMail() } }
                }
            }
            .padding(.horizontal, 28)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let p = planner.mailProblem { Notice(text: p, tone: P.busy).padding(.bottom, 22) }
                    let replies = planner.mailToAnswer, todos = planner.openMail.filter { $0.kind == .todo }, fyi = planner.openMail.filter { $0.kind == .fyi }
                    if replies.isEmpty && todos.isEmpty && fyi.isEmpty {
                        empty
                    }
                    if !replies.isEmpty {
                        header("Needs a reply", replies.count)
                        VStack(spacing: 12) { ForEach(replies) { MailReplyCard(planner: planner, item: $0) } }.padding(.bottom, 30)
                    }
                    if !todos.isEmpty {
                        header("To do", todos.count)
                        list(todos) { MailTodoRow(planner: planner, item: $0) }
                    }
                    if !fyi.isEmpty {
                        header("Worth knowing", fyi.count)
                        list(fyi) { MailFYIRow(planner: planner, item: $0) }
                    }
                    let handled = planner.mail.filter { $0.state != .open && $0.kind != .skip && Date().timeIntervalSince($0.handled ?? $0.received) < 7 * 86_400 }
                    if !handled.isEmpty {
                        Button { withAnimation(.easeOut(duration: 0.15)) { showDone.value.toggle() } } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(showDone.value ? 90 : 0))
                                Text("Handled this week · \(handled.count)").font(.system(size: 12.5, weight: .medium))
                            }
                            .foregroundStyle(P.dust).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, 10)
                        if showDone.value { list(handled) { MailHandledRow(item: $0) } }
                    }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 28).padding(.top, 26).padding(.bottom, 40)
            }
        }
    }

    private var subtitle: String {
        let list = planner.mailAccounts.map(\.address)
        let name = list.isEmpty ? "your mail" : list.count == 1 ? list[0] : list.dropLast().joined(separator: ", ") + " and " + list.last!
        let when = planner.lastMailCheck.map { ", last read at \(Day.time.string(from: $0))" } ?? ""
        return "\(planner.identity.displayName) reads \(name) through Apple Mail\(when). Replies are drafted for you; nothing is sent until you press Send."
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Nothing needs you.").font(.system(size: 15, weight: .medium)).foregroundStyle(P.cream)
            Text("New mail is read every 10 minutes through your day. Anything urgent gets a notification, or a text when you're away from the Mac.")
                .font(.system(size: 13)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink1))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
        .padding(.bottom, 30)
    }

    private func header(_ t: String, _ n: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(t.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.7).foregroundStyle(P.dim)
            Text("\(n)").font(.system(size: 11, weight: .semibold).monospacedDigit()).foregroundStyle(P.dim.opacity(0.7))
        }
        .padding(.leading, 2).padding(.bottom, 10)
    }

    private func list<Row: View>(_ items: [MailItem], @ViewBuilder row: @escaping (MailItem) -> Row) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, m in
                row(m)
                if i < items.count - 1 { SDivider() }
            }
        }
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink1))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
        .padding(.bottom, 30)
    }
}

/// When an email came in: "10:42 am", "Yesterday", "Mon".
func mailWhen(_ d: Date) -> String {
    if Calendar.current.isDateInToday(d) { return Day.time.string(from: d) }
    if Calendar.current.isDateInYesterday(d) { return "Yesterday" }
    let f = DateFormatter()
    f.setLocalizedDateFormatFromTemplate(Date().timeIntervalSince(d) < 6 * 86_400 ? "EEE" : "d MMM")
    return f.string(from: d)
}

/// The sender's initial in a small circle.
struct SenderMark: View {
    var name: String
    var size: CGFloat = 30
    var body: some View {
        Text(name.first.map { String($0).uppercased() } ?? "?")
            .font(.system(size: size * 0.43, weight: .semibold)).foregroundStyle(P.cream)
            .frame(width: size, height: size)
            .background(Circle().fill(P.ink3))
            .overlay(Circle().strokeBorder(P.rule2))
    }
}

/// An email that needs an answer, with the agent's draft to edit and send.
struct MailReplyCard: View {
    @ObservedObject var planner: Planner
    var item: MailItem
    /// Inside the chat: narrower, no original.
    var compact = false
    @StateObject private var text: Box<String>
    @StateObject private var showOriginal = Box(false)
    @StateObject private var sending = Box(false)
    @StateObject private var ask = Box("")
    @StateObject private var rewriting = Box(false)

    init(planner: Planner, item: MailItem, compact: Bool = false) {
        self.planner = planner
        self.item = item
        self.compact = compact
        _text = StateObject(wrappedValue: Box(item.draft ?? ""))
    }

    private var live: MailItem { planner.mail.first { $0.id == item.id } ?? item }

    private var quick: [(String, String)] {
        var q: [(String, String)] = []
        if text.value.contains("[") { q.append(("Fill the gaps", "Fill every [gap] for me with sensible wording.")) }
        q += [("Shorter", "Make it shorter."), ("Warmer", "Make it a little warmer."), ("More formal", "Make it more formal."), ("Say no politely", "Turn it into a polite no.")]
        return q
    }

    private func rewrite(_ instruction: String) {
        let i = instruction.trimmingCharacters(in: .whitespaces)
        guard !i.isEmpty, !rewriting.value else { return }
        rewriting.value = true
        Task {
            let new = await planner.rewriteReply(item.id, draft: text.value, instruction: i)
            await MainActor.run {
                if let new { text.value = new; ask.value = "" }
                rewriting.value = false
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 11) {
                if !compact { SenderMark(name: item.from) }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(item.from).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(P.cream).lineLimit(1)
                        if live.urgent { Tag(text: "Urgent", tone: P.busy) }
                        if planner.mailAccounts.count > 1 { Tag(text: planner.label(item), tone: P.dust) }
                        Spacer(minLength: 8)
                        Text(mailWhen(item.received)).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(P.dim)
                    }
                    Text(item.subject).font(.system(size: 12.5)).foregroundStyle(P.dust).lineLimit(1)
                    if !live.why.isEmpty && !compact {
                        Text(live.why).font(.system(size: 13)).foregroundStyle(P.cream).padding(.top, 4).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if showOriginal.value && !item.snippet.isEmpty {
                Text(item.snippet).font(.system(size: 12.5)).foregroundStyle(P.dust).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) { Rectangle().fill(P.rule2).frame(width: 2) }
            }
            switch live.state {
            case .sent:
                StepList(steps: ["Sent \(live.handled.map { Day.time.string(from: $0) } ?? "")"])
            case .done, .dismissed:
                StepList(steps: [live.state == .done ? "Handled" : "Left it"])
            case .open:
                VStack(alignment: .leading, spacing: 0) {
                    Text("YOUR REPLY").font(.system(size: 10.5, weight: .semibold)).tracking(0.6).foregroundStyle(P.dim)
                        .padding(.horizontal, 12).padding(.top, 10)
                    TextEditor(text: $text.value)
                        .font(.system(size: 13)).foregroundStyle(P.cream)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: compact ? 80 : 96)
                        .padding(.horizontal, 8).padding(.bottom, 8).padding(.top, 2)
                }
                .background(RoundedRectangle(cornerRadius: P.r(9), style: .continuous).fill(P.ink2))
                .overlay(RoundedRectangle(cornerRadius: P.r(9), style: .continuous).strokeBorder(P.rule2))
                .opacity(rewriting.value ? 0.5 : 1)
                // Tell the agent what to change instead of editing it yourself.
                HStack(spacing: 8) {
                    Image(systemName: "sparkle").font(.system(size: 11, weight: .semibold)).foregroundStyle(P.lamp)
                    TextField("", text: $ask.value, prompt: Text("Tell \(planner.identity.displayName) what to change, e.g. \"say I'll send the testimonial on Friday\"").foregroundColor(P.dim))
                        .onSubmit { rewrite(ask.value) }
                        .textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(P.cream)
                    if rewriting.value { Spinner() }
                }
                .padding(.horizontal, 10).frame(height: 32)
                .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.ink2))
                .overlay(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).strokeBorder(P.lamp.opacity(0.3)))
                .disabled(rewriting.value)
                HStack(spacing: 6) {
                    ForEach(quick, id: \.0) { q in
                        Button { rewrite(q.1) } label: {
                            Text(q.0).font(.system(size: 11.5, weight: .medium)).foregroundStyle(P.dust)
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(Capsule().fill(P.ink2)).overlay(Capsule().strokeBorder(P.rule2))
                        }
                        .buttonStyle(.plain).disabled(rewriting.value)
                    }
                }
                HStack(spacing: 8) {
                    if sending.value { Spinner() } else {
                        PButton("Send", .primary) {
                            sending.value = true
                            planner.sendReply(item.id, text: text.value)
                        }
                        .disabled(text.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    PButton("Open in Mail") { planner.openReply(item.id, text: text.value) }
                    Spacer()
                    if !compact && !item.snippet.isEmpty {
                        PButton(showOriginal.value ? "Hide email" : "Show email", .quiet) { showOriginal.value.toggle() }
                    }
                    PButton("Not needed", .quiet) { planner.setMail(item.id) { $0.state = .dismissed; $0.handled = Date() } }
                }
                if live.why.hasPrefix("Didn't send") {
                    Text(live.why).font(.system(size: 12)).foregroundStyle(P.busy).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(compact ? 14 : 16)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink1))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(live.urgent && live.state == .open ? P.lamp.opacity(0.35) : P.rule))
        .onChange(of: live.why) { w in if w.hasPrefix("Didn't send") { sending.value = false } }
    }
}

struct Tag: View {
    var text: String
    var tone: Color
    var body: some View {
        Text(text).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(tone)
            .padding(.horizontal, 6).padding(.vertical, 1.5)
            .background(Capsule().fill(tone.opacity(0.14)))
    }
}

struct MailTodoRow: View {
    @ObservedObject var planner: Planner
    var item: MailItem

    var body: some View {
        HStack(spacing: 12) {
            Circle().strokeBorder(P.color(.todo), lineWidth: 1.5).frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(item.todo ?? item.subject).font(.system(size: 13, weight: .medium)).foregroundStyle(P.cream).lineLimit(1)
                    if item.urgent { Tag(text: "Today", tone: P.lamp) }
                }
                Text("\(planner.mailAccounts.count > 1 ? planner.label(item) + " · " : "")\(item.from) · \(item.subject)").font(.system(size: 12)).foregroundStyle(P.dust).lineLimit(1)
            }
            Spacer(minLength: 12)
            if let m = item.minutes { Text(Day.duration(m)).font(.system(size: 12).monospacedDigit()).foregroundStyle(P.dim) }
            if item.thingsID != nil {
                StatusDot(ok: true, text: "In Things")
            } else {
                PButton("Add to Things", .quiet) { planner.addToThings(item) }
            }
            RemoveButton(help: "Done") { planner.setMail(item.id) { $0.state = .done; $0.handled = Date() } }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

struct MailFYIRow: View {
    @ObservedObject var planner: Planner
    var item: MailItem

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.from).font(.system(size: 13, weight: .medium)).foregroundStyle(P.cream).lineLimit(1)
                Text(item.why.isEmpty ? item.subject : item.why).font(.system(size: 12)).foregroundStyle(P.dust).lineLimit(2)
            }
            Spacer(minLength: 12)
            Text(mailWhen(item.received)).font(.system(size: 11.5).monospacedDigit()).foregroundStyle(P.dim)
            if !item.messageID.isEmpty {
                Button { AppleMail.open(messageID: item.messageID) } label: {
                    Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .bold)).foregroundStyle(P.dim).frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Open in Mail")
            }
            RemoveButton(help: "Clear") { planner.setMail(item.id) { $0.state = .dismissed; $0.handled = Date() } }
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
    }
}

struct MailHandledRow: View {
    var item: MailItem
    var body: some View {
        HStack(spacing: 12) {
            Text(item.from).font(.system(size: 12.5, weight: .medium)).foregroundStyle(P.dust).lineLimit(1).frame(width: 160, alignment: .leading)
            Text(item.subject).font(.system(size: 12.5)).foregroundStyle(P.dim).lineLimit(1)
            Spacer(minLength: 12)
            Text(item.state == .sent ? "Sent" : item.state == .done ? "Handled" : "Left").font(.system(size: 12)).foregroundStyle(item.state == .sent ? P.free : P.dim)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}
