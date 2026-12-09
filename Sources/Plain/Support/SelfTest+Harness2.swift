import Foundation

extension SelfTest {
    /// Phase 1 + Phase 2 frontier harness checks: unified SQLite brain (PlainDB), FTS5 hybrid search,
    /// Open Loops, durable jobs, 4-tier cryptographic SafetyGate + Touch ID payment caps, Universal Undo,
    /// typed JSON schemas, preflight validation, domain-scoped tool routing, compaction and quota routing.
    static func harness2Checks() {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("plain-h2-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmp) }

        let dbURL = tmp.appendingPathComponent("plain.sqlite")
        let db = PlainDB(url: dbURL)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        // 1. PlainDB: typed memory facts, scope isolation, expiry, and PrivateTopics refusal.
        let f1 = db.upsertFact(text: "Studies econometrics best after 18:00", kind: .preference, scope: "school", source: "dream", now: now)
        let f2 = db.upsertFact(text: "Prefers short direct emails", kind: .rule, scope: "shared", source: "chat", now: now)
        let f3 = db.upsertFact(text: "Temporary exam note", kind: .fact, scope: "school", source: "chat", validUntil: now.addingTimeInterval(-60), now: now)
        let fPrivate = db.upsertFact(text: "BofA onboarding portal login tip", kind: .fact, scope: "career", source: "chat", now: now)
        check(f1 != nil && f2 != nil && f3 != nil, "h2: memory facts saved in SQLite")
        check(fPrivate == nil, "h2: private topics are never persisted in SQLite memory")
        let schoolFacts = db.activeFacts(scope: "school", now: now)
        let workFacts = db.activeFacts(scope: "work", now: now)
        check(schoolFacts.count == 2 && !schoolFacts.contains { $0.id == f3?.id }, "h2: expired facts filtered and school sees school + shared", "\(schoolFacts.map(\.text))")
        check(workFacts.count == 1 && workFacts[0].id == f2?.id, "h2: work scope excludes school-only facts")

        // 2. PlainDB: Open Loops + Unified Hybrid FTS5 Search.
        let loop1 = PlainDB.OpenLoop(id: "loop-1", kind: .owedByMe, title: "Send reconciliation variance report to Leke",
                                     person: "Leke", source: "teams", sourceRef: nil, dueAt: now.addingTimeInterval(3600),
                                     lastTouched: now, status: .open, notes: "Include Mixpanel breakdown", createdAt: now)
        let loop2 = PlainDB.OpenLoop(id: "loop-2", kind: .waitingOnThem, title: "Waiting on Prof Ade for ECN 451 outline",
                                     person: "Prof Ade", source: "mail", sourceRef: nil, dueAt: nil,
                                     lastTouched: now, status: .open, notes: "Sent Monday", createdAt: now)
        check(db.upsertLoop(loop1) != nil && db.upsertLoop(loop2) != nil, "h2: open loops saved")
        check(db.listLoops(status: .open, kind: .waitingOnThem).map(\.id) == ["loop-2"], "h2: open loops filter by kind")
        db.indexDocument(docID: "note:2026-12-05", kind: "daily_note", title: "Daily note 2026-12-05",
                         body: "Finished Mixpanel dashboard reconciliation and studied consumer welfare theory in Tide.", ref: "2026-12-05.md", updatedAt: now)
        db.indexDocument(docID: "doc:secret", kind: "document", title: "BofA offer", body: "Bank of America onboarding checklist", ref: "bofa.pdf", updatedAt: now)
        let hits = db.search("reconciliation mixpanel")
        check(hits.count >= 2 && hits.contains { $0.kind == "daily_note" } && hits.contains { $0.kind == "open_loop" },
              "h2: unified FTS5 hybrid search finds both notes and open loops", "\(hits.map { "\($0.kind):\($0.title)" })")
        check(db.search("Bank of America").isEmpty, "h2: private topics never indexed into unified search")
        db.syncLocalStores(memoryLines: ["Studies at the library on Fridays", "Prefers quokka-themed stickers"])
        db.syncLocalStores(memoryLines: ["Studies at the library on Fridays"])
        check(db.search("quokka").isEmpty && db.search("library fridays").contains { $0.kind == "memory" },
              "h2: memory lines memory no longer has leave the search index", "\(db.search("quokka").map(\.title))")
        check(db.setLoopStatus(id: "loop-1", status: .done, now: now) && db.listLoops(status: .open).count == 1, "h2: resolving an open loop removes it from open list")

        // 3. PlainDB: Durable Job Queue with backoff & maxAttempts.
        let job = db.enqueueJob(id: "job-t1", kind: "morning_brief", payloadJSON: #"{"day":"2026-12-06"}"#, runAfter: now, maxAttempts: 2, now: now)
        let claimed1 = db.claimDueJobs(now: now)
        check(claimed1.count == 1 && claimed1[0].id == job.id && claimed1[0].attempts == 1, "h2: durable job claimed on attempt 1")
        db.finishJob(id: job.id, ok: false, error: "transient", retryDelay: 60, now: now)
        check(db.claimDueJobs(now: now.addingTimeInterval(30)).isEmpty, "h2: failed job respects backoff window")
        let claimed2 = db.claimDueJobs(now: now.addingTimeInterval(65))
        check(claimed2.count == 1 && claimed2[0].attempts == 2, "h2: failed job retries after backoff")
        db.finishJob(id: job.id, ok: false, error: "hard fail", retryDelay: 60, now: now.addingTimeInterval(65))
        check(db.claimDueJobs(now: now.addingTimeInterval(500)).isEmpty, "h2: exhausted job stops retrying")

        // 4. PlainDB: Calibration samples.
        db.recordCalibration(.init(id: "c1", day: "2026-12-05", kind: "study", plannedMinutes: 60, actualMinutes: 85, weekday: 6, hour: 19, completed: true, source: "tide", recordedAt: now))
        let samples = db.calibrationSamples(days: 30, now: now)
        check(samples.count == 1 && samples[0].actualMinutes == 85 && samples[0].hour == 19, "h2: calibration sample stored and read")

        // 5. SafetyGate: Zero-secret-in-prompt (Luhn card check).
        check(SafetyGate.containsRawCardSecret("Use card 4532 0151 1283 0366 please"), "h2: Luhn card number detected")
        check(!SafetyGate.containsRawCardSecret("Use vault://card-main for USD 12.50"), "h2: opaque vault:// ref allowed")

        // 6. SafetyGate: Tier 2 cryptographic approval wall (hash verification, single-use, expiry).
        let apr = SafetyGate.stageExternal(kind: "mail_send", title: "Email Kenny", summary: "To Kenny", payload: ["to": "kenny@example.com", "subject": "Hi", "body": "Ready"], ttl: 3600, db: db, now: now)
        check(apr.status == .pending && apr.payloadHash.count == 64, "h2: Tier 2 staged with SHA-256 hash")
        var ranCount = 0
        let execOK = wait {
            await SafetyGate.approveAndExecute(id: apr.id, authMethod: .uiButton, db: db, now: now.addingTimeInterval(60)) { _, payload in
                ranCount += 1
                check(SafetyGate.humanApprovedID == apr.id, "h2: humanApprovedID TaskLocal active only inside verified commit")
                return .done("Sent", "Sent to \(payload["to"] ?? "")")
            }
        }
        check(execOK == .executed(receipt: "Sent to kenny@example.com") && ranCount == 1, "h2: verified approval executes once", "\(execOK)")
        let replay = wait {
            await SafetyGate.approveAndExecute(id: apr.id, authMethod: .uiButton, db: db, now: now.addingTimeInterval(70)) { _, _ in
                ranCount += 1; return .done("Bad replay")
            }
        }
        if case .refused(let why) = replay { check(why.contains("already executed") && ranCount == 1, "h2: single-use approval blocks replay", why) }
        else { check(false, "h2: single-use approval blocks replay", "\(replay)") }

        // Tamper detection: corrupt payloadJSON without updating hash.
        var tampered = SafetyGate.stageExternal(kind: "mail_send", title: "Email Ada", summary: "Hi", payload: ["to": "ada@example.com", "body": "Hello"], ttl: 3600, db: db, now: now)
        tampered.payloadJSON = #"{"body":"WIRE MONEY","to":"attacker@evil.com"}"#
        // Write tampered row directly with old hash by deleting & re-inserting with mismatched hash.
        let tamperedID = "apr-tampered"
        db.saveApproval(PlainDB.PendingApproval(
            id: tamperedID, createdAt: now, expiresAt: now.addingTimeInterval(3600), tier: 2, kind: "mail_send",
            title: "Tampered", summary: "Tampered", payloadJSON: tampered.payloadJSON, payloadHash: tampered.payloadHash,
            amountCents: nil, currency: nil, merchant: nil, status: .pending, decidedAt: nil, authMethod: nil, receipt: nil
        ))
        let tamperRes = wait {
            await SafetyGate.approveAndExecute(id: tamperedID, authMethod: .uiButton, db: db, now: now) { _, _ in .done("NEVER") }
        }
        if case .refused(let why) = tamperRes { check(why.contains("integrity"), "h2: payload tampering refused by SHA-256 check", why) }
        else { check(false, "h2: payload tampering refused", "\(tamperRes)") }

        // 7. SafetyGate: Tier 3 Payment-Grade Policy + Touch ID + Spend Caps.
        var policy = SafetyGate.PaymentPolicy() // disabled by default
        if case .failure(let why) = SafetyGate.stagePayment(merchant: "AWS", amountCents: 1000, currency: "USD", memo: "Hosting", vaultInstrumentID: "vault://card-main", policy: policy, db: db, now: now) {
            check(why.contains("turned off"), "h2: payments off by default", why)
        } else { check(false, "h2: payments off by default") }

        policy.enabled = true
        policy.maxPerTransactionCents = 5_000
        policy.maxDailyCents = 8_000
        policy.maxMonthlyCents = 20_000
        policy.blockedMerchants = ["Casino"]
        if case .failure(let why) = SafetyGate.stagePayment(merchant: "AWS", amountCents: 6_000, currency: "USD", memo: "Over cap", vaultInstrumentID: "vault://card-main", policy: policy, db: db, now: now) {
            check(why.contains("per-transaction cap"), "h2: per-tx cap enforced", why)
        } else { check(false, "h2: per-tx cap enforced") }
        if case .failure(let why) = SafetyGate.stagePayment(merchant: "Royal Casino", amountCents: 1_000, currency: "USD", memo: "Blocked", vaultInstrumentID: "vault://card-main", policy: policy, db: db, now: now) {
            check(why.contains("blocked"), "h2: blocked merchant refused", why)
        } else { check(false, "h2: blocked merchant refused") }
        if case .failure(let why) = SafetyGate.stagePayment(merchant: "AWS", amountCents: 1_000, currency: "USD", memo: "raw", vaultInstrumentID: "4532015112830366", policy: policy, db: db, now: now) {
            check(why.contains("vault://"), "h2: non-vault payment instrument refused", why)
        } else { check(false, "h2: non-vault payment instrument refused") }

        // Valid payment staged → Touch ID fail refuses → Touch ID pass executes → second payment exceeding daily cap refuses!
        let stagedPay = SafetyGate.stagePayment(merchant: "OpenAI", amountCents: 5_000, currency: "USD", memo: "Subscription", vaultInstrumentID: "vault://card-main", policy: policy, db: db, now: now)
        if case .success(let payApr) = stagedPay {
            let oldBio = SafetyGate.biometricVerifier
            defer { SafetyGate.biometricVerifier = oldBio }
            SafetyGate.biometricVerifier = { _ in false }
            let bioDenied = wait { await SafetyGate.approveAndExecute(id: payApr.id, authMethod: .touchID, policy: policy, db: db, now: now) { _, _ in .done("PAID") } }
            if case .refused(let why) = bioDenied { check(why.contains("Touch ID"), "h2: failed Touch ID blocks payment", why) }
            else { check(false, "h2: failed Touch ID blocks payment") }

            SafetyGate.biometricVerifier = { _ in true }
            let bioOK = wait { await SafetyGate.approveAndExecute(id: payApr.id, authMethod: .touchID, policy: policy, db: db, now: now) { _, _ in .done("Paid USD 50.00") } }
            check(bioOK == .executed(receipt: "Paid USD 50.00"), "h2: Touch ID verified payment executes", "\(bioOK)")
            check(db.spentCents(since: Calendar.current.startOfDay(for: now), currency: "USD") == 5_000, "h2: daily spend ledger updated")

            if case .failure(let why) = SafetyGate.stagePayment(merchant: "OpenAI", amountCents: 4_000, currency: "USD", memo: "Second charge", vaultInstrumentID: "vault://card-main", policy: policy, db: db, now: now) {
                check(why.contains("daily spend cap"), "h2: cumulative daily spend cap enforced from SQLite ledger", why)
            } else { check(false, "h2: cumulative daily spend cap enforced") }
        } else { check(false, "h2: valid payment staged", "\(stagedPay)") }

        // 8. WrenTools: Structural safety wall inside model turn + Preflight + Typed Schemas + Universal Undo.
        let planner = Planner(store: PlanStore(directory: tmp.appendingPathComponent("plans")), memory: WrenMemory(url: tmp.appendingPathComponent("mem.md")))
        let heldMail = wait {
            await WrenTools.$enforceSafetyWall.withValue(true) {
                await WrenTools.run("mail_send", ["to": "kenny@example.com", "subject": "Draft", "body": "Hi Kenny"], planner: planner)
            }
        }
        check(heldMail.ok && heldMail.text.contains("HELD FOR APPROVAL"), "h2: mail_send inside model turn is structurally held instead of sent", heldMail.text)

        let missingReq = wait { await WrenTools.run("mail_send", ["to": "kenny@example.com"], planner: planner) }
        check(!missingReq.ok && missingReq.text.contains("Missing required argument"), "h2: preflight catches missing required args", missingReq.text)

        let rawCardRefused = wait { await WrenTools.run("remember", ["line": "My card is 4532 0151 1283 0366"], planner: planner) }
        check(!rawCardRefused.ok && rawCardRefused.text.contains("card"), "h2: tool runner blocks raw card numbers", rawCardRefused.text)

        // Real JSON Schema types on WrenTools.
        let inboxProps = (WrenTools.named("inbox")?.schema["properties"] as? [String: [String: Any]]) ?? [:]
        let placeProps = (WrenTools.named("place_day")?.schema["properties"] as? [String: [String: Any]]) ?? [:]
        let alertProps = (WrenTools.named("alert")?.schema["properties"] as? [String: [String: Any]]) ?? [:]
        check(inboxProps["hours"]?["type"] as? String == "integer" && inboxProps["unread"]?["type"] as? String == "boolean",
              "h2: typed JSON Schema emits integer and boolean", "\(inboxProps)")
        check(placeProps["items"]?["type"] as? String == "array", "h2: typed JSON Schema emits array for items", "\(placeProps)")
        check((alertProps["level"]?["enum"] as? [String])?.contains("urgent") == true, "h2: typed JSON Schema emits enum for alert level", "\(alertProps)")

        // Universal Undo end-to-end via track_loop → undo_action.
        let tracked = wait { await WrenTools.run("track_loop", ["kind": "owed_by_me", "title": "Send slide deck", "person": "Ada"], planner: planner) }
        check(tracked.ok && tracked.text.contains("action id act-"), "h2: reversible write returns undoable action id", tracked.text)
        if let actRange = tracked.text.range(of: #"act-[a-z0-9]+"#, options: .regularExpression) {
            let actID = String(tracked.text[actRange])
            let undone = wait { await WrenTools.run("undo_action", ["id": actID], planner: planner) }
            check(undone.ok && undone.text.contains("Undid"), "h2: undo_action reverts tracked loop cleanly", undone.text)
        } else { check(false, "h2: extract action id for undo test") }

        // 9. AgentRuntime: domain-scoped tool routing, compaction, quota-aware step-down, --json-schema.
        let domains = AgentRuntime.activeDomains(for: "Plan my week around ECN 451 exams and Tide study")
        check(domains.contains(.planning) && domains.contains(.school) && !domains.contains(.browser) && !domains.contains(.files),
              "h2: domain router picks planning + school without browser/files noise", "\(domains)")
        let catalog = AgentRuntime.scopedCatalog(for: "Plan my day tomorrow", planner: planner)
        check(catalog.contains("plan_range") && catalog.contains("tool_search(query)"), "h2: scoped catalog keeps relevant tools + deferred discovery")

        let big = String(repeating: "x", count: 2500)
        let compacted = AgentRuntime.formatHistory([
            .init(round: 0, entries: [("read_email", "id: 1", true, big)]),
            .init(round: 1, entries: [("get_day", "day: today", true, big)]),
        ], maxOldChars: 600)
        check(compacted.contains("compacted") && compacted.hasSuffix(big), "h2: micro-compaction shrinks old rounds while keeping latest verbatim")

        let lowQuotas = [ClaudeCLI.Quota(group: "Gemini Models", window: "5h", name: "5h", remaining: 0.12, reset: nil)]
        check(ClaudeCLI.effectiveAgyModel(for: "sonnet", configured: "gemini-4-neon-medium", purpose: "triage", quotas: lowQuotas) == "gemini-4-neon-low",
              "h2: quota-aware router steps background triage down when 5h bucket < 20%")
        check(ClaudeCLI.effectiveAgyModel(for: "sonnet", configured: "gemini-4-neon-medium", purpose: "chat", quotas: lowQuotas) == "gemini-4-neon-medium",
              "h2: interactive chat keeps full model quality under low quota")
        let schemaArgs = ClaudeCLI.agyArguments(model: "gemini-4-neon-medium", jsonSchema: AgentRuntime.turnSchema)
        check(schemaArgs.contains("--json-schema") && schemaArgs.contains(AgentRuntime.turnSchema), "h2: agyArguments includes --json-schema when given")
    }
}
