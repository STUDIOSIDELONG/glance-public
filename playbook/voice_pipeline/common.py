"""Shared bits of the playtest voice pipeline (listen.py live mic, backlog.py OBS recordings).

Why this exists: the designer narrates while he plays. The pipeline turns that speech into text lined up with what was on
screen, so threads can act on his reactions without him writing anything. Everything it records or writes stays in
DATA_ROOT on his PC: recordings and transcripts are private and never go in the repo or the GitHub mirror.

The rule over all of it: never load the PC while he plays. Every process drops itself to BelowNormal, the live path
runs a small model on two CPU threads, and the heavy backlog pass runs only when he has been away for a while.
"""
import ctypes
import ctypes.wintypes as wt
import json
import os
import subprocess
import time
from pathlib import Path

DATA_ROOT = Path(os.environ.get("VOICE_DATA_ROOT", "voice_data"))
LIVE_DIR = DATA_ROOT / "data" / "live"
OBS_DIR = DATA_ROOT / "data" / "obs"
OUTBOX = DATA_ROOT / "outbox"
SENT = OUTBOX / "sent"
LOG = DATA_ROOT / "pipeline.log"
BEACON_DIR = Path(os.environ.get("APPDATA", "")) / "Godot" / "app_userdata" / "Glance" / "voice_beacon"
OBS_RECORDINGS = Path(os.environ.get("VOICE_RECORDINGS", "recordings"))   # OBS advanced-mode RecFilePath (obs-studio/basic/profiles/Untitled/basic.ini)
# Rolled-over lines like "Thank you." are Whisper's stock hallucinations on near-silence, not his words.
HALLUCINATIONS = {"", "you", "thank you.", "thanks for watching!", "thank you for watching.", ".", "bye.", "okay."}

SPOOL = DATA_ROOT / "data" / "spool"   # captured sentences waiting for transcription (survive a crash)
for d in (LIVE_DIR, OBS_DIR, SENT, SPOOL):
    d.mkdir(parents=True, exist_ok=True)
os.environ.setdefault("HF_HOME", str(DATA_ROOT / "hf"))


def log(msg: str) -> None:
    with open(LOG, "a", encoding="utf-8") as f:
        f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + msg + "\n")


def below_normal() -> None:
    k = ctypes.windll.kernel32
    # ctypes' default int restype truncates the -1 pseudo-handle to 32 bits on 64-bit Python, so without this the
    # call silently failed and self-started processes stayed Normal (only supervise's creation flags lowered them).
    k.GetCurrentProcess.restype = wt.HANDLE
    k.SetPriorityClass.argtypes = (wt.HANDLE, wt.DWORD)
    k.SetPriorityClass(k.GetCurrentProcess(), 0x4000)   # BELOW_NORMAL_PRIORITY_CLASS


class _LII(ctypes.Structure):
    _fields_ = [("cbSize", wt.UINT), ("dwTime", wt.DWORD)]


def idle_seconds() -> float:
    lii = _LII(ctypes.sizeof(_LII), 0)
    ctypes.windll.user32.GetLastInputInfo(ctypes.byref(lii))
    return (ctypes.windll.kernel32.GetTickCount() - lii.dwTime) / 1000.0


def windowed_godot_running() -> bool:
    """A Godot without --headless is his game or editor; headless stage runs by threads don't count."""
    try:
        out = subprocess.run(
            ["powershell", "-NoProfile", "-Command",
             "Get-CimInstance Win32_Process -Filter \"name like 'Godot%'\" | % { $_.CommandLine }"],
            capture_output=True, text=True, timeout=20, creationflags=0x08000000).stdout
    except Exception:
        return True   # unsure means assume he is playing
    return any(line.strip() and "--headless" not in line for line in out.splitlines())


# --- beacon -------------------------------------------------------------------------------------------------

def beacon_files():
    if not BEACON_DIR.exists():
        return []
    return sorted(BEACON_DIR.glob("beacon_*.jsonl"), key=lambda p: p.stat().st_mtime)


def beacon_mode(max_age: float = 4.0) -> str:
    """'live' while his game writes fresh beacon lines with voice_live on; 'off' when a fresh line says the switch is
    off; 'stale' when no fresh line (game closed, or mid restart / scene load, which also writes a closing line)."""
    files = beacon_files()
    if not files:
        return "stale"
    f = files[-1]
    if time.time() - f.stat().st_mtime > max_age:
        return "stale"
    try:
        with open(f, "rb") as fh:
            fh.seek(max(0, f.stat().st_size - 4096))
            last = json.loads(fh.read().decode("utf-8", "ignore").strip().splitlines()[-1])
    except Exception:
        return "stale"
    if last.get("live", False):
        return "live"
    return "off" if last.get("kind") == "state" else "stale"


def beacon_lines(t0: float, t1: float):
    out = []
    for f in beacon_files():
        if f.stat().st_mtime < t0 - 5:
            continue
        with open(f, encoding="utf-8", errors="ignore") as fh:
            for line in fh:
                try:
                    d = json.loads(line)
                except Exception:
                    continue
                if t0 <= d.get("t", 0) <= t1:
                    out.append(d)
    return out


def context_at(t: float, lookback: float = 60.0) -> dict:
    """What was on screen when he spoke at unix time t: the newest state line at or before t, and the console
    commands he ran in the lookback window (a test toggle he just flipped is usually what he is reacting to)."""
    lines = beacon_lines(t - lookback, t + 1.0)
    state = None
    for d in lines:
        if d.get("kind") == "state" and d.get("t", 0) <= t + 1.0 and "scene" in d:
            state = d
    cmds = [{"ago_s": round(t - d["t"], 1), "cmd": " ".join([d["cmd"]] + d.get("args", []))}
            for d in lines if d.get("kind") == "cmd"]
    ctx = {"cmds_last_60s": cmds}
    if state:
        for k in ("scene", "pos", "speed", "floor", "lock", "switches"):
            if k in state:
                ctx[k] = state[k]
    return ctx


_status = {"t": 0.0, "listening": False, "ok": True, "last": None}
_status_lock = __import__("threading").Lock()


def write_status(listening=None, last=None, ok=None) -> None:
    """Heartbeat for the in-game mic dot and caption (voice_caption.gd reads BEACON_DIR/listener.json). `ok` false
    or a stale heartbeat makes the game show the dot as dead."""
    with _status_lock:
        if listening is not None:
            _status["listening"] = listening
        if ok is not None:
            _status["ok"] = ok
        if last is not None:
            _status["last"] = last
        _status["t"] = time.time()
        if not BEACON_DIR.exists():
            return
        tmp = BEACON_DIR / "listener.json.tmp"
        try:
            tmp.write_text(json.dumps(_status, ensure_ascii=False), encoding="utf-8")
            tmp.replace(BEACON_DIR / "listener.json")
        except OSError:
            pass   # the game may be reading it this instant; the next heartbeat retries


def write_outbox(name: str, payload: dict) -> Path:
    tmp = OUTBOX / (name + ".tmp")
    tmp.write_text(json.dumps(payload, indent=1, ensure_ascii=False), encoding="utf-8")
    final = OUTBOX / (name + ".json")
    tmp.replace(final)
    return final
