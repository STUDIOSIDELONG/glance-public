## [WORLD-TRACE 2026-12-09] Traces players leave in the world, in one format that can travel between players.
##
## Long-shot foundation for Dark Souls-style online presence (other players' routes in your fog, planted lances,
## messages, places someone fell, heads someone laid to rest). Nothing is online yet. Today this records the local
## player's own traces to user://traces/<map>.jsonl and reads any files dropped in user://traces/inbox/ as if they
## came from other players, so the whole loop (emit -> store -> share -> show) can be built and tried offline. A
## future trace service only has to move these lines between machines; it never needs to know what a game system is.
##
## Why one envelope for every kind: any system can emit and any system can read (mycelium rule). Fog wear can show
## other people's routes, enemy learning can read where people die, the town can show who restored an organ, and none
## of them import each other. Kinds are a whitelist and payloads are flat primitives with a size cap, because a trace
## from another machine is untrusted input: decode() is the trust boundary and drops anything it doesn't recognise.
##
## Positions are quantised and carry a map id plus the build that wrote them, so a reshaped map can drop or remap old
## traces instead of floating them in mid-air. The author is an anonymous random id kept on this machine, never a name.
##
## One recorder (consolidation 2026-12-09): this journal is the only thing that samples walkers' movement. Fog wear
## doesn't track the player itself; it listens to `walked` and replays foreign route traces as ghost routes. The
## journal is shared through acquire()/release(): `test traces` holds it as the "traces" user and is what makes it
## write to disk (persist), while `test fogwear` holds it only for the movement stream and the inbox.
##
## Cost when off: none. The journal node exists only while a user holds it; emit() is a static no-op without it.
## Use through a preload const (no class_name, matching fog_wear.gd).
extends Node

const NODE_NAME := "WorldTrace"
## The user whose hold makes the journal write traces to disk; other users only read the stream and the inbox.
const PERSIST_USER := "traces"

## Every walker's movement each physics tick (teleports and standstill left out): the one movement stream any
## system that cares where walkers go reads, instead of sampling positions itself.
signal walked(walker: Node3D, from: Vector3, to: Vector3)
const SCHEMA := 1
## Anything in this group leaves a route trace while the journal runs (the player, under `test traces`).
const WALKER_GROUP := &"trace_walker"

## The kinds a trace can be. Add a kind here before emitting it; decode() rejects unknown kinds from other machines.
## route = a stretch of travel (feeds ghost routes in fog); plant/vault = lance verbs at a wall; fall = the player went
## down here; rest = a possessed host was laid to rest; message = a placed note; keepsake = a keepsake broke here;
## restore = an organ/machine was restored (world-changing, the strongest echo).
const KINDS: PackedStringArray = ["route", "plant", "vault", "fall", "rest", "message", "keepsake", "restore"]

## Grid positions are stored in (1 / POS_Q) metre units as ints: small JSON, no float noise, same on every machine.
const POS_Q := 4.0
## A route keeps one point every ROUTE_STEP metres, matching the fog-wear cell so a shared route lands on whole cells.
const ROUTE_STEP := 4.0
## A route trace is closed and written after this many points, or once the walker stops for ROUTE_IDLE_S.
const ROUTE_MAX_POINTS := 64
const ROUTE_IDLE_S := 3.0
## Moving further than this in one tick is a teleport/respawn: it ends the current route instead of drawing a line.
const MAX_TICK_MOVE := 20.0
## Encoded payload cap (bytes of JSON for the `d` field). Keeps one bad emitter or a hostile file from bloating saves.
const MAX_DATA_BYTES := 2048
const FLUSH_EVERY_S := 10.0
const DIR := "user://traces/"
const INBOX := "user://traces/inbox/"
const ID_FILE := "user://traces/author.id"

## Foreign traces loaded from the inbox (decoded dicts), and the local ones written this session.
var foreign: Array[Dictionary] = []
var local_count := 0
## True while the PERSIST_USER holds the journal: record() writes, routes are closed into traces.
var persist := false
var _users: Dictionary = {}

var _map_id := "unknown"
var _build := ""
var _author := ""
var _pending: PackedStringArray = []
var _flush_t := 0.0
var _routes: Dictionary = {}   # walker instance id -> {pts: PackedInt32Array, last: Vector3, idle: float}


static func get_journal(tree: SceneTree):
	return tree.root.get_node_or_null(NODE_NAME) if tree != null else null


