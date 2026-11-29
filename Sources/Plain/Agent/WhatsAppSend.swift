import AppKit
import SwiftUI

/// Messages to people on WhatsApp, from your own account, with your OK each time. Wren drafts; you press
/// Send (or text "send"); Plain opens that chat in WhatsApp with the text filled in and presses Return.
/// The number comes from WhatsApp's own chat list on the Mac, so nothing leaves the Mac to look it up.
/// No bridge, no server, nothing that could get the number banned.
struct WhatsAppDraft: Codable, Equatable {
    var name: String
    var phone: String       // digits, with country code
    var text: String
    var sent: Date?
}

enum WhatsAppSend {
    static var db: String { (NSHomeDirectory() as NSString).appendingPathComponent("Library/Group Containers/group.net.whatsapp.WhatsApp.shared/ChatStorage.sqlite") }

    /// One-to-one chats matching a name, most recent first: (name, digits).
    static func find(_ name: String) -> [(String, String)] {
        let rows = AppleMail.query(db, "SELECT IFNULL(ZPARTNERNAME,''), ZCONTACTJID FROM ZWACHATSESSION WHERE ZCONTACTJID LIKE '%@s.whatsapp.net' ORDER BY ZLASTMESSAGEDATE DESC LIMIT 400", [])
        let q = name.lowercased().trimmingCharacters(in: .whitespaces)
        func clean(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " } }
        let all = rows.compactMap { r -> (String, String)? in
            guard r.count == 2, let at = r[1].firstIndex(of: "@") else { return nil }
            let digits = String(r[1][..<at]).filter(\.isNumber)
            guard digits.count >= 8 else { return nil }
            return (r[0].trimmingCharacters(in: .whitespacesAndNewlines), digits)
        }
        if q.filter(\.isNumber).count >= 8 { let d = q.filter(\.isNumber); return all.filter { $0.1.hasSuffix(d) || d.hasSuffix($0.1) } }
        let exact = all.filter { clean($0.0) == clean(q) }
        if !exact.isEmpty { return exact }
        let words = clean(q).split(separator: " ").map(String.init)
        return all.filter { c in words.allSatisfy { clean(c.0).contains($0) } }
    }

    /// Opens the chat with the text in the box, then presses Return once WhatsApp is in front.
    static func send(_ d: WhatsAppDraft, done: @escaping (Bool, String) -> Void) {
        guard Outbound.allow("WhatsApp", to: d.name, d.text) else { done(true, "Test run: not sent"); return }
        var c = URLComponents()
        c.scheme = "whatsapp"; c.host = "send"
        c.queryItems = [URLQueryItem(name: "phone", value: d.phone), URLQueryItem(name: "text", value: d.text)]
        guard let url = c.url, NSWorkspace.shared.open(url) else { done(false, "WhatsApp didn't open. Is it installed?"); return }
        // Give WhatsApp a moment to show the chat, then send only if it's really the front app.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier?.lowercased().contains("whatsapp") == true else {
                done(false, "WhatsApp opened with the message ready; press Return there to send it."); return
            }
            let src = CGEventSource(stateID: .hidSystemState)
            for down in [true, false] { CGEvent(keyboardEventSource: src, virtualKey: 0x24, keyDown: down)?.post(tap: .cghidEventTap) }
            done(true, "Sent on WhatsApp to \(d.name)")
        }
    }
}

extension Planner {
    func sendWhatsApp(_ messageID: UUID, reply: ((String) -> Void)? = nil) {
        guard let m = messages.first(where: { $0.id == messageID }), let d = m.whatsapp, d.sent == nil else { reply?("There's no WhatsApp message waiting."); return }
        WhatsAppSend.send(d) { ok, text in
            if ok { self.updateMessage(messageID) { $0.whatsapp?.sent = Date() } }
            self.say(text, steps: ok ? [text] : [])
            reply?(text)
        }
        offered = nil
    }
}

/// A WhatsApp message Wren drafted: who, the text to edit, then Send.
struct WhatsAppCard: View {
    @ObservedObject var planner: Planner
    var message: WrenMessage
    var draft: WhatsAppDraft
    @StateObject private var text = Box("")

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "phone.bubble.fill").font(.system(size: 12)).foregroundStyle(Color(hex: 0x25D366))
                Text("WhatsApp to \(draft.name)").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(P.cream)
                Text("+\(draft.phone)").font(.system(size: 11, design: .monospaced)).foregroundStyle(P.dim)
                Spacer()
            }
            if let sent = draft.sent {
                Text(draft.text).font(.system(size: 13)).foregroundStyle(P.dust).fixedSize(horizontal: false, vertical: true)
                StepList(steps: ["Sent \(Day.time.string(from: sent))"])
            } else {
                TextEditor(text: Binding(get: { text.value.isEmpty ? draft.text : text.value }, set: { text.value = $0 }))
                    .font(.system(size: 13)).scrollContentBackground(.hidden).frame(minHeight: 60, maxHeight: 140)
                    .padding(6).background(RoundedRectangle(cornerRadius: P.r(8)).fill(P.ink0))
                    .overlay(RoundedRectangle(cornerRadius: P.r(8)).strokeBorder(P.rule2))
                HStack(spacing: 8) {
                    PButton("Send on WhatsApp", .primary) {
                        if !text.value.isEmpty, text.value != draft.text { planner.updateMessage(message.id) { $0.whatsapp?.text = text.value } }
                        planner.sendWhatsApp(message.id)
                    }
                    PButton("Discard", .quiet) { planner.updateMessage(message.id) { $0.whatsapp = nil } }
                    Spacer()
                    Text("Leaves this Mac → WhatsApp").font(.system(size: 11)).foregroundStyle(P.busy)
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).fill(P.ink2))
        .overlay(RoundedRectangle(cornerRadius: P.r(12), style: .continuous).strokeBorder(P.rule2))
    }
}
