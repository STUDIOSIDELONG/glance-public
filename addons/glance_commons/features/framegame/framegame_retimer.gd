extends RefCounted
## [FRAMEGAME 2026-12-08] Exposure retimer: plays a rig's hand-keyed clips on a deliberate exposure
## clock, with eased procedural in-betweens, instead of the uneven holds the export left them on.
##
## What the clips are (docs/framegame/SURVEY.md): stepped poses ("drawings") held for 1-7 frames of
## the 30 fps export with no pattern (a walk goes 3,3,2,2,3,2), plus single-pose holds. Per clip:
##   1. Find the drawings: every time any bone's key differs from its previous key.
##   2. Pick the clip's exposure from its action class (cycles and acting on 2s, snappy actions on 1s)
##      and fit a whole number of exposures into the clip's length, so loops and every length the
##      director reads stay exactly as they were.
##   3. Snap each drawing to its nearest exposure (in order, one per exposure; a clip drawn denser
##      than its exposure drops to the next finer rung, and one denser than every rung is left as is).
##   4. Fill each gap of the class's minimum exposures or more with eased in-betweens (slow-in/slow-out
##      for cycles and acting, fast-out/cushioned-in for snappy actions). Snappy actions stay tight: the
##      fast middle frames get no in-betweens (only their slow ends, the longer gaps, do), and the gap
##      out of the first drawing is never filled, so the wind-up pose is HELD and then the action
##      snaps. The last drawing of a non-looping clip is a held end pose. A gap longer than HOLD_GAP
##      is a deliberate hold and stays held. A bone that turns more than INBETWEEN_SNAP_DEG between two drawings is cut,
##      not blended (the state bridge's rule: an in-between of a near half-turn draws a pose neither end
##      has).
## Everything stays stepped (NEAREST keys), so the look is still drawn frames, just evenly exposed.
##
## Drawn overlap (2026-12-09): on locomotion (cycle) and attack (snap) clips the head and the free arms
## change drawing one exposure AFTER the hips, as an animator draws overlap: the parts the body carries
## arrive a drawing late, with no spring. Attacks never delay the lance arm (its contact keeps the
## clip's own timing) and gun clips never delay the gun arm (the shot keeps its pose). Bones match by
## name fragment, so a hand's fingers and IK target move with it.
##
## Loop convention (one for every looping clip): a loop is OPEN internally. The export closes some
## loops with a copy of the first pose exactly at the clip's length (never a drawing: playback wraps
## there) and some with a copy one drawing EARLY, so the first pose was shown twice across the seam.
## Both copies are dropped here, and the wrap is just the gap from the last drawing back to the first,
## eased like any other. A cycle's drawings are then laid EVENLY: every drawing gets the same whole
## number of exposures (the export's 2-vs-3-frame holds are noise, docs/framegame/SURVEY.md), so the
## cadence never stutters at the seam or mid-cycle; a cycle drawn faster than its rung drops to the
## finer rung and gets the same in-betweens on every drawing, the wrap included.
##
## Roll balance (2026-12-09, item 37): a clip in `roll_match` has one bone's ROLL (its turn about the
## rig's forward axis, `roll_axis`, in that bone's parent space) scaled about the cycle's mean so its
## swing is no wider than its reference clip's; every other part of the turn and every key time is
## kept. On the driller the Left strafe rolled the hips twice as wide as the Right one, and with the
## walk blend synced (framegame_walk_cadence.gd) a forward-left walk cycled the two together: the
## W+A rock. Balanced in the private copies only.
##
## No asset is edited: retimed clips are new Animation resources in new AnimationLibrary objects,
## swapped in under the same library names on switch-on, and the very same original library objects
## swapped back on switch-off. Clips are cached per source resource and shared by every rig.

