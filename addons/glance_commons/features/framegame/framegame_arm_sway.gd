extends "res://addons/glance_commons/features/framegame/framegame_layer.gd"
## [FRAMEGAME 2026-12-08] Arm sway for walking and rushing, driven by the STRIDE, never by springs or
## lag: each arm swings counter to its own side's leg, read from where the clip has the feet this frame
## (`foot_source`, Callable -> an object publishing last_foot_world_l/_r, the foot IK on the driller),
## so the swing is locked to the foot contacts and reads as rhythm, not flop. Amplitude follows speed;
## each arm has its own size and lateness in drawings (`amplitude_deg`, `delay`): the heavier weapon,
## its mass further out, swings smaller and a drawing later, the lighter one swings freer.
##
## Drawn on the drawing clock (on 2s). When he stops or leaves the ground, the swing settles back in
## one drawing and holds at zero. Each arm only sways where the pose arbiter gives it to this layer
## (`groups`; it claims at accent priority): an arm another layer owns (the guard stance, a lock, a gun
## holding its aim) settles to zero the same way, and when it owns neither arm the stride is not even
## read (the history records no swing, as when he stops).
## Only the upper arm turns; the hands follow their FK chains (the body block's closing guard re-glues
## the IK hands), and anything reading a weapon bone reads the swung weapon, as it rides the chest.

const _Bones = preload("res://addons/glance_commons/features/framegame/framegame_bones.gd")
const _Drawn = preload("res://addons/glance_commons/features/framegame/framegame_drawn.gd")

## The feet's fore-aft spread (metres) that counts as a full stride.
const STRIDE_REF: float = 0.35
## Speed (m/s) at which the swing reaches full amplitude, and below which there is none.
const FULL_SPEED: float = 9.0
const MIN_SPEED: float = 1.0
## Share of the way to the stride's pose each drawing takes while swinging, and on the settle.
const SWING_APPROACH: float = 1.0
const SETTLE_APPROACH: float = 1.0

## Upper-arm bones, the side each belongs to (1 = right, -1 = left), the full swing in degrees and the
## lateness in drawings.
var bones: PackedStringArray = PackedStringArray()
var side: PackedFloat32Array = PackedFloat32Array()
var amplitude_deg: PackedFloat32Array = PackedFloat32Array()
var delay: PackedInt32Array = PackedInt32Array()
var foot_source: Callable = Callable()
## Each bone's arbiter group (framegame_arbiter.gd Group).
var groups: PackedInt32Array = PackedInt32Array()

var _idx: PackedInt32Array = PackedInt32Array()
var _drawn: Array = []
var _history: PackedFloat32Array = PackedFloat32Array()   # stride swing per drawing, newest first
var _resolved: bool = false


func reset_layer() -> void:
	for d in _drawn:
		d.reset()
	_history.fill(0.0)


func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or motion == null or not motion.update(skel):
		return
	if not _resolved:
		_idx = _Bones.resolve(skel, bones)
		_drawn.clear()
		var longest: int = 0
		for i in _idx.size():
			_drawn.append(_Drawn.new())
			longest = maxi(longest, delay[i])
		_history.resize(longest + 1)
		_history.fill(0.0)
		_resolved = true
	if motion.just_resumed:
		reset_layer()
	if motion.draw_tick:
		_draw_sway()
	# + swings the hand forward: turning about (up x forward) by + tips a hanging arm backward.
	var axis: Vector3 = motion.to_skel * -Vector3.UP.cross(motion.forward)
	for i in _idx.size():
		_Bones.rotate_bone(skel, _idx[i], axis * _drawn[i].shown.x)
	motion.dirty = true


func _draw_sway() -> void:
	var swing: float = 0.0
	var owned: Array = []
	var any: bool = false
	for i in _drawn.size():
		var mine: bool = may_write(groups[i]) if i < groups.size() else true
		owned.append(mine)
		any = any or mine
	var free: bool = motion.grounded and any
	var speed: float = Vector2(motion.velocity.x, motion.velocity.z).length()
	var feet = foot_source.call() if foot_source.is_valid() else null
	if free and feet != null and speed > MIN_SPEED:
		var spread: float = (feet.last_foot_world_r - feet.last_foot_world_l).dot(motion.forward)
		# Right foot ahead: the left arm forward, the right arm back.
		swing = clampf(spread / STRIDE_REF, -1.0, 1.0) * clampf(speed / FULL_SPEED, 0.0, 1.0)
	for j in range(_history.size() - 1, 0, -1):
		_history[j] = _history[j - 1]
	_history[0] = swing
	for i in _drawn.size():
		var s: float = _history[mini(delay[i], _history.size() - 1)] if owned[i] else 0.0
		var target: float = -side[i] * s * deg_to_rad(amplitude_deg[i])
		_drawn[i].draw(Vector3(target, 0.0, 0.0), SWING_APPROACH if swing != 0.0 else SETTLE_APPROACH)
