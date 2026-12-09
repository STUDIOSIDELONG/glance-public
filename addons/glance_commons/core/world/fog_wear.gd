## [FOG-WEAR 2026-12-09] Fog that remembers your routes: a world-aligned, sparse 3D wear grid.
##
## Every walker the world trace journal follows (core/world/world_trace.gd, the one movement recorder) wears the cells
## it moves through: the journal's `walked` signal drives on_walked(). Wear is counted per metre travelled, never per
## second, so standing still or idling in one spot adds nothing and the grid records routes, not camping spots. It
## is 3D on purpose: a route jumped or flown through the air wears its own cells, separate from the ground path
## under it. Wear only grows (saturating at 255) and is saved per map, so over hours the fog turns into a map the
## player wore in themselves.
##
## This node only keeps the numbers and hands them to the GPU. It knows nothing about any particular fog: a fog
## shader `#include`s features/fog_wear/fog_wear.gdshaderinc, and whoever owns that fog calls bind_material() on
## the material (see features/fog_wear/fog_wear_canyon.gd for the canyon). Two views go to the GPU:
##   - a 3D window of cells around the camera (an R8 ImageTexture3D), for fog the camera is inside;
##   - a top-down texture over a map rectangle (each column's most-worn cell), for fog seen from above.
## The whole grid is never uploaded: it is sparse on the CPU (only chunks someone walked through exist) and small
## on the GPU (the window), so a 10-hour save costs kilobytes to a few MB.
##
## Other players' routes (the journal's inbox, see world_trace.gd) are stamped as GHOST wear: kept apart from your own
## (never saved, never wiped by `wipe`), shown as the brighter of the two, so a route someone else wore reads in your
## fog without becoming part of your own map.
##
## Long-shot system (owner, Dec 9): built now so it is hooked into the real fog, easy to rework as the fog and the
## maps change, and costs nothing when off (the node doesn't exist). Today it runs only under `test fogwear`.
## Local presentation; no gameplay reads it yet. A server-owned copy is the MP path if it ever drives gameplay.
## Use through a preload const (no class_name).
extends Node

const _Trace = preload("res://addons/glance_commons/core/world/world_trace.gd")

const NODE_NAME := "FogWear"

## Cell edge (m). Godot's volumetric froxels are coarser than this at mid range, so smaller cells only cost memory.
const CELL := 4.0
## Cells per chunk edge. A chunk is the unit that exists or doesn't (sparse), is saved, and is copied into the window.
const CHUNK := 8
const CHUNK_CELLS := CHUNK * CHUNK * CHUNK
## GPU window around the camera, in cells (x, y, z); whole chunks on each axis.
const WIN := Vector3i(64, 32, 64)
## A wearer drops a stamp every STAMP_STEP metres travelled: a soft ball STAMP_RADIUS across, sized so a full pass
## straight through a cell centre adds PASS_WEAR (of 255) to it, whatever the step.
const STAMP_STEP := 1.0
const STAMP_RADIUS := 5.0
const PASS_WEAR := 38.0
## `test fogwear fast`: each pass wears this many times as much, so one pass already shows a worn route.
const FAST_MULT := 4.0
## Moving further than this in one physics tick is a teleport or respawn, not a route: no trail is drawn for it.
const MAX_TICK_MOVE := 20.0
## How the 0..1 wear reads in fog (shared by every consumer through bind_material): nothing below WEAR_LO, fully
## clear at WEAR_HI. With PASS_WEAR that is: one pass barely there, three clearly, four all the way.
const WEAR_LO := 0.12
const WEAR_HI := 0.65
## GPU refresh while wear is changing (s); the top view is a bigger upload and changes slowly, so it waits longer.
const WINDOW_FLUSH_S := 0.1
const TOP_FLUSH_S := 1.0
const SAVE_EVERY_S := 30.0
const SAVE_DIR := "user://fog_wear/"
const MAGIC := "FWR1"

var fast := false

var _chunks: Dictionary = {}          # Vector3i chunk key -> PackedByteArray(CHUNK_CELLS), index y*64 + z*8 + x
var _ghost: Dictionary = {}           # same layout: other players' routes, shown but never saved
var _carry: Dictionary = {}           # walker instance id -> metres travelled since its last stamp
var _stamp_peak := 0.0
var _save_path := ""
var _save_dirty := false
var _save_t := 0.0

var window_tex: ImageTexture3D
var _slices: Array[Image] = []        # one per window y layer, WIN.x wide by WIN.z tall
var _win_chunk := Vector3i(1 << 20, 0, 0)   # window origin in chunks (impossible value = not placed yet)
var _win_dirty := false
var _win_t := 0.0