## Exposure rungs, in seconds per drawing, from the project's animation clock (core/animation/anim_clock.gd).
## A class starts at its own rung and falls to finer ones when its drawings do not fit.
const _Clock = preload("res://addons/glance_commons/core/animation/anim_clock.gd")
const EXPOSURE_TWOS_24: float = _Clock.TWOS_24
const EXPOSURE_ONES_24: float = _Clock.ONES_24
const EXPOSURE_ONES_30: float = _Clock.ONES_30
## A gap between drawings longer than this (seconds) is an authored hold, never in-betweened.
const HOLD_GAP: float = 0.2
## Clips with fewer drawings than this are single poses or a pose and a hold: left untouched.
const MIN_DRAWINGS: int = 3
## A bone turning further than this between two drawings is cut there, not in-betweened.
const INBETWEEN_SNAP_DEG: float = 90.0
## What counts as a new drawing on a track.
const CHANGE_DEG: float = 0.3
const CHANGE_DISTANCE: float = 0.001

enum Ease { SMOOTH, OUT }

## Per class: [starting exposure (the clock's rung for that action), in-between ease, smallest gap (in
## exposures) that gets in-betweens, hold the first drawing (no in-betweens out of the wind-up),
## looping clips lay their drawings evenly (acting keeps its authored holds)].
const CLASSES: Dictionary = {
	&"cycle": [_Clock.ACTION_RUNGS[&"cycle"], Ease.SMOOTH, 2, false, true],
	&"acting": [_Clock.ACTION_RUNGS[&"acting"], Ease.SMOOTH, 2, false, false],
	&"snap": [_Clock.ACTION_RUNGS[&"snap"], Ease.OUT, 3, true, false],
	&"default": [_Clock.ACTION_RUNGS[&"default"], Ease.SMOOTH, 2, false, false],
}

## Overlap bone name fragments (case-insensitive substring of the track's bone).
const OVERLAP_HEAD: PackedStringArray = ["neck", "head"]
const OVERLAP_LANCE_ARM: PackedStringArray = ["shoulderl", "bicepl", "arml", "handl", "weaponl", "drill"]
const OVERLAP_GUN_ARM: PackedStringArray = ["shoulderr", "bicepr", "armr", "handr", "weaponr"]
## Clip-name prefixes whose right arm carries a gun shot (its pose must land on the shot).
const GUN_CLIP_PREFIXES: PackedStringArray = ["Fire_", "Chaingun_", "Shotgun_"]

static var _cache: Dictionary = {}   # source Animation -> retimed Animation (or the source itself)
static var _balanced: Dictionary = {}   # retimed Animation -> its roll-balanced copy (or itself)

var player: AnimationPlayer = null
var libraries: Array[StringName] = []
## Clip-name prefix -> class (StringName key of CLASSES). First match by longest prefix wins.
var class_prefixes: Dictionary = {}

## Clip name -> [reference clip name, bone name]: see "Roll balance" above. Empty = none.
var roll_match: Dictionary = {}
## The rig's forward axis in each roll_match bone's PARENT space (bone name -> Vector3).
var roll_axis: Dictionary = {}
var _original: Dictionary = {}   # library name -> AnimationLibrary that was there before switch-on
var _retimed: Dictionary = {}    # library name -> AnimationLibrary this retimer swapped in
## Readouts (nothing in the game reads these).
var clips_retimed: int = 0
var clips_kept: int = 0
var roll_readout: Dictionary = {}   # clip -> [its roll span, the reference's] (radians), before balancing


func _init(p_player: AnimationPlayer, p_libraries: Array[StringName], p_class_prefixes: Dictionary) -> void:
	player = p_player
	libraries = p_libraries
	class_prefixes = p_class_prefixes


func is_alive() -> bool:
	return is_instance_valid(player)


