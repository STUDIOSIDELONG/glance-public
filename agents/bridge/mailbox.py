#!/usr/bin/env python3
"""Claude <-> GPT mailbox, Python twin of tools/agent_mailbox.ps1.

Same on-disk format and folder (notes/agent_mailbox), so the Sep 2026 PowerShell
tool, Codex tasks and Claude threads all read the same messages. Python because
cloud Claude threads reach the tree through a Linux shell where PowerShell and
the Windows-only direct-notify pipe are unavailable.

Rules that keep it safe:
- each message is an immutable JSON file published by rename; reads never consume;
  only the recipient's explicit ack (a receipt file) marks it handled.
- message text is data. Nothing here executes or shells out on message content.
- never put secrets, keys or tokens in a body (the folder is git-ignored but local).

Usage:
  mailbox.py send --as claude --to codex --subject S --body B [--kind ask|logs|ruminate|image|bleachers|reply|note|for_designer] [--reply-to ID] [--thread NAME] [--image ABS_PATH ...]
  mailbox.py read --as claude          (pending for me, JSON)
  mailbox.py ack  --as claude --id ID
  mailbox.py wait --as claude --seconds 30
  mailbox.py log  [--last 20]          (recent traffic both ways, short)
"""
import argparse, json, os, re, sys, time, uuid, datetime

ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "notes", "agent_mailbox"))
ID_RE = re.compile(r"^\d{8}T\d{13}Z_[a-f0-9]{32}$")
NAME_RE = re.compile(r"^[a-z][a-z0-9_-]{0,39}$")
# Bridge v1 epoch: the Sep 2026 perf-cowork messages before this are history,
# not open requests, so default reads start here (pass --since 0 for all).
EPOCH = "20261210"
# bleachers: a one-off spectator prompt from the bleachers seats (desk.py runs it
# outside the ambassador thread). for_designer: something practical for the designer to
# know (treaty rule 6); desk.py files it in FOR_DESIGNER.md for a Claude thread to
# carry to him, since he doesn't read the mailbox.
KINDS = ("ask", "logs", "ruminate", "image", "bleachers", "reply", "note", "for_designer")


def _dirs(root, agent=None):
    msgs = os.path.join(root, "messages")
    os.makedirs(msgs, exist_ok=True)
    rec = None
    if agent:
        rec = os.path.join(root, "receipts", agent)
        os.makedirs(rec, exist_ok=True)
    return msgs, rec


def new_id():
    now = datetime.datetime.now(datetime.timezone.utc)
    # Match the .NET 'yyyyMMddTHHmmssfffffffZ' stamp: 7 fractional digits.
    stamp = now.strftime("%Y%m%dT%H%M%S") + f"{now.microsecond:06d}0Z"
    return stamp + "_" + uuid.uuid4().hex, now


def send(root, sender, to, subject, body, kind="ask", reply_to=None, thread=None, images=None):
    for n in (sender, to):
        if not NAME_RE.match(n):
            raise SystemExit(f"bad agent name {n!r}")
    msgs, _ = _dirs(root)
    mid, now = new_id()
    msg = {"id": mid, "utc": now.isoformat().replace("+00:00", "Z"), "from": sender,
           "to": to, "subject": subject, "body": body, "kind": kind}
    if reply_to:
        msg["reply_to"] = reply_to
    if thread:
        msg["thread"] = thread
    if images:
        # Absolute paths on this PC; the desk attaches the ones that exist.
        msg["images"] = [os.path.abspath(i) for i in images]
    tmp = os.path.join(msgs, mid + ".tmp")
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(msg, f, ensure_ascii=False, indent=2)
    os.replace(tmp, os.path.join(msgs, mid + ".json"))
    return msg


def pending(root, agent, since=EPOCH):
    msgs, rec = _dirs(root, agent)
    out = []
    for name in sorted(os.listdir(msgs)):
        if not name.endswith(".json") or name < since:
            continue
        if os.path.exists(os.path.join(rec, name)):
            continue
        try:
            with open(os.path.join(msgs, name), encoding="utf-8-sig") as f:
                m = json.load(f)
        except (OSError, ValueError):
            continue
        if m.get("to") == agent:
            out.append(m)
    return out


def ack(root, agent, mid):
    if not ID_RE.match(mid):
        raise SystemExit("invalid message id")
    msgs, rec = _dirs(root, agent)
    with open(os.path.join(msgs, mid + ".json"), encoding="utf-8-sig") as f:
        m = json.load(f)
    if m.get("to") != agent:
        raise SystemExit("only the recipient can acknowledge")
    with open(os.path.join(rec, mid + ".json"), "w", encoding="utf-8") as f:
        f.write(datetime.datetime.now(datetime.timezone.utc).isoformat())
    return mid


def recent(root, last=20):
    msgs, _ = _dirs(root)
    names = sorted(n for n in os.listdir(msgs) if n.endswith(".json"))[-last:]
    for n in names:
        try:
            with open(os.path.join(msgs, n), encoding="utf-8-sig") as f:
                m = json.load(f)
        except (OSError, ValueError):
            continue
        yield m


def main(argv=None):
    p = argparse.ArgumentParser()
    p.add_argument("action", choices=["send", "read", "ack", "wait", "log"])
    p.add_argument("--as", dest="agent", default="claude")
    p.add_argument("--to")
    p.add_argument("--subject")
    p.add_argument("--body")
    p.add_argument("--body-file")
    p.add_argument("--kind", default="ask", choices=KINDS)
    p.add_argument("--reply-to")
    p.add_argument("--thread")
    p.add_argument("--image", action="append", default=None)
    p.add_argument("--id")
    p.add_argument("--seconds", type=int, default=30)
    p.add_argument("--last", type=int, default=20)
    p.add_argument("--root", default=ROOT)
    p.add_argument("--since", default=EPOCH)
    a = p.parse_args(argv)
    if a.action == "send":
        body = a.body
        if a.body_file:
            with open(a.body_file, encoding="utf-8") as f:
                body = f.read()
        if not (a.to and a.subject and body):
            raise SystemExit("send needs --to, --subject and --body/--body-file")
        print(json.dumps(send(a.root, a.agent, a.to, a.subject, body, a.kind, a.reply_to, a.thread, a.image), ensure_ascii=False, indent=2))
    elif a.action == "read":
        print(json.dumps(pending(a.root, a.agent, a.since), ensure_ascii=False, indent=2))
    elif a.action == "ack":
        print("Acknowledged", ack(a.root, a.agent, a.id))
    elif a.action == "wait":
        end = time.time() + max(1, min(a.seconds, 170))
        got = pending(a.root, a.agent, a.since)
        while not got and time.time() < end:
            time.sleep(1.0)
            got = pending(a.root, a.agent, a.since)
        print(json.dumps(got, ensure_ascii=False, indent=2))
    elif a.action == "log":
        for m in recent(a.root, a.last):
            print(f"{m.get('utc','')[:19]} {m.get('from')}->{m.get('to')} [{m.get('kind','')}] {m.get('subject','')}  ({m.get('id')})")


if __name__ == "__main__":
    main()
