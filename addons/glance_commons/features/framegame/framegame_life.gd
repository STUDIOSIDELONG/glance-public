extends "res://addons/glance_commons/features/framegame/framegame_layer.gd"
## [FRAMEGAME 2026-12-08] A person living in a body: small additive beats on top of the base clips, each
## drawn on the drawing clock (on 2s) and held, never a continuous wobble, never delaying input.
## - Breath: standing, the chest lifts and the shoulders rise on the inhale. Calm breathing is slow
##   and shallow; exertion (running, dashes, hard landings, fighting) deepens and quickens it, and it
##   calms back over seconds once he stands.
## - Planted weight shift: standing still and out of combat for a while, he settles his weight onto one
##   leg (the hips slide over it, the free hip drops, the spine takes the tilt back), holds it, and
##   later moves it to the other leg. Any movement or fight takes it straight back to centre.
## - Stop settle: coming to a stop, one held drawing (the pause), then the shoulders hitch under the
##   backpack straps and settle, the pack bumps once with them.
## - Slopes: walking up a slope he leans into it, walking down he leans back against it; a committed
##   pose (framegame_commit.gd): it holds, then snaps on 1s.
## Exertion is read from the body's own motion plus `combat` (Callable -> bool).

const _Bones = preload("res://addons/glance_commons/features/framegame/framegame_bones.gd")
const _Drawn = preload("res://addons/glance_commons/features/framegame/framegame_drawn.gd")
const _Commit = preload("res://addons/glance_commons/features/framegame/framegame_commit.gd")
const _Motion = preload("res://addons/glance_commons/features/framegame/framegame_motion.gd")
const _Show = preload("res://addons/glance_commons/core/showrunner/showrunner.gd")   # [SHOWRUNNER] breath is small life

## Exertion (0..1): gained per second running at RUN_EXERT_SPEED, per dash (jolt), per hard landing and
## per second in combat; standing it decays with EXERT_CALM_TIME (seconds, exponential).
const RUN_EXERT_PER_S: float = 0.12
const RUN_EXERT_SPEED: float = 9.0
const DASH_EXERT: float = 0.15
const LAND_EXERT: float = 0.08
const LAND_EXERT_SPEED: float = 6.0
const COMBAT_EXERT_PER_S: float = 0.05
const EXERT_CALM_TIME: float = 6.0
## Breath: cycles per second calm / exerted, chest lift and shoulder rise (degrees) calm / exerted,
## and the share of the cycle spent inhaling (the rest is the slower exhale).
const BREATH_RATE_CALM: float = 0.22
const BREATH_RATE_EXERT: float = 0.55
const BREATH_CHEST_CALM_DEG: float = 0.8
const BREATH_CHEST_EXERT_DEG: float = 2.5
const BREATH_SHOULDER_CALM_DEG: float = 0.6
const BREATH_SHOULDER_EXERT_DEG: float = 2.0
const INHALE_SHARE: float = 0.4
## How fast standing breath shows / hides as he stops / starts moving (share per second).
const BREATH_SHOW_RATE: float = 4.0
## Weight shift: still this long before the first shift, then a new shift every SHIFT_EVERY seconds;
## hips slide (metres), the free hip drops (degrees), the spine takes back this share of the drop; the
## share of the way each drawing takes.
const SHIFT_AFTER: float = 4.0
const SHIFT_EVERY: float = 5.0
const SHIFT_HIPS: float = 0.02
const SHIFT_DROP_DEG: float = 1.5
const SHIFT_SPINE_SHARE: float = 0.7
const SHIFT_APPROACH: float = 0.45
## Stop settle: the pause drawing, the hitch, the settle (shares of the hitch); hitch size (degrees) on
## the shoulders and the backpack's bump.
const SETTLE_SHAPE: PackedFloat32Array = [0.0, 1.0, 0.35]
const SETTLE_SHOULDER_DEG: float = 3.0
const SETTLE_PACK_DEG: float = 2.0
## Slopes: share of the walking grade the body leans into, its cap, and the commit bands.
const SLOPE_SHARE: float = 0.35
const MAX_SLOPE_LEAN_DEG: float = 8.0
const SLOPE_DEADBAND_DEG: float = 2.0
const SLOPE_DWELL_DEG: float = 1.0
const SLOPE_DWELL_TIME: float = 0.2
const SLOPE_MOVE_SHAPE: PackedFloat32Array = [0.6, 1.0]

