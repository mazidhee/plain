import Foundation

/// Empirical self-calibration & dynamic Tide study pacing (Planning 3.0).
/// Replaces static assumptions (+20% pad, fixed 08:00–12:30 focus window, static daily quotas) with
/// rolling 30-day measurements from `PlainDB.calibration_samples`, `DailyReport`, and Tide study logs.
enum PlanningCalibration {
    struct Profile: Codable, Equatable {
        /// Empirical actual/planned multiplier per kind ("study", "work", "focus", "todo").
        var multipliers: [String: Double] = [:]
        /// Best 4-hour focus start hour (0…23) per weekday (1=Sun…7=Sat), learned from Tide + completed blocks.
        var focusStartHour: [Int: Int] = [:]
        /// Realistic daily productive minutes per weekday (1=Sun…7=Sat).
        var capacityMinutes: [Int: Int] = [:]
        /// Total calibration samples used.
        var sampleCount: Int = 0
        /// Plain-English insights for briefs and the Memory inspector.
        var insights: [String] = []
    }

    /// Computes an empirical profile from recent samples and optional Tide hourly distribution (24 ints).
    /// Smoothly shrinks toward safe defaults when sample count is small so early days stay steady.
    static func compute(samples: [PlainDB.CalibrationSample], tideHours: [Int] = [], defaultPad: Double = 0.20) -> Profile {
        var profile = Profile(sampleCount: samples.count)
        let priorMult = 1.0 + defaultPad

        // 1. Duration multiplier per block kind (shrunk toward prior with weight k=4).
        let byKind = Dictionary(grouping: samples.filter { $0.plannedMinutes >= 15 && $0.actualMinutes > 0 }, by: \.kind)
        for (kind, list) in byKind {
            let ratios = list.map { Double($0.actualMinutes) / Double(max(1, $0.plannedMinutes)) }.sorted()
            let median = ratios[ratios.count / 2]
            let n = Double(ratios.count)
            let blended = (median * n + priorMult * 4.0) / (n + 4.0)
            let clamped = max(0.95, min(1.80, blended))
            profile.multipliers[kind] = (clamped * 100).rounded() / 100
            if ratios.count >= 4, abs(clamped - priorMult) >= 0.12 {
                let pct = Int(((clamped - 1.0) * 100).rounded())
                profile.insights.append("\(kind.capitalized) blocks usually run \(pct >= 0 ? "+\(pct)%" : "\(pct)%") vs estimates (n=\(ratios.count)).")
            }
        }

        // 2. Best 4-hour focus window per weekday (and overall fallback from Tide's 24-hour histogram).
        let tideBestHour: Int? = {
            guard tideHours.count == 24, tideHours.reduce(0, +) >= 180 else { return nil }
            var bestStart = 8, bestSum = -1
            for h in 6...19 {
                let sum = (h..<min(24, h + 4)).reduce(0) { $0 + tideHours[$1] }
                if sum > bestSum || (sum == bestSum && tideHours[h] > tideHours[bestStart]) { bestSum = sum; bestStart = h }
            }
            return bestSum > 0 ? bestStart : nil
        }()

        let completed = samples.filter { $0.completed && $0.actualMinutes >= 15 }
        let byWeekday = Dictionary(grouping: completed, by: \.weekday)
        for wd in 1...7 {
            var hist = Array(repeating: 0, count: 24)
            for s in byWeekday[wd] ?? [] where (0..<24).contains(s.hour) { hist[s.hour] += s.actualMinutes }
            let wdTotal = hist.reduce(0, +)
            if wdTotal >= 120 {
                var bestStart = 8, bestSum = -1
                for h in 6...19 {
                    let sum = (h..<min(24, h + 4)).reduce(0) { $0 + hist[$1] }
                    if sum > bestSum || (sum == bestSum && hist[h] > hist[bestStart]) { bestSum = sum; bestStart = h }
                }
                if bestSum > 0 { profile.focusStartHour[wd] = bestStart }
            } else if let tideBestHour {
                profile.focusStartHour[wd] = tideBestHour
            }
        }
        if let top = tideBestHour {
            profile.insights.append("Peak focus window from Tide is \(String(format: "%02d:00–%02d:00", top, min(23, top + 4))).")
        }

        // 3. Realistic daily productive capacity per weekday (average completed minutes across observed days).
        let byDay = Dictionary(grouping: samples, by: \.day)
        var dayTotalsByWeekday: [Int: [Int]] = [:]
        for (_, list) in byDay {
            guard let wd = list.first?.weekday else { continue }
            let done = list.reduce(0) { $0 + $1.actualMinutes }
            if done > 0 { dayTotalsByWeekday[wd, default: []].append(done) }
        }
        for (wd, totals) in dayTotalsByWeekday where totals.count >= 2 {
            let avg = totals.reduce(0, +) / totals.count
            // Allow gentle stretch (+15% above historical mean, floored at 120m, capped at 540m).
            let cap = max(120, min(540, Int((Double(avg) * 1.15 / 15.0).rounded()) * 15))
            profile.capacityMinutes[wd] = cap
        }

        return profile
    }

