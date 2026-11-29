import SwiftUI

/// Several bots and you in one thread. @mention a bot to ask it; otherwise whoever has something to add answers.
struct GroupChat: View {
    @ObservedObject var harness: Harness
    var group: BotGroup
    @StateObject private var draft = Box("")

    private var events: [BotEvent] { harness.threads[group.id] ?? [] }
    private var members: [Bot] { group.members.compactMap { harness.bot($0) } }

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 52)
            HStack(spacing: 12) {
                Stack(bots: members, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(group.name).font(.system(size: 15, weight: .semibold)).foregroundStyle(P.cream).lineLimit(1)
                    Text(working ?? members.map(\.name).joined(separator: ", ")).font(.system(size: 12)).foregroundStyle(P.dim).lineLimit(1)
                }
                Spacer()
                if harness.groupWorking(group.id) { PButton("Stop", .quiet) { harness.stopGroup(group.id) } }
            }
            .padding(.horizontal, 28).padding(.bottom, 14)
            Rectangle().fill(P.rule).frame(height: 1)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if events.isEmpty {
                            Text("Ask the group something. @\(members.first?.name ?? "Name") asks one bot; without a mention, whoever has something useful answers.")
                                .font(.system(size: 13.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                        }
                        ForEach(events) { e in
                            if e.kind == .text, let b = e.bot.flatMap({ harness.bot($0) }) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(b.name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(Color(hex: b.color)).padding(.leading, 32)
                                    BotEventView(harness: harness, bot: b, event: e)
                                }
                            } else {
                                BotEventView(harness: harness, bot: e.bot.flatMap { harness.bot($0) } ?? members.first ?? Bot(name: "Bot"), event: e)
                            }
                        }
                        if let w = working {
                            HStack(spacing: 10) { Spinner(); Text(w).font(.system(size: 12.5)).foregroundStyle(P.dust) }
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .frame(maxWidth: 680, alignment: .leading)
                    .padding(.horizontal, 32).padding(.vertical, 24)
                    .frame(maxWidth: .infinity)
                }
                .onAppear { proxy.scrollTo("end", anchor: .bottom) }
                .onChange(of: events.count) { _ in withAnimation { proxy.scrollTo("end", anchor: .bottom) } }
            }
            composer.frame(maxWidth: 712).frame(maxWidth: .infinity)
        }
    }

    private var working: String? {
        let busy = members.filter { harness.isWorking($0.id) }.map(\.name)
        guard harness.groupWorking(group.id), !busy.isEmpty else { return nil }
        return "\(busy.joined(separator: " and ")) \(busy.count == 1 ? "is" : "are") thinking"
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                if draft.value.isEmpty { Text("Message the group, or @ a bot").font(.system(size: 13.5)).foregroundStyle(P.dim).allowsHitTesting(false) }
                ComposerField(text: draft, placeholder: "") { send() }
            }
            .frame(height: 44)
            HStack(spacing: 6) {
                ForEach(members) { b in
                    Button { draft.value += (draft.value.isEmpty || draft.value.hasSuffix(" ") ? "" : " ") + "@\(b.name) " } label: {
                        Text("@\(b.name)").font(.system(size: 11.5, weight: .medium)).foregroundStyle(Color(hex: b.color))
                            .padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(P.ink3))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold)).foregroundStyle(P.lampInk)
                        .frame(width: 28, height: 28).background(RoundedRectangle(cornerRadius: P.r(8)).fill(draft.value.isEmpty ? P.dim : P.lamp))
                }
                .buttonStyle(.plain).disabled(draft.value.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: P.r(12)).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(12)).strokeBorder(P.rule2))
        .padding(.horizontal, 14).padding(.bottom, 14)
    }

    private func send() { let t = draft.value; draft.value = ""; harness.sendGroup(t, to: group.id) }
}

/// Overlapping bot squares.
struct Stack: View {
    var bots: [Bot]
    var size: CGFloat = 20
    var body: some View {
        HStack(spacing: -size * 0.35) {
            ForEach(bots.prefix(4)) { b in BotAvatar(bot: b, size: size).overlay(RoundedRectangle(cornerRadius: size * 0.28, style: .continuous).strokeBorder(P.ink0, lineWidth: 2)) }
        }
    }
}

/// Who's in the group, its name, and deleting it.
struct GroupDetails: View {
    @ObservedObject var harness: Harness
    var group: BotGroup
    @StateObject private var confirm = Box(false)

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Color.clear.frame(height: 30)
                Text("GROUP").font(.system(size: 10.5, weight: .semibold)).tracking(0.7).foregroundStyle(P.dim)
                TextField("Name", text: Binding(get: { harness.group(group.id)?.name ?? "" }, set: { v in harness.updateGroup(group.id) { $0.name = v } }))
                    .textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(P.cream).padding(.horizontal, 8).frame(height: 26)
                    .background(RoundedRectangle(cornerRadius: P.r(6)).fill(P.ink2))
                Text("MEMBERS").font(.system(size: 10.5, weight: .semibold)).tracking(0.7).foregroundStyle(P.dim).padding(.top, 8)
                ForEach(harness.listed) { b in
                    let on = harness.group(group.id)?.members.contains(b.id) ?? false
                    HStack(spacing: 10) {
                        BotAvatar(bot: b, size: 22)
                        Text(b.name).font(.system(size: 13)).foregroundStyle(P.cream)
                        Spacer()
                        PSwitch(on: Binding(get: { on }, set: { v in harness.updateGroup(group.id) { g in if v { g.members.append(b.id) } else { g.members.removeAll { $0 == b.id } } } }))
                    }
                }
                Text("Each bot keeps its own memory here, and its own conversation for this group.").font(.system(size: 11.5)).foregroundStyle(P.dim).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                if confirm.value {
                    HStack { PButton("Cancel", .quiet) { confirm.value = false }; PButton("Delete group") { harness.deleteGroup(group.id) } }.padding(.top, 10)
                } else {
                    PButton("Delete group", .quiet) { confirm.value = true }.padding(.top, 10)
                }
            }
            .padding(.horizontal, 18)
        }
        .background(P.ink1)
    }
}
