# AI chat UI research (Mobbin, web) for directions D7–D12

Studied 3 Dec 2026 from Mobbin's web "AI chat UI" category and related searches. What is worth stealing, and where.

## Thinking and tool use
- **Gemini, thinking steps in a side panel**: the answer stays clean; "Used Analysis" lives in a closable panel. https://mobbin.com/screens/19fa8a36-4f95-4ea2-ad23-533e31965ddb
- **Rox, "Step 1 of 7" with a time-left bar** and each search as a small chip under the step. Progress with an honest ETA. https://mobbin.com/screens/107c729c-a68d-48e3-8ece-51d43eff4215
- **Dropbox Dash, a thinking timeline** with the sources it read as a compact list (icon, title, date). Receipts, not prose. https://mobbin.com/screens/f4ca9d48-c17a-40e5-98a2-f3a293483967
- **Retool agent, "Using tool: get_order_details" inline, plus a "Current activity" pane** showing the call's inputs and output. https://mobbin.com/screens/f85c86fe-c95a-4b49-a06b-0c838fffadb1
- **Manus, a sticky progress pill above the composer** ("Confirm task scheduling to user 2/2") so the run stays visible while you scroll. https://mobbin.com/screens/728a9190-886a-4843-8b2e-a9ea8c180d18 · https://mobbin.com/screens/59dd33d5-6390-464e-a5b0-48ceced1b893
- **Higgsfield, "Working for 1s · Thinking it through"**: the smallest possible live status line. https://mobbin.com/screens/35b69828-40c2-418c-9c02-59aa4229a544

## Conversation plus a live object
- **Claude artifacts**: chat left, the artifact right with its own toolbar, tabs and tweak panel; tool steps collapse to one grey row ("Writing ×4, Done"). https://mobbin.com/screens/c905b13d-5508-474a-9478-076dc09c58ef · https://mobbin.com/screens/b74052b8-bc0e-476c-80cc-416744bb655f · https://mobbin.com/screens/a82d3f4d-6a91-412a-aa00-a53892123f8e
- **Lindy, checklist of steps in chat and a "computer" pane** that shows what the agent is doing. https://mobbin.com/screens/9f4affd5-f387-4149-860e-95c83f9bbba5
- **Emergent, chat left and a real management surface right** (deployments, tabs), not a preview. https://mobbin.com/screens/0d515547-8a56-4638-b1b6-8f8da53846b3
- **Otter, the document centre and AI chat as a right rail** with "Thought for 4 seconds". The doc is the subject; chat is the margin. https://mobbin.com/screens/56ea7686-8741-49d5-8f5e-ef4b6e7de71e
- **Notion AI meeting notes**: the AI's output is a block inside the page, with Summary / Notes / Transcript tabs. https://mobbin.com/screens/a1cd6f83-aac0-4df6-9297-3cc36fb6de4d

## Canvas
- **Luma, a dotted canvas with the job as a framed tile and the chat as a floating card** on the right; tool steps struck through as they finish. https://mobbin.com/screens/344b5dd4-cf91-4700-9036-387acd4579ea
- **Jasper canvas**, chat docked as a floating panel over an infinite canvas, with a bottom tool dock. https://mobbin.com/screens/307e09ce-a456-4b6b-96ba-6f870aa99698
- **MagicPath**, the thread names the object it changed ("ASMOB 2nd Anniversary Frame") as a link chip. https://mobbin.com/screens/770d8041-2846-421f-948f-1cbfba6e30ba
- **Cofounder**, an agent workspace canvas with "1 agent update · Review" toast and a structured question card with Recommended. https://mobbin.com/screens/52d55c74-ed5e-4f4f-adbf-40715cb4bb66

## Sources
- **Perplexity**: source chips inline at the end of a claim, a hover card with the source, "20 sources" in the footer, a Sources/Usage side summary. https://mobbin.com/screens/9bd45c42-abfc-4488-b961-0acfa0a60c0a · https://mobbin.com/screens/eca7eecc-08cc-4795-80f5-de78c735aba0 · https://mobbin.com/screens/8a7e1093-c868-416c-9242-a686ba8ead7d

## Agents as a workforce
- **Relevance AI tasks, "To review 4" / "Escalated" / "Pending approval"**: agent output as a review queue. https://mobbin.com/screens/63d33c52-d5a2-46c1-8441-a87a381ea758
- **Retool monitor**: per-agent run history as a strip of ticks. https://mobbin.com/screens/d9f3ed40-e382-4c63-af08-339c03cc1d6f
- **Asana, "Summarize task is running"** as a quiet in-feed row, then a "Summarized with AI" card. https://mobbin.com/screens/4723019e-bcb7-4df0-8dca-fc7f4ab94c93

## Empty states and composers
- **Claude "Welcome, Sam"**, a single composer, nothing else. https://mobbin.com/screens/e8c0af18-6e3a-4273-93c1-935e958ff8b3
- **ChatGPT "Ready when you are."** with voice as the composer's primary button. https://mobbin.com/screens/44ae986b-cc6f-412f-a5db-bd13f0842f9c
- **Plane AI / Langdock**, suggestions as quiet lines under the composer rather than chip clouds. https://mobbin.com/screens/9f850d87-c281-497a-a3b5-8d64d0bd88ad · https://mobbin.com/screens/80e91145-fa23-4920-82d9-08a0fcf3208c
- **Manus "What can I do for you?"** with three suggestions that follow from what you attached. https://mobbin.com/screens/a488ceff-b75f-4638-a5ee-85ddb1eef5f6

## Voice
- **Copilot "I'm listening"**: an empty page and a three-button pill. Voice can be this quiet. https://mobbin.com/screens/12555865-9340-476e-a3ef-bc2f8ccdb8a5
- **Grok voice**, the composer becomes the voice control bar. https://mobbin.com/screens/495741cc-781e-4fe9-ba60-1d4e7ce07a94

## Patterns that felt fresh, and where they went
| Pattern | Direction |
|---|---|
| Doc centre, chat in the margin; AI output as blocks with provenance (Otter, Notion AI) | D7 Page |
| Canvas with the job as tiles; chat as a floating card (Luma, Jasper, Cofounder) | D8 Table |
| One stream with a sticky live status at the composer (Manus, Higgsfield) | D9 Current |
| Conversation plus a live, versioned object (Claude artifacts, Emergent) | D10 Folio |
| Quiet voice and a single composer as the whole UI (Copilot, ChatGPT, Claude empty) | D11 Glance |
| Agent output as a review queue with receipts (Relevance AI, Perplexity sources, Dash) | D12 Outbox |
