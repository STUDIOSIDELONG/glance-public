extends RefCounted
## [NODE-POOL 2026-11-26] Shared readied-node pool any entity can own. Expensive-to-ready nodes (a
## prop whose _ready builds outline hulls, audio players, labels...) are built ahead of time, run
## through _ready ONCE in the tree, then parked OUT of the tree. acquire() hands one back ready to
## re-add: re-entering the tree never re-runs _ready, so the hit frame pays add_child only.
## First consumer: the bag's urchin leech props (inventory.gd [LEECH-POOL]).
##
## Usage (no class_name: load() / preload the script where it is used):
##   var pool = load("res://addons/glance_commons/core/node_pool.gd").for_scene(path, 6)
##   pool.warm(owner_node, func() -> Node: return host_for_spares)   # async, one build per frame
##   var n = pool.acquire()            # null when empty / still building: build it the old way
##   pool.free_all()                   # owner teardown: parked spares live outside the tree
##
## `builder` returns a fresh node (or null to stop warming). `gate`, when valid, is asked before each
## build and stops the warm when it returns false.

var builder: Callable
var size: int = 0
var gate: Callable = Callable()
var _items: Array = []

static func for_scene(scene_path: String, pool_size: int) -> RefCounted:
	var p = load("res://addons/glance_commons/core/node_pool.gd").new()
	p.size = pool_size
	p.builder = func() -> Node:
		var ps: PackedScene = AssetBank.scene(scene_path)
		return ps.instantiate() if ps != null else null
	return p

static func for_builder(build: Callable, pool_size: int) -> RefCounted:
	var p = load("res://addons/glance_commons/core/node_pool.gd").new()
	p.size = pool_size
	p.builder = build
	return p

func count() -> int:
	return _items.size()

## Builds spares one per frame until `size` are held. `tree_owner` supplies the frame clock and must
## stay in the tree; `host_fn` returns the node each spare readies under (it is detached right after).
func warm(tree_owner: Node, host_fn: Callable) -> void:
	while _items.size() < size:
		if tree_owner == null or not is_instance_valid(tree_owner) or not tree_owner.is_inside_tree():
			return
		if gate.is_valid() and not gate.call():
			return
		var host: Node = host_fn.call()
		if host == null or not is_instance_valid(host) or not host.is_inside_tree():
			return
		var n = builder.call()
		if n == null:
			return
		if n is RigidBody3D:
			(n as RigidBody3D).freeze = true   # one frame in the tree: never simulate
		if n is Node3D:
			(n as Node3D).visible = false
		host.add_child(n)   # runs _ready once (the expensive part)
		_items.append(n)
		# Detach after _ready's deferred tail (anything it queued with call_deferred needs the tree).
		_park.call_deferred(n)
		await tree_owner.get_tree().process_frame   # one build per frame

func _park(n: Node) -> void:
	if not is_instance_valid(n) or not n.is_inside_tree() or not _items.has(n):
		return
	n.get_parent().remove_child(n)
	if n is RigidBody3D:
		(n as RigidBody3D).freeze = false
		(n as RigidBody3D).linear_velocity = Vector3.ZERO
		(n as RigidBody3D).angular_velocity = Vector3.ZERO
	if n is Node3D:
		(n as Node3D).visible = true

## A parked, readied spare (out of the tree), or null when the pool is empty / still building.
func acquire() -> Node:
	for i in range(_items.size() - 1, -1, -1):
		var n = _items[i]
		if not is_instance_valid(n):
			_items.remove_at(i)
		elif not (n as Node).is_inside_tree():   # in-tree = still in its build frame: skip it
			_items.remove_at(i)
			return n
	return null

## Return a node to the pool: detached, reset like a fresh spare. Over capacity it is freed.
func release(n: Node) -> void:
	if n == null or not is_instance_valid(n):
		return
	if _items.size() >= size:
		n.queue_free()
		return
	if n.is_inside_tree():
		n.get_parent().remove_child(n)
	if n is RigidBody3D:
		(n as RigidBody3D).linear_velocity = Vector3.ZERO
		(n as RigidBody3D).angular_velocity = Vector3.ZERO
	_items.append(n)

## Free every spare still held (parked spares are outside the tree, so nothing else frees them).
func free_all() -> void:
	for n in _items:
		if is_instance_valid(n) and not (n as Node).is_inside_tree():
			(n as Node).free()
	_items.clear()