var hip_bone: String = ""
var spine_bone: String = ""
var chest_bone: String = ""
var shoulder_l: String = ""
var shoulder_r: String = ""
var pack_bone: String = ""
var combat: Callable = Callable()

var _hip: int = -1
var _spine: int = -1
var _chest: int = -1
var _sh_l: int = -1
var _sh_r: int = -1
var _pack: int = -1
var _resolved: bool = false
var _exert: float = 0.0
var _phase: float = 0.0
var _breath: float = 0.0          # held on the drawing clock: 0 = out, 1 = full in
var _breath_show: float = 0.0
var _still_t: float = 0.0
var _shift_t: float = 0.0
var _shift_side: float = 1.0
var _shift = _Drawn.new()         # x = side load (-1..1)
var _settle = _Drawn.new()        # x = hitch share
var _slope = _Commit.new()


func reset_layer() -> void:
	_exert = 0.0
	_phase = 0.0
	_breath = 0.0
	_breath_show = 0.0
	_still_t = 0.0
	_shift_t = 0.0
	_shift.reset()
	_settle.reset()
	_slope.reset()


func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or motion == null or not motion.update(skel):
		return
	if not _resolved:
		_hip = skel.find_bone(hip_bone)
		_spine = skel.find_bone(spine_bone)
		_chest = skel.find_bone(chest_bone)
		_sh_l = skel.find_bone(shoulder_l)
		_sh_r = skel.find_bone(shoulder_r)
		_pack = skel.find_bone(pack_bone)
		_resolved = true
	if motion.just_resumed:
		reset_layer()
	var dt: float = maxf(motion.dt, 0.0)
	var fight: bool = combat.is_valid() and combat.call() == true
	var standing: bool = motion.grounded and not motion.moving
	_tick_exertion(dt, fight, standing)
	_phase = fmod(_phase + lerpf(BREATH_RATE_CALM, BREATH_RATE_EXERT, _exert) * dt, 1.0)
	_breath_show = move_toward(_breath_show, 1.0 if standing else 0.0, BREATH_SHOW_RATE * dt)
	_still_t = _still_t + dt if standing and not fight else 0.0
	if motion.draw_tick:
		# [SHOWRUNNER] sampled per drawing (held, like the rest): breath holds still under a beat.
		_breath = _breath_curve(_phase) * _Show.life()
		_draw_shift(dt, standing and not fight)
		if motion.ev_run_stop:
			_settle.accent(Vector3(1.0, 0.0, 0.0), SETTLE_SHAPE)
		_settle.draw(Vector3.ZERO, 1.0)
	var pitch_axis: Vector3 = motion.to_skel * Vector3.UP.cross(motion.forward)
	var roll_axis: Vector3 = motion.to_skel * motion.forward
	# Breath: chest lifts back, shoulders rise (a turn about forward raises the left side, so the right
	# shoulder takes the negative turn), plus the stop settle's hitch on the shoulders.
	var b: float = _breath * _breath_show
	_Bones.rotate_bone(skel, _chest, pitch_axis * -deg_to_rad(lerpf(BREATH_CHEST_CALM_DEG, BREATH_CHEST_EXERT_DEG, _exert) * b))
	var rise: float = deg_to_rad(lerpf(BREATH_SHOULDER_CALM_DEG, BREATH_SHOULDER_EXERT_DEG, _exert) * b) \
			+ deg_to_rad(SETTLE_SHOULDER_DEG) * _settle.shown.x
	_Bones.rotate_bone(skel, _sh_r, roll_axis * -rise)
	_Bones.rotate_bone(skel, _sh_l, roll_axis * rise)
	_Bones.rotate_bone(skel, _pack, pitch_axis * -deg_to_rad(SETTLE_PACK_DEG) * _settle.shown.x)
	# Weight shift: hips over the loaded leg, the free hip drops, the spine takes the tilt back.
	var side_load: float = _shift.shown.x
	if absf(side_load) > 0.0001 and may_write(_Arbiter.Group.PELVIS):
		_Bones.translate_bone(skel, _hip, motion.to_skel * (motion.right * (side_load * SHIFT_HIPS) / motion.skel_scale))
		var drop: float = -side_load * deg_to_rad(SHIFT_DROP_DEG)
		_Bones.rotate_bone(skel, _hip, roll_axis * drop)
		_Bones.rotate_bone(skel, _spine, roll_axis * (-drop * SHIFT_SPINE_SHARE))
	# Slopes: lean toward uphill along the way he is walking.
	var lean: float = _slope_lean(dt)
	if absf(lean) > 0.0001:
		var flat: Vector3 = Vector3(motion.velocity.x, 0.0, motion.velocity.z)
		var dir: Vector3 = flat.normalized() if flat.length_squared() > 0.01 else motion.forward
		_Bones.rotate_bone(skel, _spine, motion.to_skel * (Vector3.UP.cross(dir) * lean))
	motion.dirty = true


