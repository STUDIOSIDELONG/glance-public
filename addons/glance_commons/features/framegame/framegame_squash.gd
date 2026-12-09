extends "res://addons/glance_commons/features/framegame/framegame_layer.gd"
## [FRAMEGAME 2026-12-08] Squash and stretch from the body's own motion: tight and weighty, never cartoony.
## Drawn on the drawing clock (on 2s; events draw on their own frame), never rung out on a spring:
## - landing: one squash drawing on the contact frame, then the drawn pose;
## - take-off: one small stretch drawing;
## - airborne: a small held stretch that follows vertical speed with an overdamped approach;
## - dash (`dash_squash`, the driller): a compression held through the burst, then one settle drawing
##   (the lean into the dash is framegame_turn_lead.gd's); never a stretch taller;
## - shove (the punching bag's hits): one squash drawing, one recovery.
##
## The rig's own squash (`shipped_offset`, Callable -> Vector3: on the driller the AnimFX scale offset
## that squash_scale_modifier.gd wrote just before this) is divided back out and only its compression
## along `squash_axis` is kept, at SHIPPED_SQUASH_SHARE and held per drawing: its stretches (the dash's
## tall pop) and its wobbles never show while the switch is on. Switch off, this layer is never called,
## so the shipped squash is exactly as it was.
## Volume is kept: the squash axis takes (1 + s) and the other two 1 / sqrt(1 + s).
##
## Root-bone scale, like the shipped squash: bone-pose scale never reaches the instance transform, so
## physics interpolation cannot shear it (see squash_scale_modifier.gd's header).

const _Drawn = preload("res://addons/glance_commons/features/framegame/framegame_drawn.gd")

## Airborne stretch per m/s of vertical speed, its cap, and the share of the gap each drawing closes.
const STRETCH_PER_SPEED: float = 0.002
const MAX_SPEED_STRETCH: float = 0.03
const AIR_APPROACH: float = 0.5
## Landing squash per m/s of impact speed; below the floor speed nothing is drawn.
const LANDING_SQUASH_PER_SPEED: float = 0.006
const LANDING_MIN_SPEED: float = 2.5
## Take-off stretch per m/s of launch speed.
const TAKEOFF_STRETCH_PER_SPEED: float = 0.003
const TAKEOFF_MIN_SPEED: float = 2.0
## Contact and take-off accents: one drawing, then straight back (no spring past rest).
const CONTACT_SHAPE: PackedFloat32Array = [1.0]
const LAUNCH_SHAPE: PackedFloat32Array = [1.0]
## Bag shove: the squash drawing, then a recovery drawing that springs a little past rest (the bag is a
## soft prop; only the character is kept tight).
const SHOVE_SHAPE: PackedFloat32Array = [1.0, -0.25]
## Dash compression: held for the burst (drawings on 2s), then one settle drawing.
const DASH_SHAPE: PackedFloat32Array = [1.0, 1.0, 1.0, 0.4]
## Share of the rig's own compression kept (its stretches are dropped whole).
const SHIPPED_SQUASH_SHARE: float = 0.5
## Final limits on s: never flatter than (1 - MAX_SQUASH), never taller than (1 + MAX_STRETCH).
const MAX_SQUASH: float = 0.18
const MAX_STRETCH: float = 0.14

## The root-bone local axis that points up (the driller's Root is +Y up).
var squash_axis: Vector3 = Vector3.UP
## Squash per m/s^2 of a shove's horizontal acceleration (a hit on the punching bag). 0 = off (the
## driller's dashes must not squash it).
var shove_squash_per_accel: float = 0.0
## Squash held through a dash (a big horizontal jolt) on a character. 0 = off.
var dash_squash: float = 0.0
var shipped_offset: Callable = Callable()
## Per-rig limits inside MAX_SQUASH / MAX_STRETCH (a character is kept tighter than a soft prop).
var squash_cap: float = MAX_SQUASH
var stretch_cap: float = MAX_STRETCH

var _roots: PackedInt32Array = PackedInt32Array()
var _resolved: bool = false
var _drawn = _Drawn.new()
var _shipped_held: float = 0.0


func reset_layer() -> void:
	_drawn.reset()
	_shipped_held = 0.0


func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or motion == null or not motion.update(skel):
		return
	if not _resolved:
		for i in skel.get_bone_count():
			if skel.get_bone_parent(i) < 0:
				_roots.append(i)
		_resolved = true
	if motion.just_resumed:
		reset_layer()
	var undo: Vector3 = Vector3.ONE
	if shipped_offset.is_valid():
		var so: Vector3 = shipped_offset.call()
		if so != Vector3.ZERO:
			undo = Vector3.ONE / (Vector3.ONE + so).max(Vector3(0.05, 0.05, 0.05))
		if motion.draw_tick:
			_shipped_held = minf(0.0, so.dot(squash_axis)) * SHIPPED_SQUASH_SHARE
	if motion.draw_tick:
		_draw_squash()
	var s: float = clampf(_drawn.shown.x + _shipped_held, -minf(squash_cap, MAX_SQUASH), minf(stretch_cap, MAX_STRETCH))
	if absf(s) < 0.0005 and undo == Vector3.ONE:
		return
	var thin: float = 1.0 / sqrt(1.0 + s)
	var factor: Vector3 = (Vector3.ONE * thin + squash_axis.abs() * ((1.0 + s) - thin)) * undo
	for r in _roots:
		skel.set_bone_pose_scale(r, skel.get_bone_pose_scale(r) * factor)


func _draw_squash() -> void:
	if motion.ev_landed and motion.impact_speed > LANDING_MIN_SPEED:
		_drawn.accent(Vector3(-minf(motion.impact_speed * LANDING_SQUASH_PER_SPEED, MAX_SQUASH), 0.0, 0.0), CONTACT_SHAPE)
	elif motion.ev_took_off and motion.launch_speed > TAKEOFF_MIN_SPEED:
		_drawn.accent(Vector3(minf(motion.launch_speed * TAKEOFF_STRETCH_PER_SPEED, MAX_STRETCH), 0.0, 0.0), LAUNCH_SHAPE)
	elif motion.ev_jolt and shove_squash_per_accel != 0.0:
		_drawn.accent(Vector3(-minf(motion.jolt_accel.length() * shove_squash_per_accel, MAX_SQUASH), 0.0, 0.0), SHOVE_SHAPE)
	elif motion.ev_jolt and dash_squash > 0.0:
		_drawn.accent(Vector3(-minf(dash_squash, MAX_SQUASH), 0.0, 0.0), DASH_SHAPE)
	var target: float = 0.0
	if not motion.grounded:
		target = minf(absf(motion.velocity.y) * STRETCH_PER_SPEED, MAX_SPEED_STRETCH)
	# On landing the held stretch drops straight out: the squash drawing replaces it.
	_drawn.draw(Vector3(target, 0.0, 0.0), 1.0 if motion.ev_landed else AIR_APPROACH)
