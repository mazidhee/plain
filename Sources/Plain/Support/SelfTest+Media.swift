import AppKit
import Foundation
import Speech

/// Recordings transcribed on the Mac, on a sample made here with `say`: never the owner's files or Drive.
extension SelfTest {
    static func mediaChecks() {
        check(Media.driveID("https://drive.google.com/file/d/1AbC_d-9/view?usp=sharing") == "1AbC_d-9", "media: Drive id from a file link")
        check(Media.driveID("https://drive.google.com/open?id=XyZ") == "XyZ", "media: Drive id from an open link")
        check(Media.driveID("https://example.com/file/d/1/view") == nil, "media: other sites aren't Drive")
        check(Media.downloadURL("https://drive.google.com/file/d/ID1/view").contains("drive.usercontent.google.com/download?id=ID1"), "media: Drive downloads from its own address")
        check(Media.frameTimes(duration: 3600, every: 120).count == 30, "media: a frame every 2 minutes of an hour", "\(Media.frameTimes(duration: 3600, every: 120).count)")
        check(Media.frameTimes(duration: 12, every: 120).count >= 3, "media: a short clip still gets a few frames")
        check(Media.frameTimes(duration: 36000, every: 60).count == 40, "media: at most 40 frames")
        let shots = [Media.Frame(at: 0, path: "a", text: ["Ada Obi", "Tunde Bello (Host)", "Share screen", "Q3 roadmap and hiring", "Recording"]),
                     Media.Frame(at: 120, path: "b", text: ["Ada Obi", "AGENDA"])]
        check(Media.names(in: shots) == ["Ada Obi", "Tunde Bello"], "media: names read off the screen, most seen first", "\(Media.names(in: shots))")
        check(Media.clock(3725) == "1:02:05" && Media.clock(65) == "01:05", "media: timestamps")
        let r = Media.Result(source: "s", file: "f", duration: 70, lines: [.init(start: 1, end: 2, text: String(repeating: "word ", count: 50))],
                             frames: [], names: [], engine: "e", transcriptPath: "/t.txt")
        check(Media.format(r, limit: 60).contains("cut here; the rest is in /t.txt"), "media: a long transcript is cut and names its file")

        // The whole path on a generated recording.
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            print("skip media: speech recognition isn't allowed for this process"); return
        }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plain-media-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir); Media.folderOverride = nil }
        Media.folderOverride = dir.appendingPathComponent("cache", isDirectory: true)
        let aiff = dir.appendingPathComponent("talk.aiff"), m4a = dir.appendingPathComponent("talk.m4a")
        shell("/usr/bin/say", ["-o", aiff.path, "Good morning everyone, welcome to the Bridge fellowship session. Today we will talk about product strategy."])
        shell("/usr/bin/afconvert", ["-f", "m4af", "-d", "aac", aiff.path, m4a.path])
        var source = m4a
        if let ff = Media.ffmpeg, let png = nameCard(in: dir) {
            let mp4 = dir.appendingPathComponent("session.mp4")
            shell(ff, ["-loglevel", "error", "-y", "-loop", "1", "-i", png.path, "-i", m4a.path, "-shortest", "-c:v", "libx264", "-pix_fmt", "yuv420p", "-c:a", "aac", mp4.path])
            if FileManager.default.fileExists(atPath: mp4.path) { source = mp4 }
        }
        let started = Date()
        let first = wait { await Media.transcribe(source.path, everyMinutes: 0.1) }
        let text = first.result?.lines.map(\.text).joined(separator: " ").lowercased() ?? ""
        check(text.contains("bridge") && text.contains("strategy"), "media: heard the sample on the Mac", first.problem ?? text)
        check(first.result?.lines.first.map { $0.start < 2 } == true, "media: lines have timestamps")
        if source.pathExtension == "mp4" {
            check((first.result?.frames.count ?? 0) >= 3, "media: frames taken from the video", "\(first.result?.frames.count ?? 0)")
            check(first.result?.names.contains("Ada Obi") == true, "media: a name on screen is read", "\(first.result?.names ?? [])")
        } else {
            print("skip media frames: ffmpeg isn't installed to make a sample video")
        }
        let took = Date().timeIntervalSince(started)
        let again = Date()
        let second = wait { await Media.transcribe(source.path) }
        check(second.result?.lines == first.result?.lines && Date().timeIntervalSince(again) < max(0.5, took / 4), "media: asking again comes from the cache")
        check(wait { await Media.transcribe(dir.appendingPathComponent("missing.mp4").path) }.problem?.contains("no file") == true, "media: a missing file says so")
    }

    @discardableResult
    static func shell(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// A meeting tile with a participant's name, like a frame from a call.
    static func nameCard(in dir: URL) -> URL? {
        let size = NSSize(width: 640, height: 360)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 360, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor(calibratedRed: 0.1, green: 0.12, blue: 0.2, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 34, weight: .semibold), .foregroundColor: NSColor.white]
        ("Ada Obi" as NSString).draw(at: NSPoint(x: 40, y: 40), withAttributes: attrs)
        ("Bridge Fellowship" as NSString).draw(at: NSPoint(x: 40, y: 280), withAttributes: attrs)
        NSGraphicsContext.restoreGraphicsState()
        let url = dir.appendingPathComponent("card.png")
        guard let data = rep.representation(using: .png, properties: [:]), (try? data.write(to: url)) != nil else { return nil }
        return url
    }
}
