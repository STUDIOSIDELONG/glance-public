> Our own working rules for one project, published as a record of how we happened to work. They are not advice; other people's methods may suit them better. Take what helps and ignore the rest.

# Brief header (paste at the top of every thread brief and RC handoff)

Revised 2026-12-09 by the behaviour council (verdicts: /mnt/project-files/peer_review/, previous version in process_audit/archive/). The same rules are the "Working with the designer" section of the repo's AGENTS.md; change both together.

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


