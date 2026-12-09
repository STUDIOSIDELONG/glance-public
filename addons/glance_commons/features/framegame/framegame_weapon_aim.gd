extends "res://addons/glance_commons/features/framegame/framegame_layer.gd"
## [FRAMEGAME 2026-12-08] Keeps a held weapon on its aim point through the framegame body layers. The
## rig's own aim (on the driller: the aim offset, which aims the gun muzzle at the Orbgun's lock point)
## runs BEFORE framegame; the body layers then turn the chest, upright the spine, lean, breathe and sway,
## which carries the arm off that aim. This is the last arm step of the body block: while `target`
## (Callable -> Vector3 world point, or null = stand down) is live, it turns the arm from `pivot_bone`
## (the shoulder joint) so the weapon points at the target exactly as it did before framegame wrote.
##
## The weapon's own pointing axis is never assumed: it is measured BEFORE the body layers (from
## the rig's authored-pose snapshot (motion `authored_pose`, taken by the body block's opening guard)) as the direction from `weapon_bone` to the target, in the
## weapon bone's own frame, i.e. however the rig aimed it. After the body layers the same axis is turned
## back onto the target. Two passes, because turning at the shoulder also moves the weapon a little.

const _Bones = preload("res://addons/glance_commons/features/framegame/framegame_bones.gd")

## Solve passes (each re-measures where the weapon now sits).
const PASSES: int = 2
## The most the arm is turned back in one frame (a target behind him is not the arm's job).
const MAX_TURN_DEG: float = 60.0

var pivot_bone: String = ""
var weapon_bone: String = ""
var target: Callable = Callable()

var _pivot: int = -1
var _weapon: int = -1
var _resolved: bool = false
var _axis_local: Vector3 = Vector3.ZERO   # the weapon's aim, in its own bone frame (skeleton units)
var _point: Vector3 = Vector3.ZERO
var _measured_frame: int = -1


func _resolve(skel: Skeleton3D) -> void:
	if _resolved:
		return
	_pivot = skel.find_bone(pivot_bone)
	_weapon = skel.find_bone(weapon_bone)
	_resolved = true


## Reads the weapon's aim from the authored pose (the motion's snapshot), once per frame.
func _measure(skel: Skeleton3D) -> void:
	_measured_frame = -1
	if _pivot < 0 or _weapon < 0 or not target.is_valid() or not motion.has_authored():
		return
	var t = target.call()
	if not (t is Vector3):
		return
	_point = skel.global_transform.affine_inverse() * (t as Vector3)
	var w: Transform3D = motion.authored_pose(_weapon)
	var to: Vector3 = _point - w.origin
	if to.length_squared() < 0.0001:
		return
	_axis_local = (w.basis.inverse() * to).normalized()
	_measured_frame = Engine.get_process_frames()


func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or motion == null or not motion.update(skel):
		return
	_resolve(skel)
	_measure(skel)
	if _measured_frame != Engine.get_process_frames():
		return
	var cap: float = deg_to_rad(MAX_TURN_DEG)
	var wrote: bool = false
	# All in skeleton space: the target was carried there when measured.
	for _pass in PASSES:
		var w: Transform3D = skel.get_bone_global_pose(_weapon)
		var now: Vector3 = (w.basis * _axis_local).normalized()
		var want: Vector3 = (_point - w.origin).normalized()
		var axis: Vector3 = now.cross(want)
		if axis.length_squared() < 0.0000001:
			break
		_Bones.rotate_bone(skel, _pivot, axis.normalized() * minf(now.angle_to(want), cap))
		wrote = true
	if wrote:
		motion.dirty = true
