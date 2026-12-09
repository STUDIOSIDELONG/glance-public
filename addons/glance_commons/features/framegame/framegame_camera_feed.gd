extends Node
## [FRAMEGAME 2026-12-09] Camera feed: a read-only view of the body for the camera threads (the
## second-person "riding on the shoulders" camera, the lens, the crosshair guard). A child of the player
## named "FramegameCameraFeed"; reach it with player.get_node_or_null("FramegameCameraFeed").
##
## Valid whether framegame is on or off: the feed updates the shared motion sensor itself every frame
## (framegame_motion.gd update is once per frame and idempotent, so the layers reuse the same result),
## and with framegame off the "decided" transforms are simply the rendered ones. Getters return values
## (Transform3D / Vector3 / float / int), nothing is allocated per call. Presentation only: nothing in
## gameplay may read this, and nothing here writes the body.
##
## Getters (world space unless noted):
##   get_chest_transform() / get_pelvis_transform(): this rendered frame's bones, on the interpolated
##     skeleton transform (what is on screen).
##   get_decided_chest_transform() / get_decided_pelvis_transform(): framegame's committed pose, the bone
##     pose of the last DRAWING (held between drawings, stepped on the drawing clock) carried on the
##     current interpolated skeleton transform. It moves with the body every frame but its pose only
##     changes on drawings, so a camera riding it gets the weight shift without the in-between jitter.
##     One frame late (the drawing's pose is read on the frame after it is drawn).
##   get_velocity(), get_acceleration(): smoothed m/s and m/s^2 of the rendered body.
##   get_yaw_rate(): rad/s, + = turning left. get_vertical_jolt(): high-passed vertical accel, m/s^2.
##   get_stride_phase(): 0..1 through the current stride (left contact = 0), 0 when not striding.
##   get_foot_contact(): CONTACT_LEFT / CONTACT_RIGHT on the frame that foot plants, else CONTACT_NONE.
##   get_last_contact(): the side that planted last.
##   is_grounded(), is_moving(), is_framegame_on().

const _Switch = preload("res://addons/glance_commons/features/framegame/framegame_switch.gd")

const CONTACT_NONE: int = 0
const CONTACT_LEFT: int = 1
const CONTACT_RIGHT: int = 2
## A stride longer than this (seconds, left plant to left plant) is not a gait: the phase reads 0.
const MAX_STRIDE_TIME: float = 2.0

var motion = null          # framegame_motion.gd shared with the rig's layers (untyped: no class_name)
var skel: Skeleton3D = null
var chest_bone: String = ""
var pelvis_bone: String = ""
## Any object publishing last_foot_world_l/_r (the clip's foot positions): the foot IK on the driller.
var foot_source = null

var _chest: int = -1
var _pelvis: int = -1
var _skel_xf := Transform3D.IDENTITY
var _chest_pose := Transform3D.IDENTITY      # skeleton space, rendered
var _pelvis_pose := Transform3D.IDENTITY
var _chest_drawn := Transform3D.IDENTITY     # skeleton space, last drawing
var _pelvis_drawn := Transform3D.IDENTITY
var _capture_pending: bool = true
var _contact: int = CONTACT_NONE
var _last_contact: int = CONTACT_NONE
var _stance: int = CONTACT_NONE
var _t: float = 0.0
var _left_t: float = -1.0
var _stride_time: float = 0.0


func _ready() -> void:
	# After the player and its animation have run this frame.
	process_priority = 100


func _process(delta: float) -> void:
	if skel == null or not is_instance_valid(skel):
		return
	if _chest < 0:
		_chest = skel.find_bone(chest_bone)
		_pelvis = skel.find_bone(pelvis_bone)
	_t += delta
	if motion != null:
		motion.update(skel)
	_skel_xf = skel.get_global_transform_interpolated()
	if _chest >= 0:
		_chest_pose = skel.get_bone_global_pose(_chest)
	if _pelvis >= 0:
		_pelvis_pose = skel.get_bone_global_pose(_pelvis)
	var fg: bool = _Switch.on
	if not fg or _capture_pending:
		_chest_drawn = _chest_pose
		_pelvis_drawn = _pelvis_pose
	_capture_pending = fg and motion != null and motion.draw_tick
	_update_contacts()


func _update_contacts() -> void:
	_contact = CONTACT_NONE
	if foot_source == null or motion == null or not motion.grounded:
		_stance = CONTACT_NONE
		return
	var l: Vector3 = foot_source.last_foot_world_l
	var r: Vector3 = foot_source.last_foot_world_r
	var stance: int = CONTACT_LEFT if l.y < r.y else CONTACT_RIGHT
	if motion.moving and stance != _stance and _stance != CONTACT_NONE:
		_contact = stance
		_last_contact = stance
		if stance == CONTACT_LEFT:
			if _left_t >= 0.0:
				_stride_time = _t - _left_t
			_left_t = _t
	_stance = stance


func get_chest_transform() -> Transform3D:
	return _skel_xf * _chest_pose


func get_pelvis_transform() -> Transform3D:
	return _skel_xf * _pelvis_pose


func get_decided_chest_transform() -> Transform3D:
	return _skel_xf * _chest_drawn


func get_decided_pelvis_transform() -> Transform3D:
	return _skel_xf * _pelvis_drawn


func get_velocity() -> Vector3:
	return motion.velocity if motion != null else Vector3.ZERO


func get_acceleration() -> Vector3:
	return motion.accel if motion != null else Vector3.ZERO


func get_yaw_rate() -> float:
	return motion.yaw_rate if motion != null else 0.0


func get_vertical_jolt() -> float:
	return motion.accel_up_hp if motion != null else 0.0


func get_stride_phase() -> float:
	if motion == null or not motion.moving or _left_t < 0.0 or _stride_time <= 0.0 or _stride_time > MAX_STRIDE_TIME:
		return 0.0
	return clampf((_t - _left_t) / _stride_time, 0.0, 1.0)


func get_foot_contact() -> int:
	return _contact


func get_last_contact() -> int:
	return _last_contact


func is_grounded() -> bool:
	return motion != null and motion.grounded


func is_moving() -> bool:
	return motion != null and motion.moving


func is_framegame_on() -> bool:
	return _Switch.on
