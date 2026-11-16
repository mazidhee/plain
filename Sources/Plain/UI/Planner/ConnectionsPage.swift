import EventKit
import SwiftUI

enum SettingsTab: String, CaseIterable {
    case calendars, you, planning
    var title: String {
        switch self {
        case .calendars: return "Calendars and apps"
        case .you: return "You"
        case .planning: return "Planning"
        }
    }
}

/// Settings, in three tabs: where Wren reads from and writes to, the shape of your life, and how
/// Wren plans and talks to you.
struct ConnectionsPage: View {
    @ObservedObject var planner: Planner
    @ObservedObject var settings: PlannerSettings
    @StateObject private var tab = Box(ConnectionsPage.startTab)
    @StateObject private var showDirect = Box(false)
    @StateObject private var showCalendars = Box(false)
    @StateObject private var showOutlookSetup = Box(false)
    @StateObject private var showGoogleSetup = Box(false)
    /// The tab a snapshot opens on.
    static var startTab = SettingsTab.calendars

    init(planner: Planner) {
        self.planner = planner
        settings = planner.settings
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 52)
            VStack(alignment: .leading, spacing: 6) {
                Text("Settings").font(.system(size: 26, weight: .semibold)).foregroundStyle(P.cream).tracking(-0.3)
                Text("Wren reads these to plan your day, and writes to your calendar only after you approve a plan.")
                    .foregroundStyle(P.dust)
            }
            .padding(.horizontal, 28)
            tabs.padding(.top, 20).padding(.horizontal, 28)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch tab.value {
                    case .calendars: calendarsTab
                    case .you: YouSection(planner: planner)
                    case .planning: planningTab
                    }
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.top, 24)
                .padding(.bottom, 40)
            }
        }
    }

    private var tabs: some View {
        HStack(spacing: 24) {
            ForEach(SettingsTab.allCases, id: \.self) { t in
                let on = tab.value == t
                Button { tab.value = t } label: {
                    VStack(spacing: 9) {
                        Text(t.title).font(.system(size: 13, weight: on ? .semibold : .medium)).foregroundStyle(on ? P.cream : P.dust)
                        Capsule().fill(on ? P.lamp : .clear).frame(height: 2)
                    }
                    .fixedSize()
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .overlay(alignment: .bottom) { Rectangle().fill(P.rule).frame(height: 1) }
    }

    // MARK: Calendars and apps

    @ViewBuilder private var calendarsTab: some View {
        if let p = planner.problem {
            Notice(text: p, tone: P.busy).padding(.bottom, 18)
        }
        SCard(title: "Calendars", footer: macFooter) {
            macRow
            if planner.mac.isConnected {
                SDivider()
                SRow(title: "Wren adds blocks to", detail: "Approved plans, classes from a timetable, and skipped classes marked free.") { writePicker }
                SDivider()
                SRow(title: "Plans around", detail: readSummary) {
                    PButton(showCalendars.value ? "Done" : "Choose", .quiet) { withAnimation(.easeOut(duration: 0.15)) { showCalendars.value.toggle() } }
                }
                if showCalendars.value { calendarList }
            }
            SDivider()
            SRow(icon: .init(text: "T", bg: 0x5B5FC7), title: "Teams status", detail: teamsDetail) {
                StatusDot(ok: teamsOK, text: teamsOK ? "Follows your plan" : "Not yet")
            }
        }

        SCard(title: "Apps") {
            SRow(icon: .init(text: "✓", bg: 0x2F6FD8), title: "Things 4",
                 detail: planner.thingsOK ? "\(planner.todos.count) open to-dos. Wren gives them times and sorts them into your blocks." : "Open Things 4 so Wren can read your to-dos.") {
                StatusDot(ok: planner.thingsOK, text: planner.thingsOK ? "Connected" : "Not running")
            }
            SDivider()
            SRow(icon: .init(text: "T", bg: 0x1E3A5F), title: "Tide", detail: "Study time and history, so study blocks fit how you actually study.") {
                StatusDot(ok: planner.tideOK, text: planner.tideOK ? "Connected" : "Not running")
            }
            SDivider()
            SRow(icon: .init(text: "✳", bg: 0x7A4E2D), title: "Claude",
                 detail: planner.claudeProblem ?? "Wren thinks with Claude through your Claude Code login. No API key.") {
                StatusDot(ok: planner.claudeProblem == nil, text: planner.claudeProblem == nil ? "Signed in" : "Needs attention")
            }
        }

        SCard(title: "Sign in directly", footer: "Only needed when a calendar isn't in the Calendar app or stops updating there. Each takes a few minutes in Microsoft's or Google's developer console.") {
            SRow(title: "Outlook or Google, without the Calendar app", detail: directSummary) {
                PButton(showDirect.value || directOn ? "Hide" : "Show", .quiet) { withAnimation(.easeOut(duration: 0.15)) { showDirect.value.toggle() } }
            }
            if showDirect.value || directOn {
                SDivider()
                outlookRow
                SDivider()
                googleRow
            }
        }
    }

    private var directOn: Bool { planner.outlook.isConnected || planner.google.isConnected || planner.connecting == .outlook || planner.connecting == .google }

    private var directSummary: String {
        let on = [planner.outlook.isConnected ? "Outlook" : nil, planner.google.isConnected ? "Google" : nil].compactMap { $0 }
        return on.isEmpty ? "Signs in to the account itself instead of reading it through this Mac." : "\(on.joined(separator: " and ")) signed in."
    }

    private var macRow: some View {
        let mac = planner.mac
        let accounts = mac.byAccount.map(\.account)
        return SRow(icon: .init(symbol: "calendar", bg: 0xE5534B), title: "Calendars on this Mac",
                    detail: mac.isConnected
                        ? (accounts.isEmpty ? "No accounts in the Calendar app yet." : "From " + Self.list(accounts) + ".")
                        : mac.refused ? "Calendar access is off for Plain. Turn it on in Privacy and Security."
                        : "Your work Outlook, Google and iCloud calendars, as the Calendar app has them. One permission, nothing to set up.") {
            if mac.isConnected {
                StatusDot(ok: true, text: "Connected")
                PButton("Turn off", .quiet) { planner.disconnect(.mac) }
            } else if planner.connecting == .mac {
                Spinner()
            } else {
                PButton(mac.refused ? "Open Privacy settings" : "Use my calendars", .primary) { planner.connectMac() }
            }
        }
    }

    private var macFooter: String? {
        guard planner.mac.isConnected else {
            return "Add accounts in System Settings, Internet Accounts, and they show up here, the same way Things 4 sees your calendars."
        }
        if !planner.mac.calendars.contains(where: { $0.source?.sourceType == .exchange }) {
            return "Don't see your work calendar? Add your work Microsoft account in System Settings, Internet Accounts."
        }
        return "Microsoft is moving the Mac's Calendar off its older connection to work accounts. If your work events stop updating, sign in to Outlook directly below."
    }

    private var writePicker: some View {
        let mac = planner.mac
        let current = mac.writeCalendar
        return Menu {
            ForEach(mac.byAccount, id: \.account) { group in
                let writable = group.calendars.filter(\.allowsContentModifications)
                if !writable.isEmpty {
                    Section(group.account) {
                        ForEach(writable, id: \.calendarIdentifier) { c in
                            Button(c.title) { planner.setWriteCalendar(c) }
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                Circle().fill(current.map { Color(cgColor: $0.cgColor) } ?? P.dim).frame(width: 8, height: 8)
                Text(current.map { "\($0.title)" } ?? "Choose").font(.system(size: 13, weight: .medium)).foregroundStyle(P.cream)
                if let a = current?.source?.title, a != current?.title { Text(a).font(.system(size: 12.5)).foregroundStyle(P.dim) }
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(P.dim)
            }
            .padding(.horizontal, 11).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(P.ink3))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private var readSummary: String {
        let all = planner.mac.calendars
        let hidden = planner.mac.hiddenIDs
        let shown = all.filter { !hidden.contains($0.calendarIdentifier) }.count
        return shown == all.count ? "All \(all.count) calendars." : "\(shown) of \(all.count) calendars."
    }

    private var calendarList: some View {
        let hidden = planner.mac.hiddenIDs
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(planner.mac.byAccount, id: \.account) { group in
                VStack(alignment: .leading, spacing: 7) {
                    Text(group.account).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(P.dim)
                    ForEach(group.calendars, id: \.calendarIdentifier) { c in
                        let on = !hidden.contains(c.calendarIdentifier)
                        Button { planner.showMacCalendar(c, !on) } label: {
                            HStack(spacing: 10) {
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(on ? Color(cgColor: c.cgColor) : .clear)
                                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color(cgColor: c.cgColor), lineWidth: 1.5))
                                    .overlay(Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white).opacity(on ? 1 : 0))
                                    .frame(width: 14, height: 14)
                                Text(c.title).font(.system(size: 13)).foregroundStyle(on ? P.cream : P.dust)
                                Spacer()
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal, 16).padding(.top, 2).padding(.bottom, 16)
    }

    private var teamsOK: Bool { planner.outlook.isConnected || (planner.mac.isConnected && planner.mac.writesToExchange) }

    private var teamsDetail: String {
        if teamsOK { return "Busy during focus, classes and meetings; available in breaks and admin." }
        if planner.mac.isConnected { return "Teams reads your work calendar. Have Wren add blocks to it, and Teams follows your plan." }
        return "Teams follows your work calendar once Wren can write to it."
    }

    private var outlookRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            SRow(icon: .init(text: "O", bg: 0x0F6CBD), title: "Outlook",
                 detail: planner.outlook.token?.email.map { "\($0). Read and write." } ?? "Your work Microsoft account, signed in with a code.") {
                if planner.outlook.isConnected {
                    StatusDot(ok: true, text: "Connected"); PButton("Disconnect", .quiet) { planner.disconnect(.outlook) }
                } else if planner.connecting == .outlook {
                    HStack(spacing: 8) { Spinner(); Text("Waiting for Microsoft").font(.system(size: 12.5)).foregroundStyle(P.dust) }
                } else {
                    PButton("Connect") {
                        if settings.outlookClientID.isEmpty { showOutlookSetup.value.toggle() } else { planner.connectOutlook() }
                    }
                }
            }
            if let code = planner.outlookCode {
                HStack(spacing: 14) {
                    Text(code.userCode).font(.system(size: 20, weight: .semibold, design: .monospaced)).foregroundStyle(P.lamp).textSelection(.enabled)
                    Text("Copied. Paste it on the Microsoft page that just opened, then sign in with your work account.")
                        .font(.system(size: 12.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                }
                .padding(14).background(RoundedRectangle(cornerRadius: 10).fill(P.ink2)).padding(.horizontal, 16).padding(.bottom, 14)
            }
            if showOutlookSetup.value {
                SetupBox(steps: [
                    "Open portal.azure.com and sign in with any Microsoft account (a personal one works).",
                    "App registrations, then New registration. Name it Plain. Supported accounts: \"any organizational directory and personal accounts\".",
                    "Under Authentication, add the platform \"Mobile and desktop applications\", tick the nativeclient redirect, and turn on \"Allow public client flows\".",
                    "Under API permissions, add Microsoft Graph delegated permissions Calendars.ReadWrite and User.Read.",
                    "Copy the Application (client) ID from Overview and paste it here.",
                ], fields: [("Client ID", $settings.outlookClientID)],
                   note: "If your workplace blocks new apps, your IT team may need to approve Plain once.",
                   done: "Connect") {
                    showOutlookSetup.value = false
                    planner.connectOutlook()
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var googleRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            SRow(icon: .init(text: "G", bg: 0x3C7BE0), title: "Google",
                 detail: planner.google.token?.email.map { "\($0). Read and write." } ?? "Signed in through your browser.") {
                if planner.google.isConnected {
                    StatusDot(ok: true, text: "Connected"); PButton("Disconnect", .quiet) { planner.disconnect(.google) }
                } else if planner.connecting == .google {
                    HStack(spacing: 8) { Spinner(); Text("Waiting for your browser").font(.system(size: 12.5)).foregroundStyle(P.dust) }
                } else {
                    PButton("Connect") {
                        if settings.googleClientID.isEmpty { showGoogleSetup.value.toggle() } else { planner.connectGoogle() }
                    }
                }
            }
            if showGoogleSetup.value {
                SetupBox(steps: [
                    "Open console.cloud.google.com, create a project called Plain, and enable the Google Calendar API.",
                    "OAuth consent screen: External, add yourself as a test user, and add the calendar.events scope.",
                    "Credentials, then Create credentials, OAuth client ID, type Desktop app.",
                    "Paste the client ID and client secret here.",
                ], fields: [("Client ID", $settings.googleClientID), ("Client secret", $settings.googleClientSecret)],
                   note: "Google shows an \"unverified app\" warning because the app is yours alone. Continue past it.",
                   done: "Connect") {
                    showGoogleSetup.value = false
                    planner.connectGoogle()
                }
                .padding(.horizontal, 16)
            }
        }
    }

    // MARK: Planning

    @ViewBuilder private var planningTab: some View {
        SCard(title: "Plan ahead", footer: "Wren plans from your calendar, your to-dos and how each weekday usually goes, so Tuesdays look like your Tuesdays. If you wake to nothing planned, it plans the morning. Change anything in the chat or on the Day page.") {
            SRow(title: "Each evening, Wren", detail: settings.autoPlan == "auto" ? "Plans tomorrow and puts it on your calendar." : settings.autoPlan == "draft" ? "Plans tomorrow and asks you to look before it goes on the calendar." : "Waits for the check-in.") {
                Segmented(options: [("auto", "Plans it"), ("draft", "Drafts it"), ("off", "Off")], value: $settings.autoPlan)
            }
            if settings.autoPlan != "off" {
                SDivider()
                SRow(title: "Plan tomorrow at") { TimeField(value: $settings.autoPlanTime) }
            }
        }

        SCard(title: "Menu bar and reminders") {
            SRow(title: "Show what's on now and next", detail: "Beside Wren in the menu bar, like the timer: \"Reply to Veronica · 35m\".") {
                PSwitch(on: $settings.menuBarAgenda)
            }
            SDivider()
            SRow(title: "Heads-up before each block", detail: "What's next and, for work, the to-dos in it, with Start timer.") {
                MinuteStepper(value: $settings.headsUpMinutes, range: 0...15, step: 5) { $0 == 0 ? "Off" : "\($0) min" }
            }
            SDivider()
            SRow(title: "Start timers by themselves", detail: "When a work or study block begins and no timer is running.") {
                PSwitch(on: $settings.autoStartTimers)
            }
        }

        SCard(title: "Evening check-in", footer: "If you're in a focus session at that time, Wren waits until it ends.") {
            SRow(title: "Ask about tomorrow at") { TimeField(value: $settings.checkInTime) }
            SDivider()
            SRow(title: "On") {
                Segmented(options: [("every", "Every day"), ("weekdays", "Before weekdays"), ("off", "Off")], value: $settings.checkInDays)
            }
        }

        let followsProfile = !planner.profile.morning.isEmpty
        SCard(title: "Your day", footer: followsProfile ? "Your day starts and ends with your wake and bed times, set under You." : nil) {
            if !followsProfile {
                SRow(title: "Starts") { TimeField(value: $settings.dayStart) }
                SDivider()
                SRow(title: "Ends") { TimeField(value: $settings.dayEnd) }
                SDivider()
            }
            SRow(title: "Lunch around") { TimeField(value: $settings.lunch) }
            SDivider()
            SRow(title: "Focus blocks", detail: "How long one stretch of work runs.") { MinuteStepper(value: $settings.focusMinutes, range: 20...120, step: 5) }
            SDivider()
            SRow(title: "Breaks") { MinuteStepper(value: $settings.breakMinutes, range: 5...30, step: 5) }
            SDivider()
            SRow(title: "Remind me again every", detail: "While a block that's started hasn't been.") { MinuteStepper(value: $settings.nudgeMinutes, range: 5...30, step: 5) }
        }

        IMessageSection(bridge: planner.imessage, telegram: planner.telegram)

        SCard(title: "Daily note", footer: "Each evening Wren writes where your time and attention went, what you finished and what slipped.") {
            SRow(title: "Saved in", detail: (settings.notesFolder as NSString).abbreviatingWithTildeInPath) {
                PButton("Change", .quiet) { chooseFolder() }
                PButton("Write today's") { Task { if let u = await planner.writeSummary(for: Date()) { NSWorkspace.shared.open(u) } } }
            }
        }

        SCard(title: "Routines", footer: "Things you want in your days that aren't to-dos. Tell Wren in the chat to add one.") {
            if planner.routines.isEmpty {
                SRow(title: "None yet", detail: "Try \"I want to read a novel for 50 minutes most evenings\".") { EmptyView() }
            }
            ForEach(Array(planner.routines.enumerated()), id: \.element.id) { i, r in
                if i > 0 { SDivider() }
                SRow(title: r.title, detail: "\(Day.duration(r.minutes)), \(r.when == .any ? "any time" : r.when.rawValue)\(r.days.isEmpty ? "" : ", " + r.days.map { TimetableClass.dayNames[$0] }.joined(separator: " "))") {
                    RemoveButton { planner.routines.removeAll { $0.id == r.id } }
                }
            }
        }

        let lines = planner.memory.lines
        SCard(title: "What Wren has learned", footer: lines.isEmpty ? nil : "Wren reads these before planning. Remove anything that's wrong.") {
            if lines.isEmpty {
                SRow(title: "Nothing yet", detail: "Wren learns from how each planned day actually goes.") { EmptyView() }
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                if i > 0 { SDivider() }
                SRow(title: l) { RemoveButton(help: "Forget") { planner.forgetMemory(l) } }
            }
            if !lines.isEmpty {
                SDivider()
                SRow(title: "wren-memory.md") { PButton("Open the file", .quiet) { NSWorkspace.shared.open(planner.memory.url) } }
            }
        }
    }

    private static func list(_ items: [String]) -> String {
        items.count <= 1 ? items.joined() : items.dropLast().joined(separator: ", ") + " and " + items.last!
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: settings.notesFolder).deletingLastPathComponent()
        if panel.runModal() == .OK, let u = panel.url { settings.notesFolder = u.path }
    }
}

// MARK: - Settings pieces

/// A titled group of rows on a raised card, with an optional note under it.
struct SCard<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title.uppercased()).font(.system(size: 11, weight: .semibold)).tracking(0.7).foregroundStyle(P.dim).padding(.leading, 2)
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(P.ink1))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(P.rule))
            if let footer {
                Text(footer).font(.system(size: 12)).foregroundStyle(P.dim).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 2)
            }
        }
        .padding(.bottom, 28)
    }
}

struct SIcon {
    var text: String?
    var symbol: String?
    var bg: UInt32
    init(text: String, bg: UInt32) { self.text = text; self.bg = bg }
    init(symbol: String, bg: UInt32) { self.symbol = symbol; self.bg = bg }
}

/// One line of a card: what it is on the left, its control on the right.
struct SRow<Trailing: View>: View {
    var icon: SIcon?
    var title: String
    var detail: String?
    @ViewBuilder var trailing: Trailing

    init(icon: SIcon? = nil, title: String, detail: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.icon = icon; self.title = title; self.detail = detail; self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            if let icon {
                Group {
                    if let s = icon.symbol { Image(systemName: s).font(.system(size: 13, weight: .semibold)) }
                    else { Text(icon.text ?? "").font(.system(size: 13, weight: .bold)) }
                }
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(hex: icon.bg)))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(P.cream).fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail).font(.system(size: 12)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 16)
            HStack(spacing: 8) { trailing }.font(.system(size: 12.5))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, detail == nil && icon == nil ? 10 : 13)
        .frame(minHeight: 46)
    }
}

