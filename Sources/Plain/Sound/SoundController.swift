import AppKit
import AVFoundation
import Combine

/// Layers that play together: a SomaFM station (music), an ambience (noise or nature, generated), and a
/// place (a recording of a café, an office, a train), which can sit under the rain.
/// What the controller drives, so its rules can be checked without making a sound (`--selftest`).
protocol RadioOutput: AnyObject {
    var onStatus: ((String) -> Void)? { get set }
    var isPlaying: Bool { get }
    func play(_ station: Station)
    func fade(to target: Float, over seconds: Double, then done: (() -> Void)?)
    func pause()
    func stop()
}
extension RadioOutput { func fade(to target: Float, over seconds: Double) { fade(to: target, over: seconds, then: nil) } }

protocol NoiseOutput: AnyObject {
    var isRunning: Bool { get }
    func play(_ kind: NoiseKind)
    func setKind(_ kind: NoiseKind)
    func setGain(_ gain: Double, over seconds: Double)
    func stop()
}

protocol PlaceOutput: AnyObject {
    var onStatus: ((String) -> Void)? { get set }
    func play(_ p: SoundPlace, volume: Float, fade: TimeInterval)
    func pause(fade: TimeInterval)
    func setVolume(_ v: Float, fade: TimeInterval)
    func stop(fade: TimeInterval)
    func ensure(_ p: SoundPlace, done: @escaping (URL?) -> Void)
}

extension RadioPlayer: RadioOutput {}
extension NoiseEngine: NoiseOutput {}
extension PlacePlayer: PlaceOutput {}

/// Layers that play together: a SomaFM station (music), an ambience (noise or nature, generated), and a
/// place (a recording of a café, an office, a train), which can sit under the rain.
/// The place and the ambience form the background: they pause, play and stop together, apart from the music.
final class SoundController: ObservableObject {
    private let d: UserDefaults

    /// Station id, or nil for no music.
    @Published var station: String? {
        didSet { guard !previewing else { return }; d.set(station ?? "", forKey: "sound.station"); if station != oldValue { musicChanged(from: oldValue) } }
    }
    /// Noise or nature sound, or nil for none.
    @Published var ambience: NoiseKind? {
        didSet { guard !previewing else { return }; d.set(ambience?.rawValue ?? "", forKey: "sound.ambience"); if ambience != oldValue { ambienceChanged() } }
    }
    /// A recorded place, by id, or nil.
    @Published var place: String? {
        didSet { guard !previewing else { return }; d.set(place ?? "", forKey: "sound.place"); if place != oldValue { placeChanged() } }
    }
    @Published var placeVolume: Double { didSet { d.set(placeVolume, forKey: "sound.placeVolume"); if backgroundOn { places.setVolume(Float(placeVolume), fade: 0.15) } } }
    /// Downloading a place, or why it couldn't.
    @Published private(set) var placeStatus = ""
    private let places: PlaceOutput
    var currentPlace: SoundPlace? { place.flatMap(SoundPlace.named) }

    @Published var musicVolume: Double { didSet { d.set(musicVolume, forKey: "sound.musicVolume"); if musicOn { radio.fade(to: Float(musicVolume), over: 0.15) } } }
    @Published var ambienceVolume: Double { didSet { d.set(ambienceVolume, forKey: "sound.ambienceVolume"); if backgroundOn && ambience != nil { noise.setGain(ambienceVolume, over: 0.15) } } }
    /// The session's sound is on (some layer can be heard).
    @Published private(set) var isPlaying = false
    /// The music layer is paused on its own (the background keeps going).
    @Published private(set) var musicPaused = false
    /// The place and ambience are paused (the music keeps going).
    @Published private(set) var backgroundPaused = false
    @Published private(set) var status = ""

    /// PLAIN_TEST_MUTE: everything runs (engine, streams) but nothing is heard.
    // (muting lives in NoiseEngine and RadioPlayer)
    private let noise: NoiseOutput
    private let radio: RadioOutput
    private let chimeEngine = AVAudioEngine()
    private let chimeNode = AVAudioPlayerNode()
    private var chimeReady = false