## [FRAMEGAME-WARM 2026-12-09] Load-time warm: retime ONE clip this retimer would build that the shared cache
## lacks; once every clip is cached, run apply once (the roll balance, also cached) and report true. A player's
## later apply then only hits the caches. The warm's player is an off-tree copy, so its library swap is harmless.
func warm_step() -> bool:
	if not is_instance_valid(player):
		return true
	for lib_name in libraries:
		if not player.has_animation_library(lib_name) or _retimed.has(lib_name):
			continue
		var lib: AnimationLibrary = player.get_animation_library(lib_name)
		for clip_name: StringName in lib.get_animation_list():
			var src: Animation = lib.get_animation(clip_name)
			if not _cache.has(src):
				_retimed_clip(src, clip_name)
				return false
	apply(true)
	return true


func apply(enable: bool) -> void:
	if not is_instance_valid(player):
		return
	if enable:
		for lib_name in libraries:
			if not player.has_animation_library(lib_name):
				continue
			var current: AnimationLibrary = player.get_animation_library(lib_name)
			if _retimed.get(lib_name) == current:
				continue
			var out := AnimationLibrary.new()
			for clip_name: StringName in current.get_animation_list():
				out.add_animation(clip_name, _retimed_clip(current.get_animation(clip_name), clip_name))
			_balance_rolls(out)
			_original[lib_name] = current
			_retimed[lib_name] = out
			player.remove_animation_library(lib_name)
			player.add_animation_library(lib_name, out)
		return
	for lib_name in _original.keys():
		# Only undo our own swap: if something replaced the library since, it owns that slot now.
		if player.has_animation_library(lib_name) and player.get_animation_library(lib_name) == _retimed[lib_name]:
			player.remove_animation_library(lib_name)
			player.add_animation_library(lib_name, _original[lib_name])
	_original.clear()
	_retimed.clear()


func _retimed_clip(src: Animation, clip_name: StringName) -> Animation:
	if _cache.has(src):
		var cached: Animation = _cache[src]
		if cached == src:
			clips_kept += 1
		else:
			clips_retimed += 1
		return cached
	var clip_class: StringName = _class_of(String(clip_name))
	var out: Animation = _retime(src, clip_class, _overlap_parts(String(clip_name), clip_class))
	_cache[src] = out
	if out == src:
		clips_kept += 1
	else:
		clips_retimed += 1
	return out


## Applies roll_match to the retimed library `lib` (once per source clip: the result is cached).
func _balance_rolls(lib: AnimationLibrary) -> void:
	for clip_name in roll_match.keys():
		var pair: Array = roll_match[clip_name]
		if not lib.has_animation(clip_name) or not lib.has_animation(pair[0]) or not roll_axis.has(pair[1]):
			continue
		var clip: Animation = lib.get_animation(clip_name)
		if _balanced.has(clip):
			lib.add_animation(clip_name, _balanced[clip])
			continue
		var axis: Vector3 = (roll_axis[pair[1]] as Vector3).normalized()
		var t: int = _rotation_track(clip, pair[1])
		var ref_t: int = _rotation_track(lib.get_animation(pair[0]), pair[1])
		if t < 0 or ref_t < 0:
			continue
		var amp: float = _roll_span(clip, t, axis)
		var ref_amp: float = _roll_span(lib.get_animation(pair[0]), ref_t, axis)
		roll_readout[clip_name] = [amp, ref_amp]
		var out: Animation = clip
		if amp > 0.0001 and ref_amp < amp:
			out = clip.duplicate() as Animation
			var mean: Quaternion = _mean_rotation(out, t)
			var k: float = ref_amp / amp
			for i in out.track_get_key_count(t):
				var q: Quaternion = out.track_get_key_value(t, i)
				var d: Quaternion = (q * mean.inverse()).normalized()
				if d.w < 0.0:
					d = -d
				var rv: Vector3 = d.get_axis() * d.get_angle() if d.get_angle() > 0.000001 else Vector3.ZERO
				var roll: float = rv.dot(axis)
				rv += axis * roll * (k - 1.0)
				var nd: Quaternion = Quaternion(rv.normalized(), rv.length()) if rv.length() > 0.000001 else Quaternion.IDENTITY
				out.track_set_key_value(t, i, (nd * mean).normalized())
			lib.add_animation(clip_name, out)
		_balanced[clip] = out


