import AppKit
import Carbon
import AVFoundation
import Speech
import SwiftUI

/// Talking to the agent from anywhere: hold nothing, just press ⌥Space (or say "Hey Wren"), speak, and it
/// does it, answering out loud. What you say goes to the voice bot, which can use apps, the shell and
/// the screen, behind the same approvals as every bot.
final class VoiceController: ObservableObject {
    static let shared = VoiceController()

    enum Phase: Equatable { case idle, listening, working, answered, needsYou }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var heard = ""
    @Published private(set) var answer = ""
    @Published private(set) var step = ""
    @Published var wakeOn = UserDefaults.standard.bool(forKey: "voiceWake") { didSet { UserDefaults.standard.set(wakeOn, forKey: "voiceWake"); wakeOn ? wake.start() : wake.stop() } }

    private let listener = Listener()
    private lazy var wake: WakeListener = {
        let w = WakeListener { [weak self] said in self?.start(fromWake: true, said: said) }
        w.onStatus = { [weak self] st in self?.wakeStatus = st }
        return w
    }()
    /// For Settings: whether it's listening for its name, or why not.
    @Published private(set) var wakeStatus = "Off"
    private var panel: NSPanel?
    private var hotKey: HotKey?
    private var watch: Timer?
    private var since = 0
    private var hide: DispatchWorkItem?
    private var harness: Harness { Harness.shared }

    /// The shortcut that starts talking; nil is off.
    @Published private(set) var shortcut: Shortcut?

    func install() {
        let saved = UserDefaults.standard.data(forKey: "voiceShortcut")
        let s: Shortcut? = saved == nil ? .voiceDefault : (try? JSONDecoder().decode(Shortcut?.self, from: saved!)) ?? nil
        _ = setShortcut(s)
        if wakeOn { wake.start() }
    }

    /// Claims the shortcut. If macOS or another app already has it, says which and keeps the old one.
    func setShortcut(_ s: Shortcut?) -> String? {
        if let s, let taken = s.conflict, !s.label.isEmpty { return "\(taken), so pressing it could open that instead. Pick another, or change it there first." }
        let old = shortcut
        hotKey = nil
        guard let s else {
            shortcut = nil
            UserDefaults.standard.set(try? JSONEncoder().encode(Shortcut?.none), forKey: "voiceShortcut")
            return nil
        }
        if let hk = HotKey(keyCode: s.keyCode, modifiers: s.modifiers, action: { [weak self] in self?.toggle() }) {
            hotKey = hk
            shortcut = s
            UserDefaults.standard.set(try? JSONEncoder().encode(Optional(s)), forKey: "voiceShortcut")
            return nil
        }
        // Taken by another app: put the old one back.
        if let o = old { hotKey = HotKey(keyCode: o.keyCode, modifiers: o.modifiers) { [weak self] in self?.toggle() } }
        return "Another app already uses \(s.label), so Plain can't have it. Try another."
    }

    func toggle() {
        switch phase {
        case .listening: listener.stop()
        case .idle, .answered: start(fromWake: false)
        case .working, .needsYou: show()
        }
    }

