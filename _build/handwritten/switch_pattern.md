# The switch pattern

In this project every experiment ships behind one switch. It is the habit that let many agents land work into a
game a person was playing at that moment. It suited us; it may not suit you.

## The shape

- **One idea, one new file, one switch.** The feature attaches to the systems it needs and edits as little of
  anything else as possible. Turning it off returns the game to exactly what it was before.
- **The switch is defined where it is used**, with an owner, a one-line doc and a status (in-dev, needs-testing,
  kept, disabled). The registry is the documentation, so nothing goes stale.
- **It flips live from the in-game console** (`switch <id> on|off`), and `save` keeps the flip across restarts. The
  designer reverts any experiment with one word and no restart, and no agent has to be in the loop.
- **Off costs nothing.** The check is a single dictionary lookup, or a static bool the registry writes, for code
  that reads it every frame.
- **A measured loss is deleted along with its switch.** The dead end is written into the docs with what it taught,
  so the next agent doesn't rebuild it.
- **Switches are local.** One that changes shared gameplay must match on every peer, so the console refuses to
  flip it during a multiplayer session.

## In code

```gdscript
const _Sw = preload("res://addons/glance_commons/core/dev/switches.gd")
static var _sw_slam := _Sw.define(&"slam_up", true, "combat", "Slam Up: a held melee into the floor lifts the enemy")

func _on_hit() -> void:
	if _Sw.on(&"slam_up"):
		...
```

For a value read every frame, pass a setter that writes a static var. Use a static func, not a lambda: a callable
kept in a static registry outlives its node and crashed the game on quit twice. The registry now drops setters
on exit, but static funcs avoid the problem altogether.

## Why it matters for agents

Agents are fast and confident, and sometimes wrong. A switch turns "wrong" from a revert-and-rebuild into one word
from the person playing. It also makes "landed" mean something exact: the feature is in the running game, it can
be compared against itself (on, off, on), and it can be removed cleanly. The project ran with hundreds of live
switches, many of them in flight at once.
