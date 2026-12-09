## [LOOK-STACK 2026-12-08] One composer for look properties (fog, haze, grade, sky, sun) on any object, so the systems
## that shape a map's air stop overwriting each other's Environment every frame.
##
## Why: RenderStyle stamps a fog band on every WorldEnvironment, the spiral world's distance fog re-stamps it every
## frame to win, the canyon blends sun / sky / fog / tonemap toward its "under" values every frame, the quality ladder
## caps features. Each writes the same Environment directly, so the last writer wins and each one re-writes every frame
## to stay on top (each write is a RenderingServer update even when the value did not move).
##
## Here each system pushes a named layer of property values with a weight and a priority. Once per frame, for every
## stack that changed, the director composes base -> layers (ascending priority, lerped by weight) and writes only the
## properties whose composed value moved. A still look writes nothing.
##
## Unmigrated writers keep working: before composing, a property whose live value is not what the stack last wrote is
## taken as a new base value (someone else set it), and the layers apply on top of it.
##
## Layer values: float / Color / Vector lerp by weight; bool, int, enum and object values switch at weight >= 0.5.
## Local presentation only: nothing here reaches a snapshot or a peer.
## Use through a preload const (no class_name): const _Look = preload("res://addons/glance_commons/core/look/look_stack.gd")
extends RefCounted

## Switch, read by each migrated writer (v1 path when off). The stack itself is inert until something pushes.
const LOOK_STACK_ENABLED: bool = true
const _META := &"_look_stack"

## The object composed onto, held weakly: the stack lives in its meta, so a strong ref would be a cycle that keeps an
## Environment resource alive forever.
var _wt: WeakRef = null
var target: Object:
	get: return _wt.get_ref() if _wt != null else null
	set(v): _wt = weakref(v)
var _base: Dictionary = {}       # prop -> base value (authored, or an outside writer's latest)
var _written: Dictionary = {}    # prop -> the value this stack last wrote
var _layers: Dictionary = {}     # id -> {props: Dictionary, weight: float, priority: int, order: int}
var _order: int = 0
var _dirty: bool = false

static var _pending: Array = []  # stacks marked dirty this frame
static var _all: Array = []      # WeakRef of every stack, for the outside-write check
static var _director: Node = null


## The stack on `obj` (created on first use, kept as meta on it so it dies with it).
static func of(obj: Object) -> RefCounted:
	if obj.has_meta(_META):
		return obj.get_meta(_META)
	var s = (load("res://addons/glance_commons/core/look/look_stack.gd") as GDScript).new()
	s.target = obj
	obj.set_meta(_META, s)
	_all.append(weakref(s))
	return s


## Add or replace layer `id`. `props`: property name -> value. Higher `priority` composes later (on top).
func push(id: StringName, props: Dictionary, weight: float = 1.0, priority: int = 0) -> void:
	var l = _layers.get(id)
	if l == null:
		_order += 1
		_layers[id] = {"props": props, "weight": weight, "priority": priority, "order": _order}
	else:
		l["props"] = props
		l["weight"] = weight
		l["priority"] = priority
	for p in props:
		if not _base.has(p):
			_base[p] = target.get(p)
	_mark()


## Change one value of a layer without rebuilding its dictionary (a per-frame animated value).
func set_prop(id: StringName, prop: StringName, value) -> void:
	var l = _layers.get(id)
	if l == null:
		push(id, {prop: value})
		return
	if l["props"].get(prop) == value:
		return
	l["props"][prop] = value
	if not _base.has(prop):
		_base[prop] = target.get(prop)
	_mark()


func set_weight(id: StringName, weight: float) -> void:
	var l = _layers.get(id)
	if l != null and l["weight"] != weight:
		l["weight"] = weight
		_mark()


func pop(id: StringName) -> void:
	if _layers.erase(id):
		_mark()


func has_layer(id: StringName) -> bool:
	return _layers.has(id)


