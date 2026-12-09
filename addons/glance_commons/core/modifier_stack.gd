extends RefCounted
## [CORE-MODIFIERS 2026-11-26] Entity-agnostic timed states ("modifiers") keyed by StringName tag:
## Stunned, Shelled, ForcedReload, UrchinDrain, Guarding, ... Any entity attaches one through
## the component registry; any system asks it instead of reading entity-specific flags.
##   const ModifierStack = preload("res://addons/glance_commons/core/modifier_stack.gd")
##   var mods = ModifierStack.new(); Components.attach(self, mods)
##   mods.apply(&"stunned", 1.0)        # seconds; <= 0 = held until removed
##   if mods.has(&"stunned"): ...
##   mods.tick(delta)                   # the OWNER ticks it: components never tick themselves
##
## Core contract: names no feature or entity. Stacking rule per apply: the longer remaining
## time wins (a re-apply never shortens a live modifier), which is what every existing stun /
## shell timer in the game already does. Per-tag data rides along (`apply(tag, t, data)`).
## Signals let views (HUD, enemy bar, VFX) react without polling.

signal applied(tag: StringName, seconds: float)
signal removed(tag: StringName)

const HELD: float = -1.0   # a modifier with no timer: lasts until remove()

## Shared state vocabulary (Deadlock-style). A tag with a ModifierDef in DEFS (or applied through
## apply_def) sets its def's bits while it is live, so `has_state(State.STUNNED | State.ASLEEP)` is
## one bit test against a mask rebuilt only when a modifier is added or removed. Tags with no def
## (plain timers such as cooldowns) set no bit. Add a state here, never a per-entity flag.
enum State {
	NONE = 0,
	STUNNED = 1 << 0,
	ASLEEP = 1 << 1,
	BUSY = 1 << 2,
	SHELLED = 1 << 3,
	GUARDING = 1 << 4,
	RELOAD_FORCED = 1 << 5,
	MELEE_DISABLED = 1 << 6,
	GUN_DISABLED = 1 << 7,
	DASH_DISABLED = 1 << 8,
	INVULNERABLE = 1 << 9,
	UNSTOPPABLE = 1 << 10,
	KNOCKED = 1 << 11,   # [KNOCKED-STATE] a knockback is moving this body (core/combat/knockback.gd)
	SLOWED = 1 << 12,    # [SLOWED-STATE] move speed scaled by the tag's payload (a multiplier)
}
const _ModifierDef = preload("res://addons/glance_commons/core/modifier_def.gd")
## [MODIFIER-DEF 2026-11-27] the shared vocabulary as data (it was a const tag -> bits table).
static var DEFS: Array = [
	_ModifierDef.make(&"stunned", State.STUNNED),
	_ModifierDef.make(&"charge_stunned", State.STUNNED),   # kept as its own tag so a charge stun stays distinguishable
	_ModifierDef.make(&"asleep", State.ASLEEP),
	_ModifierDef.make(&"busy", State.BUSY),
	_ModifierDef.make(&"shelled", State.SHELLED),
	_ModifierDef.make(&"guarding", State.GUARDING),
	_ModifierDef.make(&"reload_forced", State.RELOAD_FORCED),
	_ModifierDef.make(&"melee_disabled", State.MELEE_DISABLED),
	_ModifierDef.make(&"gun_disabled", State.GUN_DISABLED),
	_ModifierDef.make(&"dash_disabled", State.DASH_DISABLED),
	_ModifierDef.make(&"invulnerable", State.INVULNERABLE),
	_ModifierDef.make(&"unstoppable", State.UNSTOPPABLE),
	_ModifierDef.make(&"knocked", State.KNOCKED),
	_ModifierDef.make(&"slowed", State.SLOWED),
]
## tag -> State bits, built once from DEFS (and extended by apply_def); the hot path reads only this.
static var _state_of: Dictionary = _build_state_of()

static func _build_state_of() -> Dictionary:
	var out: Dictionary = {}
	for d in DEFS:
		out[d.tag] = d.state
	return out

var _time: Dictionary = {}   # tag -> remaining seconds (HELD for untimed)
var _data: Dictionary = {}   # tag -> optional payload
var _state_mask: int = 0     # OR of the defs' State bits for live tags; rebuilt on add / remove only


func apply(tag: StringName, seconds: float = HELD, payload = null) -> void:
	var fresh: bool = not _time.has(tag)
	if seconds <= 0.0:
		_time[tag] = HELD
	elif fresh or (_time[tag] != HELD and seconds > _time[tag]):
		_time[tag] = seconds
	if payload != null:
		_data[tag] = payload
	if fresh:
		_state_mask |= int(_state_of.get(tag, 0))
		applied.emit(tag, seconds)


## Apply from data: the def's tag, its duration unless `seconds` is given, its State bits (a def
## for a tag outside DEFS registers its bits here) and its refresh rule (KEEP_MAX = apply()).
func apply_def(def: Resource, seconds: float = NAN, payload = null) -> void:
	if not _state_of.has(def.tag) and def.state != 0:
		_state_of[def.tag] = def.state
	apply(def.tag, def.duration if is_nan(seconds) else seconds, payload)

## Set the remaining time exactly (also shortens; <= 0 removes). This is the write path for a
## legacy `_x_t` float timer re-pointed at the stack through a property: every existing
## `t = ...`, `t -= delta`, `maxf(t, d)` keeps its exact meaning, and a cleared timer reads 0.0.
func set_remaining(tag: StringName, seconds: float) -> void:
	if seconds <= 0.0:
		remove(tag)
		return
	var fresh: bool = not _time.has(tag)
	_time[tag] = seconds
	if fresh:
		_state_mask |= int(_state_of.get(tag, 0))
		applied.emit(tag, seconds)


func remove(tag: StringName) -> void:
	if _time.erase(tag):
		_data.erase(tag)
		if _state_of.has(tag):
			_rebuild_state_mask()
		removed.emit(tag)


## True if ANY of `states` (State bits OR'd together) is live. One bit test.
func has_state(states: int) -> bool:
	return (_state_mask & states) != 0


func state_mask() -> int:
	return _state_mask


func _rebuild_state_mask() -> void:
	_state_mask = 0
	for tag in _time:
		_state_mask |= int(_state_of.get(tag, 0))


func has(tag: StringName) -> bool:
	return _time.has(tag)


func remaining(tag: StringName) -> float:
	return float(_time.get(tag, 0.0))


func data(tag: StringName):
	return _data.get(tag)


func tags() -> Array:
	return _time.keys()


func clear() -> void:
	for tag in _time.keys():
		remove(tag)


## Advance every timed modifier; expired ones are removed (emitting `removed`).
func tick(delta: float) -> void:
	if _time.is_empty():
		return
	var expired: Array = []
	for tag in _time:
		var t: float = _time[tag]
		if t == HELD:
			continue
		t -= delta
		if t <= 0.0:
			expired.append(tag)
		else:
			_time[tag] = t
	for tag in expired:
		remove(tag)
