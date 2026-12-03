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

## Course list

Tide's School lists ECN 450, 454 and 456, among others. The registration plan has 451, 452, 453, 455, 457, 458 and 459, probably plus ECN 450. Plain plans the registration plan's courses and raises the difference as one "Tide and your registration plan list different courses" check, once on the day it first shows up. It only raises it again if the difference changes, for example once the owner updates Tide's list (Tide › School › use another course list, or edit the courses). Registration closes Fri 4 Dec 2026, so this should be settled now. Once both lists agree, the check stops for good.

## Safety

- Tide's writes only accept requests from this Mac (loopback), with the token in the `Authorization` header (never `?token=`) and a JSON body of 256 KB at most. CORS still allows only GET, so a web page can't write. Plain's schedule is stored in Tide's app data, never in the owner's notes or School folder.
- Plain writes to Tide only from the app. From a self-test it writes only when `PLAIN_TIDE_API` points at a fake Tide. The self-tests run a fake Tide on a random port with a temp plan store and a temp sync-state file. Tide's tests use temp folders and a random port, never 47820.

## Pieces

- Plain: `Support/TideAPI.swift` (today, topics, putSchedule, markBlock), `Planner/StudyPlanner.swift` (topics, links), `Planner/TideSync.swift` (block outcomes, the schedule, the check-in, Studying now, course difference once), hooks in `Planner+Replan.swift` (watch tick, Tide-logged blocks counted as happened), `Planner+Range.swift` (topics, exam moved → stale, sync after apply) and `Planner.swift` (reminders open Tide; the day review counts Tide minutes), tools `study` (with topics and sync state) and `study_now`. Self-tests in `Support/SelfTest+TideSync.swift`.
- nod (branch personal): `GET /api/mac/study-now`, Today's Studying section, Start in Tide on Today's timeline and the Calendar's day detail.
- Tide (branch `plain-sync`): `GET /v1/school/topics`, `GET`/`PUT /v1/plain/schedule`, `POST /v1/school/blocks/<id>`, Home's School card and the tutor's brief see today's scheduled blocks. Handoff: `tide/docs/plans/plain-sync.md`.
