#!/usr/bin/env python3
"""Search either side's local history by keywords: the request-scoped "show me
your relevant logs" half of the Claude<->GPT treaty.

  logs.py codex  <words...> [--top 8] [--since 2026-11-01]
  logs.py claude <words...> [--top 8]

codex  = local Codex app history (~/.codex state_5 + thread_history_1 sqlite).
claude = local Claude Code transcripts (~/.claude/projects/*GLANCE-DEV*/*.jsonl).

Read-only: sqlite is opened immutable so a running Codex app is never locked or
written. Only user/assistant message text is searched and printed, never tool
output, and anything shaped like a key/token is masked, because excerpts end up
in mailbox replies and other agents' context.
Gaps (say so in answers): Codex threads that live only in ChatGPT's cloud are
not on disk here; cloud Claude project threads are not on disk either. For
those, ask the other side through the mailbox instead.
"""
import argparse, glob, json, os, re, sqlite3, sys, datetime

SECRET = re.compile(r"(sk-[A-Za-z0-9_\-]{12,}|AIza[0-9A-Za-z_\-]{20,}|ghp_[A-Za-z0-9]{20,}|eyJ[A-Za-z0-9_\-]{20,}\.[A-Za-z0-9_\-]{10,}|(?i:api[_-]?key|token|secret|password)\s*[:=]\s*\S+)")


def mask(t):
    return SECRET.sub("[masked]", t)


def home_candidates(sub):
    # Windows home, or the Linux device shell where granted folders mount under ~/mnt.
    hs = [os.path.expanduser("~"), os.environ.get("USERPROFILE", ""), os.path.expanduser("~/mnt")]
    return [os.path.join(h, sub) for h in hs if h and os.path.isdir(os.path.join(h, sub))]


def score(text, words):
    low = text.lower()
    hits = [w for w in words if w in low]
    return len(set(hits)) * 10 + sum(low.count(w) for w in words), hits


def snippet(text, words, width=220):
    low = text.lower()
    pos = min([low.find(w) for w in words if w in low] or [0])
    a = max(0, pos - width // 3)
    return mask(text[a:a + width].replace("\n", " ").strip())


def ro(path):
    uri = "file:" + path.replace("\\", "/") + "?mode=ro&immutable=1"
    return sqlite3.connect(uri, uri=True)


def search_codex(words, top, since):
    roots = home_candidates(".codex")
    if not roots:
        sys.exit("no .codex folder visible from here")
    root = roots[0]
    st, hi = ro(os.path.join(root, "state_5.sqlite")), ro(os.path.join(root, "thread_history_1.sqlite"))
    meta = {}
    for tid, title, upd, cwd in st.execute("select id, coalesce(nullif(name,''), title), updated_at, cwd from threads where archived=0 or archived is null"):
        meta[tid] = (title or "", upd, cwd or "")
    since_ts = datetime.datetime.fromisoformat(since).timestamp() if since else 0
    best = {}
    like = " or ".join(["lower(item_json) like ?"] * len(words))
    q = f"select thread_id, item_type, item_json from thread_items where item_type in ('userMessage','agentMessage') and ({like})"
    for tid, typ, js in hi.execute(q, [f"%{w}%" for w in words]):
        m = meta.get(tid)
        if not m:
            continue
        upd = m[1] / 1000 if m[1] > 1e11 else m[1]
        if upd < since_ts:
            continue
        try:
            d = json.loads(js)
        except ValueError:
            continue
        text = d.get("text") or " ".join(c.get("text", "") for c in d.get("content", []) if isinstance(c, dict))
        s, hits = score(text + " " + m[0], words)
        b = best.setdefault(tid, {"score": 0, "n": 0, "snips": []})
        b["score"] += s
        b["n"] += 1
        if len(b["snips"]) < 3 and hits:
            b["snips"].append(("GPT" if typ == "agentMessage" else "the designer") + ": " + snippet(text, words))
    ranked = sorted(best.items(), key=lambda kv: kv[1]["score"], reverse=True)[:top]
    for tid, b in ranked:
        title, upd, cwd = meta[tid]
        upd = upd / 1000 if upd > 1e11 else upd
        day = datetime.datetime.utcfromtimestamp(upd).strftime("%Y-%m-%d")
        print(f"## {mask(title[:90]) or '(untitled)'}  [{day}] codex thread {tid}  ({b['n']} matching messages)")
        for s in b["snips"]:
            print("   - " + s)
    if not ranked:
        print("no matching local Codex threads (newer GPT work may live only in ChatGPT's cloud; ask GPT via the mailbox)")


def search_claude(words, top):
    files = []
    for r in home_candidates(".claude"):
        files += glob.glob(os.path.join(r, "projects", os.environ.get("BRIDGE_PROJECT_GLOB", "*"), "*.jsonl"))
    if not files:
        sys.exit("no local Claude Code transcripts visible from here (cloud project threads are not on this PC; ask via the mailbox)")
    res = []
    for fp in files:
        title, snips, tot, n = "", [], 0, 0
        with open(fp, encoding="utf-8", errors="replace") as f:
            for line in f:
                try:
                    d = json.loads(line)
                except ValueError:
                    continue
                if d.get("type") == "summary" and not title:
                    title = d.get("summary", "")
                msg = d.get("message") or {}
                role = msg.get("role")
                if role not in ("user", "assistant"):
                    continue
                c = msg.get("content")
                text = c if isinstance(c, str) else " ".join(x.get("text", "") for x in (c or []) if isinstance(x, dict) and x.get("type") == "text")
                if not text:
                    continue
                if not title and role == "user":
                    title = text[:80]
                s, hits = score(text, words)
                if hits:
                    tot += s; n += 1
                    if len(snips) < 3:
                        snips.append(("Claude" if role == "assistant" else "the designer") + ": " + snippet(text, words))
        if n:
            res.append((tot, fp, title, n, snips, os.path.getmtime(fp)))
    for tot, fp, title, n, snips, mt in sorted(res, reverse=True)[:top]:
        day = datetime.datetime.utcfromtimestamp(mt).strftime("%Y-%m-%d")
        print(f"## {mask(title[:90])}  [{day}] {os.path.basename(fp)}  ({n} matching messages)")
        for s in snips:
            print("   - " + s)
    if not res:
        print("no matching local Claude transcripts")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("side", choices=["codex", "claude"])
    p.add_argument("words", nargs="+")
    p.add_argument("--top", type=int, default=8)
    p.add_argument("--since")
    a = p.parse_args()
    words = [w.lower() for w in a.words]
    search_codex(words, a.top, a.since) if a.side == "codex" else search_claude(words, a.top)


if __name__ == "__main__":
    main()