    func start(fromWake: Bool, said: String = "") {
        hide?.cancel()
        wake.pause()
        Speaker.shared.stop()
        heard = ""; answer = ""; step = ""
        phase = .listening
        show()
        if fromWake { NSSound(named: "Tink")?.play() }
        // "Hey Wren, play some music": already said, so go straight to it.
        if said.split(separator: " ").count >= 2 { heardAll(said); return }
        listener.start(heard: { [weak self] t in self?.heard = t }, done: { [weak self] t in self?.heardAll(t) })
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            if let p = self?.listener.problem { self?.answer = p; self?.phase = .answered; self?.wake.resume() }
        }
    }

    private func heardAll(_ text: String) {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // "Hey Wren, play…" → "play…"
        let name = harness.planner?.identity.displayName.lowercased() ?? "wren"
        for lead in ["hey \(name)", "ok \(name)", name] where t.lowercased().hasPrefix(lead) {
            t = String(t.dropFirst(lead.count)).trimmingCharacters(in: CharacterSet(charactersIn: " ,.").union(.whitespaces))
        }
        guard !t.isEmpty else { close(); return }
        heard = t
        // Answering a question it asked: "yes" / "no".
        let word = t.lowercased().trimmingCharacters(in: .punctuationCharacters)
        let yes = ["yes", "yeah", "allow", "go ahead", "do it", "sure"], no = ["no", "nope", "deny", "don't", "dont"]
        if yes.contains(word) || no.contains(word), let r = harness.decideLatest(allow: yes.contains(word)) {
            answer = r; phase = .working; follow(); return
        }
        let b = harness.hands()
        since = harness.threads[b.id]?.count ?? 0
        harness.send(t + "\n(Said out loud; answer in one or two sentences.)", to: b.id)
        phase = .working
        follow()
    }

    /// Watches the voice bot until it answers, then says the answer.
    private func follow() {
        watch?.invalidate()
        watch = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            guard let self else { return }
            let events = Array((self.harness.threads[Harness.handsID] ?? []).dropFirst(self.since))
            if let last = events.last(where: { $0.kind == .tool }) { self.step = last.text }
            if self.harness.needsYou(Harness.handsID) {
                if self.phase != .needsYou, let card = events.last(where: { $0.kind == .approval && $0.decision == nil }) {
                    self.phase = .needsYou
                    self.answer = "Can I \(card.text)? \(card.reason ?? "")"
                    Speaker.shared.say("Can I \(card.text)?", voice: self.harness.planner?.identity.voice)
                    self.show()
                }
                return
            }
            if self.phase == .needsYou { self.phase = .working }
            guard !self.harness.isWorking(Harness.handsID), events.contains(where: { $0.kind == .result || $0.kind == .error }) else { return }
            self.watch?.invalidate()
            let said = events.last(where: { $0.kind == .text })?.text ?? events.last(where: { $0.kind == .error })?.text ?? "Done."
            self.answer = said
            self.phase = .answered
            Speaker.shared.say(said, voice: self.harness.planner?.identity.voice)
            self.wake.resume()
            let h = DispatchWorkItem { [weak self] in if self?.phase == .answered { self?.close() } }
            self.hide = h
            DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: h)
        }
    }

    func allow(_ ok: Bool) {
        _ = harness.decideLatest(allow: ok)
        phase = .working
    }

    func stopWork() { harness.stop(Harness.handsID); close() }

    func openChat() {
        harness.selected = Harness.handsID
        if let url = URL(string: "plain://bots?id=\(Harness.handsID)") { NSWorkspace.shared.open(url) }
        close()
    }

    // MARK: The panel

    private func show() {
        let host = NSHostingView(rootView: VoicePanelView(voice: self, harness: harness))
        let p = panel ?? {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 160), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.level = .floating; p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isMovableByWindowBackground = true
            panel = p
            return p
        }()
        if p.contentView == nil || !(p.contentView is NSHostingView<VoicePanelView>) { p.contentView = host }
        if let screen = NSScreen.main {
            let f = screen.visibleFrame
            p.setFrame(NSRect(x: f.maxX - 440, y: f.maxY - 190, width: 420, height: 170), display: true)
        }
        p.orderFrontRegardless()
    }

    func close() {
        watch?.invalidate()
        if phase == .listening { listener.stop() }
        phase = .idle
        panel?.orderOut(nil)
        wake.resume()
    }
}

struct VoicePanelView: View {
    @ObservedObject var voice: VoiceController
    @ObservedObject var harness: Harness

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(P.lamp.opacity(voice.phase == .listening ? 0.25 : 0.12)).frame(width: 34, height: 34)
                        .scaleEffect(voice.phase == .listening ? 1.15 : 1)
                        .animation(voice.phase == .listening ? .easeInOut(duration: 0.7).repeatForever() : .default, value: voice.phase)
                    Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundStyle(P.lamp)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(P.dim)
                    Text(voice.heard.isEmpty ? (voice.phase == .listening ? "Go ahead" : "") : voice.heard)
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(P.cream).lineLimit(2)
                }
                Spacer()
                Button { voice.close() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(P.dim).frame(width: 22, height: 22) }
                    .buttonStyle(.plain).help("Close (the task carries on)")
            }
            if voice.phase == .working && !voice.step.isEmpty {
                HStack(spacing: 8) { Spinner(); Text(voice.step).font(.system(size: 12.5)).foregroundStyle(P.dust).lineLimit(1) }
            }
            if !voice.answer.isEmpty && voice.phase != .working {
                Text(voice.answer).font(.system(size: 13)).foregroundStyle(P.cream).lineLimit(4).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                switch voice.phase {
                case .needsYou:
                    PButton("Allow", .primary) { voice.allow(true) }
                    PButton("Don't", .quiet) { voice.allow(false) }
                case .working:
                    PButton("Stop", .quiet) { voice.stopWork() }
                default: EmptyView()
                }
                Spacer()
                PButton("Open chat", .quiet) { voice.openChat() }
            }
        }
        .padding(16)
        .frame(width: 420, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(P.ink1))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(voice.phase == .needsYou ? P.lamp.opacity(0.5) : P.rule2))
        .preferredColorScheme(P.scheme)
    }

    private var icon: String {
        switch voice.phase {
        case .listening: return "waveform"
        case .working: return "ellipsis"
        case .needsYou: return "hand.raised.fill"
        default: return "checkmark"
        }
    }

    private var title: String {
        let name = harness.planner?.identity.displayName ?? "Wren"
        switch voice.phase {
        case .listening: return "\(name) is listening"
        case .working: return "\(name) is on it"
        case .needsYou: return "\(name) needs your OK"
        default: return name
        }
    }
}

