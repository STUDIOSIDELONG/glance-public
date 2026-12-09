"""Blocks until the pipeline has an unsent batch in outbox/, prints its path(s), and exits. The Claude thread runs this
in the background so it wakes the moment a batch lands, relays it, moves it to outbox/sent/, and starts it again."""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import common as C

while True:
    ready = sorted(C.OUTBOX.glob("*.json"))
    if ready:
        time.sleep(2)   # let a batch that ships right behind it land in the same wake
        for p in sorted(C.OUTBOX.glob("*.json")):
            print(p)
        break
    time.sleep(5)