static func _rotation_track(clip: Animation, bone: String) -> int:
	for t in clip.get_track_count():
		if clip.track_get_type(t) == Animation.TYPE_ROTATION_3D and String(clip.track_get_path(t)).ends_with(":" + bone):
			return t
	return -1


static func _mean_rotation(clip: Animation, t: int) -> Quaternion:
	var n: int = clip.track_get_key_count(t)
	if n == 0:
		return Quaternion.IDENTITY
	var first: Quaternion = clip.track_get_key_value(t, 0)
	var sum: Quaternion = Quaternion(0, 0, 0, 0)
	for i in n:
		var q: Quaternion = clip.track_get_key_value(t, i)
		sum += q if q.dot(first) >= 0.0 else -q
	return sum.normalized()


## The roll's span (radians, max - min) of track `t` about `axis`, measured from the cycle's mean.
static func _roll_span(clip: Animation, t: int, axis: Vector3) -> float:
	var mean: Quaternion = _mean_rotation(clip, t)
	var lo: float = INF
	var hi: float = -INF
	for i in clip.track_get_key_count(t):
		var d: Quaternion = ((clip.track_get_key_value(t, i) as Quaternion) * mean.inverse()).normalized()
		if d.w < 0.0:
			d = -d
		var r: float = (d.get_axis() * d.get_angle()).dot(axis) if d.get_angle() > 0.000001 else 0.0
		lo = minf(lo, r)
		hi = maxf(hi, r)
	return hi - lo if hi >= lo else 0.0


func _class_of(clip_name: String) -> StringName:
	var best: StringName = &"default"
	var best_len: int = -1
	for prefix: String in class_prefixes:
		if prefix.length() > best_len and clip_name.begins_with(prefix):
			best = class_prefixes[prefix]
			best_len = prefix.length()
	return best


static func _is_transform(type: int) -> bool:
	return type == Animation.TYPE_POSITION_3D or type == Animation.TYPE_ROTATION_3D or type == Animation.TYPE_SCALE_3D


static func _differs(a: Variant, b: Variant) -> bool:
	if a is Quaternion:
		return rad_to_deg((a as Quaternion).angle_to(b as Quaternion)) > CHANGE_DEG
	return (a as Vector3).distance_to(b as Vector3) > CHANGE_DISTANCE


static func _sample(clip: Animation, track: int, time: float) -> Variant:
	match clip.track_get_type(track):
		Animation.TYPE_POSITION_3D:
			return clip.position_track_interpolate(track, time)
		Animation.TYPE_ROTATION_3D:
			return clip.rotation_track_interpolate(track, time)
	return clip.scale_track_interpolate(track, time)


static func _insert(clip: Animation, track: int, time: float, value: Variant) -> void:
	match clip.track_get_type(track):
		Animation.TYPE_POSITION_3D:
			clip.position_track_insert_key(track, time, value)
		Animation.TYPE_ROTATION_3D:
			clip.rotation_track_insert_key(track, time, value)
		_:
			clip.scale_track_insert_key(track, time, value)


static func _blend(a: Variant, b: Variant, w: float) -> Variant:
	if a is Quaternion:
		return (a as Quaternion).slerp(b as Quaternion, w)
	return (a as Vector3).lerp(b as Vector3, w)


static func _ease(u: float, kind: int) -> float:
	if kind == Ease.OUT:
		return 1.0 - (1.0 - u) * (1.0 - u)
	return u * u * (3.0 - 2.0 * u)


