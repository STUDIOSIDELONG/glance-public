extends RefCounted
## [FRAMEGAME 2026-12-08] Body kinematics for the framegame layers, measured from the RENDERED
## (physics-interpolated) transform of the skeleton the layers sit on. That is what makes the layers
## entity-agnostic: a tree, a prop or an enemy gets velocity, acceleration and turn rate with no
## controller hooks. Updated once per rendered frame (the first layer to ask does the work), on the
## render clock, never per physics step.
##
## The rig may hand in two optional checks: `suppress` (true = some other system owns the pose this
## frame, e.g. ragdoll or a contact pin; every layer stands down and restarts from rest afterwards)
## and `grounded_check` (true = standing on something; without it the body counts as grounded).
##
## It also keeps the shared EXPOSURE CLOCK the drawn layers step on (framegame_drawn.gd): `tick` is true
## on the frames that start a new drawing. And it names the moments an animator would accent: landing,
## take-off, run start and stop, turn start and stop, a shove (jolt). An event starts a drawing on its
## own frame (the clock restarts there), so a contact drawing lands on the contact, not up to an
## exposure late.

## Low-pass rates (1/s) on the measured signals. Differentiating positions twice is noisy; these keep
## the follow-through from buzzing on uneven frame times.
const VELOCITY_SMOOTH_RATE: float = 25.0
const ACCEL_SMOOTH_RATE: float = 14.0
const YAW_RATE_SMOOTH_RATE: float = 18.0
## The vertical acceleration is high-passed at this rate: a long fall (constant -g) drives nothing,
## while the jolt of a take-off or a landing does.
const VERTICAL_HIGHPASS_RATE: float = 3.0
## A jump of the body farther than this in one frame is a teleport, not motion: the sensor restarts.
const TELEPORT_DISTANCE: float = 3.0
## Caps on the raw signals so a single bad frame cannot fake an event or a huge accent.
const ACCEL_LIMIT: float = 60.0
const YAW_RATE_LIMIT: float = 20.0
## One exposure on 1s at 24 fps, from the project's animation clock (core/animation/anim_clock.gd): the
## clock a pose-to-pose MOVE steps on (the snap itself).
const _Clock = preload("res://addons/glance_commons/core/animation/anim_clock.gd")
const _Perception = preload("res://addons/glance_commons/core/perception/perception.gd")
const EXPOSURE: float = _Clock.ONES_24
## Holds, accents and the slow drawn layers step on `draw_tick`: one drawing every this many exposures
## (2 = on 2s, 12 fps). The one knob for the framegame drawing rate.
const EXPOSURES_PER_DRAWING: int = 2
## Run start / stop: horizontal speed crossing these (hysteresis, so a jog never chatters).
const MOVE_ON_SPEED: float = 2.0
const MOVE_OFF_SPEED: float = 0.8
## Turn start / stop: yaw rate crossing these (rad/s, hysteresis).
const TURN_ON_RATE: float = 2.5
const TURN_OFF_RATE: float = 1.0
## Jolt (a shove or a hit): horizontal acceleration crossing these (m/s^2, hysteresis).
const JOLT_ON_ACCEL: float = 15.0
const JOLT_OFF_ACCEL: float = 6.0

var suppress: Callable = Callable()
## [PERCEPTION 2026-12-09] Optional: returns true on a frame the rig's controller pressed something
## (the driller profile wires the player's actor_input). A press is an event, so the drawn layers
## answer on the press frame instead of waiting out a drawing (core/perception/perception.gd).
## Unset (enemies, props) = no input events.
var input_pulse: Callable = Callable()
var grounded_check: Callable = Callable()
## The rig's facing in skeleton space (the driller faces -Z).
var forward_axis: Vector3 = Vector3(0.0, 0.0, -1.0)
## The body whose travel is the motion (velocity, acceleration, landings), or null = the skeleton
## itself. A rig whose skeleton carries presentation offsets (the driller's stride bob, step and turn
## offsets swinging the skeleton about the body) must read the body: differencing the skeleton read
## those offsets as surges and brakes, and every lean built on them rocked with the stride.
var travel_source: Node3D = null

