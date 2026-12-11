"""Agent-activity feed for `test crowdteam`: bleacher spectators stand for the agent threads working on GLANCE.

Threads can't be queried from a background process, so their states are derived from what they do to the live tree:
writes grouped by feature folder (features/sky -> "sky"). A write of a type live-reload applies (.gd, .gdshader,
.tres, .tscn) is a toast in his game, so it counts as "landed"; any other write is "working"; a folder quiet for a
few minutes goes "idle", then drops off. Output: DATA_ROOT/data/agents.json, replaced atomically (tmp + rename).

Load: the tree is never scanned. One thread blocks in ReadDirectoryChangesW and Windows wakes it only on writes;
the main loop does a few dict updates every few seconds.
"""
import ctypes
import ctypes.wintypes as wt
import json
import msvcrt
import os
import threading
import time
from pathlib import Path

import sys
sys.path.insert(0, str(Path(__file__).parent))
import common as C

TREE = Path(r"<home>")
OUT = C.DATA_ROOT / "data" / "agents.json"
# Folders that are scratch, caches or tooling output, not work landing in his game.
IGNORE_TOP = {".git", ".godot", "tmp", "tmp_capture", "tmp_layouts", "logs", "_coord_scratch", "_quarantine",
              "_recovery", "LIVE_SYNC", "%LOCALAPPDATA%", "markedtmp", "pan_capture", "perf", "perf_review",
              "bug_alerts", "buildarchive", "external_testenv", "imports"}
IGNORE_SUFFIX = (".tmp", "~", ".lock", ".hold", ".log", ".npy", ".pkl", ".pyc")
# Folders whose children are the features (features/sky); elsewhere the top folder is the group.
FEATURE_PARENTS = {"features", "enemies", "core", "maps", "scenes", "tools", "ui", "scripts"}
RELOADABLE = (".gd", ".gdshader", ".gdshaderinc", ".tres", ".tscn")
LANDED_S = 60.0       # how long a live-reload write shows as "landed"
WORKING_S = 180.0     # writes within this window count as working
DROP_S = 3600.0       # idle groups leave the list after this
MAX_AGENTS = 8
TICK_S = 3.0
HEARTBEAT_S = 30.0    # rewrite at least this often so "updated" shows the feed is alive

k32 = ctypes.WinDLL("kernel32", use_last_error=True)
k32.CreateFileW.argtypes = [wt.LPCWSTR, wt.DWORD, wt.DWORD, ctypes.c_void_p, wt.DWORD, wt.DWORD, wt.HANDLE]
k32.CreateFileW.restype = wt.HANDLE
k32.ReadDirectoryChangesW.argtypes = [wt.HANDLE, ctypes.c_void_p, wt.DWORD, wt.BOOL, wt.DWORD,
                                      ctypes.POINTER(wt.DWORD), ctypes.c_void_p, ctypes.c_void_p]
k32.ReadDirectoryChangesW.restype = wt.BOOL

FILE_LIST_DIRECTORY = 0x0001
SHARE_ALL = 0x7
OPEN_EXISTING = 3
FILE_FLAG_BACKUP_SEMANTICS = 0x02000000
NOTIFY = 0x1 | 0x8 | 0x10   # file name (create/rename), size, last write

_lock = threading.Lock()
_groups = {}   # id -> {"name", "last_write", "last_landed"}


def _group_of(rel: str):
    parts = rel.replace("\\", "/").split("/")
    if len(parts) < 2 or parts[0] in IGNORE_TOP or parts[0].startswith("."):
        return None
    if any(p.startswith(".") for p in parts[:-1]):
        return None
    # Windows also reports the folder itself when a file inside it changes ("tools/playtest_voice"), so a bare
    # child name with no extension is the feature folder, not a loose file in the parent.
    if parts[0] in FEATURE_PARENTS and (len(parts) > 2 or "." not in parts[1]):
        return parts[0] + "/" + parts[1], parts[1]
    return parts[0], parts[0]


def _note(rel: str) -> None:
    low = rel.lower()
    if low.endswith(IGNORE_SUFFIX):
        return
    g = _group_of(rel)
    if g is None:
        return
    gid, name = g
    now = time.time()
    with _lock:
        e = _groups.setdefault(gid, {"name": name.replace("_", " ")[:24], "last_write": 0.0, "last_landed": 0.0,
                                     "first_active": now})
        if now - e["last_write"] > WORKING_S:
            e["first_active"] = now
        e["last_write"] = now
        if low.endswith(RELOADABLE):
            e["last_landed"] = now


def _watch() -> None:
    h = k32.CreateFileW(str(TREE), FILE_LIST_DIRECTORY, SHARE_ALL, None, OPEN_EXISTING,
                        FILE_FLAG_BACKUP_SEMANTICS, None)
    if h in (None, wt.HANDLE(-1).value):
        C.log(f"agents: cannot open tree ({ctypes.get_last_error()})")
        os._exit(3)
    buf = ctypes.create_string_buffer(64 * 1024)
    got = wt.DWORD()
    while True:
        if not k32.ReadDirectoryChangesW(h, buf, len(buf), True, NOTIFY, ctypes.byref(got), None, None):
            C.log(f"agents: watch failed ({ctypes.get_last_error()})")
            os._exit(3)
        n = got.value
        if n == 0:
            continue   # buffer overflowed: a burst was missed, the next write will catch the group up
        off = 0
        while True:
            next_off, _action, name_len = ctypes.cast(ctypes.byref(buf, off),
                                                      ctypes.POINTER(wt.DWORD * 3)).contents
            name = ctypes.wstring_at(ctypes.addressof(buf) + off + 12, name_len // 2)
            _note(name)
            if next_off == 0:
                break
            off += next_off


def _snapshot(now: float) -> list:
    out = []
    with _lock:
        for gid in list(_groups):
            e = _groups[gid]
            age = now - e["last_write"]
            if age > DROP_S:
                del _groups[gid]
                continue
            if now - e["last_landed"] < LANDED_S:
                state, since = "landed", e["last_landed"]
            elif age < WORKING_S:
                state, since = "working", e["first_active"]
            else:
                state, since = "idle", e["last_write"]
            out.append({"id": gid, "name": e["name"], "state": state, "since": int(since),
                        "_last": e["last_write"]})
    out.sort(key=lambda a: a["_last"], reverse=True)
    for a in out:
        del a["_last"]
    return out[:MAX_AGENTS]


def _write(agents: list, now: float) -> None:
    tmp = OUT.with_suffix(".json.tmp")
    tmp.write_text(json.dumps({"updated": int(now), "agents": agents}), encoding="utf-8")
    os.replace(tmp, OUT)


def main() -> None:
    lock = open(C.DATA_ROOT / "agents.lock", "w")
    try:
        msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
    except OSError:
        return   # another copy already runs
    C.below_normal()
    C.log("agents: start")
    threading.Thread(target=_watch, daemon=True).start()
    last, last_t = None, 0.0
    while True:
        now = time.time()
        agents = _snapshot(now)
        if agents != last or now - last_t >= HEARTBEAT_S:
            _write(agents, now)
            last, last_t = agents, now
        time.sleep(TICK_S)


if __name__ == "__main__":
    main()
