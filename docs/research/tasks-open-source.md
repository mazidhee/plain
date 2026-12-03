# Tasks 2.0: what to take from open source (Dec 2026)

Why: the Tasks page (`nod/src/web/pages/things.tsx`) was hand-rolled and fragile. Before rebuilding it I looked at the open-source task managers built for people and agents working together, and at the React building blocks they use. Licences were checked against each repo's LICENSE through the GitHub API on 3 Dec 2026.

Rule for this repo: the data stays in Things 4. We take **libraries** only under MIT/Apache, and **patterns** (ideas, state models, UX) from anything. AGPL/EPL/source-available code is never copied in.

## Task managers

| Project | Licence | What it is | What we take |
|---|---|---|---|
| **Vibe Kanban** (BloopAI/vibe-kanban, 28.9k★) | Apache-2.0 | A kanban board where each card can be handed to a coding agent. Each try is an "attempt" with a live log and follow-ups. | **Pattern.** The card has an agent run attached, not an agent column. The statuses are `Todo / InProgress / InReview / Done / Cancelled` (`crates/db/src/models/task.rs`). "In review" maps to our **Needs you**. The live log sits under the card, and you can send a follow-up message into the same run. No code taken: it's Rust plus a big React app, and none of it fits Things. |
| **Linear agent sessions** (docs; linear/linear SDK MIT) | MIT (SDK) | Agents are *delegates*: a human stays the assignee. A session is `pending → active → awaitingInput → error/complete`, with typed activities (thought, action, elicitation, response, error) and a plan checklist. | **Pattern (the main one).** Our agent states are pending → working → needs you → done/failed. The activity log is the to-do's progress lines. The plan is the to-do's checklist. "Needs you" is an elicitation you answer inline. |
| **Plane** (makeplane/plane) | **AGPL-3.0** | Linear-style tracker: cycles, modules, command palette. | **Pattern only.** It has the peek panel beside the list, cmd-K, and the `c` / `x` / `e` keys. Never copied. |
| **Huly** (hcengineering/platform) | EPL-2.0 | An all-in-one workspace. | Nothing taken. Too broad, and its licence is weak copyleft. |
| **Focalboard** | Source under **AGPL-3.0** (MIT for Mattermost's compiled builds only) | Trello/Notion-style boards. | **Pattern only.** It has a board grouped by one property and inline "+ New" at the foot of each column. |
| **Kanboard** | MIT | PHP kanban. | Little to take. It has WIP limits per column, which we don't need. |
| **Vikunja** | **AGPL-3.0** | Go + Vue to-do app with "quick add magic". | **Pattern only.** Its quick-add tokens are `*label`, `+project`, `!priority` plus dates, shown as you type. |
| **Super Productivity** | MIT | Angular time-tracker and to-do app. Its `short-syntax.ts` parses `#tag`, `+project`, `@due`, `t30m/1h` estimates and `p1-3` priority. | **Pattern, with credit.** Our quick-add grammar follows its idea that tokens are removed from the title and each becomes a field, plus estimate shorthand. Our parser is written fresh (`src/shared/tasks/quick-add.ts`); no lines were copied. Its focus timer that logs onto the task matches our Start working → log time. |
| **Taskmaster** (claude-task-master) | MIT **+ Commons Clause** | A PRD-to-tasks CLI and MCP for coding agents. | **Pattern only.** It breaks a brief into steps with dependencies, and the agent writes the plan back as a checklist. With the Commons Clause it isn't plain MIT, so we take no code. |
| **Backlog.md** | MIT | Markdown-in-git task board for humans and agents (CLI, MCP, web board). | **Pattern.** The agent's notes and plan live *in the task's own text*, in sections that both sides can read. We already do this in Things notes (`— Brief for Plain —`, `— Plain’s progress —`) and keep it. |

## React building blocks

| Library | Licence | Status here | Decision |
|---|---|---|---|
| @radix-ui/react-dialog, react-popover | MIT | **Already installed** | **Adopt.** They run the cmd-K palette, quick-add and pickers: focus trap, Esc, portal and aria for free. |
| lucide-react | ISC | Already installed (wrapped in `components/icons.tsx`) | Adopt (through the wrapper). |
| react-markdown + remark-gfm | MIT | Already installed | **Adopt** for notes preview (task lists, links). |
| **dnd-kit** | MIT | Not installed | **Wanted.** The hard rule for this work was *no installs*, so drag-and-drop uses native HTML5 DnD behind a small `useDrag` hook with dnd-kit-like shapes (draggable id, droppable id, `onDrop(active, over)`). The keyboard has its own path (`m` to move, `⌥↑/↓` to reorder), as dnd-kit's KeyboardSensor would. Swapping in dnd-kit later is a local change. |
| **@tanstack/react-virtual** | MIT | Not installed | **Wanted.** For now there's a tiny fixed-row windowing hook (`useWindow`) that turns on above 150 rows. It's the same idea as `useVirtualizer({count, estimateSize, overscan})`. |
| **cmdk** | MIT | Not installed | **Wanted.** The palette is built on Radix Dialog with our own scorer (`fuzzyScore`): prefix and word-start matches beat scattered letters, like cmdk's `command-score`. It's written fresh. |
| **chrono-node** | MIT | Not installed | **Wanted for full coverage.** The quick-add date grammar covers what we type every day (today, tonight, tomorrow, weekdays, next fri, in 3 days, dec 5, 5/12, ISO, 6pm, 18:30, noon). Anything else stays in the title, so the parser never loses text. chrono can replace `parseWhen` without touching callers. |
| react-aria (Adobe) | Apache-2.0 | Not installed | Pattern only: roving tabindex in the list and `aria-activedescendant` in the palette. |
| pragmatic-drag-and-drop (Atlassian) | Apache-2.0 | Not installed | An alternative to dnd-kit, and closer to native DnD. Either is fine once installs are allowed. |

**Ask:** when installs are allowed, add `@dnd-kit/core @dnd-kit/sortable @tanstack/react-virtual cmdk chrono-node` (all MIT). They'd replace `lib/drag.ts`, `useWindow`, the palette's list and `parseWhen`. Each is a small, local swap.

## Where agent metadata lives: Things, not a new table

Everything an agent does on a to-do is written into **the to-do itself**, in Things 4:
- the tag `Plain` = an agent owns the work
- `state`: `in-progress` = working, `waiting` = needs you
- the checklist = the agent's plan
- notes sections:
  - `— Brief for Plain —` holds the brief, the options, and `Agent: <name> · <id>` (who it was handed to)
  - `— Plain’s progress —` holds timestamped lines; the engine's `todo_update` already appends there
- time logged through `POST /tasks/:id/time`

Why: the engine's `todo_update`, Things 4 itself, Things on the iPhone and the app all see one truth with no sync. A to-do moved or finished in Things is never out of step with a Plain-side row. Plain's DB keeps what it already keeps: the agent's chat, its turns, delegations and approvals. The page links to that chat rather than copying it.

The work itself goes through the existing safe path: **Delegate** posts the owner's own message (`POST /api/messages`, with `agentId` for a specialist) into that agent's chat. That makes it owner-started work with the usual approvals, and sends go through the always-ask cards. Stop uses `/api/thread/stop`. There is no new tool and no new unsafe path.
