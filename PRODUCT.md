# Product

<!-- impeccable:product-schema 1 -->

## Platform

ios

Native macOS app (Swift, SwiftUI with AppKit, SwiftPM, macOS 14+). Apple's Human Interface Guidelines for
macOS apply; "ios" is recorded only because the schema has no macOS value.

## Users

One person: the owner, a university student who also works (mostly in Microsoft Teams), studies in an app
called Tide, codes with Claude Code, and keeps to-dos in Things 4. They live on their Mac all day and want
an assistant that knows the Mac and their days better than they do, keeps them on track, and takes the
planning load off them. They are preparing for high-stakes interviews, training (bulking, runs),
and trying to hold a steady sleep and wake time.

## Product Purpose

Plain is the app; Wren is the agent inside it. Wren is a proactive personal agent that plans the day into
real time blocks, knows what got done, briefs the person each morning and evening, carries unfinished
work forward, holds the full context of the Mac across days, and keeps them focused (timer, nudges,
drift guard, bedtime). Success: the person stops planning by hand, trusts what Wren says it did, and
spends planned time on what they planned.

## Positioning

An agent that lives on this one Mac and uses it as its harness: local calendars, Things 4, Tide, Mail,
Claude Code sessions, app usage and focus sessions, all on the person's own Claude plan with no API key.
It acts through real tools and only claims what a tool confirmed.

## Operating Context

- Confirmed: Wren is mainly a full Dock app, built like professional software; the window is home.
- Confirmed: the menu bar stays, showing the time and keeping everything it does today (timer, now and
  next, the pixel friend, sound controls).
- Day rhythm: a morning brief, planned time blocks with nudges, focus sessions, an evening brief that
  carries unfinished items to tomorrow, wind-down and bedtime.
- Data lives locally in `~/Library/Application Support/Plain` as JSON and Markdown the person can read.

## Capabilities and Constraints

- Thinks with Claude through the person's Claude Code login (`claude -p`); Plain serves its tools over
  MCP. No API key or paid service without the person's yes.
- Reads and writes Mac calendars (EventKit), Outlook and Google; Things 4 through its local API; Tide's
  study API; Apple Mail; iMessage and Telegram for texting Wren.
- Teams, WhatsApp and any new account need the person's explicit grant first.
- Keep working: the focus timer, sounds, places and the pixel friend.
- The session popover's sound row belongs to other work in progress; don't rewrite it.

## Brand Commitments

- Names: the app is Plain, the agent is Wren.
- Wren is drawn in code as an original pixel character (afro, thick glasses, terracotta hoodie). It stays
  present but not loud: it marks the agent and reacts to moments, while the layout stays work-first.
- Voice: plain, warm, short sentences, British spelling, no hype.
- Existing themes (Ember by default, Midnight, Paper and others) are user-selectable and stay.

## Evidence on Hand

- Real day plans, chat history and Claude logs under `~/Library/Application Support/Plain`.
- `docs/wren-plan.md` (design and phases) and `docs/wren-research.md`.
- No testimonials, users or metrics beyond the one person; don't invent any.

## Product Principles

1. Never claim what didn't happen: every action shows its tool result.
2. The plan is always true: ticks, blocks and times agree everywhere within a minute.
3. Move, don't drop: anything that can't go where asked is placed nearby or named.
4. Quiet by default: planner banners, phone messages and pop-out reminders are opt-in; required approvals remain available in Plain.
5. Professional software first, cosy second.
