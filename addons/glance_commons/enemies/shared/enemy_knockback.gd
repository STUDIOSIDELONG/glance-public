extends Node
## [COMBAT-MODULAR 2026-11-26] Shared enemy knockback component: the [BLAST-KNOCK2] model (born in
## turtle_blast.gd) as a reusable node any enemy attack can own. Add one as a child of the attack
## (or the enemy) and call knock(player, away_dir, mult). The player's own velocity is KEPT, a share
## of any motion INTO the attacker is removed, a positive pop is written once, and the horizontal
## impulse is ADDED over `ramp` with an ease-out so air / ground steering (DI) keeps working, then a
## short grounded friction decays it back under the walk cap. Paused while an impact hold owns the
## player's velocity. tier_mult() is the shared outcome ladder (air/ground x plain/block/parry).
##
## Defaults are the turtle blast's tuned values; an enemy overrides them per instance.

const AIR_MULT: float = 0.9
const GROUND_MULT: float = 0.8
const PLAIN_MULT: float = 1.0
const BLOCK_MULT: float = 0.5
const PARRY_MULT: float = 0.125

var h_speed: float = 60.0          # u/s total horizontal impulse at mult 1
var up_speed: float = 4.0 * 1.1 * 1.3 * 2.0   # pop at mult 1: enough lift that a grounded knock leaves the floor and reads as a launch
var ramp: float = 0.12
var into_cancel: float = 0.5
var grace: float = 0.18
var ground_friction: float = 6.0
var decay_max: float = 0.6
var _knocks: Array = []            # [WeakRef player, Vector3 dir, float total, float t, float applied]

## Outcome ladder: `outcome` is &"plain", &"block" or &"parry".
## `air_mult` < 0 = the shared AIR_MULT; a profile can carry its own (the blast: the owner's -30% cut).
static func tier_mult(p: Node3D, outcome: StringName = &"plain", air_mult: float = -1.0) -> float:
	var g: float = GROUND_MULT if (p is CharacterBody3D and (p as CharacterBody3D).is_on_floor()) else (air_mult if air_mult >= 0.0 else AIR_MULT)
	match outcome:
		&"block": return g * BLOCK_MULT
		&"parry": return g * PARRY_MULT
	return g * PLAIN_MULT

func active_count() -> int:
	return _knocks.size()

## [KNOCKED-STATE 2026-11-27] A knock on `p` is mirrored as the HELD &"knocked" tag (State.KNOCKED) on
## p's ModifierStack, set when the knock lands and removed when p has no knock left in this knocker.
## Presentation / query only: no motion is read from it (feel unchanged).
const _Components = preload("res://addons/glance_commons/core/component_registry.gd")
const _ModifierStack = preload("res://addons/glance_commons/core/modifier_stack.gd")
const KNOCKED_TAG: StringName = &"knocked"

static func _set_knocked(p: Object, on: bool) -> void:
	var m = _Components.get_component(p, _ModifierStack) if p != null and is_instance_valid(p) else null
	if m == null:
		return
	if on:
		m.apply(KNOCKED_TAG)
	else:
		m.remove(KNOCKED_TAG)

func knock(p: Node3D, away: Vector3, mult: float) -> void:
	if not (p is CharacterBody3D):
		return
	if p.has_method("knockback_blocked") and p.knockback_blocked() == true:
		return   # [CANCEL-HIT-REACTIONS] ragdolled / collapsed: a knock now would be banked for the recovery
	var cb := p as CharacterBody3D
	var stash_action: bool = "_action_windup_t" in p and float(p._action_windup_t) > 0.0
	var stash_parry: bool = "_parry_windup_t" in p and float(p._parry_windup_t) > 0.0
	var v: Vector3 = cb.velocity
	if stash_action:
		v = p._action_windup_vel
	elif stash_parry:
		v = p._parry_windup_vel
	var into: float = Vector3(v.x, 0.0, v.z).dot(away)
	if into < 0.0:
		v -= away * into * into_cancel   # running at the attacker no longer cancels the knock
	v.y = maxf(v.y, 0.0) * 0.5 + up_speed * mult   # a real, positive pop
	if stash_action:
		p.set("_action_windup_vel", v)
	if stash_parry:
		p.set("_parry_windup_vel", v)
	if not stash_action and not stash_parry:
		cb.velocity = v
	if v.y > 0.0 and "_jump_rise_float_active" in p:
		p._jump_rise_float_active = true   # apply_knockback's launch float: a readable arc
		if "_jump_arc_grav_mult" in p:
			p._jump_arc_grav_mult = 1.0
	for k in _knocks:
		if (k[0] as WeakRef).get_ref() == p:
			_knocks.erase(k)   # a newer knock replaces an unfinished one
			break
	_knocks.append([weakref(p), away, h_speed * mult, 0.0, 0.0])
	_set_knocked(p, true)
	set_physics_process(true)   # [KNOCKBACK-IDLE] wakes for a knock, sleeps when none are left