# Outputs, valid when update() returned true this frame.
var dt: float = 0.0
var velocity: Vector3 = Vector3.ZERO
var accel: Vector3 = Vector3.ZERO
var accel_up_hp: float = 0.0
var yaw_rate: float = 0.0
var forward: Vector3 = Vector3.FORWARD
var right: Vector3 = Vector3.RIGHT
var to_skel: Basis = Basis.IDENTITY   # world direction -> skeleton-space direction
var skel_scale: float = 1.0
var grounded: bool = true
var was_grounded: bool = true
var just_resumed: bool = true
## Set by a body layer that wrote bones this frame; the guard after the body block syncs and clears it.
var dirty: bool = false
## The rig's pose arbiter (framegame_arbiter.gd): who owns each bone group. Set by the profile.
var arbiter = null
## [item 35] The authored pose: every bone's skeleton-space pose as the clips and the rig's own
## modifiers left it, taken ONCE per frame by the body block's opening guard before any framegame body
## layer writes. A layer that measures what the animation meant reads this, never the live skeleton, so
## no layer ever measures another layer's output and the stack order cannot change what it measures.
var _authored: Array[Transform3D] = []
var _authored_frame: int = -1
## True on the frame a new exposure starts (every EXPOSURE, and on every event frame).
var tick: bool = true
## True on the frame a new DRAWING starts (every EXPOSURES_PER_DRAWING exposures, and on every event).
var draw_tick: bool = true
## Events, true only on the frame they happen (always a tick frame), with their sizes.
var ev_landed: bool = false
var ev_took_off: bool = false
var ev_run_start: bool = false
var ev_run_stop: bool = false
var ev_turn_start: bool = false
var ev_turn_stop: bool = false
var ev_jolt: bool = false
var ev_input: bool = false        # [PERCEPTION] the controller pressed something this frame
var impact_speed: float = 0.0     # m/s down at the landing
var launch_speed: float = 0.0     # m/s up at the take-off
var run_speed: float = 0.0        # horizontal m/s at the run start or before the stop
var run_dir: Vector3 = Vector3.FORWARD
var turn_rate: float = 0.0        # signed yaw rate at its peak in the turn that started or stopped
var jolt_accel: Vector3 = Vector3.ZERO
## Between a run start and its stop (the same hysteresis as the events).
var moving: bool = false

var _frame: int = -1
var _ok: bool = false
var _primed: bool = false
var _was_suppressed: bool = true
var _prev_pos: Vector3 = Vector3.ZERO
var _prev_vel: Vector3 = Vector3.ZERO
var _prev_yaw: float = 0.0
var _up_lowpass: float = 0.0
var _expo_t: float = 0.0
var _expo_count: int = 0
var _air_vy: float = 0.0
var _moving: bool = false
var _fast_speed: float = 0.0
var _fast_dir: Vector3 = Vector3.FORWARD
var _turning: bool = false


## True between ev_turn_start and ev_turn_stop (the body is in a turn, not drifting).
func turning() -> bool:
	return _turning
var _turn_peak: float = 0.0
var _jolted: bool = false


## Returns whether the layers may write this frame.
func capture_authored(skel: Skeleton3D) -> void:
	var n: int = skel.get_bone_count()
	if _authored.size() != n:
		_authored.resize(n)
	for b in n:
		_authored[b] = skel.get_bone_global_pose(b)
	_authored_frame = Engine.get_process_frames()


## Was the authored pose taken this frame (the body block ran)?
func has_authored() -> bool:
	return _authored_frame == Engine.get_process_frames()


## A bone's authored skeleton-space pose this frame (capture_authored).
func authored_pose(bone: int) -> Transform3D:
	return _authored[bone]


