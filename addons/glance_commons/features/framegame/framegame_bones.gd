extends RefCounted
## [FRAMEGAME 2026-12-08] Pose math shared by the framegame layers. Static, no state.


## Bone indices for `names`, resolved once by each layer on its first pass (never per frame).
## A name the rig lacks resolves to -1 and the layer skips that bone.
static func resolve(skel: Skeleton3D, names: PackedStringArray) -> PackedInt32Array:
	var out := PackedInt32Array()
	out.resize(names.size())
	for i in names.size():
		out[i] = skel.find_bone(names[i])
	return out


## Turns `bone` by `rv`, a rotation vector (axis * radians) in SKELETON space, about the bone's own
## origin. The axis is carried into the parent's space so the bone's local pose takes it, which keeps
## every child riding along exactly as a hand-posed rotation would.
static func rotate_bone(skel: Skeleton3D, bone: int, rv: Vector3) -> void:
	var angle: float = rv.length()
	if bone < 0 or angle < 0.00001:
		return
	var axis: Vector3 = rv / angle
	var parent: int = skel.get_bone_parent(bone)
	if parent >= 0:
		axis = (skel.get_bone_global_pose(parent).basis.get_rotation_quaternion().inverse() * axis).normalized()
	skel.set_bone_pose_rotation(bone, (Quaternion(axis, angle) * skel.get_bone_pose_rotation(bone)).normalized())


## Moves `bone` by `offset`, a SKELETON-space vector, through its parent's (possibly scaled) space.
static func translate_bone(skel: Skeleton3D, bone: int, offset: Vector3) -> void:
	if bone < 0 or offset.length_squared() < 0.0000001:
		return
	var parent: int = skel.get_bone_parent(bone)
	var local: Vector3 = offset
	if parent >= 0:
		local = skel.get_bone_global_pose(parent).basis.inverse() * offset
	skel.set_bone_pose_position(bone, skel.get_bone_pose_position(bone) + local)
