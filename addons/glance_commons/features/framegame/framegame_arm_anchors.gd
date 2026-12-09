extends Node
## [FRAMEGAME 2026-12-08] Root points for things that hang off a rig's animated upper body (first user:
## the dual-bar thread's floating two-joint bar "arms" on the punching bag). While the switch is on it
## builds a BoneAttachment3D on `bone` with one Node3D per side, named framegame_arm_anchor_left /
## framegame_arm_anchor_right, placed at `height` above the rig origin and `side` metres out along the
## rig's right (in the rest pose), so they turn and swing with that bone. Switch off frees them:
## nothing extra exists on the rig.
##
## The anchors are published on `host` as meta ANCHORS_META = [left, right]; read them through
## framegame_bag_profile.arm_anchors(host) (empty Array while off). Each anchor's -Z faces the rig's
## front (`forward_axis`), its +X the rig's right.

const _Switch = preload("res://addons/glance_commons/features/framegame/framegame_switch.gd")
const ANCHORS_META: StringName = &"framegame_arm_anchors"

var host: Node3D = null
var skeleton: Skeleton3D = null
var bone: String = ""
var height: float = 1.9
var side: float = 0.55
## The rig's front in skeleton space (the bag's face looks down its +X); its right is front x up.
var forward_axis: Vector3 = Vector3(0.0, 0.0, -1.0)

var _attach: BoneAttachment3D = null


func _enter_tree() -> void:
	_Switch.register_layer(self)


func _exit_tree() -> void:
	_Switch.unregister_layer(self)
	_clear()


func set_framegame_active(enable: bool) -> void:
	if enable:
		# Deferred: this runs from _enter_tree too, when the skeleton cannot take a new child yet.
		_build.call_deferred()
	else:
		_clear()


func _build() -> void:
	if not _Switch.on or _attach != null or skeleton == null or host == null or not is_inside_tree():
		return
	var b: int = skeleton.find_bone(bone)
	if b < 0:
		return
	_attach = BoneAttachment3D.new()
	_attach.name = "FramegameArmAttach"
	_attach.bone_name = bone
	skeleton.add_child(_attach)
	# Placed from the REST pose, so where the anchors sit never depends on a mid-swing frame.
	var bone_world: Transform3D = skeleton.global_transform * skeleton.get_bone_global_rest(b)
	var front_world: Vector3 = (skeleton.global_basis * forward_axis).normalized()
	var right_world: Vector3 = front_world.cross(Vector3.UP).normalized()
	var facing := Basis.looking_at(front_world, Vector3.UP)
	var anchors: Array = []
	for k in 2:
		var anchor := Node3D.new()
		anchor.name = "framegame_arm_anchor_left" if k == 0 else "framegame_arm_anchor_right"
		var world := Transform3D(facing,
				host.global_position + Vector3.UP * height + right_world * (side if k == 1 else -side))
		anchor.transform = bone_world.affine_inverse() * world
		_attach.add_child(anchor)
		anchors.append(anchor)
	host.set_meta(ANCHORS_META, anchors)


func _clear() -> void:
	if host != null and is_instance_valid(host) and host.has_meta(ANCHORS_META):
		host.remove_meta(ANCHORS_META)
	if _attach != null and is_instance_valid(_attach):
		_attach.queue_free()
	_attach = null
