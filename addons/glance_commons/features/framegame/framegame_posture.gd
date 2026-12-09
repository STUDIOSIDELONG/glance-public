extends "res://addons/glance_commons/features/framegame/framegame_layer.gd"
## [FRAMEGAME 2026-12-08] Body language on top of the base animations: comfortable, alert, knows where
## he is. Small constant offsets, no motion of their own (no sway at rest):
## - core: the lower spine relaxes forward a touch (a slight curve), the chest lifts back above it so
##   the upper body sits upright, the neck takes the difference back so the head stays level, and the
##   shoulders settle down a little;
## - ready legs: standing (idle or guard), the hips sit a little lower over bent knees, weight centred;
## - proactive feet: while the torso's aim drifts toward its next turn (`aim_pending`, Callable ->
##   radians still to go, + = left; framegame_body_aim.gd), the hips load toward that side before the
##   chest commits, so the feet and hips lead and the chest follows as a block.
## The hip offsets ease in per frame (READY_RATE) and are weighted by `ground_weight` (the foot IK's own
## weight while grounded), so the foot IK keeps the feet planted and bends the knees under them.

const _Bones = preload("res://addons/glance_commons/features/framegame/framegame_bones.gd")

## Core (degrees): forward pitch on the lower spine, back pitch on the chest (net: upright), and the
## shoulders' drop.
const SPINE_RELAX_DEG: float = 4.0
const CHEST_LIFT_DEG: float = 6.0
const SHOULDER_SETTLE_DEG: float = 3.0
## Ready stance: how far the hips sit down while standing (metres).
const READY_DROP: float = 0.03
## Weight shift toward the pending aim at full load (metres), and the pending turn that is full load.
const SHIFT_DISTANCE: float = 0.025
const SHIFT_FULL_DEG: float = 12.0
## Share of the remaining gap the hip offsets close per second (exponential).
const READY_RATE: float = 10.0

var spine_bone: String = ""
var chest_bone: String = ""
var neck_bone: String = ""
var hip_bone: String = ""
## Left and right shoulder bones (the left one drops with the opposite roll).
var shoulder_l: String = ""
var shoulder_r: String = ""
var ground_weight: Callable = Callable()
var aim_pending: Callable = Callable()

var _spine: int = -1
var _chest: int = -1
var _neck: int = -1
var _hip: int = -1
var _sh_l: int = -1
var _sh_r: int = -1
var _resolved: bool = false
var _drop: float = 0.0
var _shift: float = 0.0


func reset_layer() -> void:
	_drop = 0.0
	_shift = 0.0


func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or motion == null or not motion.update(skel):
		return
	if not _resolved:
		_spine = skel.find_bone(spine_bone)
		_chest = skel.find_bone(chest_bone)
		_neck = skel.find_bone(neck_bone)
		_hip = skel.find_bone(hip_bone)
		_sh_l = skel.find_bone(shoulder_l)
		_sh_r = skel.find_bone(shoulder_r)
		_resolved = true
	if motion.just_resumed:
		reset_layer()
	# Core. up x forward tips the top of a bone forward.
	var pitch_axis: Vector3 = motion.to_skel * Vector3.UP.cross(motion.forward)
	_Bones.rotate_bone(skel, _spine, pitch_axis * deg_to_rad(SPINE_RELAX_DEG))
	_Bones.rotate_bone(skel, _chest, pitch_axis * -deg_to_rad(CHEST_LIFT_DEG))
	_Bones.rotate_bone(skel, _neck, pitch_axis * deg_to_rad(CHEST_LIFT_DEG - SPINE_RELAX_DEG))
	# A turn about the forward axis drops the right side; the left shoulder takes the opposite turn.
	var roll_axis: Vector3 = motion.to_skel * motion.forward
	_Bones.rotate_bone(skel, _sh_r, roll_axis * deg_to_rad(SHOULDER_SETTLE_DEG))
	_Bones.rotate_bone(skel, _sh_l, roll_axis * -deg_to_rad(SHOULDER_SETTLE_DEG))
	# Ready legs.
	var w: float = 0.0
	if motion.grounded and ground_weight.is_valid():
		w = clampf(float(ground_weight.call()), 0.0, 1.0)
	var standing: bool = not motion.moving
	var drop_t: float = -READY_DROP * w if standing else 0.0
	var shift_t: float = 0.0
	if standing and aim_pending.is_valid():
		shift_t = clampf(float(aim_pending.call()) / deg_to_rad(SHIFT_FULL_DEG), -1.0, 1.0) * SHIFT_DISTANCE * w
	var k: float = 1.0 - exp(-READY_RATE * maxf(motion.dt, 0.0))
	_drop += (drop_t - _drop) * k
	_shift += (shift_t - _shift) * k
	# + pending = a turn to the left: the weight goes onto the left foot (-right).
	var offset: Vector3 = Vector3(0.0, _drop, 0.0) - motion.right * _shift
	# Idle acting: the hips are only placed while the arbiter gives this layer the PELVIS (a parry
	# window's stance owns it); the offsets keep easing either way, so the hand-back does not pop.
	if may_write(_Arbiter.Group.PELVIS):
		_Bones.translate_bone(skel, _hip, motion.to_skel * (offset / motion.skel_scale))
	motion.dirty = true
