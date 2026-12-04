import Foundation

/// Local-only mode for the app window (Plain's web app in Host's web view): with it on (privacy.json
/// {"localOnly": Bool}, missing means on), nothing inside the window loads from anywhere but this Mac.
/// Page images, map tiles, link-preview images, scripts, fonts, frames and connections to other hosts are
/// blocked by a content rule list; links the owner clicks still open in their own browser. Each block is
/// written to egress-blocked.jsonl (time, host, "app window"), which the Privacy page shows.
enum LocalOnly {
    static var on: Bool {
        guard let data = try? Data(contentsOf: PlainPaths.file("privacy.json")),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let v = obj["localOnly"] as? Bool else { return true }
        return v
    }

    static let localHosts = ["127.0.0.1", "localhost", "[::1]", "::1"]

    /// True for a URL that stays on this Mac (or carries its own data).
    static func isLocal(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "data", "blob", "about": return true
        case "http", "https", "ws", "wss": return url.host.map { localHosts.contains($0.lowercased()) } ?? false
        default: return false
        }
    }

    /// The WebKit content rule list: block everything, then let this Mac's own addresses and inline data through.
    static func ruleListJSON() -> String {
        var rules: [[String: Any]] = [["trigger": ["url-filter": ".*"], "action": ["type": "block"]]]
        for scheme in ["https?", "wss?"] {
            for host in ["127\\.0\\.0\\.1", "localhost", "\\[::1\\]"] {
                rules.append(["trigger": ["url-filter": "^\(scheme)://\(host)[:/]"], "action": ["type": "ignore-previous-rules"]])
            }
        }
        for scheme in ["data:", "blob:", "about:"] {
            rules.append(["trigger": ["url-filter": "^\(scheme)"], "action": ["type": "ignore-previous-rules"]])
        }
        let data = (try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    /// Whether the rule list would block a URL (the same rules, read the way WebKit reads them).
    static func blocks(_ url: String, rules json: String = ruleListJSON()) -> Bool {
        guard let rules = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: Any]] else { return false }
        var blocked = false
        for r in rules {
            guard let filter = (r["trigger"] as? [String: Any])?["url-filter"] as? String,
                  let type = (r["action"] as? [String: Any])?["type"] as? String,
                  let re = try? NSRegularExpression(pattern: filter, options: [.caseInsensitive]),
                  re.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil else { continue }
            blocked = type == "block" ? true : type == "ignore-previous-rules" ? false : blocked
        }
        return blocked
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var lastLogged: [String: Date] = [:]

    /// Writes one block to egress-blocked.jsonl: the host only, at most once a minute per host.
    @discardableResult
    static func logBlocked(host raw: String, via: String = "app window", now: Date = Date(), file: URL = PlainPaths.file("egress-blocked.jsonl")) -> Bool {
        let host = String(raw.lowercased().prefix(253))
        guard !host.isEmpty, !localHosts.contains(host) else { return false }
        lock.lock()
        if let last = lastLogged[host], now.timeIntervalSince(last) < 60 { lock.unlock(); return false }
        lastLogged[host] = now
        lock.unlock()
        guard let data = try? JSONSerialization.data(withJSONObject: ["at": ISO8601DateFormatter().string(from: now), "host": host, "via": via], options: [.sortedKeys]) else { return false }
        let line = data + Data("\n".utf8)
        if let h = try? FileHandle(forWritingTo: file) { h.seekToEndOfFile(); h.write(line); try? h.close() }
        else { try? line.write(to: file, options: .atomic) }
        return true
    }

    /// Tells the app which other hosts the page tried to reach, for the log (the rule list does the blocking).
    static let reporterScript = """
    (() => {
      const local = new Set(['127.0.0.1','localhost','[::1]','::1']);
      const tell = (u) => { try { const x = new URL(u, location.href);
        if (!/^(https?|wss?):$/.test(x.protocol) || local.has(x.hostname)) return;
        window.webkit.messageHandlers.plainEgress.postMessage(x.hostname); } catch (e) {} };
      const look = (el) => { if (!el || !el.getAttribute) return;
        for (const a of ['src','href','poster','data']) { const v = el.getAttribute(a); if (v && !(a === 'href' && el.tagName === 'A')) tell(v); }
        const ss = el.getAttribute('srcset'); if (ss) ss.split(',').forEach(p => tell(p.trim().split(/\\s+/)[0])); };
      new MutationObserver(ms => ms.forEach(m => { if (m.type === 'attributes') look(m.target);
        m.addedNodes.forEach(n => { look(n); n.querySelectorAll && n.querySelectorAll('[src],[srcset],[href],[poster],[data]').forEach(look); }); }))
        .observe(document.documentElement, { subtree: true, childList: true, attributes: true, attributeFilter: ['src','srcset','href','poster','data'] });
      const f = window.fetch; window.fetch = function (i, o) { tell(typeof i === 'string' ? i : (i && i.url) || String(i)); return f.apply(this, arguments); };
      const xo = XMLHttpRequest.prototype.open; XMLHttpRequest.prototype.open = function (m, u) { tell(u); return xo.apply(this, arguments); };
      for (const k of ['WebSocket','EventSource']) { const C = window[k]; if (!C) continue;
        window[k] = function (u, p) { tell(u); return p === undefined ? new C(u) : new C(u, p); }; window[k].prototype = C.prototype; Object.setPrototypeOf(window[k], C); }
    })();
    """
}
