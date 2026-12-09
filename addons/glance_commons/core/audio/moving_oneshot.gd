extends Node

## [SPATIAL-ONESHOT 2026-12-09] A positional sound that TRAVELS: a pooled AudioStreamPlayer3D whose
## position runs along a short path (from -> to, eased) expressed in an anchor's frame, re-placed every
## frame. Any entity can use it; the anchor is any Node3D (the camera, a body, a prop).
##
## Why a path in the anchor's frame: a cue that should sweep past the listener's head has to keep its
## relation to the head while the head moves, so the path is laid out in the anchor's basis and the
## anchor's position is read fresh each frame. `follow_rotation` picks whether the basis is read fresh
## too (the cue turns with the anchor) or frozen at the trigger (turning the anchor swings the cue
## around it, the way a real sound fixed in the world would).
##
## Doppler is computed here, not by the engine: the engine's tracking uses the true speed of sound, and
## at path speeds of a few m/s that is a ~2% pitch change nobody hears. Radial speed toward/away from
## the current camera is scaled by DOPPLER_GAIN, so an approaching cue rises and a leaving one falls by
## an audible amount, and it still reacts to the anchor's and listener's real motion.
##
## Cosmetic and local only: it reads the viewport's current camera as the listener and never touches
## gameplay state, so a multiplayer puppet must not call it for a remote player's cues.
##
## Usage (the caller reaches the script through a preload const; the manager node builds itself):
##   var h := MovingOneShot.play(tree, stream, camera, Vector3(0.4, 0, -1), Vector3(3, 0, 2.5), 0.5)
##   MovingOneShot.retarget(h, from, to)         # live path change, progress kept
##   MovingOneShot.release(h, Vector3(6, 0, 0), 0.4)   # travel there while fading, then stop

const SELF_PATH := "res://addons/glance_commons/core/audio/moving_oneshot.gd"

## Doppler switch. false = every voice keeps its play-time pitch.
const ONESHOT_DOPPLER_ENABLED: bool = true
## Multiplies the radial speed before the Doppler ratio, so path speeds of a few m/s are heard.
const DOPPLER_GAIN: float = 6.0
const SPEED_OF_SOUND_MPS: float = 343.0
## Doppler pitch is clamped to this ratio band around the play-time pitch.
const DOPPLER_PITCH_MIN: float = 0.8
const DOPPLER_PITCH_MAX: float = 1.25
## Hard cap on simultaneous voices; at the cap the oldest voice is stolen.
const VOICE_MAX: int = 12
## Near-hard left/right. Godot's stereo pan (AudioStreamPlayer3D _calc_output_vol_stereo) squares
## (1 - strength), so it peaks at 1.0 and FOLDS BACK above it: 2.0 is exactly mono. The project's
## audio/general/3d_panning_strength (1.0) multiplies this. A pure-side source at 0.9 is ~-20 dB in the
## far ear; pan follows the angle only, never the distance.
const PANNING_STRENGTH: float = 0.9
## Default distance at which a voice plays at its own volume; closer is capped (max_db), farther falls.
const UNIT_SIZE_M: float = 3.0
const MAX_DISTANCE_M: float = 60.0
## Fade floor: a release fade ends here and the voice stops.
const FADE_FLOOR_DB: float = -60.0

## Behind-the-head cue. Stereo pan is the same in front and behind, so a voice behind the camera's
## plane is muffled (a high shelf cut) and dipped, scaled smoothly by how far behind it sits. This is
## the cue that tells "travelling up your back" from "passing in front".
const ONESHOT_BEHIND_MUFFLE_ENABLED: bool = true
const BEHIND_SHELF_HZ: float = 2500.0
const BEHIND_SHELF_DB: float = -14.0
const BEHIND_DIP_DB: float = -3.0


class Voice:
	var player: AudioStreamPlayer3D
	var handle: int = 0
	var active: bool = false
	var anchor: Node3D = null
	var follow_rotation: bool = true
	var origin: Vector3 = Vector3.ZERO
	var basis: Basis = Basis.IDENTITY
	var from: Vector3 = Vector3.ZERO
	var to: Vector3 = Vector3.ZERO
	var t: float = 0.0
	var dur: float = 0.0
	var curve: float = 1.0
	var delay: float = 0.0
	var loop: bool = false
	var base_db: float = 0.0
	var base_pitch: float = 1.0
	var fade_t: float = 0.0
	var fade_dur: float = 0.0
	var fade_db: float = 0.0
	var last_dist: float = -1.0
	var started_msec: int = 0


