---
name: wren-plan-day
description: Plan or replan the user's day (today, tomorrow, a weekday) around classes, meetings, meals and what matters, using Plain's planner so the times are checked in code. Use for "plan my day", "plan tomorrow", "replan", "fit X in", or the evening check-in.
---

# Plan a day with Wren

The plain tools do the arithmetic; you decide what matters. Never trust your own clock maths: Plain's
save step checks every block (classes, meetings, meals and started blocks never move; nothing overlaps,
nothing before waking or into the wind-down) and reports free time.

1. Look first: call `mcp_plain_look_at_day` for the day. It returns the calendar, classes (timetable plus the
   class chat), Tide study, to-dos sorted into "for this day", "long-running projects" and "someday", work in
   progress, food at home and the profile. Also `mcp_plain_class_schedule` if it's a school day.
2. Check in once, unless they already answered or said "you decide": 2-4 short questions with options and your
   pick marked, covering which tasks or projects to push, anything fixed you can't know (training, plans, a
   class they might skip) and meals if it matters. Don't ask what a tool can tell you.
3. Lay out the day with `mcp_plain_place_day`: say WHAT should happen, never clock times. One item per thing:
   title (the real task; study by course and topic; a project as a time-boxed session on a named next step),
   kind, minutes, window (morning, midday, afternoon, evening), deadline if any, splittable for long study or
   project work, priority, and the day's meals (from food at home). Use "at" only for something truly fixed.
   Plain adds calendar events, classes, the morning routine and wind-down, keeps what's started, places the rest
   with breaks, and says what didn't fit. `mcp_plain_set_day` is only for an exact layout the user dictated.
4. Read what the tool says was saved. If something didn't fit, say so and offer what to drop or move to another day.
   Then tell the user the day in a few lines, naming any free time of 45 minutes or more and asking what goes there.
5. For one change ("move the gym to 7", "fit in an hour for X") use `mcp_plain_move_block`,
   `mcp_plain_remove_block`, or `place_day` for the rest of the day, never a fresh plan from scratch.
