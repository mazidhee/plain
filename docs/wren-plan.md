# Wren: from planner to personal agent

Plain started as a menu-bar focus timer with a pixel friend. On `main` it has grown into a planner with
an agent called Wren: chat, calendars, Things 4, mail, bots, bedtime and routines. It is 23k lines of
Swift. This plan says what is broken, what Wren should become, and the order to build it in.

The person's goal, in their words: *"I want Wren to be a clone of me, proactive, to make my daily
productivity smoother and easier."* Wren holds the full context of the Mac across days, briefs them
morning and evening, plans the day into real time blocks, knows what got done, and keeps them on track.

## 1. What is broken today (from the code and the person's own data)

Evidence comes from `~/Library/Application Support/Plain/plans/2026-11-18.json`, `2026-11-19.json`,
the chat history and `claude.log`.

| Problem | What the person sees | Cause in the code |
|---|---|---|
| Ticks are not tracked | A to-do ticked in Things (or on the phone) stays open on the plan; the day review says "kept 1 of 7 blocks" | Nothing reads Things completions back into `PlanBlock.items`. `tickItem` only edits today's file, never reopens in Things, and single-task blocks (`thingsID`) cannot be ticked at all |
| Replans pile up | One real day held breakfast three times and the same booking task three times | A chat replan keeps every past Wren block (`end <= now`) even if it was never started, so each superseded version stays as "kept" and is counted as slipped |
| Wren replans after you plan | "Thursday is set." followed by "I planned Thursday on my own … around 27 events" | `planFromChat` runs the autopilot (`autoPlanDay`), which approves straight away, overwrites the chat plan and counts un-deduplicated events |
| Blocks vanish silently | Things you asked for are missing from the day | `build()` drops any block that overlaps an event or another block instead of moving it, and never says so |
| Duplicates inside a block | "Morning drills" twice in one block | No de-duplication of items |
| Wren claims what it did not do | "I've taken the old Teams meeting off" while it is still there | Chat is one-shot JSON with fixed fields (`claude -p --tools ""`). There is no move or delete event field, so the model narrates actions it cannot take |
| The UI is hard to read | Three dense columns, a calendar grid, chat bolted on the side | Planner window built page by page; no single "what now" surface |

## 2. What Wren becomes

Wren is one agent with one memory, living on the Mac:

1. **Knows the day.** Tasks, ticks and time blocks are always correct. Tick in Things, on the phone, in
   the menu bar or in chat and every surface agrees within a minute.
2. **Plans like a person who knows you.** It plans with research-backed rules (energy windows, deep work
   first, buffers, realistic estimates from your own history) and with what a typical Monday or Thursday
   looks like for you. Replanning moves things; it never stacks copies.
3. **Briefs you twice a day.**
   - *Morning brief*: where you left off last night (open apps, Claude Code sessions, unfinished blocks),
     the day's plan, classes, mail and Teams that need you, and a short news round-up.
   - *Evening brief*: what got done, what slipped, where the time went, and what carries over. Unfinished
     items are proposed for tomorrow's plan with one tap.
4. **Holds the Mac's context across days.** A rolling, local *Mac journal*: apps and windows in front,
   projects and repos touched, Claude Code sessions and their state, files changed, focus sessions and
   ticks. It is summarised each night into a short day record Wren reads every morning, so it "knows the
   Mac better than you".
5. **Acts through real tools.** Every action (place a block, move an event, tick a to-do, set an alarm)
   is a tool call with a result. Wren only says it did something after the tool says it worked.
6. **Keeps you on track.** It nudges when a block starts, guards against drift (YouTube during a work
   block), keeps the Mac awake while long agent runs go, and dims the screen at bedtime.
7. **Reaches the phone.** Alarms and reminders land on the iPhone through Reminders (iCloud) and the
   Shortcuts app.

## 3. Architecture

```
┌────────────────────── Plain.app (menu bar + window) ──────────────────────┐
│  UI: Menu bar "Now" · Today · Brief · Chat · Routines · Settings          │
│        ▲ observes                                                          │
│  Planner (state)  ── DayPlan store (plans/YYYY-MM-DD.json)                │
│     │   TickSync ── Things 4 API (completed-since, reopen)                │
│     │   PlanRepair ─ places blocks, resolves overlaps, dedupes, replans   │
│     │   Briefs ─── morning / evening, from the Mac journal + sources      │
│     │   MacJournal ─ app usage, Claude sessions, files, focus, ticks      │
│     ▼                                                                      │
│  Agent harness: `claude -p` (person's Claude plan, no API key)            │
│     stream-json + MCP server `Plain --mcp wren` with Wren's tools         │
└────────────────────────────────────────────────────────────────────────────┘
```

