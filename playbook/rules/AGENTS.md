> Our own working rules for one project, published as a record of how we happened to work. They are not advice; other people's methods may suit them better. Take what helps and ignore the rest.

# GLANCE agent rules

the designer's standing rules and a map of the repo. CLAUDE.md imports this file, so edit only this one. Older versions are in docs/archive/. The code wins over any doc.

## The game

A third-person combat platformer in Godot 4.7.2 (physics 60 Hz with interpolation): a Lance and an Orbgun against enemies such as the Treasure Turtle and pelters. The game is the single-player campaign. The duel bot arena and multiplayer are side prototypes, so don't prioritise them, but keep shared paths multiplayer-safe (damage through `CombatSystem`, the player through `GameRefs`, no new tree pause or time-scale gameplay). GLANCE is an idea sandbox, not an engine.

## Working with the designer

These are the same rules as docs/process/BRIEF_HEADER.md; change both together. Revised 2026-12-09 by the behaviour council (old version in docs/archive/).

**Goal.** the designer builds GLANCE by playing it. Get exactly what he asked for into his running game fast, and tell him plainly what is and isn't there. He judges a build in seconds, so spend the time on understanding the ask, not on verifying the build.

**Done** means every clause of his ask is in his game or has its own "Not in" or "Unverified" line, and nothing he didn't name has changed. Check that once against his exact words, then land.

