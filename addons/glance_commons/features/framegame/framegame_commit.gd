extends RefCounted
## [FRAMEGAME 2026-12-08] Pose-to-pose decision for one angle (an aim yaw, a stance direction, a
## lean): it HOLDS its committed pose rock still and only moves when the target has clearly left it.
## That is what keeps a character from looking drunk: small mouse jitter and drifting inputs never
## move it; a real change is one decisive move.
## - Commit: the target is past `deadband` from the held pose, or past `dwell_band` for `dwell_time`.
## - Move: a short drawn shape (`shape`, shares of the way from the old pose to the new): fast travel,
##   then the new pose, held. A move longer than `big_band` plays `big_shape` instead (on the driller:
##   one small committed overshoot, kept for big turns only; small moves land dead on, so the core never
##   wobbles). The shape is picked once, when the move starts. One drawing per exposure tick
##   (framegame_motion.gd `tick`, on 1s): the snap itself is quick, the holds are long.
## - No retargeting mid-move: the move lands, then the next decision is taken from the held pose, and
##   not before the pose has held for MIN_HOLD_TIME (a target that keeps moving, like a lock-on target
##   strafing round him, can never chain moves into an oscillation).
## Callers wrap angles (pass the target near `held`). Allocated once per layer, never per frame.

## Seconds a landed pose holds before the next move may start.
const MIN_HOLD_TIME: float = 0.2

var held: float = 0.0     # the committed pose
var shown: float = 0.0    # what to draw this frame
var goal: float = 0.0     # where the current move ends (= held while holding)
var _from: float = 0.0
var _beat: int = -1       # drawing index in the current move, -1 = holding
var _off_t: float = 0.0
var _held_t: float = MIN_HOLD_TIME
var _shape: PackedFloat32Array = PackedFloat32Array()


func reset(value: float = 0.0) -> void:
	held = value
	shown = value
	goal = value
	_beat = -1
	_off_t = 0.0
	_held_t = MIN_HOLD_TIME


func moving() -> bool:
	return _beat >= 0


## Call every frame: dwell time counts on the frame clock, drawings advance on `tick` only.
func update(target: float, deadband: float, dwell_band: float, dwell_time: float, dt: float,
		tick: bool, shape: PackedFloat32Array, big_shape: PackedFloat32Array = PackedFloat32Array(),
		big_band: float = INF) -> float:
	if _beat < 0:
		_held_t += dt
	if _beat < 0 and _held_t >= MIN_HOLD_TIME:
		var off: float = absf(target - held)
		var start: bool = off > deadband
		if not start and off > dwell_band:
			_off_t += dt
			start = _off_t >= dwell_time
		elif not start:
			_off_t = 0.0
		if start:
			_from = held
			goal = target
			_shape = big_shape if big_shape.size() > 0 and absf(goal - _from) > big_band else shape
			_beat = 0
			_off_t = 0.0
	if tick and _beat >= 0:
		shown = lerpf(_from, goal, _shape[_beat])
		_beat += 1
		if _beat >= _shape.size():
			held = goal
			shown = goal
			_beat = -1
			_held_t = 0.0
	return shown
