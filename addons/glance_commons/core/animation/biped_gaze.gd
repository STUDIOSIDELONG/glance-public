extends SkeletonModifier3D


## Rotates a head bone so the source Face empty's gaze points at the target.
##
## The Face empty's local position AND local basis are sampled once at setup
## (relative to the head bone). Then each frame we compute the face's world
## transform from the bone's current pose — never reading source_node's
## global_position/basis directly, since those lag a frame behind modifier
## writes (which produces 1-frame jitter).
##
## The "look axis" inside face-local space is auto-derived from `body_forward`
## at init, which sidesteps brittle hand-tuned yaw/pitch offsets. Even ~2°
## of calibration error is invisible at 1m but a ~half-meter visible miss at
## 10m, so getting this exactly right is what makes ranged tracking land.

@export var head_name: StringName = &"head"
@export var neck_name: StringName = &"neck"
@export var chest_name: StringName = &"chest"
@export var spine_name: StringName = &"spine"
## Facing in skeleton rest space for rigs without an authored Face socket.
@export var rest_forward := Vector3.BACK
var source_node: Node3D = null   ## Face empty rigidly parented to the head bone.
@export var target_node: Node3D = null   ## Where to look.
var head_bone: int = -1
## Optional spine-chain bones. When set, the gaze delta is distributed across
## spine → chest → neck → head so the torso turns subtly with the gaze instead
## of the head snapping in isolation. Set to -1 to skip a bone.
var neck_bone: int = -1
var chest_bone: int = -1
var spine_bone: int = -1

@export var max_angle_deg: float = 80.0
@export var enabled: bool = true
## Seconds to ramp tracking strength in/out (smooth fade on range entry/exit).
@export var fade_seconds: float = 0.35
## World-space body forward direction at init. When set, the look axis is auto-
## derived so that, at rest pose, the gaze points along this vector. Bypasses
## hand-tuned yaw/pitch entirely — even ~2° calibration error is invisible at
## 1m but a half-meter visible miss at 10m.
var body_forward: Vector3 = Vector3.ZERO
## Fraction of the gaze delta routed to each torso bone. Head bone gets the
## remainder (1.0 − spine − chest − neck), so the head still tracks the
## target fully — torso turn is shape on top, not a reduction of head range.
## Spine + chest + neck combined dominate enough to read as a full upper-body
## turn rather than just a head snap.
@export var spine_share: float = 0.10
@export var chest_share: float = 0.22
@export var neck_share: float = 0.30

# Sampled once when the bone has a valid pose. The face is rigidly parented
# so this never changes after setup.
var _face_local_pos: Vector3 = Vector3.ZERO
var _face_local_basis: Basis = Basis.IDENTITY
## Look direction expressed in face-local frame. Computed at init from
## body_forward + the head bone's REST world basis, so the bone's own animation
## (idle bob, etc.) doesn't bake into the calibration.
var _look_axis_in_face_local: Vector3 = Vector3(0, 0, 1)
var _initialized: bool = false

# Tracking strength 0..1, fades in/out over `fade_seconds` based on `enabled`.
var _strength: float = 0.0


## Force tracking strength to zero immediately (no fade-out). Used when a one-
## shot anim takes over the head pose and we want a clean cut, not a lerp.
func snap_disable() -> void:
	_strength = 0.0
	enabled = false


## Drop the one-shot calibration so the next active frame re-derives the face
## sampling and the look axis from the CURRENT pose + body_forward. Call (via
## DialogNPC.recalibrate_head_track) after reorienting the NPC post-_ready —
## the stale world-space calibration otherwise aims the gaze wildly off.
func recalibrate() -> void:
	_initialized = false


## Socket-driven rigs supply their bone indices. Other rigs bind by their configured names.
func _ready() -> void:
	if source_node != null:
		return
	var skel := get_skeleton()
	if skel == null:
		return
	head_bone = skel.find_bone(head_name)
	neck_bone = skel.find_bone(neck_name)
	chest_bone = skel.find_bone(chest_name)
	spine_bone = skel.find_bone(spine_name)
	if head_bone >= 0:
		_look_axis_in_face_local = (skel.get_bone_global_rest(head_bone).basis.inverse() * rest_forward).normalized()

