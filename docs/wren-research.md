# Research notes for Wren

What other agents and apps do well, and what Wren takes from them. Sources are linked; points marked
*unverified* came from third-party write-ups and need checking on the device.

## Hermes Agent (Nous Research)

<https://github.com/NousResearch/hermes-agent> (MIT, Python). Docs: <https://hermes-agent.nousresearch.com/docs>

- **Loop:** each model turn's tool calls go through a registry; the loop repeats until a final answer.
- **Tool registry:** every tool registers itself with an availability check (`check_fn`), so tools that
  can't run (no permission, app closed) are hidden instead of failing.
- **Memory:** two capped files (agent notes and user profile) with add, patch and remove by unique
  substring. A write over the cap fails and forces consolidation. Memory is a frozen snapshot per
  session, which keeps the prompt cache warm.
- **Skills it writes itself:** `SKILL.md` with When to use / Procedure / Pitfalls / Verification,
  loaded progressively (list, then view).
- **Cron jobs** are full agent tasks. A `[SILENT]` reply means "nothing to say", and a cheap pre-check
  script can skip waking the model.

**Wren takes:** availability-checked tools, patch-only memory with a cap, silent no-op heartbeats, and
cheap local pre-checks before calling Claude (for example, only brief when something changed).

## Grok tasks and Grok Bot (xAI)

Scheduled prompts ("Automations"), and Grok Bot (beta, Aug 2026): persistent bots that resume stalled
threads, surface work unasked and come back for approval. Routines are learned from one demonstration
and corrected over time. *(Third-party reports.)*

**Wren takes:** come back for approval before acting on others' behalf; event triggers (new mail, a
block ending unticked), not only clock triggers.

## OpenClaw (formerly Clawdbot / Moltbot)

<https://github.com/openclaw/openclaw> (MIT, TypeScript). A **heartbeat** turn every 30 minutes reads
a `HEARTBEAT.md` checklist; a reply of `HEARTBEAT_OK` is dropped as nothing to do. Active hours only.
Incoming messages are untrusted; unknown senders must pair first.

**Wren takes:** an active-hours heartbeat with a checklist, dropped silently when there's nothing to do.

## Auto-scheduling apps

- **Reclaim** (<https://help.reclaim.ai/en/articles/6207587>): P1–P4 priorities; blocks start "free"
  and lock as the start approaches; overbooked items move to the next best slot within seconds.
- **Motion** (<https://www.usemotion.com/help>): ranks by deadline, then priority and duration; splits
  tasks into chunks; a task that can only land after its deadline goes into a "resolve issues" box
  instead of vanishing.
- **Sunsama / Akiflow:** a guided daily ritual (pull in, estimate, place, shut down at day's end).
  That ritual is the shape of Wren's morning and evening briefs.

**Wren takes:** never drop silently (report "didn't fit"); move to the nearest free slot; lock blocks
less than two hours away so the plan doesn't jump around; on slip, add leftover time back and re-run
from now.

## Mac integration facts

- **EventKit on macOS 14+:** `requestFullAccessToReminders()` / `requestFullAccessToEvents()`. A
  reminder with an alarm in an iCloud list notifies on the iPhone (a notification, not a Clock alarm
  sound; *verify on device*).
- **Shortcuts CLI:** `shortcuts run "Name"` runs on the Mac, not the phone. Clock "Create Alarm" is
  iOS-only. Phone alarms therefore go through Reminders, optionally with an iPhone personal automation.
- **Keep awake:** `IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep)` (what
  `caffeinate -i` does) stops idle sleep but not lid-close sleep. Lid closed with no external display
  needs `pmset -a disablesleep 1` as root: ask first, and always undo it.
- **Claude Code sessions:** `~/.claude/projects/<cwd with / as ->/<sessionId>.jsonl`, append-only.
  Lines carry `type`, `cwd`, `gitBranch`, `timestamp` and an API-shaped `message`; `custom-title`
  names the session. Undocumented, so parse defensively.
- **Mail:** AppleScript on Mail (slow; cap the count) or the `Envelope Index` SQLite (needs Full Disk
  Access).
- **WhatsApp:** `~/Library/Group Containers/group.net.whatsapp.WhatsApp.shared/ChatStorage.sqlite`
  exists on this Mac but needs Full Disk Access. Tables `ZWAMESSAGE` and `ZWACHATSESSION`; dates are
  Core Data epoch (+978307200). *Schema unverified locally.* Ask first.
- **Teams:** Microsoft Graph `/me/chats` with `Chat.Read` (work account and app registration), or the
  Microsoft 365 connector. Ask first.
- **Browser tab for the drift guard:** AppleScript `URL of active tab of front window` (Chrome, Arc)
  or `URL of front document` (Safari), only while a browser is in front, every 15–30 s.

## Calling Claude

Wren keeps using the person's Claude Code login (`claude -p`) with Plain's tools served over MCP
(stream-json output), so there is no API key and no new account. If an API key is ever granted, the
Messages API tool loop is straightforward with a small `URLSession` client. Current models:
`claude-opus-5-5` (planning), `claude-sonnet-5-5` (chat), `claude-haiku-5-5` (heartbeat and triage).
Opus/Sonnet 5.5 reject forced `tool_choice`, so use `auto` with `strict` schemas.
