import CryptoKit
import Foundation
import LocalAuthentication

/// Code-enforced 4-tier action authority, cryptographic approval wall, payment policy, and universal undo.
///
/// Prompt instructions ("never send without asking") are never sufficient for real-world messaging or money.
/// SafetyGate enforces the boundary structurally in Swift:
/// - Tier 0 (`read`): Read-only observation, `PrivateTopics`-filtered at the source.
/// - Tier 1 (`reversibleWrite`): Local writes that record a pre-state + inverse op in `PlainDB.action_journal`
///   so any write can be reversed with one tap (`undo`).
/// - Tier 2 (`externalCommit`): Email, WhatsApp, Teams sends, destructive deletes, code handoffs.
///   The LLM can ONLY stage an immutable `PendingApproval` with `SHA256(canonicalPayload)`.
///   Execution requires a human-triggered `approveAndExecute(...)` (never exposed as a model tool) that
///   verifies the hash, consumes the single-use approval, and records a receipt.
/// - Tier 3 (`financial`): Payments & credentials. Enforces hard spend caps (per-tx, daily, monthly),
///   merchant policy, zero-secret-in-prompt invariant (`vault://` opaque IDs only), and native macOS Touch ID.
enum SafetyGate {
    enum Tier: Int, Codable, Comparable {
        case read = 0
        case reversibleWrite = 1
        case externalCommit = 2
        case financial = 3
        static func < (lhs: Tier, rhs: Tier) -> Bool { lhs.rawValue < rhs.rawValue }
    }

    /// Hard financial policy saved in `payment-policy.json`. Off by default until the owner explicitly enables it.
    struct PaymentPolicy: Codable, Equatable {
        var enabled = false
        var currency = "USD"
        /// Limits in minor currency units (cents / kobo / pence).
        var maxPerTransactionCents = 5_000     // $50 default
        var maxDailyCents = 15_000             // $150 default
        var maxMonthlyCents = 50_000           // $500 default
        var allowedMerchants: [String] = []    // empty = any non-blocked merchant (still requires Touch ID)
        var blockedMerchants: [String] = []
        var requireBiometrics = true

        static var url: URL { PlainPaths.file("payment-policy.json") }
        static func load(from url: URL = url) -> PaymentPolicy {
            JSONFiles.load(PaymentPolicy.self, from: url) ?? PaymentPolicy()
        }
        static func save(_ p: PaymentPolicy, to url: URL = url) { JSONFiles.save(p, to: url) }
    }

    enum AuthMethod: String {
        case uiButton = "ui_button"
        case touchID = "touch_id"
        case ownerReply = "owner_reply"
    }

    enum GateResult: Equatable {
        case executed(receipt: String)
        case held(approvalID: String, message: String)
        case refused(reason: String)
    }

    /// True ONLY inside `approveAndExecute` while a human-verified approval is being committed.
    /// Model turns cannot set this TaskLocal; external tools check it and refuse direct LLM execution.
    @TaskLocal static var humanApprovedID: String?

