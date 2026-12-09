extends RefCounted
## [SHOWRUNNER 2026-12-09] The shot caller over the directors. It moves nothing itself: it decides WHEN.
##
## the designer, Dec 9: "a showrunner, a shot caller". The dash FOV spike was two directors each sure they owned the
## same moment. Each director (camera_ride's arbiter, the framegame pose arbiter, intent, audio, the mask
## flashes) already settles who wins inside its own channel; nothing settled it ACROSS channels. This does,
## one level up and no higher (a director for the showrunner would only add lag and a second opinion).
##
## The contract (three calls, all static, nothing ticks):
## - Emitters CUE a beat when a big moment happens: `_Show.cue(&"parry")`. A beat holds the spotlight for its
##   hold time. A higher beat takes it at once; a lower one cued while a higher one holds is refused (the
##   return value says so) and its director should keep that move small or skip it.
## - Directors that spend the player's eyes on a big move ask `share(&"their_beat")`: 1 when the spotlight is
##   theirs or nobody's, falling to 0 while somebody else's beat holds. Multiply the move's weight by it.
## - Small life (breathing, idle sway, camera ride sway, idle glances, bag eyes) reads `life()`: 0 during any
##   beat, easing back to 1 over RELEASE_S after it. `calm()` ramps 0 -> 1 only after CALM_S without a beat,
##   for extras that should only ever appear in a quiet stretch.
## Readers ask lazily, when they draw; the answer is worked out from the clock, so the whole layer costs a few
## integer compares per question and nothing per frame.
##
## Local presentation only: it never touches gameplay timing, physics or what other peers see, so it needs no
## sync. Cue only for what THIS player sees (cue_for() drops remote players' beats).
## One switch: `test showrunner` (static `on`, default on). Off = every share()/life() answers 1, calm() 1.
## Use through a preload const (no class_name, matching core/perception/perception.gd).

## The master switch (features/dev_test/test_showrunner.gd).
static var on: bool = true

## Beats, most important first: [priority, hold seconds]. Hold = how long the moment owns the player's eyes,
## from its cue (re-cueing the same beat extends it). Values in docs/DESIGN_VALUES.md [SHOWRUNNER].
const BEATS: Dictionary = {
	&"keepsake_break": [100, 0.7],   # a keepsake shatters off a host
	&"parry": [95, 0.6],             # a landed parry (shot-block answer or guard parry)
	&"unhook": [90, 0.6],            # a mask unhooks its chain to reach a keepsake
	&"dash_block": [85, 0.45],       # the player commits a dash block inside a shot block (the answer is still coming)
	&"shot_block": [80, 0.45],       # an enemy caught your shot: the answer is coming
	&"keepsake_crack": [70, 0.35],   # a keepsake part cracks off (not the last)
	&"hit": [60, 0.3],               # the player takes a hit
	&"dash": [40, 0.35],             # a dash or air dash
	&"close": [30, 0.4],             # [CAMCLOSE] an enemy in the player's face: the camera's two-shot
	&"pogo": [25, 0.4],              # [CAMPOGODRILL] a pogo drill contact
	&"rush": [20, 0.4],              # [CAMRUSH] the rush pull-out taking over
}
## A beat name missing from BEATS cues at this priority and hold (a new emitter works before it's tabled).
const DEFAULT_BEAT: Array = [50, 0.4]
## After a beat's hold ends, small life and yielding directors ease back over this long (seconds).
const RELEASE_S: float = 0.5
## Seconds with no beat before calm() starts to rise, and how long it takes to reach 1.
const CALM_S: float = 1.5
const CALM_RAMP_S: float = 1.0
## Beats kept for the console readout.
const HISTORY_MAX: int = 8

static var _beat: StringName = &""
static var _prio: int = -1
static var _until_ms: int = 0       # hold end of the current beat
static var _last_end_ms: int = -1000000   # hold end of the latest beat (for calm())
static var _history: Array = []      # [ms, beat, source, granted]


## Cues `beat`. True = it holds the spotlight now; false = a higher beat holds it (the caller's director should
## keep that moment small). Always true with the switch off.
static func cue(beat: StringName, source: StringName = &"") -> bool:
	if not on:
		return true
	var now: int = Time.get_ticks_msec()
	var row: Array = BEATS.get(beat, DEFAULT_BEAT)
	var prio: int = int(row[0])
	var until: int = now + int(float(row[1]) * 1000.0)
	var granted: bool = now >= _until_ms or prio >= _prio
	if granted:
		if beat != _beat or now >= _until_ms:
			_beat = beat
			_prio = prio
			_until_ms = until
		else:
			_until_ms = maxi(_until_ms, until)
		_last_end_ms = maxi(_last_end_ms, _until_ms)
	_history.append([now, beat, source, granted])
	if _history.size() > HISTORY_MAX:
		_history.pop_front()
	return granted


## cue() only when `who` is this machine's own player (or anything local): a remote peer's beat is not ours.
static func cue_for(who: Node, beat: StringName, source: StringName = &"") -> bool:
	if who != null and is_instance_valid(who) and who.is_inside_tree() and who.multiplayer.has_multiplayer_peer() \
			and not who.is_multiplayer_authority():
		return false
	return cue(beat, source)


## The beat holding the spotlight now, or &"" (nobody's).
static func spotlight() -> StringName:
	if not on or Time.get_ticks_msec() >= _until_ms:
		return &""
	return _beat


## How much a director whose big move belongs to `beat` may spend: 1 = all of it (its beat, or no beat),
## 0 = none (another beat holds), easing back over RELEASE_S.
static func share(beat: StringName) -> float:
	if not on or beat == _beat:
		return 1.0
	return 1.0 - _quiet()


## Small life's share: 0 while any beat holds, back to 1 over RELEASE_S.
static func life() -> float:
	if not on:
		return 1.0
	return 1.0 - _quiet()


## 0 -> 1 only after CALM_S with no beat: extras that belong to quiet stretches alone.
static func calm() -> float:
	if not on:
		return 1.0
	var since: float = float(Time.get_ticks_msec() - _last_end_ms) / 1000.0
	return clampf((since - CALM_S) / CALM_RAMP_S, 0.0, 1.0)


static func _quiet() -> float:
	var now: int = Time.get_ticks_msec()
	if now < _until_ms:
		return 1.0
	var t: float = float(now - _until_ms) / 1000.0 / RELEASE_S
	if t >= 1.0:
		return 0.0
	return 1.0 - t * t * (3.0 - 2.0 * t)


## One line per recent beat, newest last (console readout).
static func describe() -> String:
	var now: int = Time.get_ticks_msec()
	var out: PackedStringArray = PackedStringArray()
	for h: Array in _history:
		out.append("%.1fs ago %s%s%s" % [float(now - int(h[0])) / 1000.0, h[1],
				(" from " + String(h[2])) if h[2] != &"" else "", "" if h[3] else " (refused)"])
	var sl: StringName = spotlight()
	out.append("now: %s, life %.2f, calm %.2f" % [sl if sl != &"" else &"calm", life(), calm()])
	return "\n".join(out)
