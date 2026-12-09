extends "res://addons/glance_commons/features/framegame/framegame_layer.gd"
## [FRAMEGAME 2026-12-08] Body to the crosshair, pose to pose. The chest and both arms face the
## crosshair's aim point (not the camera's forward: with a shoulder camera those differ) and the head
## and neck keep their own look (he can look off one way while his body is committed the other).
##
## Decision model (framegame_commit.gd), not a chase: the torso HOLDS a committed aim until the aim
## point has clearly left it (AIM_DEADBAND_DEG, or AIM_DWELL_DEG for AIM_DWELL_TIME), then makes one
## move as a block: fast travel, then the new aim, held (a big turn alone carries one small overshoot
## drawing). Mouse jitter never moves it. The head is not led here: framegame_head_steady.gd brings it
## round last and smoothly (round 3's head lead read as the head flopping).
## The committed aim is a WORLD heading, not an angle off the feet: when the feet step round under
## him (turn in place), the chest stays on what it is aiming at instead of being carried round with
## them. Held relative to the feet, a half turn swung the chest past the new facing and held it there.
##
## The rig's own torso turn (on the driller, the aim offset) chases the camera every frame; while this
## layer is on it REPLACES that turn: it takes back what the aim offset applied (`applied_yaw`, spread
## by `applied_weights` over pelvis/spine/chest) and puts the committed aim on the two twist bones
## (spine, chest) instead. The hips keep, in the world, the turn the rig had given them at the hand-over
## and never follow the aim's per-frame chase after it (a planted base: the legs never twist with
## the aim). Past the twist limit the existing turn-in-place steps the feet round. Nothing is measured
## from the animated pose, so the clip's own motion is kept and nothing can feed back on itself.

const _Bones = preload("res://addons/glance_commons/features/framegame/framegame_bones.gd")
const _Commit = preload("res://addons/glance_commons/features/framegame/framegame_commit.gd")

## The torso holds until the aim is this far off, or past the dwell band for the dwell time.
const AIM_DEADBAND_DEG: float = 12.0
const AIM_DWELL_DEG: float = 4.0
const AIM_DWELL_TIME: float = 0.25
## One move, drawing by drawing on 1s (share of the way to the new aim): travel, the new aim. No
## anticipation counter-turn and no overshoot: the chest is the core and lands dead on.
const MOVE_SHAPE: PackedFloat32Array = [0.6, 1.0]
## A move longer than BIG_MOVE_DEG is a big turn: one small committed overshoot drawing.
const BIG_MOVE_SHAPE: PackedFloat32Array = [0.6, 1.06, 1.0]
const BIG_MOVE_DEG: float = 35.0
## An aim further behind the feet than this is ambiguous (left and right are both nearly half a turn):
## the torso twists toward the side the feet are turning, or the side it was already on, instead of
## flipping side on noise.
const BEHIND_DEG: float = 135.0

var aim_point: Callable = Callable()
var enabled: Callable = Callable()
## Callable -> float: world yaw the rig's own torso turn applied this frame (+ = left).
var applied_yaw: Callable = Callable()
## Callable -> Vector3: that turn's per-bone weights (pelvis, spine, chest; they sum to 1).
var applied_weights: Callable = Callable()
## Callable -> float: the most the whole torso may twist from the body's facing (radians).
var twist_limit: Callable = Callable()
var pelvis_bone: String = ""
## The two twist bones (the rig turn's spine and chest bones) and their shares of the aim (sum to 1).
var twist_bones: PackedStringArray = PackedStringArray()
var twist_share: PackedFloat32Array = PackedFloat32Array()
## The head chain and its shares of the counter-turn (sum to 1, so the head keeps its world look).
var counter_bones: PackedStringArray = PackedStringArray()
var counter_share: PackedFloat32Array = PackedFloat32Array()
## The bone whose position the aim is measured from (the chest).
var pivot_bone: String = ""

var _pelvis: int = -1
var _twist_idx: PackedInt32Array = PackedInt32Array()
var _counter_idx: PackedInt32Array = PackedInt32Array()
var _pivot: int = -1
var _resolved: bool = false
var _aim = _Commit.new()
var _on: bool = false
var _applied: float = 0.0
var _pending: float = 0.0
var _side: float = 0.0   # the side (+1 left, -1 right) the last twist was on; 0 = straight ahead
var _body_yaw: float = 0.0   # the feet's world heading this frame
## The hips' world heading, set at the hand-over from where the rig's own turn had them. Taking that
## turn back (the hips to 0 off the feet) stepped the hips about 17 deg AWAY from his look a second
## after a run-stop-turn: the legs undid a turn they had made. Held while planted; while travelling
## the hips face the feet (the leg lead puts them on the travel).
var _hip_world: float = 0.0


func reset_layer() -> void:
	_aim.reset()
	_on = false
	_side = 0.0


