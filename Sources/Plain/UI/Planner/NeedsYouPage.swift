import SwiftUI

/// Unified human-in-the-loop gate:
/// 1. Approvals: Tier-2 external sends (SHA-256 verified), Tier-3 Touch ID payments, captured schedule changes,
///    and delegated Things 4 runs awaiting approval.
/// 2. Open Loops: What you owe others vs. what you're waiting on (with >48h stale highlights).
/// 3. Undo & Audit: Reversible action ledger with 1-click Undo via `SafetyGate.undo`.
struct NeedsYouPage: View {
    @ObservedObject var planner: Planner
    var openChat: (String) -> Void

    enum Tab: String, CaseIterable {
        case approvals = "Approvals"
        case loops = "Open Loops"
        case audit = "Undo & Audit"
    }

    @StateObject private var tab = Box<Tab>(.approvals)
    @StateObject private var approvals = Box<[PlainDB.PendingApproval]>([])
    @StateObject private var settled = Box<[PlainDB.PendingApproval]>([])
    @StateObject private var captures = Box<[PlanCapture.Item]>([])
    @StateObject private var delegatedWaiting = Box<[ThingsDelegation.Run]>([])
    @StateObject private var doneMatches = Box<[TaskReconciler.Match]>([])
    @StateObject private var loops = Box<[PlainDB.OpenLoop]>([])
    @StateObject private var actions = Box<[PlainDB.ActionRecord]>([])

    @StateObject private var busyID = Box<String?>(nil)
    @StateObject private var banner = Box<(text: String, isError: Bool)?>(nil)

    // Inline quick-add loop
    @StateObject private var newLoopTitle = Box("")
    @StateObject private var newLoopPerson = Box("")
    @StateObject private var newLoopKind = Box<PlainDB.OpenLoop.Kind>(.owedByMe)

    /// Total actionable badge count for the sidebar.
    static func badgeCount() -> Int {
        let pendingApprovals = PlainDB.shared.listApprovals(status: .pending, limit: 50).count
        let pendingCaptures = PlanCapture.load().filter(\.isPending).count
        let awaitingDelegated = ThingsDelegation.load().filter { $0.state == .awaitingApproval }.count
        return pendingApprovals + pendingCaptures + awaitingDelegated
    }

    /// `badgeCount()` worked out at most every 30 seconds (or again after the page reloads), so the
    /// sidebar doesn't query SQLite and read two files every time it draws.
    @MainActor static func cachedBadgeCount(now: Date = Date()) -> Int {
        if let c = badgeCache, now.timeIntervalSince(c.at) < 30, now >= c.at { return c.count }
        let n = badgeCount()
        badgeCache = (n, now)
        return n
    }
    @MainActor private static var badgeCache: (count: Int, at: Date)?

    var body: some View {
        let approvalTotal = approvals.value.count + captures.value.count + delegatedWaiting.value.count + doneMatches.value.count
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 14)
            header(approvalTotal: approvalTotal)
                .padding(.horizontal, 32)
                .padding(.bottom, 16)
            Rectangle().fill(P.rule).frame(height: 1)

