# Plain as an agent OS: capability audit and gap analysis

Date: 2026-12-03. Read-only audit of `~/Documents/code/nod` (branch `personal`, the app and runtime) and
`~/Documents/code/plain/Sources/Plain` (the Swift Mac engine), plus the engine's manifest
`~/Library/Application Support/Plain/harness/tools.json` (85 tools, 37 of them writes) and the engine's own
state files and logs. No app was run and no account was touched.

Status key: **works** = code path exists and there is evidence it runs (logs, self-check, state files);
**partial** = exists with a real limitation; **missing** = no code found. "(unverified)" = the code exists but
I could not confirm it runs on this Mac without starting the app.

## How the OS is put together

- **Plain app = Nod fork** (Electron desktop + Fastify server + local Postgres + pg-boss). Owns chat, agents,
  delegation, tasks, schedules, proactivity, trust/approvals, memory, channels, connected apps (Composio),
  computer use, private browser, vault, payments.
- **Mac engine = Swift `Plain --engine`**, started inside the app bundle (`App/Host.swift:16,34-80`). Owns
  everything that needs macOS permissions: Calendar, Things, Apple Mail DB, WhatsApp DB, Teams (via
  notifications + UI automation), Messages, Tide, the planner, the user's own browser (Ardia/Dia), Claude Code
  handoff, documents, alarms, alerts.
- **The bridge** is a file queue: Nod writes `harness/requests/<id>.json`, the engine answers in
  `harness/responses/` (`nod/src/server/mac.ts:119-152`, 180 s timeout, 200 ms polling). Engine tools appear in
  Nod as `MAC_<TOOL>` and are found by keyword search (`mac.ts:217-246`).
- **Two brains still exist.** In engine mode the Swift side still runs its own Claude turns for check-backs,
  rituals and the 10-minute re-plan watch (`Planner/Planner.swift:284-308`; `Agent/Rituals.swift:73`), while
  Nod runs schedules, proactivity and dreaming. Swift's own briefs, heartbeat, dream, Teams watch, bots
  routines and voice are off in engine mode (`Planner.swift:287`, `Harness/Harness.swift:75`, `Host.swift`
  never installs `VoiceController`).

## 1. Inventory

### 1.1 Kernel / orchestration

| Capability | Status | Evidence |
|---|---|---|
| Chief of staff (Plain routes to specialists, answers the rest) | works | `nod/src/runtime/prompt.ts:402-410` (teamGuide); `server/chief-rhythm.ts:1-6` |
| Specialist agents (own chat, job, personality, model) | works | `runtime/tools.ts:541` (`agents` create/update/archive); `server/agents.ts:23,94` |
| Agent-to-agent hand-off (`ask_agent`, parallel, answers merged back) | works | `runtime/tools.ts:528`; `server/delegation.ts:194-244` |
| Sub-agents (`delegate`, own browser tab, cannot message/pay/sign in) | works | `runtime/tools.ts:519` |
| Parallelism limits | works | `delegation.ts:24-25` (`maxDepth = 2`, `maxParallel = 3`) |
| Model routing | partial | `server/quick-turns.ts:10` regex routes greetings/status to the quicker model; per-agent and per-task `model` override. No routing by cost, latency or failure; regex only |
| Background tasks (durable, survive restarts) | works | `runtime/tools.ts:839` (`task` start/update/finish/reply/retry); `server/tasks.ts` in Postgres + pg-boss |
| Long-running goals / projects | partial | Tasks have `doneWhen`, `steps`, `waitingFor`, `nextCheck` (`tasks.ts:51-96`). No project entity spanning weeks (milestones, linked tasks, status page). Swift `Agent/Goals.swift` is habits/fitness only |
| Retries | partial | `task reply {retry:true}` resumes a finished task (`tasks.ts:402-434`); source reads back off on failure (`proactivity.ts:469-470`). Mac bridge calls have no retry: timeout = error (`mac.ts:131-152`) |
| Scheduling, cron | works | `server/schedules.ts:55-58` (once / 5-field cron, time zone, pg-boss queue). Default rhythm: morning brief 07:00, midday 12:30 weekdays, evening plan, weekly review (`chief-rhythm.ts:23-60`) |
| Scheduling, event triggers | partial | Schedules can `watch` sources (`schedules.ts:76`); Composio webhooks only when `webhooksConfigured` (`integrations.ts:574-613`), which needs a public callback (unverified on a laptop). Mac sources are **poll only, every 30 min** (`mac.ts:272`) |
| Watchers | works | Proactivity watches mail waiting, Teams, class chats, WhatsApp, plan changes, today (`mac.ts:20-78`; `chief-rhythm.ts:64-73`); task `wakeCheck` only `url_change` / `file_exists` (`tasks.ts:51-53`) |
| Self-replanning | works | Engine checks the plan against calendar every 10 min while awake (engine commit 9db44c5; `Planner+Replan.swift`); `plan_changes` surfaces it |
| Duplicate schedulers | risk | Swift rituals (`rituals.json` has "Weekly Mac check") and check-backs run beside Nod schedules; two places to look when something fires or doesn't |

