## [KNOCKBACK-SERVICE 2026-11-27] THE knockback. Every shove, knock or launch applied to the player
## or any entity goes through apply() here (playbook P82: grep for this before writing a shove).
##
## The model is the turtle blast's [BLAST-KNOCK2] knock (scripts/enemy_knockback.gd, the one the owner
## likes): the target's own velocity is KEPT, a share of any motion INTO the source is removed, a
## positive pop is written once with the rise float, the horizontal impulse is ADDED over a short
## ease-out ramp (so DI / steering keeps working), held through an impulse grace, then a grounded
## friction decays it back under the walk cap. Paused while an impact hold owns velocity.
## What differs between uses is only the strength, so callers pick a named PROFILE; the values live
## here and in docs/DESIGN_VALUES.md ("Knockback profiles").
##
##   Knockback.apply(target, away_dir, &"hit")            a landed hit (not a launch)
##   Knockback.apply(target, away_dir, &"blast", mult)    the turtle blast (mult = its outcome ladder)
##   Knockback.tier_mult(target, &"block")                the shared air / ground x outcome ladder
##   Knockback.impulse(rigid_body, impulse)               a raw shove on a RigidBody3D (resistance applied)
##
## [KB-RESIST 2026-11-27] Resistance is a property of the TARGET, not of any caller: an entity that
## declares `knockback_resistance` (0..1, the share of every knock it shrugs off) has every apply /
## apply_hv / deliver / impulse on it scaled by resist_scale(). One home, so no caller special-cases a
## body; a target without the property takes knocks at full strength.
##
## One knocker node per (target, profile) is created lazily as a child of the target, so a knock
## keeps easing in on the target's own physics clock whatever the attacker does next.
extends RefCounted

const _Knocker = preload("res://addons/glance_commons/enemies/shared/enemy_knockback.gd")
const _ShotBlockQTE = preload("res://addons/glance_commons/core/combat/shot_block_qte.gd")
const _BodyWeight = preload("res://addons/glance_commons/core/physics/body_weight.gd")

## h = u/s total horizontal impulse at mult 1, up = pop at mult 1, then the ramp / decay knobs.
const PROFILES: Dictionary = {
	# The turtle blast, unchanged (enemy_cone_blast KNOCK2_*: 60, 4*1.1*1.3*2, 0.12, 0.5, 0.18, 6, 0.6).
	# air_mult (optional, any profile): its own airborne rung of the outcome ladder; absent = the shared 0.9.
	# The blast keeps the owner's 2026-11-27 -30% airborne cut (enemy_cone_blast KNOCK_AIR_MULT 0.63).
	&"blast": {"h": 60.0, "up": 11.44, "ramp": 0.12, "into_cancel": 0.5, "grace": 0.18, "friction": 6.0, "decay": 0.6, "air_mult": 0.63},
	# A landed hit: the blast's arc and decay at hit strength (~1/3 the push, ~0.6 the lift).
	&"hit": {"h": 20.0, "up": 7.0, "ramp": 0.10, "into_cancel": 0.5, "grace": 0.12, "friction": 6.0, "decay": 0.35},
	# The gun block's returning red urchin: a hit.
	&"gun_block_return": {"h": 20.0, "up": 7.0, "ramp": 0.10, "into_cancel": 0.5, "grace": 0.12, "friction": 6.0, "decay": 0.35},
	# The player's two old funnels, routed here: the CALLER keeps its strength (apply_hv passes the
	# h / up it always used - KB_TIER_SPEED / KB_TIER_UP x its scaling stack, PULLSTAB_PUSH_FORCE x
	# strength); the profile supplies only the blast model's shape. h / up here are the defaults.
	&"knock_light": {"h": 10.0, "up": 3.0, "ramp": 0.12, "into_cancel": 0.5, "grace": 0.18, "friction": 6.0, "decay": 0.6},
	&"knock_medium": {"h": 16.0, "up": 5.0, "ramp": 0.12, "into_cancel": 0.5, "grace": 0.18, "friction": 6.0, "decay": 0.6},
	&"knock_heavy": {"h": 24.0, "up": 8.0, "ramp": 0.12, "into_cancel": 0.5, "grace": 0.18, "friction": 6.0, "decay": 0.6},
	&"knock_launch": {"h": 30.0, "up": 11.0, "ramp": 0.12, "into_cancel": 0.5, "grace": 0.18, "friction": 6.0, "decay": 0.6},
	&"pullstab_push": {"h": 36.6, "up": 0.0, "ramp": 0.12, "into_cancel": 0.5, "grace": 0.18, "friction": 6.0, "decay": 0.6},
	# [MELEE-HOLD-POINT] not a knocker profile: toward_point()'s solve. settle = the horizontal decel
	# the hosts' own movers roughly spend a launch at - a host that knows its own declares
	# combat_hold_settle (ECR opt-ins) (so speed = sqrt(2 * settle * distance) stops
	# near the point), max_h / max_up cap one hit, dead = horizontal distance inside which nothing
	# pushes, juggle_up = the minimum rise a hit from ABOVE always gives.
	&"melee_hold": {"settle": 45.0, "max_h": 22.0, "max_up": 16.0, "dead": 0.35, "juggle_up": 7.0},
}


