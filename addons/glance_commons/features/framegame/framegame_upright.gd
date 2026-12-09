extends "res://addons/glance_commons/features/framegame/framegame_layer.gd"
## [FRAMEGAME 2026-12-08] The chest leads, solved TOP-DOWN ("the upper body should be deciding the path
## down to the pelvis"; round 6's bottom-up shares still let the hips drive the chest). Each frame the
## chest is SET to the attitude it should have, then the lower spine bends to connect it to wherever the
## hips are: the stride's hip roll, pitch, twist and bob go into the lower spine, and the chest rides
## above them nearly still, upright, light on its feet. Zoned in.
##
## What the chest should be keeps his designed attitude. Measured BEFORE any framegame body layer writes
## (the rig's authored-pose snapshot (motion `authored_pose`, taken by the body block's opening guard)), in the character's own frame (so a body turn is
## never mistaken for a tilt): the chest's own tilt (its up, pitch and roll) is split into its held
## part (eased once per drawing, CHEST_HOLD_TIME: a rush lean, a crouch, an attack's set lean) and its
## quick part (whatever rocks it within a stride, a jolt). The chest's target is its authored
## orientation with only that quick tilt taken out; its yaw (the aim, the stride's shoulder twist)
## stays as authored. [OVERNIGHT 2026-12-08] Round 7 took the PELVIS's quick part out of the chest
## instead, but the walk clips already counter the hips in the spine (the authored chest is steady
## while the pelvis rocks), so that put the hips' rock back into the chest, inverted: a 5 deg chest
## pitch wobble on a straight walk where the shipped chest held within 1 deg.
## Every later layer's deliberate lean (turn bank, dash lean, balance, posture, breath) and the aim
## turns are drawn after this, on top of the steady chest. Neck and head finish on top
## (framegame_head_steady.gd); the arms ride the chest.
##
## The lower spine bones take shares of the chest's correction (`spine_share`), the chest the rest, each
## bone at most MAX_BEND_DEG, so the spine bends smoothly and never kinks. The chest's height is
## steadied too: the quick part of the hips' bob is taken back in the lower spine (BOB_SHARE, at most
## MAX_BOB).
##
## Caught off guard: a hard landing or a dash (framegame_motion.gd events) lets go for a drawing or two
## (GUARD_SHAPE) so the hit shows through the chest, then it takes hold again. A stop lets go for the
## stop clip's follow-through (STOP_SHAPE). Everything it reads
## changes on drawings only (the clips are retimed onto the drawing clock, the held attitude eases per
## drawing), so it steps with the drawings and never wobbles.

const _Bones = preload("res://addons/glance_commons/features/framegame/framegame_bones.gd")
const _Drawn = preload("res://addons/glance_commons/features/framegame/framegame_drawn.gd")
const _Motion = preload("res://addons/glance_commons/features/framegame/framegame_motion.gd")

## Time constant (seconds) of the chest's held tilt and the pelvis's held height, eased once per drawing.
const CHEST_HOLD_TIME: float = 0.35
## The most any one bone bends for the correction.
const MAX_BEND_DEG: float = 20.0
## Share of the hips' quick bob the lower spine takes back, and its cap (metres).
const BOB_SHARE: float = 0.6
const MAX_BOB: float = 0.03
## Caught off guard: the hold drops this much (1 = lets go entirely) on a hard landing or a dash,
## drawing by drawing.
const GUARD_SHAPE: PackedFloat32Array = [1.0, 0.6]
const GUARD_DROP: float = 0.7
const GUARD_LAND_SPEED: float = 6.0
## Coming to a stop: the hold lets go this much, drawing by drawing, so the stop clip's follow-through
## (the upper body carrying forward, then settling) shows, then it takes hold again.
const STOP_SHAPE: PackedFloat32Array = [1.0, 1.0, 1.0, 1.0, 0.6, 0.3]

var pelvis_bone: String = ""
## Lower spine bones between the pelvis and the chest, root to tip, and each one's share of the chest's
## correction (the chest takes what is left).
var spine_bones: PackedStringArray = PackedStringArray()
var spine_share: PackedFloat32Array = PackedFloat32Array()
var chest_bone: String = ""

var _pelvis: int = -1
var _spine: PackedInt32Array = PackedInt32Array()
var _chest: int = -1
var _held_up: Vector3 = Vector3.UP              # chest held up direction (skeleton space)
var _up_local: Vector3 = Vector3.UP             # the chest's up in its own bone frame (from its rest)
var _held_y: float = 0.0
var _intent: Quaternion = Quaternion.IDENTITY # chest target orientation (skeleton space)
var _bob: float = 0.0
var _primed: bool = false
var _resolved: bool = false
var _measured_frame: int = -1
var _guard = _Drawn.new()


