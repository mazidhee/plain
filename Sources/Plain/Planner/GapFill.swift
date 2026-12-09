import Foundation

/// No empty two-hour holes in a working day. Once everything with a reason to be there is placed, a long free
/// stretch in the daytime takes something solid, in this order: revision for the nearest exam when exams are
/// close, then to-dos with no date (small ones batched into one sitting, the way admin is really done). A
/// stretch stays free, and is named as rest by the day's flow, only when the day already holds what a good
/// day holds (the owner's deep work and study for the day), so a full day still has room to breathe. Pure.
enum GapFill {
    struct Revision: Equatable {
        var code: String
        var title: String
        var exam: Date
        var link: String?
    }

    /// A stretch shorter than this stays as it is (a break, a slow lunch).
    static let minGap = 60
    /// Revision starts filling gaps this many days before an exam.
    static let revisionDays = 42
    /// Work in a filled stretch is at most this long; the rest of the stretch stays free.
    static let maxFill = 90
    /// Small to-dos (this many minutes or less) go together in one sitting.
    static let small = 30

    /// The day's useful hours: not before 08:00, not after 19:30 (evenings are for the owner).
    static func window(_ f: RangePlanner.Frame) -> (Date, Date)? {
        guard let a = Day.at(f.day, "08:00"), let b = Day.at(f.day, "19:30") else { return nil }
        let lo = max(a, f.lo), hi = min(b, f.hi)
        return hi > lo ? (lo, hi) : nil
    }

    /// The blocks with the long stretches filled, and the to-dos used (by Things id).
    static func fill(blocks: [RangePlanner.Block], fixed: [RangePlanner.Fixed], frames: [RangePlanner.Frame], backlog: [PlannerTodo],
                     revision: [Revision], rules r: RangePlanner.Rules, now: Date) -> (blocks: [RangePlanner.Block], used: Set<String>) {
        var out = blocks
        var used = Set<String>()
        var queue = backlog
        let buf = Double(r.buffer) * 60
        // What a full day holds: the deep work the owner asked for and a day's study.
        let enough = r.deepWorkPerDay + r.studyMaxPerDay
        var turn = 0

        for f in frames.sorted(by: { $0.day < $1.day }).prefix(r.detailDays) {
            guard let (lo, hi) = window(f) else { continue }
            let key = Day.key(f.day)
            var planned = out.filter { $0.day == key && !$0.anchor && $0.state != .dropped }.reduce(0) { $0 + $1.minutes }
                + fixed.filter { Day.key($0.start) == key && $0.kind == .planned }.reduce(0) { $0 + RangePlanner.mins($1.start, $1.end) }
            var taken = fixed.filter { Day.key($0.start) == key }.map { $0.buffered ? ($0.start.addingTimeInterval(-buf), $0.end.addingTimeInterval(buf)) : ($0.start, $0.end) }
            taken += out.filter { $0.day == key && $0.state != .dropped }.map { $0.anchor ? ($0.start, $0.end) : ($0.start.addingTimeInterval(-buf), $0.end.addingTimeInterval(buf)) }
            let gaps = DayPlacer.free(taken, lo: lo, hi: hi).map { (RangePlanner.roundUp5($0.0), $0.1) }.filter { RangePlanner.mins($0.0, $0.1) >= minGap }
            let near = revision.filter { e in
                let d = Calendar.current.dateComponents([.day], from: f.day, to: e.exam).day ?? 999
                return d > 0 && d <= revisionDays
            }.sorted { $0.exam < $1.exam }
            for g in gaps {
                // A long stretch can hold more than one thing: revision, then to-dos, each with a buffer after.
                var cursor = g.0
                var revisedHere = false
                while planned < enough {
                    let room = min(RangePlanner.mins(cursor, g.1) - r.buffer, maxFill, enough - planned)
                    guard room >= 30 else { break }
                    let start = cursor
                    let lengthOf = { (m: Int) in start.addingTimeInterval(Double(m) * 60) }
                    let stretch = Day.duration(RangePlanner.mins(g.0, g.1))
                    var placed: RangePlanner.Block?
                    // 1. Revision for the nearest exams, in turn, once per stretch, while the day has room for study.
                    let studied = out.filter { $0.day == key && $0.kind == .study }.reduce(0) { $0 + $1.minutes }
                    if !revisedHere, !near.isEmpty, studied < RangePlanner.cap(.study, on: f.day, r, examFrom: near.first?.exam, light: f.light) {
                        let e = near[turn % near.count]
                        turn += 1
                        revisedHere = true
                        let m = min(room, 75)
                        let days = Calendar.current.dateComponents([.day], from: f.day, to: e.exam).day ?? 0
                        placed = .init(id: "gap-rev-\(e.code)-\(key)-\(Day.hhmm(start))", taskID: "gap-rev-\(e.code)", day: key, kind: .study,
                                       title: "Revise \(e.code)\(e.title.isEmpty ? "" : ": \(e.title)")", start: start, end: lengthOf(m),
                                       reason: "A free \(stretch) · \(e.code) exam in \(days) day\(days == 1 ? "" : "s")", link: e.link, course: e.code)
                    } else if let big = queue.first(where: { $0.guessMinutes > small && RangePlanner.pad($0.guessMinutes, r) <= room }) {
                        // 2. A bigger undated to-do on its own.
                        queue.removeAll { $0.id == big.id }
                        let m = RangePlanner.pad(big.guessMinutes, r)
                        placed = .init(id: "gap-\(big.id)-\(key)", taskID: "things-\(big.id)", day: key, kind: big.isStudy ? .study : .todo,
                                       title: big.title, start: start, end: lengthOf(m), reason: "A free \(stretch) · open in Things with no date", thingsID: big.id)
                        used.insert(big.id)
                    } else {
                        // 3. The small ones together, the way admin is really done.
                        var batch: [PlannerTodo] = [], total = 0
                        for t in queue where t.guessMinutes <= small && total + t.guessMinutes <= room && batch.count < 4 {
                            batch.append(t); total += t.guessMinutes
                        }
                        guard !batch.isEmpty else { break }
                        queue.removeAll { t in batch.contains { $0.id == t.id } }
                        let m = max(30, min(room, RangePlanner.pad(total, r)))
                        placed = .init(id: "gap-small-\(key)-\(Day.hhmm(start))", taskID: batch.count == 1 ? "things-\(batch[0].id)" : "gap-small-\(key)", day: key, kind: .todo,
                                       title: batch.count == 1 ? batch[0].title : "Small to-dos: " + batch.map(\.title).joined(separator: " · "),
                                       start: start, end: lengthOf(m), reason: "A free \(stretch) · quick ones from Things with no date",
                                       thingsID: batch.count == 1 ? batch[0].id : nil)
                        used.formUnion(batch.map(\.id))
                    }
                    guard let b = placed else { break }
                    out.append(b)
                    planned += b.minutes
                    cursor = b.end.addingTimeInterval(buf)
                }
            }
        }
        return (out.sorted { $0.start < $1.start }, used)
    }
}
