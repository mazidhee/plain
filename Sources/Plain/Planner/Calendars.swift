import AppKit
import CryptoKit
import Foundation
import Network

/// Saved sign-in for one account, kept in Plain's Keychain item.
struct OAuthToken: Codable, Equatable {
    var access: String
    var refresh: String?
    var expires: Date
    var email: String?

    var isFresh: Bool { expires.timeIntervalSinceNow > 90 }
}

enum CalendarFailure: Error, CustomStringConvertible, Equatable {
    case noClientID(String), notConnected, denied(String), http(Int, String), network(String)
    var description: String {
        switch self {
        case .noClientID(let which): return "Add your \(which) app's client ID first. Connections shows how."
        case .notConnected: return "Not connected."
        case .denied(let s): return s
        case .http(let code, let s): return "The calendar answered \(code): \(s)"
        case .network(let s): return "Couldn't reach the calendar: \(s)"
        }
    }
}

/// Outlook and Google calendars behind one face, so the planner doesn't care which it is.
protocol CalendarAccount: AnyObject {
    var source: BlockSource { get }
    var token: OAuthToken? { get }
    var isConnected: Bool { get }
    /// How the calendar is named to the user: "Outlook", "Google", "Work (Exchange)".
    var name: String { get }
    func events(from: Date, to: Date) async throws -> [CalendarEvent]
    func create(_ block: PlanBlock) async throws -> String
    func update(_ id: String, _ block: PlanBlock) async throws
    func delete(_ id: String) async throws
    /// Keeps the event but frees the time: "Skipping: Data Mining", shown as free.
    func skip(_ event: CalendarEvent) async throws
    func addWeekly(_ c: TimetableClass, from: Date, until: Date) async throws
}

extension CalendarAccount {
    var isConnected: Bool { token != nil }
}

// MARK: - Shared HTTP

enum HTTP {
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        return URLSession(configuration: c)
    }()

    static func form(_ fields: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return Data(fields.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&").utf8)
    }

    static func post(_ url: String, form fields: [String: String]) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = form(fields)
        let (data, _) = try await send(req)
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    static func send(_ req: URLRequest) async throws -> (Data, Int) {
        do {
            let (data, resp) = try await session.data(for: req)
            return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
        } catch { throw CalendarFailure.network(error.localizedDescription) }
    }

    static func json(_ method: String, _ url: URL, token: String, body: Any? = nil, headers: [String: String] = [:]) async throws -> Any? {
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        headers.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
        if let body {
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, status) = try await send(req)
        let parsed = data.isEmpty ? nil : try? JSONSerialization.jsonObject(with: data)
        guard (200..<300).contains(status) else {
            let err = (parsed as? [String: Any])?["error"]
            let msg = (err as? [String: Any])?["message"] as? String ?? (err as? String) ?? HTTPURLResponse.localizedString(forStatusCode: status)
            throw CalendarFailure.http(status, msg)
        }
        return parsed
    }

    static let iso: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    static let isoFraction: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}

// MARK: - Outlook (Microsoft Graph)

/// A work or school Microsoft account, signed in with the device-code flow: Plain shows a code,
/// the user enters it at microsoft.com/devicelogin, and no password ever touches Plain.
final class OutlookCalendar: CalendarAccount {
    let source = BlockSource.outlook
    let name = "Outlook"
    static let keychainAccount = "outlook-oauth"
    static let scopes = "offline_access User.Read Calendars.ReadWrite"
    private(set) var token: OAuthToken? = OutlookCalendar.loadToken()

    var clientID: String { UserDefaults.standard.string(forKey: "outlookClientID")?.trimmingCharacters(in: .whitespaces) ?? "" }
    var tenant: String { UserDefaults.standard.string(forKey: "outlookTenant").flatMap { $0.isEmpty ? nil : $0 } ?? "organizations" }
    private var authBase: String { "https://login.microsoftonline.com/\(tenant)/oauth2/v2.0" }

    static func loadToken() -> OAuthToken? {
        Keychain.read(keychainAccount).flatMap { try? JSONDecoder().decode(OAuthToken.self, from: Data($0.utf8)) }
    }

