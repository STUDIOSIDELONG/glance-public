## [QUALITY-LADDER 2026-12-08] One graphics quality ladder every expensive system reads, so the game can run on
## weaker hardware without each system growing its own "low" path.
##
## Two halves:
## - Engine knobs this node applies itself: shadow atlas sizes and filters, MSAA cap, mesh LOD bias, and the costly
##   Environment / light features (SSR, SDFGI, volumetric fog, SSAO/SSIL, positional shadows, PSSM splits).
## - Opt-in knobs any system reads with `knob(&"name", authored_value)`: foliage density and distance, particle
##   amounts. A system that never asks keeps its authored values.
##
## HIGH is the authored game: it applies nothing and every knob returns the caller's own value, so the default tier
## changes nothing he sees. Lower tiers only ever switch features off or shrink them, never add.
##
## Other code (render styles, map scripts) toggles Environment features at runtime, so caps are re-asserted on a slow
## poll instead of once; a value someone else wrote since the last poll is remembered as the new authored value, which
## is what HIGH restores.
##
## Local presentation only: nothing here reaches a snapshot or a peer.
## Use through a preload const (no class_name): const _Quality = preload("res://addons/glance_commons/core/quality/quality_ladder.gd")
extends Node

## Switch. Off = the node is never created (Settings checks this) and knob() returns the authored value.
const QUALITY_LADDER_ENABLED: bool = true

enum { LOW, MEDIUM, HIGH }
const TIER_NAMES: PackedStringArray = ["low", "medium", "high"]
## Where the chosen tier persists (its own file, so Settings' save format is untouched).
const SAVE_PATH := "user://quality.cfg"
## Seconds between cap re-asserts; each poll touches a handful of resources, so this is far below a frame's cost.
const POLL_S: float = 1.0
## Auto tier: settle after a map load, then sample this long; step down while the mean frame is over the budget.
const AUTO_SETTLE_S: float = 3.0
const AUTO_SAMPLE_S: float = 4.0
const AUTO_BUDGET_MS: float = 1000.0 / 60.0 * 1.15

## Engine caps per tier. Missing key = leave the authored value. HIGH is empty on purpose.
const ENGINE: Array = [
	{   # LOW
		"dir_shadow_size": 2048, "dir_soft_quality": 1, "pos_soft_quality": 1, "pos_atlas_size": 2048,
		"msaa_cap": 0, "lod_threshold": 4.0,
		"ssr": false, "sdfgi": false, "volumetric_fog": false, "ssao": false, "ssil": false,
		"pssm_splits": 2, "positional_shadows": false,
	},
	{   # MEDIUM
		"dir_shadow_size": 4096, "dir_soft_quality": 2, "pos_soft_quality": 2, "pos_atlas_size": 4096,
		"msaa_cap": 1, "lod_threshold": 2.0,
		"ssr": false,
	},
	{},  # HIGH: the authored game
]
## Opt-in multipliers per tier, applied to the caller's authored value. HIGH is empty: knob() returns it unchanged.
const KNOBS: Array = [
	{ &"foliage_density": 0.4, &"foliage_distance": 0.6, &"particle_amount": 0.5 },
	{ &"foliage_density": 0.7, &"foliage_distance": 0.8, &"particle_amount": 0.75 },
	{},
]
const _ENV_PROPS := { "ssr": &"ssr_enabled", "sdfgi": &"sdfgi_enabled", "volumetric_fog": &"volumetric_fog_enabled",
		"ssao": &"ssao_enabled", "ssil": &"ssil_enabled" }

static var _tier: int = HIGH
static var _instance: Node = null

## The live tier (HIGH while the ladder is off).
static func tier() -> int:
	return _tier if QUALITY_LADDER_ENABLED else HIGH


## An opt-in knob: `authored` scaled for the live tier. A system calls this where it reads its own constant, e.g.
## `count = int(_Quality.knob(&"foliage_density", 1.0) * BASE_COUNT)`. Unknown names return `authored`.
static func knob(key: StringName, authored: float) -> float:
	if not QUALITY_LADDER_ENABLED:
		return authored
	return authored * float(KNOBS[_tier].get(key, 1.0))


## Change the tier from code (the console command and a future options row both land here).
static func set_tier(t: int, persist: bool = true) -> void:
	if _instance != null and is_instance_valid(_instance):
		_instance._set_tier(t, persist)


var _auto: bool = false
var _orig_project: Dictionary = {}
## Per Environment / light (by instance id): property -> [authored value, value we wrote].
var _orig: Dictionary = {}
var _holders: Array = []   # WeakRef of WorldEnvironment / Camera3D nodes (their environment is re-read each poll)
var _lights: Array = []    # WeakRef of Light3D nodes
## Set once an engine-wide cap was written, so HIGH on a fresh boot writes nothing at all.
var _engine_touched: bool = false
var _msaa_lowered: bool = false
var _poll_t: float = 0.0
var _auto_t: float = -1.0
var _auto_sum: float = 0.0
var _auto_n: int = 0