- **Model access** stays on the person's Claude Code login (`claude -p`), as today. No API key, no new
  account. The model runs Claude Code's tool loop; Plain serves the tools over MCP (the bots already do
  this through `MCPBridge`).
- **State** stays in plain JSON and Markdown under `~/Library/Application Support/Plain`, readable and
  editable by the person.
- **Pure logic** (tick sync, plan repair, scheduling, brief assembly) is kept free of UI and network so
  `Plain --selftest` covers it.

### Wren's tools (harness)

| Tool | Does |
|---|---|
| `get_day(day)` | Blocks, events, items with done state, what's now and next |
| `plan_day(day, note)` | Drafts a full day with the scheduler and Claude, returns the draft |
| `place_block(day, kind, title, start, end, items)` | Adds a block; moves it to the nearest free slot if needed and says where |
| `move_block(id, start, end)` / `remove_block(id)` | Edits Wren's blocks |
| `move_event(id, day, start, end)` / `delete_event(id)` | Edits calendar events (asks first for events Wren did not create) |
| `add_event(...)` | Puts an event on the calendar |
| `list_todos(query)` / `add_todo` / `tick_todo(id, done)` | Things 4, both ways |
| `set_alarm(time, label)` | Reminder with an alarm (syncs to iPhone); optional Shortcut for a real Clock alarm |
| `keep_awake(minutes or until_idle)` | `caffeinate` assertion while agents run |
| `mac_context(range)` | The Mac journal: apps, projects, Claude sessions, files |
| `claude_sessions()` | Recent Claude Code sessions: project, last prompt, state |
| `brief(kind)` | Builds the morning or evening brief |
| `remember(line)` | Long-term memory |
| `read_mail` / `read_teams` / `read_whatsapp_channel` | Only once the person grants access (see Ask first) |

## 4. Planning rules (the scheduler)

Wren plans with a deterministic scheduler first and lets Claude shape it, not the other way round. The
scheduler's output is always valid: no overlaps, inside the day, nothing before now.

1. **Fixed first.** Calendar events and classes are walls. Protected routines (morning routine at wake,
   wind-down ending at bed, meals spaced by the person's max gap) go in next.
2. **Rank work.** Priorities picked by the person, then urgent, important, overdue, due soon, then the
   rest. Estimates use the person's own history (tracked minutes per kind of task) before guesses.
3. **Energy windows.** Deep work goes in the person's best hours (learned from when focus sessions
   actually happen; late morning by default). Admin is batched into one short block after lunch.