    init(defaults: UserDefaults = .standard, radio: RadioOutput = RadioPlayer(), noise: NoiseOutput = NoiseEngine(), places: PlaceOutput = PlacePlayer()) {
        d = defaults
        self.radio = radio
        self.noise = noise
        self.places = places
        let st = defaults.string(forKey: "sound.station") ?? "sonicuniverse"
        station = st.isEmpty ? nil : st
        let amb = defaults.string(forKey: "sound.ambience") ?? "rain"
        ambience = NoiseKind(rawValue: amb)
        musicVolume = defaults.object(forKey: "sound.musicVolume") as? Double ?? 0.55
        ambienceVolume = defaults.object(forKey: "sound.ambienceVolume") as? Double ?? 0.3
        let pl = defaults.string(forKey: "sound.place") ?? ""
        place = pl.isEmpty ? nil : pl
        placeVolume = defaults.object(forKey: "sound.placeVolume") as? Double ?? 0.45
        radio.onStatus = { [weak self] s in self?.status = s }
        places.onStatus = { [weak self] s in self?.placeStatus = s }
    }

    /// Snapshots: set what's chosen and playing without sound, downloads or saving.
    private var previewing = false
    func preview(station: String?, place: String?, ambience: NoiseKind?, playing: Bool, musicPaused: Bool = false, backgroundPaused: Bool = false) {
        previewing = true
        defer { previewing = false }
        self.station = station
        self.place = place
        self.ambience = ambience
        isPlaying = playing
        self.musicPaused = musicPaused
        self.backgroundPaused = backgroundPaused
    }

    /// For test reports: is audio really flowing?
    var debugState: String {
        "playing=\(isPlaying) music=\(station ?? "-") musicOn=\(musicOn) radio=\(radio.isPlaying) radioStatus=\(status) ambience=\(ambience?.rawValue ?? "-") place=\(place ?? "-") backgroundOn=\(backgroundOn) engine=\(noise.isRunning)"
    }

    var currentStation: Station? { station.flatMap { id in Station.all.first { $0.id == id } } }
    var musicOn: Bool { isPlaying && station != nil && !musicPaused }
    /// A place or an ambience is chosen.
    var hasBackground: Bool { ambience != nil || currentPlace != nil }
    var backgroundOn: Bool { isPlaying && hasBackground && !backgroundPaused }
    var hasAnything: Bool { station != nil || hasBackground }
    /// Some chosen layer isn't paused, so starting would be heard.
    private var anyUnpaused: Bool { (station != nil && !musicPaused) || (hasBackground && !backgroundPaused) }

    /// "Sonic Universe + Busy café + Rain"
    var summary: String {
        let parts = [currentStation?.name, currentPlace?.name, ambience?.label].compactMap { $0 }
        return parts.isEmpty ? "Silence" : parts.joined(separator: " + ")
    }

    /// "Busy café + Rain"
    var backgroundSummary: String {
        let parts = [currentPlace?.name, ambience?.label].compactMap { $0 }
        return parts.isEmpty ? "No background" : parts.joined(separator: " + ")
    }

    /// Starts the layers that aren't paused, from silence. `fresh` (a new session) unpauses both.
    func fadeIn(seconds: Double = 4, fresh: Bool = false) {
        guard hasAnything else { return }
        // Everything was paused by hand: starting again brings it all back.
        if fresh || !anyUnpaused { musicPaused = false; backgroundPaused = false }
        isPlaying = true
        if !backgroundPaused { startBackground(seconds: seconds) }
        if let st = currentStation, !musicPaused {
            radio.play(st)
            radio.fade(to: Float(musicVolume), over: seconds)
        }
    }

    func fadeOut(seconds: Double = 3) {
        guard isPlaying else { return }
        isPlaying = false
        noise.setGain(0, over: seconds)
        places.stop(fade: seconds)
        radio.fade(to: 0, over: seconds) { [weak self] in
            guard let self, !self.isPlaying else { return }
            self.radio.pause()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.3) { [weak self] in
            guard let self, !self.isPlaying else { return }
            self.noise.stop()
        }
    }

    func toggle() { isPlaying ? fadeOut(seconds: 1.2) : fadeIn(seconds: 1.5) }

    /// Play/pause the song without touching the background.
    func toggleMusic() {
        if station == nil {
            station = Station.all[0].id
            if isPlaying { return }   // musicChanged has started it
        }
        if !isPlaying {
            // From silence, only the music starts.
            musicPaused = false
            backgroundPaused = true
            fadeIn(seconds: 1.2)
            return
        }
        musicPaused.toggle()
        if musicPaused {
            radio.fade(to: 0, over: 0.8) { [weak self] in if self?.musicPaused == true { self?.radio.pause() } }
            settleIfSilent()
        } else if let st = currentStation {
            radio.play(st)
            radio.fade(to: Float(musicVolume), over: 1.2)
        }
    }