    /// Applies empirical calibration onto `RangePlanner.Rules` for a given weekday.
    static func calibratedRules(_ base: RangePlanner.Rules, profile: Profile, weekday: Int) -> RangePlanner.Rules {
        var r = base
        // Blend padding from empirical multipliers if we have enough samples.
        let relevant = ["work", "study", "focus", "todo"].compactMap { profile.multipliers[$0] }
        if !relevant.isEmpty, profile.sampleCount >= 5 {
            let avg = relevant.reduce(0, +) / Double(relevant.count)
            r.pad = max(0.0, min(0.80, avg - 1.0))
        }
        if let start = profile.focusStartHour[weekday] {
            let end = min(22, start + 4)
            r.focusFrom = String(format: "%02d:00", start)
            r.focusTo = String(format: "%02d:00", end)
        }
        return r
    }

    /// Records calibration samples into `PlainDB` from a `DailyReport` (idempotent per day + block).
    static func ingest(report r: DailyReport, into db: PlainDB = .shared) {
        let cal = Calendar.current
        for (i, b) in r.blocks.enumerated() where b.planned >= 10 {
            let wd = cal.component(.weekday, from: b.start)
            let hr = cal.component(.hour, from: b.start)
            let id = "cal-\(r.day)-\(i)-\(b.kind)"
            db.recordCalibration(.init(
                id: id, day: r.day, kind: b.kind,
                plannedMinutes: b.planned, actualMinutes: b.done,
                weekday: wd, hour: hr,
                completed: b.status == .kept || b.status == .ahead,
                source: "daily_report", recordedAt: r.made
            ))
        }
        if r.studyMinutes > 0, let d = Day.date(r.day) {
            let wd = cal.component(.weekday, from: d)
            let peakHour = r.hours.enumerated().max(by: { $0.element < $1.element })?.offset ?? 10
            db.recordCalibration(.init(
                id: "cal-\(r.day)-tide-total", day: r.day, kind: "study",
                plannedMinutes: max(60, r.plannedFocus), actualMinutes: r.studyMinutes,
                weekday: wd, hour: peakHour,
                completed: r.studyMinutes >= 45,
                source: "tide", recordedAt: r.made
            ))
        }
    }
}

/// Dynamic Tide Study Shortfall Redistribution (Planning 3.0).
/// If you aim for e.g. 6 hours/day (360 min) of study and only hit 2–3 hours today, this intelligently
/// maps and splits the remaining shortfall across the rest of the week weighted by each day's real free
/// study room and capped by `dailyCap`, without ever overloading an already packed class/work day.
enum StudyPacer {
    struct DaySlot: Equatable {
        var day: String          // YYYY-MM-DD
        /// Minutes already budgeted for study on this day before redistribution.
        var baseMinutes: Int
        /// Maximum realistic free minutes available for study on this day (after classes, work, meals, breaks).
        var freeRoomMinutes: Int
        /// Hard ceiling for total study on this day (e.g. `studyTotalMaxPerDay`).
        var capMinutes: Int
        /// Remaining room this day can safely absorb.
        var absorbable: Int { max(0, min(freeRoomMinutes, capMinutes) - baseMinutes) }
    }

    struct Allocation: Equatable, Codable {
        var day: String
        var baseMinutes: Int
        var addedMinutes: Int
        var totalMinutes: Int
    }

    struct RebalancePlan: Equatable {
        var todayTarget: Int
        var todayActual: Int
        /// Positive = behind target (needs redistribution); negative = ahead (surplus credit).
        var deltaMinutes: Int
        var allocations: [Allocation]
        /// Minutes that still couldn't fit safely across the remaining days of the week.
        var unabsorbedMinutes: Int
        var summary: String
    }