4. **Buffers.** A break after each focus stretch (person's focus/break lengths), 10–15% slack, nothing
   demanding in the last hour.
5. **Repair, don't drop.** A block that collides is moved to the nearest free slot of its length; if none,
   it is shortened to a 25-minute minimum; if still none, it is reported back as "didn't fit".
6. **Replan = move.** Blocks already started or done stay. Past blocks that never started are marked
   superseded (hidden, not counted). Future unstarted blocks are replaced.
7. **Typical days.** Each weekday keeps a profile of how it usually goes (from the last six weeks of
   kept blocks and focus sessions), fed to the planner as the default shape.

## 5. UI redesign

Decided with the person: **Wren is a Dock app built like professional software**, and the window is home.
The menu bar stays, with the time and everything it does today. The pixel friend is **present, not
loud**: it marks the agent and reacts to moments, while the layout stays work-first.

Principles: content leads and the frame stays quiet; one signature element (the day ribbon); native
macOS controls and text styles (13 pt body, SF Pro, monospaced digits for times); motion explains a
change of state and only the tick is an authored moment; every warning comes with a fix; empty and
error states say what to do next in Wren's voice; Reduce Motion swaps movement for a fade.

- **Today (built in phase 1).** One ribbon read top to bottom, with a time gutter and a spine. Done
  blocks fade back with a filled check; the block on now opens up with its checklist, a live progress
  bar, time left and Start timer; what's next stays compact; free stretches are named ("1h 15m free");
  past blocks that never happened say so. The header shows the day as one segment per block, "4 of 13
  done", time focused and time planned ahead. Wren's suggested changes wait in a bar with Apply and
  Discard; blocks with no room are named in a tray with "Ask Wren what to move". The calendar grid is
  one click away.
- **Menu bar "Now" card.** The current block with its checklist, time left and Start timer, then Next.
  The existing sound row stays untouched.
- **Brief (phase 4).** A fixed, finite set of cards, each linked to its source. Morning: where you left
  off, today's plan ending in "Get started", classes, mail and Teams that need you, Claude Code
  sessions, three news items. Evening: done, slipped (each with Do now / Move / Tomorrow), "Carry to
  tomorrow" with checkboxes, then "Done for the day". The brief is a visible routine with last run, next
  run and Run now.
- **Chat.** Agent work shows as one-line steps (verb and target, result chip, spinner turning into a
  check), collapsed by default; writes ask with Allow once / Always / Deny; large outputs such as a
  plan draft open beside the chat.

### Motion spec

Hover and toggles `.snappy(duration: 0.25)`; layout and reflow `.smooth(duration: 0.35)`; the tick
`.bouncy(duration: 0.32)` with a 1.22 keyframe pop. Feedback 100–150 ms, state changes 150–300 ms,
panels 300–500 ms. Numbers change with `.contentTransition(.numericText)`.

### Inspiration

What Wren borrows, product by product (sources in `docs/wren-research.md`):

- **Linear**: content first, controls dimmed; warm layered surfaces from base, accent and contrast.
- **Things 3**: Today with an evening section; ticked items linger a moment before they settle.
- **Structured**: a vertical ribbon of coloured, icon-tagged blocks with free gaps named.
- **Sunsama**: plan, review, "Get started" in the morning; shutdown to "Done for the day" at night;
  a workload counter that warns when the day is over-full.
- **Motion**: visible block states, and warnings that come with one-click fixes instead of silence.
- **Notion Calendar and Raycast Focus**: a short menu-bar line for what's now, with the action on the row.
- **ChatGPT Pulse**: a brief that ends (a fixed set of cards), each opening into chat.
- **Claude and Claude Code desktop**: collapsed tool steps you can expand; Allow once / Always / Deny;
  large outputs in a side panel; every brief line linked to its source.
- **Codex**: each run keeps its plan, sources and summary; review each change, then apply.
- **Hermes Agent**: scheduled jobs with last run, next run and "run now"; a small face that shows the
  agent is working.
- **Grok Bot**: come back for approval; routines learned from corrections.

Design skills read for this (downloaded to a scratch folder, nothing run): Anthropic's frontend-design,
Impeccable, ui-ux-pro-max, Apple design skills for Claude Code (typography, SF Symbols, menu bar),
SwiftUI animation and micro-interaction skills.

## 6. Phases

All eight phases are built. "Checked" says how each was proven on real data (the in-app self-check is
`plain://diagnose`, which writes `diagnose.txt` and never sends anything).

| Phase | Built | Checked |
|---|---|---|
| **1. Basics that work** | Tick sync both ways with Things (incremental, one request at a time), tick any block, untick reopens; blocks move instead of vanishing; replans supersede instead of stacking; one plan per chat request | 27 self-tests; `--tick-check` on 18 Nov: 0 → 8 blocks done from 12 Things ticks; the installed app wrote them into the plan |
| **2. Harness** | 29-tool registry; the chat runs a tool loop (Claude asks, Plain runs, Claude answers from the results); bots get the same tools over MCP; events move keeping notes and links | `--wren-ask` turns with real Claude calling `claude_sessions`, `list_todos`, `mac_context`; self-check: calendar add → move → delete on the real calendar |
| **3. UI/UX redesign** | Today ribbon, new collapsible sidebar and Wren panel, Brief page, Daily rhythm settings, Dock app | Snapshots of every state in both themes; runs installed |
| **4. Briefs and Mac memory** | Morning and evening briefs with sources; carry-over to tomorrow; a journal per Mac day (4am–4am) backfilled 14 days and read every turn | Briefs built from real data in-app; Wren recalled 16 and 17 Nov and where you stopped last night |
| **5. Life routines** | Goals with habits as routines, streaks from ticked blocks, meal plans from pantry and dishes | Self-tests; tools `set_goal`, `add_routine`, `meal_plan` |
| **6. Sleep, alarms, phone** | Alarms in a Wren list in Reminders (iPhone and Watch), nightly wake alarm, test alarm button | Waiting on the Reminders permission (see below) |
| **7. Guardrails on the Mac** | Keep-awake while Claude Code or bots work; drift guard for video sites during work blocks or timers | Keep-awake assertion seen in `pmset`; drift rules self-tested; reading the browser tab needs Automation permission on first use |
| **8. Channels** | Mail read/triage/draft (send only on your Send); Teams from Teams emails and macOS notifications; WhatsApp class channel → the day's classes | Self-check: 69 emails read, triage and a drafted reply, send stopped at the no-send gate; 56 Teams messages; class channel found by name and today's 3 classes read |

## 7. Ask first (the person's call)

- Teams and WhatsApp are read only through files Plain could already read with the Full Disk Access it
  had for Mail (Teams emails, macOS notification history, WhatsApp's own database), read-only.
- Any news source that needs an account; the default is public RSS feeds, no account.
- `pmset`/admin rights for keeping the Mac awake with the lid shut.
- Any API key or paid service. Today everything runs on the existing Claude plan.

## 8. Research notes

See `docs/wren-research.md` for what was borrowed from Hermes Agent, Grok's tasks, open-source Mac
assistants, and auto-scheduling apps (Motion, Reclaim, Sunsama).
