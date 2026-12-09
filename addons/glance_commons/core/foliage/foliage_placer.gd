extends RefCounted
## [FOLIAGE-V2] GPU grass placement for any streamed tile field.
##
## A field hands over its ground once (heights, grass mask, cell splits and
## fine pieces for a baked grid, or a revolved radial profile) and its tuft
## rules; after that each tile is one compute dispatch that writes the tile's
## transforms straight into its MultiMesh's GPU buffer
## (foliage_place.glsl). No per-blade GDScript, no worker threads, no
## PackedFloat32Array upload through the render queue.
##
## Not tied to grass or to the canyon: anything that streams MultiMesh tiles
## over a height field can own one (see CanyonGrass._foliage_ground for the
## data it expects). Local view only, nothing synced.
##
## The headless dummy renderer has no RenderingDevice: `ok` stays false there
## and the owner keeps its v1 path.

const SHADER := preload("res://addons/glance_commons/core/foliage/foliage_place.glsl")
const GROUP_SIZE := 64

## Meta layout: indices shared with foliage_place.glsl (M_* defines).
const META_MODE := 0
const META_NX := 1
const META_NZ := 2
const META_X0 := 3
const META_Z0 := 4
const META_SP := 5
const META_TMAX := 6
const META_SINK := 7
const META_CLUMPS := 8
const META_STRAYS := 9
const META_CLUMP_R := 10
const META_BLADE_H := 11
const META_BLADE_W := 12
const META_HVAR_LO := 13
const META_HVAR_HI := 14
const META_WVAR_LO := 15
const META_WVAR_HI := 16
const META_TILT := 17
const META_NFINE := 18
const META_CX := 19
const META_CZ := 20
const META_RAD_N := 21
const META_COVER_LO := 22
const META_COVER_HI := 23
const META_CY := 24
const META_FINE0 := 25

var ok := false
var _rd: RenderingDevice
var _shader := RID()
var _pipe := RID()
var _bufs: Array[RID] = []     # h, a, c, f, meta (bindings 1..5)
var _no_tile := RID()          # binding 6 when a dispatch brings no per-tile ground


## ground: {meta: PackedFloat32Array, h, a, c, f: PackedFloat32Array}. Empty
## arrays are allowed (a one-float placeholder goes up instead).
func setup(ground: Dictionary) -> void:
	_rd = RenderingServer.get_rendering_device()
	if _rd == null:
		return
	ok = true
	RenderingServer.call_on_render_thread(_init_rd.bind(ground, self))


func _init_rd(ground: Dictionary, _keep: RefCounted) -> void:
	var spirv: RDShaderSPIRV = SHADER.get_spirv()
	if spirv.compile_error_compute != "":
		push_error("FoliagePlacer: " + spirv.compile_error_compute)
		ok = false
		return
	_shader = _rd.shader_create_from_spirv(spirv)
	_pipe = _rd.compute_pipeline_create(_shader)
	for key in ["h", "a", "c", "f", "meta"]:
		var arr: PackedFloat32Array = ground.get(key, PackedFloat32Array())
		if arr.is_empty():
			arr = PackedFloat32Array([0.0])
		var bytes := arr.to_byte_array()
		_bufs.append(_rd.storage_buffer_create(bytes.size(), bytes))
	var one := PackedFloat32Array([0.0]).to_byte_array()
	_no_tile = _rd.storage_buffer_create(one.size(), one)


## Fill `count` instances of a MultiMesh whose instance_count is already
## `count` (TRANSFORM_3D, no colours or custom data). tile = first small tile;
## group x group small tiles of per_small instances each; stride > 1 keeps
## every stride-th tuft (the far tier). org = the MultiMeshInstance3D's
## position (instance origins are relative to it). tile_ground: mode 2's
## per-small-tile ground blocks (foliage_place.glsl TBuf), empty otherwise.
func place(mm: RID, count: int, org: Vector3, tile_size: float, tile: Vector2i, group: int, stride: int, per_small: int, scale: float, salt: int, tile_ground := PackedFloat32Array()) -> void:
	if not ok or count <= 0:
		return
	var pc := PackedByteArray()
	pc.resize(64)
	pc.encode_float(0, org.x); pc.encode_float(4, org.y); pc.encode_float(8, org.z); pc.encode_float(12, tile_size)
	pc.encode_s32(16, tile.x); pc.encode_s32(20, tile.y); pc.encode_s32(24, group); pc.encode_s32(28, stride)
	pc.encode_s32(32, count); pc.encode_s32(36, per_small); pc.encode_s32(40, salt); pc.encode_s32(44, 0)
	pc.encode_float(48, scale)
	RenderingServer.call_on_render_thread(_dispatch.bind(mm, count, pc, tile_ground))


func _dispatch(mm: RID, count: int, pc: PackedByteArray, tile_ground: PackedFloat32Array) -> void:
	if not _pipe.is_valid():
		return
	# Asked for on the render thread, after the queued allocate: the buffer
	# exists by now, and a reallocation since (new instance_count) is seen.
	var out := RenderingServer.multimesh_get_buffer_rd_rid(mm)
	if not out.is_valid():
		return
	var uniforms: Array[RDUniform] = []
	var all: Array[RID] = [out]
	all.append_array(_bufs)
	var tb := _no_tile
	if not tile_ground.is_empty():
		var bytes := tile_ground.to_byte_array()
		tb = _rd.storage_buffer_create(bytes.size(), bytes)
	all.append(tb)
	for b in all.size():
		var u := RDUniform.new()
		u.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		u.binding = b
		u.add_id(all[b])
		uniforms.append(u)
	var us := _rd.uniform_set_create(uniforms, _shader, 0)
	var cl := _rd.compute_list_begin()
	_rd.compute_list_bind_compute_pipeline(cl, _pipe)
	_rd.compute_list_bind_uniform_set(cl, us, 0)
	_rd.compute_list_set_push_constant(cl, pc, pc.size())
	_rd.compute_list_dispatch(cl, ceili(float(count) / GROUP_SIZE), 1, 1)
	_rd.compute_list_end()
	# Freed now; the RD keeps it alive until the queued dispatch has run.
	_rd.free_rid(us)
	if tb != _no_tile:
		_rd.free_rid(tb)


func release() -> void:
	if _rd == null:
		return
	ok = false
	# A method Callable does not keep a RefCounted alive, and the owner drops
	# its reference right after this: binding self holds it until the render
	# thread has freed the RIDs.
	RenderingServer.call_on_render_thread(_free_rd.bind(self))


func _free_rd(_keep: RefCounted) -> void:
	for b in _bufs:
		if b.is_valid():
			_rd.free_rid(b)
	_bufs.clear()
	if _no_tile.is_valid():
		_rd.free_rid(_no_tile)
	_no_tile = RID()
	if _pipe.is_valid():
		_rd.free_rid(_pipe)
	if _shader.is_valid():
		_rd.free_rid(_shader)
	_pipe = RID()
	_shader = RID()
