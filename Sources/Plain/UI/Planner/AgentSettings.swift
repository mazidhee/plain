import AVFoundation
import SwiftUI

/// The agent's own tab: its name and voice, the work mail it reads, how it reaches the phone, and
/// what it never does without asking.
struct AgentSettings: View {
    @ObservedObject var planner: Planner
    @ObservedObject var settings: PlannerSettings

    init(planner: Planner) {
        self.planner = planner
        settings = planner.settings
    }

    private var name: String { planner.identity.displayName }

    private func bind<T>(_ kp: WritableKeyPath<AgentIdentity, T>) -> Binding<T> {
        Binding(get: { planner.identity[keyPath: kp] }, set: { planner.identity[keyPath: kp] = $0 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SCard(title: "Who it is", footer: "It uses your name now and then, and the way you'd like to be spoken to, in the app and in texts.") {
                SRow(title: "Name") { field("Wren", bind(\.name), width: 200) }
                SDivider()
                SRow(title: "What it calls you") { field("Your first name", bind(\.userName), width: 200) }
                SDivider()
                SRow(title: "How it talks") {
                    Segmented(options: AgentIdentity.Tone.allCases.map { ($0.rawValue, $0.title) },
                              value: Binding(get: { planner.identity.tone.rawValue }, set: { planner.identity.tone = AgentIdentity.Tone(rawValue: $0) ?? .warm }))
                }
                SDivider()
                SRow(title: "Anything else", detail: "In your words: \"British spelling\", \"push back when I overcommit\".") {
                    field("Optional", bind(\.style), width: 260)
                }
            }

            SCard(title: "Voice", footer: "Voices marked enhanced or premium sound most natural. Get more in System Settings → Accessibility → Spoken Content → System voice → Manage Voices.") {
                SRow(title: "Read replies aloud", detail: "In the app, as each reply comes in.") { PSwitch(on: bind(\.speaks)) }
                SDivider()
                SRow(title: "Voice") {
                    voiceMenu
                    PButton("Listen", .quiet) { Speaker.shared.say("Hi\(planner.identity.userName.isEmpty ? "" : " \(planner.identity.userName)"), I'm \(name). Your next block is at two.", voice: planner.identity.voice) }
                }
                SDivider()
                SRow(title: "Start a timer from anywhere", detail: "Quick start for a focus session. Change it in the timer's settings, from the menu bar.") {
                    Text(AppModel.shared.settings.hotkeyEnabled ? HotKeyPreset.named(AppModel.shared.settings.hotkey).label : "Off")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded)).foregroundStyle(P.dust)
                        .padding(.horizontal, 10).frame(minWidth: 84).frame(height: 26).background(RoundedRectangle(cornerRadius: P.r(6)).fill(P.ink2))
                }
                SDivider()
                SRow(title: "Talk from anywhere", detail: "Press your shortcut in any app and say what you want: \"play some Burna Boy on Spotify\", \"what's next today?\", \"open my bank recon folder\". It answers out loud. Click the shortcut to change it.") {
                    VoiceShortcutField()
                }
                SDivider()
                WakeRow(name: name)
                SDivider()
                SRow(title: "Talk instead of typing", detail: "Press the microphone in the chat and speak. It sends when you stop. Turned into text on this Mac.") { EmptyView() }
            }

            AccessCard(planner: planner)
            MemoryCard(planner: planner)
            mailCard
            PhoneSection(planner: planner, bridge: planner.imessage, telegram: planner.telegram)
            permissions
            BrowserCard()
            SCard(title: "Helpers", footer: "Either way, everything still asks before it sends, moves or deletes.") {
                SRow(title: "Make my own bots too", detail: "Off: you talk to \(name), and it starts helper agents by itself when a job needs them. On: you can also make and manage separate bots in the sidebar.") {
                    PSwitch(on: Binding(get: { Harness.shared.showBots }, set: { Harness.shared.showBots = $0; planner.objectWillChange.send() }))
                }
            }
        }
    }

    // MARK: Pieces

    private var voiceMenu: some View {
        let voices = Speaker.voices
        let current = voices.first { $0.identifier == planner.identity.voice }
        return Menu {
            Button("System default") { planner.identity.voice = nil }
            Divider()
            ForEach(voices, id: \.identifier) { v in
                Button(Speaker.label(v)) { planner.identity.voice = v.identifier; Speaker.shared.say("I'm \(name).", voice: v.identifier) }
            }
        } label: {
            Text(current.map(Speaker.label) ?? "System default").font(.system(size: 12.5)).foregroundStyle(P.cream).lineLimit(1)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .padding(.horizontal, 10).frame(height: 28)
        .background(RoundedRectangle(cornerRadius: P.r(7), style: .continuous).fill(P.ink3))
    }

    @ViewBuilder private var mailCard: some View {
        let accounts = AppleMail.accounts()
        let reading = Set(planner.mailAccounts.map(\.id))
        SCard(title: "Mail", footer: "Read from Apple Mail on this Mac, so there's nothing to sign in to. Replies and new emails are drafted for you and sent only when you press Send or text \"send\".") {
            if let p = planner.mailProblem {
                SRow(title: "Needs attention", detail: p) {
                    if p.contains("Full Disk Access") { PButton("Open Privacy settings") { planner.imessage.openPrivacySettings() } }
                }
                SDivider()
            }
            if accounts.isEmpty {
                SRow(title: "No accounts in Apple Mail", detail: "Add your work and personal mail in Mail → Settings → Accounts.") { EmptyView() }
                SDivider()
            }
            ForEach(accounts) { a in
                SRow(icon: .init(symbol: a.label == "Work" ? "briefcase.fill" : "envelope.fill", bg: a.label == "Work" ? 0x2F6FD8 : 0xC5453A),
                     title: a.address, detail: "\(a.label) · \(a.kind == "IMAP" ? a.name : a.kind)" + (reading.contains(a.id) ? count(a) : "")) {
                    PSwitch(on: Binding(get: { reading.contains(a.id) }, set: { planner.setMailAccount(a.id, on: $0) }))
                }
                SDivider()
            }
            SRow(title: "Sort new mail", detail: "Every 10 minutes through your day: needs a reply, to-do, or worth knowing. To-dos go into Things.") { PSwitch(on: $settings.mailTriage) }
            SDivider()
            SRow(title: "Tell me when something's urgent", detail: "A planner notification or a text with the reply drafted when you're away. Also needs Proactive alerts in Settings → Rhythm.") { PSwitch(on: $settings.mailAlerts, enabled: settings.mailTriage) }
            SDivider()
            SRow(title: "Morning brief", detail: "When you sit down: the day ahead and the mail that needs you.") { PSwitch(on: $settings.morningBrief) }
            SDivider()
            SRow(title: "Daily review", detail: "When you start winding down: where your time went by app, focus against the plan, what got done. It's on the Review page any time.") { PSwitch(on: $settings.dailyReview) }
        }
    }

    private func count(_ a: AppleMail.Account) -> String {
        let waiting = planner.mailToAnswer.filter { ($0.account ?? planner.mailAccount?.id) == a.id }.count
        return waiting > 0 ? " · \(waiting) waiting on you" : ""
    }

    private var permissions: some View {
        SCard(title: "What it asks first", footer: "Change how far ahead it plans in Planning.") {
            SRow(icon: .init(symbol: "hand.raised.fill", bg: 0x7A4E2D), title: "Always asks",
                 detail: "Before sending an email or a text to anyone, and before moving, renaming or tidying files. Tidies never delete anything and can be undone.") { EmptyView() }
            SDivider()
            SRow(icon: .init(symbol: "checkmark", bg: 0x4D7A3A), title: "Does on its own",
                 detail: "Plans your days and puts them on your calendar, adds to-dos from your email to Things, and reminds you, by text when you're away.") { EmptyView() }
        }
    }

    private func field(_ placeholder: String, _ value: Binding<String>, width: CGFloat) -> some View {
        TextField(placeholder, text: value).textFieldStyle(.plain)
            .font(.system(size: 12.5)).foregroundStyle(P.cream)
            .padding(.horizontal, 10).frame(width: width, height: 28)
            .background(RoundedRectangle(cornerRadius: P.r(7), style: .continuous).fill(P.ink3))
    }
}