## True when every transform track holds the same pose at both drawing times (read just past each,
## as the drawings are sampled).
static func _same_pose(clip: Animation, t_a: float, t_b: float, length: float) -> bool:
	for track in clip.get_track_count():
		if not _is_transform(clip.track_get_type(track)) or clip.track_get_key_count(track) == 0:
			continue
		if _differs(_sample(clip, track, minf(t_a + 0.0005, length)), _sample(clip, track, minf(t_b + 0.0005, length))):
			return false
	return true


## Snaps `times` onto `slots` exposures of `exposure` seconds, in order, one drawing per exposure.
## Returns an empty array when they do not fit.
static func _snap(times: PackedFloat32Array, exposure: float, slots: int, loop: bool) -> PackedInt32Array:
	var out := PackedInt32Array()
	var last_allowed: int = slots - 1 if loop else slots
	var prev: int = -1
	for t in times:
		var slot: int = maxi(roundi(t / exposure), prev + 1)
		if slot > last_allowed:
			return PackedInt32Array()
		out.append(slot)
		prev = slot
	return out


## The bone fragments that draw one exposure late on this clip (empty: no overlap).
static func _overlap_parts(clip_name: String, clip_class: StringName) -> PackedStringArray:
	var parts := PackedStringArray()
	if clip_class != &"cycle" and clip_class != &"snap":
		return parts
	parts.append_array(OVERLAP_HEAD)
	var gun: bool = false
	for prefix in GUN_CLIP_PREFIXES:
		if clip_name.begins_with(prefix):
			gun = true
	if not gun:
		parts.append_array(OVERLAP_GUN_ARM)
	if clip_class == &"cycle":
		parts.append_array(OVERLAP_LANCE_ARM)
	return parts


static func _overlaps(clip: Animation, track: int, parts: PackedStringArray) -> bool:
	var bone: String = String(clip.track_get_path(track)).get_slice(":", 1).to_lower()
	if bone == "":
		return false
	for part in parts:
		if bone.find(part) != -1:
			return true
	return false


## Moves a rebuilt track's keys one exposure later. A loop's last drawing wraps to the start; a
## one-shot's end pose still lands on the clip's last key time.
static func _delay_track(clip: Animation, track: int, exposure: float, length: float, loop: bool) -> void:
	var keys: Array = []
	for k in clip.track_get_key_count(track):
		keys.append([clip.track_get_key_time(track, k), clip.track_get_key_value(track, k)])
	for k in range(clip.track_get_key_count(track) - 1, -1, -1):
		clip.track_remove_key(track, k)
	var last_value: Variant = keys[keys.size() - 1][1]
	for key in keys:
		var t: float = float(key[0]) + exposure
		if t >= length - 0.0001:
			if not loop:
				continue
			t -= length
		_insert(clip, track, maxf(t, 0.0), key[1])
	if not loop:
		_insert(clip, track, length, last_value)


