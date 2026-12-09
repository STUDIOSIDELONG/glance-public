extends Node
## [BODY-WEIGHT 2026-12-09] One weight per entity that every system reads. Before this, gravity, knockback, the
## prop weight classes, mask drag and the combat camera each held their own number, so a heavy thing could fall
## light, shrug a knock and drag easily all at once. Now an entity carries ONE value here (its base kg plus whatever
## rides on it) and each system asks for the share it needs:
##   BodyWeight.kg(e)              total kg: base + loads (masks, attached things)
##   BodyWeight.ratio(e)           kg / REF_KG (the player's own body is 1.0)
##   BodyWeight.gravity_scale(e)   heavier than you falls harder; written onto the host's own gravity member
##   BodyWeight.knock_scale(e)     heavier than you takes less of every knock (Knockback.resist_scale folds it in)
##   BodyWeight.set_load(e, key, kg)   something rides on it ("If we attach anything to them ... that adds to
##                                 their weight", the mask-entity ask): every reader above feels it at once
##
## The reference is the player's body: only things HEAVIER than you are changed, so a light enemy keeps the feel it
## was tuned to and the weight only ever adds heft (both scales are clamped to that side).
##
## Where the base kg comes from (first that applies): the host's `body_weight_kg` opt-in property (enemies, like the
## other enemy_combat_rules opt-ins), else a RigidBody3D's own mass (props, the punching bag), else REF_KG.
## A host that already declares `knockback_resistance` was tuned at its base weight, so for it the weight scales only
## what has been ADDED since (calibrated); a host without one is judged on its absolute weight.
## A host whose own systems already turn weight into feel (the player: the bag's weight tiers own its gravity and
## knockback) attaches with response_owned, so it reports its kg to everyone but is never scaled twice.
##
## Gravity is written, not multiplied at each reader: the host's own `gravity` member (a CharacterBody mover) or a
## RigidBody3D's gravity_scale, so every existing reader (the movers, Knockback's rise solves, the gun's tractor)
## sees the same number with no per-tick cost. A write only happens while the value is still the one this component
## last wrote, so another owner (a freeze hold, the console's setgravity) is never stomped.
##
## Multiplayer: the weight is derived from authored data and gameplay loads every peer applies the same way; it
## never writes velocity, so it adds no new authority. Off (`switch body_weight off`): every scale is 1.0 and the
## written gravities go back to their authored values.
## Core contract: names no feature. Use through a preload const (no class_name).

const _Sw = preload("res://addons/glance_commons/core/dev/switches.gd")
const _Components = preload("res://addons/glance_commons/core/component_registry.gd")
const _PATH := "res://addons/glance_commons/core/physics/body_weight.gd"

const NODE_NAME := &"BodyWeight"
const GROUP := &"body_weight"
## The player's body: the weight everything else is judged against.
const REF_KG: float = 80.0
## How fast heft turns into a stronger pull: gravity x ratio^GRAVITY_EXP, capped at GRAVITY_SCALE_MAX.
const GRAVITY_EXP: float = 0.2
const GRAVITY_SCALE_MAX: float = 1.35
## How fast heft turns into knock resistance: knock x (REF / kg)^KNOCK_EXP, never below KNOCK_SCALE_MIN.
const KNOCK_EXP: float = 0.6
const KNOCK_SCALE_MIN: float = 0.3
## The older "anything attached" meta (mask_drag's host_extra_mass): read as one load so its writers keep working.
const LEGACY_LOAD_META := &"host_extra_mass"

static var enabled: bool = false
static var _defined: bool = false
## [WORLD-GRAVITY 2026-12-09] One world pull (audit A1: four gravities, so the turtle and every crate fell slower than
## the player). On, every weighted body's authored gravity is replaced by the PLAYER's base gravity (his tuned
## reference, read live, so the gravity thread's base changes carry over) times its weight scale; rigid bodies get
## the matching gravity_scale against the project gravity. The player's own state multipliers (heavy_fall, speedme,
## apex hang) stay his: they are how the player moves, not what the world weighs. Off = each body's authored gravity.
static var world_enabled: bool = false
## The response-owned body whose `gravity` is the world's (the player). A WeakRef: a static must never keep a node.
static var _world_src: WeakRef = null

var host: Node = null
var response_owned: bool = false
var _loads: Dictionary = {}
var _gravity_kind: int = 0   # 0 none, 1 host `gravity` member, 2 RigidBody3D gravity_scale
var _base_gravity: float = 0.0
var _written_gravity: float = 0.0


## The live switch value (defines the switch on first use, after this script is fully loaded: a static
## initialiser cannot hand the registry a Callable to its own script).
static func on() -> bool:
	if not _defined:
		_defined = true
		enabled = _Sw.define(&"body_weight", true, "physics",
				"One weight per entity: heavier than you falls harder, takes less knockback, drags slower and frames wider",
				Callable(load(_PATH), &"_on_switch"), "needs-testing")
		world_enabled = _Sw.define(&"world_gravity", false, "physics",
				"One world gravity: every weighted body falls on the player's base gravity x its weight (off = each body's own authored gravity)",
				Callable(load(_PATH), &"_on_world_switch"), "needs-testing")
	return enabled