static func profile(name: StringName) -> Dictionary:
	return PROFILES.get(name, PROFILES[&"hit"])


## Knock `target` along `away` (flattened by the model's own use; pass the push direction) with the
## named profile, scaled by `mult` (1.0 = the profile as authored). [KNOCK-OUTCOME 2026-11-27]
## `outcome` (&"plain" / &"block" / &"parry") multiplies in the shared air / ground x outcome ladder
## here, so guard halving and dash-parry scaling have one home; &"" (default) applies none.
static func apply(target: Node3D, away: Vector3, profile_name: StringName = &"hit", mult: float = 1.0, outcome: StringName = &"") -> void:
	if target == null or not is_instance_valid(target) or not (target is CharacterBody3D) or blocked(target):
		return
	var dir := Vector3(away.x, 0.0, away.z)
	if dir.length_squared() < 0.0001:
		return
	if outcome != &"":
		mult *= tier_mult(target, outcome, profile_name)
	mult *= resist_scale(target)   # [KB-RESIST] the target's own resistance
	_knocker_for(target, profile_name).knock(target, dir.normalized(), mult)


## A caller that owns its own strength: the profile's SHAPE (ramp / grace / decay), with this push
## size (u/s horizontal) and pop (u/s up) instead of the profile's h / up.
static func apply_hv(target: Node3D, away: Vector3, profile_name: StringName, h: float, up: float, outcome: StringName = &"") -> void:
	if target == null or not is_instance_valid(target) or not (target is CharacterBody3D) or blocked(target):
		return
	if outcome != &"":
		var m: float = tier_mult(target, outcome, profile_name)
		h *= m
		up *= m
	var r: float = resist_scale(target)   # [KB-RESIST] the target's own resistance, on the caller's strength too
	h *= r
	up *= r
	var dir := Vector3(away.x, 0.0, away.z)
	if dir.length_squared() < 0.0001 or (h <= 0.0 and up <= 0.0):
		return
	var k: Node = _knocker_for(target, profile_name)
	k.h_speed = maxf(h, 0.0)
	k.up_speed = maxf(up, 0.0)
	k.knock(target, dir.normalized(), 1.0)