            if let b = banner.value {
                HStack(spacing: 10) {
                    Image(systemName: b.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(b.isError ? P.busy : P.free)
                    Text(b.text)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(P.cream)
                        .lineLimit(2)
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    Button { banner.value = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(P.dim)
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background((b.isError ? P.busy : P.free).opacity(0.12))
                .overlay(alignment: .bottom) { Rectangle().fill(P.rule).frame(height: 1) }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    switch tab.value {
                    case .approvals: approvalsBody
                    case .loops: loopsBody
                    case .audit: auditBody
                    }
                }
                .padding(.horizontal, 32)
                .padding(.vertical, 24)
                .frame(maxWidth: 880, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.never)
        }
        .onAppear { reload() }
    }

    // MARK: - Header

    private func header(approvalTotal: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("Needs You").font(.system(size: 26, weight: .bold)).tracking(-0.4).foregroundStyle(P.cream)
            Text("Approvals, Touch ID & 1-click Undo").font(.system(size: 14)).foregroundStyle(P.dust).lineLimit(1)
            Spacer(minLength: 10)
            HStack(spacing: 0) {
                tabButton(.approvals, badge: approvalTotal)
                tabButton(.loops, badge: loops.value.count)
                tabButton(.audit, badge: 0)
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.ink2))
            PButton("Refresh", .quiet) { reload() }
        }
    }

    private func tabButton(_ t: Tab, badge: Int) -> some View {
        let on = tab.value == t
        return Button { withAnimation(.snappy(duration: 0.2)) { tab.value = t } } label: {
            HStack(spacing: 5) {
                Text(t.rawValue)
                    .font(.system(size: 12.5, weight: on ? .semibold : .regular))
                    .foregroundStyle(on ? P.cream : P.dim)
                if badge > 0 {
                    Text("\(badge)")
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(on ? P.lampInk : P.dust)
                        .padding(.horizontal, 5).frame(height: 16)
                        .background(Capsule().fill(on ? P.lamp : P.ink3))
                }
            }
            .padding(.horizontal, 11).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: P.r(6), style: .continuous).fill(on ? P.ink3 : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Approvals Tab

    private var approvalsBody: some View {
        VStack(alignment: .leading, spacing: 22) {
            // 1. Cryptographically staged Tier 2 / Tier 3 approvals
            if approvals.value.isEmpty && captures.value.isEmpty && delegatedWaiting.value.isEmpty && doneMatches.value.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.shield").font(.system(size: 30)).foregroundStyle(P.free)
                    Text("All clear — nothing waiting on your approval")
                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(P.cream)
                    Text("Outbound emails, WhatsApp & Teams sends, Touch ID payments, and captured schedule changes land here before anything leaves your Mac.")
                        .font(.system(size: 13)).foregroundStyle(P.dust).multilineTextAlignment(.center).frame(maxWidth: 440)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 44)
            }

            if !approvals.value.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel("Staged Sends & Payments", count: "\(approvals.value.count)")
                    ForEach(approvals.value) { item in
                        approvalCard(item)
                    }
                }
            }

            if !captures.value.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel("Captured From Chats & Mail", count: "\(captures.value.count)")
                    ForEach(captures.value) { cap in
                        captureCard(cap)
                    }
                }
            }

            if !delegatedWaiting.value.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel("Delegated Tasks Waiting On You", count: "\(delegatedWaiting.value.count)")
                    ForEach(delegatedWaiting.value) { run in
                        delegatedCard(run)
                    }
                }
            }

            if !doneMatches.value.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel("Detected Done Across Your Mac & Agents", count: "\(doneMatches.value.count)")
                    ForEach(doneMatches.value) { m in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "checkmark.seal.fill").font(.system(size: 13)).foregroundStyle(m.confidence == .verifiedDone ? P.free : P.lamp).padding(.top, 2)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(m.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(P.cream).lineLimit(2)
                                Text(m.reason).font(.system(size: 12)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                            PButton("Not done", .quiet) {
                                TaskReconciler.dismiss(todoID: m.todoID)
                                doneMatches.value.removeAll { $0.todoID == m.todoID }
                            }
                            PButton("Tick off", .primary) {
                                doneMatches.value.removeAll { $0.todoID == m.todoID }
                                Task {
                                    _ = try? await planner.things.complete(m.todoID)
                                    _ = await planner.refreshTodos()
                                    await MainActor.run { banner.value = ("Ticked off \"\(m.title)\" in Things 4.", false) }
                                }
                            }
                        }
                        .padding(14)
                        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
                        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.free.opacity(0.32)))
                    }
                }
            }

            if !settled.value.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel("Recent Receipts", count: "\(settled.value.count)")
                    VStack(spacing: 0) {
                        ForEach(Array(settled.value.prefix(12).enumerated()), id: \.element.id) { i, item in
                            HStack(alignment: .top, spacing: 10) {
                                statusPill(item.status)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title).font(.system(size: 13, weight: .medium)).foregroundStyle(P.cream).lineLimit(1)
                                    if let r = item.receipt, !r.isEmpty {
                                        Text(r).font(.system(size: 11.5)).foregroundStyle(P.dust).lineLimit(2)
                                    }
                                }
                                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                                if let d = item.decidedAt {
                                    Text(Day.hhmm(d)).font(.system(size: 11).monospacedDigit()).foregroundStyle(P.dim)
                                }
                            }
                            .padding(.vertical, 10)
                            if i < min(settled.value.count, 12) - 1 { Rectangle().fill(P.rule).frame(height: 1) }
                        }
                    }
                    .padding(.horizontal, 14)
                    .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
                    .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
                }
            }
        }
    }

    private func approvalCard(_ a: PlainDB.PendingApproval) -> some View {
        let isPayment = a.tier >= SafetyGate.Tier.financial.rawValue
        let fields = parsedPayload(a.payloadJSON)
        let busy = busyID.value == a.id
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isPayment ? "touchid" : "paperplane.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isPayment ? P.busy : P.lamp)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill((isPayment ? P.busy : P.lamp).opacity(0.15)))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(a.title)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundStyle(P.cream)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        Text(isPayment ? "Tier 3 · Touch ID" : "Tier 2 · \(a.kind)")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(isPayment ? P.busy : P.lamp)
                            .padding(.horizontal, 7).frame(height: 19)
                            .background(Capsule().fill((isPayment ? P.busy : P.lamp).opacity(0.14)))
                    }
                    Text(a.summary)
                        .font(.system(size: 12.5))
                        .foregroundStyle(P.dust)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if !fields.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(fields, id: \.0) { k, v in
                        HStack(alignment: .top, spacing: 8) {
                            Text(k).font(.system(size: 11, weight: .medium).monospaced()).foregroundStyle(P.dim)
                                .frame(width: 88, alignment: .leading)
                            Text(v).font(.system(size: 12)).foregroundStyle(P.cream)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).fill(P.ink0))
                .overlay(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).strokeBorder(P.rule))
            }

            HStack(spacing: 10) {
                Text("sha256 \(a.payloadHash.prefix(12))")
                    .font(.system(size: 10.5).monospaced())
                    .foregroundStyle(P.dim)
                Text("· expires \(Day.hhmm(a.expiresAt))")
                    .font(.system(size: 11))
                    .foregroundStyle(P.dim)
                Spacer()
                PButton("Decline", .quiet) {
                    _ = SafetyGate.decline(id: a.id)
                    banner.value = ("Declined \(a.title).", false)
                    reload()
                }
                .disabled(busy)
                PButton(busy ? "Verifying…" : (isPayment ? "Approve with Touch ID" : "Approve & Execute"), .primary) {
                    approve(a)
                }
                .disabled(busy)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder((isPayment ? P.busy : P.lamp).opacity(0.35)))
    }

    private func captureCard(_ c: PlanCapture.Item) -> some View {
        let busy = busyID.value == c.id
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(c.kind.rawValue.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(P.lamp)
                    .padding(.horizontal, 6).frame(height: 18)
                    .background(Capsule().fill(P.lamp.opacity(0.14)))
                Text(c.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(P.cream).lineLimit(2)
                Spacer()
                Text("\(c.app) · \(c.from)").font(.system(size: 11)).foregroundStyle(P.dim).lineLimit(1)
            }
            if !c.quote.isEmpty {
                Text("\"\(c.quote)\"").font(.system(size: 12)).foregroundStyle(P.dust).lineLimit(3)
            }
            HStack(spacing: 8) {
                if let d = c.day { Text("Day: \(d)").font(.system(size: 11.5)).foregroundStyle(P.dust) }
                if let t = c.time { Text("Time: \(t)").font(.system(size: 11.5)).foregroundStyle(P.dust) }
                Spacer()
                PButton("Dismiss", .quiet) {
                    let res = planner.dismissCapture(c.id)
                    banner.value = (res.text, !res.ok)
                    reload()
                }.disabled(busy)
                PButton("Add to plan", .primary) {
                    busyID.value = c.id
                    Task {
                        let res = await planner.acceptCapture(c.id)
                        await MainActor.run {
                            busyID.value = nil
                            banner.value = (res.text, !res.ok)
                            reload()
                        }
                    }
                }.disabled(busy)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
    }

    private func delegatedCard(_ run: ThingsDelegation.Run) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").font(.system(size: 12)).foregroundStyle(P.lamp)
                Text(run.title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(P.cream).lineLimit(2)
                Spacer()
                Text("Awaiting approval").font(.system(size: 11, weight: .medium)).foregroundStyle(P.lamp)
            }
            if !run.summary.isEmpty {
                Text(run.summary).font(.system(size: 12.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
    }

    // MARK: - Open Loops Tab

    private var loopsBody: some View {
        let owed = loops.value.filter { $0.kind == .owedByMe || $0.kind == .project || $0.kind == .followUp }
        let waiting = loops.value.filter { $0.kind == .waitingOnThem }
        let staleIDs = Set(HybridCapture.staleWaitingLoops().map(\.id))

        return VStack(alignment: .leading, spacing: 20) {
            // Quick-add bar
            HStack(spacing: 8) {
                Picker("", selection: $newLoopKind.value) {
                    Text("I owe").tag(PlainDB.OpenLoop.Kind.owedByMe)
                    Text("Waiting").tag(PlainDB.OpenLoop.Kind.waitingOnThem)
                }
                .pickerStyle(.segmented)
                .frame(width: 145)
                TextField("", text: $newLoopTitle.value, prompt: Text("What commitment should Plain watch?").foregroundColor(P.dim))
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(P.cream)
                    .onSubmit { addLoop() }
                TextField("", text: $newLoopPerson.value, prompt: Text("Person (optional)").foregroundColor(P.dim))
                    .textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(P.cream)
                    .frame(width: 130)
                    .padding(.horizontal, 8).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: P.r(6)).fill(P.ink0))
                PButton("Track", .primary) { addLoop() }
                    .disabled(newLoopTitle.value.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.horizontal, 12).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
            .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule2))

            if loops.value.isEmpty {
                Text("No open loops right now. Commitments you make or wait on will appear here automatically.")
                    .font(.system(size: 13)).foregroundStyle(P.dust).padding(.top, 12)
            }

            if !owed.isEmpty {
                loopSection("Owed by you", items: owed, staleIDs: staleIDs, tint: P.lamp)
            }
            if !waiting.isEmpty {
                loopSection("Waiting on them", items: waiting, staleIDs: staleIDs, tint: Color(hex: 0x60A5FA))
            }
        }
    }

    private func loopSection(_ title: String, items: [PlainDB.OpenLoop], staleIDs: Set<String>, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(title, count: "\(items.count)")
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, loop in
                    let stale = staleIDs.contains(loop.id)
                    HStack(alignment: .top, spacing: 10) {
                        Circle().fill(stale ? P.busy : tint).frame(width: 7, height: 7).padding(.top, 5)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(loop.title).font(.system(size: 13.5, weight: .medium)).foregroundStyle(P.cream)
                                    .fixedSize(horizontal: false, vertical: true)
                                if stale {
                                    Text(">48h stale")
                                        .font(.system(size: 10, weight: .semibold)).foregroundStyle(P.busy)
                                        .padding(.horizontal, 6).frame(height: 17)
                                        .background(Capsule().fill(P.busy.opacity(0.14)))
                                }
                            }
                            HStack(spacing: 8) {
                                if let who = loop.person, !who.isEmpty { Text(who).font(.system(size: 11.5)).foregroundStyle(P.dust) }
                                if let due = loop.dueAt { Text("Due \(Day.dayLabel(due))").font(.system(size: 11.5)).foregroundStyle(due < Date() ? P.busy : P.dim) }
                                Text("via \(loop.source)").font(.system(size: 11)).foregroundStyle(P.dim)
                            }
                        }
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        PButton("Follow up", .quiet) {
                            let who = loop.person.map { " with \($0)" } ?? ""
                            openChat("Help me close this open loop\(who): \"\(loop.title)\". Draft any follow-up for my approval.")
                        }
                        PButton("Done", .normal) {
                            _ = PlainDB.shared.setLoopStatus(id: loop.id, status: .done)
                            reload()
                        }
                    }
                    .padding(.vertical, 11)
                    if i < items.count - 1 { Rectangle().fill(P.rule).frame(height: 1) }
                }
            }
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
            .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
        }
    }

    // MARK: - Undo & Audit Tab

    private var auditBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel("Action Journal", count: "\(actions.value.count)")
            if actions.value.isEmpty {
                Text("Every reversible write, send, or payment Plain executes is recorded here with 1-click Undo.")
                    .font(.system(size: 13)).foregroundStyle(P.dust).padding(.top, 8)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(actions.value.enumerated()), id: \.element.id) { i, rec in
                        let canUndo = rec.status == .committed && rec.inverseTool != nil
                        let busy = busyID.value == rec.id
                        HStack(alignment: .center, spacing: 10) {
                            Text("T\(rec.tier)")
                                .font(.system(size: 10.5, weight: .bold).monospaced())
                                .foregroundStyle(rec.tier >= 3 ? P.busy : rec.tier == 2 ? P.lamp : P.dust)
                                .frame(width: 26, height: 22)
                                .background(RoundedRectangle(cornerRadius: P.r(5)).fill(P.ink3))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rec.summary)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(rec.status == .undone ? P.dim : P.cream)
                                    .strikethrough(rec.status == .undone)
                                    .lineLimit(2)
                                HStack(spacing: 8) {
                                    Text(rec.tool).font(.system(size: 11).monospaced()).foregroundStyle(P.dim)
                                    Text(Day.dayLabel(rec.createdAt) + " " + Day.hhmm(rec.createdAt))
                                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(P.dim)
                                    Text(rec.status.rawValue).font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(rec.status == .committed ? P.free : rec.status == .undone ? P.dust : P.busy)
                                }
                            }
                            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                            if canUndo {
                                PButton(busy ? "Undoing…" : "Undo", .normal) {
                                    undo(rec)
                                }.disabled(busy)
                            }
                        }
                        .padding(.vertical, 10)
                        if i < actions.value.count - 1 { Rectangle().fill(P.rule).frame(height: 1) }
                    }
                }
                .padding(.horizontal, 14)
                .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
                .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
            }
        }
    }

    // MARK: - Actions

    private func reload() {
        Self.badgeCache = nil
        let allApprovals = PlainDB.shared.listApprovals(status: nil, limit: 50)
        approvals.value = allApprovals.filter { $0.status == .pending }
        settled.value = allApprovals.filter { $0.status != .pending }
        captures.value = PlanCapture.load().filter(\.isPending)
        delegatedWaiting.value = ThingsDelegation.load().filter { $0.state == .awaitingApproval }
        loops.value = PlainDB.shared.listLoops(status: .open, limit: 100)
        actions.value = PlainDB.shared.recentActions(limit: 40)
        let openTodos = planner.todos
        Task.detached {
            let found = TaskReconciler.scan(openTodos, days: 5).filter { $0.confidence >= .likelyDone }
            await MainActor.run { doneMatches.value = found }
        }
    }

    private func approve(_ a: PlainDB.PendingApproval) {
        busyID.value = a.id
        Task {
            let outcome = await SafetyGate.executeFromUI(id: a.id, planner: planner)
            await MainActor.run {
                busyID.value = nil
                switch outcome {
                case .executed(let receipt):
                    banner.value = (receipt, false)
                case .held(_, let msg):
                    banner.value = (msg, false)
                case .refused(let why):
                    banner.value = (why, true)
                }
                reload()
            }
        }
    }

    private func undo(_ rec: PlainDB.ActionRecord) {
        busyID.value = rec.id
        Task {
            let res = await SafetyGate.undo(actionID: rec.id, planner: planner)
            await MainActor.run {
                busyID.value = nil
                banner.value = (res.text, !res.ok)
                reload()
            }
        }
    }

    private func addLoop() {
        let title = newLoopTitle.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let who = newLoopPerson.value.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date()
        let loop = PlainDB.OpenLoop(
            id: "loop-" + UUID().uuidString.prefix(8).lowercased(),
            kind: newLoopKind.value,
            title: title,
            person: who.isEmpty ? nil : who,
            source: "needs-you",
            sourceRef: nil,
            dueAt: nil,
            lastTouched: now,
            status: .open,
            notes: "",
            createdAt: now
        )
        if PlainDB.shared.upsertLoop(loop) != nil {
            newLoopTitle.value = ""
            newLoopPerson.value = ""
            reload()
        } else {
            banner.value = ("Not saved: matches your private-topics guard.", true)
        }
    }

    private func parsedPayload(_ json: String) -> [(String, String)] {
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] else { return [] }
        return obj.keys.sorted().compactMap { k in
            let v = String(describing: obj[k] ?? "")
            guard !v.isEmpty else { return nil }
            return (k, String(v.prefix(240)))
        }
    }

    private func statusPill(_ s: PlainDB.PendingApproval.Status) -> some View {
        let color: Color = s == .executed ? P.free : s == .declined ? P.busy : P.dim
        return Text(s.rawValue)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7).frame(height: 19)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}
