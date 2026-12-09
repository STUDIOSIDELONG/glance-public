extends "res://addons/glance_commons/features/framegame/framegame_layer.gd"
## [FRAMEGAME 2026-12-08] A heavy look-at: a chain of bones turns (yaw) and peers (leans toward the
## target and tips with its height) like a desk lamp's head following someone. Drawn, not sprung: it
## steps on the exposure clock, `drawings_every` exposures per drawing (a heavy thing on 2s), and acts in
## deliberate MOVES instead of tracking:
## - it holds its look until the target has wandered more than MOVE_START_DEG away;
## - then it plays one move (MOVE_SHAPE): an anticipation drawing the other way, a fast travel, ONE
##   overshoot drawing past the target, ONE settle drawing, and a held end pose;
## - a shove of the body (a hit, framegame_motion.gd ev_jolt) knocks the head round in one drawing,
##   then it comes back with one overcorrection drawing and settles (KNOCK_SHAPE).
## Never rings: every overshoot is a single drawing, written into the shape.
##
## Generic: `target` is a Callable returning the world point to look at (or null = nobody, relax to
## rest), the chain and its shares come from the rig's profile. Yaw is measured against the rig's
## own facing (motion.forward), so the layer works whether or not the body itself turns.

const _Bones = preload("res://addons/glance_commons/features/framegame/framegame_bones.gd")
const _Drawn = preload("res://addons/glance_commons/features/framegame/framegame_drawn.gd")

## Furthest the head turns from the body's facing either way, unless the rig sets `max_turn_deg`.
const MAX_TURN_DEG: float = 150.0
## The look holds until the target is this far from where the head points, then a move starts.
const MOVE_START_DEG: float = 12.0
## One move, drawing by drawing, as the share of the way from the old look to the new one:
## anticipation (held two drawings), travel, one overshoot, one settle, the end pose.
const MOVE_SHAPE: PackedFloat32Array = [-0.08, -0.08, 0.25, 0.7, 1.12, 0.97, 1.0]
## A hit's knock: the knocked drawing, two drawings back, one overcorrection past the look, settle.
const KNOCK_SHAPE: PackedFloat32Array = [1.0, 0.55, 0.15, -0.15, 0.0]
## The biggest knock a hit can draw (its size per m/s^2 is the profile's `jolt_turn_per_accel`).
const MAX_KNOCK_DEG: float = 35.0
## Peer: lean toward the target, tip up/down with its height; it follows the turn's drawings with an
## overdamped approach (share of the gap per drawing).
const PEER_DEG: float = 9.0
const PITCH_SHARE: float = 0.5
const MAX_PITCH_DEG: float = 18.0
const PEER_APPROACH: float = 0.45

var target: Callable = Callable()
## Chain root to tip and each bone's share of the turn and of the peer (shares sum to about 1).
var bones: PackedStringArray = PackedStringArray()
var turn_share: PackedFloat32Array = PackedFloat32Array()
var peer_share: PackedFloat32Array = PackedFloat32Array()
## Knock in degrees per m/s^2 of the body's sideways acceleration relative to where the head points
## (a hit shoving the body knocks the head round). 0 = off.
var jolt_turn_per_accel: float = 0.0
## Height of the "eyes" above the skeleton origin, world metres (where the peer pitch is measured from).
var eye_height: float = 1.5
## Exposures per drawing: 2 = on 2s.
var drawings_every: int = 2
## Furthest the head turns from the body's facing. 180 or more = all the way round (a head on a free
## spindle): every move then takes the short way from where it looks now, so a target walking round
## behind it never makes the head swing back the long way.
var max_turn_deg: float = MAX_TURN_DEG

var _idx: PackedInt32Array = PackedInt32Array()
var _resolved: bool = false
var _yaw = _Drawn.new()      # held = the look; accents = knocks
var _peer = _Drawn.new()
var _look: float = 0.0       # the committed look (end pose of the last move)
var _from: float = 0.0
var _to: float = 0.0
var _beat: int = -1          # drawing index inside the current move, -1 = holding
var _expo: int = 0