## Hold the journal for `user` (creating it under the root if needed) and put `walker` in the walker group.
## Untyped return: callers reach the journal's members (walked, foreign, local_count) through it.
static func acquire(tree: SceneTree, user: String, walker: Node3D):
	var j = get_journal(tree)
	if j == null:
		j = (load("res://addons/glance_commons/core/world/world_trace.gd") as GDScript).new()
		j.name = NODE_NAME
		tree.root.add_child(j)
	j._users[user] = true
	j.persist = j._users.has(PERSIST_USER)
	if walker != null and not walker.is_in_group(WALKER_GROUP):
		walker.add_to_group(WALKER_GROUP)
		# Ends with the map: the walker it follows is gone after a travel. Bound to the journal, so the link
		# drops on its own if the journal goes first.
		walker.tree_exiting.connect(j.queue_free, CONNECT_ONE_SHOT)
	return j


## Drop `user`'s hold. The last hold frees the journal (flushing first) and takes `walker` out of the group.
static func release(tree: SceneTree, user: String, walker: Node3D) -> void:
	var j = get_journal(tree)
	if j == null:
		return
	j._users.erase(user)
	if user == PERSIST_USER:
		# Traces stop here: close open routes while persist still lets them write, then flush.
		for id in j._routes.keys():
			j._close_route(id)
		j._flush()
	j.persist = j._users.has(PERSIST_USER)
	if j._users.is_empty():
		if walker != null:
			walker.remove_from_group(WALKER_GROUP)
		j.queue_free()


## The one call other systems make. A no-op unless the journal runs, so emitters cost a node lookup when off.
static func emit(tree: SceneTree, kind: String, pos: Vector3, data: Dictionary = {}) -> void:
	var j = get_journal(tree)
	if j != null:
		j.record(kind, pos, data)


## Build an event. Pure function of its inputs (plus the clock), so a server or a test can make the same thing.
static func make(kind: String, map_id: String, build: String, author: String, pos: Vector3, data: Dictionary) -> Dictionary:
	return {
		"v": SCHEMA, "k": kind, "m": map_id, "b": build, "a": author,
		"t": int(Time.get_unix_time_from_system()),
		"p": [roundi(pos.x * POS_Q), roundi(pos.y * POS_Q), roundi(pos.z * POS_Q)],
		"d": data,
	}


static func encode(ev: Dictionary) -> String:
	return JSON.stringify(ev)


## Trust boundary for traces from anywhere else: returns {} for anything malformed, unknown, oversized or not flat.
static func decode(line: String) -> Dictionary:
	if line.length() > MAX_DATA_BYTES + 512:
		return {}
	var v = JSON.parse_string(line)
	if not (v is Dictionary):
		return {}
	var ev: Dictionary = v
	if int(ev.get("v", 0)) != SCHEMA or not KINDS.has(str(ev.get("k", ""))):
		return {}
	if not (ev.get("m") is String and ev.get("a") is String and ev.get("b") is String):
		return {}
	var p = ev.get("p")
	if not (p is Array) or p.size() != 3:
		return {}
	for c in p:
		if not (c is float or c is int):
			return {}
	var d = ev.get("d", {})
	if not (d is Dictionary) or not _is_flat(d) or JSON.stringify(d).length() > MAX_DATA_BYTES:
		return {}
	return ev


static func position_of(ev: Dictionary) -> Vector3:
	var p: Array = ev["p"]
	return Vector3(float(p[0]), float(p[1]), float(p[2])) / POS_Q


## Route points as world positions (route traces store them flat in `d.pts`, in POS_Q units).
static func route_points(ev: Dictionary) -> PackedVector3Array:
	var out := PackedVector3Array()
	var pts = ev.get("d", {}).get("pts", [])
	if not (pts is Array):
		return out
	for i in range(0, pts.size() - 2, 3):
		out.append(Vector3(float(pts[i]), float(pts[i + 1]), float(pts[i + 2])) / POS_Q)
	return out


## Payloads stay primitives or arrays of numbers: no nested objects, no node paths, nothing that runs.
static func _is_flat(d: Dictionary) -> bool:
	for key in d:
		if not (key is String):
			return false
		var val = d[key]
		if val is Array:
			for x in val:
				if not (x is float or x is int):
					return false
		elif not (val is String or val is float or val is int or val is bool):
			return false
	return true


func _ready() -> void:
	var scene := get_tree().current_scene
	_map_id = scene.scene_file_path.get_file().get_basename() if scene != null and scene.scene_file_path != "" else "unknown"
	_build = str(ProjectSettings.get_setting("application/config/version", ""))
	DirAccess.make_dir_recursive_absolute(INBOX)
	_author = _load_author()
	_load_inbox()


func _exit_tree() -> void:
	for id in _routes.keys():
		_close_route(id)
	_flush()