func _retime(src: Animation, clip_class: StringName, overlap: PackedStringArray = PackedStringArray()) -> Animation:
	var length: float = src.length
	if length <= 0.0:
		return src
	# 1. Drawings: the union of every transform track's change times, at millisecond resolution.
	var marks: Dictionary = {0: true}
	for track in src.get_track_count():
		if not _is_transform(src.track_get_type(track)):
			continue
		var count: int = src.track_get_key_count(track)
		for k in range(1, count):
			if _differs(src.track_get_key_value(track, k - 1), src.track_get_key_value(track, k)):
				marks[roundi(src.track_get_key_time(track, k) * 1000.0)] = true
	if marks.size() < MIN_DRAWINGS:
		return src
	var ms: Array = marks.keys()
	ms.sort()
	# A loop's change AT its length is the wrap back to the first drawing, not a drawing of its own.
	var loop: bool = src.loop_mode != Animation.LOOP_NONE
	var last_time: float = length - 0.0005 if loop else length
	var times := PackedFloat32Array()
	for m in ms:
		if float(m) / 1000.0 <= last_time:
			times.append(float(m) / 1000.0)
	# Open the loop: a last drawing that repeats the first pose is the early closing copy, and
	# showing it would hold the first pose for two drawings across the seam.
	while loop and times.size() > 1 and _same_pose(src, times[0], times[times.size() - 1], length):
		times.remove_at(times.size() - 1)
	if times.size() < MIN_DRAWINGS:
		return src
	# 2-3. Exposure and snapping, falling down the rungs until the drawings fit.
	var spec: Array = CLASSES[clip_class]
	var ease_kind: int = spec[1]
	var min_gap_slots: int = spec[2]
	var hold_first: bool = spec[3]
	var even: bool = loop and spec[4]
	var slots: int = 0
	var exposure: float = 0.0
	var per_drawing: int = 0   # even cycles: exposures every drawing gets
	var snapped := PackedInt32Array()
	for rung: float in [EXPOSURE_TWOS_24, EXPOSURE_ONES_24, EXPOSURE_ONES_30]:
		if rung > float(spec[0]) + 0.0001:
			continue
		slots = maxi(1, roundi(length / rung))
		if even:
			if slots < times.size():
				continue
			per_drawing = maxi(1, roundi(float(slots) / float(times.size())))
			slots = per_drawing * times.size()
			exposure = length / float(slots)
			snapped = PackedInt32Array()
			for j in times.size():
				snapped.append(j * per_drawing)
			break
		exposure = length / float(slots)
		snapped = _snap(times, exposure, slots, loop)
		if not snapped.is_empty():
			break
	if snapped.is_empty():
		return src
	# 4. Rebuild every transform track that moves: drawings on their exposures, eased in-betweens.
	var out: Animation = src.duplicate() as Animation
	for meta_name: StringName in src.get_meta_list():
		out.set_meta(meta_name, src.get_meta(meta_name))
	out.set_meta(&"framegame_retimed", exposure)
	var n: int = times.size()
	var values: Array = []
	values.resize(n)
	var snap_rad: float = deg_to_rad(INBETWEEN_SNAP_DEG)
	for track in out.get_track_count():
		if not _is_transform(out.track_get_type(track)) or out.track_get_key_count(track) < 2:
			continue
		var moves: bool = false
		for j in n:
			# Just past the drawing time: NEAREST keys hold the value at or before the time.
			values[j] = _sample(src, track, minf(times[j] + 0.0005, length))
			if j > 0 and _differs(values[j - 1], values[j]):
				moves = true
		if not moves:
			continue
		for k in range(out.track_get_key_count(track) - 1, -1, -1):
			out.track_remove_key(track, k)
		for j in n:
			var a: Variant = values[j]
			var slot_a: int = snapped[j]
			_insert(out, track, float(slot_a) * exposure, a)
			var slot_b: int
			var b: Variant
			var gap: float
			if j + 1 < n:
				slot_b = snapped[j + 1]
				b = values[j + 1]
				gap = times[j + 1] - times[j]
			elif loop:
				slot_b = slots
				b = values[0]
				gap = length - times[j] + times[0]
			else:
				continue
			if even:
				# The export's hold lengths are noise in a cycle: the drawn gap is what is shown.
				gap = float(per_drawing) * exposure
			if slot_b - slot_a < min_gap_slots or gap > HOLD_GAP or (hold_first and j == 0):
				continue
			if a is Quaternion and (a as Quaternion).angle_to(b as Quaternion) > snap_rad:
				continue
			for s in range(slot_a + 1, slot_b):
				var u: float = float(s - slot_a) / float(slot_b - slot_a)
				_insert(out, track, float(s) * exposure, _blend(a, b, _ease(u, ease_kind)))
		if not overlap.is_empty() and _overlaps(out, track, overlap):
			_delay_track(out, track, exposure, length, loop)
		out.track_set_interpolation_type(track, Animation.INTERPOLATION_NEAREST)
		out.track_set_interpolation_loop_wrap(track, false)
	return out
