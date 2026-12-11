"""Keeps the voice pipeline alive: runs listen.py, backlog_loop.py, agents.py and bleachers.py and restarts any one within seconds when it
exits (a crash, or Windows killing it for memory, as happened on Dec 9 at 04:44). One supervisor at a time (lock
file); start it detached with pythonw so it outlives the Claude session that launched it. It does not survive a
reboot or logoff: that needs the logon task, which still waits for the designer's OK.
"""
import msvcrt
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).parent
sys.path.insert(0, str(HERE))
import common as C

CHILDREN = ["listen.py", "backlog_loop.py", "agents.py", "bleachers.py"]   # bleachers: idle until `test bleachers` is on and a key exists
RESTART_DELAY_S = 5.0
PY = Path(sys.executable).with_name("python.exe")   # children get a real console-less python, not pythonw quirks


def main():
    lock = open(C.DATA_ROOT / "supervisor.lock", "w")
    try:
        msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
    except OSError:
        return   # another supervisor already runs
    C.below_normal()
    C.log("supervise: start")
    procs = {}
    while True:
        for name in CHILDREN:
            p = procs.get(name)
            if p is not None and p.poll() is None:
                continue
            if p is not None:
                C.log(f"supervise: {name} exited ({p.returncode}), restarting")
                time.sleep(RESTART_DELAY_S)
            out = open(C.DATA_ROOT / (Path(name).stem + "_stdout.log"), "a", encoding="utf-8")
            procs[name] = subprocess.Popen([str(PY), str(HERE / name)], cwd=str(C.DATA_ROOT), stdout=out,
                                           stderr=subprocess.STDOUT, creationflags=0x08000000 | 0x00004000)
        time.sleep(2.0)


if __name__ == "__main__":
    main()
