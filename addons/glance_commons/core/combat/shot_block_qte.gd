extends RefCounted
## [SHOT-BLOCK-QTE 2026-11-27] An entity-agnostic tracked ACTIVE STATE for "your shot was blocked":
## the window between an enemy catching a shot (enemy_gun_block) and the returning answer resolving
## on the victim (guarded / parried / hit), or the safety cap running out. It is a quick-time
## event, so it is tracked like one: one started / ended pair per window, with an outcome, so a HUD,
## telemetry or the victim's own reaction can attribute it without polling anything.
##   const ShotBlockQTE = preload("res://addons/glance_commons/core/combat/shot_block_qte.gd")
##   ShotBlockQTE.begin(victim, source, shot)             # emitter: the catch
##   ShotBlockQTE.resolve_defense(victim, side, parried)   # emitter: the answer was guarded / parried
##   ShotBlockQTE.resolve(victim, ShotBlockQTE.Outcome.HIT)
##   ShotBlockQTE.of(victim).started.connect(...)          # listener (created on demand)
## Core contract: names no feature or entity. It lives on the victim through the component
## registry, mirrors itself onto the victim's ModifierStack as &"shot_blocked" (HELD while live, so
## any system can ask `mods.has(&"shot_blocked")`), and caps itself with a SceneTree timer - it
## never ticks and needs nobody to tick it.

signal started(source: Object, shot: Object)
signal ended(outcome: int)

enum Outcome { BLOCKED_L, BLOCKED_R, BLOCKED_C, PARRIED, HIT, TIMEOUT }

const ENABLED: bool = true   # status=needs-testing owner=perf (kill switch: no state, no signals)
const TAG: StringName = &"shot_blocked"
## Safety cap: a window that never hears its answer (the shot is lost, the answer flies off) ends as
## TIMEOUT. Longer than the slowest catch -> rope return -> urchin flight seen in the dam (~1.6 s).
const CAP_SECONDS: float = 2.5
const PATH: String = "res://addons/glance_commons/core/combat/shot_block_qte.gd"
const _Components = preload("res://addons/glance_commons/core/component_registry.gd")
const _ModifierStack = preload("res://addons/glance_commons/core/modifier_stack.gd")
const _Show = preload("res://addons/glance_commons/core/showrunner/showrunner.gd")   # [SHOWRUNNER] catch + parry are beats

var active: bool = false
var source: Object = null
var shot: Object = null
var started_ms: int = -1
var last_outcome: int = -1
var dbg_starts: int = 0
var dbg_ends: int = 0
var _owner_ref: WeakRef = null
var _serial: int = 0


## The victim's component; `create` attaches one on first use (any entity can be a victim).
static func of(victim: Object, create: bool = true):
	if victim == null or not is_instance_valid(victim):
		return null
	var s: Script = load(PATH)
	var c = _Components.get_component(victim, s)
	if c == null and create:
		c = s.new()
		c._owner_ref = weakref(victim)
		_Components.attach(victim, c)
	return c


static func begin(victim: Object, src: Object, shot_obj: Object, cap: float = CAP_SECONDS) -> void:
	if not ENABLED:
		return
	var c = of(victim)
	if c != null:
		c._begin(src, shot_obj, cap)


static func resolve(victim: Object, outcome: int) -> void:
	var c = of(victim, false)
	if c != null:
		c._end(outcome)


## The answer was defended: `side` 0 left / 1 middle / 2 right (the answer's attack side).
static func resolve_defense(victim: Object, side: int, parried: bool) -> void:
	resolve(victim, Outcome.PARRIED if parried else
			(Outcome.BLOCKED_L if side == 0 else (Outcome.BLOCKED_R if side == 2 else Outcome.BLOCKED_C)))


func _mods():
	var o = _owner_ref.get_ref() if _owner_ref != null else null
	return _Components.get_component(o, _ModifierStack) if o != null else null


func _begin(src: Object, shot_obj: Object, cap: float) -> void:
	if active:
		_end(Outcome.TIMEOUT)   # a fresh catch replaces an unanswered one: keep the pairs 1:1
	active = true
	source = src
	shot = shot_obj
	started_ms = Time.get_ticks_msec()
	_cue(&"shot_block")
	dbg_starts += 1
	_serial += 1
	var m = _mods()
	if m != null:
		m.apply(TAG, _ModifierStack.HELD)
	var o = _owner_ref.get_ref() if _owner_ref != null else null
	if o is Node and (o as Node).is_inside_tree() and cap > 0.0:
		var serial: int = _serial
		(o as Node).get_tree().create_timer(cap, false, true).timeout.connect(
				func() -> void:
					if active and _serial == serial:
						_end(Outcome.TIMEOUT))
	started.emit(src, shot_obj)


func _end(outcome: int) -> void:
	if not active:
		return
	active = false
	last_outcome = outcome
	if outcome == Outcome.PARRIED:
		_cue(&"parry")
	dbg_ends += 1
	source = null
	shot = null
	var m = _mods()
	if m != null and m.has(TAG):
		m.remove(TAG)
	ended.emit(outcome)


## [SHOWRUNNER] Beats are presentation: cue_for drops a remote peer's (the victim may not be this machine's player).
func _cue(beat: StringName) -> void:
	var o = _owner_ref.get_ref() if _owner_ref != null else null
	if o is Node:
		_Show.cue_for(o as Node, beat, &"shot_block_qte")