## [NPC-GAZE-INTERP 2026-09-23] Every world read here is the INTERPOLATED transform. The
## NPC and its gaze target move on the physics tick but draw interpolated; mixing the raw
## physics transform with the drawn one put the head a fraction of a tick off its target
## whenever the body turned or the player moved - a per-frame shimmer, worst at wide angles
## where the body turn is fastest. Owner: "head/body jitter for facing player".
func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or head_bone < 0 or not is_instance_valid(target_node):
		return

	# Fade strength toward 1 when enabled, 0 when disabled.
	var dt: float = skel.get_process_delta_time()
	if dt <= 0.0:
		dt = 1.0 / 60.0
	var target_strength: float = 1.0 if enabled else 0.0
	var step: float = dt / maxf(fade_seconds, 0.0001)
	_strength = move_toward(_strength, target_strength, step)
	if _strength <= 0.0001:
		return

	var bone_gp: Transform3D = skel.get_bone_global_pose(head_bone)
	var bone_world_tf: Transform3D = skel.get_global_transform_interpolated() * bone_gp

	if not _initialized and is_instance_valid(source_node):
		# Express the face's world transform in bone-local coords. After this we
		# never touch source_node.global_* again — everything derives from
		# bone_world_tf, which IS up-to-date inside _process_modification.
		var face_world_tf: Transform3D = source_node.get_global_transform_interpolated()
		var face_in_bone: Transform3D = bone_world_tf.affine_inverse() * face_world_tf
		_face_local_pos = face_in_bone.origin
		_face_local_basis = face_in_bone.basis.orthonormalized()
		# Auto-derive the look axis: figure out which direction in face-local
		# frame corresponds to body_forward at the head bone's REST pose. From
		# then on, current world forward = face_world_basis * _look_axis_in_face_local
		# follows the bone correctly through all animation.
		if body_forward.length_squared() > 0.0001:
			var rest_basis: Basis = Basis.IDENTITY
			var b: int = head_bone
			while b >= 0:
				rest_basis = skel.get_bone_rest(b).basis * rest_basis
				b = skel.get_bone_parent(b)
			var rest_world_basis: Basis = (skel.get_global_transform_interpolated().basis * rest_basis).orthonormalized()
			var face_rest_world_basis: Basis = (rest_world_basis * _face_local_basis).orthonormalized()
			_look_axis_in_face_local = (face_rest_world_basis.inverse() * body_forward.normalized()).normalized()
		_initialized = true

	# Compute the face's current world transform from the bone's current pose.
	var face_world_basis: Basis = (bone_world_tf.basis * _face_local_basis).orthonormalized()
	var face_world_pos: Vector3 = bone_world_tf * _face_local_pos
	var current_fwd: Vector3 = (face_world_basis * _look_axis_in_face_local).normalized()

	var to_target: Vector3 = target_node.get_global_transform_interpolated().origin - face_world_pos
	if to_target.length() < 0.0001:
		return
	var desired_fwd: Vector3 = to_target.normalized()

	# Clamp the swing.
	var angle: float = current_fwd.angle_to(desired_fwd)
	var max_angle: float = deg_to_rad(max_angle_deg)
	if angle > max_angle and angle > 0.0001:
		desired_fwd = current_fwd.slerp(desired_fwd, max_angle / angle).normalized()
	var delta_world: Quaternion = Quaternion(current_fwd, desired_fwd)
	# Fade scaling — slerp from identity to delta_world by _strength.
	delta_world = Quaternion.IDENTITY.slerp(delta_world, _strength)

	# Distribute the world rotation across the spine→chest→neck→head chain.
	# delta_world is single-axis (Quaternion(a, b) is shortest-arc), so slerping
	# IDENTITY→delta_world by fractions that sum to 1.0 produces coaxial
	# rotations whose chain composition equals the full delta at the head bone.
	# Torso bones share a chunk so the upper body twists with the gaze rather
	# than the head snapping alone.
	var sp_share: float = clampf(spine_share if spine_bone >= 0 else 0.0, 0.0, 0.9)
	var c_share: float = clampf(chest_share if chest_bone >= 0 else 0.0, 0.0, 0.9 - sp_share)
	var n_share: float = clampf(neck_share if neck_bone >= 0 else 0.0, 0.0, 0.9 - sp_share - c_share)
	var skeleton_basis := skel.get_global_transform_interpolated().basis.orthonormalized()
	var h_share: float = 1.0 - sp_share - c_share - n_share
	if sp_share > 0.0:
		apply_world_delta(skel, skeleton_basis, spine_bone, Quaternion.IDENTITY.slerp(delta_world, sp_share))
	if c_share > 0.0:
		apply_world_delta(skel, skeleton_basis, chest_bone, Quaternion.IDENTITY.slerp(delta_world, c_share))
	if n_share > 0.0:
		apply_world_delta(skel, skeleton_basis, neck_bone, Quaternion.IDENTITY.slerp(delta_world, n_share))
	apply_world_delta(skel, skeleton_basis, head_bone, Quaternion.IDENTITY.slerp(delta_world, h_share))


## World-frame rotation applied to one bone, conjugated to parent-local so the
## bone's WORLD rotation accumulates by `delta_world` regardless of parent pose.
static func apply_world_delta(skel: Skeleton3D, skeleton_basis: Basis, bone: int, delta_world: Quaternion) -> void:
	if bone < 0:
		return
	var parent := skel.get_bone_parent(bone)
	var frame := skeleton_basis.get_rotation_quaternion()
	if parent >= 0:
		frame *= skel.get_bone_global_pose(parent).basis.orthonormalized().get_rotation_quaternion()
	var local := frame.inverse() * delta_world * frame
	skel.set_bone_pose_rotation(bone, (local * skel.get_bone_pose_rotation(bone)).normalized())