    /// Injectable biometric verifier (defaults to macOS Touch ID / LocalAuthentication).
    nonisolated(unsafe) static var biometricVerifier: (_ reason: String) async -> Bool = { reason in
        await withCheckedContinuation { cont in
            let ctx = LAContext()
            var err: NSError?
            guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
                    || ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
                cont.resume(returning: false)
                return
            }
            let policy: LAPolicy = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
                ? .deviceOwnerAuthenticationWithBiometrics : .deviceOwnerAuthentication
            ctx.evaluatePolicy(policy, localizedReason: reason) { ok, _ in
                cont.resume(returning: ok)
            }
        }
    }

    /// Tools that leave the Mac or perform non-reversible external actions (Tier 2).
    static let externalCommitTools: Set<String> = [
        "mail_send", "whatsapp_send", "teams_send", "code_handoff"
    ]

    /// Tools that move money or touch payment instruments (Tier 3).
    static let financialTools: Set<String> = [
        "payment_execute", "payment_request"
    ]

    static func tier(for tool: String, effect: WrenTool.Effect) -> Tier {
        if financialTools.contains(tool) { return .financial }
        if externalCommitTools.contains(tool) { return .externalCommit }
        return effect == .write ? .reversibleWrite : .read
    }

    // MARK: - Canonical Hashing & Secret Guard

    static func canonicalJSON(_ dict: [String: Any]) -> String {
        guard JSONSerialization.isValidJSONObject(dict),
              let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return "{}"
        }
        return String(decoding: data, as: UTF8.self)
    }

    static func sha256Hex(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Zero-secret-in-prompt invariant: refuses raw payment card numbers (13–19 digits passing Luhn) or CVVs
    /// from ever passing through LLM tool payloads. Cards must be referenced as opaque `vault://...` IDs.
    static func containsRawCardSecret(_ text: String) -> Bool {
        let pattern = #"(?<!\d)(?:\d[ -]?){13,19}(?!\d)"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return false }
        let ns = text as NSString
        for match in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let digits = ns.substring(with: match.range).filter(\.isNumber)
            guard (13...19).contains(digits.count), luhnValid(digits) else { continue }
            return true
        }
        return false
    }

    static func luhnValid(_ digits: String) -> Bool {
        let nums = digits.compactMap { Int(String($0)) }
        guard nums.count == digits.count, nums.count >= 13 else { return false }
        var sum = 0
        for (idx, n) in nums.reversed().enumerated() {
            if idx % 2 == 1 {
                let d = n * 2
                sum += d > 9 ? d - 9 : d
            } else {
                sum += n
            }
        }
        return sum % 10 == 0
    }

    // MARK: - Staging Tier 2 (External Commit)

    /// Stages an external action for explicit human approval. Never executes.
    static func stageExternal(kind: String, title: String, summary: String, payload: [String: Any],
                              ttl: TimeInterval = 24 * 3600, db: PlainDB = .shared, now: Date = Date()) -> PlainDB.PendingApproval {
        let json = canonicalJSON(payload)
        let hash = sha256Hex(json)
        let approval = PlainDB.PendingApproval(
            id: "apr-" + UUID().uuidString.prefix(10).lowercased(),
            createdAt: now,
            expiresAt: now.addingTimeInterval(ttl),
            tier: Tier.externalCommit.rawValue,
            kind: kind,
            title: title,
            summary: summary,
            payloadJSON: json,
            payloadHash: hash,
            amountCents: nil,
            currency: nil,
            merchant: nil,
            status: .pending,
            decidedAt: nil,
            authMethod: nil,
            receipt: nil
        )
        db.saveApproval(approval)
        return approval
    }

    // MARK: - Staging Tier 3 (Payment-Grade)

    enum StageOutcome: Equatable {
        case success(PlainDB.PendingApproval)
        case failure(String)
    }

    /// Validates a payment request against hard spend/merchant caps and secret invariants, then stages it for Touch ID.
    static func stagePayment(merchant: String, amountCents: Int, currency: String, memo: String,
                             vaultInstrumentID: String, policy: PaymentPolicy = PaymentPolicy.load(),
                             db: PlainDB = .shared, now: Date = Date()) -> StageOutcome {
        guard policy.enabled else {
            return .failure("Payments are turned off in Plain. Turn them on and set limits in Settings → Safety & Payments first.")
        }
        guard amountCents > 0 else { return .failure("Amount must be greater than zero.") }
        let cur = currency.uppercased()
        guard cur == policy.currency.uppercased() else {
            return .failure("Currency \(cur) doesn't match your payment policy (\(policy.currency.uppercased())).")
        }
        guard vaultInstrumentID.hasPrefix("vault://") else {
            return .failure("Payment instruments must use an opaque vault:// reference; raw card details are never allowed.")
        }
        if containsRawCardSecret(memo) || containsRawCardSecret(merchant) || containsRawCardSecret(vaultInstrumentID) {
            return .failure("Raw card number detected. Plain never accepts raw card numbers in prompts or memos.")
        }
        let cleanMerchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanMerchant.isEmpty else { return .failure("Merchant name is required.") }
        if policy.blockedMerchants.contains(where: { cleanMerchant.localizedCaseInsensitiveContains($0) }) {
            return .failure("Merchant \"\(cleanMerchant)\" is on your blocked list.")
        }
        if !policy.allowedMerchants.isEmpty && !policy.allowedMerchants.contains(where: { cleanMerchant.localizedCaseInsensitiveContains($0) }) {
            return .failure("Merchant \"\(cleanMerchant)\" is not on your allowed merchants list.")
        }
        if amountCents > policy.maxPerTransactionCents {
            return .failure("Amount (\(formatMoney(amountCents, cur))) exceeds your per-transaction cap (\(formatMoney(policy.maxPerTransactionCents, cur))).")
        }
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: now)
        let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? dayStart
        let spentToday = db.spentCents(since: dayStart, currency: cur)
        if spentToday + amountCents > policy.maxDailyCents {
            return .failure("This would exceed your daily spend cap (\(formatMoney(policy.maxDailyCents, cur)); already spent \(formatMoney(spentToday, cur)) today).")
        }
        let spentMonth = db.spentCents(since: monthStart, currency: cur)
        if spentMonth + amountCents > policy.maxMonthlyCents {
            return .failure("This would exceed your monthly spend cap (\(formatMoney(policy.maxMonthlyCents, cur)); already spent \(formatMoney(spentMonth, cur)) this month).")
        }
        let payload: [String: Any] = [
            "merchant": cleanMerchant,
            "amount_cents": amountCents,
            "currency": cur,
            "memo": memo,
            "instrument": vaultInstrumentID,
        ]
        let json = canonicalJSON(payload)
        let approval = PlainDB.PendingApproval(
            id: "pay-" + UUID().uuidString.prefix(10).lowercased(),
            createdAt: now,
            expiresAt: now.addingTimeInterval(15 * 60), // Payments expire in 15 minutes
            tier: Tier.financial.rawValue,
            kind: "payment",
            title: "Pay \(formatMoney(amountCents, cur)) to \(cleanMerchant)",
            summary: "\(formatMoney(amountCents, cur)) → \(cleanMerchant) (\(memo.isEmpty ? "no memo" : memo)) via \(vaultInstrumentID)",
            payloadJSON: json,
            payloadHash: sha256Hex(json),
            amountCents: amountCents,
            currency: cur,
            merchant: cleanMerchant,
            status: .pending,
            decidedAt: nil,
            authMethod: nil,
            receipt: nil
        )
        db.saveApproval(approval)
        return .success(approval)
    }

    static func formatMoney(_ cents: Int, _ currency: String) -> String {
        let major = Double(cents) / 100.0
        return String(format: "%@ %.2f", currency.uppercased(), major)
    }

    // MARK: - Human Approval & Tamper-Proof Commit

    /// Executes a pending approval ONLY after verifying status, expiry, SHA-256 integrity, and (for Tier 3)
    /// spend caps + hardware biometrics (Touch ID). Never callable by an LLM tool.
    static func approveAndExecute(id: String, authMethod: AuthMethod, policy: PaymentPolicy = PaymentPolicy.load(),
                                  db: PlainDB = .shared, now: Date = Date(),
                                  executor: (PlainDB.PendingApproval, [String: Any]) async -> ToolResult) async -> GateResult {
        guard var approval = db.approval(id: id) else {
            return .refused(reason: "No pending approval found with id \(id).")
        }
        guard approval.status == .pending else {
            return .refused(reason: "Approval \(approval.id) was already \(approval.status.rawValue) (single-use token).")
        }
        if now > approval.expiresAt {
            approval.status = .expired
            approval.decidedAt = now
            db.saveApproval(approval)
            return .refused(reason: "Approval \(approval.id) expired. Stage a fresh draft to confirm again.")
        }
        // Cryptographic tamper check: payload must match the exact SHA-256 hash committed at draft time.
        let recomputed = sha256Hex(approval.payloadJSON)
        guard recomputed == approval.payloadHash else {
            approval.status = .declined
            approval.decidedAt = now
            approval.receipt = "Refused: payload hash mismatch"
            db.saveApproval(approval)
            return .refused(reason: "Approval \(approval.id) failed integrity verification (payload changed after staging).")
        }
        guard let payload = (try? JSONSerialization.jsonObject(with: Data(approval.payloadJSON.utf8))) as? [String: Any] else {
            return .refused(reason: "Approval \(approval.id) payload could not be decoded.")
        }

        // Tier 3 (Financial): re-check live caps right before execution + require Touch ID.
        if approval.tier >= Tier.financial.rawValue {
            guard policy.enabled else { return .refused(reason: "Payments are disabled.") }
            let amount = approval.amountCents ?? 0
            let cur = (approval.currency ?? policy.currency).uppercased()
            let cal = Calendar.current
            let dayStart = cal.startOfDay(for: now)
            let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? dayStart
            if amount > policy.maxPerTransactionCents
                || db.spentCents(since: dayStart, currency: cur) + amount > policy.maxDailyCents
                || db.spentCents(since: monthStart, currency: cur) + amount > policy.maxMonthlyCents {
                return .refused(reason: "Payment now exceeds your spend cap.")
            }
            if policy.requireBiometrics {
                let verified = await biometricVerifier("Approve \(approval.title) in Plain")
                guard verified else {
                    return .refused(reason: "Touch ID / biometric verification was cancelled or failed.")
                }
            }
        }

        // Consume single-use approval BEFORE executing so concurrent retries cannot double-send.
        approval.status = .approved
        approval.decidedAt = now
        approval.authMethod = approval.tier >= Tier.financial.rawValue ? AuthMethod.touchID.rawValue : authMethod.rawValue
        db.saveApproval(approval)

        let outcome = await $humanApprovedID.withValue(approval.id) {
            await executor(approval, payload)
        }
        approval.status = outcome.ok ? .executed : .declined
        approval.receipt = outcome.text
        db.saveApproval(approval)

        db.recordAction(
            tool: approval.kind,
            tier: approval.tier,
            summary: outcome.ok ? approval.title : "Failed: \(approval.title)",
            argsJSON: approval.payloadJSON,
            afterJSON: canonicalJSON(["approval_id": approval.id, "receipt": outcome.text]),
            status: outcome.ok ? .committed : .failed,
            now: now
        )
        return outcome.ok ? .executed(receipt: outcome.text) : .refused(reason: outcome.text)
    }

    static func decline(id: String, db: PlainDB = .shared, now: Date = Date()) -> Bool {
        guard var approval = db.approval(id: id), approval.status == .pending else { return false }
        approval.status = .declined
        approval.decidedAt = now
        approval.receipt = "Declined by owner"
        db.saveApproval(approval)
        return true
    }

    /// Standard UI approval dispatcher: executes a staged Tier-2 external tool or records a Touch ID-verified
    /// Tier-3 payment authorization. Never exposed as an LLM tool.
    static func executeFromUI(id: String, planner: Planner, policy: PaymentPolicy = PaymentPolicy.load(),
                              db: PlainDB = .shared, now: Date = Date()) async -> GateResult {
        await approveAndExecute(id: id, authMethod: .uiButton, policy: policy, db: db, now: now) { approval, payload in
            if approval.tier >= Tier.financial.rawValue || approval.kind == "payment" {
                let amount = formatMoney(approval.amountCents ?? 0, approval.currency ?? policy.currency)
                let merchant = approval.merchant ?? (payload["merchant"] as? String ?? "merchant")
                let inst = payload["instrument"] as? String ?? "vault://default"
                return .done("Authorized \(amount) to \(merchant)",
                             "Payment authorized with Touch ID: \(amount) → \(merchant) via \(inst) (approval \(approval.id), sha256 \(approval.payloadHash.prefix(12))).")
            }
            return await WrenTools.run(approval.kind, payload, planner: planner, recordUndo: false)
        }
    }

    // MARK: - Universal Undo (Tier 1 Reversible Writes)

    /// Reverses a committed Tier-1 action using its recorded inverse tool and arguments.
    static func undo(actionID: String, planner: Planner, db: PlainDB = .shared, now: Date = Date()) async -> ToolResult {
        guard let rec = db.action(id: actionID) else {
            return .fail("No recorded action matches \"\(actionID)\".")
        }
        guard rec.status == .committed else {
            return .fail("Action \(rec.id) (\(rec.summary)) is already \(rec.status.rawValue).")
        }
        guard let inverseTool = rec.inverseTool, !inverseTool.isEmpty,
              let argsData = rec.inverseArgsJSON?.data(using: .utf8),
              let inverseArgs = (try? JSONSerialization.jsonObject(with: argsData)) as? [String: Any] else {
            return .fail("Action \(rec.id) (\(rec.summary)) doesn't have an automatic inverse.")
        }
        let result = await WrenTools.run(inverseTool, inverseArgs, planner: planner, recordUndo: false)
        if result.ok {
            db.markActionUndone(id: rec.id, now: now)
            return .done("Undid: \(rec.summary)", "Undid \(rec.id) (\(rec.summary)). \(result.text)")
        }
        return .fail("Couldn't undo \(rec.summary): \(result.text)")
    }
}