/// Which browser the web tools use: Ardia, or Dia (or another Chromium) through its remote debugging.
struct BrowserCard: View {
    @StateObject private var choice = Box(Browser.choice.rawValue)
    @StateObject private var status = Box("Checking…")

    var body: some View {
        SCard(title: "Browser", footer: "Dia and Chrome are driven through remote debugging, which lets programs on this Mac control the browser while it's on. Turn it off in chrome://inspect/#remote-debugging when you don't need it; it also turns itself off when the browser restarts.") {
            SRow(title: "Use", detail: "Auto uses Ardia when it answers, otherwise the first browser with remote debugging on (Dia first). Plain works in a tab of its own and closes it after; your other tabs are left alone.") {
                Segmented(options: BrowserChoice.allCases.map { ($0.rawValue, $0.title) },
                          value: Binding(get: { choice.value }, set: { choice.value = $0; Browser.choice = BrowserChoice(rawValue: $0) ?? .auto; refresh() }))
            }
            SDivider()
            SRow(title: "Now", detail: status.value) {
                PButton("Check", .quiet) { refresh() }
            }
            SDivider()
            SRow(title: "Turning it on in Dia", detail: "Open chrome://inspect/#remote-debugging in Dia and turn on \"Allow remote debugging for this browser instance\". The first time Plain connects, Dia asks to allow it: press Allow.") { EmptyView() }
        }
        .onAppear { refresh() }
    }

