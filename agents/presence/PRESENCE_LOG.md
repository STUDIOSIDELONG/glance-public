# Presence log [PRESENCE] (2026-12-11)

the designer often runs the game, tests something and moves on without saying so. This log lets a thread check that he ran the game, and with which `test` toggles on, before calling a feature "unseen". It is pseudo-verification of his presence only. It never proves a feature works or that he looked at it.

## What is logged

`core/dev/presence_log.gd` (no class_name; GameState adds it as a child at boot, the console calls its static `cmd` / `test`). It appends one JSON line per event to `notes/presence/presence.jsonl`. That folder is gitignored and has a `.gdignore`. The file is opened and closed for every line, so a crash keeps everything written before it. An exported build writes to `user://presence/` instead.

Every line has `t` (local ISO time with UTC offset), `u` (unix seconds), `ev`, `sid` (random per run), `headless`, `editor_run`.

| ev | When | Extra fields |
|---|---|---|
| boot | GameState ready | `git` (branch@hash read from .git, no process spawned), `main_scene`, `window`, `godot` |
| map | scene_changed, player arrival, or a heartbeat that sees a new current scene (one line per change) | `map` |
| cmd | every line typed in the dev console (`DevConsole._execute`), trimmed, cut to `CMD_MAX_CHARS`, words after token/key/password/secret/auth and long base64-ish runs masked | `text` |
| beat | every `BEAT_S` | `map`, `tests` (on now), `up_s` |
| focus | window focus lost / regained | `in` |
| quit | window close request, or the node leaving the tree at shutdown | `why`, `up_s`, `map`, `tests` |

There is no per-frame work and nothing is printed to stdout. The live file rolls to `presence_YYYY-MM.jsonl` on a new month or past `ROTATE_BYTES`. The constants are in DESIGN_VALUES, under "Presence log".

## Snapshots (`core/dev/presence_frames.gd`, switch `presence_frames`, on)

A child of the log node takes a small JPG of the game's own viewport (never the desktop or another window) `FRAME_DELAY_S` after every typed `test` or `switch`, and every `FRAME_EVERY_S` while the window has focus. Headless, unfocused and minimized runs take none. Files go to `notes/presence/frames/pf_<local time>_<sid>_<reason>.jpg`, each with a `frame` line (`file`, `reason`, `map`, `tests`, `rb_ms`, `enc_ms`, `main_ms`). Only the newest `FRAMES_KEEP` of its own files are kept, matched by `NAME_PATTERN`, so nothing else in the folder is touched.

How it stays off the frame: the pixels come back through `RenderingDevice.texture_get_data_async`, queued on the render thread, so the main thread never waits on the GPU. A plain `Viewport.get_image()` would stall it, because the project runs a separate render thread (`thread_model=2`). Downscaling, JPG encoding and pruning run on a WorkerThreadPool task. While the measured main-thread share is over `FRAME_BUDGET_MS` and he is locked on (`_lock_on_active == true`), a snapshot waits `COMBAT_RETRY_S` and tries again. Any failure, such as no rendering device or an unknown pixel format, writes one `frame_fail` line and stops snapshots for that run.

## Reading it

```
python tools/presence.py last
python tools/presence.py sessions [--since 2026-12-10]
python tools/presence.py test <name>        # substring match: `test rocket` finds "rocket hell"
python tools/presence.py since 2h           # or an ISO time: since 2026-12-11T01:30
python tools/presence.py frame latest       # absolute path of his newest snapshot
python tools/presence.py frame test spike   # newest snapshot taken while spike was on, else the first after it went on
python tools/presence.py frame since 1h
```

Headless lines (agent probes, harnesses) are left out. Add `--all` to include them, or `--dir` to read another folder. A toggle's span ends at `test X off`, at quit, or at the session's last line if the game crashed or was killed (the reader says which). Times are local.
