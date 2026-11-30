#!/usr/bin/env python3
"""Claude Code bridge for Hermes Agent.

A tiny OpenAI-compatible endpoint on 127.0.0.1 that answers every request by running `claude -p` on the
user's own Claude Code login, the same way Plain does. Hermes sees a normal chat-completions API with tool
calling; Claude sees the conversation and the tools as text and answers with one JSON object saying what
to say and which tools to call. Nothing leaves the Mac except through Claude Code itself.

Run:  python3 claude_bridge.py            (port 8765, or BRIDGE_PORT)
Hermes config.yaml:
  model: {provider: custom, base_url: http://127.0.0.1:8765/v1, default: opus, api_key: <BRIDGE_KEY or "local">}
"""
import json, os, re, subprocess, sys, threading, time, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(os.environ.get("BRIDGE_PORT", "8765"))
KEY = os.environ.get("BRIDGE_KEY", "")
CLAUDE = os.environ.get("CLAUDE_BIN") or next(
    (p for p in [os.path.expanduser("~/.local/bin/claude"), "/opt/homebrew/bin/claude", "/usr/local/bin/claude"] if os.path.exists(p)),
    "claude")
TIMEOUT = int(os.environ.get("BRIDGE_TIMEOUT", "600"))
LOG = os.path.expanduser("~/Library/Logs/claude-bridge.log")

PROTOCOL = """

# How you answer (this harness)
You run inside an agent harness. You cannot run tools yourself and you have no built-in tools; the tools
listed below are run for you by the harness. Answer with ONLY one JSON object and nothing else:
{"content": "<what you say to the user; may be empty while calling tools>",
 "tool_calls": [{"name": "<tool name>", "arguments": {<arguments matching its parameters>}}]}
- To use tools, list one or more calls in "tool_calls" (independent calls together). Their results come back
  to you in the next turn, and you continue from there.
- When you are done, return "tool_calls": [] with your final answer in "content".
- Never invent tool results, never claim you ran a tool you didn't call, and only use tools listed here.
"""


def log(line):
    try:
        with open(LOG, "a") as f:
            f.write(time.strftime("%Y-%m-%dT%H:%M:%S ") + line + "\n")
    except OSError:
        pass


def text_of(content):
    """Message content as text (string, or a list of parts)."""
    if content is None:
        return ""
    if isinstance(content, str):
        return content
    out = []
    for part in content:
        if isinstance(part, dict):
            if part.get("type") in ("text", "input_text", "output_text"):
                out.append(part.get("text", ""))
            elif part.get("type") in ("image_url", "input_image", "image"):
                out.append("[an image was attached; this bridge can't show images]")
        elif isinstance(part, str):
            out.append(part)
    return "\n".join(out)


def build(req):
    """(system prompt, conversation prompt) from an OpenAI chat request."""
    system, turns = [], []
    for m in req.get("messages", []):
        role = m.get("role")
        if role in ("system", "developer"):
            system.append(text_of(m.get("content")))
        elif role == "user":
            turns.append("[user]\n" + text_of(m.get("content")))
        elif role == "assistant":
            said = text_of(m.get("content"))
            if said:
                turns.append("[assistant]\n" + said)
            for c in m.get("tool_calls") or []:
                f = c.get("function", {})
                turns.append(f"[assistant called tool] {f.get('name')} (id {c.get('id')}) with {f.get('arguments') or '{}'}")
        elif role == "tool":
            turns.append(f"[tool result] (id {m.get('tool_call_id')}{', ' + m['name'] if m.get('name') else ''})\n" + text_of(m.get("content")))
    tools = req.get("tools") or []
    sys_prompt = "\n\n".join(s for s in system if s) + PROTOCOL
    if tools and req.get("tool_choice") != "none":
        lines = ["\n# Tools"]
        for t in tools:
            f = t.get("function", t)
            params = json.dumps(f.get("parameters") or {}, separators=(",", ":"))
            lines.append(f"- {f.get('name')}: {(f.get('description') or '').strip()}\n  parameters: {params}")
        sys_prompt += "\n".join(lines)
    else:
        sys_prompt += "\n# Tools\n(none available for this reply: return \"tool_calls\": [])"
    if req.get("response_format", {}).get("type") in ("json_object", "json_schema"):
        sys_prompt += "\nThe caller wants JSON: put the JSON it asked for, as a string, in \"content\"."
    prompt = "\n\n".join(turns) + "\n\nContinue as the assistant. Reply with the JSON object only."
    return sys_prompt, prompt


def model_for(name):
    n = (name or "").lower()
    if "haiku" in n:
        return "haiku"
    if "sonnet" in n:
        return "sonnet"
    return "opus"


def parse(result, tool_names):
    """(content, tool_calls) from Claude's answer; plain text is taken as the content."""
    s = result.strip()
    s = re.sub(r"^```(?:json)?\s*|\s*```$", "", s)
    obj = None
    try:
        obj = json.loads(s)
    except ValueError:
        i, j = s.find("{"), s.rfind("}")
        if i != -1 and j > i:
            try:
                obj = json.loads(s[i:j + 1])
            except ValueError:
                obj = None
    if not isinstance(obj, dict):
        return result.strip(), []
    content = obj.get("content") or ""
    if not isinstance(content, str):
        content = json.dumps(content)
    calls = []
    for c in obj.get("tool_calls") or []:
        if not isinstance(c, dict) or not c.get("name"):
            continue
        if tool_names and c["name"] not in tool_names:
            content += f"\n(Tried a tool that doesn't exist: {c['name']}.)"
            continue
        args = c.get("arguments", {})
        calls.append({"id": "call_" + uuid.uuid4().hex[:24], "type": "function",
                      "function": {"name": c["name"], "arguments": args if isinstance(args, str) else json.dumps(args)}})
    return content, calls


