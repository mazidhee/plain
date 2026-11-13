import SwiftUI

/// Accounts, the check-in's schedule, the shape of a day, routines and what Wren remembers.
struct ConnectionsPage: View {
    @ObservedObject var planner: Planner
    @ObservedObject var settings: PlannerSettings
    @StateObject private var showOutlookSetup = Box(false)
    @StateObject private var showGoogleSetup = Box(false)

    init(planner: Planner) {
        self.planner = planner
        settings = planner.settings
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 52)
            Text("Connections").font(.system(size: 26, weight: .semibold)).foregroundStyle(P.cream).tracking(-0.3)
                .padding(.horizontal, 28)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Wren reads these to plan your day, and writes to your calendar only after you approve a plan.")
                        .foregroundStyle(P.dust).padding(.top, 6).padding(.bottom, 24)
                    if let p = planner.problem { Text(p).font(.system(size: 12.5)).foregroundStyle(P.busy).padding(.bottom, 12) }

                    outlookRow
                    googleRow
                    row(logo: "T", bg: 0x5B5FC7, name: "Teams status",
                        detail: "Teams follows your calendar: busy during focus, classes and meetings; available in breaks and admin.") {
                        Text(planner.outlook.isConnected ? "Follows Outlook" : "Needs Outlook").font(.system(size: 12.5)).foregroundStyle(P.dust)
                    }
                    row(logo: "✓", bg: 0x2F6FD8, name: "Things 4",
                        detail: planner.thingsOK ? "\(planner.todos.count) open to-dos. Wren adds times and sorts them into your blocks." : "Open Things 4 so Wren can read your to-dos.") {
                        dot(planner.thingsOK, planner.thingsOK ? "Connected" : "Not running")
                    }
                    row(logo: "T", bg: 0x1E3A5F, name: "Tide", detail: "Study time and history, so study blocks fit how you actually study.") {
                        dot(planner.tideOK, planner.tideOK ? "Connected" : "Add the token in Plain's settings")
                    }
                    row(logo: "✳", bg: 0x7A4E2D, name: "Claude", detail: "Wren thinks with Claude through your Claude Code login. No API key.", last: true) {
                        dot(planner.claudeProblem == nil, planner.claudeProblem == nil ? "Signed in, Claude plan" : "Needs attention")
                    }
                    if let p = planner.claudeProblem { Text(p).font(.system(size: 12.5)).foregroundStyle(P.busy).padding(.top, 8) }

                    YouSection(planner: planner)

                    IMessageSection(bridge: planner.imessage)

                    section("Evening check-in", "When Wren asks about tomorrow. If you're in a session, it waits until it ends.")
                    HStack(spacing: 12) {
                        TimeField(value: $settings.checkInTime)
                        Segmented(options: [("every", "Every day"), ("weekdays", "Before weekdays"), ("off", "Off")], value: $settings.checkInDays)
                    }

                    section("Your day", "The edges Wren plans within, how long focus runs, and how often a missed block reminds you.")
                    HStack(spacing: 12) {
                        labeled("Starts") { TimeField(value: $settings.dayStart) }
                        labeled("Ends") { TimeField(value: $settings.dayEnd) }
                        labeled("Lunch") { TimeField(value: $settings.lunch) }
                    }
                    HStack(spacing: 12) {
                        labeled("Focus") { Stepper("\(settings.focusMinutes) min", value: $settings.focusMinutes, in: 20...120, step: 5).fixedSize() }
                        labeled("Break") { Stepper("\(settings.breakMinutes) min", value: $settings.breakMinutes, in: 5...30, step: 5).fixedSize() }
                        labeled("Remind every") { Stepper("\(settings.nudgeMinutes) min", value: $settings.nudgeMinutes, in: 5...30, step: 5).fixedSize() }
                    }
                    .padding(.top, 10)
                    .font(.system(size: 12.5))