    private func refresh() {
        status.value = "Checking…"
        let box = status
        DispatchQueue.global().async { let s = Browser.status(); DispatchQueue.main.async { box.value = s } }
    }
}

/// Texting the agent from the phone: from its own Apple ID through the relay (a contact, one copy of
/// everything), or texting yourself.
struct PhoneSection: View {
    @ObservedObject var planner: Planner
    @ObservedObject var bridge: IMessageBridge
    @ObservedObject var telegram: TelegramBridge
    @StateObject private var tick = Box(Date())

    private var name: String { planner.identity.displayName }
    private var agentOn: Bool { bridge.enabled && bridge.asAgent }

    var body: some View {
        SCard(title: "Text from your phone", footer: "\(name) answers while this Mac is awake. Planner reminders and urgent mail are sent only when Proactive alerts are on in Settings → Rhythm.") {
            SRow(icon: .init(symbol: "message.fill", bg: 0x34B85A), title: "iMessage, as \(name)", detail: agentDetail) {
                if agentOn && bridge.relayRunning { PButton("Send a test", .quiet) { bridge.test() } }
                PSwitch(on: Binding(get: { agentOn }, set: { on in
                    if on { bridge.asAgent = true; bridge.enabled = true } else { bridge.enabled = false }
                }))
            }
            if agentOn && !bridge.relayRunning { steps.padding(.horizontal, 16) }
            if agentOn || (bridge.enabled && !bridge.asAgent) {
                SDivider()
                SRow(title: "Your number", detail: "Where \(name) texts you, and whose texts it answers.") {
                    TextField("+44 7…", text: $bridge.handle).textFieldStyle(.plain)
                        .font(.system(size: 12.5)).foregroundStyle(P.cream).multilineTextAlignment(.trailing)
                        .padding(.horizontal, 10).frame(width: 200, height: 28)
                        .background(RoundedRectangle(cornerRadius: P.r(7), style: .continuous).fill(P.ink3))
                }
            }
            SDivider()
            SRow(title: "Or text yourself", detail: bridge.enabled && !bridge.asAgent
                 ? (bridge.problem ?? "On. Your phone shows each reply twice, because Messages keeps a sent and a received copy.")
                 : "Nothing to set up, but your phone shows each reply twice.") {
                if bridge.enabled && !bridge.asAgent && bridge.problem != nil { PButton("Open Privacy settings") { bridge.openPrivacySettings() } }
                PSwitch(on: Binding(get: { bridge.enabled && !bridge.asAgent }, set: { on in
                    if on { bridge.asAgent = false; bridge.enabled = true } else { bridge.enabled = false }
                }))
            }
            if telegram.hasToken {
                SDivider()
                SRow(icon: .init(symbol: "paperplane.fill", bg: 0x2AABEE), title: "Telegram", detail: telegram.isConnected ? "Connected through \(telegram.botName ?? "your bot")." : "Waiting for Start in \(telegram.botName ?? "your bot").") {
                    PButton("Disconnect", .quiet) { telegram.disconnect() }
                }
            }
        }
        .onReceive(Timer.publish(every: 3, on: .main, in: .common).autoconnect()) { tick.value = $0 }
    }