func update(skel: Skeleton3D) -> bool:
	var frame: int = Engine.get_process_frames()
	if frame == _frame:
		return _ok
	# A skipped frame (the switch was off, or the layers were inactive) breaks the differencing:
	# restart from this frame instead of reading the whole gap as one frame of motion.
	if frame != _frame + 1:
		_primed = false
	_frame = frame
	dt = skel.get_process_delta_time()
	_clear_events()
	if (suppress.is_valid() and suppress.call() == true) or dt <= 0.0:
		_primed = false
		_was_suppressed = true
		_ok = false
		return false
	just_resumed = _was_suppressed
	_was_suppressed = false
	was_grounded = grounded
	grounded = not grounded_check.is_valid() or grounded_check.call() == true
	var xf: Transform3D = skel.get_global_transform_interpolated()
	var b: Basis = xf.basis.orthonormalized()
	to_skel = b.transposed()
	skel_scale = maxf(0.0001, xf.basis.get_scale().y)
	var f: Vector3 = b * forward_axis
	f.y = 0.0
	if f.length_squared() > 0.000001:
		forward = f.normalized()
		right = forward.cross(Vector3.UP)
	var yaw: float = atan2(forward.x, forward.z)
	var pos: Vector3 = xf.origin
	if travel_source != null and is_instance_valid(travel_source):
		pos = travel_source.get_global_transform_interpolated().origin
	if not _primed or pos.distance_to(_prev_pos) > TELEPORT_DISTANCE:
		_primed = true
		just_resumed = true
		velocity = Vector3.ZERO
		accel = Vector3.ZERO
		accel_up_hp = 0.0
		yaw_rate = 0.0
		_up_lowpass = 0.0
		_prev_pos = pos
		_prev_vel = Vector3.ZERO
		_prev_yaw = yaw
		_air_vy = 0.0
		_moving = false
		moving = false
		_turning = false
		_jolted = false
		_expo_t = 0.0
		_expo_count = 0
		tick = true
		draw_tick = true
		_ok = true
		return true
	var inv_dt: float = 1.0 / dt
	velocity = velocity.lerp((pos - _prev_pos) * inv_dt, 1.0 - exp(-VELOCITY_SMOOTH_RATE * dt))
	var raw_vy: float = (pos.y - _prev_pos.y) * inv_dt
	var raw_accel: Vector3 = ((velocity - _prev_vel) * inv_dt).limit_length(ACCEL_LIMIT)
	accel = accel.lerp(raw_accel, 1.0 - exp(-ACCEL_SMOOTH_RATE * dt))
	_up_lowpass = lerpf(_up_lowpass, accel.y, 1.0 - exp(-VERTICAL_HIGHPASS_RATE * dt))
	accel_up_hp = accel.y - _up_lowpass
	var raw_yaw_rate: float = clampf(wrapf(yaw - _prev_yaw, -PI, PI) * inv_dt, -YAW_RATE_LIMIT, YAW_RATE_LIMIT)
	yaw_rate = lerpf(yaw_rate, raw_yaw_rate, 1.0 - exp(-YAW_RATE_SMOOTH_RATE * dt))
	_prev_pos = pos
	_prev_vel = velocity
	_prev_yaw = yaw
	_detect_events(raw_vy)
	ev_input = _Perception.on and input_pulse.is_valid() and input_pulse.call() == true
	_expo_t += dt
	tick = _expo_t >= EXPOSURE or _any_event()
	if tick:
		# An event restarts the beat on its own frame; a long frame never banks extra drawings.
		var event: bool = _any_event()
		_expo_t = 0.0 if event else fmod(_expo_t, EXPOSURE)
		_expo_count = 0 if event else _expo_count + 1
		draw_tick = event or _expo_count % EXPOSURES_PER_DRAWING == 0
	_ok = true
	return true


func _detect_events(raw_vy: float) -> void:
	if grounded and not was_grounded:
		ev_landed = true
		impact_speed = maxf(0.0, -_air_vy)
	elif was_grounded and not grounded:
		ev_took_off = true
		launch_speed = maxf(0.0, raw_vy)
	_air_vy = 0.0 if grounded else raw_vy
	var flat: Vector3 = Vector3(velocity.x, 0.0, velocity.z)
	var speed: float = flat.length()
	if not _moving and speed > MOVE_ON_SPEED:
		_moving = true
		ev_run_start = true
		run_speed = speed
		run_dir = flat / speed
	elif _moving and speed < MOVE_OFF_SPEED:
		_moving = false
		ev_run_stop = true
		run_speed = _fast_speed
		run_dir = _fast_dir
	moving = _moving
	if speed > MOVE_ON_SPEED:
		_fast_speed = speed
		_fast_dir = flat / speed
	var rate: float = absf(yaw_rate)
	if not _turning and rate > TURN_ON_RATE:
		_turning = true
		ev_turn_start = true
		_turn_peak = yaw_rate
		turn_rate = yaw_rate
	elif _turning and rate < TURN_OFF_RATE:
		_turning = false
		ev_turn_stop = true
		turn_rate = _turn_peak
	if _turning and rate > absf(_turn_peak):
		_turn_peak = yaw_rate
	var flat_accel: Vector3 = Vector3(accel.x, 0.0, accel.z)
	var a: float = flat_accel.length()
	if not _jolted and a > JOLT_ON_ACCEL:
		_jolted = true
		ev_jolt = true
		jolt_accel = flat_accel
	elif _jolted and a < JOLT_OFF_ACCEL:
		_jolted = false


func _any_event() -> bool:
	return ev_landed or ev_took_off or ev_run_start or ev_run_stop or ev_turn_start or ev_turn_stop or ev_jolt or ev_input


func _clear_events() -> void:
	ev_landed = false
	ev_input = false
	ev_took_off = false
	ev_run_start = false
	ev_run_stop = false
	ev_turn_start = false
	ev_turn_stop = false
	ev_jolt = false
	tick = false
	draw_tick = false