                    section("Daily note", "Each evening Wren writes where your time and attention went, what you finished and what slipped.")
                    HStack(spacing: 10) {
                        Text(settings.notesFolder).font(.system(size: 12.5)).foregroundStyle(P.dust).lineLimit(1).truncationMode(.head)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(P.ink2)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(P.rule2))
                        PButton("Choose folder") { chooseFolder() }
                        PButton("Write today's note", .quiet) { Task { if let u = await planner.writeSummary(for: Date()) { NSWorkspace.shared.open(u) } } }
                    }

                    section("Routines", "Things you want in your days that aren't to-dos. Tell Wren in the chat to add one.")
                    if planner.routines.isEmpty {
                        Text("None yet. Try \"I want to read a novel for 50 minutes most evenings\".").font(.system(size: 12.5)).foregroundStyle(P.dim)
                    }
                    ForEach(planner.routines) { r in
                        HStack {
                            Text(r.title).foregroundStyle(P.cream)
                            Text("\(Day.duration(r.minutes)), \(r.when == .any ? "any time" : r.when.rawValue)\(r.days.isEmpty ? "" : ", " + r.days.map { TimetableClass.dayNames[$0] }.joined(separator: " "))")
                                .foregroundStyle(P.dim)
                            Spacer()
                            PButton("Remove", .quiet) { planner.routines.removeAll { $0.id == r.id } }
                        }
                        .font(.system(size: 13))
                        .padding(.vertical, 4)
                    }

                    section("What Wren has learned", "Wren reads these before planning. Remove anything that's wrong.")
                    let lines = planner.memory.lines
                    if lines.isEmpty { Text("Nothing yet. Wren learns from how each planned day actually goes.").font(.system(size: 12.5)).foregroundStyle(P.dim) }
                    ForEach(lines, id: \.self) { l in
                        HStack(alignment: .top) {
                            Text(l).font(.system(size: 13)).foregroundStyle(P.cream).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            PButton("Forget", .quiet) { planner.forgetMemory(l) }
                        }
                        .padding(.vertical, 3)
                    }
                    if !lines.isEmpty {
                        PButton("Open the file", .quiet) { NSWorkspace.shared.open(planner.memory.url) }.padding(.top, 6)
                    }
                }
                .frame(maxWidth: 760, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.bottom, 40)
            }
        }
    }

    // MARK: Accounts

    private var outlookRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(logo: "O", bg: 0x0F6CBD, name: "Outlook, work",
                detail: planner.outlook.token?.email.map { "\($0). Calendar read and write." } ?? "Your work Microsoft account. Classes, meetings and Wren's blocks live here.") {
                if planner.outlook.isConnected {
                    dot(true, "Connected"); PButton("Disconnect", .quiet) { planner.disconnect(.outlook) }
                } else if planner.connecting == .outlook {
                    HStack(spacing: 8) { Spinner(); Text("Waiting for Microsoft").font(.system(size: 12.5)).foregroundStyle(P.dust) }
                } else {
                    PButton("Connect Outlook") {
                        if settings.outlookClientID.isEmpty { showOutlookSetup.value = true } else { planner.connectOutlook() }
                    }
                }
            }
            if let code = planner.outlookCode {
                HStack(spacing: 14) {
                    Text(code.userCode).font(.system(size: 20, weight: .semibold, design: .monospaced)).foregroundStyle(P.lamp).textSelection(.enabled)
                    Text("Copied. Paste it on the Microsoft page that just opened, then sign in with your work account.")
                        .font(.system(size: 12.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                }
                .padding(14).background(RoundedRectangle(cornerRadius: 10).fill(P.ink2)).padding(.bottom, 14)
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
            }
        }
    }

    private var googleRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            row(logo: "G", bg: 0x3C7BE0, name: "Google",
                detail: planner.google.token?.email.map { "\($0). Personal calendar." } ?? "Your personal calendar. Wren plans around these events.") {
                if planner.google.isConnected {
                    dot(true, "Connected"); PButton("Disconnect", .quiet) { planner.disconnect(.google) }
                } else if planner.connecting == .google {
                    HStack(spacing: 8) { Spinner(); Text("Waiting for your browser").font(.system(size: 12.5)).foregroundStyle(P.dust) }
                } else {
                    PButton("Connect Google") {
                        if settings.googleClientID.isEmpty { showGoogleSetup.value = true } else { planner.connectGoogle() }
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
            }
        }
    }

    // MARK: Pieces

    private func row<Trailing: View>(logo: String, bg: UInt32, name: String, detail: String, last: Bool = false, @ViewBuilder trailing: () -> Trailing) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(P.rule).frame(height: 1)
            HStack(spacing: 14) {
                Text(logo).font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 36, height: 36).background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(hex: bg)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(P.cream)
                    Text(detail).font(.system(size: 12.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                HStack(spacing: 10) { trailing() }
            }
            .padding(.vertical, 16)
            if last { Rectangle().fill(P.rule).frame(height: 1) }
        }
    }

    private func dot(_ ok: Bool, _ t: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(ok ? P.free : P.dim).frame(width: 6, height: 6)
            Text(t).font(.system(size: 12.5)).foregroundStyle(P.dust)
        }
    }

    private func section(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(P.cream)
            Text(detail).font(.system(size: 13)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 32).padding(.bottom, 10)
    }

    private func labeled<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack(spacing: 8) { Text(t).font(.system(size: 12.5)).foregroundStyle(P.dim); c() }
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