    private var agentDetail: String {
        guard agentOn else { return "Its own Apple ID, so it's a contact on your phone and every reply arrives once. About ten minutes to set up." }
        if let r = bridge.relay, bridge.relayRunning {
            if let p = r.problem { return p }
            return "Texting you from \(r.account.isEmpty ? "\(name)'s Apple ID" : r.account)." + (bridge.lastHeard.map { " Last message \(Day.time.string(from: $0))." } ?? "")
        }
        if let r = bridge.relay { return "\(name)'s Mac user was last running \(Day.dayLabel(r.seen)) at \(Day.time.string(from: r.seen)). Log in to it, then switch back." }
        return "Waiting for \(name)'s Mac user. Do these once:"
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 10) {
            step(1, "Make an Apple ID for \(name). Your own phone number is fine for its sign-in codes.", "Open Apple Account") {
                NSWorkspace.shared.open(URL(string: "https://account.apple.com/account")!)
            }
            step(2, "Add a Mac user called \(name).", "Users & Groups") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Users-Groups-Settings.extension")!)
            }
            step(3, "Switch to that user (Control Centre → your name), open Messages and sign in with \(name)'s Apple ID.")
            step(4, "Still there, open Plain from Applications. It sees this setup and becomes \(name)'s relay. Allow Full Disk Access and Messages when it asks.")
            step(5, "Switch back to your own user, leaving \(name)'s logged in. After a restart, log in to it once.")
            step(6, "On your phone, save \(name)'s Apple ID as a contact called \(name).")
            Text("This turns green when the relay is running.").font(.system(size: 12)).foregroundStyle(P.dim)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: P.r(12)).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(12)).strokeBorder(P.rule2))
        .padding(.bottom, 16)
    }

    private func step(_ n: Int, _ text: String, _ button: String? = nil, action: @escaping () -> Void = {}) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(P.lamp).frame(width: 14)
            Text(text).font(.system(size: 12.5)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let button { PButton(button, .quiet, action: action) }
        }
    }
}

private struct VoiceShortcutField: View {
    @ObservedObject var voice = VoiceController.shared
    var body: some View { ShortcutRecorder(current: voice.shortcut) { voice.setShortcut($0) } }
}

