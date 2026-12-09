import AppKit
import Combine
import SwiftUI
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate, UNUserNotificationCenterDelegate {
    let model = AppModel.shared
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var island: IslandController?
    private var quickStart: QuickStartPanel?
    private var settingsWindow: NSWindow?
    private var dashboardWindow: NSWindow?
    private lazy var dashboardData = DashboardData(model: model)
    private let planner = Planner.shared
    private lazy var nudgePanel = NudgePanel(planner: planner)
    private var hotKey: HotKey?
    private let watcher = AppWatcher()
    private var cancellables = Set<AnyCancellable>()
    private var lastIconKey = ""

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURL(_:reply:)),
                                                     forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    func applicationWillTerminate(_ notification: Notification) {
        Harness.shared.stopAll()
        Grayscale.set(false)
    }

    /// Clicking Plain in the Dock, or opening it again from Applications or Spotlight, opens the planner.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openDashboard()
        return false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // A Dock app with a menu bar extra: Wren lives in its window, the menu bar keeps the time.
        NSApp.setActivationPolicy(.regular)
        NSApp.mainMenu = Self.makeMainMenu()
        Animator.shared.start()
        model.startTicking()
        model.refreshTasks()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.target = self
        statusItem.button?.action = #selector(togglePopover(_:))
        statusItem.button?.imagePosition = .imageLeading
        statusItem.button?.setAccessibilityLabel("Plain focus timer")

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.appearance = NSAppearance(named: P.current.dark ? .darkAqua : .aqua)
        ThemeStore.shared.$theme.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            self?.popover.appearance = NSAppearance(named: P.current.dark ? .darkAqua : .aqua)
        }.store(in: &cancellables)
        let host = NSHostingController(rootView: Themed { PopoverView(model: AppModel.shared, openSettings: { [weak self] in self?.openSettings() }) })
        host.sizingOptions = [.preferredContentSize]
        popover.contentViewController = host

        island = IslandController(model: model)

        // Animate the menu bar character on the shared clock, and when the activity changes.
        Animator.shared.$tick.merge(with: Just(0)).receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateIcon() }.store(in: &cancellables)
        model.objectWillChange.receive(on: RunLoop.main)
            .sink { [weak self] in DispatchQueue.main.async { self?.updateIcon(); self?.syncAnimator(); self?.syncDrop() } }.store(in: &cancellables)

        // Hotkey, re-registered when the setting changes.
        model.settings.$hotkey.combineLatest(model.settings.$hotkeyEnabled)
            .sink { [weak self] id, on in self?.registerHotKey(id, on) }.store(in: &cancellables)

        watcher.onTide = { [weak self] in
            guard let self, self.model.settings.tidePrompt, self.model.canPrompt() else { return }
            self.model.showPrompt(.tide)
            // Without the island, the question drops down from the menu bar instead, without taking focus.
            if !self.model.settings.islandEnabled {
                self.showDrop(DropCard { TidePrompt(model: self.model) })
                self.dropShowsPrompt = true
            }
        }
        watcher.onEditorDwell = { [weak self] in
            // Quiet: with the island off this only marks the menu bar icon.
            guard let self, self.model.settings.editorNudge, self.model.canPrompt(cooldown: 30 * 60) else { return }
            let name = NSWorkspace.shared.frontmostApplication?.localizedName ?? "your editor"
            self.model.showPrompt(.editor(appName: name))
        }
        watcher.onActivate = { [weak self] id in self?.model.frontBundleID = id }
        model.frontBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        watcher.start()

        // A session started from Things (plain://) or a time block drops the popover down for a moment.
        model.onOpenDashboard = { [weak self] in self?.openDashboard() }

        // Wren: the planner, its evening check-in and the pop-out reminders.
        planner.app = model
        planner.onOpen = { [weak self] checkIn in
            self?.openDashboard()
            if checkIn { self?.planner.beginCheckIn() }
        }
        planner.onNudge = { [weak self] block in self?.nudgePanel.show(block) }
        planner.objectWillChange.receive(on: RunLoop.main)
            .sink { [weak self] in DispatchQueue.main.async { self?.updateIcon() } }.store(in: &cancellables)
        Harness.shared.objectWillChange.debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] in self?.updateIcon() }.store(in: &cancellables)
        planner.start()
        MCPBridge.writeManifest()
        MailKeeper.start()
        if ProcessInfo.processInfo.environment["PLAIN_DATA_DIR"] == nil {
            EngineEvents.start()
            let memLines = planner.memory.lines
            Task.detached(priority: .utility) { PlainDB.shared.syncLocalStores(memoryLines: memLines) }
        }
        // The menu bar's "in 12m" counts down even when nothing else changes.
        Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.updateIcon() }
        let launchEvent = NSAppleEventManager.shared().currentAppleEvent
        let atLogin = launchEvent?.eventID == kAEOpenApplication
            && launchEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !atLogin && ProcessInfo.processInfo.environment["PLAIN_NO_WINDOW"] == nil {
            DispatchQueue.main.async { self.openDashboard() }
        }
        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().delegate = self
            Planner.requestAlertAuthorization()
            let start = UNNotificationAction(identifier: "start", title: "Start timer", options: [])
            let later = UNNotificationAction(identifier: "later", title: "Not now", options: [])
            UNUserNotificationCenter.current().setNotificationCategories([
                UNNotificationCategory(identifier: "plain.block", actions: [start, later], intentIdentifiers: []),
                UNNotificationCategory(identifier: "plain.planner", actions: [], intentIdentifiers: []),
            ])
        }
        model.onExternalStart = { [weak self] in
            guard let self else { return }
            guard !self.popover.isShown else { return }
            self.dropShowsPrompt = false
            self.showDrop(StartedToast(model: self.model), autoHide: 4)
        }

        if let path = ProcessInfo.processInfo.environment["PLAIN_REPORT_ISLAND"] { reportIsland(to: path) }
        if ProcessInfo.processInfo.environment["PLAIN_TEST_PANEL"] != nil { showTestPanel() }
        _ = ThemeStore.shared
        VoiceController.shared.install()
    }

    /// Test hook (PLAIN_TEST_PANEL): the popover's content in a fixed, non-activating panel, so a
    /// scripted pointer can drive it while other apps keep focus.
    private var testPanel: DropPanel?
    private func showTestPanel() {
        let panel = DropPanel()
        let host = NSHostingView(rootView: PopoverView(model: model, openSettings: { [weak self] in self?.openSettings() })
            .frame(maxHeight: .infinity, alignment: .top))
        panel.contentView = host
        panel.level = .floating
        let size = NSSize(width: 368, height: 780)
        let screen = NSScreen.main?.visibleFrame ?? .zero
        panel.setFrame(NSRect(x: screen.maxX - size.width - 24, y: screen.maxY - size.height - 8, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        testPanel = panel
    }

    /// The Tide prompt card goes away once it's answered or dismissed.
    private func syncDrop() {
        if dropShowsPrompt, model.prompt == nil {
            dropShowsPrompt = false
            drop.dismiss()
        }
    }

    private func syncAnimator() {
        let fps = model.activity.fps
        if Animator.shared.fps != fps { Animator.shared.fps = fps }
    }

    private func registerHotKey(_ id: String, _ on: Bool) {
        hotKey = nil
        guard on else { return }
        let preset = HotKeyPreset.named(id)
        hotKey = HotKey(keyCode: preset.keyCode, modifiers: preset.modifiers) { [weak self] in self?.showQuickStart() }
        if hotKey == nil { NSLog("Plain: hotkey \(preset.label) is taken by another app") }
    }

    private func updateIcon() {
        guard let button = statusItem?.button else { return }
        let tick = Animator.shared.frameTick
        let color = model.settings.colorIcon
        let activity = model.activity
        let showTime = model.settings.menuBarTime && model.isRunning
        var title = ""
        if showTime {
            title = model.isTracker
                ? " ↑\(Int((model.elapsed / model.machine.secondsPerMinute).rounded(.down)))m"
                : " \(Int((model.remaining / model.machine.secondsPerMinute).rounded(.up)))m"
        }
        if model.prompt != nil && !model.settings.islandEnabled { title = " ✦" }
        // Between sessions: what's on now, or next, from today's plan.
        if !model.isRunning, title.isEmpty, let line = planner.menuBarLine() { title = " " + line }
        // Questions and drafts waiting on you, as a count beside Wren.
        let questions = planner.messages.suffix(20).filter { $0.role == .wren && $0.answered != true && !($0.questions ?? []).isEmpty }.count
        let waiting = Harness.shared.openRequests.count + (planner.pending != nil ? 1 : 0) + questions
        if planner.working != nil, !model.isRunning { title += (title.isEmpty ? " " : "  ") + "…" }
        if waiting > 0 { title += (title.isEmpty ? " " : "  ") + "● \(waiting)" }
        let key = "\(activity.rawValue)-\(tick)-\(color)-\(title)"
        guard key != lastIconKey else { return }
        lastIconKey = key
        // The classical bust, as a silhouette that follows the menu bar's colour.
        _ = (activity, color)
        // A dot that comes and goes while Wren is working; steady bust otherwise.
        let busy = planner.working != nil || Harness.shared.isWorking(Harness.handsID)
        button.image = busy && tick % 6 < 3 ? BustArt.templateBusy : BustArt.templatePadded
        if button.title != title {
            button.attributedTitle = NSAttributedString(string: title, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
                .baselineOffset: 0.5,
            ])
        }
    }

    private func isDarkBar(_ button: NSStatusBarButton) -> Bool {
        button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    // MARK: Popover, quick start, settings

    /// The editor nudge has been seen once the popover closes; a session started from it clears it sooner.
    func popoverDidClose(_ notification: Notification) {
        if case .editor? = model.prompt { model.prompt = nil }
        // Back to the app you were in, as if the dropdown had never taken focus.
        if let back = cameFrom, back.processIdentifier != ProcessInfo.processInfo.processIdentifier, !back.isTerminated {
            back.activate()
        }
        cameFrom = nil
    }

    /// The app in front when the dropdown opened.
    private var cameFrom: NSRunningApplication?

    @objc func togglePopover(_ sender: Any?) {
        if popover.isShown { popover.performClose(sender) } else { showPopover() }
    }

    private let drop = DropPanel()
    private var dropShowsPrompt = false

    /// A non-activating card under the menu bar icon.
    func showDrop<V: View>(_ content: V, autoHide: TimeInterval? = nil) {
        guard let anchor = statusItem.button?.window?.frame else { return }
        drop.show(content, under: anchor, autoHide: autoHide)
    }

    /// Opens the popover. `activate: false` drops it down without taking focus from the app in front.
    func showPopover(activate: Bool = true) {
        guard !popover.isShown else { return }
        drop.dismiss()
        if let button = statusItem.button {
            model.refreshTasks()
            if activate {
                // Plain's own windows stay where they were: only the dropdown comes forward.
                let front = NSWorkspace.shared.frontmostApplication
                cameFrom = front?.processIdentifier == ProcessInfo.processInfo.processIdentifier ? nil : front
                let behind = cameFrom == nil ? [] : NSApp.windows.filter { $0.isVisible && !($0 is NSPanel) && $0.className != "NSStatusBarWindow" }
                NSApp.activate(ignoringOtherApps: true)
                for w in behind { w.orderBack(nil) }
            }
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            if activate { popover.contentViewController?.view.window?.makeKey() }
        }
    }

    func showQuickStart() {
        if quickStart == nil { quickStart = QuickStartPanel(model: model) }
        quickStart?.show()
    }

    func openSettings() {
        popover.performClose(nil)
        if settingsWindow == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(settings: model.settings, model: model)))
            w.title = "Plain Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// ⌘C, ⌘V, ⌘X, ⌘A and ⌘Z reach text fields through the Edit menu, so a menu-bar app still needs one
    /// (it only shows while the dashboard puts Plain in the Dock). ⌘W and ⌘Q work the same way.
    static func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            holder.submenu = menu
            main.addItem(holder)
        }
        func item(_ title: String, _ action: Selector, _ key: String, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            return i
        }
        submenu("Plain", [item("Quit Plain", #selector(NSApplication.terminate(_:)), "q")])
        submenu("Edit", [
            item("Undo", Selector(("undo:")), "z"),
            item("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            item("Cut", #selector(NSText.cut(_:)), "x"),
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
            item("Select All", #selector(NSText.selectAll(_:)), "a"),
        ])
        submenu("Window", [
            item("Close", #selector(NSWindow.performClose(_:)), "w"),
            item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
        ])
        return main
    }

    /// The planner: a full window with a Dock icon while it's open (the dashboard is its Stats page);
    /// Plain goes back to being menu-bar-only when it closes.
    func openDashboard() {
        popover.performClose(nil)
        if dashboardWindow == nil {
            let host = NSHostingController(rootView: PlannerView(planner: planner, model: model, dashboard: dashboardData))
            host.sizingOptions = []     // the window decides its size, never the content
            let w = NSWindow(contentViewController: host)
            w.title = "Plain"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            // The name stays in the Dock and the Window menu; the strip itself stays clear.
            w.titleVisibility = .hidden
            w.appearance = NSAppearance(named: P.current.dark ? .darkAqua : .aqua)
            w.backgroundColor = NSColor(Color(hex: P.current.ink0))
            w.isReleasedWhenClosed = false
            w.minSize = NSSize(width: 860, height: 560)
            let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            w.setContentSize(NSSize(width: min(1380, screen.width - 40), height: min(880, screen.height - 40)))
            w.setFrameAutosaveName("PlainPlanner")
            w.delegate = self
            // A size saved on a bigger screen is brought back inside this one.
            if !screen.contains(w.frame) {
                let f = w.frame
                let size = NSSize(width: min(f.width, screen.width - 20), height: min(f.height, screen.height - 20))
                w.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height), display: false)
            }
            dashboardWindow = w
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        dashboardWindow?.makeKeyAndOrderFront(nil)
        Task { await planner.refresh() }
    }

    // Notification clicks open what they point at (plain://plan?checkin=1).
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        switch response.actionIdentifier {
        case "start":
            if let id = info["block"] as? String, !id.isEmpty { DispatchQueue.main.async { self.planner.startBlock(id: id) } }
        case "later", UNNotificationDismissActionIdentifier:
            break
        default:
            if let s = info["url"] as? String, let url = URL(string: s) { DispatchQueue.main.async { self.open(url) } }
        }
        done()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent n: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .sound])
    }

    private func open(_ url: URL) {
        // A study block's reminder: straight to Tide, where the session is.
        if url.scheme == "tide" { NSWorkspace.shared.open(url); return }
        if url.host == "wren", let say = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "say" })?.value {
            planner.send(say)
            openDashboard()
        } else if url.host == "bots" {
            openDashboard()
            if let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value { Harness.shared.selected = id }
            planner.pageRequest?(.bots)
        } else if url.host == "brief" {
            openDashboard()
            planner.pageRequest?(.brief)
            // The window may still be appearing; ask again once it has.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.planner.pageRequest?(.brief) }
        } else if url.host == "diagnose" {
            Diagnose.run(planner: planner, model: model)
        } else if url.host == "review" {
            openDashboard()
            planner.pageRequest?(.review)
        } else if url.host == "mail" {
            openDashboard()
            planner.pageRequest?(.mail)
        } else if url.host == "needs-you" {
            openDashboard()
            planner.pageRequest?(.needsYou)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.planner.pageRequest?(.needsYou) }
        } else if url.host == "people" {
            openDashboard()
            planner.pageRequest?(.people)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.planner.pageRequest?(.people) }
        } else if url.host == "plan" {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let checkIn = items.contains { $0.name == "checkin" }
            if items.contains(where: { $0.name == "day" && $0.value == "tomorrow" }) { planner.show(Day.tomorrow()) }
            planner.onOpen?(checkIn)
            if items.contains(where: { $0.name == "draft" }) { planner.reviewAutoDraft() }
        } else {
            model.handle(url: url)
        }
    }

    /// Closing the window keeps Wren in the Dock (and the menu bar); clicking the Dock icon brings it back.
    func windowWillClose(_ notification: Notification) {}

    @objc func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let string = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue, let url = URL(string: string) else { return }
        open(url)
    }

    /// Debug: writes the notch and island frames to a file every few seconds (PLAIN_REPORT_ISLAND=<path>).
    private func reportIsland(to path: String) {
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, let island = self.island else { return }
            let text = """
            \(NotchGeometry.describe())
            mode=\(island.state.mode) panelFrame=\(island.panel.frame) visible=\(island.panel.isVisible) level=\(island.panel.level.rawValue)
            pillFrame=\(island.pillFrame)
            phase=\(self.model.phase) remaining=\(Int(self.model.remaining)) elapsed=\(Int(self.model.elapsed)) prompt=\(String(describing: self.model.prompt))
            front=\(self.model.frontBundleID ?? "nil") leftTide=\(String(describing: self.model.leftTideAt)) tracker=\(self.model.isTracker) tied=\(self.model.plan?.tiedToTide ?? false)
            statusItem=\(self.statusItem.button?.window?.frame ?? .zero) drop=\(self.drop.isVisible) dropFrame=\(self.drop.frame) popoverShown=\(self.popover.isShown) popoverFrame=\(self.testPanel?.frame ?? self.popover.contentViewController?.view.window?.frame ?? .zero) active=\(NSApp.isActive)
            sound: \(self.model.sound.debugState)
            plan: title=\(self.model.plan?.title ?? "-") task=\(self.model.plan?.taskID ?? "-") lockIn=\(self.model.plan?.lockIn ?? false) open=\(self.model.plan?.openEnded ?? false) mode=\(self.model.draftCategory.rawValue) selected=\(self.model.selectedTask?.title ?? "-") scheduled=\(String(describing: self.model.scheduled?.start)) summary=\(self.model.summaryNote ?? "-") quickStartVisible=\(self.quickStart?.isVisible ?? false)

            """
            try? text.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }
}
