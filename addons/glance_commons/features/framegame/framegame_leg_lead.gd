extends "res://addons/glance_commons/features/framegame/framegame_layer.gd"
## [FRAMEGAME 2026-12-08] Legs lead the travel. A body only goes somewhere because the legs step
## there: the hips and legs face the way he is travelling FIRST and the chest arrives after them
## (his feedback: the legs trailed an upper body that had already turned and set off). The rig's own
## facing catches up to a new travel direction late (the driller's hips lagged it by 10-14 deg for a
## quarter second through every walking turn); this layer turns the hips and legs (`hip_bone`) onto
## the travel now and turns `counter_bone` back by the same amount, so the chest stays where it was
## and is carried round as the rig's facing catches up. Nothing above the hips is led.
##
## A decision, not a chase (framegame_commit.gd): the hips hold a committed angle and step to the new
## one in one quick move on 1s once the travel has clearly left it. Only forward-ish travel is led:
## a strafe or a backpedal walks its own clip sideways or backwards and is never twisted toward the
## travel. Grounded and travelling only; off, every frame it writes nothing.

const _Bones = preload("res://addons/glance_commons/features/framegame/framegame_bones.gd")
const _Commit = preload("res://addons/glance_commons/features/framegame/framegame_commit.gd")

## Travel further than this off the facing is a strafe or backpedal: not led.
const LEAD_RANGE_DEG: float = 35.0
## The most the hips turn ahead of the rig's facing.
const MAX_LEAD_DEG: float = 20.0
## The hips hold until the travel is this far off (or past the dwell band for the dwell time).
const DEADBAND_DEG: float = 4.0
const DWELL_DEG: float = 1.5
const DWELL_TIME: float = 0.1
## The step: travel, landed (on 1s).
const MOVE_SHAPE: PackedFloat32Array = [0.6, 1.0]

var hip_bone: String = ""
var counter_bone: String = ""

var _hip: int = -1
var _counter: int = -1
var _resolved: bool = false
var _lead = _Commit.new()


func reset_layer() -> void:
	_lead.reset()


## The hips' committed lead ahead of the rig's facing (radians, + = left). Other layers read it.
func shown() -> float:
	return _lead.shown


func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or motion == null or not motion.update(skel):
		return
	if not _resolved:
		_hip = skel.find_bone(hip_bone)
		_counter = skel.find_bone(counter_bone)
		_resolved = true
	if motion.just_resumed:
		reset_layer()
	var target: float = 0.0
	var flat: Vector2 = Vector2(motion.velocity.x, motion.velocity.z)
	if motion.moving and motion.grounded and flat.length_squared() > 0.0001:
		var off: float = wrapf(atan2(flat.x, flat.y) - atan2(motion.forward.x, motion.forward.z), -PI, PI)
		if absf(off) < deg_to_rad(LEAD_RANGE_DEG):
			target = clampf(off, -deg_to_rad(MAX_LEAD_DEG), deg_to_rad(MAX_LEAD_DEG))
	var a: float = _lead.update(target, deg_to_rad(DEADBAND_DEG), deg_to_rad(DWELL_DEG), DWELL_TIME,
			motion.dt, motion.tick, MOVE_SHAPE)
	if absf(a) < 0.0001 or _hip < 0:
		return
	var up_skel: Vector3 = motion.to_skel * Vector3.UP
	_Bones.rotate_bone(skel, _hip, up_skel * a)
	_Bones.rotate_bone(skel, _counter, up_skel * -a)
	motion.dirty = true