## [CANCEL-HIT-REACTIONS] drop every knock on `p` (Knockback.cancel_all); others keep theirs.
func cancel(p: Node3D) -> void:
	var keep: Array = []
	for k in _knocks:
		if (k[0] as WeakRef).get_ref() != p:
			keep.append(k)
	if keep.size() != _knocks.size():
		_set_knocked(p, false)
	_knocks = keep

## Its own physics tick: a landed knock finishes easing in whatever the attacker is doing.
func _physics_process(delta: float) -> void:
	tick(delta)

func _ready() -> void:
	set_physics_process(not _knocks.is_empty())   # [KNOCKBACK-IDLE] no per-tick call while idle

func tick(delta: float) -> void:
	if _knocks.is_empty():
		set_physics_process(false)
		return
	var keep: Array = []
	for k in _knocks:
		var p = (k[0] as WeakRef).get_ref()
		if not (p is CharacterBody3D) or not is_instance_valid(p):
			continue
		if ("_action_windup_t" in p and float(p._action_windup_t) > 0.0) or ("_parry_windup_t" in p and float(p._parry_windup_t) > 0.0):
			keep.append(k)   # an impact hold owns velocity: resume once it releases
			continue
		k[3] = float(k[3]) + delta
		var cb := p as CharacterBody3D
		var dir: Vector3 = k[1]
		if float(k[3]) <= ramp + delta * 0.5:
			var u: float = clampf(float(k[3]) / ramp, 0.0, 1.0)
			var e: float = 1.0 - pow(1.0 - u, 3.0)   # ease-out
			var add: float = (e - float(k[4])) * float(k[2])
			k[4] = e
			cb.velocity += dir * add
			if "_impulse_grace_timer" in p:
				p._impulse_grace_timer = maxf(float(p._impulse_grace_timer), grace)
			if "_impulse_speed_floor" in p:
				p._impulse_speed_floor = maxf(float(p._impulse_speed_floor), Vector2(cb.velocity.x, cb.velocity.z).length())
			keep.append(k)
			continue
		# Decay phase: our own friction on the knock component while grounded.
		if float(k[3]) > ramp + decay_max:
			continue
		var h := Vector3(cb.velocity.x, 0.0, cb.velocity.z)
		var cap: float = float(p.get("_walk_speed_cap")) if "_walk_speed_cap" in p else 10.0
		if h.length() <= cap + 0.25:
			continue   # back under the walk cap: normal movement owns it again
		if cb.is_on_floor():
			var along: float = h.dot(dir)
			if along > 0.0:
				cb.velocity -= dir * along * (1.0 - exp(-ground_friction * delta))
			if "_impulse_grace_timer" in p:
				p._impulse_grace_timer = maxf(float(p._impulse_grace_timer), delta * 2.0)
		keep.append(k)
	# [KNOCKED-STATE] clear the tag on every body whose last knock in this knocker just ended.
	if keep.size() != _knocks.size():
		for k in _knocks:
			var p = (k[0] as WeakRef).get_ref()
			if p == null or keep.any(func(q): return (q[0] as WeakRef).get_ref() == p):
				continue
			_set_knocked(p, false)
	_knocks = keep
