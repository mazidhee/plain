import AppKit
import Combine
import UserNotifications
import WebKit

/// The one app: Plain's window in front, Wren's engine behind it (calendar, Things, mail, WhatsApp, Teams,
/// school, the planner), in one process with one set of permissions. No menu bar extra, no island, no
/// dashboard: the conversation happens in Plain, whose bots get the engine's tools built in (the Mac
/// connector reads the manifest this writes and hands calls through Plain's request folder).
/// Chosen by `PlainHost` in Info.plist, or `--host`.
enum Host {
    static var isHost: Bool {
        isEngine || CommandLine.arguments.contains("--host") || (Bundle.main.object(forInfoDictionaryKey: "PlainHost") as? Bool ?? false)
    }
    /// `--engine`: only the engine, for an app that has its own window (Nod starts it inside its bundle).
    static var isEngine: Bool { CommandLine.arguments.contains("--engine") }
    static let home = FileManager.default.homeDirectoryForCurrentUser.path
    static var source: String { ProcessInfo.processInfo.environment["RAKAZO_SOURCE"] ?? home + "/Documents/code/rakazo" }
    static var startScript: String { source + "/.tools/start.sh" }
    static let logPath = home + "/Library/Logs/rakazo-dev.log"
    static let url = URL(string: "http://127.0.0.1:5173")!
}

