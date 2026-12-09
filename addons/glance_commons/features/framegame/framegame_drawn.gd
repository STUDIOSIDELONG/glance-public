extends RefCounted
## [FRAMEGAME 2026-12-08] Drawn secondary motion, the one "integrator" every framegame layer uses
## (scalars ride in x). It replaces the round-1 damped springs, which rang and read as jello on top of
## stepped clips. A drawn value only changes on an exposure tick (framegame_motion.gd `tick`) and holds
## between ticks, like a drawing:
## - `draw(target, approach)` moves the held pose a share of the way to its target each drawing:
##   overdamped by construction, it can never overshoot or ring.
## - `accent(offset, shape, delay)` inserts a short run of drawings on top (an event's overshoot and its
##   settle, a landing's squash and its recovery): drawing k adds offset * shape[k], then it is gone.
##   `delay` drawings of nothing first, so a chain can overlap by whole drawings instead of by springs.
## Allocated once per layer, never per frame.

## Below this distance the held pose snaps onto its target, so a settled bone is exactly at rest.
const SNAP: float = 0.0001

var held: Vector3 = Vector3.ZERO
var shown: Vector3 = Vector3.ZERO
var _accent: Vector3 = Vector3.ZERO
var _shape: PackedFloat32Array = PackedFloat32Array()
var _beat: int = 0
var _active: bool = false


## One drawing: call on exposure ticks only; between ticks read `shown`.
func draw(target: Vector3, approach: float) -> Vector3:
	held = held.lerp(target, clampf(approach, 0.0, 1.0))
	if held.distance_squared_to(target) < SNAP * SNAP:
		held = target
	shown = held
	if _active:
		if _beat >= 0:
			if _beat < _shape.size():
				shown += _accent * _shape[_beat]
			else:
				_active = false
		_beat += 1
	return shown


func accent(offset: Vector3, shape: PackedFloat32Array, delay: int = 0) -> void:
	_accent = offset
	_shape = shape
	_beat = -maxi(0, delay)
	_active = true


func busy() -> bool:
	return _active


func reset() -> void:
	held = Vector3.ZERO
	shown = Vector3.ZERO
	_accent = Vector3.ZERO
	_active = false
	_beat = 0