struct SDivider: View {
    var body: some View { Rectangle().fill(P.rule).frame(height: 1).padding(.leading, 16) }
}

struct StatusDot: View {
    var ok: Bool
    var text: String
    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(ok ? P.free : P.dim).frame(width: 6, height: 6)
            Text(text).font(.system(size: 12.5)).foregroundStyle(P.dust)
        }
    }
}

struct Notice: View {
    var text: String
    var tone: Color
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Circle().fill(tone).frame(width: 6, height: 6).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 1 }
            Text(text).font(.system(size: 12.5)).foregroundStyle(P.cream).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tone.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(tone.opacity(0.25)))
    }
}

/// "45 min" with small minus and plus buttons.
struct MinuteStepper: View {
    @Binding var value: Int
    var range: ClosedRange<Int>
    var step: Int
    var format: (Int) -> String = { "\($0) min" }

    var body: some View {
        HStack(spacing: 0) {
            button("minus", value - step >= range.lowerBound) { value -= step }
            Text(format(value)).font(.system(size: 12.5, weight: .medium).monospacedDigit()).foregroundStyle(P.cream).frame(minWidth: 62)
            button("plus", value + step <= range.upperBound) { value += step }
        }
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(P.ink3))
    }

    private func button(_ s: String, _ ok: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Image(systemName: s).font(.system(size: 9, weight: .bold)).foregroundStyle(ok ? P.dust : P.dim.opacity(0.5))
                .frame(width: 26, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!ok)
    }
}