/// Listens for "Hey Wren". On this Mac when it can (on-device recognition); otherwise Apple's speech service.
/// Recognition requests are restarted every minute.
final class WakeListener {
    private let found: (String) -> Void
    /// After the name: the rest of what was said, until a pause.
    private var capturing: String?
    private var quiet: Timer?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var restart: Timer?
    private var wanted = false
    private var paused = false
    /// What's happening, for Settings: "Listening", or why not.
    var onStatus: ((String) -> Void)?

    init(found: @escaping (String) -> Void) { self.found = found }

    func start() {
        wanted = true
        onStatus?("Starting…")
        SFSpeechRecognizer.requestAuthorization { s in
            DispatchQueue.main.async {
                guard s == .authorized else { self.onStatus?("Allow Speech Recognition for Plain in System Settings → Privacy & Security."); return }
                AVCaptureDevice.requestAccess(for: .audio) { ok in
                    DispatchQueue.main.async {
                        guard ok else { self.onStatus?("Allow the microphone for Plain in System Settings → Privacy & Security."); return }
                        self.begin()
                    }
                }
            }
        }
    }

    func stop() { wanted = false; end(); onStatus?("Off") }
    func pause() { paused = true; end() }
    func resume() { paused = false; if wanted { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.begin() } } }

    private var name: String { Harness.shared.planner?.identity.displayName.lowercased() ?? "wren" }

    /// "hey wren", "hey ren", "a wren", "hey rin": close enough to the name after a greeting.
    func heard(_ text: String) -> Bool { after(text) != nil }

    /// What came after "hey <name>", or nil if it wasn't said.
    func after(_ text: String) -> String? {
        let words = text.split(separator: " ").map(String.init)
        let clean = words.map { $0.lowercased().filter { $0.isLetter || $0.isNumber } }
        for (i, w) in clean.enumerated() where ["hey", "hi", "ok", "okay", "a", "hay"].contains(w) && i + 1 < clean.count {
            if Self.close(clean[i + 1], name) { return words.dropFirst(i + 2).joined(separator: " ") }
        }
        return nil
    }

    static func close(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        let x = Array(a), y = Array(b)
        guard abs(x.count - y.count) <= 2 else { return false }
        var d = Array(0...y.count)
        for i in 1...max(1, x.count) where !x.isEmpty {
            var prev = d[0]; d[0] = i
            for j in 1...max(1, y.count) where !y.isEmpty {
                let t = d[j]
                d[j] = min(d[j] + 1, d[j - 1] + 1, prev + (x[i - 1] == y[j - 1] ? 0 : 1))
                prev = t
            }
        }
        return d[y.count] <= (b.count <= 3 ? 1 : 2)
    }

    private func begin() {
        guard wanted, !paused, task == nil else { return }
        let r = [Locale(identifier: "en-GB"), Locale(identifier: "en-US"), Locale.current].lazy.compactMap { SFSpeechRecognizer(locale: $0) }.first { $0.isAvailable }
        guard let r else { onStatus?("Speech recognition isn't available right now."); return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = r.supportsOnDeviceRecognition
        req.contextualStrings = ["hey \(name)", name]
        request = req
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { onStatus?("No microphone found."); return }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { b, _ in req.append(b) }
        engine.prepare()
        guard (try? engine.start()) != nil else { onStatus?("The microphone is busy."); return }
        onStatus?(r.supportsOnDeviceRecognition ? "Listening, on this Mac" : "Listening (through Apple's speech service; this Mac has no on-device model)")
        task = r.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let t = result?.bestTranscription.formattedString, let rest = self.after(t) {
                    // Keep listening until a pause, so "Hey Wren, play some music" is one go.
                    self.capturing = rest
                    self.quiet?.invalidate()
                    self.quiet = Timer.scheduledTimer(withTimeInterval: rest.isEmpty ? 0.9 : 1.6, repeats: false) { [weak self] _ in
                        guard let self else { return }
                        let said = self.capturing ?? ""
                        self.capturing = nil
                        self.end()
                        self.found(said)
                    }
                    return
                }
                if error != nil || result?.isFinal == true { self.end(); self.resume() }
            }
        }
        restart?.invalidate()
        restart = Timer.scheduledTimer(withTimeInterval: 50, repeats: false) { [weak self] _ in self?.end(); self?.resume() }
    }

    private func end() {
        restart?.invalidate()
        quiet?.invalidate()
        task?.cancel(); task = nil
        request?.endAudio(); request = nil
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
    }
}
