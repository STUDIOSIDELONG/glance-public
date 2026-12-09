extends RefCounted
## [CORE-CONTRACTS 2026-11-26] HitEvent: the typed contract for ONE incoming attack, the thing
## CombatSystem's resolve_* routes have always carried as the untyped `reward_context`
## Dictionary. Any attacker (player lance / Orbgun, pogo, a parried projectile, an enemy) builds
## one; any receiver (an enemy, the punching bag, later the player) reads one.
##
## Core contract: it names no feature or entity. No class_name; reference it through a preload:
##   const HitEvent = preload("res://addons/glance_commons/core/combat/hit_event.gd")
##
## It is a VIEW over the Dictionary, not a copy: every property reads and writes the same keys
## with the same defaults the existing consumers use, and has() keeps presence semantics (some
## consumers branch on `has("lance_swipe_side")` / `has("projectile_shield_points")`). So
## `HitEvent.of(ctx).to_context()` is the very same Dictionary, and old Dictionary callers and
## new typed callers see identical data. Add a new key HERE first, with its default, so the
## contract stays the single list of what a hit can say.

## key -> default a consumer gets when the key is absent. Keys whose fallback depends on the
## scene (point, normal, launch_forward, knockback_direction) have no static default: read them
## with get_or(key, fallback), exactly as the consumers do.
const DEFAULTS: Dictionary = {
	&"lance": false,                      # a lance contact (melee or lance projectile)
	&"lance_projectile": false,           # the lance contact came from a thrown lance
	&"lance_swipe_side": 0,               # -1 left / 0 forward / 1 right swipe (presence matters)
	&"lance_split_side": 0,               # split-brain health side; falls back to lance_swipe_side
	&"lance_contact_geometry": -1,        # -1 unknown, 1 exposed body contact
	&"lance_wrong_section_block": false,  # contact landed on the wrong section: blocked
	&"committed_max_charge": false,       # a fully charged lance strike
	&"fully_charged_shot": false,         # a fully charged Orbgun shot
	&"health_damage": 1.0,                # health units this hit carries
	&"light_melee": false,                # fatigue / empty-stamina melee (reduced ghost)
	&"slam_contact": false,               # pogo / slam body contact
	&"swipe_follow_through": false,       # the follow-through pass of a swipe
	&"orbgun": false,                     # any Orbgun contact
	&"orbgun_disc": false,                # an Orbgun disc capture
	&"parry_direction": 1,                # OrbAttackDirection of a parried projectile
	&"backward_tracking": false,          # backward tracking launch family
	&"backward_tracking_cross": false,
	&"backward_upward": false,
	&"backward_xslash": false,
	&"backward_xslash_mask": 7,
	&"projectile_shield_points": 0,       # projectile shield-point route (presence matters)
	&"orb_full_charge": false,            # the Orbgun shot left at full charge
	&"attack_kind": "",                   # "orbgun" / "lance" / "parry_return" ... ("" = infer)
	&"projectile": null,                  # the projectile node that delivered the hit
}
## Scene-dependent keys (no static default, read with get_or): point, normal, launch_right,
## launch_forward, knockback_direction.

var _ctx: Dictionary


## Wrap an existing context (no copy: writes go to `ctx`).
static func of(ctx: Dictionary) -> RefCounted:
	var e = load("res://addons/glance_commons/core/combat/hit_event.gd").new()
	e._ctx = ctx
	return e


## A fresh, empty hit (every key at its default until set).
static func create() -> RefCounted:
	return of({})


## The underlying Dictionary, for the resolve_* routes that still take one.
func to_context() -> Dictionary:
	return _ctx


func has(key: StringName) -> bool:
	return _ctx.has(String(key))


func get_value(key: StringName):
	return _ctx.get(String(key), DEFAULTS.get(key))


## For the scene-dependent keys (point, normal, launch_forward, knockback_direction).
func get_or(key: StringName, fallback):
	return _ctx.get(String(key), fallback)


func set_value(key: StringName, value) -> RefCounted:
	_ctx[String(key)] = value
	return self


# --- Typed accessors (same keys, same defaults) ---
var lance: bool:
	get: return _ctx.get("lance", false)
	set(v): _ctx["lance"] = v
var lance_projectile: bool:
	get: return _ctx.get("lance_projectile", false)
	set(v): _ctx["lance_projectile"] = v
var lance_swipe_side: int:
	get: return _ctx.get("lance_swipe_side", 0)
	set(v): _ctx["lance_swipe_side"] = v
var lance_split_side: int:
	get: return _ctx.get("lance_split_side", _ctx.get("lance_swipe_side", 0))
	set(v): _ctx["lance_split_side"] = v
var lance_contact_geometry: int:
	get: return _ctx.get("lance_contact_geometry", -1)
	set(v): _ctx["lance_contact_geometry"] = v
var committed_max_charge: bool:
	get: return _ctx.get("committed_max_charge", false)
	set(v): _ctx["committed_max_charge"] = v
var fully_charged_shot: bool:
	get: return _ctx.get("fully_charged_shot", false)
	set(v): _ctx["fully_charged_shot"] = v
var health_damage: float:
	get: return float(_ctx.get("health_damage", 1.0))
	set(v): _ctx["health_damage"] = v
var light_melee: bool:
	get: return _ctx.get("light_melee", false)
	set(v): _ctx["light_melee"] = v
var orbgun: bool:
	get: return _ctx.get("orbgun", false)
	set(v): _ctx["orbgun"] = v
var orbgun_disc: bool:
	get: return _ctx.get("orbgun_disc", false)
	set(v): _ctx["orbgun_disc"] = v
var parry_direction: int:
	get: return _ctx.get("parry_direction", 1)
	set(v): _ctx["parry_direction"] = v