/// An on/off switch in Plain's lamp colour.
struct PSwitch: View {
    @Binding var on: Bool
    var enabled = true
    var body: some View {
        Button { withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { on.toggle() } } label: {
            Capsule().fill(on ? P.lamp : P.ink3)
                .overlay(Capsule().strokeBorder(on ? .clear : P.rule2))
                .frame(width: 34, height: 20)
                .overlay(alignment: on ? .trailing : .leading) {
                    Circle().fill(on ? P.lampInk : P.dust).frame(width: 14, height: 14).padding(3)
                }
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

struct RemoveButton: View {
    var help = "Remove"
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(P.dim).frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Texting Wren from the phone: a Telegram bot of your own, or iMessage to yourself.
struct IMessageSection: View {
    @ObservedObject var bridge: IMessageBridge
    @ObservedObject var telegram: TelegramBridge
    @StateObject private var setup = Box(false)
    @StateObject private var token = Box("")

    var body: some View {
        SCard(title: "Text Wren from your phone",
              footer: "Wren answers while this Mac is awake, and reminders come to your phone when you're away from it. Texting yourself on iMessage shows every reply twice, because Messages keeps a sent and a received copy; a Telegram bot doesn't.") {
            telegramRow
            if setup.value && !telegram.hasToken {
                SetupBox(steps: [
                    "In Telegram, open @BotFather and send /newbot.",
                    "Give it a name (\"Wren\") and a username ending in bot. BotFather replies with a token.",
                    "Paste the token here, then open your new bot and press Start.",
                ], fields: [("Bot token", $token.value)], note: "The token stays in your Keychain. Only the chat that presses Start can talk to Wren.", done: "Connect") {
                    telegram.connect(token: token.value)
                    token.value = ""
                    setup.value = false
                }
                .padding(.horizontal, 16)
            }
            SDivider()
            SRow(icon: .init(symbol: "message.fill", bg: 0x34B85A), title: "iMessage, to yourself",
                 detail: bridge.problem ?? (bridge.enabled ? (bridge.lastHeard.map { "Last message \(Day.time.string(from: $0))." } ?? "Listening. Try texting yourself \"today\".") : "Off")) {
                if bridge.problem != nil { PButton("Open Privacy settings") { bridge.openPrivacySettings() } }
                else if bridge.enabled { PButton("Send a test", .quiet) { bridge.test() } }
                PSwitch(on: $bridge.enabled)
            }
            if bridge.enabled {
                SDivider()
                SRow(title: "Your iMessage address") {
                    TextField("you@icloud.com or +234…", text: $bridge.handle).textFieldStyle(.plain)
                        .font(.system(size: 12.5)).foregroundStyle(P.cream).multilineTextAlignment(.trailing)
                        .padding(.horizontal, 10).frame(width: 240, height: 28)
                        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(P.ink3))
                }
            }
        }
    }

    private var telegramRow: some View {
        SRow(icon: .init(symbol: "paperplane.fill", bg: 0x2AABEE), title: "Telegram", detail: telegramDetail) {
            if telegram.checking { Spinner() }
            else if telegram.isConnected {
                PButton("Send a test", .quiet) { telegram.test() }
                PButton("Disconnect", .quiet) { telegram.disconnect() }
            } else if telegram.hasToken {
                PButton("Open in Telegram") {
                    let name = (telegram.botName ?? "").replacingOccurrences(of: "@", with: "")
                    if let u = URL(string: "tg://resolve?domain=\(name)") { NSWorkspace.shared.open(u) }
                }
                PButton("Disconnect", .quiet) { telegram.disconnect() }
            } else {
                PButton(setup.value ? "Cancel" : "Set up", setup.value ? .quiet : .normal) { setup.value.toggle() }
            }
        }
    }

    private var telegramDetail: String {
        if let p = telegram.problem { return p }
        if telegram.isConnected { return "Talking with \(telegram.chatName ?? "you") through \(telegram.botName ?? "your bot")." + (telegram.lastHeard.map { " Last message \(Day.time.string(from: $0))." } ?? "") }
        if telegram.hasToken { return "Open \(telegram.botName ?? "your bot") in Telegram and press Start." }
        return "A bot of your own, so each reply arrives once. Two minutes to set up."
    }
}

/// Sleep, routines, food and training: what Wren plans the rest of life around.
struct YouSection: View {
    @ObservedObject var planner: Planner

    private func bind<T>(_ kp: WritableKeyPath<WrenProfile, T>) -> Binding<T> {
        Binding(get: { planner.profile[keyPath: kp] }, set: { planner.profile[keyPath: kp] = $0 })
    }

    var body: some View {
        let p = planner.profile
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                WrenAvatar(size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.isEmpty ? "Tell Wren how you live" : "Wren plans around this").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(P.cream)
                    Text("Your routines at each end of the day, real meals spaced through it, workouts on your days, and a bedtime it keeps. Wren asks; you answer in your own words.")
                        .font(.system(size: 12.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                PButton(p.isEmpty ? "Set up with Wren" : "Tell Wren more", p.isEmpty ? .primary : .normal) { planner.startProfileSetup() }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(P.ink2))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(P.rule2))
            .padding(.bottom, 28)

            SCard(title: "Sleep") {
                SRow(title: "Wake up") { TimeField(value: bind(\.wake)) }
                SDivider()
                SRow(title: "Bed") { TimeField(value: bind(\.bed)) }
                SDivider()
                SRow(title: "Wind down", detail: "Nothing demanding is planned in this stretch.") {
                    MinuteStepper(value: bind(\.windDownMinutes), range: 15...120, step: 15) { "\($0) min before" }
                }
                SDivider()
                SRow(title: "Dim the screen as bedtime gets close", detail: "From the start of the wind-down, darker each minute. Two \"15 more minutes\" a night.") {
                    PSwitch(on: bind(\.enforceBedtime))
                }
                SDivider()
                SRow(title: "Turn it grey at bedtime", detail: Grayscale.available ? "Lifts at your wake time." : "This Mac doesn't allow it.") {
                    PSwitch(on: bind(\.grayAtBedtime), enabled: p.enforceBedtime && Grayscale.available)
                }
            }

            HStack(alignment: .top, spacing: 16) {
                SCard(title: "Morning routine") { steps(\.morning, empty: "Tell Wren what you do after waking up.") }
                SCard(title: "Before bed") { steps(\.windDown, empty: "Tell Wren how you like to wind down.") }
            }

            SCard(title: "Eating", footer: p.eatingGoal.isEmpty ? nil : "Your goal: \(p.eatingGoal)") {
                SRow(title: "Meals a day") { MinuteStepper(value: bind(\.mealsPerDay), range: 1...6, step: 1) { "\($0)" } }
                SDivider()
                SRow(title: "Snacks") { MinuteStepper(value: bind(\.snacks), range: 0...4, step: 1) { "\($0)" } }
                SDivider()
                SRow(title: "Longest without food", detail: "Meals and snacks are spaced so you never go past this.") {
                    MinuteStepper(value: Binding(get: { Int(planner.profile.maxGapHours * 2) }, set: { planner.profile.maxGapHours = Double($0) / 2 }),
                                  range: 4...16, step: 1) { "\(String(format: "%g", Double($0) / 2)) hours" }
                }
            }

            SCard(title: "Food at home") {
                VStack(alignment: .leading) {
                    if p.pantry.isEmpty { Text("Tell Wren what you usually have in.").font(.system(size: 12.5)).foregroundStyle(P.dim) }
                    FlowChips(items: p.pantry) { f in planner.profile.pantry.removeAll { $0 == f } }
                }
                .padding(14)
            }

            SCard(title: "What you can cook", footer: p.cookingSkill.isEmpty ? nil : "Cooking: \(p.cookingSkill)") {
                if p.dishes.isEmpty { SRow(title: "Nothing yet", detail: "Tell Wren what you can make and how long it takes.") { EmptyView() } }
                ForEach(Array(p.dishes.enumerated()), id: \.element) { i, d in
                    if i > 0 { SDivider() }
                    SRow(title: d.name, detail: Day.duration(d.minutes) + (d.notes.map { ", \($0)" } ?? "")) {
                        RemoveButton { planner.profile.dishes.removeAll { $0 == d } }
                    }
                }
            }

            SCard(title: "Training") {
                if let t = p.training {
                    SRow(icon: .init(symbol: "figure.run", bg: 0xB8574E), title: t.kind,
                         detail: "\(Day.duration(t.minutes)), \(t.when == .any ? "any time" : "in the " + t.when.rawValue), \(t.days.isEmpty ? "every day" : t.days.map { TimetableClass.dayNames[$0] }.joined(separator: " "))") {
                        RemoveButton { planner.profile.training = nil }
                    }
                } else {
                    SRow(title: "Nothing yet", detail: "Tell Wren how and when you want to work out.") { EmptyView() }
                }
            }
        }
    }

    private func steps(_ kp: WritableKeyPath<WrenProfile, [WrenProfile.Step]>, empty: String) -> some View {
        let list = planner.profile[keyPath: kp]
        return VStack(alignment: .leading, spacing: 0) {
            if list.isEmpty { SRow(title: "Nothing yet", detail: empty) { EmptyView() } }
            ForEach(Array(list.enumerated()), id: \.offset) { i, s in
                if i > 0 { SDivider() }
                SRow(title: s.title) {
                    Text(Day.duration(s.minutes)).foregroundStyle(P.dim)
                    RemoveButton { planner.profile[keyPath: kp].remove(at: i) }
                }
            }
        }
    }
}


/// Step-by-step setup with the fields to paste into.
struct SetupBox: View {
    var steps: [String]
    var fields: [(String, Binding<String>)]
    var note: String
    var done: String
    var onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(steps.enumerated()), id: \.offset) { i, s in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("\(i + 1)").font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(P.lamp).frame(width: 14)
                    Text(s).font(.system(size: 12.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                }
            }
            ForEach(Array(fields.enumerated()), id: \.offset) { _, f in
                HStack(spacing: 10) {
                    Text(f.0).font(.system(size: 12.5)).foregroundStyle(P.dim).frame(width: 90, alignment: .leading)
                    TextField("", text: f.1).textFieldStyle(.plain).font(.system(size: 12.5, design: .monospaced)).foregroundStyle(P.cream)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 7).fill(P.ink3))
                }
            }
            Text(note).font(.system(size: 12)).foregroundStyle(P.dim).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); PButton(done, .primary, action: onDone).disabled(fields.contains { $0.1.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty }) }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(P.rule2))
        .padding(.bottom, 16)
    }
}

