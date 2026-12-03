# Plain, faithful: spec

Plain should look like it belongs next to Claude desktop, Notion and Arc/Dia, the apps the owner uses every day.
We are not inventing a style here. Every token below was measured from a real screen, and the source is given
next to it. Measurements come from Mobbin web captures (768 px wide previews of a 1440 px viewport, so ×1.875)
and from the owner's own 2× screenshots.

## References used

| Ref | What it shows | Source |
|---|---|---|
| `refs/claude-home.jpg` | Claude new chat: sidebar, greeting, composer, chips | [Mobbin d72b17b4](https://mobbin.com/screens/d72b17b4-df91-4813-8e5d-a04d20041570) |
| `refs/claude-chats.jpg` | Claude sidebar with Starred and Recents, chats list | [Mobbin ef4dc71f](https://mobbin.com/screens/ef4dc71f-9d6e-4b35-89d7-26c2393c58c0) |
| `refs/claude-artifact.jpg` | Claude chat beside an artifact, tool lines ("Reading", "Writing, Done") | [Mobbin eea5b569](https://mobbin.com/screens/eea5b569-7a58-4115-b36c-1fef56cb8077) |
| `refs/claude-desktop-dark-user.png` | The owner's Claude chat in dark: serif replies, user bubble, composer, model label | session screenshot 61 |
| `refs/notion-page-cover.jpg` | Notion page: cover, title, body column | [Mobbin e7603296](https://mobbin.com/screens/e7603296-81cf-4983-89c2-7bd849892786) |
| `refs/notion-ai-panel.jpg` | Notion page with the AI chat docked on the right | [Mobbin fa353249](https://mobbin.com/screens/fa353249-a50d-499c-9c72-ffc28f1bd0f0) |
| `refs/notion-board.jpg` | Notion board view: tinted columns, status pills, cards | [Mobbin 22e09ab9](https://mobbin.com/screens/22e09ab9-e9e1-4568-8b58-a8f583d2241e) |
| `refs/notion-table.jpg` | Notion database title, view tab, toolbar, blue New | [Mobbin f3758e63](https://mobbin.com/screens/f3758e63-6b03-49b8-82af-96bd6ee6edbf) |
| `refs/notion-peek.jpg` | Notion peek of a page: floating sheet, properties, peek-mode menu | [Mobbin 8a6a33e6](https://mobbin.com/screens/8a6a33e6-ab41-4afb-9e51-dc4f108e39ee) |
| `refs/ardia-sidebar-user.png` | Arc-style sidebar (Ardia): pinned tabs, folders, quiet rows | session screenshot 67 |
| `../plain-sidebar.html` | The roster sidebar the owner liked: agents as rows, last line, working state | earlier prototype |
| `nod/src/web/pages/today.tsx` | The Dia-style brief the owner liked: painting cover, prose, the day | nod |

Mobbin has no Dia or Notion Calendar screens. For Dia I used the owner's earlier brief. For Notion Calendar I
followed the week grid conventions Notion uses for its own calendar view: a time gutter, day headers, a red "now"
line and soft tinted events.

## What each app gives Plain

- **Claude: the shell and the chat.** A quiet sidebar with no chrome, the wordmark set in serif, a centred
  conversation column, serif replies, the user's words in a soft bubble, tool use as one grey line you can open,
  the rounded composer with a model label, and the artifact panel that opens on the right only when there is an
  object (a plan) to look at.
- **Notion: the pages.** Today is a page with a cover, a big title, prose and to-do blocks. Tasks is a board view
  with tinted columns, status pills and minimal cards, and a card opens in a side peek with property rows. Notion
  Calendar supplies the week grid.
- **Arc/Dia: the command bar and the brief.** Search is a floating command bar centred near the top, as in Arc
  (⌘T / ⌘K). The Today prose is written like Dia's daily brief: a few short paragraphs, not a dashboard.

## Typography

| Role | Font | Size / line-height / weight | Matches |
|---|---|---|---|
| UI (sidebar, buttons, properties, cards) | system-ui (SF Pro on the Mac) | 14 / 20 / 400, labels 500 | Notion on macOS uses the same system stack, and a native Mac app should too |
| Sidebar section label ("Agents", "Recents") | system-ui | 12 / 16 / 500, tertiary colour | Claude "Recents", Notion "Private" |
| Chat reply body | Source Serif 4 (opsz) | 16.5 / 1.65 / 400 | Claude's response serif (Copernicus/Tiempos-like); see screenshot 61 |
| User message | system-ui | 15 / 1.5 / 400 | Claude user bubble (sans) |
| Greeting / Today title | Source Serif 4 | 40 / 1.15 / 400 (greeting), 40 / 1.2 / 600 (page title) | Claude "Good afternoon, Alex"; Notion page title size |
| Page body (Today prose) | Source Serif 4 | 17 / 1.65 | Dia brief, Claude reply |
| Page H2 | system-ui | 20 / 1.3 / 600 | Notion heading 2 |
| Database title (Tasks, Calendar) | system-ui | 32 / 1.2 / 700 | Notion database title |
| Card title | system-ui | 14 / 1.35 / 500 | Notion board card |
| Card property line, meta | system-ui | 12 / 16 / 400 | Notion card properties |

**Why Source Serif 4.** Claude's serif is proprietary. Source Serif 4 is free, has optical sizes (so 40 px
display and 16 px text both look right), and has the same warm, slightly old-style transitional feel. Newsreader
has a more literary tone and is less like Claude. Inter would make Plain look like every other SaaS app. system-ui
is what Notion actually renders on a Mac, and it keeps Plain native. Only Source Serif 4 is loaded, from Google
Fonts.

## Colour

There is one accent: Claude's clay `#C6613F`. It appears only on the send button, the unread dot, the calendar
"now" line and links on hover. Status colours in the board and calendar are Notion's muted data colours. They
label data and are never decoration.

| Token | Light | Dark | Source |
|---|---|---|---|
| `--bg` main | `#FAF9F5` | `#262624` | Claude bg-100 |
| `--side` sidebar | `#F5F4EE` | `#1F1E1D` | Claude bg-200 |
| `--raised` composer, cards, peek | `#FFFFFF` | `#30302E` | Claude bg-000 |
| `--bubble` user message | `#F0EEE6` | `#141413` | Claude bg-300 (dark bubble is darker than the page, as in screenshot 61) |
| `--text` | `#141413` | `#FAF9F5` | Claude text-000 |
| `--text-2` | `#3D3D3A` | `#C2C0B6` | Claude text-200 |
| `--text-3` | `#73726C` | `#9C9A92` | Claude text-400/500 |
| `--line` hairline | `rgba(31,30,29,.12)` | `rgba(222,220,209,.12)` | Claude border-300 (0.5–1 px) |
| `--hover` row hover | `rgba(31,30,29,.05)` | `rgba(255,255,255,.05)` | Notion/Claude hover wash |
| `--active` selected row | `rgba(31,30,29,.08)` | `rgba(255,255,255,.08)` | Claude selected chat |
| `--accent` | `#C6613F` | `#D97757` | Claude clay / send |
| Notion grey / blue / green / orange data | `#E3E2E0` / `#D3E5EF` / `#DBEDDB` / `#FADEC9` tints, dots `#91918E` / `#5B97BD` / `#6C9B7D` / `#D9730D` | 28 % alpha tints of the same hues | Notion tag colours |

## Layout rules

- **Sidebar:** 272 px wide, the same colour as the page or one step darker, with a 1 px right hairline.
  - Top row: the wordmark "Plain" in serif at 20 px, plus the collapse icon.
  - Rows are 32 px high with an 8 px radius, a 16 px icon at 1.5 stroke, 10 px from icon to label, and 8 px of
    side inset.
  - Sections have a 12 px label with 16 px of space above.
  - Footer: the account row (initial, name) and the theme switch.
  - No badges except a 6 px clay unread dot. A spinner (8 px ring) replaces the dot while an agent works.
- **Chat column:** max-width 720 px, centred, with 24 px gutters. The composer sticks to the bottom with 16 px
  of space below it.
- **Composer:**
  - The box is the raised colour, with a 20 px radius, a 1 px hairline and the shadow
    `0 4px 20px rgba(0,0,0,.035)`.
  - The text is 15–16 px. Below it is one row: + (attach) on the left; on the right, the model label "Opus 5.5"
    with a chevron and a 32 px clay send button (8 px radius).
- **Tool use:** one line in 14 px, text-3, with a 14 px icon and a chevron (for example "Read calendar and Tide ›").
  It opens in place into a hairline box. Delegation uses the same line: "Asked School · done ›".
- **Artifact:**
  - In the reply it appears as a chip: a raised box with a 12 px radius, a hairline, an icon tile, the title and
    "Plan · 6 blocks".
  - Clicking it opens a right panel that is 50 % of the main area (min 440 px). The panel has a 48 px header with
    the title and icon buttons, and scrolling content.
- **Pages (Today):**
  - Cover 240 px high and full width.
  - Content max-width 708 px (Notion's default), with 96 px of side padding on wide screens.
  - 32 px from the cover to the title, then the meta line in 13 px text-3.
  - Blocks have 2 px of vertical rhythm with 8 px between paragraphs, and an H2 has 32 px above and 4 px below.
- **Board:**
  - Columns are 260 px wide with 12 px gaps, tinted at 50 % of their status hue (Notion does this). Column
    headers hold a status pill and a count.
  - Cards are raised, with a 10 px radius and the shadow `0 0 0 1px rgba(15,15,15,.06), 0 2px 4px
    rgba(15,15,15,.06)`, 10 px 12 px padding, the title and one 12 px property line.
  - "+ New page" sits at the foot of each column in text-3.
- **Side peek:**
  - 560 px wide on the right, full height, raised, with the shadow `-8px 0 24px rgba(0,0,0,.08)`.
  - Toolbar: close, then the open-as-page icons.
  - Title 32 px/700, then property rows: a 120 px label column in text-3 with a 14 px icon, and the value.
  - A hairline, then the to-do checklist and comments.
- **Calendar week:**
  - A 56 px time gutter with 11 px labels, a 48 px hour height, 1 px hour lines and 8 am to 11 pm visible.
  - Day headers show "Thu" and the date at 13 px; today's date sits in a 24 px clay circle.
  - Events have a 4 px radius, the tint fill, 12 px text, the title at 500 and the time beneath.
  - The now line is 1.5 px clay with a 6 px dot.
- **Command bar (Arc):** 640 px wide, 18 % from the top, with a 12 px radius and the shadow
  `0 16px 48px rgba(0,0,0,.18)`. A 48 px input row sits above the result rows. Esc closes it.

## Do

- Keep each screen to one subject and lots of empty space. Claude's new-chat screen is 80 % blank, and that is
  the point.
- Use hairlines, not boxes. Separate groups with spacing first, then with a 1 px line if needed.
- Use plain words, the British spelling Plain already uses, and real data from the owner's week.
- Hovers are washes (`--hover`), never lifts or glows.

## Don't

- Don't use card grids, stat tiles, progress rings or sparklines.
- Don't use gradients, glass, coloured side stripes or emoji icons.
- Don't use a big logo, 3D characters or mascots in the chrome.
- Don't put badges with numbers in the sidebar.
- Don't use more than one accent colour.
- Don't use eyebrow labels over headings or section numbers.
- Don't use monospace except for real code.