func _tick_exertion(dt: float, fight: bool, standing: bool) -> void:
	var speed: float = Vector2(motion.velocity.x, motion.velocity.z).length()
	if motion.moving:
		_exert += RUN_EXERT_PER_S * clampf(speed / RUN_EXERT_SPEED, 0.0, 1.0) * dt
	if motion.ev_jolt:
		_exert += DASH_EXERT
	if motion.ev_landed and motion.impact_speed > LAND_EXERT_SPEED:
		_exert += LAND_EXERT
	if fight:
		_exert += COMBAT_EXERT_PER_S * dt
	if standing:
		_exert -= _exert * (1.0 - exp(-dt / EXERT_CALM_TIME))
	_exert = clampf(_exert, 0.0, 1.0)


## 0 = breathed out, 1 = full in: a quicker inhale, then a longer exhale, both eased.
func _breath_curve(p: float) -> float:
	if p < INHALE_SHARE:
		return smoothstep(0.0, 1.0, p / INHALE_SHARE)
	return 1.0 - smoothstep(0.0, 1.0, (p - INHALE_SHARE) / (1.0 - INHALE_SHARE))


func _draw_shift(_dt: float, settled: bool) -> void:
	var target: float = 0.0
	if settled and _still_t > SHIFT_AFTER:
		_shift_t += _Motion.EXPOSURE * _Motion.EXPOSURES_PER_DRAWING
		if _shift_t >= SHIFT_EVERY:
			_shift_t = 0.0
			_shift_side = -_shift_side
		target = _shift_side
	else:
		_shift_t = SHIFT_EVERY * 0.5
	_shift.draw(Vector3(target, 0.0, 0.0), SHIFT_APPROACH if settled else 1.0)


## The committed slope lean (radians, + = toward the way he walks).
func _slope_lean(dt: float) -> float:
	var target: float = 0.0
	var speed: float = Vector2(motion.velocity.x, motion.velocity.z).length()
	if motion.grounded and motion.moving and speed > 0.5:
		var cap: float = deg_to_rad(MAX_SLOPE_LEAN_DEG)
		target = clampf(atan2(motion.velocity.y, speed) * SLOPE_SHARE, -cap, cap)
	return _slope.update(target, deg_to_rad(SLOPE_DEADBAND_DEG), deg_to_rad(SLOPE_DWELL_DEG),
			SLOPE_DWELL_TIME, dt, motion.tick, SLOPE_MOVE_SHAPE)