    private func store(_ t: OAuthToken?) {
        token = t
        Keychain.write(Self.keychainAccount, t.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) })
    }

    func disconnect() { store(nil) }

    struct DeviceCode { var userCode: String; var url: String; var deviceCode: String; var interval: Int; var expires: Date }

    func startSignIn() async throws -> DeviceCode {
        guard !clientID.isEmpty else { throw CalendarFailure.noClientID("Microsoft") }
        let j = try await HTTP.post("\(authBase)/devicecode", form: ["client_id": clientID, "scope": Self.scopes])
        guard let user = j["user_code"] as? String, let device = j["device_code"] as? String else {
            throw CalendarFailure.denied(j["error_description"] as? String ?? "Microsoft didn't start the sign-in.")
        }
        return DeviceCode(userCode: user, url: j["verification_uri"] as? String ?? "https://microsoft.com/devicelogin", deviceCode: device,
                          interval: j["interval"] as? Int ?? 5, expires: Date().addingTimeInterval(Double(j["expires_in"] as? Int ?? 900)))
    }

    /// Polls until the user finishes in the browser.
    func finishSignIn(_ code: DeviceCode) async throws {
        var wait = UInt64(code.interval)
        while Date() < code.expires {
            try await Task.sleep(nanoseconds: wait * 1_000_000_000)
            let j = try await HTTP.post("\(authBase)/token", form: [
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code", "client_id": clientID, "device_code": code.deviceCode,
            ])
            if let access = j["access_token"] as? String {
                var t = OAuthToken(access: access, refresh: j["refresh_token"] as? String,
                                   expires: Date().addingTimeInterval(Double(j["expires_in"] as? Int ?? 3600)))
                store(t)
                if let me = try? await HTTP.json("GET", URL(string: "https://graph.microsoft.com/v1.0/me")!, token: access) as? [String: Any] {
                    t.email = me["mail"] as? String ?? me["userPrincipalName"] as? String
                    store(t)
                }
                return
            }
            switch j["error"] as? String {
            case "authorization_pending": continue
            case "slow_down": wait += 5
            default: throw CalendarFailure.denied(j["error_description"] as? String ?? "Sign-in was cancelled.")
            }
        }
        throw CalendarFailure.denied("The code expired. Try connecting again.")
    }

    private func access() async throws -> String {
        guard var t = token else { throw CalendarFailure.notConnected }
        if t.isFresh { return t.access }
        guard let refresh = t.refresh else { store(nil); throw CalendarFailure.notConnected }
        let j = try await HTTP.post("\(authBase)/token", form: [
            "grant_type": "refresh_token", "client_id": clientID, "refresh_token": refresh, "scope": Self.scopes,
        ])
        guard let access = j["access_token"] as? String else {
            if (j["error"] as? String) == "invalid_grant" { store(nil) }
            throw CalendarFailure.denied(j["error_description"] as? String ?? "Microsoft asked you to sign in again.")
        }
        t.access = access
        t.refresh = j["refresh_token"] as? String ?? refresh
        t.expires = Date().addingTimeInterval(Double(j["expires_in"] as? Int ?? 3600))
        store(t)
        return access
    }

    private func graph(_ method: String, _ path: String, body: Any? = nil, query: [URLQueryItem] = []) async throws -> Any? {
        var c = URLComponents(string: "https://graph.microsoft.com/v1.0\(path)")!
        if !query.isEmpty { c.queryItems = query }
        return try await HTTP.json(method, c.url!, token: try await access(), body: body, headers: ["Prefer": "outlook.timezone=\"UTC\""])
    }

    static func parseDate(_ obj: Any?) -> Date? {
        guard let s = (obj as? [String: Any])?["dateTime"] as? String else { return nil }
        // Graph gives "2026-11-16T09:00:00.0000000" in the Prefer'd zone (UTC).
        let trimmed = String(s.prefix(19)) + "Z"
        return HTTP.iso.date(from: trimmed)
    }

    func events(from: Date, to: Date) async throws -> [CalendarEvent] {
        let j = try await graph("GET", "/me/calendarView", query: [
            URLQueryItem(name: "startDateTime", value: HTTP.iso.string(from: from)),
            URLQueryItem(name: "endDateTime", value: HTTP.iso.string(from: to)),
            URLQueryItem(name: "$top", value: "200"),
            URLQueryItem(name: "$select", value: "id,subject,start,end,showAs,isAllDay,location,type,categories,isCancelled"),
        ]) as? [String: Any]
        return (j?["value"] as? [[String: Any]] ?? []).compactMap { e in
            guard e["isCancelled"] as? Bool != true, let id = e["id"] as? String,
                  let s = Self.parseDate(e["start"]), let en = Self.parseDate(e["end"]) else { return nil }
            let show = e["showAs"] as? String ?? "busy"
            return CalendarEvent(id: id, title: e["subject"] as? String ?? "Busy", start: s, end: en,
                                 location: (e["location"] as? [String: Any])?["displayName"] as? String,
                                 busy: show != "free", source: .outlook, isAllDay: e["isAllDay"] as? Bool ?? false,
                                 recurring: (e["type"] as? String) == "occurrence",
                                 madeByPlain: (e["categories"] as? [String] ?? []).contains("Plain"),
                                 tags: e["categories"] as? [String] ?? [])
        }
    }

    private func body(_ b: PlanBlock) -> [String: Any] {
        [
            "subject": b.title,
            "start": ["dateTime": HTTP.iso.string(from: b.start).replacingOccurrences(of: "Z", with: ""), "timeZone": "UTC"],
            "end": ["dateTime": HTTP.iso.string(from: b.end).replacingOccurrences(of: "Z", with: ""), "timeZone": "UTC"],
            "showAs": b.busy ? "busy" : "free",
            "categories": ["Plain"],
            "isReminderOn": false,
            "body": ["contentType": "text", "content": "Planned with Wren in Plain." + (b.note.map { "\n\($0)" } ?? "")],
        ]
    }

    func create(_ block: PlanBlock) async throws -> String {
        let j = try await graph("POST", "/me/events", body: body(block)) as? [String: Any]
        return j?["id"] as? String ?? ""
    }

    func update(_ id: String, _ block: PlanBlock) async throws { _ = try await graph("PATCH", "/me/events/\(id)", body: body(block)) }
    func delete(_ id: String) async throws { _ = try await graph("DELETE", "/me/events/\(id)") }

    func skip(_ event: CalendarEvent) async throws {
        _ = try await graph("PATCH", "/me/events/\(event.id)", body: ["subject": "Skipping: \(event.title)", "showAs": "free"])
    }

    func addWeekly(_ c: TimetableClass, from: Date, until: Date) async throws {
        let names = ["", "sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        // The first matching weekday on or after `from`.
        var day = Calendar.current.startOfDay(for: from)
        while Calendar.current.component(.weekday, from: day) != c.weekday { day = Calendar.current.date(byAdding: .day, value: 1, to: day)! }
        let local: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()
        guard let s = Day.at(day, c.start), let e = Day.at(day, c.end) else { return }
        let tz = TimeZone.current.identifier
        _ = try await graph("POST", "/me/events", body: [
            "subject": c.title,
            "location": ["displayName": c.room ?? ""],
            "start": ["dateTime": local.string(from: s), "timeZone": tz],
            "end": ["dateTime": local.string(from: e), "timeZone": tz],
            "showAs": "busy",
            "categories": ["Plain", "Class"],
            "recurrence": [
                "pattern": ["type": "weekly", "interval": 1, "daysOfWeek": [names[c.weekday]]],
                "range": ["type": "endDate", "startDate": Day.key(day), "endDate": Day.key(until)],
            ],
        ])
    }
}

