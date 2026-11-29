import SwiftUI

/// Today in the menu bar dropdown: the block you're in, with its to-dos to tick off or start a timer
/// on, and what's next. `compact` while a timer runs: just the block's checklist.
struct AgendaCard: View {
    @ObservedObject var planner = Planner.shared
    @ObservedObject var model: AppModel
    var compact = false
    var now = Date()

    var body: some View {
        let cur = planner.current(now)
        let next = planner.upcoming(now)
        if compact {
            if let cur, cur.isFocusable, let items = cur.items, !items.isEmpty {
                VStack(alignment: .leading, spacing: Space.s) {
                    kicker("IN THIS BLOCK", "until \(Day.time.string(from: cur.end))")
                    checklist(cur, items, timers: false)
                }
                .padding(Space.m)
                .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(Theme.card))
            }
        } else if cur != nil || next != nil {
            VStack(alignment: .leading, spacing: Space.m) {
                if let cur {
                    VStack(alignment: .leading, spacing: Space.s) {
                        kicker("NOW", "until \(Day.time.string(from: cur.end))")
                        title(cur)
                        if let items = cur.items, !items.isEmpty { checklist(cur, items, timers: true) }
                        if cur.isFocusable && !model.isRunning {
                            startButton("Start timer · \(minutes(cur)) min") { planner.startBlock(cur) }
                        }
                    }
                }
                if cur != nil && next != nil { Rectangle().fill(Theme.line).frame(height: 1) }
                if let next {
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        Text("NEXT").font(Theme.rounded(9, .bold)).kerning(0.6).foregroundStyle(Theme.faint)
                        Text(Day.time.string(from: next.start)).font(Theme.rounded(11, .semibold).monospacedDigit()).foregroundStyle(Theme.muted)
                        Text(next.title).font(TypeScale.body).foregroundStyle(Theme.text).lineLimit(1)
                        Spacer(minLength: Space.s)
                        Text("in \(Day.duration(max(1, Int(ceil(next.start.timeIntervalSince(now) / 60)))))").font(TypeScale.meta).foregroundStyle(Theme.faint)
                        if cur == nil, next.isFocusable, !model.isRunning {
                            IconButton(symbol: "play.fill", tint: Theme.accent, size: 24, help: "Start early") { planner.startBlock(next) }
                        }
                    }
                }
            }
            .padding(Space.m)
            .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(Theme.card))
        }
    }

    private func kicker(_ label: String, _ detail: String) -> some View {
        HStack(spacing: Space.s) {
            Text(label).font(Theme.rounded(9, .bold)).kerning(0.6).foregroundStyle(Theme.faint)
            Text(detail).font(TypeScale.meta).foregroundStyle(Theme.muted)
            Spacer()
            Button { planner.onOpen?(false) } label: {
                Text("Today's plan").font(Theme.rounded(11, .semibold)).foregroundStyle(Theme.accent)
            }
            .buttonStyle(PressableStyle())
        }
    }

    private func title(_ b: PlanBlock) -> some View {
        HStack(spacing: Space.s) {
            RoundedRectangle(cornerRadius: P.r(2)).fill(P.color(b.kind)).frame(width: 3, height: 16)
            Text(b.title).font(TypeScale.bodyStrong).foregroundStyle(Theme.text).lineLimit(2)
            if let n = b.note, !n.isEmpty, !b.isFocusable { Text(n).font(TypeScale.meta).foregroundStyle(Theme.faint).lineLimit(1) }
        }
    }

    private func checklist(_ b: PlanBlock, _ items: [BlockItem], timers: Bool) -> some View {
        let nextID = b.nextItem?.thingsID
        return VStack(alignment: .leading, spacing: 2) {
            ForEach(items) { item in
                let done = item.done == true
                HStack(spacing: Space.s) {
                    Button { planner.tickItem(item, in: b) } label: {
                        Image(systemName: done ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 14)).foregroundStyle(done ? Theme.good : (item.thingsID == nextID ? Theme.accent : Theme.muted))
                    }
                    .buttonStyle(PressableStyle())
                    .help(done ? "Not done after all" : "Done: ticks it off in Things")
                    Text(item.title).font(item.thingsID == nextID ? TypeScale.bodyStrong : TypeScale.body)
                        .foregroundStyle(done ? Theme.faint : Theme.text).strikethrough(done, color: Theme.faint).lineLimit(1)
                    Spacer(minLength: Space.s)
                    Text(Day.duration(item.minutes)).font(TypeScale.meta).foregroundStyle(Theme.faint)
                    if timers && !done && !model.isRunning {
                        IconButton(symbol: "play.fill", tint: Theme.accent, size: 22, help: "Start a timer on this") { planner.startItem(item, in: b) }
                    }
                }
                .padding(.vertical, 3)
            }
        }
    }

    private func startButton(_ label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                Image(systemName: "play.fill").font(.system(size: 11, weight: .bold))
                Text(label).font(Theme.rounded(13, .bold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, Space.m).frame(height: 34)
            .background(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).fill(Theme.accent.opacity(0.14)))
        }
        .buttonStyle(PressableStyle(scale: 0.98))
    }

    private func minutes(_ b: PlanBlock) -> Int {
        let left = Int(b.end.timeIntervalSince(max(now, b.start)) / 60)
        return max(10, min(planner.settings.focusMinutes, left))
    }
}
