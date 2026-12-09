extends "res://addons/glance_commons/features/framegame/framegame_layer.gd"
## [FRAMEGAME 2026-12-09, LOOK-SUPPORT] The upper body backs the head's look. Owner: in a dash (and a
## run or walk) while he looks left or right, the head turned to the look but the chest stayed on the
## travel line, so he craned his neck (measured: dash looking 90 deg right, head 62 deg off travel, chest
## 3 deg). Now the spine and chest take a share of the look's yaw off the chest, growing up the chain
## (SPINE less, CHEST more); the neck and head keep the rest, so the head never sits far off the chest.
## The pelvis and legs are not touched: they stay on the travel line (the leg lead).
##
## One decisive turn, not a chase (framegame_commit.gd): the chest holds until the look has clearly
## moved (SUPPORT_DEADBAND_DEG, or past SUPPORT_DWELL_DEG for SUPPORT_DWELL_TIME), then plays
## MOVE_SHAPE on the drawing clock (a small anticipation the other way, travel, the new turn held).
## The head chain is counter-turned by the same amount, so the head keeps its world look here and
## framegame_head_steady.gd (the head's owner) still sets it.
##
## Stands down wherever the torso already has an aim owner or a stronger pose: the camera body aim
## (framegame_body_aim.gd, `stand_down`), the guard, lock-on, lance attacks (`suppressed`), and any
## chest owner above `max_owner_priority` in the pose arbiter (the guard stance, the parry). It does run
## under the rig's soft gaze at a nearby subject. Comes back in to 0 the same committed way.

const _Bones = preload("res://addons/glance_commons/features/framegame/framegame_bones.gd")
const _Commit = preload("res://addons/glance_commons/features/framegame/framegame_commit.gd")

## Share of the look's yaw off the chest that the spine and chest take together.
const SUPPORT_SHARE: float = 0.6
## The most the spine and chest turn for the look, together (the pelvis is the base under it).
const MAX_SUPPORT_DEG: float = 45.0
## A look nearer the chest than this needs no support (the head alone reads natural).
const FREE_LOOK_DEG: float = 15.0
## Commit bands: past the deadband at once, past the dwell band for the dwell time.
const SUPPORT_DEADBAND_DEG: float = 10.0
const SUPPORT_DWELL_DEG: float = 4.0
const SUPPORT_DWELL_TIME: float = 0.2
## Drawings of one move (share of the way from old to new): anticipation, travel, the new turn.
const MOVE_SHAPE: PackedFloat32Array = [-0.08, 0.6, 1.0]

## The twist bones (spine, chest) and their shares of the support turn (sum to 1, growing up the chain).
var twist_bones: PackedStringArray = PackedStringArray()
var twist_share: PackedFloat32Array = PackedFloat32Array()
## The head chain and its shares of the counter-turn (sum to 1; the head keeps its world look).
var counter_bones: PackedStringArray = PackedStringArray()
var counter_share: PackedFloat32Array = PackedFloat32Array()
## The chest bone the look is measured against.
var chest_bone: String = ""
## The head's owner layer (framegame_head_steady.gd): its gaze rules pick the look this follows.
var head: Node = null
## Callable -> bool: the torso has another aim owner this frame (the camera body aim).
var stand_down: Callable = Callable()
## Callable -> bool: a state that owns the torso (guard, lock-on, lance attacks).
var suppressed: Callable = Callable()
## The highest arbiter priority on the chest the support still adds under.
var max_owner_priority: int = 50
## Readout for probes (nothing in the game reads it): the support turn drawn this frame, degrees.
var readout: String = ""

var _twist: PackedInt32Array = PackedInt32Array()
var _counter: PackedInt32Array = PackedInt32Array()
var _chest: int = -1
var _chest_fwd: Vector3 = Vector3.ZERO
var _resolved: bool = false
var _turn = _Commit.new()


func reset_layer() -> void:
	_turn.reset()


func _resolve(skel: Skeleton3D) -> void:
	if _resolved:
		return
	_twist = _Bones.resolve(skel, twist_bones)
	_counter = _Bones.resolve(skel, counter_bones)
	_chest = skel.find_bone(chest_bone)
	if _chest >= 0:
		_chest_fwd = (skel.get_bone_global_rest(_chest).basis.inverse() * head.forward_axis).normalized()
	_resolved = true


func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or motion == null or head == null or not motion.update(skel):
		return
	_resolve(skel)
	if motion.just_resumed:
		reset_layer()
	if _chest < 0 or _twist.size() != 2:
		return
	var want: float = 0.0
	var free: bool = (stand_down.is_valid() and stand_down.call() == true) \
			or (suppressed.is_valid() and suppressed.call() == true) \
			or (motion.arbiter != null and motion.arbiter.owner_priority(_Arbiter.Group.CHEST) > max_owner_priority)
	if not free:
		var look = _look(skel)
		if look != null:
			var c: Vector3 = motion.to_skel.transposed() * (skel.get_bone_global_pose(_chest).basis * _chest_fwd)
			if Vector2(c.x, c.z).length() >= 0.3:
				# Measured against the chest before this layer turns it (the pose resets every frame), so
				# the support never feeds back on itself.
				var off: float = wrapf(float(look) - atan2(c.x, c.z), -PI, PI)
				if absf(off) > deg_to_rad(FREE_LOOK_DEG):
					var lim: float = deg_to_rad(MAX_SUPPORT_DEG)
					want = clampf(off * SUPPORT_SHARE, -lim, lim)
	# Back to 0 when free goes through the same committed move (no pop).
	var shown: float = _turn.update(want, deg_to_rad(SUPPORT_DEADBAND_DEG), deg_to_rad(SUPPORT_DWELL_DEG),
			SUPPORT_DWELL_TIME, motion.dt, motion.tick, MOVE_SHAPE)
	readout = "%.0f" % rad_to_deg(shown)
	if absf(shown) < 0.0001:
		return
	var up_skel: Vector3 = motion.to_skel * Vector3.UP
	_Bones.rotate_bone(skel, _twist[0], up_skel * (shown * twist_share[0]))
	_Bones.rotate_bone(skel, _twist[1], up_skel * (shown * twist_share[1]))
	for i in _counter.size():
		_Bones.rotate_bone(skel, _counter[i], up_skel * (-shown * counter_share[i]))
	motion.dirty = true


## The world yaw of the look the head will take (the head owner's gaze rules), or null.
func _look(skel: Skeleton3D):
	if not motion.has_authored() or head.get("_head") == null or head._head < 0:
		return null
	var h: int = head._head
	var dir: Vector3
	var point = head.aim_point.call() if head.combat.is_valid() and head.combat.call() == true and head.aim_point.is_valid() else null
	if point is Vector3:
		dir = (point as Vector3) - skel.global_transform * motion.authored_pose(h).origin
	else:
		dir = motion.to_skel.transposed() * (motion.authored_pose(h).basis * head._head_fwd)
	if Vector2(dir.x, dir.z).length() < 0.01:
		return null
	return atan2(dir.x, dir.z)