/// Pick the look: a theme (built in or your own), an accent over it, how sharp the corners are and how
/// section labels read; or make a theme from a few colours, with a live preview.
struct AppearanceSettings: View {
    @ObservedObject var store = ThemeStore.shared
    @StateObject private var editing = Box<ThemeSeeds?>(nil)
    private let columns = [GridItem(.adaptive(minimum: 190), spacing: 14)]

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            section("Theme") {
                LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                    ForEach(PTheme.allCases) { t in
                        Button { withAnimation(.easeOut(duration: 0.2)) { store.theme = t; store.custom = nil } } label: {
                            ThemeCard(colors: t.palette, name: t.name, blurb: t.blurb, on: store.custom == nil && store.theme == t)
                        }
                        .buttonStyle(.plain)
                    }
                    ForEach(store.customs) { c in
                        Button { withAnimation(.easeOut(duration: 0.2)) { store.custom = c.id } } label: {
                            ThemeCard(colors: c.derive(), name: c.name, blurb: "Yours", on: store.custom == c.id)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("Edit…") { editing.value = c }
                            Button("Delete", role: .destructive) { store.delete(c.id) }
                        }
                    }
                    Button { var s = store.currentSeeds; s.id = UUID().uuidString; s.name = "My theme"; editing.value = s } label: {
                        VStack(spacing: 8) {
                            Image(systemName: "plus").font(.system(size: 18, weight: .medium)).foregroundStyle(P.lamp)
                            Text("Make your own").font(.system(size: 13, weight: .semibold)).foregroundStyle(P.cream)
                            Text("From the current one").font(.system(size: 11.5)).foregroundStyle(P.dust)
                        }
                        .frame(maxWidth: .infinity, minHeight: 150)
                        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule2, style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if let e = editing.value {
                ThemeEditor(seeds: e, onSave: { store.save($0); editing.value = nil }, onCancel: { editing.value = nil })
            }
            section("Accent") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 30), spacing: 6)], alignment: .leading, spacing: 8) {
                    swatch(nil, "Theme's own", color: Color(hex: store.custom == nil ? store.theme.palette.lamp : store.currentSeeds.accent))
                    ForEach(Accents.all, id: \.1) { name, hex in swatch(hex, name, color: Color(hex: hex == 0 ? (P.current.dark ? 0xF2F2F2 : 0x111111) : hex)) }
                }
                .frame(maxWidth: 560, alignment: .leading)
                HStack(spacing: 10) {
                    ColorPicker("", selection: Binding(get: { Color(hex: store.accent ?? P.current.lamp) }, set: { store.accent = $0.hex32 == 0 ? 1 : $0.hex32 }), supportsOpacity: false).labelsHidden()
                    Text("Any colour").font(.system(size: 12.5)).foregroundStyle(P.cream)
                    if let a = store.accent, !Accents.all.contains(where: { $0.1 == a }) {
                        Text(a.hexString).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(P.dust)
                    }
                }
            }
            section("Shape") {
                HStack(spacing: 18) {
                    Picker("Corners", selection: Binding(get: { store.style.radius }, set: { store.style.radius = $0 })) {
                        Text("Crisp").tag(CGFloat(0.35)); Text("Balanced").tag(CGFloat(0.6)); Text("Soft").tag(CGFloat(1.0))
                    }
                    .pickerStyle(.segmented).frame(width: 260)
                    Toggle("Section labels in small caps", isOn: Binding(get: { store.style.capsLabels }, set: { store.style.capsLabels = $0 }))
                        .toggleStyle(.switch).tint(P.lamp).font(.system(size: 12.5)).foregroundStyle(P.cream)
                }
            }
            Text("The planner window, the menu bar dropdown, the voice panel and reminders all follow it.")
                .font(.system(size: 12)).foregroundStyle(P.dim)
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(title)
            c()
        }
    }

    private func swatch(_ hex: UInt32?, _ name: String, color: Color) -> some View {
        let on = store.accent == hex
        return Button { store.accent = hex } label: {
            Circle().fill(color).frame(width: 22, height: 22)
                .overlay(Circle().strokeBorder(P.cream.opacity(0.15)))
                .padding(3)
                .overlay(Circle().strokeBorder(on ? P.cream : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .help(name)
    }
}

/// Make or change a theme from six colours, seeing it as you go.
struct ThemeEditor: View {
    @StateObject private var box: Box<ThemeSeeds>
    var onSave: (ThemeSeeds) -> Void
    var onCancel: () -> Void

    init(seeds: ThemeSeeds, onSave: @escaping (ThemeSeeds) -> Void, onCancel: @escaping () -> Void) {
        _box = StateObject(wrappedValue: Box(seeds)); self.onSave = onSave; self.onCancel = onCancel
    }
    private var seeds: ThemeSeeds { get { box.value } nonmutating set { box.value = newValue } }

    var body: some View {
        HStack(alignment: .top, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Name", text: $box.value.name).textFieldStyle(.roundedBorder).frame(width: 240)
                pick("Background", \.background)
                pick("Sidebar", Binding(get: { seeds.sidebar ?? seeds.derive().ink1 }, set: { seeds.sidebar = $0 }))
                pick("Text", \.text)
                pick("Accent", \.accent)
                pick("Warnings", \.danger)
                pick("Done and good", \.success)
                Toggle("Dark theme", isOn: $box.value.dark).toggleStyle(.switch).tint(P.lamp).font(.system(size: 12.5)).foregroundStyle(P.cream)
                HStack(spacing: 8) {
                    PButton("Save and use", .primary) { onSave(seeds) }
                    PButton("Cancel", .quiet) { onCancel() }
                }
                .padding(.top, 4)
            }
            ThemeCard(colors: seeds.derive(), name: seeds.name, blurb: "Preview", on: true).frame(width: 240)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule))
    }

    private func pick(_ label: String, _ key: WritableKeyPath<ThemeSeeds, UInt32>) -> some View {
        pick(label, Binding(get: { seeds[keyPath: key] }, set: { seeds[keyPath: key] = $0 }))
    }

    private func pick(_ label: String, _ value: Binding<UInt32>) -> some View {
        HStack(spacing: 10) {
            ColorPicker("", selection: Binding(get: { Color(hex: value.wrappedValue) }, set: { value.wrappedValue = $0.hex32 }), supportsOpacity: false).labelsHidden()
            Text(label).font(.system(size: 12.5)).foregroundStyle(P.cream).frame(width: 110, alignment: .leading)
            TextField("", text: Binding(get: { value.wrappedValue.hexString }, set: { if let v = UInt32(hexString: $0) { value.wrappedValue = v } }))
                .font(.system(size: 12, design: .monospaced)).textFieldStyle(.roundedBorder).frame(width: 90)
        }
    }
}