static func _on_switch(v: bool) -> void:
	enabled = v
	var loop := Engine.get_main_loop() as SceneTree
	if loop == null:
		return
	for w in loop.get_nodes_in_group(GROUP):
		w.apply()


static func _on_world_switch(v: bool) -> void:
	world_enabled = v
	var loop := Engine.get_main_loop() as SceneTree
	if loop == null:
		return
	for w in loop.get_nodes_in_group(GROUP):
		w._sync_world_watch()
		w.apply()


## The world's base pull (u/s²): the player's own `gravity`, or 0 when no player has attached yet.
static func world_g() -> float:
	var src: Object = _world_src.get_ref() if _world_src != null else null
	if src == null or not is_instance_valid(src):
		return 0.0
	return float(src.get("gravity"))


## Give `h` its weight component once (a no-op returning the existing one). Its base kg is resolved live from the
## host (see the header), so a host that sets its mass after attaching is still read right.
static func attach(h: Node, response_owned_: bool = false) -> Node:
	if h == null or not is_instance_valid(h):
		return null
	var w: Node = h.get_node_or_null(NodePath(String(NODE_NAME)))
	if w != null:
		return w
	on()
	w = load(_PATH).new()
	w.name = NODE_NAME
	w.host = h
	w.response_owned = response_owned_
	w.add_to_group(GROUP)
	h.add_child(w)
	_Components.attach(h, w)
	w._capture_gravity()
	if response_owned_ and w._gravity_kind == 1:
		_world_src = weakref(h)   # [WORLD-GRAVITY] the reference body: its gravity is the world's
	# Deferred: a host often sets its mass / gravity later in the same _ready.
	w.call_deferred(&"_recapture_and_apply")
	return w


static func of(e: Object) -> Node:
	if e == null or not is_instance_valid(e) or not (e is Node):
		return null
	return (e as Node).get_node_or_null(NodePath(String(NODE_NAME)))


## Total kg of `e`: its component's base + loads, else what the body itself says.
static func kg(e: Object) -> float:
	var w: Node = of(e)
	if w != null:
		return w.total_kg()
	return _base_kg_of(e) + _legacy_load(e)


static func ratio(e: Object) -> float:
	return kg(e) / REF_KG


## Something riding on `e` under `key` (0 or less removes it). Attaches the component if `e` has none.
static func set_load(e: Node, key: StringName, load_kg: float) -> void:
	var w: Node = attach(e)
	if w == null:
		return
	var old: float = float(w._loads.get(key, 0.0))
	if is_equal_approx(old, maxf(load_kg, 0.0)):
		return
	if load_kg <= 0.0:
		w._loads.erase(key)
	else:
		w._loads[key] = load_kg
	w.apply()


## The pull multiplier on `e`'s gravity (1.0 when off, unweighted, response-owned or not heavier than you).
static func gravity_scale(e: Object) -> float:
	var w: Node = of(e)
	if not enabled or w == null or w.response_owned:
		return 1.0
	return clampf(pow(w.total_kg() / REF_KG, GRAVITY_EXP), 1.0, GRAVITY_SCALE_MAX)


## The share of a knock `e` keeps for its weight (1.0 when off, unweighted, response-owned or not heavier).
static func knock_scale(e: Object) -> float:
	var w: Node = of(e)
	if not enabled or w == null or w.response_owned:
		return 1.0
	var s: float = _knock_curve(w.total_kg())
	if "knockback_resistance" in w.host:
		s /= _knock_curve(_base_kg_of(w.host))   # calibrated: its resistance was tuned at its base weight
	return clampf(s, KNOCK_SCALE_MIN, 1.0)


static func _knock_curve(k: float) -> float:
	return clampf(pow(REF_KG / maxf(k, 0.001), KNOCK_EXP), 0.0, 1.0)


# --- Shared weight rules [WEIGHT-RULES 2026-12-09] ------------------------------------------------------------------
# The rules of docs/bible/12_weight.md as pure functions, so the camera, hit-stop, sound, pulls and framegame turn the
# same kg into the same feel instead of each authoring its own guess. Reading one changes nothing by itself: each
# system that adopts one is its own land, because each replaces numbers he already tuned.

## Hit-stop: the heavier body in a contact holds the frame longer (a bigger mass takes longer to stop and turn).
const HOLD_PER_RATIO: float = 0.25
const HOLD_SCALE_MAX: float = 1.5
## A plain landing of the player (kg x speed^2 of this is strength 1): the yardstick for shakes, thuds and dust.
const REF_LAND_SPEED: float = 18.0


## Multiplier on a contact's hold for the heavier of `a` and `b` (1.0 when off or neither is heavier than you).
static func hold_scale(a: Object, b: Object) -> float:
	if not enabled:
		return 1.0
	var r: float = maxf(ratio(a), ratio(b))
	return clampf(1.0 + HOLD_PER_RATIO * (r - 1.0), 1.0, HOLD_SCALE_MAX)


