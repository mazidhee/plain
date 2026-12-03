# Plain and Tide: one study system

Study planning should feel like one system. Tide is where the owner studies and Plain is where their days get planned. Each thing has one owner, and the other app reads it from there and never keeps its own copy.

## Who owns what

| Thing | Owner | The other side |
| --- | --- | --- |
| Courses, units, exam window, exam dates | Tide (School) | Plain reads `/v1/school/exams` on every plan. An exam date set or moved in Tide makes the current proposal stale ("ECN 451's exam is now Tue, 2 Feb in Tide"), and the next plan paces to the new date. |
| Topics, syllabus weights, mastery | Tide (School topics and the learner model) | Plain reads `/v1/school/topics` (new): each course's topics, weakest first. |
| The revision plan (School blocks) | Tide | Plain reads `/v1/school/blocks` and places those blocks at their own times. They win over Plain's generated sessions for that course. |
| The actual studying (minutes, sessions, what is open now) | Tide | Plain reads `/v1/today` and `/v1/sessions`. |
| The calendar and the shape of each day | Plain | Tide reads `/v1/plain/schedule` (new), which Plain fills with `PUT`. |
| Whether a study block happened | Tide's logged minutes decide, and Plain records the result | A block counts as done once Tide logged at least half of its length inside the block's time (from 10 minutes before it to 30 minutes after, so starting late still counts). Plain ticks the block. If the block came from Tide's plan, Plain ticks it there too (`POST /v1/school/blocks/<id>`). |
| Tide Learn's week (the MLE path: lessons, maths, the daily interview problem, reviews): what each day holds, in what order, its budget | Tide (Learn) | Plain reads `GET /v1/learn/week?date=` on every plan and every re-plan look. A 404 means Learn is off, so Plain plans School only. |
| When each Learn item happens | Plain | Plain places the items after School in real free time and reports them in `PUT /v1/plain/schedule` with `learnItem`. |
| How much study time is really free each day | Plain | Plain sends `PUT /v1/plain/availability` for today and the 13 days after, and Tide sizes Learn by it. |
| Registration (which courses are being taken) | The owner | When Tide and the registration plan disagree, Plain says so once per distinct difference and not on every plan. |

## The flow