// MARK: - Google Calendar

/// A Google account, signed in in the browser and handed back to Plain on a one-time local port.
final class GoogleCalendar: CalendarAccount {
    let source = BlockSource.google
    let name = "Google"
    static let keychainAccount = "google-oauth"
    static let scopes = "openid email https://www.googleapis.com/auth/calendar.events"
    private(set) var token: OAuthToken? = GoogleCalendar.loadToken()

    var clientID: String { UserDefaults.standard.string(forKey: "googleClientID")?.trimmingCharacters(in: .whitespaces) ?? "" }
    var clientSecret: String { UserDefaults.standard.string(forKey: "googleClientSecret")?.trimmingCharacters(in: .whitespaces) ?? "" }

    static func loadToken() -> OAuthToken? {
        Keychain.read(keychainAccount).flatMap { try? JSONDecoder().decode(OAuthToken.self, from: Data($0.utf8)) }
    }

    private func store(_ t: OAuthToken?) {
        token = t
        Keychain.write(Self.keychainAccount, t.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) })
    }

    func disconnect() { store(nil) }

    /// Opens Google's consent page and waits for the redirect back to 127.0.0.1.
    func signIn() async throws {
        guard !clientID.isEmpty else { throw CalendarFailure.noClientID("Google") }
        let verifier = Self.randomURLSafe(48)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
        let state = Self.randomURLSafe(16)
        let catcher = try LoopbackCatcher()
        let port = try await catcher.start()
        let redirect = "http://127.0.0.1:\(port)"
        var c = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        c.queryItems = [
            .init(name: "client_id", value: clientID), .init(name: "redirect_uri", value: redirect),
            .init(name: "response_type", value: "code"), .init(name: "scope", value: Self.scopes),
            .init(name: "code_challenge", value: challenge), .init(name: "code_challenge_method", value: "S256"),
            .init(name: "access_type", value: "offline"), .init(name: "prompt", value: "consent"), .init(name: "state", value: state),
        ]
        await MainActor.run { _ = NSWorkspace.shared.open(c.url!) }
        let query = try await catcher.waitForQuery(timeout: 300)
        guard query["state"] == state, let code = query["code"] else {
            throw CalendarFailure.denied(query["error"].map { "Google said: \($0)" } ?? "Sign-in was cancelled.")
        }
        let j = try await HTTP.post("https://oauth2.googleapis.com/token", form: [
            "code": code, "client_id": clientID, "client_secret": clientSecret, "redirect_uri": redirect,
            "grant_type": "authorization_code", "code_verifier": verifier,
        ])
        guard let access = j["access_token"] as? String else { throw CalendarFailure.denied(j["error_description"] as? String ?? "Google didn't sign you in.") }
        var t = OAuthToken(access: access, refresh: j["refresh_token"] as? String, expires: Date().addingTimeInterval(Double(j["expires_in"] as? Int ?? 3600)))
        if let idToken = j["id_token"] as? String { t.email = Self.email(fromIDToken: idToken) }
        store(t)
    }

    static func email(fromIDToken jwt: String) -> String? {
        let parts = jwt.split(separator: ".")
        guard parts.count > 1 else { return nil }
        var s = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        guard let d = Data(base64Encoded: s), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return j["email"] as? String
    }

    static func randomURLSafe(_ n: Int) -> String {
        Data((0..<n).map { _ in UInt8.random(in: 0...255) }).base64URL
    }

    private func access() async throws -> String {
        guard var t = token else { throw CalendarFailure.notConnected }
        if t.isFresh { return t.access }
        guard let refresh = t.refresh else { store(nil); throw CalendarFailure.notConnected }
        let j = try await HTTP.post("https://oauth2.googleapis.com/token", form: [
            "client_id": clientID, "client_secret": clientSecret, "refresh_token": refresh, "grant_type": "refresh_token",
        ])
        guard let access = j["access_token"] as? String else {
            if (j["error"] as? String) == "invalid_grant" { store(nil) }
            throw CalendarFailure.denied(j["error_description"] as? String ?? "Google asked you to sign in again.")
        }
        t.access = access
        t.expires = Date().addingTimeInterval(Double(j["expires_in"] as? Int ?? 3600))
        store(t)
        return access
    }

    private func api(_ method: String, _ path: String, body: Any? = nil, query: [URLQueryItem] = []) async throws -> Any? {
        var c = URLComponents(string: "https://www.googleapis.com/calendar/v3/calendars/primary\(path)")!
        if !query.isEmpty { c.queryItems = query }
        return try await HTTP.json(method, c.url!, token: try await access(), body: body)
    }

    static func parseDate(_ obj: Any?) -> (Date, Bool)? {
        guard let o = obj as? [String: Any] else { return nil }
        if let s = o["dateTime"] as? String, let d = HTTP.iso.date(from: s) ?? HTTP.isoFraction.date(from: s) { return (d, false) }
        if let s = o["date"] as? String, let d = Day.date(s) { return (d, true) }
        return nil
    }

    func events(from: Date, to: Date) async throws -> [CalendarEvent] {
        let j = try await api("GET", "/events", query: [
            .init(name: "timeMin", value: HTTP.iso.string(from: from)), .init(name: "timeMax", value: HTTP.iso.string(from: to)),
            .init(name: "singleEvents", value: "true"), .init(name: "orderBy", value: "startTime"), .init(name: "maxResults", value: "250"),
        ]) as? [String: Any]
        return (j?["items"] as? [[String: Any]] ?? []).compactMap { e in
            guard (e["status"] as? String) != "cancelled", let id = e["id"] as? String,
                  let (s, allDay) = Self.parseDate(e["start"]), let (en, _) = Self.parseDate(e["end"]) else { return nil }
            let mine = ((e["extendedProperties"] as? [String: Any])?["private"] as? [String: Any])?["plain"] != nil
            return CalendarEvent(id: id, title: e["summary"] as? String ?? "Busy", start: s, end: en, location: e["location"] as? String,
                                 busy: (e["transparency"] as? String) != "transparent", source: .google, isAllDay: allDay,
                                 recurring: e["recurringEventId"] != nil, madeByPlain: mine,
                                 tags: ((e["extendedProperties"] as? [String: Any])?["private"] as? [String: Any])?["class"] != nil ? ["Class"] : [])
        }
    }

    private func body(_ b: PlanBlock) -> [String: Any] {
        [
            "summary": b.title,
            "start": ["dateTime": HTTP.iso.string(from: b.start)],
            "end": ["dateTime": HTTP.iso.string(from: b.end)],
            "transparency": b.busy ? "opaque" : "transparent",
            "description": "Planned with Wren in Plain." + (b.note.map { "\n\($0)" } ?? ""),
            "extendedProperties": ["private": ["plain": "1"]],
            "reminders": ["useDefault": false],
        ]
    }

    func create(_ block: PlanBlock) async throws -> String {
        (try await api("POST", "/events", body: body(block)) as? [String: Any])?["id"] as? String ?? ""
    }

    func update(_ id: String, _ block: PlanBlock) async throws { _ = try await api("PATCH", "/events/\(id)", body: body(block)) }
    func delete(_ id: String) async throws { _ = try await api("DELETE", "/events/\(id)") }

    func skip(_ event: CalendarEvent) async throws {
        _ = try await api("PATCH", "/events/\(event.id)", body: ["summary": "Skipping: \(event.title)", "transparency": "transparent"])
    }

    func addWeekly(_ c: TimetableClass, from: Date, until: Date) async throws {
        var day = Calendar.current.startOfDay(for: from)
        while Calendar.current.component(.weekday, from: day) != c.weekday { day = Calendar.current.date(byAdding: .day, value: 1, to: day)! }
        let local: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"; f.locale = Locale(identifier: "en_US_POSIX"); return f }()
        let rruleDay = ["", "SU", "MO", "TU", "WE", "TH", "FR", "SA"][c.weekday]
        let untilUTC: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyyMMdd'T'235959'Z'"; f.timeZone = TimeZone(identifier: "UTC"); return f }()
        guard let s = Day.at(day, c.start), let e = Day.at(day, c.end) else { return }
        let tz = TimeZone.current.identifier
        _ = try await api("POST", "/events", body: [
            "summary": c.title, "location": c.room ?? "",
            "start": ["dateTime": local.string(from: s), "timeZone": tz],
            "end": ["dateTime": local.string(from: e), "timeZone": tz],
            "recurrence": ["RRULE:FREQ=WEEKLY;BYDAY=\(rruleDay);UNTIL=\(untilUTC.string(from: until))"],
            "extendedProperties": ["private": ["plain": "1", "class": "1"]],
        ])
    }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
}

