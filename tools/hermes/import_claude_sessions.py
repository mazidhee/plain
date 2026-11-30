#!/usr/bin/env python3
"""Bring every Claude Code session (all repos, ~/.claude/projects) into Hermes as a chat, conversation
included, through Hermes' own importer (`hermes sessions import --from claude <file>`; Claude's files are
only read). A ledger remembers what came in, so running it again imports only new sessions and refreshes
ones that grew (the old Hermes copy is replaced, never duplicated).

  python3 import_claude_sessions.py            # import new and changed sessions
  python3 import_claude_sessions.py --dry-run  # list what it would do
"""
import json, os, re, subprocess, sys, time

ROOT = os.path.expanduser("~/.claude/projects")
LEDGER = os.path.expanduser("~/Library/Application Support/Plain/hermes/imported-sessions.json")
HERMES = os.path.expanduser("~/.local/bin/hermes")
# Throwaway working folders (scratchpads, temp dirs) aren't conversations worth keeping.
# Plain's own bot runs (Plain-Bots) are automation, not your chats.
SKIP = re.compile(r"(^-private-tmp-|^-tmp-|-scratchpad|^-var-folders-|-Plain-Bots$)")


def load():
    try:
        with open(LEDGER) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def save(ledger):
    os.makedirs(os.path.dirname(LEDGER), exist_ok=True)
    tmp = LEDGER + ".tmp"
    with open(tmp, "w") as f:
        json.dump(ledger, f, indent=1)
    os.replace(tmp, LEDGER)


def sessions():
    """Each session once: the same session copied into two project folders comes in as its fuller copy."""
    best = {}
    for p in all_sessions():
        k = os.path.basename(p)
        if k not in best or os.path.getsize(p) > os.path.getsize(best[k]):
            best[k] = p
    return sorted(best.values())


def all_sessions():
    for proj in sorted(os.listdir(ROOT)):
        d = os.path.join(ROOT, proj)
        if not os.path.isdir(d) or SKIP.search(proj):
            continue
        for name in os.listdir(d):
            if name.endswith(".jsonl"):
                p = os.path.join(d, name)
                if os.path.getsize(p) > 2000:   # empty or aborted sessions
                    yield p


def title_of(path):
    """The name Claude Code shows: the user's own (/rename) if set, else its latest generated title."""
    custom = ai = None
    with open(path, errors="replace") as f:
        for line in f:
            if '"custom-title"' not in line and '"ai-title"' not in line:
                continue
            try:
                d = json.loads(line)
            except ValueError:
                continue
            if d.get("type") == "custom-title" and d.get("customTitle"):
                custom = d["customTitle"]
            elif d.get("type") == "ai-title" and d.get("aiTitle"):
                ai = d["aiTitle"]
    return (custom or ai or "").strip()[:100]


def name(sid, path, ledger_rec):
    """Gives the Hermes chat that name (once, and again when it changes in Claude Code)."""
    t = title_of(path)
    if t and ledger_rec.get("title") != t:
        r = run(["sessions", "rename", sid, t], timeout=60)
        if r.returncode == 0:
            ledger_rec["title"] = t


def run(args, timeout=600):
    return subprocess.run([HERMES] + args, capture_output=True, text=True, timeout=timeout)


def main():
    dry = "--dry-run" in sys.argv
    ledger = load()
    new = changed = failed = 0
    for path in sessions():
        st = os.stat(path)
        rec = ledger.get(path)
        if rec and rec.get("size") == st.st_size:
            if not dry and rec.get("id"):
                before = rec.get("title")
                name(rec["id"], path, rec)
                if rec.get("title") != before:
                    save(ledger)
                    print("named", rec["id"], rec["title"])
            continue
        # Still being written (a session open right now): wait for it to settle.
        if time.time() - st.st_mtime < 120:
            continue
        what = "refresh" if rec else "import"
        if dry:
            print(what, path)
            continue
        r = run(["sessions", "import", "--from", "claude", path])
        m = re.search(r"Imported Claude Code session as (\S+)", r.stdout)
        if not m:
            failed += 1
            print("failed:", path, (r.stderr or r.stdout).strip()[-200:], file=sys.stderr)
            continue
        if rec and rec.get("id"):
            run(["sessions", "delete", rec["id"], "--yes"], timeout=120)
            changed += 1
        else:
            new += 1
        ledger[path] = {"id": m.group(1), "size": st.st_size, "at": int(time.time())}
        name(m.group(1), path, ledger[path])
        save(ledger)
        print(what, m.group(1), os.path.basename(os.path.dirname(path)))
    print(f"done: {new} imported, {changed} refreshed, {failed} failed, {len(ledger)} in Hermes")


if __name__ == "__main__":
    main()