1. **Plan.** `plan_range` gathers Tide's exams, topics, revision blocks and the last 60 days of study. Each course's sessions take its topics in turn, weakest first. Weakest means a topic that is heavily examined and not yet mastered, and a topic that is fading gets pulled forward. Tide's own blocks are placed at their own times. A catch-up block goes to the weakest topic of the riskiest course.
2. **Deep links.** Every study block's note ends with a `tide://` link that opens the exact course and topic:
   - `tide://session?mode=quiz&topic=Welfare%20economics&scope=folder%3ASchool%2FECN451` (teach, quiz or recall, by progress and course style)
   - `tide://exam?topic=…&scope=…&questions=5&minutes=45` (the last 10 days before an exam, and Tide's final-review blocks)
   - `…&block=b-2026-12-04-0` on blocks from Tide's plan. Tide's link parser ignores parameters it doesn't know. Plain reads the parameter back to tick the block.
   - `scope=folder:School/<CODE>` is the course folder Tide's School sessions use, so the tutor has the course, the exam date, the syllabus map and the course material.
3. **Apply.** When the owner accepts, the blocks go on the calendar, and Plain then tells Tide (`PUT /v1/plain/schedule`) what is on the calendar from a week ago to three weeks ahead, with each block's time, course, topic, link, the Tide block it places, its state (`planned`, `done`, `missed`, `moved`) and its minutes studied.
4. **During the block.** The reminder for a study block opens Tide on its topic, and Start in the reminder opens Tide instead of a Plain timer, because Tide times study itself. If Tide is already open on something, the block counts as started and there's no reminder. Today in the app shows the current or next block with Start in Tide, and what Tide is open on right now (`study_now`).
5. **At the block's end.** Within the hour after it ends, the 10-minute plan watch reads Tide's sessions for the block. If it was studied, the block is ticked and the notification says "done: Tide logged 52m of 1h". If not, the notification says it didn't happen in Tide and that it will be re-paced tonight. Each block is checked once.
6. **Re-pacing.** Plain's re-planner already moves missed work over the next days, and now it also counts a block as happened when Tide logged study inside it. That is more exact than the old per-day total. The study plan's pacing uses Tide's minutes per course, so whatever is left gets spread over the sessions still to come. On Tide's side, `/v1/plain/schedule` shows which blocks were missed. Tide's School can then offer to regenerate its plan (its `buildPlan` keeps done blocks). That part is for Tide's session to build (see the handoff note).
7. **Syncing.** Plain sends the schedule again after every apply, after any check-in, and otherwise every half hour while the owner is awake. A closed Tide, or an older Tide without the write endpoints, is noted (`study` shows "last try failed: …") and never raised as an error.

## Tide Learn

School is the exam plan and Learn is the main study path. Tide decides WHAT and Plain decides WHEN.

1. **Reading the week.** `plan_range` and every re-plan look read `GET /v1/learn/week?date=<first day>`. When the range runs past that week, they also read the week after (the day after its last day). Each day has a `budget` and `items` in Tide's order: `id` (`<date>#<n>`, stable), `kind`, `title`, `area`, `minutes`, `done`, `link`, plus optional `peak`, `splittable`, `minChunk`, `earliest`/`latest` (HH:mm), `priority` (1 most important to 3) and `due`. Areas and titles come from Tide as they are (Linear Algebra and Probability in NumPy from the week of 7 Dec), and Plain hardcodes none. A 404 means Learn is off ("Tide Learn: off, so School only" in the plan's sources). Plain doesn't read the week on a schedule PUT, so there's no loop.
2. **Placing (`Planner/LearnPlanner.swift`).** Plain places Learn after everything else: School sessions, Tide's revision blocks, to-dos, mail, meals and routines. It goes into what's left, inside the study hours and with the usual break around each block. So School is never dropped for Learn.
   - A day holds at most its budget, and at most what the total study limit (`planning.json` `studyTotalMaxPerDay`, default 6 h) leaves after School. Free time limits it too.
   - When the items are too much for the day, the least important go first: priority 3 before 1, then the last in Tide's order. Something due that day is kept longest. What's left out goes in one "Tide Learn items left out" check, and Tide hears which items are on the calendar.
   - Items keep Tide's order within the day, each starting after the one before.
   - Peak items go in the best focus hours: the 3 hours with the most minutes in Tide's `/v1/summary` hours of day, once Tide has logged 5 h or more. Until then they go in the morning (08:00 to 11:00).
   - `earliest`/`latest` bound an item's time.
   - An item is split only when it's `splittable`, into at most 2 parts of at least `minChunk` each. An item that doesn't fit whole is otherwise left out.
   - Done items, and items already on a kept block, aren't placed again.
   - In the exam window (Tide's `/v1/school/exams` window, 25 Jan to 12 Feb 2027), only `review` and `practice` are kept, at most `learnMaxInExams` (45 min) a day. Tide sends that already, and Plain enforces it as well.
3. **Blocks.** Each block is a study block titled with the item's title. Its note says "From Tide Learn · <area> · <kind>" (with "in your best hours for focus" on peak items) and ends with the link: `tide://agenda?item=<id>&block=<Plain block id>`. Both values are URL-encoded (the `#` in an id is `%23`). It shows on Today and the Calendar like any study block, with Start in Tide.
4. **Reporting.** `PUT /v1/plain/schedule` carries Learn blocks with the same shape as School blocks. They have `learnItem` instead of `course`, `topic` and `tideBlock`:
   `{"id":"learn-2026-12-07#0#1","date":"2026-12-07","start":"14:00","minutes":50,"link":"tide://agenda?item=2026%2D12%2D07%230&block=learn%2D2026%2D12%2D07%230%231","learnItem":"2026-12-07#0","state":"planned"}` (`studied` is added once the block has started.) Plain never ticks a Learn item through `POST /v1/school/blocks`.
5. **Done.** The done rule stays Plain's: Tide logged at least half the block inside its window. At a Learn block's end, a block that falls short is still done if Tide's week already shows the item `done` (Tide ticks it when a session opened from the link ends with real study). Both sides are idempotent.
6. **Re-planning.** The 10-minute plan watch revises School and the rest first, then Learn against Tide's latest week, in what's left:
   - Blocks that are over stay as the record. A missed one isn't re-placed by Plain: Tide moves the item on its own re-plan, and when it shows up on a later day, Plain places it there ("didn't happen; Tide put it on Tue").
   - A block ahead comes off when Tide took the item off its week or it's done. It moves when School or a meeting now needs its time, or when Tide moved the item to another day.
   - New items in the week are added.
   - A block the owner moved by hand stays put.
   - When Tide doesn't answer, nothing about Learn changes.
7. **Free time (`PUT /v1/plain/availability`).** `{ "days": { "YYYY-MM-DD": minutes }, "notes": { "YYYY-MM-DD": "Rank 09:00–12:00, ECN 451 class 14:00–16:00" } }` covers today and the 13 days after.
   - Minutes are the study hours inside the usable day (wake plus morning routine, to the wind-down; today from now), less events, classes with their buffer, the way to in-person classes, meals, routines and every planned block that isn't study. Each sitting keeps its 10-minute break, scraps under 15 minutes don't count, and a day gives at most `studyTotalMaxPerDay`.
   - Study blocks (School and Learn) count as free study time. So Tide subtracts School itself, and placing Learn never shrinks what Tide is told (no loop).
   - It's sent after every plan, apply and revision, on the first look of a new day, and in the half-hourly sync only when the numbers changed (a hash in `tide-sync.json`).

## Course list

Tide's School lists ECN 450, 454 and 456, among others. The registration plan has 451, 452, 453, 455, 457, 458 and 459, probably plus ECN 450. Plain plans the registration plan's courses and raises the difference as one "Tide and your registration plan list different courses" check, once on the day it first shows up. It only raises it again if the difference changes, for example once the owner updates Tide's list (Tide › School › use another course list, or edit the courses). Registration closes Fri 4 Dec 2026, so this should be settled now. Once both lists agree, the check stops for good.

## Safety

- Tide's writes only accept requests from this Mac (loopback), with the token in the `Authorization` header (never `?token=`) and a JSON body of 256 KB at most. CORS still allows only GET, so a web page can't write. Plain's schedule is stored in Tide's app data, never in the owner's notes or School folder.
- Plain writes to Tide only from the app. From a self-test it writes only when `PLAIN_TIDE_API` points at a fake Tide. The self-tests run a fake Tide on a random port with a temp plan store and a temp sync-state file. Tide's tests use temp folders and a random port, never 47820.

## Pieces

- Plain, Learn: `Support/TideAPI.swift` (`learnWeek`, `putAvailability`, `learnItem` on scheduled blocks), `Planner/LearnPlanner.swift` (placing, focus hours, free time, re-planning), hooks in `Planner+Range.swift` (read the week, place after School, `&block=` on apply, free time after plan and apply), `Planner+Replan.swift` (Learn revised against the latest week, free time on the watch) and `TideSync.swift` (`learnItem` in the schedule, Tide's tick in the check-in, `syncAvailability`). Self-tests in `Support/SelfTest+Learn.swift`.
- Plain: `Support/TideAPI.swift` (today, topics, putSchedule, markBlock), `Planner/StudyPlanner.swift` (topics, links), `Planner/TideSync.swift` (block outcomes, the schedule, the check-in, Studying now, course difference once), hooks in `Planner+Replan.swift` (watch tick, Tide-logged blocks counted as happened), `Planner+Range.swift` (topics, exam moved → stale, sync after apply) and `Planner.swift` (reminders open Tide; the day review counts Tide minutes), tools `study` (with topics and sync state) and `study_now`. Self-tests in `Support/SelfTest+TideSync.swift`.
- nod (branch personal): `GET /api/mac/study-now`, Today's Studying section, Start in Tide on Today's timeline and the Calendar's day detail.
- Tide (branch `plain-sync`): `GET /v1/school/topics`, `GET`/`PUT /v1/plain/schedule`, `POST /v1/school/blocks/<id>`, Home's School card and the tutor's brief see today's scheduled blocks. Handoff: `tide/docs/plans/plain-sync.md`.
