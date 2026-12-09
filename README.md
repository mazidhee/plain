<div align="center">

# Plain

**A cozy focus timer that lives in your menu bar, with a little pixel friend who works when you do.**

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-1C1613?style=flat-square)
![Swift 5.9](https://img.shields.io/badge/Swift-5.9-F2B35A?style=flat-square)
![License: MIT](https://img.shields.io/badge/license-MIT-9BC485?style=flat-square)

<img src="docs/screenshot.png" alt="Plain's popover under the menu bar: Wren reading at his desk at night, with the countdown and controls" width="760">

</div>

## Features

- **Wren in the menu bar.** An original pixel character (afro, thick glasses, terracotta hoodie) who types, reads, scribbles, sips tea, nods along to music or dozes, depending on what you're doing. Drawn in code, crisp at any size, a few frames a second, paused while the screen sleeps, still under Reduce Motion.
- **Scenes that follow you.** A cozy room, a code den (when an editor or terminal is in front), a library (study) and a beach (breaks). Pick one or leave it on Auto.
- **The real sky.** The sun and moon sit where they really are: sunrise, golden hour, sunset and night follow the actual sun for your time zone's city (from `/usr/share/zoneinfo/zone.tab`, no location permission), and the moon shows its real phase. `Plain --sky` prints today's sunrise, sunset and moon.
- **Focus on Things 4 to-dos.** Each mode only offers to-dos from its own Things area (Work → “Work”, Study and Exam → “Learning”), one at a time as “Next up”, with the full list a click away. The search field searches all of Things with loose wording (“chem paper”, “email maya”, typos too). Time is logged on the to-do (`POST /v1/tasks/{id}/time`), and you can mark it done afterwards. Free-text sessions land as completed to-dos in a "Focus Log" area. Offline entries wait in a queue and retry.
- **Lock in.** One tap to focus with no to-do and no title, as a pomodoro or counting up. Wren puts his headphones on. It stays in Plain's stats as “Work · Lock in”; attach a to-do mid-session and the time goes onto it in Things.
- **Quick start, ⌃⌥F.** Type “Reading system design docs 40 min study” and go.
- **Time blocks.** “From 14:00 to 17:00” starts now or waits for the start time.
- **Sessions.** 25 / 40 / 50 / custom, pause, +5, finish early, cancel (a minute or more is still logged), optional Pomodoro breaks, a soft chime and a notification.
- **Pomodoro rounds.** Pick ×2, ×3 or ×4 and Plain loops: focus, a short break, the next round starts by itself, until the last one ends. Each round is logged on its own; the running screen shows “Round 2 of 4” and when the whole run ends. Skip a break to start the next round early, or end the run.
- **Places.** Real recordings to work in, played under the music and with the generated ambience: busy café, quiet café, espresso bar, restaurant, office, library, city street, train, station hall, airport gate, rain on a window, thunderstorm, forest birds, night crickets. All public domain (archive.org, mostly Radio Aporee), downloaded the first time each is played, crossfaded at the end so the loop doesn't jump. "+ Your own" adds sound files from your Mac. Several are binaural, best on headphones.
- **Sound in two layers.** SomaFM stations (jazz, soul, lounge, chill, retro) with play/pause and skip, plus generated ambience: rain, ocean, stream, fireplace, white, pink or brown noise. Fades in with a session and out at the end.
- **Plays nicely with Tide.** When Tide comes to the front, Plain asks “What are we doing?” (Studying, Exam practice, Flashcards, Just chilling). It never starts a pomodoro there: Tide already logs study, so Wren just joins in, and “Just chilling” counts up until you leave Tide for five minutes. Plain reads Tide's study data API (paste the token from Tide › Settings › Tools into Plain's Settings; it's kept in the Keychain) for today, the week, the streak, the last two weeks and the kinds of study, falling back to Tide's log file when Tide is closed.
- **Count-up tracker.** No timer, no chime: time counts up (↑12m in the menu bar) until you stop it.
- **App time.** A Screen Time-lite view of how long each app was in front today and this week, ignoring time away from the Mac. Local only; can be turned off.
- **Editor nudge.** After two minutes in a code editor, Plain quietly offers a work session.
- **Stats.** Today, this week by mode, a streak and recent sessions, kept in `~/Library/Application Support/Plain/`.
- **Wren plans your day.** The dashboard window is now a planner (`plain://plan`): your to-dos on the left, the day in the middle with the real sky down its edge, and Wren on the right. Wren thinks with Claude through your own Claude Code login (`claude -p`, API keys stripped, nothing stored); if Claude can't answer, Plain's own scheduler plans the day instead.
  - **Evening check-in.** At 10 pm (Settings sets the time), an optional notification opens the check-in: how today went against its plan (focus planned vs done, what you finished in Things, what slipped, where your attention went by app), then a few taps (which classes you're going to, when to hold work and study, energy, the top three to-dos, anything else), then a draft of tomorrow to approve. Planner notifications and phone messages are off by default; turn them on in Settings → Rhythm. Nothing touches your calendar until you approve it.
  - **Plan it for me.** Not sure how the day should go? "Plan it for me" (or "Let Wren decide" in the check-in) skips the times: Wren triages the calendar and to-dos, decides how much work and study the day needs and when, batches small admin, and keeps breaks, meals and free or social time. For today it plans from now on.
  - **Work and study blocks.** Pick a window ("8 am to 12 pm") and Wren holds it for that kind of work only, sorting matching Things to-dos into it in order.
  - **Calendars.** By default, the calendars already on the Mac: every account in the Calendar app (work Outlook, Google, iCloud) through EventKit, after one permission prompt. Wren writes approved blocks to the calendar you pick in Settings; pick your work (Exchange) calendar and Teams follows the plan. Signing in directly is also there for calendars the Calendar app doesn't have: Outlook (Microsoft Graph, device-code sign-in with your own Azure app's client ID) and Google (browser sign-in with your own OAuth client). Blocks are written busy or free, so Teams status follows them. Skipped classes are renamed "Skipping: …" and shown as free, never deleted. Things to-dos get the day and a reminder at their block's start.
  - **Talk to Wren.** "A friend's coming over at 6", "block 10 to 12 for work", "I want to read a novel most evenings": Wren drafts the change (dashed blocks) for you to apply, adds routines, or remembers facts. Paste a class timetable and Wren turns it into weekly classes.
  - **Reminders that come back.** With Proactive alerts enabled, a card appears when a planned block starts and no session is running, with Start, snooze and Skip. It returns every 10 minutes until you start or skip the block.
  - **Daily note.** Each evening Wren writes where your time and attention went, what you finished and what slipped, as Markdown in your notes folder (by default a Daily folder in Tide's Obsidian vault).
  - **Plans ahead on its own.** At 9 pm (Settings, Planning) Wren plans tomorrow from the calendar, the to-dos and how that weekday has gone over the last six weeks, then puts it on the calendar (or drafts it for a look first). If you wake to nothing planned, it plans the morning.
  - **Now and next in the menu bar.** Beside Wren: the block you're in and its next to-do ("Reply to Veronica · 35m"), or the next block ("Risk AC in 12m"). The dropdown shows the block's to-dos to tick off or start a timer on. A heads-up comes a few minutes before each block, with a Start timer button; timers can start by themselves.
  - **Chats.** The Wren pane carries on one conversation from day to day; the Chat page keeps every past chat, named by Claude, grouped by date, with search, rename, pin and delete.
  - **Your agent.** Settings › Agent: rename it (every screen, prompt and text follows), tell it your name, pick how it talks (warm, brief, playful, plus anything in your words) and its voice. It can read replies aloud (`AVSpeechSynthesizer`), and the mic in the chat turns speech into text on the Mac and sends when you stop.
  - **Mail, work and personal.** Read from Apple Mail on this Mac (Exchange and Gmail, where the inbox is a label on All Mail) (Mail's `Envelope Index` and `.emlx` files, Full Disk Access), so an Exchange account Mail already syncs needs no sign-in. Every 10 minutes through the day, new mail from people is sorted with Claude into needs a reply (with a reply drafted in your voice), to-do (added to Things, today if urgent), worth knowing or skip. The Mail page holds the drafts: edit, Send (Mail AppleScript, in the thread), Open in Mail, or Not needed. Urgent mail can notify you or text the draft when you're away if Proactive alerts and mail alerts are on; reply "send". Ask in the chat ("follow up with Veronica about the deck") and it drafts a new email, finding the address from your mail. Nothing is sent without Send or "send". `Plain --mail-check` prints what it can read.
  - **Morning brief.** When you sit down (or 45 minutes after the day starts), the day ahead and the mail waiting on you, in the chat and by text if you're away and Proactive alerts are on.
  - **Tidy a folder.** "Tidy my Downloads": it proposes subfolders and what goes in each; Move files does it. Only top-level items move, only into subfolders of that folder, nothing is deleted or overwritten, and Undo puts it all back.
  - **Text it from your phone.** Best: iMessage as the agent. It gets its own Apple ID in a second Mac user left logged in; Plain opened in that user becomes a relay (`/Users/Shared/Plain Relay`), so the agent is a contact on your phone and each reply arrives once. Or text yourself, which shows each reply twice because Messages keeps sent and received copies (those replies start with "Wren:"). Texts: "today", "next", "mail", "send", "yes", or anything else for the chat. Planner reminders and urgent-mail texts require Proactive alerts in Settings → Rhythm.
  - **One agent.** You talk to Wren only. For anything beyond planning and mail (disk space, files, music, research), it works on the Mac itself and starts helper agents (Claude Code's Task tool) when a job has parts; the steps, their times and any question for you show live in the chat. "Needs you" in the menu bar dropdown lists questions, drafted replies and plan changes to answer in place (count beside Wren in the menu bar; unanswered questions reach the phone after 3 minutes). Settings → Wren sets what it can use (Off, Read, Read and act per area) and shows what it remembers, with where each came from. Separate bots are optional (Settings → Wren → Helpers).
  - **Bots, like Grok Bot.** Beside Wren (the starred main agent), make bots that each own a job (templates: Scout for research, Penny for the inbox, Tidy for files, Sage for study). Each is a Claude Code session on your plan (`claude -p --output-format stream-json --resume`) working in `~/Plain Bots`, with real tools: the web, files, the shell and AppleScript for Mac apps, plus Plain's own over MCP (`Plain --mcp <bot>`): remember, message you (by text when you're away), hand work to another bot, make routines, save skills, read your day and mail, draft emails, add to Things.
    - **Asks first.** Every action that isn't plainly safe comes to Plain (`--permission-prompt-tool`): saved rules first, a hard line for deleting, installing, controlling apps or sending anything off the Mac, then Auto Review (a Haiku check) for the rest. The card offers Allow once, Always allow (saves a rule) or Deny; away from the Mac, reply allow or deny by text. Email is only ever drafted, with Send and Discard.
    - **Routines.** Instruction plus schedule ("weekdays 08:00", "every 2h"), made in the chat or in the bot's details; pause, test, delete, the last 20 runs.
    - **Handoffs.** One bot asks another; the answer comes back to it. Bots passing messages too fast are stopped.
    - **Memory and skills.** Each bot's memory is a file you can read and edit in its details; skills are shared `SKILL.md` folders in `~/Plain Bots/.claude/skills`.
    - **Using the screen.** Bots can look (a screenshot, or an app's controls through Accessibility) and click, type, press keys and scroll in any app, after your OK once per task. A bar at the top of the screen and a warm border show a bot is driving, with Stop; the bot's chat shows the live screen, and every screen step is kept for replay.
    - **Teach a task.** Do something once while Plain watches (apps, controls clicked, text typed but never passwords, a screenshot per click, up to ten minutes); the bot writes it up as a skill.
    - **Group chats.** Several bots in one thread: @mention one, or whoever has something to add answers. Bots can @mention each other, within a loop guard.
    - **Talk from anywhere.** a shortcut you choose, ⌃⌥W by default (or "Hey Wren", listened for on the Mac only) opens a small panel; say what you want ("play some Burna Boy on Spotify", "what's next today?") and the voice bot does it and answers out loud. Calls go through your iPhone and always ask first.
    - **Tasks.** A board of runs: running, needs you, done, didn't finish, with plan usage this week. `Plain --bot-check` and `--handoff-check` run live checks in a scratch data folder.
  - **Daily review.** The Review page shows any of the last five weeks: time at the Mac by app and by hour, focus against the plan, each block kept, partly kept or missed, what got done in Things, sessions, and what the bots did. When you start winding down, it's written up, posted in the chat, and texted to you if you're away.
  - **Memory.** Wren keeps short lessons from how planned days actually went (`wren-memory.md`), reads them before planning, and lists them in Settings to edit or forget.
- **Dashboard.** A full window (Stats › Dashboard, or `plain://dashboard`) with Tide study and Plain focus together over 7, 30, 90 days or a year: totals against the previous period, minutes per day, kinds of study, the hours you work, notebooks, topics, answer accuracy and flashcards, focus by mode, apps in front and every session. It has a Dock icon only while it's open.
- **Links.** `plain://start?task=<things id>&title=…&minutes=40&category=study` starts a session (Things 4's “Focus in Plain” uses it).
- **Notch island (preview).** An optional Dynamic-Island-style pill around the notch; off by default.

## Install

```sh
git clone <this repo> plain && cd plain
./scripts/install.sh      # builds, copies to /Applications/Plain.app and opens it
```

Plain is a menu bar app (no Dock icon). Things 4 logging reads the token from `~/Library/Application Support/Things4/api.json`.

## Build

Needs the Xcode Command Line Tools (Swift 5.9+), no Xcode project.

```sh
./build.sh                      # universal build/Plain.app, ad-hoc signed
./scripts/package.sh 1.0.0      # build/Plain-1.0.0.dmg
build/Plain.app/Contents/MacOS/Plain --selftest          # parser, timer, stats, Things payloads, art
build/Plain.app/Contents/MacOS/Plain --snapshot out/     # renders the popover, scenes and island to PNGs
```