var top_tex: ImageTexture
var _top_img: Image
var _top_cell_min := Vector2i.ZERO    # cell (x, z) at the top view's corner
var _top_size := Vector2i.ZERO        # cells
var _top_dirty := false
var _top_t := 0.0

var _mats: Array[ShaderMaterial] = []


## Untyped on purpose: callers reach this script's own members (fast, wipe) through it.
static func get_field(tree: SceneTree):
	return tree.root.get_node_or_null(NODE_NAME) if tree != null else null


func _ready() -> void:
	# Peak of one stamp so a straight pass sums to PASS_WEAR: the falloff (1 - d²/r²)² integrates to 16/15 r along a
	# line through the centre, and a pass drops one stamp per STAMP_STEP.
	_stamp_peak = PASS_WEAR * STAMP_STEP / (STAMP_RADIUS * 16.0 / 15.0)
	for i in WIN.y:
		_slices.append(Image.create_empty(WIN.x, WIN.z, false, Image.FORMAT_R8))
	window_tex = ImageTexture3D.new()
	window_tex.create(Image.FORMAT_R8, WIN.x, WIN.z, WIN.y, false, _slices)
	var scene := get_tree().current_scene
	var map_id := scene.scene_file_path.get_file().get_basename() if scene != null and scene.scene_file_path != "" else "unknown"
	_save_path = SAVE_DIR + map_id + ".fwear"
	_load()


func _exit_tree() -> void:
	_save()


## Hand the wear textures to a fog material whose shader includes fog_wear.gdshaderinc.
func bind_material(mat: ShaderMaterial) -> void:
	if mat == null or _mats.has(mat):
		return
	_mats.append(mat)
	mat.set_shader_parameter("wear_lo", WEAR_LO)
	mat.set_shader_parameter("wear_hi", WEAR_HI)
	mat.set_shader_parameter("wear_volume", window_tex)
	if top_tex != null:
		mat.set_shader_parameter("wear_top", top_tex)
	_push_window_params(mat)
	_push_top_params(mat)


func unbind_material(mat: ShaderMaterial) -> void:
	_mats.erase(mat)


## The map rectangle (world x/z) a top-down consumer looks at. Built once from the stored chunks.
func set_top_bounds(min_xz: Vector2, max_xz: Vector2) -> void:
	_top_cell_min = Vector2i(floori(min_xz.x / CELL), floori(min_xz.y / CELL))
	_top_size = Vector2i(ceili(max_xz.x / CELL), ceili(max_xz.y / CELL)) - _top_cell_min
	_top_img = Image.create_empty(maxi(_top_size.x, 1), maxi(_top_size.y, 1), false, Image.FORMAT_R8)
	for store in [_chunks, _ghost]:
		for key: Vector3i in store:
			var data: PackedByteArray = store[key]
			for i in CHUNK_CELLS:
				if data[i] != 0:
					_top_raise(key * CHUNK + Vector3i(i % CHUNK, floori(i / float(CHUNK * CHUNK)), floori(i / float(CHUNK)) % CHUNK), data[i])
	top_tex = ImageTexture.create_from_image(_top_img)
	_top_dirty = false
	for m in _mats:
		m.set_shader_parameter("wear_top", top_tex)
		_push_top_params(m)


## 0..1 wear at a world point (nearest cell). For gameplay or hint readers later; nothing calls it yet.
func wear_at(p: Vector3) -> float:
	var c := Vector3i((p / CELL).floor())
	var key := _chunk_of(c)
	if not _chunks.has(key):
		return 0.0
	var l := c - key * CHUNK
	return float(_chunks[key][l.y * CHUNK * CHUNK + l.z * CHUNK + l.x]) / 255.0


## `test fogwear wipe`: forget this map's routes (the save too). Ghost routes stay: they are other players', not yours.
func wipe() -> void:
	_chunks.clear()
	_save_dirty = true
	_save()
	# Rebuild both GPU views from what is left (the ghosts): the window on the next frame, the top view now.
	_win_chunk = Vector3i(1 << 20, 0, 0)
	if _top_img != null:
		set_top_bounds(Vector2(_top_cell_min) * CELL, Vector2(_top_cell_min + _top_size) * CELL)


## One walker's movement this tick, from the trace journal's `walked` signal (it already drops teleports).
func on_walked(w: Node3D, from: Vector3, p: Vector3) -> void:
	var id := w.get_instance_id()
	var d := from.distance_to(p)
	var carry: float = _carry.get(id, 0.0) + d
	# Stamps sit evenly along the path, STAMP_STEP apart, wherever they fall inside this tick's segment.
	while carry >= STAMP_STEP:
		carry -= STAMP_STEP
		_stamp(from.lerp(p, 1.0 - carry / d) if d > carry else from, _chunks)
	_carry[id] = carry


