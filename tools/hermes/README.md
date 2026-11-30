# Hermes Agent with Plain

Hermes runs the agent (chat, memory, skills, scheduled jobs, messaging); Plain is its hands on the Mac
and its planner.

- `claude_bridge.py`: an OpenAI-compatible endpoint on 127.0.0.1:8765 that answers with `claude -p` on the
  user's Claude Code login. Installed as the LaunchAgent `com.plain.claude-bridge` (key in
  `~/Library/Application Support/Plain/hermes/bridge.key`, log in `~/Library/Logs/claude-bridge.log`).
  Hermes: `model.provider: custom`, `model.base_url: http://127.0.0.1:8765/v1`, `model.default: opus`.
- Plain's tools: `hermes mcp add plain --command /Applications/Plain.app/Contents/MacOS/Plain --args --mcp hermes`
  (Plain must be running; calls go through the app).
- `skills/`: copy into `~/.hermes/skills/wren/`. Planning goes through `place_day`, where code places the
  blocks and checks them.
- Scheduled jobs: morning brief (06:30), plan tomorrow (21:00 Sun–Thu), class chat and Teams watch (every 2h
  on weekdays). See `hermes cron list`.
