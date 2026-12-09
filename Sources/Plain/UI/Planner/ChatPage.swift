import SwiftUI

/// A focused conversation view; history stays in the workspace sidebar.
struct ChatPage: View {
    @ObservedObject var planner: Planner

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(P.cream).lineLimit(1)
                    if let working = planner.working {
                        Text("\(planner.identity.displayName) is \(working.prefix(1).lowercased() + working.dropFirst())…")
                            .font(.system(size: 11.5)).foregroundStyle(P.lamp).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                HeaderIcon(symbol: "square.and.pencil", help: "New chat") { planner.newChat() }
                    .disabled(planner.messages.isEmpty)
            }
            .padding(.horizontal, 24)
            .frame(height: 48)
            .background(P.ink0)
            Rectangle().fill(P.rule).frame(height: 1)
            WrenThread(planner: planner, wide: true)
        }
    }

    private var title: String {
        planner.chats.first { $0.id == planner.chatID }?.displayTitle ?? WrenChat.fallbackTitle(planner.messages)
    }
}

/// Every chat, grouped by when it last moved: search, new chat, rename, pin and delete.
struct ChatHistory: View {
    @ObservedObject var planner: Planner
    @StateObject private var query = Box("")
    @StateObject private var renaming = Box<String?>(nil)
    @StateObject private var renameText = Box("")
    @StateObject private var confirmDelete = Box<String?>(nil)

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 52)
            HStack {
                Text("Chats").font(.system(size: 14, weight: .semibold)).foregroundStyle(P.cream)
                Spacer()
                HeaderIcon(symbol: "square.and.pencil", help: "New chat") { planner.newChat() }
                    .disabled(planner.messages.isEmpty)
            }
            .padding(.leading, 18).padding(.trailing, 12)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium)).foregroundStyle(P.dim)
                TextField("Search chats", text: $query.value).textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(P.cream)
                if !query.value.isEmpty {
                    Button { query.value = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(P.dim) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.ink2))
            .overlay(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).strokeBorder(P.rule2))
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    let groups = grouped
                    if groups.isEmpty {
                        Text(query.value.isEmpty ? "No chats yet." : "No chats match.").font(.system(size: 12.5)).foregroundStyle(P.dim)
                            .padding(.horizontal, 12).padding(.top, 10)
                    }
                    ForEach(groups, id: \.0) { name, list in
                        Text(name).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(P.dim)
                            .padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 4)
                        ForEach(list) { c in row(c) }
                    }
                }
                .padding(.horizontal, 6).padding(.bottom, 16)
            }
        }
        .background(P.ink1)
    }

    private var grouped: [(String, [WrenChat])] {
        let q = query.value.trimmingCharacters(in: .whitespaces).lowercased()
        var list = planner.chats
        // The chat being written but not yet saved still shows, at the top.
        if !planner.chats.contains(where: { $0.id == planner.chatID }) { list.insert(WrenChat(id: planner.chatID), at: 0) }
        if !q.isEmpty { list = list.filter { $0.displayTitle.lowercased().contains(q) || $0.messages.contains { $0.text.lowercased().contains(q) } } }
        let pinned = list.filter(\.pinned)
        var out: [(String, [WrenChat])] = pinned.isEmpty ? [] : [("Pinned", pinned)]
        for c in list where !c.pinned {
            let g = c.messages.isEmpty ? "Today" : WrenChat.group(c)
            if let i = out.firstIndex(where: { $0.0 == g }) { out[i].1.append(c) } else { out.append((g, [c])) }
        }
        return out
    }

    @ViewBuilder private func row(_ c: WrenChat) -> some View {
        let on = c.id == planner.chatID
        if renaming.value == c.id {
            TextField("", text: $renameText.value, onCommit: { planner.renameChat(c.id, renameText.value); renaming.value = nil })
                .textFieldStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(P.cream)
                .padding(.horizontal, 10).frame(height: 34)
                .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.ink3))
                .overlay(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).strokeBorder(P.lamp.opacity(0.6)))
                .onExitCommand { renaming.value = nil }
        } else if confirmDelete.value == c.id {
            HStack(spacing: 8) {
                Text("Delete this chat?").font(.system(size: 12.5)).foregroundStyle(P.cream)
                Spacer()
                PButton("Cancel", .quiet) { confirmDelete.value = nil }
                PButton("Delete") { planner.deleteChat(c.id); confirmDelete.value = nil }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.busy.opacity(0.12)))
        } else {
            ChatRow(chat: c, on: on) { planner.openChat(c.id) }
                .onTapGesture(count: 2) { startRename(c) }
                .contextMenu {
                    Button("Rename") { startRename(c) }
                    Button(c.pinned ? "Unpin" : "Pin to top") { planner.pinChat(c.id) }
                    Divider()
                    Button("Delete chat") { confirmDelete.value = c.id }
                }
        }
    }

    private func startRename(_ c: WrenChat) {
        guard !c.messages.isEmpty else { return }
        renameText.value = c.displayTitle
        renaming.value = c.id
    }
}

struct ChatRow: View {
    var chat: WrenChat
    var on: Bool
    var open: () -> Void
    @StateObject private var hover = Box(false)

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if chat.pinned { Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(P.lamp) }
                    Text(chat.messages.isEmpty ? "New chat" : chat.displayTitle).font(.system(size: 13, weight: on ? .semibold : .medium))
                        .foregroundStyle(on ? P.cream : P.cream.opacity(0.9)).lineLimit(1)
                    Spacer(minLength: 6)
                    if !chat.messages.isEmpty { Text(when).font(.system(size: 11).monospacedDigit()).foregroundStyle(P.dim) }
                }
                if !chat.preview.isEmpty {
                    Text(chat.preview).font(.system(size: 12)).foregroundStyle(P.dim).lineLimit(1)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(on ? P.ink3 : hover.value ? P.ink2 : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover.value = $0 }
    }

    private var when: String {
        let cal = Calendar.current
        let f = DateFormatter()
        if cal.isDateInToday(chat.updatedAt) { return Day.time.string(from: chat.updatedAt) }
        if let d = cal.dateComponents([.day], from: chat.updatedAt, to: Date()).day, d < 7 { f.setLocalizedDateFormatFromTemplate("EEE") }
        else { f.setLocalizedDateFormatFromTemplate("d MMM") }
        return f.string(from: chat.updatedAt)
    }
}
