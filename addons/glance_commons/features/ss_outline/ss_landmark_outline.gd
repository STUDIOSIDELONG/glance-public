extends RefCounted
## [LANDMARK-OUTLINE] Silhouette lines on far megastructures (the Surge Tower, the town bell tower),
## so a building that blends into the canyon behind it still reads through fog at any distance.
## Owned by SsOutline (ss_outline.gd) and drawn by its screen-space pass: no hull, no fill, no glow.
##
## Any node in GROUP is one landmark (a tagged node inside another keeps its own ID; a geometry
## under both is marked once, by the first found): every MeshInstance3D and root CSG shape under it
## (a tagged CSG operand: its CSG root) gets the
## pass's ID marker as its material_overlay (one ID and one object group per landmark, so the seams
## between its own pieces draw nothing). Its palette entry is flagged silhouette-only, so the pass
## draws only the outer line: no self-occlusion, crease or inner-colour lines. The line is composited
## after the transparent pass (fog sheets, haze, aerial quads), so it is not fogged. The marker is
## depth tested against the opaque image: trees or terrain in front of the landmark hide its pixels
## and the line there, and a fully hidden landmark draws nothing. MultiMesh foliage under a landmark
## is never marked.
##
## A component in the Source 2 sense: any building, prop or enemy gets it by joining the group, with
## no edit here. The canyon generator owns the tags on its map.

## [LANDMARK-OUTLINE] the switch. Off pending the designer's call (2026-12-06: "I don't like the landmark
## outline. Let's disable that for now."). false = SsOutline never creates this helper: no group
## scan, no markers, no IDs or palette slots, no per-frame work.
const LANDMARK_OUTLINE_ENABLED: bool = false

const GROUP: StringName = &"landmark_outline"
## sRGB; alpha = line opacity. Toned down from pure white so it reads without glaring.
const LINE_COLOR := Color(0.9, 0.9, 0.9, 0.85)
## Times the pass's silhouette width (SsOutlineEffect.width_sil_px, fixed pixels at REF_HEIGHT).
const WIDTH_MULT: float = 1.0
## The group is re-read once per this many frames (landmarks tagged or freed at runtime).
const SCAN_FRAMES: int = 30

const MARKER_SHADER := preload("res://addons/glance_commons/features/ss_outline/ss_outline_marker.gdshader")
const MARKER_ZERO_SHADER := preload("res://addons/glance_commons/features/ss_outline/ss_outline_marker_zero.gdshader")
const EFFECT_SCRIPT := preload("res://addons/glance_commons/features/ss_outline/ss_outline_effect.gd")
const STRIDE: int = EFFECT_SCRIPT.PAL_FLOATS_PER_ID

## Runtime switch (SsOutline turns it off with the pass).
var enabled: bool = true
## True when a palette slot changed; SsOutline then calls write_palette.
var dirty: bool = false

var _host: Node
# root instance id -> {root: WeakRef, id, group, chains: {cull: head}, geoms: {geom id: [WeakRef, head, tail_before]}}
var _marks: Dictionary = {}
# geom instance id -> landmark root id: a geometry under two tagged nodes takes one marker (two would
# sum their codes into no ID).
var _geom_owner: Dictionary = {}
var _added: Array[GeometryInstance3D] = []
var _released: Array[int] = []


func _init(host: Node) -> void:
	_host = host


## A geometry node entered the tree: it is checked against the landmarks on the next tick (it may
## still be mid-setup now).
func on_geom_added(g: GeometryInstance3D) -> void:
	if enabled and not _marks.is_empty():
		_added.append(g)


func tick(frame: int) -> void:
	if not enabled:
		return
	if frame % SCAN_FRAMES == 0:
		scan()
	if _added.is_empty():
		return
	for g in _added:
		if not is_instance_valid(g) or not g.is_inside_tree():
			continue
		var n: Node = g
		while n != null:
			if _marks.has(n.get_instance_id()):
				_mark_geom(_marks[n.get_instance_id()], g)
				break
			n = n.get_parent()
	_added.clear()


## Picks up newly tagged landmarks and drops freed or untagged ones.
func scan() -> void:
	for rid in _marks.keys():
		var root: Node = (_marks[rid]["root"] as WeakRef).get_ref()
		if root == null or not root.is_inside_tree() or not root.is_in_group(GROUP):
			_unmark(rid)
	for root in _host.get_tree().get_nodes_in_group(GROUP):
		if not _marks.has(root.get_instance_id()):
			_mark(root)


func detach_all() -> void:
	for rid in _marks.keys():
		_unmark(rid)
	_added.clear()


func has_any() -> bool:
	return not _marks.is_empty()


func _mark(root: Node) -> void:
	if _host._free_ids.is_empty():
		push_warning("SsOutline: out of IDs, landmark %s not outlined" % root.name)
		return
	var id: int = _host._free_ids.pop_back()
	var gk: int = root.get_instance_id()
	if not _host._groups.has(gk):
		_host._groups[gk] = _host._groups.size() + 1
	var e := {"root": weakref(root), "id": id, "group": _host._groups[gk], "chains": {}, "geoms": {}}
	_marks[gk] = e
	# A tagged CSG operand draws through its CSG root.
	if root is CSGShape3D and not (root as CSGShape3D).is_root_shape():
		var n: Node = root.get_parent()
		while n is CSGShape3D and not (n as CSGShape3D).is_root_shape():
			n = n.get_parent()
		if n is CSGShape3D:
			_mark_geom(e, n)
	if root is GeometryInstance3D:
		_mark_geom(e, root)
	for g in root.find_children("*", "GeometryInstance3D", true, false):
		_mark_geom(e, g)
	dirty = true


