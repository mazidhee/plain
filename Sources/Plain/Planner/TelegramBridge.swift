import Foundation

/// Talk to Wren from your phone through a Telegram bot of your own. Unlike texting yourself on
/// iMessage, a bot is a separate contact, so nothing comes back twice. Make the bot with @BotFather,
/// paste its token, then press Start in the bot: that chat becomes the only one Wren listens to.
final class TelegramBridge: ObservableObject {
    @Published private(set) var botName: String?
    @Published private(set) var chatName: String?
    @Published private(set) var problem: String?
    @Published private(set) var lastHeard: Date?
    @Published private(set) var checking = false

    private let planner: Planner
    private var polling: Task<Void, Never>?
    private var offset: Int64 = 0
    private let d = UserDefaults.standard
    static let keychainAccount = "telegram-bot"

    init(planner: Planner) { self.planner = planner }

    var token: String? { Keychain.read(Self.keychainAccount) }
    var chatID: Int64? { d.object(forKey: "telegramChat") as? Int64 }
    var hasToken: Bool { token?.isEmpty == false }
    /// A token and a chat that pressed Start.
    var isConnected: Bool { hasToken && chatID != nil }

    func start() {
        botName = d.string(forKey: "telegramBot")
        chatName = d.string(forKey: "telegramChatName")
        guard hasToken else { return }
        poll()
    }

    /// Checks the token with Telegram and starts listening for the user's Start.
    func connect(token raw: String) {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        checking = true
        problem = nil
        Task {
            do {
                let me = try await call("getMe", token: t)
                let name = (me["username"] as? String).map { "@\($0)" } ?? "your bot"
                Keychain.write(Self.keychainAccount, t)
                await MainActor.run {
                    self.botName = name
                    self.d.set(name, forKey: "telegramBot")
                    self.d.removeObject(forKey: "telegramChat")
                    self.checking = false
                    self.poll()
                }
            } catch {
                await MainActor.run { self.checking = false; self.problem = "Telegram didn't accept that token. Copy it again from @BotFather." }
            }
        }
    }

    func disconnect() {
        polling?.cancel()
        Keychain.write(Self.keychainAccount, nil)
        for k in ["telegramChat", "telegramChatName", "telegramBot"] { d.removeObject(forKey: k) }
        botName = nil; chatName = nil; problem = nil
    }

    // MARK: Listening

    private func poll() {
        polling?.cancel()
        polling = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let token = self.token else { return }
                do {
                    let updates = try await self.call("getUpdates", token: token, params: ["offset": self.offset, "timeout": 25], timeout: 35)
                    for u in (updates["result"] as? [[String: Any]]) ?? [] { await self.handle(u) }
                    await MainActor.run { if self.problem != nil { self.problem = nil } }
                } catch {
                    if Task.isCancelled { return }
                    await MainActor.run { self.problem = "Can't reach Telegram right now. Plain keeps trying." }
                    try? await Task.sleep(nanoseconds: 20_000_000_000)
                }
            }
        }
    }

    private func handle(_ u: [String: Any]) async {
        if let id = u["update_id"] as? Int64 { offset = max(offset, id + 1) } else if let id = u["update_id"] as? Int { offset = max(offset, Int64(id) + 1) }
        guard let m = u["message"] as? [String: Any], let chat = m["chat"] as? [String: Any],
              let text = (m["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
        let id = (chat["id"] as? Int64) ?? (chat["id"] as? Int).map(Int64.init) ?? 0
        await MainActor.run {
            // The first chat to press Start is the user's; any other is ignored.
            if self.chatID == nil, chat["type"] as? String == "private" {
                self.d.set(id, forKey: "telegramChat")
                let name = (chat["first_name"] as? String) ?? (chat["username"] as? String) ?? "you"
                self.d.set(name, forKey: "telegramChatName")
                self.chatName = name
                self.objectWillChange.send()
                self.send("Hi \(name), I'm Wren. Text me anything about your day: \"today\", \"next\", \"a friend's over at 6\". Reminders come here when you're away from the Mac.")
                if text == "/start" { return }
            }
            guard id == self.chatID else { return }
            self.lastHeard = Date()
            self.planner.handleRemote(text, via: "Telegram") { [weak self] in self?.send($0) }
        }
    }

    // MARK: Sending

    func send(_ text: String) {
        guard let token, let chat = chatID, Outbound.allow("Telegram", to: "\(chat)", text) else { return }
        Task { _ = try? await call("sendMessage", token: token, params: ["chat_id": chat, "text": text, "disable_web_page_preview": true]) }
    }

    func test() { send("I'm here. Try: today, tomorrow, next, or tell me what changed.") }

    private func call(_ method: String, token: String, params: [String: Any] = [:], timeout: TimeInterval = 15) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: "https://api.telegram.org/bot\(token)/\(method)")!)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: params)
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let j = try JSONSerialization.jsonObject(with: data) as? [String: Any], j["ok"] as? Bool == true else {
            throw CalendarFailure.network("Telegram said no")
        }
        if let r = j["result"] as? [String: Any] { return r }
        return j
    }
}