## How far the torso still has to go to reach the aim (radians, + = left): while holding, the drift
## building toward the next commit; while moving, the rest of the move. The posture layer loads the
## feet toward it before the chest commits. 0 while off.
func pending() -> float:
	if not _on:
		return 0.0
	return (_aim.goal - _aim.shown) if _aim.moving() else _pending


## The world heading the chest shows this frame (the committed aim, stepped, within the twist limit;
## the motion's yaw convention), NAN while off. Layers later in the stack read it after this one drew.
func shown_heading() -> float:
	return _body_yaw + _twist(_aim.shown, false) if _on else NAN


## How far this layer moves the chest from where the rig's own turn put it, at the END of the current
## move (other layers aim against the committed pose, never against a move in flight). 0 while off.
func chest_change_goal() -> float:
	return _twist(_aim.goal, false) - _applied if _on else 0.0


func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or motion == null or not motion.update(skel):
		_on = false
		return
	if not _resolved:
		_pelvis = skel.find_bone(pelvis_bone)
		_twist_idx = _Bones.resolve(skel, twist_bones)
		_counter_idx = _Bones.resolve(skel, counter_bones)
		_pivot = skel.find_bone(pivot_bone)
		_resolved = true
	if motion.just_resumed:
		reset_layer()
	_applied = float(applied_yaw.call()) if applied_yaw.is_valid() else 0.0
	var want = _want(skel)
	if want == null or _twist_idx.size() != 2:
		_on = false
		return
	_body_yaw = atan2(motion.forward.x, motion.forward.z)
	var w: Vector3 = applied_weights.call() if applied_weights.is_valid() else Vector3(0.0, 0.0, 1.0)
	if not _on:
		# Take over from exactly where the rig's own turn has the torso and hips: no pop on the hand-over.
		_aim.reset(_body_yaw + _applied)
		_hip_world = _body_yaw + _applied * w.x
		_on = true
	if motion.moving:
		_hip_world = _body_yaw
	var target: float = _aim.held + wrapf(float(want) - _aim.held, -PI, PI)
	_pending = target - _aim.held
	var c: float = _twist(_aim.update(target, deg_to_rad(AIM_DEADBAND_DEG), deg_to_rad(AIM_DWELL_DEG),
			AIM_DWELL_TIME, motion.dt, motion.tick, MOVE_SHAPE, BIG_MOVE_SHAPE, deg_to_rad(BIG_MOVE_DEG)), true)
	var a: float = _applied
	var up_skel: Vector3 = motion.to_skel * Vector3.UP
	# Cumulative yaw (world, down the chain) the rig's turn left at pelvis, spine, chest, and what this
	# layer wants there: the held hip heading at the pelvis, then the committed aim shared over spine and
	# chest. Each bone takes its own local step of the difference.
	var limit: float = float(twist_limit.call()) if twist_limit.is_valid() else PI * 0.5
	var hip: float = clampf(wrapf(_hip_world - _body_yaw, -PI, PI), -limit, limit)
	var d_pelvis: float = hip - a * w.x
	var d_spine: float = (c * twist_share[0] - a * (w.x + w.y)) - d_pelvis
	var d_chest: float = (c - a) - d_pelvis - d_spine
	_Bones.rotate_bone(skel, _pelvis, up_skel * d_pelvis)
	_Bones.rotate_bone(skel, _twist_idx[0], up_skel * d_spine)
	_Bones.rotate_bone(skel, _twist_idx[1], up_skel * d_chest)
	# The head keeps where the rig's turn had it (framegame_head_steady.gd then eases it round).
	var head_change: float = -(c - a)
	for i in _counter_idx.size():
		_Bones.rotate_bone(skel, _counter_idx[i], up_skel * (head_change * counter_share[i]))
	motion.dirty = true


## A world heading as the torso twist off the feet (+ = left), within the twist limit. `track` = this
## frame's draw (remembers the side; a goal query must not).
func _twist(world: float, track: bool) -> float:
	var limit: float = float(twist_limit.call()) if twist_limit.is_valid() else PI * 0.5
	var rel: float = wrapf(world - _body_yaw, -PI, PI)
	if absf(rel) > deg_to_rad(BEHIND_DEG):
		var side: float = signf(motion.yaw_rate) if motion.turning() else _side
		if side != 0.0 and signf(rel) != side:
			rel += side * TAU
	if track:
		_side = signf(rel)
	return clampf(rel, -limit, limit)


## The world heading the torso should commit to (radians, the motion's yaw convention), or null = off.
func _want(skel: Skeleton3D):
	if not enabled.is_valid() or enabled.call() != true or not aim_point.is_valid() or _pivot < 0:
		return null
	var point = aim_point.call()
	if not (point is Vector3):
		return null
	if not motion.has_authored():
		return null
	# Aimed from where the animation put the body (the authored snapshot), never a layer's output.
	var from: Vector3 = skel.global_transform * motion.authored_pose(_pivot).origin
	var to: Vector3 = (point as Vector3) - from
	to.y = 0.0
	if to.length_squared() < 0.01:
		return null
	return atan2(to.x, to.z)