    /// Play/pause the place and ambience together, without touching the music.
    func toggleBackground() {
        guard hasBackground else { return }
        if !isPlaying {
            backgroundPaused = false
            musicPaused = true
            fadeIn(seconds: 1.2)
            return
        }
        backgroundPaused.toggle()
        if backgroundPaused {
            noise.setGain(0, over: 0.8)
            places.pause(fade: 0.8)
            settleIfSilent()
        } else {
            startBackground(seconds: 1.2)
        }
    }

    /// Clears the place and the ambience; the music plays on.
    func stopBackground() {
        place = nil
        ambience = nil
        backgroundPaused = false
    }

    /// Skips to the next station in the list, from the last back to the first.
    func nextStation() { stepStation(1) }

    /// Back to the previous station, from the first around to the last.
    func previousStation() { stepStation(-1) }

    private func stepStation(_ by: Int) {
        let all = Station.all
        let i = station.flatMap { id in all.firstIndex { $0.id == id } } ?? (by > 0 ? -1 : 0)
        station = all[((i + by) % all.count + all.count) % all.count].id
    }

    private func startBackground(seconds: Double) {
        if let k = ambience {
            noise.setGain(0, over: 0.01)
            noise.play(k)
            noise.setGain(ambienceVolume, over: seconds)
        }
        if let p = currentPlace { places.play(p, volume: Float(placeVolume), fade: seconds) }
    }

    /// Nothing left to hear: the sound as a whole goes quiet, so play buttons read right.
    private func settleIfSilent() {
        if isPlaying && !anyUnpaused { fadeOut(seconds: 0.8) }
    }

    private func musicChanged(from old: String?) {
        guard isPlaying else { return }
        radio.stop()
        musicPaused = false
        if let st = currentStation {
            radio.play(st)
            radio.fade(to: Float(musicVolume), over: 1.2)
        } else {
            settleIfSilent()
        }
    }

    private func placeChanged() {
        if let p = currentPlace {
            if isPlaying {
                // Picking a place means hearing it, so a paused background comes back with it.
                if backgroundPaused { backgroundPaused = false; startBackground(seconds: 1.2) }
                else { places.play(p, volume: Float(placeVolume), fade: 1.2) }
            } else { places.ensure(p) { _ in } }     // fetch it now, so it's ready
        } else {
            places.stop(fade: 1)
            settleIfSilent()
        }
    }

    func addOwnPlaces() {
        if let first = PlacePlayer.addOwn().first { objectWillChange.send(); place = first.id }
    }

    private func ambienceChanged() {
        guard isPlaying else { return }
        if let k = ambience {
            if backgroundPaused { backgroundPaused = false; startBackground(seconds: 0.8); return }
            if noise.isRunning { noise.setKind(k) } else { noise.play(k) }
            noise.setGain(ambienceVolume, over: 0.8)
        } else {
            noise.setGain(0, over: 0.8)
            settleIfSilent()
        }
    }

    // MARK: Chime

    /// A soft two-note bell, synthesised.
    func chime() {
        let rate = 44_100.0
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
        if !chimeReady {
            chimeEngine.attach(chimeNode)
            chimeEngine.connect(chimeNode, to: chimeEngine.mainMixerNode, format: format)
            chimeReady = true
        }
        let seconds = 2.6
        let frames = AVAudioFrameCount(seconds * rate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return }
        buffer.frameLength = frames
        let notes: [(Double, Double)] = [(659.25, 0), (987.77, 0.22)] // E5 then B5
        for ch in 0..<2 {
            let data = buffer.floatChannelData![ch]
            for i in 0..<Int(frames) {
                let t = Double(i) / rate
                var v = 0.0
                for (f, start) in notes where t >= start {
                    let tt = t - start
                    let env = min(1, tt * 80) * exp(-tt * 2.4)
                    v += env * (sin(2 * .pi * f * tt) * 0.6 + sin(2 * .pi * f * 2.01 * tt) * 0.18 + sin(2 * .pi * f * 3.0 * tt) * 0.06)
                }
                data[i] = Float(v * 0.22)
            }
        }
        do {
            if !chimeEngine.isRunning { try chimeEngine.start() }
            chimeNode.scheduleBuffer(buffer, at: nil, options: .interrupts)
            chimeNode.play()
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.5) { [weak self] in
                self?.chimeNode.stop()
                self?.chimeEngine.stop()
            }
        } catch {
            NSSound(named: "Glass")?.play()
        }
    }
}