static var _mgr: Node = null
static var _next_handle: int = 1

var _voices: Array[Voice] = []


## Start a travelling voice. `from`/`to` are offsets in the anchor's frame (world offsets when the
## anchor is null). `curve` is Godot's ease() curve over the path (below 1 = fast start, slow finish).
## `delay` holds the voice silent at its start point that long (layering offsets). A `loop` voice
## replays its stream until released. Returns a handle (0 = nothing played).
static func play(tree: SceneTree, stream: AudioStream, anchor: Node3D, from: Vector3, to: Vector3,
		duration: float, volume_db: float = 0.0, pitch: float = 1.0, bus: StringName = &"Master",
		delay: float = 0.0, loop: bool = false, follow_rotation: bool = true, curve: float = 0.4,
		unit_size: float = UNIT_SIZE_M) -> int:
	if tree == null or stream == null:
		return 0
	var m: Node = _ensure(tree)
	return m.call(&"_start", stream, anchor, from, to, duration, volume_db, pitch, bus, delay, loop,
			follow_rotation, curve, unit_size)


## Replace the path's endpoints, keeping its progress: a live source whose target moves each frame.
static func retarget(handle: int, from: Vector3, to: Vector3) -> void:
	var v: Voice = _find(handle)
	if v != null:
		v.from = from
		v.to = to


## Start a new leg from wherever the voice is now to `to` over `duration`.
static func move_to(handle: int, to: Vector3, duration: float, curve: float = 0.4) -> void:
	var v: Voice = _find(handle)
	if v == null:
		return
	v.from = _offset_now(v)
	v.to = to
	v.t = 0.0
	v.dur = duration
	v.curve = curve


## Travel to `to` while fading out over `duration`, then stop and free the voice.
static func release(handle: int, to: Vector3, duration: float) -> void:
	var v: Voice = _find(handle)
	if v == null:
		return
	move_to(handle, to, duration)
	v.loop = false
	v.fade_t = 0.0
	v.fade_dur = maxf(duration, 0.01)


static func set_volume(handle: int, volume_db: float) -> void:
	var v: Voice = _find(handle)
	if v == null or v.fade_dur > 0.0:
		return
	v.base_db = volume_db   # applied with the behind dip on the next frame


static func stop(handle: int) -> void:
	var v: Voice = _find(handle)
	if v != null:
		_deactivate(v)


static func is_live(handle: int) -> bool:
	return _find(handle) != null


static func _ensure(tree: SceneTree) -> Node:
	if _mgr != null and is_instance_valid(_mgr) and _mgr.is_inside_tree():
		return _mgr
	_mgr = load(SELF_PATH).new()
	_mgr.name = &"MovingOneShotPool"
	tree.root.add_child(_mgr)
	return _mgr


static func _find(handle: int) -> Voice:
	if handle == 0 or _mgr == null or not is_instance_valid(_mgr):
		return null
	for v in (_mgr.get(&"_voices") as Array):
		var vv: Voice = v
		if vv.active and vv.handle == handle:
			return vv
	return null


static func _offset_now(v: Voice) -> Vector3:
	var k: float = 1.0 if v.dur <= 0.0 else clampf(v.t / v.dur, 0.0, 1.0)
	return v.from.lerp(v.to, ease(k, v.curve))


static func _deactivate(v: Voice) -> void:
	v.active = false
	v.handle = 0
	v.anchor = null
	if is_instance_valid(v.player):
		v.player.stop()


func _ready() -> void:
	# Runs late so the camera and bodies have taken this frame's pose before voices are placed.
	process_priority = 1000
	process_mode = Node.PROCESS_MODE_ALWAYS


