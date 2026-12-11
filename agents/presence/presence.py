#!/usr/bin/env python3
"""Read the presence log (core/dev/presence_log.gd): when the designer ran the game, and with which `test` toggles on.

It shows presence, never that a feature works. Headless runs (agent probes, parse checks) are left out unless --all.

  python tools/presence.py last                      last real session: start, end, length, maps, toggles
  python tools/presence.py sessions [--since DATE]   one line per session
  python tools/presence.py test <name>               every span <name> was on (substring match on the toggle name)
  python tools/presence.py since <ISO time | 2h | 30m | 1d>   sessions and actions since then
  python tools/presence.py frame latest              his newest game-view snapshot (absolute path)
  python tools/presence.py frame test <name>         newest snapshot taken while <name> was on, else the first after it went on
  python tools/presence.py frame since <time>        every snapshot since then
Snapshots (core/dev/presence_frames.gd) are what his own game showed at his own camera: compare visuals against them,
not against a render from a guessed camera.
Options: --all (include headless runs), --dir <folder> (default: notes/presence beside this tools folder).
Stdlib only; runs on Windows and Linux.
"""
import argparse
import datetime as dt
import glob
import json
import os
import re
import sys

DEFAULT_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "notes", "presence")


def fmt(u):
    return dt.datetime.fromtimestamp(u).strftime("%Y-%m-%d %H:%M:%S")


def dur(s):
    s = int(round(s))
    h, rem = divmod(s, 3600)
    m, sec = divmod(rem, 60)
    return f"{h}h{m:02d}m" if h else (f"{m}m{sec:02d}s" if m else f"{sec}s")


def short_map(path):
    return os.path.splitext(os.path.basename(path))[0] if path else "-"


def load(folder, include_headless):
    lines = []
    for path in sorted(glob.glob(os.path.join(folder, "presence*.jsonl"))):
        with open(path, encoding="utf-8", errors="replace") as f:
            for raw in f:
                raw = raw.strip()
                if not raw:
                    continue
                try:
                    e = json.loads(raw)
                except ValueError:
                    continue   # a line cut by a crash mid-write
                if "u" not in e or "sid" not in e:
                    continue
                if e.get("headless") and not include_headless:
                    continue
                lines.append(e)
    lines.sort(key=lambda e: e["u"])
    sessions = {}
    for e in lines:
        sessions.setdefault(e["sid"], []).append(e)
    return [build(sid, evs) for sid, evs in sorted(sessions.items(), key=lambda kv: kv[1][0]["u"])]


def build(sid, evs):
    s = {"sid": sid, "start": evs[0]["u"], "end": evs[-1]["u"], "quit": None, "maps": [], "spans": [], "events": evs,
         "git": "", "headless": bool(evs[0].get("headless"))}
    open_spans = {}

    def open_span(name, u, m):
        if name not in open_spans:
            open_spans[name] = {"name": name, "start": u, "end": None, "maps": [m] if m else [], "closed_by": ""}

    def close_span(name, u, why):
        sp = open_spans.pop(name, None)
        if sp:
            sp["end"], sp["closed_by"] = u, why
            s["spans"].append(sp)

    cur_map = ""
    for e in evs:
        ev, u = e.get("ev"), e["u"]
        if ev == "boot":
            s["git"] = e.get("git", "")
        elif ev == "map":
            cur_map = e.get("map", "")
            if cur_map and (not s["maps"] or s["maps"][-1] != cur_map):
                s["maps"].append(cur_map)
            for sp in open_spans.values():
                if cur_map and cur_map not in sp["maps"]:
                    sp["maps"].append(cur_map)
        elif ev == "test":
            if e.get("on"):
                open_span(e.get("name", "?"), u, cur_map)
            else:
                close_span(e.get("name", "?"), u, "off")
        elif ev == "beat":
            # A toggle the beat lists with no "on" line before it was on before the log could see it.
            for name in e.get("tests", []):
                open_span(name, u, e.get("map") or cur_map)
        elif ev == "quit":
            s["quit"] = e
    end_why = "quit" if s["quit"] else "last line (no quit: crash, kill or still running)"
    for name in list(open_spans):
        close_span(name, s["end"], end_why)
    return s


def session_line(s):
    end = "quit" if s["quit"] else "no quit"
    maps = ", ".join(short_map(m) for m in s["maps"]) or "-"
    tests = sorted({sp["name"] for sp in s["spans"]})
    tag = " [headless]" if s["headless"] else ""
    return (f"{fmt(s['start'])} -> {fmt(s['end'])} ({dur(s['end'] - s['start'])}, {end}){tag}  maps: {maps}"
            f"  tests: {', '.join(tests) or '-'}  build: {s['git'] or '-'}")


def parse_since(text):
    m = re.fullmatch(r"(\d+(?:\.\d+)?)\s*([smhd])", text.strip().lower())
    if m:
        mult = {"s": 1, "m": 60, "h": 3600, "d": 86400}[m.group(2)]
        return dt.datetime.now().timestamp() - float(m.group(1)) * mult
    t = dt.datetime.fromisoformat(text.strip().replace("Z", "+00:00"))
    return t.timestamp()   # a naive time is read as local, like the log's own