### 1.2 Perception

| Source | Status | How / freshness | Evidence |
|---|---|---|---|
| Mail (all Apple Mail accounts) | works | Reads Mail's `Envelope Index` DB; MailKeeper keeps Mail open hidden so the DB stays current and reports last sync; `mail_waiting` refreshes if >30 min old | `Planner/WorkMail.swift:39`; `Agent/MailKeeper.swift`; `WrenTools.swift:370`. `mail.json` updated today 20:20 |
| WhatsApp (all chats, photos, files, download) | works | Reads `ChatStorage.sqlite`; `whatsapp_download` drives the app UI | `Agent/Channels.swift:77`; `WhatsAppDownload.swift`. 6 of 20 `whatsapp_read` calls failed in the log |
| Teams | partial | Only what macOS notifications and Teams emails show (`usernoted` DB + mail); no thread history, channels or files | `Agent/Channels.swift:18`; `WrenTools.swift:424`. The M365 connector belongs to another account |
| iMessage | partial | Only as the owner's channel to Plain and to learn texting style; no tool reads conversations with other people | `Planner/IMessageBridge.swift:27`; `TextingStyle.swift:65`; no iMessage read tool in tools.json |
| Calendar | works | EventKit, refreshed every 5 min, with a health check that says why it's empty | `Planner.swift:305`; `Planner/CalendarHealth.swift` |
| Things 4 | partial | Read/write via Things API; last self-check **failed** (90 s timeout, likely a permission prompt) | `diagnose.txt` (2026-11-18): "Things: add, tick and delete a to-do — took longer than 90s" |
| Tide | works | Local Tide API: study minutes, exam plan, Learn week | `Support/TideAPI.swift`; `Planner/TideSync.swift`; `tide-sync.json` updated today |
| School (class chat, courses) | works | Class channel from WhatsApp + school notes folder | `Agent/School.swift`; `class_schedule`, `school`, `school_file` |
| Files / documents | works | `docs_learn` (folder index), `docs_recall` (+ Spotlight), `docs_read` (PDF/Word/Pages) | `Agent/Documents.swift` |
| Media | works | `media_transcribe` (Drive transcript or local transcription) | `Agent/Media.swift` |
| Browser (user's own, signed in) | partial | Ardia/Dia via CDP; log shows `web_act` 25 failed / 175, `web_look` 11 / 56 (~14 % and ~20 %) | `Agent/BrowserDriver.swift`; `claude.log` |
| Private browser (Nod) | works (unverified here) | agent-browser/container browser, `browser`, `browser_run` | `runtime/tools.ts:606,659` |
| Screen / native apps | partial | Nod computer use via Accessibility, experimental; screenshots optional | `server/computer-use.ts`; `docs/.../connect/computer-use.md` |
| Mac activity / work | works | App time, focus, Claude Code sessions, git commits (`mac_context`, `my_work`, `worked_on`, `claude_sessions`) | `Agent/MacJournal.swift`; `Agent/WorkEvidence.swift` |
| Connected apps (Composio) | unverified | Which accounts are connected was not checked (no account access) | `server/integrations.ts` |
| Source health | partial | Failures counted with backoff (`proactivity.ts:469`); Mail last-sync; Calendar health; **one-shot** `plain://diagnose` last run 2026-11-18 (24 pass, 2 fail). No always-on health page per source | `Agent/Diagnose.swift`; `diagnose.txt` |

### 1.3 Action

| Action | Status | Gate | Evidence |
|---|---|---|---|
| Send email (Apple Mail) | works (code; not in recent log) | always asks | `MailSend.swift`; `mac.ts:85` |
| Send Teams (draft, read back, send via UI) | works (code) | always asks | `TeamsSend.swift:170,197`; `mac.ts:84` |
| Send WhatsApp (1:1 only, from own account) | works (code) | always asks | `WhatsAppSend.swift`; `mac.ts:83` |
| Send iMessage to others | missing | — | only the owner relay (`Planner/Relay.swift`) |
| Calendar add/move/delete | works | trust check (not always-ask); plan apply and place day always ask | log: 9 `add_event`, 6 `delete_event`; `mac.ts:87-88` |
| Things add/tick/update/carry over | partial | trust check | self-check failed (see Perception) |
| Plan the day/range, apply proposals | works | `plan_apply`, `place_day`, `capture_accept` always ask | `mac.ts:87-89` |
| Alarms on iPhone (Reminders) | partial | trust check | self-check failed (60 s timeout) |
| Alerts (normal / important / urgent alarm) | works | — | `Agent/Alerts.swift`; `server/owner-alerts.ts` |
| Browser act in user's browser | works, flaky | submit steps always ask (`MAC_WEB_ACT_SUBMIT`) | `mac.ts:86`; ~14 % failure |
| Private browser, sign in with Vault | works (unverified) | trust; sign-in never a read | `runtime/tools.ts:671`; `trust.ts:31` |
| Payments (card from Vault, private approval) | works (unverified) | private approval + spend limits | `runtime/tools.ts:689`; `server/payments.ts` |
| Computer use (native apps) | partial | trust; risky apps refused, browsers view-only | `computer-use.ts`; docs |
| Files (workspace, local files) | works | opening a local file never counts as a read | `runtime/tools.ts:719`; `trust.ts:31` |
| Code via Claude Code (`code_handoff`) | works (code; not in recent log) | "only after the user said yes"; runs under their Claude Code permission rules | `Agent/CodeJobs.swift`; `WrenTools.swift:777` |
| Connected app actions (Composio) | works (unverified) | model-judged read/write check, then trust | `runtime/tools.ts:710`; `trust.ts:39` |
| n8n workflows | works (unverified) | — | `docs/.../use/n8n.md` |
| Flights search | works | read | `runtime/tools.ts:426` |
| Undo of an action | missing | — | No undo in Nod server for calendar, Things or app writes; only memory-dream changes can be undone (Swift `Dream.swift`) |

### 1.4 Memory

| Capability | Status | Evidence |
|---|---|---|
| Long-term memory (one tree: about, preferences, people, routines, lessons + topics) | works | `nod/src/shared/memory.ts:1-11`; `server/memory.ts`; cap 256 KB (`memory-tree.ts:15`) |
| Recall | partial | LLM-planned recall over the tree + Postgres full-text (`memory-recall.ts`; `history.ts:87`). No embeddings / semantic search |
| Overnight dreaming | works | 03:30 local, catches up after sleep, merges/retires facts with archive, mirrors to `wren-memory.md` (`memory-dream.ts:25-33,355`); `dream-last.json` updated 2026-12-02 |
| Daily notes (Mac journal) | works | `Agent/MacJournal.swift`; `recall` tool |
| Per-agent vs shared | shared only | Agents "share the owner's memory, apps and approvals" (`runtime/tools.ts:541`); agent rows carry only name, instructions, personality, model, look (`agents.ts:23`) |
| Documents index | works, separate | Swift `docs_learn` index + Spotlight; not part of the memory tree |
| People graph | works | `who_is`, `remember_person` (`Agent/People.swift`) |
| Skills / procedures learning | partial | `skills` save/patch verified procedures with overlays (`runtime/tools.ts:457-459`); `procedure-curator.ts`; `learned-skills.ts`. "Teach a task" by demonstration exists only in the Swift harness (`Harness/Teach.swift`), not surfaced in the current app (unverified) |

### 1.5 Interface

| Surface | Status | Evidence |
|---|---|---|
| App (Today, Calendar, Tasks, chats per agent) | works | `nod/src/ui`; recent nod commits (Today "Needs you", All chats) |
| Docked chat beside pages | prototype | `docs/prototypes/plain-blend.html`, `plain-own.html`; not confirmed in the app |
| Inbox (questions + approvals per agent) | works | `server/inbox-routes.ts`; commit 6e1c66f |
| Questions with choices | works | `ask_user` (`runtime/tools.ts:561`); `owner-questions.ts` |
| Notifications / alerts | works | `owner-alerts.ts`; engine `Alerts.swift`; quiet hours 22:00–06:00 default (`chief-rhythm.ts:62`) |
| Menu bar | partial | Electron tray with status and menu (`desktop/main/main.mjs:771,2866,3939`); no quick-ask from it (unverified) |
| Phone channels | works (per setup) | iMessage relay as its own contact (`Planner/Relay.swift`); Nod chat-sdk WhatsApp/Slack/Telegram (`src/providers/chat-sdk`). Telegram is not wanted |
| Voice | partial | Voice notes transcribed and spoken replies (`server/speech.ts`, `create_audio`, `providers/local-speech`). Push-to-talk / "Hey Wren" exists only in the Swift standalone (`Harness/Voice.swift`), not in engine mode |
| Global hotkey / quick capture | missing | only a computer-use stop shortcut (`desktop/main/computer-overlay.mjs:159`) |

### 1.6 Governance

| Capability | Status | Evidence |
|---|---|---|
| Approvals | works | `server/approvals.ts` (asked/approved/declined/executed/expired) |
| Trust (does the owner's wording cover this exact action?) | works, strong | LLM judge over owner words, schedules and standing rules (`trust.ts:28-39`); calibrated multi-question model (`trust-jev.ts`, `trust-dimensions.ts`, `minProbability 0.99`) |
| Always-ask list for Mac sends and calendar writes | works | `mac.ts:83-91`, applied at `composition.ts:3538` |
| Background work is read-only by default | works | rhythm prompts say "Read only" (`chief-rhythm.ts:20`) |
| Per-agent permissions / scopes | missing | trust and approvals are owner-wide; approvals tagged with agent for display only (`approvals.ts:89`) |
| Audit log | works | Activity ledger by source (chat, task, schedule, event…) (`server/activity-log.ts`, `ledger.ts`) |
| Undo | missing | see Action |
| Cost / usage budgets | works | monthly USD limit pauses new work (`usage-report.ts:33-48`; `limits_update`). Claude subscription rate-limit awareness: unverified |
| Untrusted content fencing | works | page and app content wrapped with nonces (`runtime/untrusted.ts`; `claude.log` shows `UNTRUSTED_PAGE_CONTENT`) |
| Vault (passwords, cards) | works | `server/vault*.ts`; origin-bound fill |
| Outbound no-send switch | works | `Agent/Outbound.swift` (`PLAIN_NO_SEND`, dry-run log) |
| Privacy: what leaves the Mac | partial | Model calls go to Anthropic through the Claude Code CLI (`providers/claude-code/cli.ts`). Usage analytics to n8n/PostHog are **on in production builds unless `NOD_ANALYTICS_ENABLED=false`** (`server/analytics.ts:48-50`; `docs/.../trust/privacy.md`). Whether this fork sets it: unverified. Composio managed apps route through the upstream connection service |

### 1.7 Reliability / observability

| Capability | Status | Evidence |
|---|---|---|
| Connector health checks | partial | One-shot end-to-end `plain://diagnose`, last run 2026-11-18; startup proactive plan says which jobs/watches are on (`chief-rhythm.ts:100+`). Not continuous |
| Error recovery | partial | Source backoff; task retry; engine killed with parent (`Host.swift:72-75`); stale bridge requests cleaned (`Harness.swift:73`). Bridge timeout = hard failure with "engine may not be running" |
| Turn traces / failures | works | `server/turn-traces.ts`, `traces.ts`, `failure-log.ts` |
| Engine log | works | `claude.log` (1,044 lines, tool ok/failed per call) |
| Evals | partial | `nod/evals` (upstream product evals); none for this owner's workflows (briefs, plan quality, capture accuracy) |

## 2. Gaps against a real agent OS

Compared with OpenAI Agents/Operator, Claude agents and skills, Manus, Poke, Lindy, Devin, Letta/MemGPT,
LangGraph and n8n/Zapier, for a student + Rank intern + incoming BofA analyst who studies in Tide and builds
side projects:

1. **Event latency.** Poke and Lindy react to a message in seconds; Plain sees the Mac's mail, Teams, WhatsApp
   and class chats on a 30-minute poll (`mac.ts:272`). The engine already watches these databases; it does not
   push changes to Nod. A lecturer moving a class or a manager asking on Teams can wait half an hour.
2. **Teams is the weakest source for the job that matters most at work.** Notification text and emails only;
   no thread history, channel posts, meeting chat or files. Sends go through UI automation. Rank work happens
   in Teams.
3. **No per-agent scopes.** Claude Agent SDK subagents and OpenAI Agents carry tool allowlists; Plain's School,
   Work and Career agents share every app, every approval and all memory. Work should not read personal
   WhatsApp; School should not send Teams. This also matters once BofA (regulated, strict on data handling)
   begins.
4. **No undo and no action timeline you can reverse.** Operator and Lindy show a replayable run; Plain has an
   activity ledger but cannot put back a deleted event, a moved block or a ticked to-do.
5. **No projects.** Devin, Manus and Linear-style agent sessions keep a multi-week objective with milestones,
   artifacts and status. Plain's tasks are single goals with simple wake checks. BofA onboarding, internship
   deliverables, a dissertation or a side-project launch have no home.
6. **Memory is a 256 KB tree with keyword recall.** Letta-style core/archival memory with semantic search, and
   per-agent working memory, would hold far more (courses, people, work context) without crowding the prompt.
   The documents index is separate from memory, so "what did the outline say about the exam?" depends on the
   model remembering to call `docs_recall`.
7. **Health is a manual self-check.** Things and phone alarms have been failing since at least 2026-11-18 with
   nobody told. A real OS shows each source's last good read and pages the owner when one stops.
8. **Durability across the bridge.** LangGraph-style checkpointing exists inside Nod (Postgres, pg-boss), but
   every Mac call is a fire-and-wait file with a 180 s timeout and no retry or idempotency key. A slow
   permission prompt or a busy engine fails the step.
9. **Browser reliability.** ~14–20 % of browser steps fail (`claude.log`). School portals and job sites live
   there.
10. **Two brains.** Swift rituals, check-backs and the replan watch run their own Claude turns next to Nod's
    schedules and proactivity. Overlapping jobs and split logs make "why did it (not) do X?" hard.
11. **Voice and quick capture.** Poke and Siri-style assistants are one key or one word away; the current app
    has neither (Swift voice is only in the standalone build).
12. **iMessage is half wired.** Plain can be texted, but cannot read or reply to the owner's iMessage threads
    with other people (family, friends).
13. **Privacy default to check.** Production builds send usage analytics upstream unless switched off.
14. **No triggers from the outside world beyond Composio webhooks** (n8n/Zapier style: a form, an RSS feed,
    a GitHub event, a bank alert). Without a public callback, connected-app triggers likely never fire here
    (unverified).

## 3. Top 10 next features (ranked by value to this owner)

| # | Feature | Effort | Why |
|---|---|---|---|
| 1 | **Push events from the engine** (Mail, WhatsApp, Teams notifications, Calendar changes) into Nod's proactivity as change tokens, with the 30-min poll as fallback | M | Turns a half-hour lag into seconds for class moves, manager pings and recruiter mail; the engine already reads these databases |
| 2 | **Live connector health**: a Sources page with last good read, error and fix per source (Mail, WhatsApp, Teams, Calendar, Things, Tide, Alarms, browser, Claude CLI), plus a daily silent self-check that alerts on a new failure | S–M | Things and alarms have been broken for two weeks unseen; a planner that trusts an empty source plans wrong |
| 3 | **Per-agent scopes**: each agent gets allowed sources/tools/apps and its own trust rules; Plain (chief) keeps all | M | Separates School, Rank and BofA worlds; prerequisite for any work-sensitive data at BofA |
| 4 | **Projects**: a long-lived objective with milestones, dates, linked tasks, files, agent and a weekly status line in the brief | M–L | Internship deliverables, BofA onboarding, exams and side projects are multi-week; today they live only in chat |
| 5 | **Undo and an action timeline**: every write records its inverse (calendar, plan, Things, memory); one-tap undo from the ledger and Inbox | M | Lets trust grow: more can run without asking when it can be put back |
| 6 | **Better Teams**: read threads and channels through the Teams web app in the owner's browser (signed in) or the local Teams cache, not just notifications; reply in-thread | M | Rank work lives in Teams; notification text drops context and misses read messages |
| 7 | **Durable Mac calls**: idempotency keys, retry with backoff, "engine busy/permission prompt" states reported to the task instead of a timeout | S | Removes a class of silent failures in background tasks and schedules |
| 8 | **One scheduler**: move Swift rituals and check-backs onto Nod schedules/tasks (engine only executes tools); one log, one place to pause | M | Fewer double runs, one answer to "what runs when" |
| 9 | **Semantic memory + documents in recall**: embeddings over memory, daily notes and the documents index, searched together by `memory_find` | M | Course outlines, meeting notes and people context become findable without the model choosing the right tool |
| 10 | **Global hotkey and voice in the app** (quick ask / capture from anywhere, push-to-talk reusing the Swift `Voice.swift` design) | S–M | The OS should be one key away during class or a meeting; the code exists in the standalone build |

Also worth doing quickly: confirm `NOD_ANALYTICS_ENABLED=false` (or the in-app setting) on this fork; re-run
`plain://diagnose` and fix the Things and alarms permission prompts; add owner-specific evals (brief accuracy,
class-change capture, plan clashes) under `nod/evals`.

## Unverified claims

- Which Composio apps are connected and whether webhooks are configured.
- Whether analytics are on in the running build.
- Private browser, payments, n8n and computer use: code read, not exercised here.
- Whether the "Weekly Mac check" Swift ritual has run.
- Whether `docs/prototypes` features (docked chat, ⌘K, Inbox flyout) are in the shipped app.
