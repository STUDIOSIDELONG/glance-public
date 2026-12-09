extends "res://addons/glance_commons/features/framegame/framegame_layer.gd"
## [FRAMEGAME 2026-12-08] The focused, upright head ("Iron Man it", round 5: "loopy and slow", "keep
## the head upright"). The head's ONE owner (pose arbiter HEAD group); two steps, the last head writes
## of the body block:
## - Look: the head's look DIRECTION (yaw and pitch together, shortest path, never an arc) eases onto
##   its target through two short stages (STAGE_TIME each: about one drawing behind the chest, then a
##   firm settle; critically-damped-like, no overshoot), every rendered frame and NOT on the drawing
##   clock. Out of combat the target is the head's look as the animation and the rig's own aim left it,
##   read from the rig's authored-pose snapshot (motion `authored_pose`, before any framegame body layer
##   wrote), so the "looking off" offset is kept and nothing here feeds back. The gaze target is picked
##   by priority in `aim_point` (on the driller: the shield he targets or blocks > a lock > the
##   crosshair; null = the look-off above), used while `combat` (Callable -> bool) says so. This step
##   swings the head's facing onto the look by the shortest turn, shared down the neck chain (`share`).
## - Righting reflex (framegame_head_level.gd, the FINAL add on the head, after every head writer):
##   rolls the head about its facing so its up stays world up (eye line level with the horizon)
##   whatever the torso leans, banks, squashes or slides: roll goes, pitch is only the look's.
## Together they are exactly the one rotation the head used to take (facing, then roll about it), so
## nothing upstream can tip the head.
##
## Hard limits (no outliers, whatever the clip or the camera does): the look's yaw from the chest
## (MAX_FROM_CHEST_DEG), its world pitch (MAX_PITCH_DEG), how far the eased look may trail the target
## (MAX_LAG_DEG) and the whole correction (MAX_CORRECT_DEG).
##
## Facing and up are read through each bone's REST: a bone's forward / up are its rest-pose global basis
## carried onto the rig's forward axis and skeleton up, so any rig orientation works.

const _Bones = preload("res://addons/glance_commons/features/framegame/framegame_bones.gd")

## Each easing stage's time constant (seconds): short, so the head arrives just after the body.
const STAGE_TIME: float = 0.04
## How far the eased look may trail its target.
const MAX_LAG_DEG: float = 30.0
## The look's yaw from the chest, at most (it can never face the camera behind him).
const MAX_FROM_CHEST_DEG: float = 65.0
## The look's world pitch, at most, up or down.
const MAX_PITCH_DEG: float = 45.0
## The whole correction this layer may apply in one frame (the head never snaps through itself).
const MAX_CORRECT_DEG: float = 75.0
## A facing flatter than this (horizontal length) has no usable yaw for the chest limit.
const MIN_FLAT: float = 0.3

## Neck chain, root to tip, and each bone's share of the turn (sum to 1). The last one is the head.
var bones: PackedStringArray = PackedStringArray()
var share: PackedFloat32Array = PackedFloat32Array()
## The bone the look's yaw is limited against (the chest).
var chest_bone: String = ""
## The rig's forward axis in skeleton space (the driller faces -Z).
var forward_axis: Vector3 = Vector3(0.0, 0.0, -1.0)
var combat: Callable = Callable()
var aim_point: Callable = Callable()

var _idx: PackedInt32Array = PackedInt32Array()
var _head: int = -1
var _chest: int = -1
var _head_fwd: Vector3 = Vector3.ZERO    # head-local forward (from its rest)
var _head_up: Vector3 = Vector3.ZERO     # head-local up (from its rest)
var _chest_fwd: Vector3 = Vector3.ZERO
var _resolved: bool = false
var _primed: bool = false
var _s1: Vector3 = Vector3.FORWARD
var _s2: Vector3 = Vector3.FORWARD
var _target_ok: bool = false
## The frame this layer last set the look (the righting step follows only then).
var looked_frame: int = -1


func reset_layer() -> void:
	_primed = false
	_target_ok = false


func _resolve(skel: Skeleton3D) -> void:
	if _resolved:
		return
	_idx = _Bones.resolve(skel, bones)
	_head = _idx[_idx.size() - 1] if _idx.size() > 0 else -1
	_chest = skel.find_bone(chest_bone)
	if _head >= 0:
		var rest: Basis = skel.get_bone_global_rest(_head).basis.inverse()
		_head_fwd = (rest * forward_axis).normalized()
		_head_up = (rest * Vector3.UP).normalized()
	if _chest >= 0:
		_chest_fwd = (skel.get_bone_global_rest(_chest).basis.inverse() * forward_axis).normalized()
	_resolved = true


