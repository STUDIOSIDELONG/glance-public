# Rules with their incidents

Each rule in our `rules/AGENTS.md` exists because something went wrong on this project. Here each one sits beside
the miss that made it, so a reader can see what the rule protected for us and judge whether it fits their own work.
They are our habits, not a recommendation.

| Rule | The incident behind it |
|---|---|
| **The human is the test.** Land on a parse check and one boot; don't build test suites nobody asked for. | Forensic review of 8+ failed sessions (6,000+ messages): agents spent hours on verification theatre ("verified via probe screenshots from 5 angles", while the screenshots showed the loading screen), while the designer could judge the real build in seconds. See `failure_log/agentic_failure_postmortem.md`, RC-2. |
| **But a spatial or visual build gets one look of your own, plus a measured ground-contact check.** | A set of placed level props landed with "16 views, each checked" and still floated. Only a measured ground gate found the 40 unseated pieces. |
| **"Land now" still means parse-checked.** | A constant that failed `--check-only` was caught minutes before the designer booted the game. |
| **Ask nothing; build the most likely reading and name it.** | Sessions that asked questions stalled him mid-play. Sessions that "surfaced decisions, not questions" were the successful ones. See `failure_log/agentic_success_postmortem.md`, ST-8. |
| **His words are the spec, at their widest literal scope; change nothing he didn't name.** | Scope creep was in 7 of 8 failed sessions: "subtle aura" became velocity steering, sine wobble and a descending arc, and "soft painterly brick" became a full watercolour simulator. Failure postmortem, RC-3. |
| **Read before you write; grep the consumers before changing a shared resource.** | An agent edited a shared ground material without grepping its users and wiped 40 grass boxes. A 30-second grep would have caught it. RC-1, and `failure_log/postmortem_ground_material_confusion.md`. |
| **Reuse or extract first. Look-alikes diverge.** | The player's arm was drawn as a look-alike ribbon, then rebuilt as the enemies' existing dual-bar arm, so the work was paid for twice. |
| **Shared surfaces change through their contract (writer tables).** | The dash camera FOV spiked because two directors were each sure they owned the same moment. That led to the writer tables, and then to the showrunner, which arbitrates across channels. |
| **Every experiment behind one switch; a measured loss is deleted with its switch.** | About 650 scattered on/off constants could not change at runtime, and the generated flag list went stale. The switch registry made each switch its own documentation and live-flippable. See `switch_pattern.md`. |
| **Never keep a lambda or bound Callable in a static registry unless it is dropped on exit.** | The game crashed on quit twice: once with exit code 139, and once with 0xC0000005 on every quit for days. A static list held callables that outlived their nodes. |
| **One shared tree, no file owners; leases are a heads-up, not a lock.** | One thread held a file for a 3 to 4 hour GPU rewrite while another routed its hook changes through it as exact diffs, and it merged cleanly. Ownership would have blocked the second thread for hours. |
| **Re-read a file right before writing it.** | Many threads edit live. A write from a stale read silently drops another thread's fresh edit. |
| **Before any move or cleanup, check for folder junctions.** | A cleanup moved an old agent folder with `robocopy /MOVE`. It followed a junction into the live tree and moved 2,450 live asset files out of it. "Don't touch the project folder" guards the target, not the path. |
| **The person's machine is theirs: run headless, at low priority, one light process at a time while they play.** | Background agent work once locked the designer out of his own apps. |
| **Save each file whole and parse-checked; the game live-reloads.** | The running game hot-reloads saved scripts. A half-edit reaches the player mid-play, and a valid-but-wrong file runs. |
| **Anger is not a go-ahead.** A checkout, reset, delete or move of anything you didn't create needs explicit words. | Frustration reads like urgency, and urgency is not consent. Destructive steps wait for plain words, however heated the thread. |
| **Fix causes at the source; no null guards over a bug elsewhere.** | Each patch over a symptom introduced new breakage, and the agent ended up chasing its own regressions. See RC-4 ("breaking working things") in the failure postmortem. |
| **"In" means seen in the running game; anything else is "Unverified".** | "Done." was declared from tool exit codes while an editor save-war had already reverted the change. RC-2. |
| **Outlines only, never aura or glow.** | A standing taste call, not an incident. It is listed so agents stop offering glow as the default way to make something read. |
| **History is forever: anything third-party or personal never enters a pushed history.** | This very repo. It is generated from the live project with fresh history, because the private history holds material that can never be published. |
