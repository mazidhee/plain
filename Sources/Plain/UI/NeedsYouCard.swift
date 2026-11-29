import SwiftUI

/// "Needs you" in the menu bar dropdown: questions from Wren's helpers, replies drafted and waiting, and a
/// plan change to look at, each answered right here.
struct NeedsYouCard: View {
    @ObservedObject var planner = Planner.shared
    @ObservedObject var harness = Harness.shared
    @StateObject private var toast = Box<String?>(nil)

    private struct Row: Identifiable { var id: String; var who: String; var title: String; var detail: String; var actions: [(String, Bool, () -> Void)] }

    private var rows: [Row] {
        var out: [Row] = []
        for (b, e) in harness.openRequests {
            let rid = e.request ?? ""
            out.append(Row(id: rid, who: b.id == Harness.handsID ? planner.identity.displayName : b.name, title: "wants to \(e.text)",
                           detail: e.detail ?? e.reason ?? "",
                           actions: [("Allow", true, { harness.decide(rid, allow: true); say("Allowed") }), ("No", false, { harness.decide(rid, allow: false); say("Said no") })]))
        }
        for m in planner.mailToAnswer.prefix(3) where m.draft != nil {
            out.append(Row(id: "mail-" + m.id, who: m.from, title: "reply drafted", detail: m.draft?.replacingOccurrences(of: "\n", with: " ") ?? "",
                           actions: [("Send", true, { planner.sendReply(m.id, text: m.draft ?? ""); say("Sending to \(m.from)") }),
                                     ("Open", false, { planner.pageRequest?(.mail); open("plain://mail") })]))
        }
        if planner.pending != nil {
            out.append(Row(id: "pending", who: planner.identity.displayName, title: "drafted a change to today", detail: "Dashed blocks on the Day page",
                           actions: [("Apply", true, { planner.applyPending(); say("On your calendar") }), ("Look", false, { open("plain://plan") })]))
        }
        return out
    }

    var body: some View {
        let list = rows
        if !list.isEmpty || toast.value != nil {
            VStack(alignment: .leading, spacing: Space.s) {
                HStack {
                    Text("NEEDS YOU").font(Theme.rounded(9, .bold)).kerning(0.6).foregroundStyle(Theme.accent)
                    Text("\(list.count)").font(Theme.rounded(9, .bold)).foregroundStyle(Theme.faint)
                    Spacer()
                    if let t = toast.value { Text(t).font(Theme.rounded(11, .semibold)).foregroundStyle(Theme.good) }
                }
                ForEach(list.prefix(4)) { r in
                    HStack(spacing: Space.s) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(r.who) \(r.title)").font(Theme.rounded(12, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                            if !r.detail.isEmpty { Text(r.detail).font(Theme.rounded(11)).foregroundStyle(Theme.muted).lineLimit(1) }
                        }
                        Spacer(minLength: 4)
                        ForEach(Array(r.actions.enumerated()), id: \.offset) { _, a in
                            Button(action: a.2) {
                                Text(a.0).font(Theme.rounded(11.5, .semibold)).foregroundStyle(a.1 ? Theme.onAccent : Theme.text)
                                    .padding(.horizontal, 9).frame(height: 24)
                                    .background(RoundedRectangle(cornerRadius: P.r(7), style: .continuous).fill(a.1 ? Theme.accent : Theme.cardHi))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if list.count > 4 { Text("and \(list.count - 4) more in Plain").font(Theme.rounded(11)).foregroundStyle(Theme.faint) }
            }
            .padding(Space.m)
            .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Theme.accent.opacity(list.isEmpty ? 0 : 0.35)))
        }
    }

    private func say(_ t: String) {
        withAnimation { toast.value = t }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { withAnimation { toast.value = nil } }
    }

    private func open(_ s: String) { if let u = URL(string: s) { NSWorkspace.shared.open(u) } }
}

/// In the evening: tonight's bedtime, and "Not tonight" for a night with work to do.
struct BedtimeRow: View {
    @ObservedObject var bedtime: Bedtime

    var body: some View {
        let now = Date()
        if let bed = bedtime.tonight, Calendar.current.component(.hour, from: now) >= 17 || bedtime.stage != .off || bedtime.skippedTonight {
            HStack(spacing: Space.s) {
                Image(systemName: bedtime.skippedTonight ? "moon.zzz" : "moon.fill").font(.system(size: 11)).foregroundStyle(Theme.muted)
                Text(bedtime.skippedTonight ? "Bedtime mode is off tonight" : "Bedtime at \(Day.time.string(from: bed))")
                    .font(Theme.rounded(12, .semibold)).foregroundStyle(Theme.text)
                Spacer()
                Button(bedtime.skippedTonight ? "Turn back on" : "Not tonight") {
                    bedtime.skippedTonight ? bedtime.resumeTonight() : bedtime.skipTonight()
                }
                .buttonStyle(.plain).font(Theme.rounded(11.5, .semibold)).foregroundStyle(Theme.accent)
                .help(bedtime.skippedTonight ? "Dim and grey the screens at bedtime again" : "No dimming or grey screens until the morning")
            }
            .padding(.horizontal, Space.m).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(Theme.card))
        }
    }
}