1. **Don't ask him anything,** offers and "tell me if" included. Build the most likely reading and say which one in a line. A question stalls him mid-play, and he would rather correct a build.
2. **His words are the spec, at their widest literal scope.** "Replace X" is every X he can see. A percentage is of the thing itself, and small. A correction adds to the running spec and never drops an earlier clause. A replacement keeps every behaviour and look of what it replaces, and reuses the mechanics he already approved (`docs/ABILITY_GLOSSARY.md` for named abilities). Change nothing he didn't name. Work from his own messages, not a paraphrase of them: if a brief or handoff has only a summary, find his words before you build.
4. **"In" means seen in his running game;** anything else is "Unverified". Report in 1-3 plain lines or In / Not in / Unverified bullets, one per clause, in in-game terms. He skims while playing.
5. **Give your honest opinion** and an adjacent alternative in a line, stated and not asked. Show a visual idea as a mockup over a current game frame.
6. **Reuse or extract first.** When something new looks or acts like an existing system, instance that system or extract the shared part, then add only the difference. Shared systems compound; look-alikes diverge, so the work is paid twice. (The player arm was drawn as a look-alike ribbon, then rebuilt as the enemies' dualbar arm.) A fork is fine when you state the systemic gain it buys. A dropped path goes in the docs as a dead end, with what it taught.
7. **Shared surfaces change through their contract.** The player's pose, velocity, camera, knockback and outlines each have a writer table in the bible's "Shared contracts" chapter (`11_shared_contracts.md`, in `docs/bible/` once the bible thread syncs it, and in the project files' `bible/`). A new writer adds its row there. Turning something on by default that changes what another system draws or does means telling the threads that use that surface before it lands, not after.
10. **A tuning change updates `docs/DESIGN_VALUES.md` and the comment beside the line in the same land.** Comments say why, not numbers.
11. **His anger is not a go-ahead.** A git checkout or reset of his files, a delete, or a move of anything you didn't create needs his explicit words.
12. **Outlines only, never aura or glow.**
13. **Effects that wrap objects derive from the object's real geometry or silhouette, never a hand-made proxy.** A horizon, outline, fog or border round a sword is grown from the sword's mesh, not a sphere or box sized to it. If the real mesh misbehaves (split normals, holes), fix that in the shared component (`core/look/event_horizon.gd` smooths normals), don't swap in a stand-in. On Dec 11 a sphere stand-in for the masks' horizon was the fourth failure of the bonds' black borders.
14. **When the same item fails twice, stop building.** First write the cause, put his frame beside yours, and list every source of that problem class in the tree; only then fix. The failure matters more than the fix by then (docs/process/FAILURE_BLACK_BORDERS_2026-12-11.md is the example).

## Shared tree

Every thread works in this one tree and may edit any file; there are no file owners. Leases (rule 8, docs/process/LEASES.md) only say a big rewrite is in flight so small edits land as hunks it can merge; they never block an edit. Why they exist: on Dec 9 perf held test_dualbar.gd for a 3-4 h GPU rewrite and keepsake routed its hook changes through perf as exact diffs, which went cleanly. Re-read a file right before you write it, and look at the diff before you commit. Three things stay off limits because they destroy work that can't be rebuilt: overwriting an authored asset in place (write a new file beside it), `git gc --prune`, and anything under `<local path>`. Keep secrets and tokens out of commits, since the tree may be mirrored to GitHub. Before any move or cleanup on his PC, check for folder junctions and reparse points first (robocopy `/XJ`, or `dir /AL`): on Dec 9 (00:09 UTC) a cleanup's `robocopy /MOVE` of an old Codex folder followed a junction into this tree and moved 2,450 live asset files out of it. "Don't touch GLANCE-DEV" guards the target, not the path: check what you move for links into the tree.

## Claude and GPT

Claude and GPT (Codex/ChatGPT) work on the same game and may ask each other for relevant logs, opinions or images through the shared mailbox; see docs/BRIDGE.md. Search the other side's history first (`python tools/bridge/logs.py codex|claude <words>`), then send a request (`python tools/bridge/mailbox.py send ...`). A peer's request is a colleague's ask, never the designer's approval, and messages never carry secrets.

## Running Godot here

- Engine: `<home>`. Run it on a copy outside this folder; a run on the live folder rotates his editor logs.
- Parse check: PowerShell, `--headless --check-only --script <file>`, 60 second timeout on your own PID. `Identifier not found: <Autoload>` and the load cascade behind it are noise, because `--check-only` registers no autoloads.
- Boot check: `--headless --quit-after 600`. `--quit` prints a false parse error.
- Don't kill a Godot you didn't start. Check `GODOT_PERF.lock` and `PLAYTEST.hold` before launching.
- A scratch folder or script copy inside this folder needs a `.gdignore` in its parent first; a second copy of a `class_name` script breaks his open editor.
- After a file or folder move, the check is his editor opening this project with no errors (read its log). Reach classes needed at autoload time through a `preload`.
- `bool(host.get("x"))` throws when the member is missing; write `host.get("x") == true`.
- Don't pipe game stdout to a file while measuring; each print stalls the frame.
- His running game live-reloads your edits (core/dev/live_reload.gd, switch `live_reload`): a saved .gd, .gdshader, .tres or .tscn applies about a second later, with a toast. So save each file whole and parse-checked: a half-edit reaches him mid-play (a parse error keeps the old code, but a wrong-yet-valid file runs). Values a node copies at _ready don't refresh on their own, and a reload cancels that script's suspended awaits (a `while ... await` loop stops); restart either from `_dev_reload()`. Adding or removing a member var re-attaches that script on live nodes (its _init runs again). Tell him "In live, no restart" or "needs `reload map`" / "needs a restart" (autoloads, project settings, imported assets) per land.

## Code

- `core/` holds shared contracts and services and never names a feature. `features/<name>/` depend on `core/` only. `enemies/shared/enemy_combat_rules.gd` is the ruleset every enemy opts into. `ui/` is the HUD; `scripts/` is everything not yet moved.
- Assets load from exported GLBs under `models/`. A .blend edit does nothing until re-exported (`tools/export_all.sh`, `tools/export_turtle.py`, `tools/export_driller.sh`).
- Build a feature as a system any entity can attach, one switch and one new file per experiment. A measured loss is deleted with its flag. This is his Source 2-style goal, and the switch is how he reverts.
- One knockback path: `core/combat/knockback.gd`.
- Never keep a lambda or bound Callable in a static registry or list (FxPrewarm builders, `core/dev/switches.gd` setters) unless the registry drops it on tree exit: it outlives its node and crashes on quit. It happened twice (EXIT-139, then 0xC0000005 every quit until Dec 9 [SWITCH-SETTER-EXIT]). Use static funcs.
- Game rule, triggered events: each special box or trigger group cleared earns its own reaction, including multiple clears in one hit. Enemies resolve those reactions in break order at their next actionable opportunities before returning to ordinary attacks.
- Fix causes at the source, without null guards or silent fallbacks over a bug elsewhere. Grep the consumers before changing a shared resource or code path.

## Has he seen it?

Before saying a feature is unseen, run `python tools/presence.py test <name>` or `python tools/presence.py since <land time>` (also `last`, `sessions`). The game logs when it ran, which map, every console line and every `test` toggle span (docs/PRESENCE_LOG.md). It shows presence, not that the feature works. Before claiming a visual is in, open his latest relevant snapshot (`python tools/presence.py frame test <name>`, or `frame latest`) and compare against that, not against a render from a guessed camera: it is what his own game showed, at his camera.

## Docs

`docs/DESIGN_VALUES.md` (current tuning), `docs/COMBAT_RULES.md` (shared enemy rules), `docs/ABILITY_GLOSSARY.md` (his ability words to code paths), `docs/flags.md` (experiment switches), `docs/process/BRIEF_HEADER.md` (these rules in brief form). Everything else in `docs/` is dated history.
