extends Resource
## [MODIFIER-DEF 2026-11-27] Data for one modifier tag (Source 2 step 5, docs/source2_adopt_avoid.md):
## the tag, the ModifierStack.State bits it sets while live, its default duration and its refresh
## rule. The stack's shared vocabulary is a list of these (ModifierStack.DEFS), replacing the old
## STATE_OF_TAG table; a feature can also author its own .tres and call stack.apply_def(def).
##
## Core contract: names no feature or entity. No class_name; reference it through a preload:
##   const ModifierDef = preload("res://addons/glance_commons/core/modifier_def.gd")
##
## Only KEEP_MAX exists today (a re-apply never shortens a live modifier, which is what every
## stun / shell timer in the game already does). Add EXTEND / RESTART / purge flags when a feature
## needs them (rule of two), not before.

enum Refresh { KEEP_MAX }

@export var tag: StringName = &""
## ModifierStack.State bits OR'd together; 0 = a plain timer with no shared state.
@export var state: int = 0
## Seconds applied by apply_def() when no duration is passed; <= 0 = held until removed.
@export var duration: float = -1.0
@export var refresh: Refresh = Refresh.KEEP_MAX


static func make(p_tag: StringName, p_state: int, p_duration: float = -1.0) -> Resource:
	var d = load("res://addons/glance_commons/core/modifier_def.gd").new()
	d.tag = p_tag
	d.state = p_state
	d.duration = p_duration
	return d