func record(kind: String, pos: Vector3, data: Dictionary = {}) -> void:
	if not persist:
		return
	if not KINDS.has(kind):
		push_warning("[world_trace] unknown kind '%s' (add it to KINDS first)" % kind)
		return
	if not _is_flat(data) or JSON.stringify(data).length() > MAX_DATA_BYTES:
		push_warning("[world_trace] '%s' payload is not flat or too big; dropped" % kind)
		return
	_pending.append(encode(make(kind, _map_id, _build, _author, pos, data)))
	local_count += 1


## Foreign traces near a point, optionally of one kind. Linear scan: inbox sizes are small until a service exists.
func query_near(pos: Vector3, radius: float, kind: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for ev in foreign:
		if kind != "" and ev["k"] != kind:
			continue
		if position_of(ev).distance_to(pos) <= radius:
			out.append(ev)
	return out


func _physics_process(delta: float) -> void:
	for w in get_tree().get_nodes_in_group(WALKER_GROUP):
		if w is Node3D:
			_track(w, delta)
	_flush_t += delta
	if _flush_t >= FLUSH_EVERY_S:
		_flush()


func _track(w: Node3D, delta: float) -> void:
	var id := w.get_instance_id()
	var pos := w.global_position
	var r: Dictionary = _routes.get(id, {})
	if r.is_empty():
		r = {"pts": PackedInt32Array(), "last": pos, "idle": 0.0, "tick": pos}
		_routes[id] = r
		_append_point(r, pos)
		return
	var tick_from: Vector3 = r.get("tick", r["last"])
	r["tick"] = pos
	var step := tick_from.distance_to(pos)
	if step > 0.0 and step <= MAX_TICK_MOVE:
		walked.emit(w, tick_from, pos)
	var moved := pos.distance_to(r["last"])
	if moved > MAX_TICK_MOVE:
		_close_route(id)
		return
	if moved >= ROUTE_STEP:
		_append_point(r, pos)
		r["last"] = pos
		r["idle"] = 0.0
		if (r["pts"] as PackedInt32Array).size() >= ROUTE_MAX_POINTS * 3:
			_close_route(id)
	else:
		r["idle"] = float(r["idle"]) + delta
		if float(r["idle"]) >= ROUTE_IDLE_S:
			_close_route(id)


func _append_point(r: Dictionary, p: Vector3) -> void:
	var pts: PackedInt32Array = r["pts"]
	pts.append(roundi(p.x * POS_Q))
	pts.append(roundi(p.y * POS_Q))
	pts.append(roundi(p.z * POS_Q))
	r["pts"] = pts


func _close_route(id: int) -> void:
	var r: Dictionary = _routes.get(id, {})
	_routes.erase(id)
	if r.is_empty():
		return
	var pts: PackedInt32Array = r["pts"]
	# A single point is standing around, not a route.
	if pts.size() < 6:
		return
	var first := Vector3(pts[0], pts[1], pts[2]) / POS_Q
	record("route", first, {"pts": Array(pts)})


func _flush() -> void:
	_flush_t = 0.0
	if _pending.is_empty():
		return
	var path := DIR + _map_id + ".jsonl"
	var f := FileAccess.open(path, FileAccess.READ_WRITE) if FileAccess.file_exists(path) else FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		push_warning("[world_trace] can't write %s" % path)
		return
	f.seek_end()
	for line in _pending:
		f.store_line(line)
	_pending.clear()


func _load_author() -> String:
	if FileAccess.file_exists(ID_FILE):
		var f := FileAccess.open(ID_FILE, FileAccess.READ)
		if f != null:
			var s := f.get_line().strip_edges()
			if s.length() == 16:
				return s
	var rng := RandomNumberGenerator.new()
	var s2 := ""
	for i in 16:
		s2 += "0123456789abcdef"[rng.randi_range(0, 15)]
	var w := FileAccess.open(ID_FILE, FileAccess.WRITE)
	if w != null:
		w.store_line(s2)
	return s2


## Every .jsonl in the inbox counts as other players' traces for this map. Lines that fail decode() are skipped.
func _load_inbox() -> void:
	foreign.clear()
	var dir := DirAccess.open(INBOX)
	if dir == null:
		return
	for file in dir.get_files():
		if not file.ends_with(".jsonl"):
			continue
		var f := FileAccess.open(INBOX + file, FileAccess.READ)
		if f == null:
			continue
		while not f.eof_reached():
			var ev := decode(f.get_line())
			if not ev.is_empty() and ev["m"] == _map_id and ev["a"] != _author:
				foreign.append(ev)
