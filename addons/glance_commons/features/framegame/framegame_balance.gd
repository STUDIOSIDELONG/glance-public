extends "res://addons/glance_commons/features/framegame/framegame_layer.gd"
## [FRAMEGAME 2026-12-08] Centre-of-weight balance: the body works to stay upright over its feet.
## The centre of mass (`mass_bones` weighted by `mass_weights`: hips, spine, chest, head, and each hand
## carrying its weapon's weight) is measured against the support (the midpoint of `support_bones`, the
## feet) from the pose the animation and the rig's own systems left, BEFORE any framegame body layer
## wrote (the rig's authored-pose snapshot (motion `authored_pose`, taken by the body block's opening guard)): the leans the framegame layers draw on
## purpose (into a dash, a turn) are allowed, and nothing here can feed back on itself.
##
## The upper body leans from `pivot_bone` against the imbalance so the weight comes back over the feet:
## a committed pose (framegame_commit.gd) per axis, holding until it is clearly off, then one decisive
## move on 1s, no overshoot. A big force (a dash start, a hard landing, a hit, a slide start) shows for
## a drawing or two before the righting move lands; nothing is corrected continuously. In the air there
## is no support: the balance lets go the same way. [OVERNIGHT 2026-12-08] Planted only: while he
## travels the feet swap under him every step, so the weight against their midpoint is the stride, not
## an imbalance, and righting it leaned the whole walk back (about 5 deg past the clip, read as lazy).
## The same holds while he strides without travelling (walking into a wall after a dash): the rig says
## so through `striding`.

const _Bones = preload("res://addons/glance_commons/features/framegame/framegame_bones.gd")
const _Commit = preload("res://addons/glance_commons/features/framegame/framegame_commit.gd")

## Height of the upper body's mass over the pivot (metres): converts the weight's offset to a lean.
const MASS_HEIGHT: float = 0.6
## Share of the imbalance the upper body takes back, and its cap.
const CORRECT_SHARE: float = 0.6
const MAX_CORRECT_DEG: float = 8.0
## The righting holds until it is this far off (or past the dwell band for the dwell time).
const DEADBAND_DEG: float = 2.0
const DWELL_DEG: float = 1.0
const DWELL_TIME: float = 0.12
## The righting move: travel, landed (on 1s).
const MOVE_SHAPE: PackedFloat32Array = [0.6, 1.0]

var mass_bones: PackedStringArray = PackedStringArray()
var mass_weights: PackedFloat32Array = PackedFloat32Array()
var support_bones: PackedStringArray = PackedStringArray()
var pivot_bone: String = ""
## Optional: true while the rig drives its legs in a stride even if the body is not travelling (its
## controller still pushing, e.g. into a wall). Without it, planted = not travelling.
var striding: Callable = Callable()

var _mass_idx: PackedInt32Array = PackedInt32Array()
var _support_idx: PackedInt32Array = PackedInt32Array()
var _pivot: int = -1
var _resolved: bool = false
var _ahead = _Commit.new()
var _side = _Commit.new()
var _want_ahead: float = 0.0
var _want_side: float = 0.0
var _measured_frame: int = -1


func reset_layer() -> void:
	_ahead.reset()
	_side.reset()
	_want_ahead = 0.0
	_want_side = 0.0


func _resolve(skel: Skeleton3D) -> void:
	if _resolved:
		return
	_mass_idx = _Bones.resolve(skel, mass_bones)
	_support_idx = _Bones.resolve(skel, support_bones)
	_pivot = skel.find_bone(pivot_bone)
	_resolved = true


## Reads the weight against the feet from the authored pose (motion's snapshot), once per frame.
func _measure() -> void:
	_measured_frame = Engine.get_process_frames()
	_want_ahead = 0.0
	_want_side = 0.0
	if not motion.has_authored():
		_measured_frame = -1
		return
	if motion == null or not motion.grounded or motion.moving or _support_idx.has(-1) or _support_idx.is_empty():
		return
	if striding.is_valid() and striding.call() == true:
		return
	var com: Vector3 = Vector3.ZERO
	var total: float = 0.0
	for i in _mass_idx.size():
		if _mass_idx[i] < 0:
			continue
		com += motion.authored_pose(_mass_idx[i]).origin * mass_weights[i]
		total += mass_weights[i]
	if total <= 0.0:
		return
	var support: Vector3 = Vector3.ZERO
	for b in _support_idx:
		support += motion.authored_pose(b).origin
	support /= float(_support_idx.size())
	# Skeleton space to world directions (the rig's scale carried back to metres).
	var off: Vector3 = motion.to_skel.transposed() * ((com / total - support) * motion.skel_scale)
	var cap: float = deg_to_rad(MAX_CORRECT_DEG)
	var ahead: float = off.dot(motion.forward)
	var side: float = off.dot(motion.right)
	_want_ahead = clampf(-atan(ahead / MASS_HEIGHT) * CORRECT_SHARE, -cap, cap)
	_want_side = clampf(-atan(side / MASS_HEIGHT) * CORRECT_SHARE, -cap, cap)


func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or motion == null or not motion.update(skel):
		return
	_resolve(skel)
	if motion.just_resumed:
		reset_layer()
	_measure()
	var fresh: bool = _measured_frame == Engine.get_process_frames()
	var db: float = deg_to_rad(DEADBAND_DEG)
	var dw: float = deg_to_rad(DWELL_DEG)
	var a: float = _ahead.update(_want_ahead if fresh else 0.0, db, dw, DWELL_TIME, motion.dt, motion.tick, MOVE_SHAPE)
	var s: float = _side.update(_want_side if fresh else 0.0, db, dw, DWELL_TIME, motion.dt, motion.tick, MOVE_SHAPE)
	if absf(a) < 0.0001 and absf(s) < 0.0001:
		return
	# up x d tips the upper body toward d: + leans it forward / to the right.
	var rv: Vector3 = Vector3.UP.cross(motion.forward) * a + Vector3.UP.cross(motion.right) * s
	_Bones.rotate_bone(skel, _pivot, motion.to_skel * rv)
	motion.dirty = true
