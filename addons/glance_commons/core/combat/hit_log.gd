extends RefCounted
## [HIT-LOG 2026-11-27] Source 2 step 8 (docs/source2_adopt_avoid.md): a dev-only ring buffer of
## resolved hits, so "why did that hit do nothing" is answered by data. CombatSystem calls record()
## once at the resolve exit; nothing records while `enabled` is false, so the cost when off is one
## static bool test per resolved hit (never per tick).
##   const HitLog = preload("res://addons/glance_commons/core/combat/hit_log.gd")
##   HitLog.enabled = true            # console `hitlog 1`, probe step `hitlog on`
##   print(HitLog.dump(10))           # newest last
## Core contract: names no feature or entity; reads the HitEvent / DamageResult keys only.

const CAPACITY: int = 64
## The context keys worth a column (HitEvent.DEFAULTS names); anything else is left out.
const CTX_KEYS: Array[StringName] = [&"attack_kind", &"lance", &"orbgun", &"lance_swipe_side",
	&"health_damage", &"committed_max_charge", &"fully_charged_shot", &"light_melee", &"slam_contact"]
## The result keys worth a column (DamageResult names).
const RESULT_KEYS: Array[StringName] = [&"accepted", &"blocked", &"pending", &"shield_contact",
	&"shield_damage", &"health_hit", &"bracket_break", &"side", &"refused"]

static var enabled: bool = false
static var _ring: Array = []
static var _next: int = 0
static var total: int = 0


## One resolved hit. `ctx` is the HitEvent context Dictionary, `result` the resolve route's result
## Dictionary (or a DamageResult's to_dict()); `target` / `attacker` are optional, named in the line.
static func record(ctx: Dictionary, result: Dictionary, target: Object = null, attacker: Object = null) -> void:
	if not enabled:
		return
	var e: Dictionary = {&"ms": Time.get_ticks_msec(), &"frame": Engine.get_physics_frames(),
		&"target": _name(target), &"attacker": _name(attacker)}
	for k in CTX_KEYS:
		if ctx.has(String(k)):
			e[k] = ctx[String(k)]
	for k in RESULT_KEYS:
		if result.has(String(k)):
			e[k] = result[String(k)]
		elif result.has(k):
			e[k] = result[k]
	total += 1
	if _ring.size() < CAPACITY:
		_ring.append(e)
	else:
		_ring[_next] = e
	_next = (_next + 1) % CAPACITY


static func clear() -> void:
	_ring.clear()
	_next = 0
	total = 0


## The last `count` hits, oldest first, as Dictionaries.
static func last(count: int = CAPACITY) -> Array:
	var ordered: Array = []
	if _ring.size() < CAPACITY:
		ordered = _ring.duplicate()
	else:
		ordered = _ring.slice(_next) + _ring.slice(0, _next)
	return ordered.slice(maxi(0, ordered.size() - count))


## Human-readable lines for the console / probe log.
static func dump(count: int = 16) -> String:
	var rows: Array = last(count)
	var lines: PackedStringArray = ["hit_log: %d recorded (%d shown, enabled=%s)" % [total, rows.size(), str(enabled)]]
	for e in rows:
		var parts: PackedStringArray = []
		for k in e:
			if k in [&"ms", &"frame", &"target", &"attacker"]:
				continue
			parts.append("%s=%s" % [k, str(e[k])])
		lines.append("  f%d %s -> %s: %s" % [e[&"frame"], e[&"attacker"], e[&"target"], " ".join(parts)])
	return "\n".join(lines)


static func _name(o: Object) -> String:
	if o == null or not is_instance_valid(o):
		return "-"
	return String(o.name) if o is Node else o.get_class()
