extends RefCounted
## [CORE-CONTRACTS 2026-11-26] DamageResult: the typed contract for what ONE resolved hit did,
## the Dictionary SectionedHealth.resolve_attack builds and CombatSystem's resolve_* routes
## enrich and return. Core contract: names no feature or entity. No class_name; preload it:
##   const DamageResult = preload("res://addons/glance_commons/core/combat/damage_result.gd")
##
## A VIEW over the result Dictionary (no copy), with the defaults the readers already assume,
## so typed and Dictionary readers can never disagree. Add a new outcome key HERE first.

const DEFAULTS: Dictionary = {
	&"accepted": false,        # the hit was taken (not deduped, not rejected)
	&"pending": false,         # an MP client reported it; the host settles it
	&"duplicate": false,       # same attack identity already landed
	&"phase_hit": false,
	&"health_hit": false,      # health (not shield) took damage
	&"health_damage": 0.0,
	&"killed": false,
	&"stun": false,
	&"blocked": false,
	&"shield_contact": false,  # physically touched armour
	&"shield_damage": 0,
	&"bracket_break": false,   # a shield side broke
	&"center_break": false,
	&"body_disc": false,
	&"recovery_hit": false,
	&"overhead_exposed": false,
	&"native_shell_contact": false,
	&"lance_wrong_section_block": false,
	&"side": -1,
	&"kind": -1,
	&"reward_count": 0,
	&"attack_source": "",      # "lance" / "orb"
}

var _data: Dictionary


static func of(data: Dictionary) -> RefCounted:
	var r = load("res://addons/glance_commons/core/combat/damage_result.gd").new()
	r._data = data
	return r


func to_dict() -> Dictionary:
	return _data


func has(key: StringName) -> bool:
	return _data.has(String(key))


func get_value(key: StringName):
	return _data.get(String(key), DEFAULTS.get(key))


# --- Typed accessors (read-only: resolve_* owns writing the outcome) ---
var accepted: bool:
	get: return _data.get("accepted", false)
var pending: bool:
	get: return _data.get("pending", false)
var duplicate: bool:
	get: return _data.get("duplicate", false)
var health_hit: bool:
	get: return _data.get("health_hit", false)
var health_damage: float:
	get: return float(_data.get("health_damage", 0.0))
var killed: bool:
	get: return _data.get("killed", false)
var stun: bool:
	get: return _data.get("stun", false)
var blocked: bool:
	get: return _data.get("blocked", false)
var shield_contact: bool:
	get: return _data.get("shield_contact", false)
var shield_damage: int:
	get: return int(_data.get("shield_damage", 0))
var bracket_break: bool:
	get: return _data.get("bracket_break", false)
var center_break: bool:
	get: return _data.get("center_break", false)
var side: int:
	get: return _data.get("side", -1)
var kind: int:
	get: return _data.get("kind", -1)
var reward_count: int:
	get: return int(_data.get("reward_count", 0))
var attack_source: String:
	get: return String(_data.get("attack_source", ""))
