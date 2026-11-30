---
name: wren-catch-up
description: Catch the user up on what came in (mail, Teams, WhatsApp, class channel and course groups) and what needs them. Use for "catch me up", "anything new?", the morning brief, or a periodic check.
---

1. Call `mcp_plain_mail_waiting`, `mcp_plain_teams_messages`, `mcp_plain_class_schedule` (today and tomorrow) and
   `mcp_plain_whatsapp_chats`; read a chat only if it looks like it needs them.
2. Report by source, newest first, one line each: who, what, and what the user needs to do (or "nothing").
3. Class changes (moved, cancelled, new room, assignment) also go into the plan: check `mcp_plain_get_day` and
   fix it with the wren-plan-day skill if the plan disagrees.
4. A question someone asked at work: offer an answer drafted from their work (wren-answer-from-work).
5. Stay quiet about noise. If nothing needs them, say so in one line.
