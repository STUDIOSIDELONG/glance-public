extends "res://addons/glance_commons/features/framegame/framegame_layer.gd"
## [FRAMEGAME 2026-12-08] Ground tracking: the hips follow the ground line under both feet (one foot
## up on a step or across a slope tilts the pelvis toward it and lowers it so the low leg reaches),
## while the spine takes back most of that tilt so the chest stays over the feet.
##
## Reuses the foot IK's own ground rays instead of casting a second set: `foot_source` is any object
## that publishes last_ground_world_l/_r (the ray hit under each foot) and last_plant_world_l/_r
## (where each foot was planted, for the foot line) - FootIKModifier on the driller. The rise comes
## from the ray hits alone, so only the terrain shows: plant-minus-clip carried the gait's own stance
## error, which alternated every step and bounced and rolled the hips on strafes. That data is one
## frame old (the foot IK runs after this layer, so its legs solve against the moved hips).
##
## `ground_weight` (Callable -> 0..1) says how much the foot data is trusted this frame (the foot IK's
## own weight while grounded). `existing_drop` (Callable -> metres, <= 0) is how far another system
## already lowered the hips for a slope, so the two drops never stack.
##
## Drawn on the drawing clock (on 2s) with an overdamped approach (framegame_drawn.gd): the hips step to the
## ground like the rest of the drawing and can never bounce. Only the pelvis and the counter bone are
## written; the legs are left to the foot IK, which solves them rigidly against the moved hips.

const _Bones = preload("res://addons/glance_commons/features/framegame/framegame_bones.gd")
const _Drawn = preload("res://addons/glance_commons/features/framegame/framegame_drawn.gd")

## Share of the ground line's slope the pelvis takes, and its cap.
const TILT_SHARE: float = 0.7
const MAX_TILT_DEG: float = 9.0
## Share of the pelvis tilt the spine turns back, keeping the chest upright over the feet.
const SPINE_COUNTER_SHARE: float = 0.75
## Pelvis drop per metre of height between the feet, and its cap (metres).
const DROP_PER_HEIGHT: float = 0.5
const MAX_DROP: float = 0.18
## Feet closer than this (horizontal metres) give no usable ground line.
const MIN_FOOT_SPAN: float = 0.08
## Share of the gap each drawing closes: soft enough that the stride's stance swaps do not pump the
## hips, and overdamped so they never overshoot.
const GROUND_APPROACH: float = 0.4

var hip_bone: String = ""
var counter_bone: String = ""
var foot_source = null   # untyped duck type, see the header
var ground_weight: Callable = Callable()
var existing_drop: Callable = Callable()

var _hip_idx: int = -1
var _counter_idx: int = -1
var _resolved: bool = false
var _tilt = _Drawn.new()
var _drop = _Drawn.new()


func reset_layer() -> void:
	_tilt.reset()
	_drop.reset()


func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or motion == null or not motion.update(skel):
		return
	if not _resolved:
		_hip_idx = skel.find_bone(hip_bone)
		_counter_idx = skel.find_bone(counter_bone) if counter_bone != "" else -1
		_resolved = true
	if motion.just_resumed:
		reset_layer()
	if motion.draw_tick:
		_draw_ground()
	var tilt: Vector3 = _tilt.shown
	var drop: float = _drop.shown.x
	if tilt.length_squared() < 0.0000001 and absf(drop) < 0.0001:
		return
	var tilt_skel: Vector3 = motion.to_skel * tilt
	_Bones.rotate_bone(skel, _hip_idx, tilt_skel)
	_Bones.rotate_bone(skel, _counter_idx, -tilt_skel * SPINE_COUNTER_SHARE)
	_Bones.translate_bone(skel, _hip_idx, motion.to_skel * Vector3(0.0, drop / motion.skel_scale, 0.0))
	motion.dirty = true


func _draw_ground() -> void:
	var tilt_target: Vector3 = Vector3.ZERO
	var drop_target: float = 0.0
	var w: float = 0.0
	if ground_weight.is_valid() and foot_source != null and motion.grounded:
		w = clampf(float(ground_weight.call()), 0.0, 1.0)
	if w > 0.001:
		var plant_l: Vector3 = foot_source.last_plant_world_l
		var plant_r: Vector3 = foot_source.last_plant_world_r
		var rise: float = foot_source.last_ground_world_r.y - foot_source.last_ground_world_l.y
		var span: Vector3 = Vector3(plant_r.x - plant_l.x, 0.0, plant_r.z - plant_l.z)
		var span_sq: float = span.length_squared()
		if span_sq > MIN_FOOT_SPAN * MIN_FOOT_SPAN:
			# Ground gradient along the foot line; tipping up toward -gradient follows the ground normal.
			var gradient: Vector3 = span * (rise / span_sq)
			tilt_target = (Vector3.UP.cross(-gradient) * TILT_SHARE).limit_length(deg_to_rad(MAX_TILT_DEG)) * w
		var already: float = float(existing_drop.call()) if existing_drop.is_valid() else 0.0
		drop_target = maxf(minf(0.0, -absf(rise) * DROP_PER_HEIGHT - already), -MAX_DROP) * w
	_tilt.draw(tilt_target, GROUND_APPROACH)
	_drop.draw(Vector3(drop_target, 0.0, 0.0), GROUND_APPROACH)
