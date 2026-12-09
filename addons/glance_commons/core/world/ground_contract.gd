## [GROUND-CONTRACT 2026-12-08] One way to ask "where is the ground here" on any map.
##
## Every map describes its terrain differently (the Training Room's revolved bowl, the spiral world's field, the
## canyon's baked grid, the dam's filleted blockout), and each reader (grass, scatter, minimap, enemies) used to know
## which one it was on. A map's terrain node now answers for itself; a reader asks this file and never names a map.
##
## A ground source is any node in group `GROUP` with:
##   ground_height(x: float, z: float) -> float     terrain top at (x, z), NAN where this source does not cover it
## and optionally:
##   ground_kind(x: float, z: float) -> StringName  surface type (&"grass", &"rock", &"sludge", ...); default &"ground"
##   ground_priority() -> int                       higher answers first where sources overlap; default 0
##   _foliage_ground() -> Dictionary                the GPU grass placer's ground (core/foliage/foliage_placer.gd,
##                                                  docs/v2_interfaces.md "Foliage placement"); unchanged by this file
## Terrain only: props, boxes and enemies are not ground. A reader that must land on whatever collider is under it
## uses `height_or_ray`, which asks the terrain first and casts only where no source covers.
##
## Main thread only (sources are nodes). Worker threads keep copying their source's data out, as the grass does.
## Local presentation and placement: nothing here reaches a snapshot; server and peers ask the same pure sources.
## Use through a preload const (no class_name): const _Ground = preload("res://addons/glance_commons/core/world/ground_contract.gd")
extends RefCounted

## Switch (live: `switch ground_contract off`). Off = height() returns NAN and height_or_ray() always casts, the v1
## behaviour of every reader.
const GROUND_CONTRACT_ENABLED: bool = true
const _Sw = preload("res://addons/glance_commons/core/dev/switches.gd")
static var _sw_defined: bool = _Sw.define(&"ground_contract", GROUND_CONTRACT_ENABLED, "consolidation",
		"Readers ask one terrain answer per map (core/world/ground_contract.gd)", Callable(), "needs-testing")
const GROUP := &"ground_source"
## Finite-difference step for normal(), metres.
const NORMAL_STEP: float = 0.25
const _SpaceQuery = preload("res://addons/glance_commons/scripts/physics/space_query.gd")

static var _sources: Array = []
static var _sources_frame: int = -1


## Terrain top at (x, z), NAN where no source covers.
static func height(tree: SceneTree, x: float, z: float) -> float:
	if not _Sw.on(&"ground_contract") or tree == null:
		return NAN
	for s in _live_sources(tree):
		var h: float = s.ground_height(x, z)
		if not is_nan(h):
			return h
	return NAN


## Surface type at (x, z); &"" where no source covers.
static func kind(tree: SceneTree, x: float, z: float) -> StringName:
	if not _Sw.on(&"ground_contract") or tree == null:
		return &""
	for s in _live_sources(tree):
		if not is_nan(s.ground_height(x, z)):
			return s.ground_kind(x, z) if s.has_method(&"ground_kind") else &"ground"
	return &""


## Terrain normal at (x, z) from the source's own heights; Vector3.ZERO where no source covers.
static func normal(tree: SceneTree, x: float, z: float) -> Vector3:
	var h0 := height(tree, x, z)
	if is_nan(h0):
		return Vector3.ZERO
	var hx := height(tree, x + NORMAL_STEP, z)
	var hz := height(tree, x, z + NORMAL_STEP)
	if is_nan(hx): hx = h0
	if is_nan(hz): hz = h0
	return Vector3(h0 - hx, NORMAL_STEP, h0 - hz).normalized()


## Ground under `p` for a reader that needs any collider: the terrain where a source covers and it is below `p`,
## else one downward ray (from 2 m above `p` to `probe_down` below) on `mask`. -1e20 when nothing is below.
## The terrain answer skips the ray, so a contract map pays a function call where it paid a physics query.
static func height_or_ray(node: Node3D, p: Vector3, probe_down: float, mask: int = 1, exclude: Array[RID] = []) -> float:
	var h := height(node.get_tree() if node.is_inside_tree() else null, p.x, p.z)
	if not is_nan(h) and h <= p.y + 2.0:
		return h
	var world := node.get_world_3d()
	if world == null or world.direct_space_state == null:
		return -1.0e20
	var q := PhysicsRayQueryParameters3D.create(Vector3(p.x, p.y + 2.0, p.z), Vector3(p.x, p.y - probe_down, p.z))
	q.collision_mask = mask
	q.exclude = exclude
	var hit: Dictionary = _SpaceQuery.intersect_ray(world.direct_space_state, q)
	return -1.0e20 if hit.is_empty() else (hit["position"] as Vector3).y


## Whether any source is up (a map that has no terrain node answers false, and readers keep their own path).
static func has_sources(tree: SceneTree) -> bool:
	return _Sw.on(&"ground_contract") and tree != null and not _live_sources(tree).is_empty()


## The group lookup runs once per frame however many readers ask; sorted by priority, highest first.
static func _live_sources(tree: SceneTree) -> Array:
	var f := Engine.get_process_frames()
	if f != _sources_frame:
		_sources_frame = f
		_sources = tree.get_nodes_in_group(GROUP).filter(func(n): return n.has_method(&"ground_height"))
		if _sources.size() > 1:
			_sources.sort_custom(func(a, b): return _prio(a) > _prio(b))
	return _sources


static func _prio(n) -> int:
	return int(n.ground_priority()) if n.has_method(&"ground_priority") else 0