func reset_layer() -> void:
	_yaw.reset()
	_peer.reset()
	_look = 0.0
	_beat = -1
	_expo = 0


func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or motion == null or not motion.update(skel):
		return
	if not _resolved:
		_idx = _Bones.resolve(skel, bones)
		_resolved = true
	if motion.just_resumed:
		reset_layer()
	if motion.tick:
		_expo += 1
		# A hit draws on its own frame; otherwise one drawing every `drawings_every` exposures.
		if _expo >= drawings_every or motion.ev_jolt:
			_expo = 0
			_draw_look(skel)
	var up_skel: Vector3 = motion.to_skel * Vector3.UP
	var peer_skel: Vector3 = motion.to_skel * _peer.shown
	var yaw: float = _yaw.shown.x
	for i in _idx.size():
		if _idx[i] < 0:
			continue
		_Bones.rotate_bone(skel, _idx[i], peer_skel * peer_share[i])
		_Bones.rotate_bone(skel, _idx[i], up_skel * (yaw * turn_share[i]))
	motion.dirty = true


func _draw_look(skel: Skeleton3D) -> void:
	# Nobody to look at: back to the body's facing (the short way round on a free spindle).
	var desired: float = _look + wrapf(-_look, -PI, PI) if max_turn_deg >= 180.0 else 0.0
	var peer_target: Vector3 = Vector3.ZERO
	var point = target.call() if target.is_valid() else null
	if point is Vector3:
		var eye: Vector3 = skel.global_position + Vector3.UP * eye_height
		var to: Vector3 = (point as Vector3) - eye
		var flat: Vector3 = Vector3(to.x, 0.0, to.z)
		if flat.length_squared() > 0.01:
			var raw: float = wrapf(atan2(flat.x, flat.z) - atan2(motion.forward.x, motion.forward.z), -PI, PI)
			if max_turn_deg >= 180.0:
				desired = _look + wrapf(raw - _look, -PI, PI)
			else:
				desired = clampf(raw, -deg_to_rad(max_turn_deg), deg_to_rad(max_turn_deg))
			var dir: Vector3 = flat.normalized()
			var pitch: float = clampf(atan2(to.y, flat.length()) * PITCH_SHARE, -deg_to_rad(MAX_PITCH_DEG), deg_to_rad(MAX_PITCH_DEG))
			# up x d tips the head toward d; the pitch tips it along the same line, up or down.
			peer_target = Vector3.UP.cross(dir) * (deg_to_rad(PEER_DEG) - pitch)
	if motion.ev_jolt and jolt_turn_per_accel != 0.0:
		var facing: float = atan2(motion.forward.x, motion.forward.z) + _yaw.shown.x
		var side: Vector3 = Vector3(cos(facing), 0.0, -sin(facing))
		var lateral: float = motion.jolt_accel.x * side.x + motion.jolt_accel.z * side.z
		var knock: float = clampf(lateral * jolt_turn_per_accel, -MAX_KNOCK_DEG, MAX_KNOCK_DEG)
		_yaw.accent(Vector3(deg_to_rad(knock), 0.0, 0.0), KNOCK_SHAPE)
	# Moves: hold the look, or play the current move a drawing at a time; a new move only starts once
	# the last one has landed its end pose.
	if _beat < 0 and absf(desired - _look) > deg_to_rad(MOVE_START_DEG):
		_from = _look
		_to = desired
		_beat = 0
	var shown_look: float = _look
	if _beat >= 0:
		shown_look = lerpf(_from, _to, MOVE_SHAPE[_beat])
		_beat += 1
		if _beat >= MOVE_SHAPE.size():
			_look = _to
			_beat = -1
	_yaw.draw(Vector3(shown_look, 0.0, 0.0), 1.0)
	_peer.draw(peer_target, PEER_APPROACH)