    /// Redistributes today's study shortfall (or applies surplus relief) across `remainingDays`.
    static func rebalance(todayTarget: Int, todayActual: Int, remainingDays: [DaySlot], chunk: Int = 15) -> RebalancePlan {
        let delta = todayTarget - todayActual
        guard delta != 0, !remainingDays.isEmpty else {
            let allocs = remainingDays.map { Allocation(day: $0.day, baseMinutes: $0.baseMinutes, addedMinutes: 0, totalMinutes: $0.baseMinutes) }
            let msg = delta == 0 ? "Right on your \(Day.duration(todayTarget)) study target today." : "No remaining days left in this window to rebalance \(Day.duration(abs(delta)))."
            return RebalancePlan(todayTarget: todayTarget, todayActual: todayActual, deltaMinutes: delta, allocations: allocs, unabsorbedMinutes: max(0, delta), summary: msg)
        }

        // Surplus: user studied MORE than target today — ease the heaviest upcoming day slightly.
        if delta < 0 {
            var credit = -delta
            var allocs = remainingDays.map { Allocation(day: $0.day, baseMinutes: $0.baseMinutes, addedMinutes: 0, totalMinutes: $0.baseMinutes) }
            let order = allocs.indices.sorted { allocs[$0].baseMinutes > allocs[$1].baseMinutes }
            for i in order where credit >= chunk {
                let trim = min(credit, max(0, allocs[i].baseMinutes - 45))
                let rounded = (trim / chunk) * chunk
                if rounded > 0 {
                    allocs[i].addedMinutes = -rounded
                    allocs[i].totalMinutes -= rounded
                    credit -= rounded
                }
            }
            let summary = "You beat today's study target by \(Day.duration(-delta)) (\(Day.duration(todayActual)) logged vs \(Day.duration(todayTarget)) target)."
            return RebalancePlan(todayTarget: todayTarget, todayActual: todayActual, deltaMinutes: delta, allocations: allocs, unabsorbedMinutes: 0, summary: summary)
        }

        // Shortfall: distribute proportionally to each day's real absorbable room, in clean `chunk`-minute steps.
        let totalRoom = remainingDays.reduce(0) { $0 + $1.absorbable }
        var added = Array(repeating: 0, count: remainingDays.count)
        var left = delta

        if totalRoom > 0 {
            // First pass: proportional share rounded to `chunk`.
            for (i, d) in remainingDays.enumerated() where d.absorbable >= chunk && left >= chunk {
                let share = Double(delta) * (Double(d.absorbable) / Double(totalRoom))
                let take = min(d.absorbable, min(left, Int((share / Double(chunk)).rounded(.down)) * chunk))
                if take > 0 {
                    added[i] += take
                    left -= take
                }
            }
            // Second pass: greedy fill into days with the most leftover absorbable room.
            while left >= chunk {
                let best = remainingDays.indices
                    .filter { remainingDays[$0].absorbable - added[$0] >= chunk }
                    .max { (remainingDays[$0].absorbable - added[$0]) < (remainingDays[$1].absorbable - added[$1]) }
                guard let idx = best else { break }
                let step = min(chunk, min(left, remainingDays[idx].absorbable - added[idx]))
                added[idx] += step
                left -= step
            }
        }

        let allocs = remainingDays.enumerated().map { i, d in
            Allocation(day: d.day, baseMinutes: d.baseMinutes, addedMinutes: added[i], totalMinutes: d.baseMinutes + added[i])
        }
        let placed = delta - left
        let parts = allocs.filter { $0.addedMinutes > 0 }.map { a -> String in
            let lbl = Day.date(a.day).map(Day.dayLabel) ?? a.day
            return "\(lbl) +\(Day.duration(a.addedMinutes)) (→ \(Day.duration(a.totalMinutes)))"
        }
        var summary = "Logged \(Day.duration(todayActual)) of \(Day.duration(todayTarget)) today (\(Day.duration(delta)) short)."
        if !parts.isEmpty { summary += " Spread \(Day.duration(placed)) across: " + parts.joined(separator: ", ") + "." }
        if left > 0 { summary += " \(Day.duration(left)) still won't fit under your daily study cap—consider a weekend catch-up or raising the cap." }
        return RebalancePlan(todayTarget: todayTarget, todayActual: todayActual, deltaMinutes: delta, allocations: allocs, unabsorbedMinutes: left, summary: summary)
    }
}