## Stamp other players' route traces (decoded journal events of kind "route") as ghost wear, one full pass each.
func add_ghost_routes(events: Array) -> void:
	for ev in events:
		if ev.get("k", "") != "route":
			continue
		var pts: PackedVector3Array = _Trace.route_points(ev)
		for i in range(1, pts.size()):
			var a := pts[i - 1]
			var b := pts[i]
			var seg := a.distance_to(b)
			if seg <= 0.0 or seg > _Trace.MAX_TICK_MOVE * 4.0:
				continue
			var t := 0.0
			while t < seg:
				_stamp(a.lerp(b, t / seg), _ghost)
				t += STAMP_STEP


func _physics_process(delta: float) -> void:
	_save_t += delta


func _process(delta: float) -> void:
	_follow_camera()
	_win_t += delta
	_top_t += delta
	if _win_dirty and _win_t >= WINDOW_FLUSH_S:
		_win_t = 0.0
		_win_dirty = false
		window_tex.update(_slices)
	if _top_dirty and _top_t >= TOP_FLUSH_S and top_tex != null:
		_top_t = 0.0
		_top_dirty = false
		top_tex.update(_top_img)
	if _save_dirty and _save_t >= SAVE_EVERY_S:
		_save()


func _stamp(p: Vector3, store: Dictionary) -> void:
	var r := STAMP_RADIUS
	var lo := Vector3i(((p - Vector3.ONE * r) / CELL).floor())
	var hi := Vector3i(((p + Vector3.ONE * r) / CELL).floor())
	var peak := _stamp_peak * (FAST_MULT if fast else 1.0)
	for cx in range(lo.x, hi.x + 1):
		for cy in range(lo.y, hi.y + 1):
			for cz in range(lo.z, hi.z + 1):
				var centre := Vector3((cx + 0.5) * CELL, (cy + 0.5) * CELL, (cz + 0.5) * CELL)
				var q := p.distance_squared_to(centre) / (r * r)
				if q >= 1.0:
					continue
				var add := peak * (1.0 - q) * (1.0 - q)
				# Cells are bytes and a stamp's share is often under one: round at random so the sum stays right.
				var n := int(add)
				if randf() < add - n:
					n += 1
				if n > 0:
					_add(Vector3i(cx, cy, cz), n, store)


func _add(c: Vector3i, n: int, store: Dictionary) -> void:
	var key := _chunk_of(c)
	var data: PackedByteArray = store.get(key, PackedByteArray())
	if data.is_empty():
		data.resize(CHUNK_CELLS)
	var l := c - key * CHUNK
	var i := l.y * CHUNK * CHUNK + l.z * CHUNK + l.x
	var v := mini(data[i] + n, 255)
	if v == data[i]:
		return
	data[i] = v
	store[key] = data
	if store == _chunks:
		_save_dirty = true
	# The GPU shows the brighter of your wear and the ghost wear in this cell.
	v = maxi(v, _cell(c, _ghost if store == _chunks else _chunks))
	var o := _win_chunk * CHUNK
	var wc := c - o
	if wc.x >= 0 and wc.y >= 0 and wc.z >= 0 and wc.x < WIN.x and wc.y < WIN.y and wc.z < WIN.z:
		_slices[wc.y].set_pixel(wc.x, wc.z, Color(v / 255.0, 0.0, 0.0))
		_win_dirty = true
	_top_raise(c, v)


func _top_raise(c: Vector3i, v: int) -> void:
	if _top_img == null:
		return
	var t := Vector2i(c.x, c.z) - _top_cell_min
	if t.x < 0 or t.y < 0 or t.x >= _top_size.x or t.y >= _top_size.y:
		return
	if v / 255.0 > _top_img.get_pixel(t.x, t.y).r:
		_top_img.set_pixel(t.x, t.y, Color(v / 255.0, 0.0, 0.0))
		_top_dirty = true


func _cell(c: Vector3i, store: Dictionary) -> int:
	var key := _chunk_of(c)
	if not store.has(key):
		return 0
	var l := c - key * CHUNK
	return store[key][l.y * CHUNK * CHUNK + l.z * CHUNK + l.x]


static func _chunk_of(c: Vector3i) -> Vector3i:
	return Vector3i(floori(float(c.x) / CHUNK), floori(float(c.y) / CHUNK), floori(float(c.z) / CHUNK))


