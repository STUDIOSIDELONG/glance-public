extends "res://addons/glance_commons/features/framegame/framegame_layer.gd"
## [FRAMEGAME 2026-12-08] Keeps the arms near the body and ready: an upper arm may hang back behind the
## chest by at most MAX_BACK_DEG (measured from straight down along the chest, in the chest's own
## front-back plane); past that it is turned forward from the shoulder to the limit, its sideways spread
## kept. An arm raised overhead (past OVERHEAD_DEG) is on purpose and left alone. Slides threw the arms
## far back; the same limit holds in dashes, rush and the air. A limit, not a motion: an arm inside it is
## never touched, so the authored poses and the stride sway stay as they are.
## The hands follow their FK chains (the body block's closing guard re-glues the IK hands).

const _Bones = preload("res://addons/glance_commons/features/framegame/framegame_bones.gd")

## How far behind straight down an upper arm may point (degrees, along the chest's front-back plane).
const MAX_BACK_DEG: float = 30.0
## Past this an arm is raised overhead on purpose (an overhead swing, a hang): left alone.
const OVERHEAD_DEG: float = 135.0

## Upper-arm bones and, for each, the child bone its direction is measured to (the elbow).
var upper_bones: PackedStringArray = PackedStringArray()
var elbow_bones: PackedStringArray = PackedStringArray()
var chest_bone: String = ""
## The rig's forward axis in skeleton space (the driller faces -Z).
var forward_axis: Vector3 = Vector3(0.0, 0.0, -1.0)

var _upper: PackedInt32Array = PackedInt32Array()
var _elbow: PackedInt32Array = PackedInt32Array()
var _chest: int = -1
var _chest_fwd: Vector3 = Vector3.ZERO
var _chest_up: Vector3 = Vector3.ZERO
var _resolved: bool = false


func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or motion == null or not motion.update(skel):
		return
	if not _resolved:
		_upper = _Bones.resolve(skel, upper_bones)
		_elbow = _Bones.resolve(skel, elbow_bones)
		_chest = skel.find_bone(chest_bone)
		if _chest >= 0:
			var rest: Basis = skel.get_bone_global_rest(_chest).basis.inverse()
			_chest_fwd = (rest * forward_axis).normalized()
			_chest_up = (rest * Vector3.UP).normalized()
		_resolved = true
	if _chest < 0:
		return
	# All in skeleton space: the chest's frame, then each arm against it.
	var cb: Basis = skel.get_bone_global_pose(_chest).basis
	var fwd: Vector3 = (cb * _chest_fwd).normalized()
	var up: Vector3 = (cb * _chest_up).normalized()
	var right: Vector3 = fwd.cross(up).normalized()
	up = right.cross(fwd).normalized()
	var limit: float = deg_to_rad(MAX_BACK_DEG)
	var wrote: bool = false
	for i in _upper.size():
		if _upper[i] < 0 or _elbow[i] < 0:
			continue
		var v: Vector3 = skel.get_bone_global_pose(_elbow[i]).origin - skel.get_bone_global_pose(_upper[i]).origin
		var lat: Vector3 = right * v.dot(right)
		var plane: Vector3 = v - lat
		var length: float = plane.length()
		if length < 0.0001:
			continue
		# Angle behind straight down, in the front-back plane: 0 = down, + = back.
		var back: float = atan2(plane.dot(-fwd), plane.dot(-up))
		if back <= limit or back > deg_to_rad(OVERHEAD_DEG):
			continue
		var want: Vector3 = lat + (-up * cos(limit) - fwd * sin(limit)) * length
		var axis: Vector3 = v.cross(want)
		if axis.length_squared() < 0.0000001:
			continue
		_Bones.rotate_bone(skel, _upper[i], axis.normalized() * v.angle_to(want))
		wrote = true
	if wrote:
		motion.dirty = true
