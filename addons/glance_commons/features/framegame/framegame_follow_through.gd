extends "res://addons/glance_commons/features/framegame/framegame_layer.gd"
## [FRAMEGAME 2026-12-08] Follow-through and overlapping action, drawn. Nothing here moves at rest or
## while the body keeps a steady motion: each listed bone only gets ACCENT drawings at the moments an
## animator would draw them (framegame_motion.gd events), one overshoot drawing and one settle drawing,
## then it is back on its drawn pose:
## - landing: the chain nods forward with the impact;
## - take-off: it tips back with the launch;
## - run stop: it swings forward over the feet; run start: it drags back.
## The chain overlaps by whole drawings (`delay` per bone), so a stop travels down the chain a drawing
## at a time instead of wobbling on springs. Steps on the drawing clock (framegame_motion.gd
## `draw_tick`, on 2s). Nothing chases a continuous signal: between accents every bone holds.
##
## Per-bone tuning comes from the rig's profile: `weight` scales every accent (the chain's rotations
## stack, so the shares are small), `delay` is drawings late, `approach` is the share of the way back
## to rest each drawing takes after an accent.

const _Bones = preload("res://addons/glance_commons/features/framegame/framegame_bones.gd")
const _Drawn = preload("res://addons/glance_commons/features/framegame/framegame_drawn.gd")

## Accent sizes at weight 1 (degrees per m/s of the event's speed), each capped at MAX_ACCENT_DEG.
const LAND_NOD_DEG_PER_SPEED: float = 0.6
const LAND_MIN_SPEED: float = 2.5
const TAKEOFF_TIP_DEG_PER_SPEED: float = 0.4
const TAKEOFF_MIN_SPEED: float = 2.0
const STOP_SWING_DEG_PER_SPEED: float = 1.0
const START_DRAG_DEG: float = 4.0
const MAX_ACCENT_DEG: float = 8.0
## One overshoot drawing, one settle drawing, then back.
const ACCENT_SHAPE: PackedFloat32Array = [1.0, 0.35]

var bones: PackedStringArray = PackedStringArray()
var weight: PackedFloat32Array = PackedFloat32Array()
var delay: PackedInt32Array = PackedInt32Array()
var approach: PackedFloat32Array = PackedFloat32Array()

var _idx: PackedInt32Array = PackedInt32Array()
var _drawn: Array = []
var _resolved: bool = false


func reset_layer() -> void:
	for d in _drawn:
		d.reset()


func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or motion == null or not motion.update(skel):
		return
	if not _resolved:
		_idx = _Bones.resolve(skel, bones)
		_drawn.clear()
		for i in _idx.size():
			_drawn.append(_Drawn.new())
		_resolved = true
	if motion.just_resumed:
		reset_layer()
	if motion.draw_tick:
		_draw_follow()
	for i in _idx.size():
		if _idx[i] >= 0:
			_Bones.rotate_bone(skel, _idx[i], motion.to_skel * _drawn[i].shown)
	motion.dirty = true


func _draw_follow() -> void:
	# The event's accent at weight 1, as a world rotation vector (up x d tips a bone toward d).
	var nod_axis: Vector3 = Vector3.UP.cross(motion.forward)
	var accent: Vector3 = Vector3.ZERO
	if motion.ev_landed and motion.impact_speed > LAND_MIN_SPEED:
		accent = nod_axis * _deg(motion.impact_speed * LAND_NOD_DEG_PER_SPEED)
	elif motion.ev_took_off and motion.launch_speed > TAKEOFF_MIN_SPEED:
		accent = -nod_axis * _deg(motion.launch_speed * TAKEOFF_TIP_DEG_PER_SPEED)
	elif motion.ev_run_stop:
		accent = Vector3.UP.cross(motion.run_dir) * _deg(motion.run_speed * STOP_SWING_DEG_PER_SPEED)
	elif motion.ev_run_start:
		accent = -Vector3.UP.cross(motion.run_dir) * _deg(START_DRAG_DEG)
	for i in _drawn.size():
		if accent != Vector3.ZERO:
			_drawn[i].accent(accent * weight[i], ACCENT_SHAPE, delay[i])
		_drawn[i].draw(Vector3.ZERO, approach[i])


static func _deg(d: float) -> float:
	return deg_to_rad(minf(d, MAX_ACCENT_DEG))