## Keep the window around the camera. It moves a whole chunk at a time and only once the camera is near its edge
## (hysteresis), so the rebuild (a copy of the chunks inside it) happens every few dozen metres, not every frame.
func _follow_camera() -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null:
		return
	var cc := _chunk_of(Vector3i((cam.global_position / CELL).floor()))
	var span := WIN / CHUNK
	var rel := cc - _win_chunk
	var inside := rel.x >= 2 and rel.x < span.x - 2 and rel.z >= 2 and rel.z < span.z - 2 and rel.y >= 1 and rel.y < span.y - 1
	if inside:
		return
	_win_chunk = cc - span / 2
	var tmp := Image.create_empty(CHUNK, CHUNK, false, Image.FORMAT_R8)
	for s in _slices:
		s.fill(Color.BLACK)
	for kx in span.x:
		for ky in span.y:
			for kz in span.z:
				var key := _win_chunk + Vector3i(kx, ky, kz)
				if not _chunks.has(key):
					continue
				var data: PackedByteArray = _chunks[key]
				for ly in CHUNK:
					tmp.set_data(CHUNK, CHUNK, false, Image.FORMAT_R8, data.slice(ly * CHUNK * CHUNK, (ly + 1) * CHUNK * CHUNK))
					_slices[ky * CHUNK + ly].blit_rect(tmp, Rect2i(0, 0, CHUNK, CHUNK), Vector2i(kx * CHUNK, kz * CHUNK))
	# Ghost wear is sparse: lay it over cell by cell, keeping the brighter value.
	for kx in span.x:
		for ky in span.y:
			for kz in span.z:
				var gkey := _win_chunk + Vector3i(kx, ky, kz)
				if not _ghost.has(gkey):
					continue
				var g: PackedByteArray = _ghost[gkey]
				for i in CHUNK_CELLS:
					if g[i] == 0:
						continue
					var lx := i % CHUNK
					var lz := floori(i / float(CHUNK)) % CHUNK
					var ly := floori(i / float(CHUNK * CHUNK))
					var sl: Image = _slices[ky * CHUNK + ly]
					var px := Vector2i(kx * CHUNK + lx, kz * CHUNK + lz)
					if g[i] / 255.0 > sl.get_pixelv(px).r:
						sl.set_pixelv(px, Color(g[i] / 255.0, 0.0, 0.0))
	window_tex.update(_slices)
	_win_dirty = false
	for m in _mats:
		_push_window_params(m)


func _push_window_params(m: ShaderMaterial) -> void:
	m.set_shader_parameter("wear_origin", Vector3(_win_chunk * CHUNK) * CELL)
	m.set_shader_parameter("wear_size", Vector3(WIN) * CELL)


func _push_top_params(m: ShaderMaterial) -> void:
	m.set_shader_parameter("wear_top_min", Vector2(_top_cell_min) * CELL)
	m.set_shader_parameter("wear_top_size", Vector2(maxi(_top_size.x, 1), maxi(_top_size.y, 1)) * CELL)


func _save() -> void:
	if not _save_dirty or _save_path == "":
		return
	_save_dirty = false
	_save_t = 0.0
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	var f := FileAccess.open(_save_path, FileAccess.WRITE)
	if f == null:
		push_warning("[fog_wear] can't write %s" % _save_path)
		return
	f.store_buffer(MAGIC.to_ascii_buffer())
	f.store_float(CELL)
	f.store_32(CHUNK)
	f.store_32(_chunks.size())
	for key: Vector3i in _chunks:
		f.store_32(key.x)
		f.store_32(key.y)
		f.store_32(key.z)
		f.store_buffer(_chunks[key])


func _load() -> void:
	if not FileAccess.file_exists(_save_path):
		return
	var f := FileAccess.open(_save_path, FileAccess.READ)
	if f == null or f.get_buffer(4).get_string_from_ascii() != MAGIC:
		return
	# A save from a different grid layout can't be mapped onto this one; start fresh rather than misplace routes.
	if not is_equal_approx(f.get_float(), CELL) or f.get_32() != CHUNK:
		push_warning("[fog_wear] %s has another grid layout; ignored" % _save_path)
		return
	var n := f.get_32()
	for i in n:
		# Stored unsigned; read back as signed so chunks below the map origin keep their place.
		var key := Vector3i(_s32(f.get_32()), _s32(f.get_32()), _s32(f.get_32()))
		_chunks[key] = f.get_buffer(CHUNK_CELLS)


static func _s32(u: int) -> int:
	return u - 0x100000000 if u >= 0x80000000 else u
