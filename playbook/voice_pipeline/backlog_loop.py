"""Runs backlog.py every 10 minutes in its own process (each run gates itself on him being away). Stand-in for the
"GLANCE voice backlog" scheduled task until he allows that task; same behaviour, but it stops with the session."""
import subprocess
import sys
import time
from pathlib import Path

HERE = Path(__file__).parent
while True:
    subprocess.run([sys.executable, str(HERE / "backlog.py")], creationflags=0x00004000)   # BELOW_NORMAL
    time.sleep(600)
