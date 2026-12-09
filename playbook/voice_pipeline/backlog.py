run and only when he is away (no input for IDLE_NEEDED_S, no windowed Godot, the newest recording finished), so the
heavier model never competes with his game. If he comes back mid-file it stops and retries the file later.

Uses the mic-only audio track when the recording has one (OBS track 3 is set to mic only), else the mixed track.
Writes data/obs/<name>.json and an outbox batch for the Claude thread to digest.
"""
import json
import sys
import time
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).parent))
import common as C

IDLE_NEEDED_S = 600
DONE = C.OBS_DIR / "done.json"
EXTS = {".mp4", ".mkv", ".mov"}
MIN_AGE_S = 120          # a file still growing is being recorded
SINCE = "2026-12-03"     # older files in <local path> are downloads, not his playtests


def decode(path: Path):
    """16 kHz mono float32 of the mic-only track if there is one. OBS writes tracks in order: 1 is the mixed track,
    the next is track 3 (mic only) once that track is enabled."""
    import av
    with av.open(str(path)) as c:
        streams = list(c.streams.audio)
        st = streams[1] if len(streams) > 1 else streams[0]
        rs = av.AudioResampler(format="flt", layout="mono", rate=16000)
        chunks = []
        for pkt in c.demux(st):
            for fr in pkt.decode():
                for r in rs.resample(fr):
                    chunks.append(r.to_ndarray().reshape(-1))
        for r in rs.resample(None):
            chunks.append(r.to_ndarray().reshape(-1))
    return (np.concatenate(chunks) if chunks else np.zeros(0, np.float32)), len(streams) > 1


def start_time(path: Path) -> float:
    try:   # OBS default name "%CCYY-%MM-%DD %hh-%mm-%ss"
        return time.mktime(time.strptime(path.stem[:19], "%Y-%m-%d %H-%M-%S"))
    except ValueError:
        return path.stat().st_mtime


def load_model():
    from faster_whisper import WhisperModel
    try:
        import os
        import nvidia.cublas, nvidia.cudnn   # pip CUDA runtime, on PATH for ctranslate2
        for m in (nvidia.cublas, nvidia.cudnn):
            os.add_dll_directory(str(Path(list(m.__path__)[0]) / "bin"))
            os.environ["PATH"] = str(Path(list(m.__path__)[0]) / "bin") + os.pathsep + os.environ["PATH"]
        return WhisperModel("large-v3-turbo", device="cuda", compute_type="int8_float16"), "large-v3-turbo cuda"
    except Exception as e:
        C.log(f"backlog: cuda unavailable ({e!r}), cpu fallback")
        return WhisperModel("small.en", device="cpu", compute_type="int8", cpu_threads=4), "small.en cpu"


def away() -> bool:
    return C.idle_seconds() >= IDLE_NEEDED_S and not C.windowed_godot_running()


def main(force: bool = False):
    C.below_normal()
    done = json.loads(DONE.read_text()) if DONE.exists() else {}
    todo = [p for p in sorted(C.OBS_RECORDINGS.iterdir(), key=lambda p: p.stat().st_mtime)
            if p.suffix.lower() in EXTS and p.stem[:10] >= SINCE and p.name not in done
            and time.time() - p.stat().st_mtime > MIN_AGE_S]
    if not todo:
        return
    if not force and not away():
        return
    path = todo[0]
    C.log(f"backlog: {path.name}")
    audio, mic_only = decode(path)
    model, model_name = load_model()
    t_start = start_time(path)
    segs, info = model.transcribe(audio, language="en", vad_filter=True, beam_size=5,
                                  condition_on_previous_text=False)
    lines = []
    for s in segs:
        if not force and C.idle_seconds() < 30:
            C.log(f"backlog: he is back, stopping {path.name}; retry later")
            return
        text = s.text.strip()
        if text.lower() in C.HALLUCINATIONS:
            continue
        t = t_start + s.start
        lines.append({"t0": round(t, 2), "at": f"{int(s.start // 60)}:{int(s.start % 60):02d}",
                      "local": time.strftime("%H:%M:%S", time.localtime(t)), "text": text,
                      "ctx": C.context_at(t)})
    out = {"source": f"OBS recording {path.name}", "file": str(path), "mic_only_track": mic_only,
           "duration_s": round(len(audio) / 16000, 1), "model": model_name, "lines": lines}
    (C.OBS_DIR / (path.stem + ".json")).write_text(json.dumps(out, indent=1, ensure_ascii=False), encoding="utf-8")
    C.write_outbox("obs_" + path.stem.replace(" ", "_"), out)
    done[path.name] = time.strftime("%Y-%m-%d %H:%M:%S")
    DONE.write_text(json.dumps(done, indent=1))
    C.log(f"backlog: done {path.name}, {len(lines)} lines, {model_name}")


if __name__ == "__main__":
    try:
        main(force="--force" in sys.argv)
    except Exception as e:
        C.log(f"backlog: crashed {e!r}")
        raise
