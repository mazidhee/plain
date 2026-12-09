import Foundation

/// The morning brief, shown in Things 4: its Home card and Brief page read what Plain writes here
/// (PUT /v1/brief), and fall back to Things' own brief on a day Plain didn't write one.
enum BriefToThings {
    /// The brief as Markdown: the summary, what matters most, what needs the owner, what's coming up.
    static func markdown(_ b: [String: Any]) -> String {
        var out: [String] = []
        if let s = b["summary"] as? String, !s.isEmpty { out.append(s) }
        let focus = (b["focus"] as? [[String: Any]]) ?? []
        if !focus.isEmpty {
            out.append("## What matters today")
            out.append(focus.compactMap { f in
                guard let t = f["title"] as? String, !t.isEmpty else { return nil }
                return "- **\(t)**" + ((f["why"] as? String).map { $0.isEmpty ? "" : ": \($0)" } ?? "")
            }.joined(separator: "\n"))
        }
        let needs = (b["needsYou"] as? [[String: Any]]) ?? []
        if !needs.isEmpty {
            out.append("## Waiting on you")
            out.append(needs.compactMap { n in
                guard let w = n["what"] as? String, !w.isEmpty else { return nil }
                let from = (n["from"] as? String).map { $0.isEmpty ? "" : "\($0): " } ?? ""
                let src = (n["source"] as? String).map { $0.isEmpty ? "" : " (\($0))" } ?? ""
                return "- \(from)\(w)\(src)"
            }.joined(separator: "\n"))
        }
        let coming = (b["comingUp"] as? [[String: Any]]) ?? []
        if !coming.isEmpty {
            out.append("## Coming up")
            out.append(coming.compactMap { c in
                guard let w = c["what"] as? String, !w.isEmpty else { return nil }
                let when = (c["when"] as? String).flatMap(Day.date).map(Day.dayLabel) ?? (c["when"] as? String ?? "")
                return "- \(when.isEmpty ? "" : "\(when): ")\(w)"
            }.joined(separator: "\n"))
        }
        if let n = b["note"] as? String, !n.isEmpty { out.append(n) }
        return out.joined(separator: "\n\n")
    }

    /// Sends it; a Things 4 that's closed or older just keeps its own brief.
    static func send(_ brief: [String: Any], day: String) async -> Bool {
        do {
            try await ThingsClient().request("PUT", "brief", body: ["date": day, "markdown": markdown(brief), "source": "plain"])
            return true
        } catch { return false }
    }
}
