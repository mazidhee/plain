import AppKit
import AVFoundation

/// Real places to work in: recordings of cafés, offices, trains and weather, looped under the music.
/// Each one is downloaded the first time it's played and kept in Plain's folder; your own sound files
/// can be added too. They play alongside the generated ambience, so café chatter and rain can mix.
struct SoundPlace: Identifiable, Equatable {
    var id: String
    var name: String
    var symbol: String
    /// Where to fetch it; nil for a sound the user added.
    var url: URL?
    var credit: String = ""

    /// Recordings that are public domain or CC0 (free to use without asking).
    static let catalog: [SoundPlace] = [
        SoundPlace(id: "cafe-busy", name: "Busy café", symbol: "cup.and.saucer.fill", url: URL(string: "https://archive.org/download/aporee_62936_72394/cafealdeburgh11224.mp3"), credit: "Café in Aldeburgh, UK. Public domain, from archive.org (Radio Aporee)."),
        SoundPlace(id: "cafe-quiet", name: "Quiet café", symbol: "cup.and.saucer", url: URL(string: "https://archive.org/download/aporee_20313_23631/quaycafe.mp3"), credit: "Soft voices, coffee machine and rain outside, Isle of Wight. Public domain, from archive.org (Radio Aporee)."),
        SoundPlace(id: "cafe-espresso", name: "Espresso bar", symbol: "mug.fill", url: URL(string: "https://archive.org/download/aporee_58999_67706/20221002BelgaapremTascam.mp3"), credit: "Beside the coffee machine, Café Belga, Brussels. Public domain, from archive.org (Radio Aporee)."),
        SoundPlace(id: "restaurant", name: "Restaurant", symbol: "fork.knife", url: URL(string: "https://archive.org/download/aporee_70132_81687/sGravenlandRestaurantWallahBinaural.mp3"), credit: "Dining room chatter, Netherlands (best on headphones). Public domain, from archive.org (Radio Aporee)."),
        SoundPlace(id: "office", name: "Office", symbol: "building.2", url: URL(string: "https://archive.org/download/aporee_66918_77427/baseca.mp3"), credit: "Open-plan office, Poznań. Public domain, from archive.org (Radio Aporee)."),
        SoundPlace(id: "library", name: "Library", symbol: "books.vertical", url: URL(string: "https://archive.org/download/aporee_43020_49043/BrookesLibraryStudySpace040219.mp3"), credit: "Study space, Oxford Brookes Library. Public domain, from archive.org (Radio Aporee)."),
        SoundPlace(id: "street", name: "City street", symbol: "car", url: URL(string: "https://archive.org/download/aporee_71842_83903/2026033113450605DR05ambientpovoavarzim.mp3"), credit: "Street ambience, Póvoa de Varzim. Public domain, from archive.org (Radio Aporee)."),
        SoundPlace(id: "train", name: "Train", symbol: "tram.fill", url: URL(string: "https://archive.org/download/aporee_48852_55618/FrankfurtAirportSBahnmainstation.mp3"), credit: "Frankfurt S-Bahn, airport to main station. Public domain, from archive.org (Radio Aporee)."),
        SoundPlace(id: "station", name: "Station hall", symbol: "building.columns", url: URL(string: "https://archive.org/download/aporee_57065_65273/20220613HallGareduMidiAmbeobinaural.mp3"), credit: "Gare du Midi, Brussels (best on headphones). Public domain, from archive.org (Radio Aporee)."),
        SoundPlace(id: "airport", name: "Airport gate", symbol: "airplane", url: URL(string: "https://archive.org/download/aporee_70652_82390/aereoportdallas2026010570328AM.mp3"), credit: "Gate A11, Dallas–Fort Worth. Public domain, from archive.org (Radio Aporee)."),
        SoundPlace(id: "window-rain", name: "Rain on a window", symbol: "cloud.rain", url: URL(string: "https://archive.org/download/aporee_66241_76587/RegenamFenster090120251515.mp3"), credit: "Windblown rain on glass, Mannheim. Public domain, from archive.org (Radio Aporee)."),
        SoundPlace(id: "thunder", name: "Thunderstorm", symbol: "cloud.bolt.rain", url: URL(string: "https://archive.org/download/aporee_60606_69649/orageJolimont2wav20230613172441.mp3"), credit: "Thunder, rain and wind, Toulouse. Public domain, from archive.org (Radio Aporee)."),
        SoundPlace(id: "forest", name: "Forest birds", symbol: "leaf", url: URL(string: "https://archive.org/download/aporee_72288_84416/SidobreboisLafontasse03.mp3"), credit: "Birdsong in the woods, Sidobre, France. Public domain, from archive.org (Radio Aporee)."),
        SoundPlace(id: "night", name: "Night crickets", symbol: "moon.stars", url: URL(string: "https://archive.org/download/aporee_70515_82219/FranceLaClapereNightCricketsOwlStereoBlumlein.mp3"), credit: "Crickets and an owl, Pyrenees. Public domain, from archive.org (Radio Aporee)."),
    ]

