
Opens the default mic only while his game writes a fresh voice beacon with the `voice_live` switch on, so the mic is
never captured outside a play session and `switch voice_live off save` in the console stops it. Each spoken sentence
is cut by a simple level gate, transcribed by a small English Whisper model on two CPU threads at BelowNormal (the GPU
stays the game's), tagged with what was on screen, and stored in data/live/. Sentences are grouped into a batch in
outbox/ after a pause, where the Claude thread relays them to the coordinator within a minute or two.

The old push-to-talk tool (tools/voice_inbox) stays as it was; this one needs no key.
"""
import json
import os
import queue
import sys
import threading
import time

import numpy as np
import sounddevice as sd

sys.path.insert(0, str(__import__("pathlib").Path(__file__).parent))
import common as C
import frames as F

SR = 16000
FRAME_S = 0.03
# Speech gate: a frame is voiced when louder than this multiple of the noise floor (and an absolute floor), so
# room noise and his interface's hiss never open a segment on their own. The floor is a low percentile of recent
# frames, not a running average: an average crept up on his quieter words mid-sentence, and the gate cut every
# sentence off before its end (measured 2026-12-09: his floor sits near the 10th percentile, speech well above).
GATE_MULT = 1.8
GATE_MIN = 0.006
FLOOR_PCT = 15
FLOOR_WINDOW_S = 10.0
END_SILENCE_S = 1.6     # a thought ends after this much quiet; shorter pauses split his sentences mid-thought
PREROLL_S = 0.3         # audio kept from before the gate opened, so first syllables survive
MAX_SEG_S = 25.0        # long monologues are cut into pieces Whisper handles well
MIN_VOICED_S = 0.4      # shorter blips (a cough, a click) are dropped
BATCH_PAUSE_S = 8.0     # a batch ships after this much quiet ...
BATCH_MAX_S = 30.0      # ... or once its oldest line is this old; he talks to the coordinator through this, so short
MODEL = "small.en"
RESTART_GRACE_S = 60.0  # mic stays open this long after the game's beacon goes quiet (restart / scene load)

segq: "queue.Queue" = queue.Queue()


class Segmenter:
    def __init__(self):
        self.floor = 0.004
        self.hist = []
        self.nframes = 0
        self.buf = []
        self.pre = []
        self.voiced = 0.0
        self.quiet = 0.0
        self.t0 = 0.0
        self.active = False
        self.kept = 0

    def feed(self, frame: np.ndarray, t: float):
        rms = float(np.sqrt(np.mean(frame * frame)) + 1e-9)
        voiced = rms > max(GATE_MIN, self.floor * GATE_MULT)
        self.hist.append(rms)
        if len(self.hist) > int(FLOOR_WINDOW_S / FRAME_S):
            self.hist.pop(0)
        self.nframes += 1
        if self.nframes % 33 == 0:   # about once a second; a percentile every frame is wasted CPU
            self.floor = float(np.percentile(self.hist, FLOOR_PCT))
        if not self.active:
            self.pre.append(frame)
            if len(self.pre) > int(PREROLL_S / FRAME_S):
                self.pre.pop(0)
            if voiced:
                self.active = True
                self.buf = list(self.pre)
                self.t0 = t - PREROLL_S
                # What was on screen as he started speaking, grabbed off this audio thread (a grab takes ~0.1 s).
                threading.Thread(target=F.capture, args=(self.t0,), daemon=True).start()
                self.voiced = FRAME_S
                self.quiet = 0.0
            return
        self.buf.append(frame)
        if voiced:
            self.voiced += FRAME_S
            self.quiet = 0.0
        else:
            self.quiet += FRAME_S
        dur = len(self.buf) * FRAME_S
        if self.quiet >= END_SILENCE_S or dur >= MAX_SEG_S:
            self.flush(t)

    def flush(self, t: float):
        if self.active and self.voiced >= MIN_VOICED_S:
            self.kept += 1
            # Spooled to disk before transcription: on Dec 9 an out-of-memory kill of the transcriber lost ~16 min of
            # his speech that only lived in this queue. A restart transcribes whatever is left in the spool.
            p = C.SPOOL / f"{self.t0:.2f}_{t:.2f}.npy"
            np.save(p, np.concatenate(self.buf))
            segq.put(p)
        self.active = False
        self.buf = []
        self.pre = []


def transcriber():
    """Any failure that escapes kills the whole process, so the supervisor restarts it. A transcriber that died alone
    (Dec 9, mkl_malloc under memory pressure) left the mic open and the dot lit while nothing was transcribed."""
    try:
        _transcriber()
    except BaseException as e:
        C.log(f"listen: transcriber died {e!r}; exiting for the supervisor to restart")
        C.write_status(listening=False, ok=False)
        os._exit(3)


def _transcriber():
    from faster_whisper import WhisperModel
    # Loaded up front so his first sentence of a session captions in seconds, not after a model load.
    started = time.time()
    model = WhisperModel(MODEL, device="cpu", compute_type="int8", cpu_threads=2)
    # Left over from a crash: transcribe it first. Only files cut before this run started: a sentence he spoke during
    # the model load is already queued by the segmenter, and queueing it twice crashed the second load (Dec 9 20:00).
    for p in sorted(C.SPOOL.glob("*.npy")):
        if float(p.stem.split("_")[1]) < started - 1.0:
            segq.put(p)
    pending = []
    last_line_t = 0.0
    while True:
        try:
            p = segq.get(timeout=2.0)
        except queue.Empty:
            now = time.time()
            if pending and (now - last_line_t > BATCH_PAUSE_S or now - pending[0]["t0"] > BATCH_MAX_S):
                ship(pending)
                pending = []
            continue
        t0, t1 = (float(x) for x in p.stem.split("_"))
        audio = np.load(p)
        for attempt in range(3):
            try:
                segs, _ = model.transcribe(audio, language="en", beam_size=1, vad_filter=False,
                                           condition_on_previous_text=False)
                text = " ".join(s.text.strip() for s in segs).strip()
                break
            except RuntimeError as e:   # memory pressure: wait for it to pass, then give up to the supervisor
                C.log(f"listen: transcribe failed ({e!r}), retry {attempt + 1}")
                time.sleep(10)
        else:
            raise RuntimeError("transcribe kept failing; spool kept for the restart")
        p.unlink(missing_ok=True)
        if text.lower() in C.HALLUCINATIONS or not any(ch.isalpha() for ch in text):   # ". . ." on breath/noise
            continue
        rec = {"t0": round(t0, 2), "t1": round(t1, 2), "local": time.strftime("%H:%M:%S", time.localtime(t0)),
               "text": text, "ctx": C.context_at(t0)}
        frame = F.FRAMES / f"{t0:.2f}.jpg"
        if frame.exists():
            rec["frame"] = str(frame)
        with open(C.LIVE_DIR / time.strftime("%Y-%m-%d.jsonl", time.localtime(t0)), "a", encoding="utf-8") as f:
            f.write(json.dumps(rec, ensure_ascii=False) + "\n")
        pending.append(rec)
        last_line_t = time.time()
        C.write_status(last={"t": time.time(), "text": text})


def ship(lines):
    name = "live_" + time.strftime("%Y%m%d_%H%M%S", time.localtime(lines[0]["t0"]))
    C.write_outbox(name, {"source": "live mic", "lines": lines})
    C.log(f"listen: shipped {len(lines)} lines -> {name}")


def main():
    C.below_normal()
    C.log("listen: start")
    threading.Thread(target=transcriber, daemon=True).start()
    seg = Segmenter()
    stream = None
    q: "queue.Queue" = queue.Queue()

    def cb(indata, frames, time_info, status):
        q.put((indata[:, 0].copy(), time.time()))

    last_live = 0.0
    while True:
        mode = C.beacon_mode()
        if mode == "live":
            last_live = time.time()
        # The mic stays open through a stale gap shorter than RESTART_GRACE_S: he restarts the game to see a change
        # and keeps talking through the reload, and closing on the first stale read lost that speech. The switch
        # turned off ("off") still closes it at once.
        live = mode == "live" or (mode == "stale" and time.time() - last_live < RESTART_GRACE_S)
        if live and stream is None:
            stream = sd.InputStream(samplerate=SR, channels=1, dtype="float32", blocksize=int(SR * FRAME_S),
                                    callback=cb)
            stream.start()
            C.log("listen: mic open (game running, voice_live on)")
        elif not live and stream is not None:
            stream.stop()
            stream.close()
            stream = None
            seg.flush(time.time())
            C.log(f"listen: mic closed, {seg.kept} sentences, noise floor {seg.floor:.4f}")
        C.write_status(listening=stream is not None)
        deadline = time.time() + 2.0
        while time.time() < deadline:
            try:
                frame, t = q.get(timeout=0.5)
            except queue.Empty:
                if stream is None:
                    time.sleep(0.5)
                continue
            seg.feed(frame, t)


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        C.log(f"listen: crashed {e!r}")
        raise