func _ready() -> void:
	_instance = self
	process_mode = Node.PROCESS_MODE_ALWAYS
	_orig_project = {
		"dir_shadow_size": int(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/size", 4096)),
		"dir_soft_quality": int(ProjectSettings.get_setting("rendering/lights_and_shadows/directional_shadow/soft_shadow_filter_quality", 2)),
		"pos_soft_quality": int(ProjectSettings.get_setting("rendering/lights_and_shadows/positional_shadow/soft_shadow_filter_quality", 2)),
	}
	var cfg := ConfigFile.new()
	var t: int = HIGH
	if cfg.load(SAVE_PATH) == OK:
		t = clampi(int(cfg.get_value("quality", "tier", HIGH)), LOW, HIGH)
		_auto = bool(cfg.get_value("quality", "auto", false))
	get_tree().node_added.connect(_on_node_added)
	_scan(get_tree().root)
	_set_tier(t, false)
	_hook_console.call_deferred()


func _set_tier(t: int, persist: bool) -> void:
	_tier = clampi(t, LOW, HIGH)
	_apply_engine()
	_apply_all()
	if persist:
		var cfg := ConfigFile.new()
		cfg.set_value("quality", "tier", _tier)
		cfg.set_value("quality", "auto", _auto)
		cfg.save(SAVE_PATH)


func _process(dt: float) -> void:
	_poll_t -= dt
	if _poll_t <= 0.0:
		_poll_t = POLL_S
		_apply_all()
	if _auto_t >= 0.0:
		_tick_auto(dt)


# --- engine-wide caps ------------------------------------------------------------------------------------

func _cap(key: String, authored):
	return ENGINE[_tier].get(key, authored)


func _apply_engine() -> void:
	if ENGINE[_tier].is_empty() and not _engine_touched:
		return
	_engine_touched = true
	RenderingServer.directional_shadow_atlas_set_size(int(_cap("dir_shadow_size", _orig_project["dir_shadow_size"])), true)
	RenderingServer.directional_soft_shadow_filter_set_quality(int(_cap("dir_soft_quality", _orig_project["dir_soft_quality"])))
	RenderingServer.positional_soft_shadow_filter_set_quality(int(_cap("pos_soft_quality", _orig_project["pos_soft_quality"])))
	_apply_viewport()


func _apply_viewport() -> void:
	var vp := get_viewport()
	if vp == null:
		return
	_cap_prop(vp, &"vp", &"positional_shadow_atlas_size", ENGINE[_tier].get("pos_atlas_size"), true)
	_cap_prop(vp, &"vp", &"mesh_lod_threshold", ENGINE[_tier].get("lod_threshold"), false)
	# MSAA is the player's own setting (Settings writes it on change): lowered here, and on the way back up set to
	# what Settings holds, so his choice stands at HIGH. Settings re-applies on its own change; the poll re-caps.
	var cap = ENGINE[_tier].get("msaa_cap")
	if cap != null and int(vp.msaa_3d) > int(cap):
		vp.msaa_3d = int(cap) as Viewport.MSAA
		_msaa_lowered = true
	elif cap == null and _msaa_lowered:
		_msaa_lowered = false
		var st = get_node_or_null(^"/root/Settings")
		if st != null:
			vp.msaa_3d = clampi(int(st.get("msaa_level")), 0, 3) as Viewport.MSAA


## Writes `cap` into `obj.prop` while it applies, and puts the authored value back when it does not. A value another
## script wrote since our last write becomes the new authored value. `lower_is_cap`: only lower an int toward it.
func _cap_prop(obj: Object, key, prop: StringName, cap, lower_is_cap: bool) -> void:
	var rec: Dictionary = _orig.get(key, {})
	var cur = obj.get(prop)
	if not rec.has(prop):
		rec[prop] = [cur, null]
	var entry: Array = rec[prop]
	if entry[1] != null and cur != entry[1]:
		entry[0] = cur   # someone else wrote it: that is the authored value now
		entry[1] = null
	if cap == null:
		if entry[1] != null:
			obj.set(prop, entry[0])
			entry[1] = null
	else:
		var want = cap
		if lower_is_cap and typeof(entry[0]) == TYPE_INT:
			want = mini(int(entry[0]), int(cap))
		if cur != want:
			obj.set(prop, want)
		entry[1] = want
	_orig[key] = rec


# --- environments and lights -----------------------------------------------------------------------------

func _on_node_added(n: Node) -> void:
	if n is WorldEnvironment or n is Camera3D or n is Light3D:
		_track(n)
		_apply_one.call_deferred(n)
	if n == get_tree().current_scene:
		_start_auto()


func _scan(n: Node) -> void:
	if n is WorldEnvironment or n is Camera3D or n is Light3D:
		_track(n)
	for c in n.get_children():
		_scan(c)


func _track(n: Node) -> void:
	if n is Light3D:
		_lights.append(weakref(n))
	else:
		_holders.append(weakref(n))


func _apply_one(n: Node) -> void:
	if not is_instance_valid(n):
		return
	if n is Light3D:
		_apply_light(n)
	elif (n is WorldEnvironment or n is Camera3D) and n.environment != null:
		_apply_env(n.environment)


func _apply_all() -> void:
	# The environment is re-read from its holder, so one swapped onto a WorldEnvironment later is capped too.
	var live: Array = []
	for w in _holders:
		var h = w.get_ref()
		if h != null and is_instance_valid(h):
			live.append(w)
			if h.environment != null:
				_apply_env(h.environment)
	_holders = live
	var lit: Array = []
	for w in _lights:
		var l = w.get_ref()
		if l != null and is_instance_valid(l):
			lit.append(w)
			_apply_light(l)
	_lights = lit
	_apply_viewport()


## [LOOK-STACK] Env and light caps are one top-priority layer on the object's look stack (core/look/look_stack.gd), so
## they compose over every other look writer and the stack owns "what was authored" and outside writes. The ladder
## uses the stack whatever LOOK_STACK_ENABLED says: that switch picks the path of the look writers it migrated.
const _Look = preload("res://addons/glance_commons/core/look/look_stack.gd")
const _LAYER := &"quality_caps"
const _LAYER_PRIORITY := 1000


func _apply_env(env: Environment) -> void:
	var caps := {}
	for k in _ENV_PROPS:
		var cap = ENGINE[_tier].get(k)
		if cap != null:
			caps[_ENV_PROPS[k]] = cap
	_set_layer(env, caps)


func _apply_light(l: Light3D) -> void:
	var caps := {}
	if l is DirectionalLight3D:
		# Judged on the authored mode (the stack's base), not the live one, which is ours while the cap holds.
		var splits = ENGINE[_tier].get("pssm_splits")
		var authored: int = int(l.directional_shadow_mode)
		if l.has_meta(&"_look_stack"):
			authored = int(_Look.of(l).base_value(&"directional_shadow_mode"))
		if splits != null and int(splits) == 2 and authored == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS:
			caps[&"directional_shadow_mode"] = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	else:
		var on = ENGINE[_tier].get("positional_shadows")
		if on != null:
			caps[&"shadow_enabled"] = bool(on)
	_set_layer(l, caps)


func _set_layer(obj: Object, caps: Dictionary) -> void:
	if caps.is_empty():
		if obj.has_meta(&"_look_stack"):
			_Look.of(obj).pop(_LAYER)
		return
	var st = _Look.of(obj)
	if st.layer_props(_LAYER) != caps:
		st.push(_LAYER, caps, 1.0, _LAYER_PRIORITY)


# --- auto tier -------------------------------------------------------------------------------------------

func _start_auto() -> void:
	if _auto:
		_auto_t = 0.0
		_auto_sum = 0.0
		_auto_n = 0


func _tick_auto(dt: float) -> void:
	_auto_t += dt
	if _auto_t < AUTO_SETTLE_S:
		return
	_auto_sum += dt * 1000.0
	_auto_n += 1
	if _auto_t < AUTO_SETTLE_S + AUTO_SAMPLE_S:
		return
	var mean: float = _auto_sum / maxf(1.0, float(_auto_n))
	if mean > AUTO_BUDGET_MS and _tier > LOW:
		_set_tier(_tier - 1, true)
		print("[quality] auto: mean frame %.1f ms over budget, stepping down to %s" % [mean, TIER_NAMES[_tier]])
		_start_auto()   # measure the new tier too
	else:
		_auto_t = -1.0


# --- console -----------------------------------------------------------------------------------------------

func _hook_console() -> void:
	var refs = get_node_or_null(^"/root/GameRefs")
	if refs == null:
		return
	if not refs.player_ready.is_connected(_on_player_ready):
		refs.player_ready.connect(_on_player_ready)
	if refs.player != null and is_instance_valid(refs.player):
		_on_player_ready()


func _on_player_ready() -> void:
	var refs = get_node_or_null(^"/root/GameRefs")
	var p = refs.player if refs != null else null
	if p == null or not is_instance_valid(p) or p.get("dev_console") == null:
		return
	if p.dev_console.has_method(&"register_command"):
		p.dev_console.register_command("quality", "Graphics quality ladder: high is the authored game, lower tiers switch costly features off.",
				"[low|medium|high|auto|status]", _cmd_quality)


func _cmd_quality(args: Array) -> void:
	var refs = get_node_or_null(^"/root/GameRefs")
	var con = refs.player.dev_console if refs != null and refs.player != null else null
	var a: String = str(args[0]).to_lower() if not args.is_empty() else "status"
	var i: int = TIER_NAMES.find(a)
	if i >= 0:
		_auto = false
		_set_tier(i, true)
	elif a == "auto":
		_auto = true
		_set_tier(HIGH, true)
		_start_auto()
	elif a != "status":
		if con: con.log_error("quality: low | medium | high | auto | status")
		return
	if con:
		con.log_success("quality %s%s  (%d environment holders, %d lights tracked)" % [TIER_NAMES[_tier],
				" (auto)" if _auto else "", _holders.size(), _lights.size()])
