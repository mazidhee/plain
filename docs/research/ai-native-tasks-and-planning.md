# AI-native tasks and planning: what the best tools do (Dec 2026)

Notes for Plain's Tasks 2.0 and Planning 2.0. Vendor claims mostly come from help pages and marketing; items marked (uncertain) where sources were thin.

## Auto-scheduling
- Motion: inputs are duration, start date, deadline, priority, calendar availability; higher priority or sooner deadline wins; never before the start date; calendar events always override task blocks; long tasks chunk into blocks no smaller than a minimum; automatic reflow; per-task ETA, pulled earlier or flagged when past the deadline; "Could not fit" state; a "Resolve Issues" box with "Do ASAP". https://www.usemotion.com/help/time-management/auto-scheduling/reference-auto-scheduling/how-auto-scheduling-works-behind-the-scenes
- Reclaim: P1–P4 (P2 default, P1 can overbook lower priority), "Up Next" pin; min/max block length, max also spaces blocks apart; default due date 3 days out; per-task hours (Working/Meeting/Personal/Custom); "At Risk" and "Relevant Now"; calendar changes shown in Preview first. https://help.reclaim.ai/en/articles/5108936
- Morgen: AI Planner proposes the day as preview events, booked only on "Schedule all"; Frames (templates for when kinds of work happen); pad estimates by 20%.
- Pattern: rank by (deadline slack, priority), place the most constrained first within allowed hours, chunk min..max with buffers, preview before writing, flag at-risk/could-not-fit.

## Rituals
- Sunsama: morning plan (process yesterday, plan, prioritise, prepare, publish), shutdown with recap, deliberate rollover, planned vs available hours.
- Akiflow: universal inbox from mail/chat, planning and shutdown, timeboxing by dragging onto the calendar.
- Amie: to-dos are calendar blocks; meeting action items flow into the plan.
- Tiimo: brain dump → steps with estimates; offers to move overwhelming tasks to lighter days.

## Exam planning
- Spacing (Cepeda et al. 2008): optimal gap grows with time to test but shrinks as a share of it (~20–40% of a 1-week delay; ~5–10% of a 1-year delay). Exam 3 weeks out → sessions every 3–5 days, tighter near the date. https://pubmed.ncbi.nlm.nih.gov/19076480/
- Method: estimate hours per course from topics and difficulty, plan backwards from the exam, spaced sessions that densify near the date, 1–2 buffer days, re-pace after misses.

## Delegating to agents
- Linear: the agent is a delegate, a human stays accountable; AgentSession states pending/active/awaitingInput/error/complete/stale; typed activities (thought, action, elicitation, response, error); plan as a checklist. https://linear.app/developers/agent-interaction
- Asana AI Teammates: assign directly, it breaks work into subtasks, comments as it goes, approvals for sensitive actions.
- Motion AI Employees (beta); Notion Custom Agents on triggers via MCP.

## Data model worth having
Areas/projects/headings/tags; start ("when") separate from deadline, Someday, This Evening; effort estimate with chunk min/max; actual time vs estimate; P1–P4 plus Up Next; energy/context tags; recurring (fixed or after completion); subtasks, checklists, dependencies; per-task allowed hours; capture from mail/chat with a source link; natural-language and voice capture.

## Top features for Plain
1. [core] Capture from mail, WhatsApp, Teams into an inbox with a link to the source
2. [core] Start date separate from deadline, plus Someday and Evening
3. [core] Effort estimates with min/max chunking and spacing
4. [core] Auto-place tasks into free calendar time by slack and priority, shown as a preview to approve
5. [core] At-risk and could-not-fit flags (ETA vs deadline) with fixes
6. [core] Agent-owned tasks: you stay owner, the agent is a delegate with status, plan and activity log
7. [core] "Needs you" state for agent questions and approvals
8. [core] Morning brief and plan-your-day, planned vs available hours
9. [core] Shutdown with recap, deliberate rollover, what slipped
10. [core] Exam planner: backwards from the date, spaced sessions, re-paced after misses
11. [core] Reflow proposals when a meeting or deadline appears
12. [nice] Natural-language and voice capture with a live preview
13. [nice] Estimate vs actual to calibrate, +20% padding default
14. [nice] Energy/context tags so heavy study lands in high-energy windows
15. [nice] Weekly review of the load and deadlines ahead
