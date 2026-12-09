import EventKit
import SwiftUI

/// The day around Wren: the two briefs, sleep and the phone alarm, the class channel, staying on
/// track, and goals with their meal plan.
struct RhythmSettings: View {
    @ObservedObject var planner: Planner
    @ObservedObject var settings: PlannerSettings
    @ObservedObject var awake = KeepAwake.shared
    @ObservedObject var drift = DriftGuard.shared
    @AppStorage("eveningBriefOff") private var eveningOff = false
    @AppStorage("eveningBriefTime") private var eveningTime = ""
    @AppStorage("plannerProactiveAlerts") private var proactiveAlerts = false
    @AppStorage("wakeAlarm") private var wakeAlarm = true
    @StateObject private var chats = Box<[String]?>(nil)
    @StateObject private var alarmNote = Box<String?>(nil)
    @StateObject private var mealNote = Box<String?>(nil)
    @StateObject private var remindersOK = Box(EKEventStore.authorizationStatus(for: .reminder) == .fullAccess)

    init(planner: Planner) {
        self.planner = planner
        self.settings = planner.settings
    }

    private var name: String { planner.identity.displayName }

    var body: some View {
        SCard(title: "Proactive alerts", footer: "When off, Plain won't send push notifications, phone texts or pop-out reminders, including bot alerts. Required approvals remain in Needs You.") {
            SRow(title: "Banners, texts and pop-outs", detail: "Allow Plain to interrupt you with updates and reminders. macOS only asks for notification access when you turn this on.") {
                PSwitch(on: Binding(get: { proactiveAlerts }, set: { enabled in
                    proactiveAlerts = enabled
                    if enabled { Planner.requestAlertAuthorization() }
                }))
            }
        }
        .onChange(of: proactiveAlerts) { _, _ in planner.checkNudge(Date()) }

        SCard(title: "Briefs", footer: "Each line in a brief says where it came from. The evening one lets you carry what's left over to tomorrow in one go.") {
            SRow(title: "Morning brief", detail: "When you sit down after waking: where you left off, today, classes, mail, Teams, Claude Code, habits and the news.") {
                PSwitch(on: $settings.morningBrief)
            }
            SDivider()
            SRow(title: "Evening brief", detail: eveningTime.isEmpty ? "Half an hour before you wind down." : "At \(eveningTime).") {
                PSwitch(on: Binding(get: { !eveningOff }, set: { eveningOff = !$0 }))
            }
            if !eveningOff {
                SDivider()
                SRow(title: "Evening brief time", detail: "Leave on Auto to follow your bedtime.") {
                    if eveningTime.isEmpty { PButton("Pick a time", .quiet) { eveningTime = "21:00" } }
                    else { TimeField(value: $eveningTime); PButton("Auto", .quiet) { eveningTime = "" } }
                }
            }
        }

        SCard(title: "Sleep and alarms", footer: "Alarms go into a Wren list in Reminders, which syncs through iCloud and rings on your iPhone and Watch.") {
            SRow(title: "Wake up", detail: "Bed by \(planner.profile.bed).") { TimeField(value: Binding(get: { planner.profile.wake }, set: { planner.profile.wake = $0 })) }
            SDivider()
            SRow(title: "Wake alarm on my phone", detail: "Set each evening for the next morning.") { PSwitch(on: $wakeAlarm) }
            SDivider()
            SRow(title: "Reminders", detail: alarmNote.value ?? (remindersOK.value ? "Allowed." : "Not allowed yet: \(name) can't set alarms.")) {
                if !remindersOK.value {
                    PButton("Allow", .primary) { Task { let ok = await Alarms.shared.requestAccess(); await MainActor.run { remindersOK.value = ok } } }
                } else {
                    PButton("Test alarm in 1 min", .normal) {
                        Task {
                            let at = Date().addingTimeInterval(65)
                            let r = try? await Alarms.shared.set("Test alarm from \(name)", at: at)
                            await MainActor.run { alarmNote.value = r == nil ? "Reminders didn't take it." : "Set for \(Day.time.string(from: at)). Check your phone." }
                        }
                    }
                }
            }
        }

        SCard(title: "School classes", footer: "\(name) reads the class channel on WhatsApp to tell you each day's classes. It needs Full Disk Access to read WhatsApp on this Mac; nothing is ever sent.") {
            SRow(title: "Class channel", detail: chats.value == nil ? "Can't read WhatsApp yet." : (planner.classChannel.isEmpty ? "Found by name: \(Channels.classChannel(chosen: "") ?? "none yet")" : planner.classChannel)) {
                if let list = chats.value, !list.isEmpty {
                    Picker("", selection: Binding(get: { planner.classChannel }, set: { planner.classChannel = $0 })) {
                        Text("Find it by name").tag("")
                        ForEach(list, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden().frame(maxWidth: 220)
                } else {
                    PButton("Open Privacy settings", .quiet) {
                        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") { NSWorkspace.shared.open(u) }
                    }
                }
            }
        }

        SCard(title: "Staying on track", footer: KeepAwake.lidNote) {
            SRow(title: "Drift guard", detail: "During a work block or timer, a nudge after a minute on YouTube, TikTok, Instagram, X or Reddit. Lectures and tutorials don't count.") {
                PSwitch(on: $drift.enabled)
            }
            SDivider()
            SRow(title: "Keep the Mac awake while agents work", detail: "While Claude Code sessions or \(name)'s bots are running.") { PSwitch(on: $awake.auto) }
            SDivider()
            SRow(title: "Keep awake now", detail: awake.isOn ? (awake.reason ?? "On") + (awake.until.map { " until \(Day.time.string(from: $0))" } ?? "") : "Off") {
                PSwitch(on: Binding(get: { awake.isOn }, set: { $0 ? _ = awake.hold(minutes: nil, reason: "Turned on in Settings") : awake.release() }))
            }
        }

        SCard(title: "Goals and meals", footer: "Tell \(name) a goal in the chat (\"I want to bulk\", \"run three evenings a week\") and it sets the habits as routines and plans them in.") {
            let goals = Goals.load()
            if goals.isEmpty { SRow(title: "No goals yet", detail: "Habits you add become routines on your days.") { EmptyView() } }
            ForEach(goals) { g in
                SRow(title: g.title, detail: g.habits.isEmpty ? g.target.nilIfEmpty : g.habits.joined(separator: ", ")) {
                    RemoveButton(help: "Remove the goal (its routines stay)") { Goals.save(Goals.load().filter { $0.id != g.id }); planner.objectWillChange.send() }
                }
                SDivider()
            }
            SRow(title: "Meal plan", detail: mealNote.value ?? Goals.meals().map { "Made \(Day.dayLabel($0.made)) for \($0.days.count) days." } ?? "None yet.") {
                PButton(Goals.meals() == nil ? "Make one" : "Make a new one", .normal) {
                    mealNote.value = "Planning meals…"
                    Task {
                        let r = try? await Goals.mealPlan(days: 7, note: "", planner: planner)
                        await MainActor.run { mealNote.value = r == nil ? "Couldn't make it just now." : "Made for \(r!.days.count) days." }
                    }
                }
            }
        }
        .onAppear { chats.value = Channels.whatsappChats(limit: 40)?.map(\.name) }
    }
}