/// "22:00" edited as a time.
struct TimeField: View {
    @Binding var value: String
    var body: some View {
        DatePicker("", selection: Binding(
            get: { Day.at(Date(), value) ?? Date() },
            set: { value = Day.hhmm($0) }
        ), displayedComponents: .hourAndMinute)
        .labelsHidden()
        .datePickerStyle(.stepperField)
        .fixedSize()
    }
}

struct Segmented: View {
    var options: [(String, String)]
    @Binding var value: String
    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { o in
                Button { value = o.0 } label: {
                    Text(o.1).font(.system(size: 12.5)).foregroundStyle(value == o.0 ? P.cream : P.dust)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6).fill(value == o.0 ? P.ink3 : .clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(P.rule2))
    }
}

/// Chips that wrap onto new lines, each with a remove button.
struct FlowChips: View {
    var items: [String]
    var remove: (String) -> Void

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(items, id: \.self) { f in
                HStack(spacing: 6) {
                    Text(f).font(.system(size: 12.5)).foregroundStyle(P.cream)
                    Button { remove(f) } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(P.dim) }
                        .buttonStyle(.plain)
                }
                .padding(.leading, 10).padding(.trailing, 8).padding(.vertical, 4)
                .background(Capsule().fill(P.ink2)).overlay(Capsule().strokeBorder(P.rule2))
            }
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 600
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            row = max(row, size.height)
        }
        return CGSize(width: width, height: y + row)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += row + spacing; row = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}