    /// Sounds the user added, from Plain's ambience folder.
    static var mine: [SoundPlace] {
        let fm = FileManager.default
        let dir = PlacePlayer.folder.appendingPathComponent("Mine", isDirectory: true)
        return ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted().map { f in
            SoundPlace(id: "mine:" + f, name: (f as NSString).deletingPathExtension, symbol: "music.note", url: nil)
        }
    }

    static var all: [SoundPlace] { catalog + mine }
    static func named(_ id: String) -> SoundPlace? { all.first { $0.id == id } }
}

/// Plays one place on a loop, fading in and out; downloads it first if needed.
final class PlacePlayer: NSObject, URLSessionDownloadDelegate {
    static var folder: URL {
        let d = PlainPaths.directory.appendingPathComponent("ambience", isDirectory: true)
        try? FileManager.default.createDirectory(at: d.appendingPathComponent("Mine", isDirectory: true), withIntermediateDirectories: true)
        return d
    }

    private var player: AVAudioPlayer?
    private var playing: String?
    private var target: Float = 0
    private var loopTimer: Timer?
    private var pauses = 0
    /// Field recordings don't loop cleanly: near the end a second copy fades in as the first fades out.
    private static let crossfade: TimeInterval = 4
    private var downloads: [String: (URLSessionDownloadTask, [(URL?) -> Void])] = [:]
    private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
    /// "Downloading Busy café… 40%", or a problem; empty when quiet.
    var onStatus: ((String) -> Void)?

    var isPlaying: Bool { player?.isPlaying ?? false }

    /// Where a place lives on disk, if it's there.
    static func file(_ p: SoundPlace) -> URL? {
        if p.id.hasPrefix("mine:") { return folder.appendingPathComponent("Mine").appendingPathComponent(String(p.id.dropFirst(5))) }
        guard let url = p.url else { return nil }
        let f = folder.appendingPathComponent("\(p.id).\(url.pathExtension.isEmpty ? "mp3" : url.pathExtension)")
        return FileManager.default.fileExists(atPath: f.path) ? f : nil
    }

    static func isDownloaded(_ p: SoundPlace) -> Bool { file(p) != nil }

    /// Starts a place at volume 0 and fades it to `volume`.
    func play(_ p: SoundPlace, volume: Float, fade: TimeInterval) {
        pauses += 1   // a pause still fading out won't stop this
        if playing == p.id, let player {
            if !player.isPlaying { player.play() }
            player.setVolume(volume, fadeDuration: fade)
            target = volume
            if let url = player.url { scheduleLoop(url) }
            return
        }
        stop(fade: 0.6)
        playing = p.id
        ensure(p) { [weak self] url in
            guard let self, self.playing == p.id else { return }
            guard let url, let pl = try? AVAudioPlayer(contentsOf: url) else {
                self.onStatus?("Couldn't play \(p.name).")
                return
            }
            pl.volume = 0
            pl.prepareToPlay()
            pl.play()
            pl.setVolume(volume, fadeDuration: fade)
            self.player = pl
            self.target = volume
            self.scheduleLoop(url)
            self.onStatus?("")
        }
    }

    func setVolume(_ v: Float, fade: TimeInterval) { target = v; player?.setVolume(v, fadeDuration: fade) }