## [MELEE-HOLD-POINT 2026-11-27] Send `target` toward world `point` (not a knock AWAY from anything):
## the velocity change that carries its aim point there - horizontally at sqrt(2 * settle * distance)
## so the host's own decel stops it near the point, vertically at sqrt(2 * g * rise) - and set
## semantics, so its current motion (running off, falling) is cancelled rather than added to; that is
## what makes the point HOLD. `min_up` > 0 guarantees that much rise (the juggle: a hit from above
## always lifts, even while the attacker rises too). Delivered by deliver(); returns the change.
static func toward_point(target: Node3D, point: Vector3, mult: float = 1.0, min_up: float = 0.0, profile_name: StringName = &"melee_hold") -> Vector3:
	if target == null or not is_instance_valid(target):
		return Vector3.ZERO
	var pr: Dictionary = profile(profile_name)
	var from: Vector3 = target.get_aim_point() if target.has_method("get_aim_point") else target.global_position
	var d: Vector3 = point - from
	var dh := Vector3(d.x, 0.0, d.z)
	var want := Vector3.ZERO
	var hl: float = dh.length()
	if hl > float(pr.dead):
		var settle: float = float(target.get("combat_hold_settle")) if "combat_hold_settle" in target else float(pr.settle)   # the host's own decel, when it declares one
		want = dh / hl * minf(sqrt(2.0 * settle * hl), float(pr.max_h))
	var up: float = sqrt(2.0 * _gravity_of(target) * d.y) if d.y > 0.0 else 0.0
	want.y = minf(maxf(up, min_up), float(pr.max_up))
	var cur: Vector3 = _velocity_of(target)
	var dv: Vector3 = (want - cur) * mult
	if want.y <= 0.0 and cur.y < 0.0:
		dv.y = -cur.y   # at or below the point: catch the fall (hold), never push it into the floor
	deliver(target, dv)
	return dv


## [MELEE-HOLD-POINT] The one dispatch onto a host's own external-velocity mover, so every enemy
## keeps its native resistance, AI and collision: the Orbgun-pull channel first (pelter / turtle /
## punching bag, vertical included; a host that refuses it right now is not pushed), else a combat
## impulse, else its apply_knockback, else a plain CharacterBody3D velocity add.
static func deliver(target: Node3D, dv: Vector3, time: float = 0.22) -> void:
	if target == null or not is_instance_valid(target) or dv.length_squared() < 0.000001 or blocked(target):
		return
	# [KB-RESIST] scaled here, once, so the melee hold / juggle and every other deliver() honour it;
	# hosts' own apply_orbgun_pull stays unscaled (the tractor has its own orbgun_pull_resistance).
	dv *= resist_scale(target)
	if target.has_method("apply_orbgun_pull"):
		if not target.has_method("orbgun_pull_allowed") or target.orbgun_pull_allowed():
			target.apply_orbgun_pull(dv)
	elif target.has_method("apply_combat_impulse"):
		target.apply_combat_impulse(dv, time)
	elif target.has_method("apply_knockback"):
		target.call("apply_knockback", dv, time)
	elif target is CharacterBody3D:
		(target as CharacterBody3D).velocity += dv


## [DRIBBLE-POP 2026-12-08] The upward velocity CHANGE that sends `target` `height` metres up on its own mover's
## gravity from where it is now: set semantics like toward_point, so a body already rising (another knock-up landed
## first) is topped up to that height rather than flung past it. deliver() then applies its resistance.
static func rise_change(target: Node3D, height: float) -> float:
	if target == null or not is_instance_valid(target) or height <= 0.0:
		return 0.0
	return maxf(sqrt(2.0 * _gravity_of(target) * height) - _velocity_of(target).y, 0.0)


## [KB-RESIST] 1 - the target's declared `knockback_resistance` (clamped), else 1.
## [BODY-WEIGHT 2026-12-09] times the share its shared weight keeps (core/physics/body_weight.gd), so a
## target heavier than the player takes less of every knock through this one door.
static func resist_scale(target: Object) -> float:
	if target == null or not is_instance_valid(target):
		return 1.0
	var w: float = _BodyWeight.knock_scale(target)
	if not ("knockback_resistance" in target):
		return w
	return clampf(1.0 - float(target.get("knockback_resistance")), 0.0, 1.0) * w


## [KB-RESIST] A raw shove on a rigid body (u/s x mass already folded in by the caller), scaled by
## the body's resistance. Rigid bodies take no knocker, so this is their one entry.
static func impulse(body: Object, imp: Vector3) -> void:
	if body == null or not is_instance_valid(body) or not body.has_method("apply_central_impulse"):
		return   # untyped: PhysicalBone3D shares the call, and callers pass raw colliders
	body.call("apply_central_impulse", imp * resist_scale(body))