func reset_layer() -> void:
	_primed = false
	_guard.reset()


func _resolve(skel: Skeleton3D) -> void:
	if _resolved:
		return
	_pelvis = skel.find_bone(pelvis_bone)
	_spine = _Bones.resolve(skel, spine_bones)
	_chest = skel.find_bone(chest_bone)
	if _chest >= 0:
		_up_local = (_rot_rest(skel, _chest).inverse() * Vector3.UP).normalized()
	_resolved = true


func _rot_rest(skel: Skeleton3D, bone: int) -> Quaternion:
	return skel.get_bone_global_rest(bone).basis.orthonormalized().get_rotation_quaternion()


func _rot(skel: Skeleton3D, bone: int) -> Quaternion:
	return skel.get_bone_global_pose(bone).basis.orthonormalized().get_rotation_quaternion()


## Reads the authored attitude from the motion's snapshot, once per frame (the layer's own first step).
func _measure() -> void:
	_measured_frame = -1
	if _pelvis < 0 or _chest < 0 or not motion.has_authored():
		return
	if motion.just_resumed:
		reset_layer()
	var c: Quaternion = motion.authored_pose(_chest).basis.orthonormalized().get_rotation_quaternion()
	var up: Vector3 = (c * _up_local).normalized()
	var py: float = motion.authored_pose(_pelvis).origin.y
	if not _primed:
		_held_up = up
		_held_y = py
		_primed = true
	elif motion.draw_tick:
		var k: float = 1.0 - exp(-_Motion.EXPOSURE * _Motion.EXPOSURES_PER_DRAWING / CHEST_HOLD_TIME)
		_held_up = _held_up.slerp(up, k).normalized()
		_held_y = lerpf(_held_y, py, k)
	# The chest's quick tilt, taken back out: the shortest turn from its up now onto its held up (no
	# twist about the up, so the authored yaw stays).
	_intent = (Quaternion(up, _held_up) * c).normalized()
	_bob = (py - _held_y) * motion.skel_scale
	_measured_frame = Engine.get_process_frames()


func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or motion == null or not motion.update(skel):
		return
	_resolve(skel)
	_measure()
	if motion.draw_tick:
		if (motion.ev_landed and motion.impact_speed > GUARD_LAND_SPEED) or motion.ev_jolt:
			_guard.accent(Vector3(GUARD_DROP, 0.0, 0.0), GUARD_SHAPE)
		elif motion.ev_run_stop:
			# [OVERNIGHT 2026-12-08] Coming to a stop the clip carries the upper body forward and settles
			# it (follow-through); holding the tilt flattened that into a dead stop. Let go for the stop.
			_guard.accent(Vector3(1.0, 0.0, 0.0), STOP_SHAPE)
		_guard.draw(Vector3.ZERO, 1.0)
	if _measured_frame != Engine.get_process_frames():
		return
	var hold: float = clampf(1.0 - _guard.shown.x, 0.0, 1.0)
	if hold <= 0.0:
		return
	var cap: float = deg_to_rad(MAX_BEND_DEG)
	# Top-down: the whole correction the chest needs, then the lower spine bones take their shares of it
	# (each turn re-measured, as it moves the chest), and the chest takes what is left.
	for i in _spine.size():
		if _spine[i] < 0:
			continue
		_turn(skel, _spine[i], _need(skel) * spine_share[i] * hold, cap)
	_turn(skel, _chest, _need(skel) * hold, cap)
	# Steady height: the lower spine takes back the quick part of the hips' bob.
	if _spine.size() > 0 and _spine[0] >= 0:
		var lift: float = clampf(-_bob * BOB_SHARE * hold, -MAX_BOB, MAX_BOB)
		_Bones.translate_bone(skel, _spine[0], Vector3(0.0, lift / motion.skel_scale, 0.0))
	motion.dirty = true


## Rotation vector (skeleton space) still taking the chest from where it is onto its target.
func _need(skel: Skeleton3D) -> Vector3:
	var q: Quaternion = (_intent * _rot(skel, _chest).inverse()).normalized()
	if q.w < 0.0:
		q = -q
	var angle: float = q.get_angle()
	if angle < 0.00001:
		return Vector3.ZERO
	return q.get_axis().normalized() * angle


func _turn(skel: Skeleton3D, bone: int, rv: Vector3, cap: float) -> void:
	var angle: float = rv.length()
	if angle < 0.00001:
		return
	_Bones.rotate_bone(skel, bone, rv * (minf(angle, cap) / angle))
