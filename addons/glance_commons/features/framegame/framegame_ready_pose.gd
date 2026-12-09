extends "res://addons/glance_commons/features/framegame/framegame_layer.gd"
## [PERCEPTION 2026-12-09] The "ready" drawing: just before a long wait hands control back (hit stun,
## the pogo re-press cooldown, the lunge cooldown), the body squares up for a moment: chest lifts, hips
## settle into the knees. Why (docs/PERCEPTION.md, "visible end to every wait"): a wait whose end the eye
## can see feels shorter than one that just stops, and the player can time the next press to it.
## Presentation only. It READS the wait timers through `waits` and never writes, extends or gates them,
## so it can never delay an input; a press (motion.ev_input) cuts the drawing at once so the new
## action's first drawing reads clean.
## Entity-agnostic: `waits` is a list of Callables -> seconds left, supplied by the profile; any rig with
## timers can wear it. Follows `test perception` (core/perception/perception.gd) as well as framegame.
## Arbiter (framegame_arbiter.gd): claim &ready_pose, ADD on CHEST and PELVIS; stands aside while a group's
## owner is at parry priority or above (the parry pose is his "steady").

const _Bones = preload("res://addons/glance_commons/features/framegame/framegame_bones.gd")
const _Perception = preload("res://addons/glance_commons/core/perception/perception.gd")
const _Clock = preload("res://addons/glance_commons/core/animation/anim_clock.gd")

## The drawing fires when a wait has this long left: two exposures on 1s, so its strongest drawing lands
## on the frame control comes back.
const READY_LEAD_S: float = 2.0 * _Clock.ONES_24
## Waits shorter than this never get a ready drawing (a twitch on every short lockout would be noise).
const READY_MIN_WAIT_S: float = 0.35
## The pose at full weight: chest tips back (up, squared) by this, hips drop this far (grounded only).
const READY_CHEST_DEG: float = 3.0
const READY_HIP_DROP_M: float = 0.02
## The drawing, exposure by exposure on 1s (snap class): snap in, hold, ease out. No overshoot, no ring.
const READY_SHAPE: PackedFloat32Array = [1.0, 1.0, 0.55, 0.2]

var chest_bone: String = ""
var hip_bone: String = ""
## Callables -> float: seconds left on each wait this rig shows a ready drawing for.
var waits: Array = []

var _chest: int = -1
var _hip: int = -1
var _resolved: bool = false
var _peak: PackedFloat32Array = PackedFloat32Array()   # longest seen per wait since it last started
var _prev: PackedFloat32Array = PackedFloat32Array()
var _beat: int = -1
var _shown: float = 0.0


func reset_layer() -> void:
	_peak.fill(0.0)
	_prev.fill(0.0)
	_beat = -1
	_shown = 0.0


func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or motion == null or not motion.update(skel):
		return
	if not _resolved:
		_chest = skel.find_bone(chest_bone)
		_hip = skel.find_bone(hip_bone)
		_peak.resize(waits.size())
		_prev.resize(waits.size())
		reset_layer()
		_resolved = true
	if not _Perception.on or motion.just_resumed:
		reset_layer()
		return
	_watch()
	if motion.ev_input and _beat >= 0:
		_beat = -1   # the hand acted: the new action's drawing owns the body now
		_shown = 0.0
	if motion.tick and _beat >= 0:
		if _beat < READY_SHAPE.size():
			_shown = READY_SHAPE[_beat]
			_beat += 1
		else:
			_beat = -1
			_shown = 0.0
	if _shown > 0.0:
		_write(skel)


## Start the drawing on the frame a long-enough wait crosses READY_LEAD_S.
func _watch() -> void:
	for i in waits.size():
		var w: Callable = waits[i]
		var left: float = float(w.call()) if w.is_valid() else 0.0
		if left > _prev[i] + 0.0001:
			_peak[i] = left   # the wait (re)started: measure it from here
		if _prev[i] > READY_LEAD_S and left <= READY_LEAD_S and _peak[i] >= READY_MIN_WAIT_S:
			_beat = 0
		_prev[i] = left


func _low(group: int) -> bool:
	var arb = motion.arbiter
	return arb == null or arb.owner_priority(group) < _Arbiter.PRIORITY_PARRY


func _write(skel: Skeleton3D) -> void:
	if _low(_Arbiter.Group.CHEST) and may_write(_Arbiter.Group.CHEST):
		# up x v tips a bone toward v: toward -forward = chest back and up.
		var lean: Vector3 = -motion.forward * deg_to_rad(READY_CHEST_DEG) * _shown
		_Bones.rotate_bone(skel, _chest, motion.to_skel * Vector3.UP.cross(lean))
	if motion.grounded and _low(_Arbiter.Group.PELVIS) and may_write(_Arbiter.Group.PELVIS):
		var drop: Vector3 = Vector3.DOWN * READY_HIP_DROP_M * _shown
		_Bones.translate_bone(skel, _hip, motion.to_skel * (drop / motion.skel_scale))
	motion.dirty = true