## World direction of a bone-local axis, through the rig's INTERPOLATED transform (framegame_motion.gd):
## the eased look is what renders, so a body turning between physics ticks never steps the head.
func _world(skel: Skeleton3D, bone: int, local: Vector3) -> Vector3:
	return (motion.to_skel.transposed() * (skel.get_bone_global_pose(bone).basis * local)).normalized()


## Eases the look one frame from the authored pose (the motion's snapshot); the layer's own first step.
func _measure(skel: Skeleton3D) -> void:
	_target_ok = false
	if _head < 0 or not motion.has_authored():
		return
	if motion.just_resumed:
		_primed = false
	var raw: Vector3
	var fight: bool = combat.is_valid() and combat.call() == true
	var point = aim_point.call() if fight and aim_point.is_valid() else null
	if point is Vector3:
		var from: Vector3 = skel.global_transform * motion.authored_pose(_head).origin
		raw = (point as Vector3) - from
		if raw.length_squared() < 0.01:
			return
		raw = raw.normalized()
	else:
		raw = (motion.to_skel.transposed() * (motion.authored_pose(_head).basis * _head_fwd)).normalized()
	if not _primed:
		_s1 = raw
		_s2 = raw
		_primed = true
	var k: float = 1.0 - exp(-maxf(motion.dt, 0.0) / STAGE_TIME)
	_s1 = _trail(_s1.slerp(raw, k), raw)
	_s2 = _trail(_s2.slerp(_s1, k), raw)
	_target_ok = true


## `v` pulled to within MAX_LAG_DEG of `raw` (a fast flick drags the look, never leaves it).
func _trail(v: Vector3, raw: Vector3) -> Vector3:
	var ang: float = v.angle_to(raw)
	var cap: float = deg_to_rad(MAX_LAG_DEG)
	if ang > cap:
		v = raw.slerp(v, cap / ang)
	return v.normalized()


func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or motion == null or not motion.update(skel):
		return
	_resolve(skel)
	_measure(skel)
	if not _target_ok or _head < 0:
		return
	looked_frame = Engine.get_process_frames()
	# The look, limited: yaw against the chest, pitch against the horizon.
	var yaw: float = atan2(_s2.x, _s2.z)
	var pitch: float = clampf(asin(clampf(_s2.y, -1.0, 1.0)), -deg_to_rad(MAX_PITCH_DEG), deg_to_rad(MAX_PITCH_DEG))
	if _chest >= 0:
		var c: Vector3 = _world(skel, _chest, _chest_fwd)
		if Vector2(c.x, c.z).length() >= MIN_FLAT:
			var chest_yaw: float = atan2(c.x, c.z)
			var lim: float = deg_to_rad(MAX_FROM_CHEST_DEG)
			yaw = chest_yaw + clampf(wrapf(yaw - chest_yaw, -PI, PI), -lim, lim)
	var want: Vector3 = Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
	# Where the head faces now (every other layer included) onto the look, by the shortest turn; the
	# roll about the facing is the righting step's (framegame_head_level.gd).
	var now_fwd: Vector3 = _world(skel, _head, _head_fwd)
	if now_fwd.dot(want) < -0.9999:
		return
	_turn_chain(skel, Quaternion(now_fwd, want))


## Turns the neck chain (shares) by the world rotation `q`, at most MAX_CORRECT_DEG.
func _turn_chain(skel: Skeleton3D, q: Quaternion) -> void:
	var s: Quaternion = motion.to_skel.get_rotation_quaternion()
	var qs: Quaternion = (s * q * s.inverse()).normalized()
	if qs.w < 0.0:
		qs = -qs
	var angle: float = minf(qs.get_angle(), deg_to_rad(MAX_CORRECT_DEG))
	if angle < 0.0001:
		return
	var rv: Vector3 = qs.get_axis().normalized() * angle
	for i in _idx.size():
		_Bones.rotate_bone(skel, _idx[i], rv * share[i])
	motion.dirty = true


## Orthonormal frame with `fwd` as its forward and `up` (kept as close as it can) as its up.
func _frame(fwd: Vector3, up: Vector3) -> Basis:
	var f: Vector3 = fwd.normalized()
	var r: Vector3 = f.cross(up)
	if r.length_squared() < 0.000001:
		r = f.cross(Vector3.FORWARD if absf(f.y) < 0.9 else Vector3.RIGHT)
	r = r.normalized()
	return Basis(r, f.cross(r) * -1.0, f)
