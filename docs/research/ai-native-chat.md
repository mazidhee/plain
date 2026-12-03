# AI-native chat: how the best interfaces show answers, work and sources (Dec 2026)

Notes for Plain's chat. Product UI details mostly come from help pages, changelogs and third-party teardowns; items marked (uncertain) where sources were thin or unofficial.

## 1. Claude (desktop, claude.ai)
- Answers render as a document (no assistant bubble); the user's turn is a bubble. Long or reusable output (code, docs, HTML, diagrams) moves to an Artifact in a side panel with versions, copy and download; the chat keeps a compact card that reopens it.
- Tool use: consecutive tool calls collapse into one quiet row ("Used N tools" / "Searched the web") that expands to per-call input and result. Thinking can sit between tool calls and folds into the same timeline. https://platform.claude.com/docs/en/build-with-claude/extended-thinking
- Extended thinking: shown collapsed with a duration; the content is a summary, not the raw chain of thought. API `display: "summarized" | "omitted"`; newer models default to omitted, so a client must opt in to have anything to show.
- Citations: web answers carry inline citations that link to the source; the API terms require citations be "clearly visible and clickable". https://support.claude.com/en/articles/10684626-enable-and-use-web-search , https://platform.claude.com/docs/en/agents-and-tools/tool-use/web-search-tool
- Research mode: runs 5 to 45 minutes; a progress card shows live actions ("Searching for…", "Reading…") and a running source count, ending with "Research complete, N sources" and a cited report. Third-party reviews only (uncertain on exact wording). https://claude.com/blog/research , https://www.techradar.com/computing/artificial-intelligence/i-tried-claudes-new-research-feature-and-its-just-as-good-as-chatgpt-and-google-geminis-deep-research-features