final class HostDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, UNUserNotificationCenterDelegate {
    let model = AppModel.shared
    private let planner = Planner.shared
    private let watcher = AppWatcher()
    private var window: NSWindow?
    private var web: WKWebView!
    private var server: pid_t = 0
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ n: Notification) {
        if Host.isEngine {
            NSApp.setActivationPolicy(.prohibited)
        } else {
            NSApp.setActivationPolicy(.regular)
            NSApp.mainMenu = menu()
            makeWindow()
        }

        // The engine, without any of Plain's own surfaces.
        model.startTicking()
        model.refreshTasks()
        watcher.onActivate = { [weak self] id in self?.model.frontBundleID = id }
        model.frontBundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        watcher.start()
        planner.app = model
        planner.onOpen = { [weak self] _ in self?.show() }
        planner.onNudge = { [weak self] block in
            guard let block else { return }
            self?.planner.notify(id: "nudge-\(block.id)", title: block.title, body: "Starting now (\(Day.hhmm(block.start))–\(Day.hhmm(block.end))).", action: "plain://plan")
        }
        planner.start()
        MCPBridge.writeManifest()
        // Inside another app the engine is a new program to macOS: without asking, Calendar access stays
        // undecided and every day looks empty, so plans land on top of meetings. Ask once, the way Plain did.
        if Host.isEngine, ProcessInfo.processInfo.environment["PLAIN_DATA_DIR"] == nil, planner.mac.status == .notDetermined, UserDefaults.standard.object(forKey: "macCalendarOn") as? Bool ?? true {
            Task { [planner] in
                if await planner.mac.requestAccess() {
                    if UserDefaults.standard.object(forKey: "macCalendarOn") == nil { planner.mac.enabled = true }
                    await planner.refresh()
                }
            }
        }

        if Bundle.main.bundleIdentifier != nil {
            UNUserNotificationCenter.current().delegate = self
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        if Host.isEngine {
            // Gone with the app that started it.
            let parent = getppid()
            Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in if getppid() != parent { NSApp.terminate(nil) } }
            Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.planner.imessage.sendOutbox() }
            TextingStyle.refreshIfStale()
            Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in TextingStyle.refreshIfStale() }
            MailKeeper.start()
            // New mail, WhatsApp, Teams, Calendar, Things and Tide changes, told to the app as they land.
            // A scratch copy (PLAIN_DATA_DIR) watches only when asked to.
            let env = ProcessInfo.processInfo.environment
            if env["PLAIN_DATA_DIR"] == nil || env["PLAIN_EVENT_WATCH"] == "1" { EngineEvents.start() }
        } else {
            startServer()
        }
    }

    func applicationWillTerminate(_ n: Notification) {
        Harness.shared.stopAll()
        stopServer()
    }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { show(); return true }

    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        show(); done()
    }

    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .sound])
    }

    private func show() {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    // MARK: The window

    private func makeWindow() {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        let localOnly = LocalOnly.on
        if localOnly {
            cfg.userContentController.add(EgressReporter(), name: "plainEgress")
            cfg.userContentController.addUserScript(WKUserScript(source: LocalOnly.reporterScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        web = WKWebView(frame: .zero, configuration: cfg)
        if localOnly {
            // Nothing in the window loads from another host (the rules compile before the app's page is up).
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "plain-local-only", encodedContentRuleList: LocalOnly.ruleListJSON()) { [weak self] list, error in
                if let list { self?.web.configuration.userContentController.add(list) }
                else { ClaudeCLI.log("local-only rules didn't compile: \(error.map { "\($0)" } ?? "unknown")") }
            }
        }
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 840),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Plain"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentView = web
        window.setFrameAutosaveName("HostMain")
        if !window.setFrameUsingName("HostMain") { window.center() }
        window.makeKeyAndOrderFront(nil)
        self.window = window
        web.loadHTMLString(page("Starting…"), baseURL: nil)
    }

    private func page(_ text: String) -> String {
        """
        <html><body style="margin:0;height:100vh;display:grid;place-items:center;background:Canvas;color:CanvasText;font:15px -apple-system;color-scheme:light dark">
        <div style="text-align:center;opacity:.6">\(text)</div></body></html>
        """
    }

    // Links to other sites open in the browser; the app's own pages stay here.
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let u = a.request.url, let h = u.host, h != "127.0.0.1", h != "localhost", a.navigationType == .linkActivated {
            NSWorkspace.shared.open(u); return decisionHandler(.cancel)
        }
        // Local-only: a page or frame from another host isn't loaded in the window (a click opens it above).
        if let u = a.request.url, !LocalOnly.isLocal(u), LocalOnly.on {
            LocalOnly.logBlocked(host: u.host ?? u.scheme ?? "unknown")
            return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }

    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = a.request.url { NSWorkspace.shared.open(u) }
        return nil
    }

    func webView(_ w: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = p.allowsMultipleSelection
        panel.canChooseDirectories = p.allowsDirectories
        panel.begin { completionHandler($0 == .OK ? panel.urls : nil) }
    }

    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = NSAlert(); a.messageText = m; a.runModal(); completionHandler()
    }

    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = NSAlert(); a.messageText = m; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
        completionHandler(a.runModal() == .alertFirstButtonReturn)
    }

    // MARK: Plain's server: started with the app, stopped with it

    private func startServer() {
        reachable { up in
            if !up { self.spawnServer() }
            var tries = 0
            Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { t in
                tries += 1
                self.reachable { ok in
                    if ok { t.invalidate(); self.web.load(URLRequest(url: Host.url)) }
                    else if tries > 160 { t.invalidate(); self.web.loadHTMLString(self.page("It didn't start.<br>The log is at \(Host.logPath)"), baseURL: nil) }
                }
            }
        }
    }

    private func spawnServer() {
        guard FileManager.default.fileExists(atPath: Host.startScript) else {
            web.loadHTMLString(page("Plain's code isn't at \(Host.source)."), baseURL: nil); return
        }
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attr, 0)   // its own group, so quitting stops every child
        var fa: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fa)
        posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&fa, 1, Host.logPath, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        posix_spawn_file_actions_adddup2(&fa, 1, 2)
        var env = ProcessInfo.processInfo.environment
        env["HOME"] = Host.home
        // Plain's bots reach the engine through these (the Mac connector).
        env["RAKAZO_MAC_TOOLS_DIR"] = PlainPaths.directory.path
        env["RAKAZO_MAC_BOT"] = MCPBridge.rakazoID
        let argv = ["/bin/zsh", Host.startScript].map { strdup($0) } + [nil]
        let envp = env.map { strdup("\($0)=\($1)") } + [nil]
        posix_spawn(&server, "/bin/zsh", &fa, &attr, argv, envp)
        posix_spawnattr_destroy(&attr)
        posix_spawn_file_actions_destroy(&fa)
    }

    private func stopServer() {
        guard server > 0 else { return }
        kill(-server, SIGTERM)
        for _ in 0..<40 { if kill(-server, 0) != 0 { return }; usleep(100_000) }
        kill(-server, SIGKILL)
    }

    private func reachable(_ done: @escaping (Bool) -> Void) {
        var r = URLRequest(url: Host.url); r.timeoutInterval = 2
        URLSession.shared.dataTask(with: r) { _, resp, _ in
            DispatchQueue.main.async { done(resp is HTTPURLResponse) }
        }.resume()
    }

    // MARK: Menu

    private func menu() -> NSMenu {
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Plain"
        let main = NSMenu()
        func sub(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem(); let m = NSMenu(title: title)
            items.forEach(m.addItem); item.submenu = m; main.addItem(item)
        }
        func it(_ t: String, _ a: Selector?, _ k: String, _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k); i.keyEquivalentModifierMask = mods; return i
        }
        let reload = it("Reload", #selector(reloadPage), "r"); reload.target = self
        sub(name, [reload, .separator(), it("Hide \(name)", #selector(NSApplication.hide(_:)), "h"),
                   it("Quit \(name)", #selector(NSApplication.terminate(_:)), "q")])
        sub("Edit", [it("Undo", Selector(("undo:")), "z"), it("Redo", Selector(("redo:")), "z", [.command, .shift]), .separator(),
                     it("Cut", #selector(NSText.cut(_:)), "x"), it("Copy", #selector(NSText.copy(_:)), "c"),
                     it("Paste", #selector(NSText.paste(_:)), "v"), it("Select All", #selector(NSText.selectAll(_:)), "a")])
        sub("Window", [it("Close", #selector(NSWindow.performClose(_:)), "w"), it("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")])
        return main
    }

    @objc private func reloadPage() { web.reload() }
}

/// Logs the other hosts the app window's page tried to reach (Local-only blocks them).
final class EgressReporter: NSObject, WKScriptMessageHandler {
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let host = m.body as? String, LocalOnly.on else { return }
        LocalOnly.logBlocked(host: host)
    }
}