static func _velocity_of(target: Node3D) -> Vector3:
	if target is CharacterBody3D:
		return (target as CharacterBody3D).velocity
	if target is RigidBody3D:
		return (target as RigidBody3D).linear_velocity
	return Vector3.ZERO


static func _gravity_of(target: Node3D) -> float:
	if "_kb_velocity" in target:
		return 45.0 * 1.2   # the pelter's KB mover (CombatSystem._launch_backward_lance_target's convention)
	if target is RigidBody3D:
		return float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)) * (target as RigidBody3D).gravity_scale
	var g = target.get("gravity")
	return float(g) if g != null else 30.0


## [KNOCK-ACTIVE 2026-11-27] True while any knock on `target` is still ramping / decaying (the
## motion-modifier query: "is something else moving this body"). Reads the knockers' own lists.
static func active(target: Node3D) -> bool:
	if target == null or not is_instance_valid(target):
		return false
	for c in target.get_children():
		if String(c.name).begins_with("Knockback_") and c.has_method("active_count") and c.active_count() > 0:
			return true
	return false


## [CANCEL-HIT-REACTIONS 2026-11-28] End every knock on `target` NOW, for a state that takes the body
## out of play (the player's collapse): each knocker drops it, an open shot-block QTE ends (TIMEOUT),
## the target clears its own deferred hit reactions (cancel_hit_reactions(), when it has one: stashed
## hold velocities, velocity overrides, impulse floors, stuns, lockouts) and, with `stop`, a
## CharacterBody3D stops. Nothing is left paused to resume on recovery. `stop` false is the recovery
## backstop: it must not eat the standup's own pop.
static func cancel_all(target: Node3D, stop: bool = true) -> void:
	if target == null or not is_instance_valid(target):
		return
	for c in target.get_children():
		if String(c.name).begins_with("Knockback_") and c.has_method("cancel"):
			c.cancel(target)
	_ShotBlockQTE.resolve(target, _ShotBlockQTE.Outcome.TIMEOUT)
	if target.has_method("cancel_hit_reactions"):
		target.cancel_hit_reactions()
	if stop and target is CharacterBody3D:
		(target as CharacterBody3D).velocity = Vector3.ZERO


## [CANCEL-HIT-REACTIONS] True while `target` refuses new knocks (its knockback_blocked(), when it has
## one: the player while ragdolled or collapsed). Every entry here and the knockers' own knock() drop
## a knock that arrives then, so none can be banked for the recovery.
static func blocked(target: Object) -> bool:
	return target != null and is_instance_valid(target) and target.has_method("knockback_blocked") and target.knockback_blocked() == true


## The shared outcome ladder (air / ground x plain / block / parry).
## `profile_name` lets a profile supply its own airborne rung (its "air_mult"); &"" = the shared ladder.
static func tier_mult(target: Node3D, outcome: StringName = &"plain", profile_name: StringName = &"") -> float:
	var air: float = float(PROFILES[profile_name].get("air_mult", -1.0)) if profile_name != &"" and PROFILES.has(profile_name) else -1.0
	return _Knocker.tier_mult(target, outcome, air)


static func _knocker_for(target: Node3D, profile_name: StringName) -> Node:
	var node_name := "Knockback_%s" % String(profile_name)
	var k: Node = target.get_node_or_null(node_name)
	if k == null:
		var pr: Dictionary = profile(profile_name)
		k = _Knocker.new()
		k.name = node_name
		k.h_speed = float(pr.h)
		k.up_speed = float(pr.up)
		k.ramp = float(pr.ramp)
		k.into_cancel = float(pr.into_cancel)
		k.grace = float(pr.grace)
		k.ground_friction = float(pr.friction)
		k.decay_max = float(pr.decay)
		target.add_child(k)
	return k