extension Color {
    /// The colour as 0xRRGGBB (sRGB).
    var hex32: UInt32 {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return 0 }
        func b(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return (b(c.redComponent) << 16) | (b(c.greenComponent) << 8) | b(c.blueComponent)
    }
}

/// A section heading in the chosen label style: Hermes' small caps in the accent with a dithered
/// square, or quiet sentence case.
struct SectionLabel: View {
    var text: String
    var count: String? = nil
    init(_ text: String, count: String? = nil) { self.text = text; self.count = count }
    var body: some View {
        HStack(spacing: 7) {
            if P.style.capsLabels {
                Dither().frame(width: 8, height: 8).foregroundStyle(P.lamp)
                Text(text.uppercased()).font(.system(size: 10.2, weight: .semibold)).tracking(1.6).foregroundStyle(P.lamp)
            } else {
                Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(P.dust)
            }
            if let count { Text(count).font(.system(size: 11, weight: .medium)).foregroundStyle(P.dim) }
        }
    }
}

/// An 8×8 square checkered in 2px cells (Hermes' section mark).
struct Dither: View {
    var body: some View {
        Canvas { ctx, size in
            let cell = max(1, size.width / 4)
            for y in 0..<4 { for x in 0..<4 where (x + y) % 2 == 0 {
                ctx.fill(Path(CGRect(x: CGFloat(x) * cell, y: CGFloat(y) * cell, width: cell, height: cell)), with: .foreground)
            } }
        }
        .clipShape(RoundedRectangle(cornerRadius: P.r(1)))
    }
}

private struct ThemeCard: View {
    var colors: ThemeColors
    var name: String
    var blurb: String
    var on: Bool

    var body: some View {
        let c = colors
        VStack(alignment: .leading, spacing: 10) {
            // A tiny window: sidebar, page with lines, and an accent button.
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 5) {
                    RoundedRectangle(cornerRadius: P.r(1)).fill(Color(hex: c.lamp)).frame(width: 22, height: 4)
                    ForEach(0..<4) { i in RoundedRectangle(cornerRadius: P.r(2)).fill(Color(hex: i == 1 ? c.ink3 : c.rule)).frame(height: 7) }
                }
                .padding(6).frame(width: 52).frame(maxHeight: .infinity, alignment: .top).background(Color(hex: c.ink1))
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: P.r(2)).fill(Color(hex: c.cream)).frame(width: 70, height: 7)
                    RoundedRectangle(cornerRadius: P.r(2)).fill(Color(hex: c.dust)).frame(width: 100, height: 5)
                    RoundedRectangle(cornerRadius: P.r(6)).fill(Color(hex: c.ink2)).frame(height: 26)
                        .overlay(RoundedRectangle(cornerRadius: P.r(6)).strokeBorder(Color(hex: c.rule2)))
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: P.r(4)).fill(Color(hex: c.lamp)).frame(width: 34, height: 12)
                        Circle().fill(Color(hex: c.free)).frame(width: 7, height: 7)
                        Circle().fill(Color(hex: c.busy)).frame(width: 7, height: 7)
                    }
                }
                .padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Color(hex: c.ink0))
            }
            .frame(height: 96)
            .clipShape(RoundedRectangle(cornerRadius: P.r(8), style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: P.r(8), style: .continuous).strokeBorder(Color(hex: c.rule2)))
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(P.cream)
                    Text(blurb).font(.system(size: 11.5)).foregroundStyle(P.dust).lineLimit(2)
                }
                Spacer(minLength: 4)
                if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(P.lamp) }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink1))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(on ? P.lamp : P.rule, lineWidth: on ? 2 : 1))
        .contentShape(Rectangle())
    }
}