/// Texting Wren from the phone over iMessage.
struct IMessageSection: View {
    @ObservedObject var bridge: IMessageBridge

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Text Wren from your phone").font(.system(size: 14, weight: .semibold)).foregroundStyle(P.cream)
                Text("Send an iMessage to yourself and Wren answers in that thread, as long as this Mac is awake. If you're away when a block starts, the reminder comes to your phone too.")
                    .font(.system(size: 13)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 32)
            HStack(spacing: 12) {
                Toggle("", isOn: $bridge.enabled).toggleStyle(.switch).labelsHidden().tint(P.lamp)
                Text("Your iMessage address").font(.system(size: 12.5)).foregroundStyle(P.dim)
                TextField("you@icloud.com or +234…", text: $bridge.handle).textFieldStyle(.plain)
                    .font(.system(size: 12.5)).foregroundStyle(P.cream)
                    .padding(.horizontal, 10).padding(.vertical, 6).frame(width: 240)
                    .background(RoundedRectangle(cornerRadius: 7).fill(P.ink2))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(P.rule2))
                if bridge.enabled && bridge.problem == nil { PButton("Send a test", .quiet) { bridge.test() } }
            }
            if let p = bridge.problem {
                HStack(spacing: 10) {
                    Text(p).font(.system(size: 12.5)).foregroundStyle(P.busy).fixedSize(horizontal: false, vertical: true)
                    PButton("Open Privacy settings") { bridge.openPrivacySettings() }
                }
            } else if bridge.enabled {
                Text(bridge.lastHeard.map { "Last message \(Day.time.string(from: $0)). " } ?? "Listening. " + "Try texting yourself \"today\" or \"a friend's over at 6\".")
                    .font(.system(size: 12)).foregroundStyle(P.dim)
            }
        }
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
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Sleep, meals and training").font(.system(size: 14, weight: .semibold)).foregroundStyle(P.cream)
                    Text("Wren builds your days around these: your routines at each end, real meals spaced through the day, workouts on your days, and a bedtime it keeps.")
                        .font(.system(size: 13)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                PButton(p.isEmpty ? "Set up with Wren" : "Tell Wren more", p.isEmpty ? .primary : .normal) { planner.startProfileSetup() }
            }
            .padding(.top, 32).padding(.bottom, 14)

            group("Sleep") {
                HStack(spacing: 12) {
                    label("Wake") { TimeField(value: bind(\.wake)) }
                    label("Bed") { TimeField(value: bind(\.bed)) }
                    label("Wind down") { Stepper("\(p.windDownMinutes) min before", value: bind(\.windDownMinutes), in: 15...120, step: 15).fixedSize() }
                }
                HStack(spacing: 18) {
                    Toggle("Dim the screen as bedtime gets close", isOn: bind(\.enforceBedtime)).toggleStyle(.checkbox)
                    Toggle("Turn it grey at bedtime", isOn: bind(\.grayAtBedtime)).toggleStyle(.checkbox).disabled(!p.enforceBedtime || !Grayscale.available)
                }
                .font(.system(size: 12.5)).foregroundStyle(P.dust)
            }
            group("Morning routine") { steps(\.morning, empty: "Tell Wren what you do after waking up.") }
            group("Before bed") { steps(\.windDown, empty: "Tell Wren how you like to wind down.") }
            group("Eating") {
                if !p.eatingGoal.isEmpty { Text(p.eatingGoal).font(.system(size: 13)).foregroundStyle(P.cream) }
                HStack(spacing: 12) {
                    label("Meals") { Stepper("\(p.mealsPerDay)", value: bind(\.mealsPerDay), in: 1...6).fixedSize() }
                    label("Snacks") { Stepper("\(p.snacks)", value: bind(\.snacks), in: 0...4).fixedSize() }
                    label("Longest without food") { Stepper("\(String(format: "%g", p.maxGapHours)) hours", value: bind(\.maxGapHours), in: 2...8, step: 0.5).fixedSize() }
                }
            }
            group("Food at home") {
                if p.pantry.isEmpty { hint("Tell Wren what you usually have in.") }
                FlowChips(items: p.pantry) { f in planner.profile.pantry.removeAll { $0 == f } }
            }
            group("What you can cook") {
                if p.dishes.isEmpty { hint("Tell Wren what you can make and how long it takes.") }
                ForEach(p.dishes, id: \.self) { d in
                    HStack {
                        Text(d.name).foregroundStyle(P.cream)
                        Text(Day.duration(d.minutes) + (d.notes.map { ", \($0)" } ?? "")).foregroundStyle(P.dim)
                        Spacer()
                        removeButton { planner.profile.dishes.removeAll { $0 == d } }
                    }
                    .font(.system(size: 13))
                }
                if !p.cookingSkill.isEmpty { Text("Cooking: \(p.cookingSkill)").font(.system(size: 12.5)).foregroundStyle(P.dust).padding(.top, 4) }
            }
            group("Training") {
                if let t = p.training {
                    HStack {
                        Text("\(t.kind), \(Day.duration(t.minutes)), \(t.when == .any ? "any time" : t.when.rawValue), \(t.days.isEmpty ? "every day" : t.days.map { TimetableClass.dayNames[$0] }.joined(separator: " "))")
                            .font(.system(size: 13)).foregroundStyle(P.cream)
                        Spacer()
                        removeButton { planner.profile.training = nil }
                    }
                } else { hint("Tell Wren how and when you want to work out.") }
            }
        }
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(P.dust)
            c()
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(P.rule).frame(height: 1) }
    }

    private func steps(_ kp: WritableKeyPath<WrenProfile, [WrenProfile.Step]>, empty: String) -> some View {
        let list = planner.profile[keyPath: kp]
        return VStack(alignment: .leading, spacing: 6) {
            if list.isEmpty { hint(empty) }
            ForEach(Array(list.enumerated()), id: \.offset) { i, s in
                HStack {
                    Text(s.title).foregroundStyle(P.cream)
                    Text(Day.duration(s.minutes)).foregroundStyle(P.dim)
                    Spacer()
                    removeButton { planner.profile[keyPath: kp].remove(at: i) }
                }
                .font(.system(size: 13))
            }
        }
    }

    private func label<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack(spacing: 8) { Text(t).font(.system(size: 12.5)).foregroundStyle(P.dim); c() }.font(.system(size: 12.5))
    }

    private func hint(_ t: String) -> some View { Text(t).font(.system(size: 12.5)).foregroundStyle(P.dim) }

    private func removeButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(P.dim).frame(width: 22, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Remove")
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