func _start(stream: AudioStream, anchor: Node3D, from: Vector3, to: Vector3, duration: float,
		volume_db: float, pitch: float, bus: StringName, delay: float, loop: bool,
		follow_rotation: bool, curve: float, unit_size: float) -> int:
	var v: Voice = _acquire()
	v.handle = _next_handle
	_next_handle += 1
	v.active = true
	v.anchor = anchor
	v.follow_rotation = follow_rotation
	v.origin = anchor.global_position if anchor != null else Vector3.ZERO
	v.basis = anchor.global_basis.orthonormalized() if anchor != null else Basis.IDENTITY
	v.from = from
	v.to = to
	v.t = 0.0
	v.dur = duration
	v.curve = curve
	v.delay = delay
	v.loop = loop
	v.base_db = volume_db
	v.base_pitch = pitch
	v.fade_t = 0.0
	v.fade_dur = 0.0
	v.fade_db = 0.0
	v.last_dist = -1.0
	v.started_msec = Time.get_ticks_msec()
	var p: AudioStreamPlayer3D = v.player
	p.stop()
	p.stream = stream
	p.bus = bus
	p.volume_db = volume_db
	# Capping at the voice's own level keeps a cue passing right by the ear from spiking louder.
	p.max_db = volume_db
	p.unit_size = unit_size
	p.pitch_scale = pitch
	p.emission_angle_enabled = false   # the behind-muffle sets it from the first placed frame
	p.global_position = v.origin + v.basis * from
	if delay <= 0.0:
		p.play()
	return v.handle


func _acquire() -> Voice:
	var oldest: Voice = null
	for v in _voices:
		if not v.active:
			return v
		if oldest == null or v.started_msec < oldest.started_msec:
			oldest = v
	if _voices.size() < VOICE_MAX:
		var nv := Voice.new()
		var p := AudioStreamPlayer3D.new()
		p.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		# No distance shelf (these sit near the listener). The shelf frequency is the behind-muffle's:
		# its gain only comes through the emission-angle term, driven per frame in _process.
		p.attenuation_filter_cutoff_hz = BEHIND_SHELF_HZ
		p.attenuation_filter_db = 0.0
		p.emission_angle_degrees = 0.1   # with the angle on, the emission term applies at any bearing
		p.panning_strength = PANNING_STRENGTH
		p.max_distance = MAX_DISTANCE_M
		# Not in "sfx3d": listener occlusion would muffle a cue that sweeps behind the camera into a wall.
		add_child(p)
		p.finished.connect(_on_finished.bind(nv))
		nv.player = p
		_voices.append(nv)
		return nv
	_deactivate(oldest)
	return oldest


func _on_finished(v: Voice) -> void:
	if not v.active:
		return
	if v.loop:
		v.player.play()
	else:
		_deactivate(v)


func _process(delta: float) -> void:
	var listener: Camera3D = get_viewport().get_camera_3d()
	for v in _voices:
		if not v.active:
			continue
		if is_instance_valid(v.anchor) and v.anchor.is_inside_tree():
			v.origin = v.anchor.global_position
			if v.follow_rotation:
				v.basis = v.anchor.global_basis.orthonormalized()
		if v.delay > 0.0:
			v.delay -= delta
			if v.delay <= 0.0:
				v.player.play()
		else:
			v.t += delta
		var pos: Vector3 = v.origin + v.basis * _offset_now(v)
		v.player.global_position = pos
		if ONESHOT_DOPPLER_ENABLED and listener != null and delta > 0.0:
			var dist: float = pos.distance_to(listener.global_position)
			if v.last_dist >= 0.0:
				var radial: float = (dist - v.last_dist) / delta * DOPPLER_GAIN
				var ratio: float = SPEED_OF_SOUND_MPS / maxf(SPEED_OF_SOUND_MPS + radial, 1.0)
				v.player.pitch_scale = v.base_pitch * clampf(ratio, DOPPLER_PITCH_MIN, DOPPLER_PITCH_MAX)
			v.last_dist = dist
		var behind: float = 0.0
		if ONESHOT_BEHIND_MUFFLE_ENABLED and listener != null:
			var local: Vector3 = listener.global_transform.affine_inverse() * pos
			var r: float = local.length()
			behind = clampf(local.z / r, 0.0, 1.0) if r > 0.01 else 0.0   # +z = behind the camera
		v.player.emission_angle_enabled = behind > 0.0
		v.player.emission_angle_filter_attenuation_db = BEHIND_SHELF_DB * behind
		var fade_done: bool = false
		if v.fade_dur > 0.0:
			v.fade_t += delta
			var k: float = clampf(v.fade_t / v.fade_dur, 0.0, 1.0)
			v.fade_db = linear_to_db(maxf(1.0 - k, 0.0001))
			fade_done = k >= 1.0
		# max_db tracks the level too: the inverse-distance boost is capped there, so a cue passing the ear
		# never spikes past its own level.
		var db: float = maxf(v.base_db + v.fade_db + BEHIND_DIP_DB * behind, FADE_FLOOR_DB)
		v.player.volume_db = db
		v.player.max_db = db
		if fade_done:
			_deactivate(v)
