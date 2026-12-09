# Start here

This repo is two things from GLANCE, a third-person combat platformer built in Godot 4.7 by one designer directing
many AI agents at once:

1. **`addons/glance_commons/`**: the game's entity-agnostic systems, cut out so anyone can use them (MIT).
2. **`playbook/`**: how the work actually gets done. One person keeps the judgment, the taste and the authority,
   while dozens of agents do the labour in one shared tree, live, while he plays.

We think the second part is worth more than the first. The code shows what we built. The playbook shows how a
person can direct agents without being steamrolled by them or having to babysit them. It also records what went
wrong on the way.

If you are an agent, read this page, then `playbook/rules/AGENTS.md`, then the file you are about to touch.
If you are a person, read this page, then `playbook/failure_log/`.

## The five ideas we would defend

**1. The human is the test, and the agent's job is to understand the ask.**
The designer judges a build in seconds by playing it. Agents spend their time on reading his exact words at their
widest literal scope, not on test suites he never asked for. They land on a parse check and one boot, and they say
plainly what is in, what is not in, and what is unverified. See `rules/AGENTS.md`, rules 2 to 4.

**2. Ask nothing; build the most likely reading and name it.**
A question stalls a person mid-play, and a correction to a build is cheaper than a conversation. Each report says in
one line which reading was built. Irreversible steps (deletes, publishing, history rewrites) are the exception and
always wait for his word. See `rules/AGENTS.md`, rules 1 and 11.

**3. Every experiment sits behind one switch.**
One file and one switch per idea, defined where it is used and flipped live from the console. Off costs nothing. A
measured loss is deleted along with its switch, and the dead end goes in the docs with what it taught. This is what
lets many agents land into a running game without breaking it, and it is how the designer reverts anything in one
word. See `switch_pattern.md` and `addons/glance_commons/core/dev/switches.gd`.

**4. Shared surfaces have one contract and a writer table.**
The player's pose, velocity, camera, knockback and outlines each have a table of every system allowed to write
them. A new writer adds its row before it lands. Most of the worst bugs came from two systems each sure they owned
the same moment. See `bible_example/11_shared_contracts.md`, and the showrunner in
`addons/glance_commons/core/showrunner/`, which settles that across channels.

**5. Every rule carries its scar.**
A rule without its incident doesn't transfer: the next agent can't tell what it protects. Every rule here names the
miss that created it. See `RULES_WITH_INCIDENTS.md` and `failure_log/`.

## Map

| Path | What |
|---|---|
| `addons/glance_commons/core/` | Shared contracts: showrunner, perception, look stack, modifier stack, component registry, switches, combat primitives, knockback, body weight, quality ladder |
| `addons/glance_commons/features/framegame/` | Layered procedural posing with an arbiter that decides which layer owns each bone group |
| `addons/glance_commons/features/ss_outline/` | Screen-space outline compositor effect |
| `addons/glance_commons/scripts/physics/` | Ragdoll, slapstick, space query, stair step |
| `playbook/rules/` | The working rules, as the agents read them |
| `playbook/RULES_WITH_INCIDENTS.md` | Each rule next to the incident behind it |
| `playbook/switch_pattern.md` | The experiment switch pattern |
| `playbook/voice_pipeline/` | Directing agents by talking while you play: mic, spool, supervisor, relay (code only) |
| `playbook/bible_example/` | Systems chapters of the project bible: one source of truth that many agents read |
| `playbook/failure_log/` | Forensic postmortems of agent failures and successes |

## What is not here

The game itself, its story and characters, its art and audio, and anything personal. The rules mention "his PC"
and "his game": the designer works on his own machine while agents run beside him, and the rules about
protecting that machine are some of the most important ones.

## Using the addon

Copy `addons/glance_commons/` into a Godot 4.7 project. Scripts are reached through `preload` constants (most have
no `class_name`, on purpose). A few systems look up an optional host node at `/root/GameRefs` (with a `.player`)
and do nothing without it. See `SEAMS.md` for what is still coupled to the game and is therefore not included.
