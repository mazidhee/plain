import AVFoundation
import CryptoKit
import Foundation
import ImageIO
import Speech
import UniformTypeIdentifiers
import Vision

/// Transcribes a recording on the Mac: fetched through the owner's signed-in Ardia (or a file on the
/// Mac), heard with Apple's on-device speech recognition, with frames every few minutes read with
/// on-device text recognition so names on screen (meeting tiles, slides) come through. Nothing leaves
/// the Mac. Results are kept per source, so asking again is instant.
enum Media {
    struct Line: Codable, Equatable { var start: Double; var end: Double; var text: String }
    struct Frame: Codable, Equatable { var at: Double; var path: String; var text: [String] }
    struct Result: Codable {
        var source: String
        var file: String
        var duration: Double
        var lines: [Line]
        var frames: [Frame]
        var names: [String]
        var engine: String
        var transcriptPath: String
    }

    /// Self-tests point this at a scratch folder.
    static var folderOverride: URL?
    static var folder: URL {
        let d = folderOverride ?? PlainPaths.directory.appendingPathComponent("media", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func key(_ source: String) -> String {
        SHA256.hash(data: Data(source.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    static let mediaExtensions: Set<String> = ["mp4", "m4v", "mov", "m4a", "mp3", "wav", "aif", "aiff", "aac", "caf", "webm", "mkv", "ogg", "flac"]

    /// A Google Drive file id from its link, if it is one.
    static func driveID(_ url: String) -> String? {
        guard let u = URLComponents(string: url), let host = u.host, host.hasSuffix("google.com") else { return nil }
        if let id = u.queryItems?.first(where: { $0.name == "id" })?.value, !id.isEmpty { return id }
        let parts = u.path.split(separator: "/").map(String.init)
        if let i = parts.firstIndex(of: "d"), i + 1 < parts.count { return parts[i + 1] }
        return nil
    }

    /// Where a link downloads from: Drive's own download address for a Drive file, otherwise the link.
    static func downloadURL(_ url: String) -> String {
        guard let id = driveID(url) else { return url }
        return "https://drive.usercontent.google.com/download?id=\(id)&export=download&confirm=t"
    }

    /// Media's own Ardia session, so opening and closing its tabs leaves the agent's browsing tab alone.
    static var browserSession: URL {
        let session = folder.appendingPathComponent("ardia-session", isDirectory: true)
        try? FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        return session
    }

    /// Downloads through the owner's own browser, so their Google sign-in is used. Returns the file or why not.
    static func fetch(_ url: String, into dir: URL) -> (path: URL?, problem: String?) {
        let page = driveID(url).map { "https://drive.google.com/file/d/\($0)/view" } ?? url
        return fetch(page: page, link: downloadURL(url), into: dir)
    }

    /// The file behind `link`, fetched from `page` in the owner's browser. Drive's address answers a cross-site
    /// link by navigating, so a page that comes back instead of a file (Drive's "can't scan this file for viruses"
    /// warning) has its Download anyway button pressed. The download goes straight into Plain's folder and is
    /// waited for as long as it keeps growing: a long recording takes minutes, far past a browser command's 25 s.
    static func fetch(page: String, link: String, into dir: URL, stall: TimeInterval = 120, limit: TimeInterval = 2700) -> (path: URL?, problem: String?) {
        if let existing = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))?
            .first(where: { $0.lastPathComponent.hasPrefix("source.") }) {
            return (existing, nil)
        }
        guard ArdiaCLI.binary != nil || ArdiaCLI.fake != nil else { return (nil, "The ardia command isn't installed, so Plain can't download through your browser.") }
        let incoming = dir.appendingPathComponent("incoming", isDirectory: true)
        try? FileManager.default.removeItem(at: incoming)
        try? FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        let session = browserSession
        let params = String(data: try! JSONSerialization.data(withJSONObject: ["behavior": "allowAndName", "downloadPath": incoming.path, "eventsEnabled": true]), encoding: .utf8)!
        // Downloads go to Plain's folder only while this runs; the browser's own setting comes back after.
        let arm = ArdiaSteps.join(["cdp", "Browser.setDownloadBehavior", "--params", params, "--target", "browser"])
        defer {
            _ = ArdiaCLI.run(["cdp", "Browser.setDownloadBehavior", "--params", "{\"behavior\":\"default\"}", "--target", "browser"], timeout: 20, directory: session)
            _ = ArdiaCLI.run(["close"], timeout: 20, directory: session)
        }
        let js = "(()=>{const a=document.createElement('a');a.id='plain-media-download';a.href=\(jsonString(link));a.download='source';a.textContent='download';a.style.cssText='position:fixed;top:0;left:0;z-index:2147483647';document.body.appendChild(a);return 'ready'})()"
        func guid(_ steps: [ArdiaSteps.Step]?) -> String? {
            for s in steps ?? [] {
                let changes = s.result?["changes"] as? [String: Any]
                if let d = (changes?["downloads"] as? [[String: Any]])?.first, let g = d["guid"] as? String { return g }
            }
            return nil
        }
        func batch(_ lines: [String]) -> [ArdiaSteps.Step]? {
            ArdiaSteps.parse(ArdiaCLI.run(["batch", "--json"], input: lines.joined(separator: "\n") + "\n", timeout: 120, directory: session, cap: nil).out)
        }
        let first = batch([ArdiaSteps.join(["open", page]), "eval -b \(Data(js.utf8).base64EncodedString())", arm, "click #plain-media-download"])
        if let open = first?.first, !open.ok { return (nil, "The page didn't open: \(open.error ?? "no answer").") }
        if first == nil { return (nil, "Ardia didn't answer (is it open, with Settings › Let the ardia command control Ardia on?).") }
        var id = guid(first)
        if id == nil {
            // A page came back instead of the file: Drive's virus-scan warning has a Download anyway button.
            let second = batch([arm, "click #uc-download-link"])
            id = guid(second)
            if id == nil, second?.last?.ok != true { id = guid(batch([arm, "find role button click --name \"Download anyway\""])) }
        }
        guard let id else {
            let page = ArdiaSteps.parse(ArdiaCLI.run(["batch", "--json"], input: "get title\nget text body\n", timeout: 30, directory: session, cap: nil).out)
            let title = (page?.first?.result?["text"] ?? page?.first?.result?["title"]).map { "\($0)" } ?? ""
            let body = (page?.last?.result?["text"] as? String).map { $0.split(whereSeparator: \.isNewline).prefix(4).joined(separator: " ") } ?? ""
            let said = [title, String(body.prefix(240))].filter { !$0.isEmpty }.joined(separator: ": ")
            return (nil, "Drive didn't hand over the file\(said.isEmpty ? "" : " (the page says: \(said))"). If the owner can only view it, use Drive's own transcript instead.")
        }
        // Wait for the download to finish: the browser renames <guid>.crdownload to <guid> when it's done.
        let done = incoming.appendingPathComponent(id), partial = incoming.appendingPathComponent(id + ".crdownload")
        let started = Date()
        var lastSize = -1, lastGrowth = Date()
        while !FileManager.default.fileExists(atPath: done.path) {
            let size = ((try? FileManager.default.attributesOfItem(atPath: partial.path))?[.size] as? Int) ?? 0
            if size != lastSize { lastSize = size; lastGrowth = Date() }
            if Date().timeIntervalSince(lastGrowth) > stall { return (nil, "The download stopped growing at \(size / 1_000_000) MB. Try again, or use Drive's own transcript.") }
            if Date().timeIntervalSince(started) > limit { return (nil, "The download was still going after \(Int(limit / 60)) minutes. Try again later, or use Drive's own transcript.") }
            Thread.sleep(forTimeInterval: 0.5)
        }
        let kind = sniff(done) ?? "mp4"
        let named = dir.appendingPathComponent("source.\(kind)")
        try? FileManager.default.moveItem(at: done, to: named)
        try? FileManager.default.removeItem(at: incoming)
        if sniff(named) == nil, let head = try? FileHandle(forReadingFrom: named), let d = try? head.read(upToCount: 2048),
           String(decoding: d, as: UTF8.self).lowercased().contains("<html") {
            try? FileManager.default.removeItem(at: named)
            return (nil, "Drive sent a web page instead of the video (download may be turned off for this file). Use Drive's transcript in the browser instead.")
        }
        return (named, nil)
    }

    /// Drive's own transcript, read in the owner's browser: opens the file, starts it muted (Drive turns
    /// Transcript on once it plays), opens Transcript and reads the whole panel, scrolling it to the end.
    /// Nil when there's no transcript to read.
    static func driveTranscript(page: String) -> (lines: [Line], problem: String?) {
        guard ArdiaCLI.binary != nil || ArdiaCLI.fake != nil else { return ([], "The ardia command isn't installed.") }
        let session = browserSession
        defer { _ = ArdiaCLI.run(["close"], timeout: 20, directory: session) }
        let setup = [ArdiaSteps.join(["open", page]),
                     // Muted first where the player says so (not Unmute, which would turn sound on).
                     #"find role button --name "Mute (m)" --exact click"#, #"find role button --name "Mute" --exact click"#,
                     "find role button --name Play click", #"find role button --name "Play (k)" --exact click"#,
                     "wait 1500", "find role button --name Transcript click", "wait 1200"]
        let ran = ArdiaSteps.parse(ArdiaCLI.run(["batch", "--json"], input: setup.joined(separator: "\n") + "\n", timeout: 120, directory: session, cap: nil).out)
        guard let ran, ran.first?.ok == true else { return ([], "The page didn't open in Ardia.") }
        let panels = [#"[aria-label*="ranscript" i]:not(button)"#, "[role=complementary]", "[role=dialog]", "aside"]
        for sel in panels {
            let r = ArdiaCLI.run(["read", "--scroll", "-s", sel, "--timeout", "60000"], timeout: 90, directory: session, cap: nil)
            let lines = transcriptLines(ArdiaSteps.plain(r.out))
            if lines.count >= 3 { return (lines, nil) }
        }
        let whole = ArdiaCLI.run(["read"], timeout: 60, directory: session, cap: nil).out
        if let at = whole.range(of: "Transcript") {
            let lines = transcriptLines(String(whole[at.upperBound...]))
            if lines.count >= 3 { return (lines, nil) }
        }
        return ([], "Drive showed no transcript for it.")
    }

    /// Timed lines from a transcript panel's text: "0:12 words", or a time on its own line with the words after it.
    static func transcriptLines(_ text: String) -> [Line] {
        func seconds(_ t: String) -> Double? {
            let p = t.split(separator: ":").map { Double($0) }
            guard p.count >= 2, p.count <= 3, p.allSatisfy({ $0 != nil }) else { return nil }
            return p.compactMap { $0 }.reduce(0) { $0 * 60 + $1 }
        }
        var out: [Line] = []
        var pending: Double?
        for raw in text.components(separatedBy: .newlines) {
            let l = raw.trimmingCharacters(in: .whitespaces)
            guard !l.isEmpty, !l.hasPrefix("[read ") else { continue }
            if let m = l.range(of: #"^\[?(\d{1,2}:\d{2}(?::\d{2})?)\]?(?:\s+|$)"#, options: .regularExpression) {
                let stamp = String(l[m]).trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
                let rest = String(l[m.upperBound...]).trimmingCharacters(in: .whitespaces)
                guard let t = seconds(stamp) else { continue }
                if rest.isEmpty { pending = t } else { out.append(Line(start: t, end: t, text: rest)); pending = nil }
            } else if let t = pending {
                out.append(Line(start: t, end: t, text: l)); pending = nil
            } else if !out.isEmpty, out.count < 100_000 {
                out[out.count - 1].text += " " + l
            }
        }
        for i in out.indices { out[i].end = i + 1 < out.count ? max(out[i].start, out[i + 1].start) : out[i].start }
        return out
    }

    static func jsonString(_ s: String) -> String {
        String(String(data: try! JSONSerialization.data(withJSONObject: [s]), encoding: .utf8)!.dropFirst().dropLast())
    }

    /// The container from the first bytes, for naming a download.
    static func sniff(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url), let d = try? h.read(upToCount: 16) else { return nil }
        try? h.close()
        let b = [UInt8](d)
        if b.count >= 12, b[4...7] == [0x66, 0x74, 0x79, 0x70] { return "mp4" }
        if b.count >= 4, b[0...3] == [0x1A, 0x45, 0xDF, 0xA3] { return "webm" }
        if b.count >= 4, b[0...3] == [0x52, 0x49, 0x46, 0x46] { return "wav" }
        if b.count >= 3, b[0...2] == [0x49, 0x44, 0x33] { return "mp3" }
        if b.count >= 4, b[0...3] == [0x4F, 0x67, 0x67, 0x53] { return "ogg" }
        return nil
    }

    static var ffmpeg: String? {
        ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Audio Apple's frameworks can read: the file itself when it can, else extracted with ffmpeg or AVFoundation.
    static func audio(_ file: URL, in dir: URL) async -> URL? {
        if (try? AVAudioFile(forReading: file)) != nil { return file }
        let wav = dir.appendingPathComponent("audio.wav")
        if FileManager.default.fileExists(atPath: wav.path) { return wav }
        if let ff = ffmpeg {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: ff)
            p.arguments = ["-loglevel", "error", "-y", "-i", file.path, "-vn", "-ac", "1", "-ar", "16000", wav.path]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            if (try? p.run()) != nil { p.waitUntilExit() }
            if p.terminationStatus == 0, (try? AVAudioFile(forReading: wav)) != nil { return wav }
        }
        let m4a = dir.appendingPathComponent("audio.m4a")
        let asset = AVURLAsset(url: file)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else { return nil }
        try? FileManager.default.removeItem(at: m4a)
        do { try await export.export(to: m4a, as: .m4a) } catch { return nil }
        return (try? AVAudioFile(forReading: m4a)) != nil ? m4a : nil
    }

    static func speechAllowed() async -> String? {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: return nil
        case .notDetermined:
            // Asking without the usage text in Info.plist would end the process.
            guard Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") != nil else {
                return "Plain needs Speech Recognition: open Plain once and allow it in System Settings → Privacy & Security."
            }
            let status = await withCheckedContinuation { c in SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) } }
            return status == .authorized ? nil : "Allow Speech Recognition for Plain in System Settings → Privacy & Security."
        default: return "Allow Speech Recognition for Plain in System Settings → Privacy & Security."
        }
    }

    /// Timed lines from Apple's on-device recognition: SpeechAnalyzer on macOS 26 (long recordings,
    /// timestamps), otherwise the older recogniser kept on the device.
    static func hear(_ audio: URL) async -> (lines: [Line], engine: String, problem: String?) {
        if #available(macOS 26, *) {
            do {
                var found = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-GB"))
                if found == nil { found = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current) }
                let locale = found ?? Locale(identifier: "en_US")
                if !(await SpeechTranscriber.installedLocales).contains(where: { $0.identifier == locale.identifier }) {
                    return ([], "", "The on-device speech model for \(locale.identifier) isn't on this Mac yet: turn on dictation once in System Settings › Keyboard so macOS fetches it.")
                }
                let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
                let analyzer = SpeechAnalyzer(modules: [transcriber])
                let file = try AVAudioFile(forReading: audio)
                let collect = Task { () -> [Line] in
                    var out: [Line] = []
                    for try await r in transcriber.results {
                        let text = String(r.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !text.isEmpty { out.append(Line(start: r.range.start.seconds, end: r.range.end.seconds, text: text)) }
                    }
                    return out
                }
                if let last = try await analyzer.analyzeSequence(from: file) {
                    try await analyzer.finalizeAndFinish(through: last)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
                return (try await collect.value, "Apple on-device speech (SpeechAnalyzer)", nil)
            } catch {
                return ([], "", "On-device speech recognition failed: \(error.localizedDescription)")
            }
        }
        guard let recognizer = [Locale(identifier: "en-GB"), Locale(identifier: "en-US"), Locale.current].lazy
            .compactMap({ SFSpeechRecognizer(locale: $0) }).first(where: { $0.isAvailable && $0.supportsOnDeviceRecognition }) else {
            return ([], "", "On-device speech recognition isn't available on this Mac.")
        }
        let request = SFSpeechURLRecognitionRequest(url: audio)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        return await withCheckedContinuation { c in
            var finished = false
            recognizer.recognitionTask(with: request) { result, error in
                guard !finished else { return }
                if let result, result.isFinal {
                    finished = true
                    c.resume(returning: (lines(from: result.bestTranscription.segments), "Apple on-device speech (SFSpeechRecognizer)", nil))
                } else if let error {
                    finished = true
                    c.resume(returning: ([], "", "On-device speech recognition failed: \(error.localizedDescription)"))
                }
            }
        }
    }

    /// Words grouped into lines at pauses or sentence ends.
    static func lines(from segments: [SFTranscriptionSegment]) -> [Line] {
        var out: [Line] = []
        var current: Line?
        for s in segments {
            let end = s.timestamp + s.duration
            if var c = current, s.timestamp - c.end < 1.2, c.text.count < 220, !(c.text.last.map { ".?!".contains($0) } ?? false) {
                c.text += " " + s.substring; c.end = end; current = c
            } else {
                if let c = current { out.append(c) }
                current = Line(start: s.timestamp, end: end, text: s.substring)
            }
        }
        if let c = current { out.append(c) }
        return out
    }

    /// When to take frames: every `every` seconds, at least three spread over a short clip, at most 40.
    static func frameTimes(duration: Double, every: Double) -> [Double] {
        guard duration > 0 else { return [] }
        let step = min(max(every, 5), duration / 4)
        var times: [Double] = []
        var t = min(step / 2, 30)
        while t < duration, times.count < 40 { times.append(t); t += step }
        return times
    }

    static func frames(_ file: URL, duration: Double, every: Double, in dir: URL) async -> [Frame] {
        let asset = AVURLAsset(url: file)
        guard let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty else { return [] }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: 2, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 2, preferredTimescale: 600)
        var out: [Frame] = []
        for at in frameTimes(duration: duration, every: every) {
            guard let image = try? await generator.image(at: CMTime(seconds: at, preferredTimescale: 600)).image else { continue }
            let path = dir.appendingPathComponent(String(format: "frame-%05d.jpg", Int(at)))
            if let dest = CGImageDestinationCreateWithURL(path as CFURL, UTType.jpeg.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
                CGImageDestinationFinalize(dest)
            }
            out.append(Frame(at: at, path: path.path, text: read(image)))
        }
        return out
    }

    /// Text on a frame, read on the Mac.
    static func read(_ image: CGImage) -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    static let notNames: Set<String> = ["mute", "unmute", "share", "share screen", "present now", "recording", "meeting", "chat", "people",
                                        "leave", "leave call", "raise hand", "more options", "turn on captions", "google meet", "microsoft teams",
                                        "zoom", "you", "host", "presentation", "speaker view", "gallery view", "the end", "thank you", "welcome"]

    /// Lines on screen that look like a person's name (two to four capitalised words), most seen first.
    static func names(in frames: [Frame]) -> [String] {
        var counts: [String: Int] = [:]
        for f in frames {
            var seen = Set<String>()
            for raw in f.text {
                let line = raw.replacingOccurrences(of: #"\s*\((host|me|you|guest|presenting)\)\s*$"#, with: "", options: [.regularExpression, .caseInsensitive])
                    .trimmingCharacters(in: .whitespaces)
                let words = line.split(separator: " ")
                guard (2...4).contains(words.count), line.count <= 40, !notNames.contains(line.lowercased()) else { continue }
                let nameLike = words.allSatisfy { w in
                    guard let first = w.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(first) else { return false }
                    return w.unicodeScalars.allSatisfy { CharacterSet.letters.contains($0) || "-'’.".unicodeScalars.contains($0) }
                }
                if nameLike, seen.insert(line).inserted { counts[line, default: 0] += 1 }
            }
        }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
    }

    static func clock(_ s: Double) -> String {
        let t = Int(s.rounded(.down))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%02d:%02d", t / 60, t % 60)
    }

    /// Transcribes a link or a file on the Mac, from the cache when it was done before.
    static func transcribe(_ source: String, everyMinutes: Double = 2, onDevice: Bool = false) async -> (result: Result?, problem: String?) {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, "Give a link or a file path.") }
        let local = trimmed.hasPrefix("/") || trimmed.hasPrefix("~") || trimmed.hasPrefix("file://")
        let path = local ? (trimmed.hasPrefix("file://") ? URL(string: trimmed)!.path : (trimmed as NSString).expandingTildeInPath) : ""
        var cacheKey = trimmed
        if local {
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else { return (nil, "There's no file at \(path).") }
            cacheKey += "|\((attrs[.size] as? Int) ?? 0)|\((attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
        } else if let id = driveID(trimmed) {
            cacheKey = "drive:" + id
        }
        let dir = folder.appendingPathComponent(key(cacheKey), isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Heard on the Mac goes in result-device.json, Drive's own transcript in result.json (older runs kept theirs there too).
        let saved = dir.appendingPathComponent("result-device.json")
        for f in onDevice ? ["result-device.json", "result.json"] : ["result.json", "result-device.json"] {
            if let data = try? Data(contentsOf: dir.appendingPathComponent(f)), let cached = try? JSONDecoder().decode(Result.self, from: data),
               !(onDevice && cached.engine == driveEngine) { return (cached, nil) }
        }

        // A Drive recording: Drive's own transcript, read in the browser, is much faster than downloading it.
        if !local, onDevice == false, let id = driveID(trimmed) {
            let drive = driveTranscript(page: "https://drive.google.com/file/d/\(id)/view")
            if !drive.lines.isEmpty { return (saveDriveTranscript(drive.lines, source: trimmed, in: dir), nil) }
        }
        let file: URL
        if local {
            file = URL(fileURLWithPath: path)
        } else {
            let fetched = fetch(trimmed, into: dir)
            guard let f = fetched.path else { return (nil, fetched.problem) }
            file = f
        }
        if let problem = await speechAllowed() { return (nil, problem) }
        let duration = (try? await AVURLAsset(url: file).load(.duration).seconds) ?? 0
        guard let audio = await audio(file, in: dir) else {
            return (nil, "Plain couldn't read the sound in \(file.lastPathComponent)\(ffmpeg == nil ? " (ffmpeg isn't installed, which reads more kinds of video)" : "").")
        }
        let heard = await hear(audio)
        if let problem = heard.problem { return (nil, problem) }
        let shots = await frames(file, duration: duration, every: everyMinutes * 60, in: dir)
        let transcript = dir.appendingPathComponent("transcript.txt")
        try? heard.lines.map { "[\(clock($0.start))] \($0.text)" }.joined(separator: "\n").write(to: transcript, atomically: true, encoding: .utf8)
        let result = Result(source: trimmed, file: file.path, duration: duration, lines: heard.lines, frames: shots,
                            names: names(in: shots), engine: heard.engine, transcriptPath: transcript.path)
        if !heard.lines.isEmpty, let data = try? JSONEncoder().encode(result) { try? data.write(to: saved) }
        return (result, nil)
    }

    static let driveEngine = "Google Drive's own transcript"

    /// Keeps a transcript read off Drive's page like one heard on the Mac.
    static func saveDriveTranscript(_ lines: [Line], source: String, in dir: URL) -> Result {
        let transcript = dir.appendingPathComponent("transcript.txt")
        try? lines.map { "[\(clock($0.start))] \($0.text)" }.joined(separator: "\n").write(to: transcript, atomically: true, encoding: .utf8)
        let result = Result(source: source, file: "", duration: lines.last?.end ?? 0, lines: lines, frames: [], names: [],
                            engine: driveEngine, transcriptPath: transcript.path)
        if let data = try? JSONEncoder().encode(result) { try? data.write(to: dir.appendingPathComponent("result.json")) }
        return result
    }

    /// What the agent reads: names on screen, frames, then the timed transcript (long ones are cut, with the file named).
    static func format(_ r: Result, limit: Int = 40_000) -> String {
        if r.engine == driveEngine {
            var body = r.lines.map { "[\(clock($0.start))] \($0.text)" }.joined(separator: "\n")
            if body.count > limit { body = String(body.prefix(limit)) + "\n… (cut here; the rest is in \(r.transcriptPath))" }
            return "From \(driveEngine), read in the owner's browser (\(r.lines.count) lines, to \(clock(r.duration))). Full transcript: \(r.transcriptPath)\n"
                + "For the names on screen (meeting tiles, slides), call again with on_device=true: it downloads the video and reads frames on the Mac.\nTranscript:\n" + body
        }
        var out = ["Transcribed on this Mac (\(r.engine)), \(clock(r.duration)) long. Full transcript: \(r.transcriptPath)"]
        out.append(r.names.isEmpty ? "Names seen on screen: none read." : "Names seen on screen (most seen first): " + r.names.prefix(25).joined(separator: ", "))
        if !r.frames.isEmpty {
            out.append("Frames (read them with docs_read for faces, slides or names this missed):")
            out += r.frames.map { "- [\(clock($0.at))] \($0.path)" + ($0.text.isEmpty ? "" : ": " + $0.text.prefix(8).joined(separator: " · ")) }
        }
        out.append("Speakers aren't told apart; use the names on screen and what people say (\"Thanks Ada\") to work out who spoke.")
        out.append("Transcript:")
        var body = r.lines.map { "[\(clock($0.start))] \($0.text)" }.joined(separator: "\n")
        if body.isEmpty { body = "(no speech heard)" }
        if body.count > limit { body = String(body.prefix(limit)) + "\n… (cut here; the rest is in \(r.transcriptPath))" }
        out.append(body)
        return out.joined(separator: "\n")
    }
}
