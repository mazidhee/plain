import AVFoundation
import Foundation
import Speech

/// Who the agent is: the name the user gave it, what it calls them, how it talks, and its voice.
struct AgentIdentity: Codable, Equatable {
    var name = "Wren"
    /// What it calls the user. Empty until they say.
    var userName = ""
    var tone: Tone = .warm
    /// Anything else about how it should talk, in the user's words.
    var style = ""
    /// An `AVSpeechSynthesisVoice` identifier; nil is the system's default voice.
    var voice: String?
    /// Reads its replies aloud in the app.
    var speaks = false

    enum Tone: String, Codable, CaseIterable {
        case warm, brief, playful
        var title: String { rawValue.capitalized }
        var prompt: String {
            switch self {
            case .warm: return "Warm and plain, like a capable friend who has their back."
            case .brief: return "Brief and direct. No pleasantries; just what they need."
            case .playful: return "Light and a little playful, never at the cost of being useful."
            }
        }
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decode(String.self, forKey: .name)) ?? "Wren"
        userName = (try? c.decode(String.self, forKey: .userName)) ?? ""
        tone = (try? c.decode(Tone.self, forKey: .tone)) ?? .warm
        style = (try? c.decode(String.self, forKey: .style)) ?? ""
        voice = try? c.decode(String.self, forKey: .voice)
        speaks = (try? c.decode(Bool.self, forKey: .speaks)) ?? false
    }

    var displayName: String { name.trimmingCharacters(in: .whitespaces).isEmpty ? "Wren" : name.trimmingCharacters(in: .whitespaces) }

    /// Puts the agent's name and the user's into a system prompt written for Wren, and adds how to talk.
    func system(_ base: String) -> String {
        var s = base.replacingOccurrences(of: "Wren", with: displayName)
        let who = userName.isEmpty ? "" : " The user's name is \(userName); use it now and then, not in every message."
        s += "\nVoice: \(tone.prompt)\(who)" + (style.isEmpty ? "" : " They asked: \(style)")
        return s
    }
}

/// Reads the agent's replies aloud.
final class Speaker {
    static let shared = Speaker()
    private let synth = AVSpeechSynthesizer()

    /// English voices, the better-sounding ones first.
    static var voices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") }
            .sorted { ($0.quality.rawValue, $0.name) > ($1.quality.rawValue, $1.name) }
    }

    static func label(_ v: AVSpeechSynthesisVoice) -> String {
        let quality = v.quality == .premium ? " (premium)" : v.quality == .enhanced ? " (enhanced)" : ""
        let region = Locale.current.localizedString(forRegionCode: String(v.language.suffix(2))) ?? v.language
        return "\(v.name), \(region)\(quality)"
    }

    func say(_ text: String, voice: String?) {
        synth.stopSpeaking(at: .immediate)
        let u = AVSpeechUtterance(string: text)
        u.voice = voice.flatMap { AVSpeechSynthesisVoice(identifier: $0) } ?? AVSpeechSynthesisVoice(language: "en-GB")
        u.rate = AVSpeechUtteranceDefaultSpeechRate * 1.04
        synth.speak(u)
    }

    func stop() { synth.stopSpeaking(at: .immediate) }
}

/// Talking instead of typing: the microphone, transcribed on the Mac as you speak.
final class Listener: ObservableObject {
    @Published private(set) var listening = false
    @Published private(set) var problem: String?
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silence: Timer?

    /// Starts listening; `heard` gets the words so far, `done` the final text.
    func start(heard: @escaping (String) -> Void, done: @escaping (String) -> Void) {
        problem = nil
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    self.problem = "Allow Speech Recognition for Plain in System Settings → Privacy & Security."
                    return
                }
                self.begin(heard: heard, done: done)
            }
        }
    }

    private func begin(heard: @escaping (String) -> Void, done: @escaping (String) -> Void) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-GB")) ?? SFSpeechRecognizer(), recognizer.isAvailable else {
            problem = "Speech recognition isn't available right now."
            return
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        request = req
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buf, _ in req.append(buf) }
        engine.prepare()
        do { try engine.start() } catch {
            problem = "Plain can't use the microphone. Allow it in System Settings → Privacy & Security."
            return
        }
        listening = true
        var latest = ""
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let r = result {
                    latest = r.bestTranscription.formattedString
                    heard(latest)
                    // Two seconds of quiet ends it.
                    self.silence?.invalidate()
                    self.silence = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in self?.stop() }
                }
                if error != nil || result?.isFinal == true {
                    let wasListening = self.listening
                    self.finish()
                    if wasListening || result?.isFinal == true { done(latest) }
                }
            }
        }
    }

    func stop() { request?.endAudio() }

    private func finish() {
        silence?.invalidate()
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request = nil
        task = nil
        listening = false
    }
}
