# GLANCE commons and playbook

Systems and working methods from GLANCE, a Godot 4.7 combat platformer built by one designer directing many AI
agents at once. [START_HERE.md](START_HERE.md) is a generated index of every file.

- `addons/glance_commons/`: entity-agnostic Godot systems (MIT), with no art, audio or fonts.
- `playbook/`: the working rules and the incidents behind them, the switch pattern, the voice-to-agents
  playtest pipeline, a single-source-of-truth example, and a failure log.
- `agents/`: external agent tooling: a two-model mailbox bridge (Claude and GPT) and a presence log that tells
  agents when the human actually ran the game.

This repo is generated from the private project by `_build/` (copy, path rewrite, scrub). It is maintained by its
owners only, and outside contributions are not accepted for now.