## 2. ChatGPT (desktop)
- Canvas: side-by-side editor for docs and code, inline edits, shareable link; the chat holds a card pointing to it. (Secondary sources.)
- Intelligent UI: answers can include charts, buttons, forms, side-by-side comparisons and interactive diagrams, chosen by question type; users can turn it down under Personalization → Layout and Visuals. https://help.openai.com/sv-se/articles/20001598-intelligent-ui-in-chatgpt
- Data analysis renders uploaded tables as sortable interactive tables and charts with an expand/download affordance. https://aiuxplayground.com/teardowns/chatgpt/output
- Thinking: "Thinking…" with a live one-line summary, then "Thought for Ns" collapsed; expanding shows a summary, not raw reasoning. (Wording widely copied, e.g. CopilotKit's reasoning card.) https://docs.copilotkit.ai/generative-ui/reasoning
- Memory: a "Sources" button under a response lists the saved memory, past chat, custom instruction, file or connected mail that shaped it; OpenAI notes it may not list every factor. https://help.openai.com/en/articles/8590148-memory-faq , https://venturebeat.com/ai/gpt-5-5-instant-shows-you-what-it-remembered-just-not-all-of-it/
- Search: favicon source pills inline at the end of the sentence they support; a "Sources" button opens a right sidebar with the full list.

## 3. Perplexity
- Answer page: sources row (cards with favicon, domain, title) above the answer; numbered superscript citations inline; hovering a number opens a quick-verify popover with the snippet.
- Steps: a collapsed "Completed N steps" header expands to the searches run and pages read; Pro Search shows the plan as expandable sections. https://langchain.com/breakoutagents/perplexity , https://aiuxplayground.com/teardowns/perplexity/citations
- Tabs for Answer / Links / Images keep the answer uncluttered; follow-up suggestions at the bottom.

## 4. Agent panels: Dia, Cursor, Linear
- Dia: chat sits beside the page and reads the current tab by default; `@` mentions add more tabs as context chips; Skills are saved one-sentence prompts run by name. https://coldiq.com/university/dia/how-to-use-dia , https://browsercompany.substack.com/p/the-strategy-behind-dias-design
- Cursor: agent timeline of steps (read, search, edit, run), each a compact row; terminal commands and edits wait on Approve/Skip per run mode (Settings → Agents → Approvals & Execution, plus an auto-review mode); a Review pane shows the diff; checkpoints let you roll back. Background (now "Cloud") agents live in the sidebar grouped by status, with a "Needs Attention" group for blocked agents. https://cursor.com/docs/release-notes , https://forum.cursor.com/t/agents-approval-window/170388
- Linear: AgentSession states (pending, active, awaitingInput, error, complete, stale) derived from the last activity; activity types thought, action (tool call with optional result), elicitation (ask the human), response, error. Acknowledge within 10s or the session is shown as unresponsive. Guidelines: show state at a glance, let people inspect reasoning and tool calls on demand, use existing UI rather than new surfaces. https://linear.app/developers/agent-interaction , https://linear.app/developers/aig
- Common pattern: one status line while working; detail on demand; approvals as small inline cards with the exact action; a single place that lists what needs you.

## 5. Generative UI: components from structured output
- Vercel AI SDK (v5+): each message has typed `parts`; a tool call arrives as `tool-<name>` with states (input-streaming, input-available, output-available, output-error); the client maps each to a component (Weather, Chart…). The older RSC `streamUI` path is legacy. https://ai-sdk.dev/docs/ai-sdk-ui/generative-user-interfaces
- json-render (Vercel Labs, 2026, experimental): you declare a catalog of allowed components with Zod; the model returns a flat JSON spec (ids + references) validated against it; streamed as JSON Patch over JSONL so parts appear while generating; React/Vue/Svelte/Solid renderers. https://github.com/vercel-labs/json-render , https://www.infoq.com/news/2026/03/vercel-json-render
- assistant-ui: React chat primitives; tool renderers show loading/result/interactive states (`makeAssistantToolUI` now deprecated in favour of toolkit entries); Tool UI is a companion set of copy-paste components for tables, charts, option lists, approvals. https://www.assistant-ui.com/docs/guides/tool-ui , https://github.com/assistant-ui/tool-ui
- CopilotKit: `useHumanInTheLoop` (v2, Zod params) renders a component when the agent calls a tool and pauses until `respond()`; replaces v1 `renderAndWaitForResponse`. https://docs.copilotkit.ai/reference/v1/hooks/useHumanInTheLoop
- Thesys C1: OpenAI-compatible endpoint that returns UI specs instead of text, rendered by `<C1Component>`; hosted, opinionated look. https://docs.thesys.dev/guides/what-is-thesys-c1
- Takeaway for a local app: a closed catalog + JSON validated per block beats free-form generated UI. Fenced blocks (```chart {json}) give the same result with no tool round-trip and degrade to readable text if invalid.
- Catalog worth having: chart (bar/line/sparkline), table, schedule/calendar day, task list with checkboxes, timeline, message list, sources, map/place card (later).

## 6. Libraries for React 19 + Vite
Already present: react-markdown 10, remark-gfm, rehype-raw, rehype-sanitize, unified, shiki 4, lucide-react.
Not present: katex/remark-math/rehype-katex, recharts, streamdown, visx, nivo.

| Need | Recommendation |
|---|---|
| Streaming-safe markdown | Keep react-markdown; add a small pre-pass that closes open fences, `**`, backticks, `$$` and drops a trailing half table row / half link before parsing (what Streamdown's `remend` does, enabled by default). Split the text into blocks and memoize finished blocks so only the tail re-parses. Adopting `streamdown` itself pulls in Tailwind `@source` setup and shadcn CSS variables, so take the idea (or `remend` alone) rather than the component. https://streamdown.ai/docs/termination , https://vercel.com/changelog/new-npm-package-for-automatic-recovery-of-broken-streaming-markdown |
| Math | `remark-math` + `rehype-katex` + `katex/dist/katex.min.css`, loaded with dynamic `import()` only when the text contains `$$` or `\(`. KaTeX is roughly 250 KB+ with fonts, so keep it out of the main chunk. Run rehype-katex after rehype-sanitize or allow its classes. https://github.com/remarkjs/remark-math |
| Charts | Hand-rolled SVG for the catalog (bar, line, sparkline, progress): a few hundred lines, 0 KB deps, full control of type and colour. Recharts is about 136 KB gzip full / ~50 KB tree-shaken; visx (@visx/xychart) about 49 KB gzip and lower-level. Reach for visx only if interactive axes/tooltips get complex; skip nivo. https://tanstack.com/charts/latest/docs/comparison |
| Code highlighting | shiki fine-grained: `createHighlighterCore` + `createJavaScriptRegexEngine` (no WASM), langs/themes as `import('@shikijs/langs/ts')`, singleton created on first code block; render plain `<pre>` while the fence is still open, highlight once closed. https://shiki.style/guide/best-performance , https://shiki.style/guide/bundles |
| Auto-scroll | `use-stick-to-bottom` (StackBlitz, zero deps, `isAtBottom` within 70px, smooth spring scroll); check its React 19 peer range, or copy the approach. https://www.npmjs.com/package/use-stick-to-bottom |

## 7. Streaming UX patterns
- Auto-scroll only while pinned to the bottom; any upward scroll (wheel, touch, keyboard) unpins; re-pin when the user returns to bottom. Use a ResizeObserver on content, not per-token scrollTo.
- Jump-to-latest: a small round arrow button floats above the composer when unpinned and new content arrives; optional count or dot for "new".
- On send, scroll the user's message to the top of the viewport (ChatGPT/Claude style) so the answer grows below it instead of chasing the bottom.
- Hover actions on answers: copy, retry/regenerate, edit (user turns), and a timestamp; shown on hover/focus, always visible on the last answer. Copy gives clean markdown.
- Keyboard: Enter send, Shift+Enter newline, Esc stop generating, ↑ in empty composer edits last message, Cmd+K new chat/search, Cmd+Shift+C copy last answer, `/` focuses composer.
- Stop button replaces Send while streaming; partial answers stay with a quiet "Stopped" marker.
- Empty state: greeting plus 3–4 suggestions grounded in real context (today's agenda, unread items), not generic prompts; one click sends.
- Stream smoothing: buffer tokens and reveal at a steady pace per frame so bursts don't jump; no blinking cursor once text is flowing, a subtle shimmer on the live status line instead.
- Errors inline under the answer with Retry, never a toast.

## What Plain adopts
1. Answers as documents (no bubble, full measure, real typography); user turns as right-aligned bubbles.
2. A quiet steps pill above each answer, e.g. "Checked 2 class groups · school folder · 7s"; click expands to a per-step list with timing and result counts. Thinking folds into the same pill.
3. Source chips: small favicon/app chips at the end of the paragraph they support, plus a sources row at the end; click opens the original (mail, chat, file, web).
4. Fenced structured blocks rendered natively from JSON: ```chart, ```schedule, ```tasks, ```messages, ```sources. Validate per block; while streaming show a skeleton of that block type; on invalid JSON fall back to a plain code block.
5. Compact approval cards for any send/move/create: exact action in one line, the target, Approve / Edit / Skip; decided cards collapse to a one-line receipt.
6. Background work as one compact progress row ("Reading mail · 3 of 12 · 14s") instead of task cards; a full task view only for long multi-step jobs, and a single "Needs you" place for pending approvals.
7. Libraries: keep react-markdown + a remend-style pre-pass; lazy KaTeX; hand-rolled SVG charts; fine-grained lazy shiki; stick-to-bottom scrolling with a jump-to-latest button.

## 8. Chat UI kits and one-click actions: adopt or keep custom (3 Dec 2026)

Checked against npm, GitHub and the vendors' docs on 3 Dec 2026. Plain already has its own server, SSE events, Postgres messages, approvals and a react-markdown pipeline with fenced JSON cards, so the question for each kit was: does it give us a focused piece, or does it want to own the runtime?

| Option | What it is | Verdict | Why |
|---|---|---|---|
| assistant-ui (`@assistant-ui/react` 0.15.38, MIT) | Headless Radix chat primitives plus a runtime/store; `ExternalStoreRuntime` lets you keep your own backend; has a message queue with two lanes (`steer` items drain between tool calls, `enqueue` items run after the turn) | Borrow pattern | Adopting means rebuilding thread, composer and messages around its store (~3 MB unpacked with zustand, radix, assistant-stream). We took the queue model: follow-ups show as queued, then as read mid-answer, and can be cancelled |
| Streamdown (`streamdown` 2.8.1, Apache-2.0) + `remend` | react-markdown replacement for streaming: block memoisation, `remend` repairs unterminated bold/code/links/math, custom renderers per fence language with `isIncomplete` | Adopt the idea now, the package later | It doesn't use react-markdown; swapping means re-porting our sanitize schema, local-link and message-break rehype plugins, and it's unverified whether `rehypePlugins` appends to or replaces its defaults. The part we needed is `remend`, so we wrote the four repairs we hit (open `**`, `` ` ``, `$$`, half links) in 30 lines with tests and no dependency. Revisit Streamdown if long answers get slow (its block memoisation is the real win) |
| Vercel AI Elements / shadcn AI (`ai-elements` 1.9.1, copy-in) | shadcn registry: Confirmation, Tool, Queue (an agent to-do list, not a message queue), Sources, Prompt Input; typed to the AI SDK | Borrow pattern | Its README says it moves into shadcn/ui at the end of Nov 2026. We copied the Confirmation shape (the action itself, one primary button, Edit, Cancel, settled receipt) |
| prompt-kit | shadcn components; Markdown is react-markdown + `marked` block splitting | Skip | A weaker version of Streamdown's approach |
| CopilotKit (`@copilotkit/react-core` 1.91.0) / AG-UI (`@ag-ui/core` 1.0.5) | Full copilot runtime (~11 MB, rxjs, lit, GraphQL client) / typed SSE event protocol | Skip / borrow naming | Our SSE events already do AG-UI's job; worth matching its run/tool-call event names if we ever formalise them |
| A2UI (Google, Apache-2.0, `@a2ui/react` 0.17.0) | Declarative JSON UI from a closed component catalog, actions flow back to the agent | Borrow pattern | Our fenced blocks are already a small closed catalog; keep it closed and versioned |
| LlamaIndex chat-ui (0.6.1, last release Aug 2025) | Chat components with CodeMirror, MDX editor, PDF viewer | Skip | Heavy and effectively unmaintained |

How others do one-click actions: ChatGPT with Gmail/Outlook connected shows a draft block with Send at the top; Claude's interactive connectors (Jan 2026) show editable previews with Send (Slack), and Gmail replies since Aug 2026 with an approval setting; Poke drafts in plain text over iMessage and waits for "send". No vendor documents a calendar event card (unverified). Grok's connectors draft and send mail and create events; no public description of its card UI (unverified). The shared pattern is draft → preview → explicit Send → receipt, which matches Plain's approvals.

Sending while a response streams: Claude's apps queue by default; ChatGPT Chat interrupts (queue exists in Codex/Work, not Chat); people keep asking for steering between tool calls, and queued messages misread as replies to the finished turn is a known bug. Plain's runtime already injects queued owner messages at the next tool step, so the UI just needed to show it.

### What Plain did
1. **One-click cards bind to approvals, not a new path.** When the agent calls MAC_WHATSAPP_SEND, MAC_ADD_EVENT, MAC_ADD_TODO (or a connected mail send), the server adds `approval.card` (`{kind: reply|event|todo|email, ...}`) built from the saved action. The card's Send / Add to calendar / Add to Things answers that same approval, so trust checks, edits and logging are unchanged; Edit uses the existing approval editor. MAC_WHATSAPP_SEND stays always-ask.
2. **```draft blocks for what Plain can't send.** The Mac engine has no mail-send tool in the app's tool list (the Swift `AppleMail.compose` exists but isn't exposed as a harness tool), nor iMessage/Teams sending. So a draft block `{"app":"mail|imessage|teams|slack","to":[...],"subject","body"}` shows Open in Mail (a filled-in compose window via `mailto:` run with `open` on the Mac), Open in Teams (`msteams:` chat with the text), Copy and Edit, and says plainly the owner sends it. Nothing is sent from the card.
3. **Follow-ups**: queued (Cancel takes it back to the composer), then "Read while answering"; the running step, its time and Stop sit above the message box; Esc stops.
4. **Notifications**: native via Electron main (existing), now also when the open chat isn't the one that replied, with "Needs your OK" for approvals, a named subtitle for background work, a Show message previews switch, per-agent unread counts in the sidebar, quiet hours and the Dock badge as before.
5. No new dependencies.