## A layer's property values ({} when absent), for a writer that re-pushes only on change.
func layer_props(id: StringName) -> Dictionary:
	var l = _layers.get(id)
	return l["props"] if l != null else {}


## The base (authored) value of a property as the stack holds it: what the look is with no layers.
func base_value(prop: StringName):
	return _base.get(prop, target.get(prop) if (target != null) else null)


func _mark() -> void:
	if _dirty:
		return
	_dirty = true
	_pending.append(self)
	_ensure_director()


## Compose and write. Called by the director once per frame for each dirty stack.
func flush() -> void:
	_dirty = false
	if not (target != null):
		return
	for p in _base:
		if _written.has(p) and target.get(p) != _written[p]:
			_base[p] = target.get(p)   # an outside writer moved it since our last write: that is the base now
			_written.erase(p)
	var val: Dictionary = _base.duplicate()
	var ls: Array = _layers.values()
	ls.sort_custom(func(a, b): return a["priority"] < b["priority"] or (a["priority"] == b["priority"] and a["order"] < b["order"]))
	var touched: Dictionary = {}
	for l in ls:
		var w: float = clampf(l["weight"], 0.0, 1.0)
		if w <= 0.0:
			continue
		for p in l["props"]:
			val[p] = _blend(val[p], l["props"][p], w)
			touched[p] = true
	for p in val:
		var want = val[p]
		if not touched.has(p) and not _written.has(p):
			continue   # never ours and no layer on it now: leave whatever the scene holds
		if not _same(target.get(p), want):
			target.set(p, want)
		# Record what the object now HOLDS, not what was asked: Environment floats are stored at 32-bit and some
		# setters clamp, so comparing against `want` would read our own write as an outside one every frame.
		_written[p] = target.get(p)
		if not touched.has(p):
			_written.erase(p)   # back at base: the property is the scene's again


## Equal as the object would store it: floats and float vectors within 32-bit precision.
static func _same(a, b) -> bool:
	if typeof(a) == TYPE_FLOAT and typeof(b) == TYPE_FLOAT:
		return is_equal_approx(a, b)
	if typeof(a) == typeof(b) and typeof(a) in [TYPE_COLOR, TYPE_VECTOR2, TYPE_VECTOR3, TYPE_VECTOR4]:
		return a.is_equal_approx(b)
	return a == b


static func _blend(a, b, w: float):
	if w >= 1.0:
		return b
	match typeof(b):
		TYPE_FLOAT:
			return lerpf(float(a), b, w)
		TYPE_COLOR, TYPE_VECTOR2, TYPE_VECTOR3, TYPE_VECTOR4:
			return a.lerp(b, w)
	return b if w >= 0.5 else a


static func _ensure_director() -> void:
	if _director != null and is_instance_valid(_director):
		return
	var loop := Engine.get_main_loop() as SceneTree
	if loop == null:
		return
	_director = Node.new()
	_director.name = "LookStackDirector"
	_director.process_priority = 1000   # after every writer's _process this frame
	_director.process_mode = Node.PROCESS_MODE_ALWAYS
	_director.set_script(load("res://addons/glance_commons/core/look/look_stack_director.gd"))
	loop.root.add_child.call_deferred(_director)


## A property this stack wrote that an outside writer changed since: recompose on top of the new value. Reads only
## the properties the stack currently holds, a handful of gets per stack per frame.
func _check_outside() -> void:
	if _dirty or not (target != null):
		return
	for p in _written:
		if target.get(p) != _written[p]:
			_mark()
			return


## Run by the director: catch outside writes, then flush every stack marked this frame.
static func flush_pending() -> void:
	var live: Array = []
	for w in _all:
		var st = w.get_ref()
		if st != null and (st.target != null):
			live.append(w)
			st._check_outside()
	_all = live
	if _pending.is_empty():
		return
	var batch := _pending
	_pending = []
	for s in batch:
		s.flush()