/// A one-shot HTTP listener on 127.0.0.1 that catches the OAuth redirect's query string.
final class LoopbackCatcher {
    private let listener: NWListener
    private var portCont: CheckedContinuation<UInt16, Error>?
    private var queryCont: CheckedContinuation<[String: String], Error>?
    private var got: [String: String]?

    init() throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: params)
    }

    func start() async throws -> UInt16 {
        try await withCheckedThrowingContinuation { cont in
            portCont = cont
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready: self.portCont?.resume(returning: self.listener.port?.rawValue ?? 0); self.portCont = nil
                case .failed(let e): self.portCont?.resume(throwing: e); self.portCont = nil
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] conn in self?.handle(conn) }
            listener.start(queue: .main)
        }
    }

    private func handle(_ conn: NWConnection) {
        conn.start(queue: .main)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            let text = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
            let path = text.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            var q: [String: String] = [:]
            URLComponents(string: "http://x\(path)")?.queryItems?.forEach { q[$0.name] = $0.value ?? "" }
            let page = """
            <html><body style="font:16px -apple-system;background:#14100E;color:#F1E6D3;display:grid;place-items:center;height:90vh">
            <div>You're connected. You can close this tab and go back to Plain.</div></body></html>
            """
            let resp = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n\(page)"
            conn.send(content: Data(resp.utf8), completion: .contentProcessed { _ in conn.cancel() })
            guard let self, q["code"] != nil || q["error"] != nil else { return }
            self.got = q
            self.queryCont?.resume(returning: q); self.queryCont = nil
            self.listener.cancel()
        }
    }

    func waitForQuery(timeout: TimeInterval) async throws -> [String: String] {
        if let got { return got }
        return try await withCheckedThrowingContinuation { cont in
            queryCont = cont
            DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let self, let c = self.queryCont else { return }
                self.queryCont = nil
                self.listener.cancel()
                c.resume(throwing: CalendarFailure.denied("Sign-in timed out."))
            }
        }
    }
}