def cmd_last(sessions, _a):
    if not sessions:
        print("no sessions in the log")
        return
    s = sessions[-1]
    print(session_line(s))
    for sp in s["spans"]:
        print(f"  test {sp['name']}: {fmt(sp['start'])} -> {fmt(sp['end'])} ({dur(sp['end'] - sp['start'])})")
    cmds = [e.get("text", "") for e in s["events"] if e.get("ev") == "cmd"]
    if cmds:
        print(f"  {len(cmds)} commands, last: {cmds[-1]}")


def cmd_sessions(sessions, a):
    since = parse_since(a.since) if a.since else None
    shown = [s for s in sessions if since is None or s["end"] >= since]
    for s in shown:
        print(session_line(s))
    if not shown:
        print("no sessions")


def cmd_test(sessions, a):
    want = " ".join(a.name).lower().replace(" ", "")
    hits = []
    for s in sessions:
        for sp in s["spans"]:
            if want in sp["name"].lower().replace(" ", ""):
                hits.append(sp)
    if not hits:
        typed = [(s, e) for s in sessions for e in s["events"]
                 if e.get("ev") == "cmd" and want in e.get("text", "").lower().replace(" ", "")]
        print(f"`test {' '.join(a.name)}` was never on in a logged session")
        for s, e in typed[-5:]:
            print(f"  but typed {fmt(e['u'])}: {e.get('text', '')}")
        return
    total = 0.0
    for sp in hits:
        total += sp["end"] - sp["start"]
        maps = ", ".join(short_map(m) for m in sp["maps"]) or "-"
        print(f"{sp['name']}: {fmt(sp['start'])} -> {fmt(sp['end'])} ({dur(sp['end'] - sp['start'])}, ended by {sp['closed_by']})"
              f"  maps: {maps}")
    print(f"{len(hits)} span(s), {dur(total)} on in all")


def cmd_since(sessions, a):
    since = parse_since(a.when)
    shown = [s for s in sessions if s["end"] >= since]
    if not shown:
        print(f"no session since {fmt(since)}")
        return
    print(f"{len(shown)} session(s) since {fmt(since)}")
    for s in shown:
        print(session_line(s))
        for e in s["events"]:
            if e["u"] < since or e.get("ev") not in ("cmd", "test", "map"):
                continue
            if e["ev"] == "cmd":
                what = e.get("text", "")
            elif e["ev"] == "test":
                what = f"test {e.get('name')} -> {'on' if e.get('on') else 'off'} ({e.get('src', '')})"
            else:
                what = f"map {short_map(e.get('map', ''))}"
            print(f"  {fmt(e['u'])}  {what}")


def frame_lines(sessions, folder):
    out = []
    for s in sessions:
        for e in s["events"]:
            if e.get("ev") == "frame" and e.get("file"):
                out.append(e)
    for e in out:
        e["_path"] = os.path.abspath(os.path.join(folder, e["file"]))
    return out


def frame_row(e):
    gone = "" if os.path.isfile(e["_path"]) else "  (pruned)"
    tests = ", ".join(e.get("tests", [])) or "-"
    return f"{fmt(e['u'])}  {e.get('reason', '')}  map: {short_map(e.get('map', ''))}  tests: {tests}  {e['_path']}{gone}"


def cmd_frame(sessions, a):
    frames = frame_lines(sessions, a.dir)
    if a.what == "latest":
        print(frame_row(frames[-1]) if frames else "no snapshots in the log")
        return
    if a.what == "since":
        since = parse_since(" ".join(a.arg))
        shown = [e for e in frames if e["u"] >= since]
        for e in shown:
            print(frame_row(e))
        if not shown:
            print(f"no snapshots since {fmt(since)}")
        return
    want = " ".join(a.arg).lower().replace(" ", "")
    match = lambda n: want in n.lower().replace(" ", "")
    during = [e for e in frames if any(match(n) for n in e.get("tests", []))]
    if during:
        print("taken while it was on:")
        print(frame_row(during[-1]))
        return
    ons = [sp["start"] for s in sessions for sp in s["spans"] if match(sp["name"])]
    after = [e for e in frames if ons and e["u"] >= max(ons)]
    if after:
        print("first snapshot after it last went on:")
        print(frame_row(after[0]))
    else:
        print(f"no snapshot of `test {' '.join(a.arg)}`")


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--all", action="store_true", help="include headless runs")
    p.add_argument("--dir", default=DEFAULT_DIR)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("last")
    sp = sub.add_parser("sessions")
    sp.add_argument("--since")
    tp = sub.add_parser("test")
    tp.add_argument("name", nargs="+")
    sn = sub.add_parser("since")
    sn.add_argument("when")
    fp = sub.add_parser("frame")
    fp.add_argument("what", choices=["latest", "test", "since"])
    fp.add_argument("arg", nargs="*")
    a = p.parse_args(argv)
    if not os.path.isdir(a.dir):
        print(f"no presence log at {a.dir} (the game writes it from its first run after 2026-12-11)")
        return 1
    sessions = load(a.dir, a.all)
    {"last": cmd_last, "sessions": cmd_sessions, "test": cmd_test, "since": cmd_since, "frame": cmd_frame}[a.cmd](sessions, a)
    return 0


if __name__ == "__main__":
    sys.exit(main())
