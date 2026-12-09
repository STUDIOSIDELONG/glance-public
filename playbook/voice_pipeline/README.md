# Playtest voice (tools/playtest_voice)

Turns what the designer says while playing into text lined up with what was on screen, so threads can act on his
reactions without him writing anything. Built 2026-12-09.

**Private:** every recording, transcript and digest lives in `<local path>` on his PC. Nothing from there goes in
this repo or the GitHub mirror. Only this code is in the tree.

## Pieces

| Piece | What it does | Load |
|---|---|---|
| `voice_beacon.gd` + `voice_beacon_node.gd` (switch `voice_live`, on) | In his game: one JSON state line a second (scene, position, speed, lock target, switches flipped from default) plus every console command, to `user://voice_beacon/` | one small file write a second |
| `voice_caption.gd` (switch `voice_caption`, on) | In his game, bottom-left: a red "mic" dot while the listener has the mic open, and the last transcribed line as a faint caption that fades after ~5 s. Reads `user://voice_beacon/listener.json`, the listener's heartbeat | polls a tiny file twice a second |
| `listen.py` | Opens the default mic only while a fresh beacon says `live`; cuts sentences by level, transcribes with `small.en` on 2 CPU threads at BelowNormal, tags each with the beacon context, writes `<local path>`, and ships batches to `<local path>` after a 20 s pause | small, CPU only, GPU untouched |
| `backlog.py` / `backlog_loop.py` | OBS recordings on `<local path>`: one file per run, only when he has been away 10 min and no windowed Godot runs; `large-v3-turbo` on the GPU (CPU `small.en` fallback); stops if he comes back | heavy, idle only |
| `supervise.py` | Runs `listen.py` and `backlog_loop.py`, restarts either ~5 s after it exits; one copy (lock file). Start detached: `pythonw supervise.py` from `<local path>` | none |
| `wait_outbox.py` | Blocks until a batch lands; the Claude thread runs it in the background to relay batches | none |
| `common.py` | Paths, idle check, beacon reading, context lookup | |

alone to audio track 3 and recordings write tracks 1 and 3, so the backlog hears his voice without game audio.
Track 1 (what he hears in the video) is unchanged.

## Crash safety (2026-12-09)

At 04:36 on Dec 9 the transcriber thread died on `mkl_malloc` under memory pressure while the process (and the red
dot) lived on, and ~16 min of speech held only in memory was lost. Now: each captured sentence is spooled to
`<local path>` before transcription and deleted after; a transcriber failure exits the process; the
supervisor restarts it and the restart transcribes the spool first. The in-game dot shows grey "mic off" whenever the
listener's heartbeat is stale or reports `ok: false`.

## Off switch

`switch voice_live off save` in the console stops the beacon and the mic capture.

## Not set up

them was blocked by the permission check, so today the listener and backlog loop run as processes started by the
Claude thread and stop when that session ends.
