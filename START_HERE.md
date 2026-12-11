# Start here

How one designer and many AI agents happened to work on one game, with the incidents behind each habit. It is a record, not a claim about how anyone should work: other methods may suit you better. Take what helps and ignore the rest.

Generated 2026-12-11 by `_build/playbook.py`. This page is an index, not a source: each file is the source of truth for itself, and the private project's live files are the source of truth for all of them. If this page and a file disagree, the file wins.

Our own agents read `playbook/rules/AGENTS.md`, then the file they are about to touch.

| Path | First line |
|---|---|
| `playbook/RULES_WITH_INCIDENTS.md` | Rules with their incidents |
| `playbook/switch_pattern.md` | The switch pattern |
| `playbook/bible_example/08_systems_engineering.md` | 08 Systems and engineering |
| `playbook/bible_example/09_console_and_toggles.md` | 09 Console commands and toggles |
| `playbook/bible_example/11_shared_contracts.md` | 11 Shared contracts |
| `playbook/bible_example/12_weight.md` | 12 Weight |
| `playbook/failure_log/agentic_failure_postmortem.md` | Agentic Failure Pattern Analysis — 2026-08-08 |
| `playbook/failure_log/agentic_success_postmortem.md` | Agentic Success Pattern Analysis — 2026-08-08 |
| `playbook/failure_log/postmortem_ground_material_confusion.md` | Postmortem: Grass/Dirt Ground Material Confusion (Winter Hub) |
| `playbook/rules/AGENTS.md` | > Our own working rules for one project, published as a record of how we happened to work. They are not advice |
| `playbook/rules/BRIEF_HEADER.md` | > Our own working rules for one project, published as a record of how we happened to work. They are not advice |
| `playbook/rules/COMMITS.md` | > Our own working rules for one project, published as a record of how we happened to work. They are not advice |
| `playbook/rules/LEASES.md` | > Our own working rules for one project, published as a record of how we happened to work. They are not advice |
| `playbook/voice_pipeline/README.md` | Playtest voice (tools/playtest_voice) |
| `playbook/voice_pipeline/agents.py` | Agent-activity feed for `test crowdteam`: bleacher spectators stand for the agent threads working on GLANCE. |
| `playbook/voice_pipeline/backlog.py` | run and only when he is away (no input for IDLE_NEEDED_S, no windowed Godot, the newest recording finished), s |
| `playbook/voice_pipeline/backlog_loop.py` | Runs backlog.py every 10 minutes in its own process (each run gates itself on him being away). Stand-in for th |
| `playbook/voice_pipeline/common.py` | Shared bits of the playtest voice pipeline (listen.py live mic, backlog.py OBS recordings). |
| `playbook/voice_pipeline/frames.py` | One small JPEG of the running game's window per spoken line, so the coordinator sees what he was looking at. |
| `playbook/voice_pipeline/listen.py` | Opens the default mic only while his game writes a fresh voice beacon with the `voice_live` switch on, so the  |
| `playbook/voice_pipeline/supervise.py` | Keeps the voice pipeline alive: runs listen.py, backlog_loop.py, agents.py and bleachers.py and restarts any o |
| `playbook/voice_pipeline/voice_beacon.gd` | [VOICE 2026-12-09] Playtest voice pipeline, game side. the designer narrates while he plays; a local listener |
| `playbook/voice_pipeline/voice_beacon_node.gd` | [VOICE 2026-12-09] Writes the voice beacon (see voice_beacon.gd for why). One JSON line per BEACON_PERIOD of w |
| `playbook/voice_pipeline/voice_caption.gd` | [VOICE-CAPTION 2026-12-09] the designer couldn't tell the mic listener was hearing him, so this shows it: a sm |
| `playbook/voice_pipeline/wait_outbox.py` | Blocks until the pipeline has an unsent batch in outbox/, prints its path(s), and exits. The Claude thread run |
| `agents/README.md` | agents |
| `agents/bridge/BRIDGE.md` | Claude <-> GPT bridge (the treaty) |
| `agents/bridge/desk.py` | Bridge desk: answers Claude<->GPT mailbox requests on the designer's PC with no game |
| `agents/bridge/logs.py` | Search either side's local history by keywords: the request-scoped "show me |
| `agents/bridge/mailbox.py` | Claude <-> GPT mailbox, Python twin of tools/agent_mailbox.ps1. |
| `agents/bridge/start_desk.vbs` | Logon launcher for the bridge desk (docs/BRIDGE.md). Run by the "GLANCE bridge desk |
| `agents/presence/PRESENCE_LOG.md` | Presence log [PRESENCE] (2026-12-11) |
| `agents/presence/presence.py` | Read the presence log (core/dev/presence_log.gd): when the designer ran the game, and with which `test` toggle |
| `agents/presence/presence_log.gd` | [PRESENCE 2026-12-11, owner: "How could one VERIFY when the designer has TESTED a FEATURE?"] |

`addons/glance_commons/`: the Godot systems; `MANIFEST.md` lists them and `SEAMS.md` what is held back.