def ask_claude(req):
    sys_prompt, prompt = build(req)
    model = model_for(req.get("model"))
    cmd = [CLAUDE, "-p", "--model", model, "--output-format", "json", "--tools", "", "--strict-mcp-config",
           "--setting-sources", "", "--no-session-persistence", "--permission-mode", "dontAsk",
           "--system-prompt", sys_prompt]
    t0 = time.time()
    p = subprocess.run(cmd, input=prompt, capture_output=True, text=True, timeout=TIMEOUT, cwd=os.path.expanduser("~"))
    try:
        out = json.loads(p.stdout)
    except ValueError:
        log(f"claude failed ({p.returncode}): {p.stderr.strip()[:300] or p.stdout.strip()[:300]}")
        raise RuntimeError(p.stderr.strip() or p.stdout.strip() or f"claude exited {p.returncode}")
    if out.get("is_error"):
        raise RuntimeError(str(out.get("result"))[:500])
    names = {(t.get("function") or t).get("name") for t in (req.get("tools") or [])}
    content, calls = parse(out.get("result", ""), names)
    u = out.get("usage") or {}
    usage = {"prompt_tokens": (u.get("input_tokens") or 0) + (u.get("cache_read_input_tokens") or 0) + (u.get("cache_creation_input_tokens") or 0),
             "completion_tokens": u.get("output_tokens") or 0}
    usage["total_tokens"] = usage["prompt_tokens"] + usage["completion_tokens"]
    log(f"ok {model} {time.time() - t0:.1f}s tools={len(req.get('tools') or [])} calls={[c['function']['name'] for c in calls]}")
    return model, content, calls, usage


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def authed(self):
        if not KEY:
            return True
        return self.headers.get("Authorization", "") == "Bearer " + KEY

    def json_reply(self, code, obj):
        body = json.dumps(obj).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if not self.authed():
            return self.json_reply(401, {"error": {"message": "bad key"}})
        if self.path.rstrip("/").endswith("/models"):
            now = int(time.time())
            return self.json_reply(200, {"object": "list", "data": [
                {"id": m, "object": "model", "created": now, "owned_by": "claude-code", "context_length": 200000}
                for m in ("opus", "sonnet", "haiku")]})
        if self.path.rstrip("/") in ("", "/health", "/v1"):
            return self.json_reply(200, {"ok": True})
        self.json_reply(404, {"error": {"message": "not found"}})

    def do_POST(self):
        if not self.authed():
            return self.json_reply(401, {"error": {"message": "bad key"}})
        if not self.path.rstrip("/").endswith("/chat/completions"):
            return self.json_reply(404, {"error": {"message": "only /v1/chat/completions"}})
        req = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0") or 0)) or b"{}")
        cid, created = "chatcmpl-" + uuid.uuid4().hex[:24], int(time.time())
        if not req.get("stream"):
            try:
                model, content, calls, usage = ask_claude(req)
            except Exception as e:  # noqa: BLE001
                return self.json_reply(502, {"error": {"message": f"Claude Code: {e}", "type": "upstream_error"}})
            msg = {"role": "assistant", "content": content or (None if calls else "")}
            if calls:
                msg["tool_calls"] = calls
            return self.json_reply(200, {"id": cid, "object": "chat.completion", "created": created, "model": model,
                                         "choices": [{"index": 0, "message": msg, "finish_reason": "tool_calls" if calls else "stop"}],
                                         "usage": usage})
        # Streaming: headers now, keep-alives while Claude thinks, then the answer in chunks.
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.send_header("Connection", "close")
        self.end_headers()
        self.close_connection = True
        box, done = {}, threading.Event()

        def work():
            try:
                box["r"] = ask_claude(req)
            except Exception as e:  # noqa: BLE001
                box["e"] = e
            done.set()
        threading.Thread(target=work, daemon=True).start()
        try:
            while not done.wait(8):
                self.wfile.write(b": thinking\n\n")
                self.wfile.flush()

            def chunk(delta, finish=None, model="opus", usage=None):
                c = {"id": cid, "object": "chat.completion.chunk", "created": created, "model": model,
                     "choices": [{"index": 0, "delta": delta, "finish_reason": finish}]}
                if usage is not None:
                    c["usage"] = usage
                self.wfile.write(b"data: " + json.dumps(c).encode() + b"\n\n")

            if "e" in box:
                self.wfile.write(b"data: " + json.dumps({"error": {"message": f"Claude Code: {box['e']}", "type": "upstream_error"}}).encode() + b"\n\n")
            else:
                model, content, calls, usage = box["r"]
                chunk({"role": "assistant", "content": ""}, model=model)
                if content:
                    chunk({"content": content}, model=model)
                if calls:
                    chunk({"tool_calls": [dict(c, index=i) for i, c in enumerate(calls)]}, model=model)
                chunk({}, "tool_calls" if calls else "stop", model=model)
                if (req.get("stream_options") or {}).get("include_usage"):
                    c = {"id": cid, "object": "chat.completion.chunk", "created": created, "model": model, "choices": [], "usage": usage}
                    self.wfile.write(b"data: " + json.dumps(c).encode() + b"\n\n")
            self.wfile.write(b"data: [DONE]\n\n")
            self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            log("client went away")


if __name__ == "__main__":
    log(f"listening on 127.0.0.1:{PORT} with {CLAUDE}")
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