/// "Hey Wren" on or off, with what it's doing right now.
private struct WakeRow: View {
    var name: String
    @ObservedObject var voice = VoiceController.shared
    var body: some View {
        SRow(title: "Listen for \"Hey \(name)\"", detail: voice.wakeOn ? voice.wakeStatus : "Say \"Hey \(name)\" and then what you want. Uses a little battery while on.") {
            PSwitch(on: $voice.wakeOn)
        }
    }
}

/// What Wren may use, area by area: Off, Read (look only), or Read and act. Each with why it wants it.
struct AccessCard: View {
    @ObservedObject var planner: Planner
    @ObservedObject var harness = Harness.shared

    private let areas: [(String, String, String, UInt32, String, [Bot.Tools.Level])] = [
        ("plain", "Your day, mail and to-dos", "To plan, sort mail and draft replies. Nothing sends without you.", 0x2F6FD8, "envelope.fill", [.off, .read, .act]),
        ("web", "The web", "To look things up and read pages.", 0x3A7D8C, "globe", [.off, .act]),
        ("files", "Files", "To read your files, and write in Plain Bots when acting.", 0x8A6D3B, "doc.fill", [.off, .read, .act]),
        ("shell", "Terminal", "Read: only looking (sizes, searches) runs by itself. Changes ask.", 0x7A4E2D, "terminal.fill", [.off, .read, .act]),
        ("screen", "Your screen", "To use apps that have no other way in. Asks each task.", 0x3A7D5A, "macwindow", [.off, .read, .act]),
    ]

    var body: some View {
        let hands = harness.hands()
        SCard(title: "What \(planner.identity.displayName) can use", footer: "Deleting, installing, controlling other apps and sending anything always ask, whatever's set here.") {
            ForEach(Array(areas.enumerated()), id: \.offset) { i, a in
                if i > 0 { SDivider() }
                SRow(icon: .init(symbol: a.4, bg: a.3), title: a.1, detail: a.2) {
                    Segmented(options: a.5.map { ($0.rawValue, a.5.count == 2 && $0 == .act ? "On" : $0.title) },
                              value: Binding(get: { hands.tools.level(a.0).rawValue },
                                             set: { v in harness.update(hands.id) { $0.tools.set(a.0, Bot.Tools.Level(rawValue: v) ?? .act) } }))
                }
            }
        }
    }
}

/// Everything Wren remembers about you, where each came from, searchable, with Undo.
struct MemoryCard: View {
    @ObservedObject var planner: Planner
    @StateObject private var query = Box("")
    @StateObject private var undo = Box<(String, String)?>(nil)

    var body: some View {
        let lines = planner.memory.lines
        let src = planner.memory.sources
        let q = query.value.lowercased()
        let shown = q.isEmpty ? lines : lines.filter { $0.lowercased().contains(q) }
        SCard(title: "What \(planner.identity.displayName) remembers", footer: "It reads these before planning and working. Remove anything that's wrong.") {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(P.dim)
                TextField("", text: $query.value, prompt: Text("Search memory").foregroundColor(P.dim)).textFieldStyle(.plain).font(.system(size: 12.5)).foregroundStyle(P.cream)
                if let u = undo.value {
                    Text("Forgot it.").font(.system(size: 12)).foregroundStyle(P.dust)
                    PButton("Undo", .quiet) {
                        planner.memory.learn([u.0], from: "the chat")
                        var s = planner.memory.sources; s[u.0] = u.1; planner.memory.sources = s
                        undo.value = nil
                        planner.objectWillChange.send()
                    }
                }
            }
            .padding(.horizontal, 16).frame(height: 40)
            if lines.isEmpty {
                SDivider()
                SRow(title: "Nothing yet", detail: "It learns from the chat, from how your days go, and while working on your Mac.") { EmptyView() }
            }
            ForEach(shown, id: \.self) { l in
                SDivider()
                SRow(title: l, detail: src[l] ?? "From earlier") {
                    RemoveButton(help: "Forget") {
                        undo.value = (l, src[l] ?? "From earlier")
                        planner.forgetMemory(l)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { if undo.value?.0 == l { undo.value = nil } }
                    }
                }
            }
        }
    }
}