    /// Starts the next copy a few seconds before this one ends, crossfading the two.
    private func scheduleLoop(_ url: URL) {
        loopTimer?.invalidate()
        guard let pl = player, pl.duration > Self.crossfade * 3 else { player?.numberOfLoops = -1; return }
        let wait = max(0.5, pl.duration - pl.currentTime - Self.crossfade)
        loopTimer = Timer.scheduledTimer(withTimeInterval: wait, repeats: false) { [weak self] _ in
            guard let self, let old = self.player, let next = try? AVAudioPlayer(contentsOf: url) else { return }
            next.volume = 0
            next.play()
            next.setVolume(self.target, fadeDuration: Self.crossfade)
            old.setVolume(0, fadeDuration: Self.crossfade)
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.crossfade + 0.2) { old.stop() }
            self.player = next
            self.scheduleLoop(url)
        }
    }

    /// Fades out and holds the spot; `play` with the same place picks up from there.
    func pause(fade: TimeInterval) {
        loopTimer?.invalidate()
        guard let pl = player else { playing = nil; return }   // still downloading: don't start later
        pauses += 1
        let mine = pauses
        pl.setVolume(0, fadeDuration: fade)
        DispatchQueue.main.asyncAfter(deadline: .now() + fade + 0.1) { [weak self] in
            guard let self, self.pauses == mine, self.player === pl else { return }
            pl.pause()
        }
    }

    func stop(fade: TimeInterval) {
        loopTimer?.invalidate()
        guard let pl = player else { playing = nil; return }
        player = nil
        playing = nil
        pl.setVolume(0, fadeDuration: fade)
        DispatchQueue.main.asyncAfter(deadline: .now() + fade + 0.1) { pl.stop() }
    }

    /// The file for a place, downloading it once.
    func ensure(_ p: SoundPlace, done: @escaping (URL?) -> Void) {
        if let f = Self.file(p) { done(f); return }
        guard let url = p.url else { done(nil); return }
        if var d = downloads[p.id] { d.1.append(done); downloads[p.id] = d; return }
        let task = session.downloadTask(with: url)
        task.taskDescription = p.id
        downloads[p.id] = (task, [done])
        onStatus?("Downloading \(p.name)…")
        task.resume()
    }

    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite e: Int64) {
        guard e > 0, let id = t.taskDescription, let p = SoundPlace.named(id) else { return }
        onStatus?("Downloading \(p.name)… \(Int(Double(w) / Double(e) * 100))%")
    }

    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = t.taskDescription, let p = SoundPlace.named(id), let url = p.url else { return }
        let ok = (t.response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
        let dest = Self.folder.appendingPathComponent("\(p.id).\(url.pathExtension.isEmpty ? "mp3" : url.pathExtension)")
        if ok { try? FileManager.default.removeItem(at: dest); try? FileManager.default.moveItem(at: location, to: dest) }
        let waiting = downloads.removeValue(forKey: id)?.1 ?? []
        if !ok { onStatus?("Couldn't download \(p.name). Check the internet and try again.") }
        for w in waiting { w(ok ? dest : nil) }
    }

    func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let id = t.taskDescription else { return }
        let waiting = downloads.removeValue(forKey: id)?.1 ?? []
        onStatus?("Couldn't download: \(error.localizedDescription)")
        for w in waiting { w(nil) }
    }

    /// Copies sound files the user picks into Plain's folder, so they show up as places.
    static func addOwn() -> [SoundPlace] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .mp3, .wav, .aiff, .mpeg4Audio]
        panel.allowsMultipleSelection = true
        panel.message = "Pick sound files to loop while you work."
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return [] }
        let dir = folder.appendingPathComponent("Mine", isDirectory: true)
        var added: [SoundPlace] = []
        for u in panel.urls {
            let dest = dir.appendingPathComponent(u.lastPathComponent)
            try? FileManager.default.removeItem(at: dest)
            if (try? FileManager.default.copyItem(at: u, to: dest)) != nil {
                added.append(SoundPlace(id: "mine:" + u.lastPathComponent, name: u.deletingPathExtension().lastPathComponent, symbol: "music.note", url: nil))
            }
        }
        return added
    }
}