## How hard `e` hit something at `speed` (u/s), as kinetic energy against the player's plain landing: the one
## number a camera shake, a thud's level and a dust burst should scale on, so a heavy body landing slowly can
## still out-shake a light one landing fast. Read whether or not the switch is on (it is a measurement).
static func impact_strength(e: Object, speed: float) -> float:
	return kg(e) * speed * speed / (REF_KG * REF_LAND_SPEED * REF_LAND_SPEED)


## The speed share any pull, drag or tractor should move `e` at: the knock curve, so what is hard to knock away is
## equally hard to haul in (1.0 when off or not heavier than you).
static func pull_scale(e: Object) -> float:
	if not enabled:
		return 1.0
	return clampf(_knock_curve(kg(e)), KNOCK_SCALE_MIN, 1.0)


## A limb swinging from its root with a load at its end (an arm from the shoulder carrying a weapon), treated as a
## physical pendulum. Returns Vector2(period scale, amplitude scale) against the same limb empty: a loaded arm swings
## slower (period up, so it lags in drawings) and through a smaller arc at the same stride (amplitude = 1 / period).
##   limb_kg, limb_len    the bare limb (a uniform rod hung from its root)
##   load_kg, load_reach  the load's mass and how far from the root its centre of mass sits (past the hand for a
##                        forward-heavy gun, at the hand for a pole balanced in the grip)
##   load_inertia         the load's own moment about its centre of mass (a long pole resists turning: m L^2 / 12)
static func limb_swing(limb_kg: float, limb_len: float, load_kg: float, load_reach: float, load_inertia: float = 0.0) -> Vector2:
	var bare_i: float = limb_kg * limb_len * limb_len / 3.0
	var bare_md: float = limb_kg * limb_len * 0.5
	var i: float = bare_i + load_kg * load_reach * load_reach + load_inertia
	var md: float = bare_md + load_kg * load_reach
	var period: float = sqrt((i / maxf(md, 0.0001)) / (bare_i / maxf(bare_md, 0.0001)))
	return Vector2(period, 1.0 / maxf(period, 0.0001))


static func _base_kg_of(e: Object) -> float:
	if e == null or not is_instance_valid(e):
		return REF_KG
	if "body_weight_kg" in e:
		return float(e.get("body_weight_kg"))
	if e is RigidBody3D:
		return (e as RigidBody3D).mass
	return REF_KG


static func _legacy_load(e: Object) -> float:
	return float(e.get_meta(LEGACY_LOAD_META, 0.0)) if e is Object and is_instance_valid(e) else 0.0


func total_kg() -> float:
	var t: float = _base_kg_of(host) + _legacy_load(host)
	if host.has_method(&"body_weight_extra_kg"):
		t += float(host.call(&"body_weight_extra_kg"))   # a host's own live load (the player's bag)
	for v in _loads.values():
		t += float(v)
	return t


func _capture_gravity() -> void:
	if host is RigidBody3D:
		_gravity_kind = 2
		_base_gravity = (host as RigidBody3D).gravity_scale
	elif "gravity" in host and typeof(host.get("gravity")) == TYPE_FLOAT:
		_gravity_kind = 1
		_base_gravity = float(host.get("gravity"))
	else:
		_gravity_kind = 0
	_written_gravity = _base_gravity


func _recapture_and_apply() -> void:
	if not is_instance_valid(host):
		return
	# Nothing has been written yet: whatever the host's _ready settled on is its authored gravity.
	_capture_gravity()
	_sync_world_watch()
	apply()


# [WORLD-GRAVITY] Only while the world switch is on does a body watch the world pull, so his base-gravity changes
# reach it live; off, nothing ticks.
var _world_seen: float = 0.0
func _ready() -> void:
	_sync_world_watch()


func _sync_world_watch() -> void:
	set_physics_process(world_enabled and not response_owned and _gravity_kind != 0)


func _physics_process(_dt: float) -> void:
	var g: float = world_g()
	if g != _world_seen:
		apply()


## The authored pull this body starts from: its own, or the world's with WORLD-GRAVITY on.
func _target_base() -> float:
	var g: float = world_g() if world_enabled else 0.0
	_world_seen = g
	if g <= 0.0:
		return _base_gravity
	if _gravity_kind == 2:
		return g / float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8))   # as a gravity_scale
	return g


## Re-write the host's gravity for its current weight and the switches. Called on a load change, a switch flip and
## (world gravity on) a change of the world pull.
func apply() -> void:
	if _gravity_kind == 0 or response_owned or not is_instance_valid(host):
		return
	if not is_equal_approx(_read_gravity(), _written_gravity):
		return   # another owner holds it right now (a freeze, the console); never stomp it
	var want: float = _target_base() * gravity_scale(host)
	_written_gravity = want
	if _gravity_kind == 2:
		(host as RigidBody3D).gravity_scale = want
	else:
		host.set("gravity", want)


func _read_gravity() -> float:
	return (host as RigidBody3D).gravity_scale if _gravity_kind == 2 else float(host.get("gravity"))