func _mark_geom(e: Dictionary, g: GeometryInstance3D) -> void:
	# MultiMesh foliage, particles, sprites and labels are not the building's body; a CSG operand
	# under a CSG root draws through its root.
	if not (g is MeshInstance3D or (g is CSGShape3D and (g as CSGShape3D).is_root_shape())):
		return
	var gid: int = g.get_instance_id()
	if _geom_owner.has(gid):
		return
	var cull: String = _host._cull_of(_surface_material(g))
	var chains: Dictionary = e["chains"]
	if not chains.has(cull):
		chains[cull] = _build_chain(int(e["id"]), cull)
	var head: Material = chains[cull]
	# An overlay the geometry already has keeps drawing: the marker goes on the end of its chain.
	var tail: Material = g.material_overlay
	var guard: int = 0
	while tail != null and tail.next_pass != null and guard < 16:
		tail = tail.next_pass
		guard += 1
	if tail == null:
		g.material_overlay = head
	elif tail.next_pass == null:
		tail.next_pass = head
	else:
		return
	(e["geoms"] as Dictionary)[gid] = [weakref(g), head, tail]
	_geom_owner[gid] = (e["root"] as WeakRef).get_ref().get_instance_id()


static func _surface_material(g: GeometryInstance3D) -> Material:
	if g.material_override != null:
		return g.material_override
	if g is MeshInstance3D:
		var mi: MeshInstance3D = g
		if mi.mesh != null and mi.mesh.get_surface_count() > 0:
			var m: Material = mi.get_surface_override_material(0)
			return m if m != null else mi.mesh.surface_get_material(0)
		return null
	return g.get("material") as Material


## The pass's marker pair (zero the alpha, then add the ID code), culled like the surface; a
## double-sided surface marks its back faces first, as SsOutline._marker_for does.
func _build_chain(id: int, cull: String) -> Material:
	var code: float = EFFECT_SCRIPT.code_for(id)
	var front_cull: String = "cull_back" if cull == "cull_disabled" else cull
	var zero := ShaderMaterial.new()
	zero.shader = _host._with_cull(MARKER_ZERO_SHADER, front_cull)
	zero.render_priority = Material.RENDER_PRIORITY_MAX - 1
	var marker := ShaderMaterial.new()
	marker.shader = _host._with_cull(MARKER_SHADER, front_cull)
	marker.render_priority = Material.RENDER_PRIORITY_MAX
	marker.set_shader_parameter("code", code)
	zero.next_pass = marker
	if cull != "cull_disabled":
		return zero
	var bzero := ShaderMaterial.new()
	bzero.shader = _host._with_cull(MARKER_ZERO_SHADER, "cull_front")
	bzero.render_priority = Material.RENDER_PRIORITY_MAX - 3
	var bmarker := ShaderMaterial.new()
	bmarker.shader = _host._with_cull(MARKER_SHADER, "cull_front")
	bmarker.render_priority = Material.RENDER_PRIORITY_MAX - 2
	bmarker.set_shader_parameter("code", code)
	bzero.next_pass = bmarker
	bmarker.next_pass = zero
	return bzero


func _unmark(rid: int) -> void:
	var e: Dictionary = _marks[rid]
	for gid in e["geoms"]:
		var rec: Array = e["geoms"][gid]
		_geom_owner.erase(gid)
		var g: GeometryInstance3D = (rec[0] as WeakRef).get_ref()
		if g == null:
			continue
		var tail: Material = rec[2]
		if tail == null:
			if g.material_overlay == rec[1]:
				g.material_overlay = null
		elif is_instance_valid(tail) and tail.next_pass == rec[1]:
			tail.next_pass = null
	_marks.erase(rid)
	_host._free_ids.append(int(e["id"]))
	_released.append(int(e["id"]))
	dirty = true


## Writes every landmark's palette slot (and clears released ones) into SsOutline's palette floats.
func write_palette(pal: PackedFloat32Array) -> PackedFloat32Array:
	dirty = false
	for id in _released:
		for k in STRIDE:
			pal[id * STRIDE + k] = 0.0
	_released.clear()
	var lc: Color = LINE_COLOR.srgb_to_linear()
	for rid in _marks:
		var e: Dictionary = _marks[rid]
		var o: int = int(e["id"]) * STRIDE
		for k in STRIDE:
			pal[o + k] = 0.0
		for base in [o, o + 4]:
			pal[base] = lc.r
			pal[base + 1] = lc.g
			pal[base + 2] = lc.b
			pal[base + 3] = LINE_COLOR.a
		pal[o + 8] = float(e["group"])
		pal[o + 9] = WIDTH_MULT
		pal[o + 10] = 1.0
		pal[o + 24] = 1.0   # silhouette-only (ss_outline_draw.glsl [6].x)
	return pal
