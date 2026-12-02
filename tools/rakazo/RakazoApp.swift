import Cocoa
import WebKit

// Rakazo as a normal Mac app: opening it starts Rakazo (from ~/Documents/code/rakazo) and shows it in its
// own window; quitting it stops Rakazo. Nothing keeps running after you quit.
let home = FileManager.default.homeDirectoryForCurrentUser.path
let startScript = home + "/Documents/code/rakazo/.tools/start.sh"
let logPath = home + "/Library/Logs/rakazo-dev.log"
let appURL = URL(string: "http://127.0.0.1:5173")!

final class App: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate {
    var window: NSWindow!
    var web: WKWebView!
    var pid: pid_t = 0
    var timer: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()
        web = WKWebView(frame: .zero, configuration: cfg)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 840),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "Rakazo"
        window.titlebarAppearsTransparent = true
        window.contentView = web
        window.setFrameAutosaveName("RakazoMain")
        if window.frame.origin == .zero { window.center() }
        window.makeKeyAndOrderFront(nil)
        buildMenu()
        web.loadHTMLString(waitingPage, baseURL: nil)
        up { ok in
            if !ok { self.start() }
            self.waitUntilUp()
        }
    }

    func start() {
        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP))
        posix_spawnattr_setpgroup(&attr, 0)   // its own group, so quitting stops every child
        var fa: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fa)
        posix_spawn_file_actions_addopen(&fa, 1, logPath, O_WRONLY | O_CREAT | O_APPEND, 0o644)
        posix_spawn_file_actions_adddup2(&fa, 1, 2)
        let args = ["/bin/zsh", startScript]
        var cargs = args.map { strdup($0) } + [nil]
        var env = ProcessInfo.processInfo.environment
        env["HOME"] = home
        var cenv = env.map { strdup("\($0)=\($1)") } + [nil]
        posix_spawn(&pid, "/bin/zsh", &fa, &attr, &cargs, &cenv)
        posix_spawnattr_destroy(&attr); posix_spawn_file_actions_destroy(&fa)
    }

    func up(_ done: @escaping (Bool) -> Void) {
        var r = URLRequest(url: appURL); r.timeoutInterval = 2
        URLSession.shared.dataTask(with: r) { _, resp, _ in
            DispatchQueue.main.async { done((resp as? HTTPURLResponse) != nil) }
        }.resume()
    }

    func waitUntilUp() {
        var tries = 0
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { t in
            tries += 1
            self.up { ok in
                if ok { t.invalidate(); self.web.load(URLRequest(url: appURL)) }
                else if tries > 120 { t.invalidate(); self.web.loadHTMLString(self.failedPage, baseURL: nil) }
            }
        }
    }

    func applicationWillTerminate(_ n: Notification) {
        guard pid > 0 else { return }
        kill(-pid, SIGTERM)
        for _ in 0..<30 { if kill(-pid, 0) != 0 { return }; usleep(100_000) }
        kill(-pid, SIGKILL)
    }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil); return true
    }

    // Links to other sites open in your browser; Rakazo's own pages stay here.
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if let u = a.request.url, let h = u.host, h != "127.0.0.1", h != "localhost", a.navigationType == .linkActivated {
            NSWorkspace.shared.open(u); return decisionHandler(.cancel)
        }
        decisionHandler(.allow)
    }

    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = a.request.url { NSWorkspace.shared.open(u) }
        return nil
    }

    func webView(_ w: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = p.allowsMultipleSelection
        panel.begin { completionHandler($0 == .OK ? panel.urls : nil) }
    }

    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Reload", action: #selector(reload), keyEquivalent: "r")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Rakazo", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Rakazo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        let winItem = NSMenuItem(); main.addItem(winItem)
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winItem.submenu = win
        NSApp.mainMenu = main
    }

    @objc func reload() { web.reload() }

    let waitingPage = """
    <html><body style="margin:0;height:100vh;display:grid;place-items:center;background:Canvas;color:CanvasText;font:15px -apple-system;color-scheme:light dark">
    <div style="opacity:.6">Starting Rakazo…</div></body></html>
    """
    var failedPage: String { """
    <html><body style="margin:0;height:100vh;display:grid;place-items:center;background:Canvas;color:CanvasText;font:15px -apple-system;color-scheme:light dark">
    <div style="text-align:center;opacity:.7">Rakazo didn't start.<br>The log is at \(logPath)</div></body></html>
    """ }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
