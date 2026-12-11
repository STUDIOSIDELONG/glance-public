> Our own working rules for one project, published as a record of how we happened to work. They are not advice; other people's methods may suit them better. Take what helps and ignore the rest.

# Commit schedule (2026-12-09)

the designer's standing order (Dec 9): commit actively, without asking. "I don't feel like we're at a point where I need to be asking you to commit."

## The schedule
- **Every 30 minutes,** a scheduled task runs `tools/snapshot_commit.sh`. It commits the whole tree as an auto snapshot if anything changed.
- **After each reported land,** the thread that landed runs `bash tools/snapshot_commit.sh "Snapshot after <what landed>"` so the commit message says what's in it.
- **Before a risky multi-file rewrite** (a lease in LEASES.md), take a snapshot first, the same way.

## What the script guarantees
- It commits through a temp index, so it never disturbs the real index or a thread that is staging.
- It waits (up to 10 minutes) for a quiet window. Nothing source-like may have been written in the last 30 s, his editor must not be mid-import, and there must be no `.git/index.lock`. Otherwise it skips the cycle. Live reload pushes half-written files into his game, so a quiet window is the cheap stand-in for a parse check.
- It leaves out:
  - scratch output (`tmp`, `logs` and similar)
  - `.claude`, `.env`, keys and certificates
  - ripped third-party content (`external_testenv/`, `_quarantine/`; see `<local path>`)
  - any file over 95 MB
- A token-like string in the changes blocks the whole snapshot.
- It never pushes, prunes, stashes or rewrites history. It also never checks out or resets files on disk (the closing `git reset` only resyncs the index).
- A log of every run is kept in `.git/snapshot_commit.log`.

## Pushing
Pushing to the private mirror (`<private>`) is off until the designer decides on the third-party history strip (`<local path>`). After that, the push routine is `<local path>`.
