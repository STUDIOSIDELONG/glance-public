@tool
extends Node3D

## One continuous mesh from a grid of world points: `cols` points per row,
## rows one after another (a cross-section swept along a path, or a sheet
## laid over a face). Neighbouring rows share their vertices, so the piece
## has no joints, gaps or overlapping corners: the canyon generator
## (tools/canyon_block_out_gen.py sweep / sweep_node) builds every linear
## structure through this, never as a row of separate boxes.
## Collision, when on, is the same triangles (a trimesh), so what you see is
## what you stand on.

## Grid of world positions, row by row.
@export var grid: PackedVector3Array = PackedVector3Array():
	set(v):
		grid = v
		if is_inside_tree():
			_refresh()
## Points per row.
@export var cols: int = 2
## Join each row's last point back to its first (a closed cross-section).
@export var closed: bool = false
## Which side is the front: triangles are wound so their face looks toward
## this side of the sheet, so a one-sided shader still shows from where the
## player stands. Zero keeps the grid's own order (the generator orders a
## closed cross-section so it faces out).
@export var face: Vector3 = Vector3.ZERO
## Material for the surface (a canyon material, or null for the river shader).
@export var material: Material
## Draw with the sludge river shader instead (flowing sludge): UV = metres
## across, metres along the rows; COLOR.r = speed / 8.
@export var sludge: bool = false
## Surface speed for the sludge shader, m/s.
@export var flow: float = 0.0
## Build a trimesh collision from the same triangles.
@export var collide: bool = false
## Physics layers of that collision (the generator passes the canyon's
## solid-ground layers, the same as the terrain's).
@export_flags_3d_physics var collision_layer: int = 1

const RIVER_SHADER := "res://addons/glance_commons/scripts/env/sludge_river.gdshader"

var _mesh: MeshInstance3D


func _ready() -> void:
	_refresh()


func _refresh() -> void:
	var nc := cols
	if nc < 2 or grid.size() < nc * 2 or grid.size() % nc != 0:
		return
	var nr := grid.size() / nc
	for child in get_children():
		child.queue_free()
	_mesh = MeshInstance3D.new()
	add_child(_mesh)
	var inv := global_transform.affine_inverse()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	# UVs: metres across each row (from its first point), metres along the
	# rows (down the middle column), so textures and the flow run unbroken.
	var mid := nc / 2
	var along := PackedFloat32Array()
	along.resize(nr)
	var acc := 0.0
	for r in nr:
		if r > 0:
			acc += grid[r * nc + mid].distance_to(grid[(r - 1) * nc + mid])
		along[r] = acc
	for r in nr:
		var across := 0.0
		for c in nc:
			var p := grid[r * nc + c]
			if c > 0:
				across += p.distance_to(grid[r * nc + c - 1])
			st.set_uv(Vector2(across, along[r]))
			st.set_color(Color(flow / 8.0, 0.0, 0.0, 1.0))
			st.add_vertex(inv * p)
	var span := nc if closed else nc - 1
	for r in nr - 1:
		for c in span:
			var c1 := (c + 1) % nc
			var i0 := r * nc + c
			var i1 := r * nc + c1
			var i2 := (r + 1) * nc + c
			var i3 := (r + 1) * nc + c1
			for tri in [[i0, i2, i1], [i1, i2, i3]]:
				var a: Vector3 = grid[tri[0]]
				var b: Vector3 = grid[tri[1]]
				var d: Vector3 = grid[tri[2]]
				var n := (b - a).cross(d - a)
				# Godot's front face is clockwise seen from the front: the
				# right-hand normal points away from the viewer.
				var flip := face != Vector3.ZERO and n.dot(face) > 0.0
				if flip:
					st.add_index(tri[0]); st.add_index(tri[2]); st.add_index(tri[1])
				else:
					st.add_index(tri[0]); st.add_index(tri[1]); st.add_index(tri[2])
	st.generate_normals()
	st.generate_tangents()
	var m := st.commit()
	_mesh.mesh = m
	if sludge:
		var sm := ShaderMaterial.new()
		sm.shader = load(RIVER_SHADER)
		_mesh.material_override = sm
		_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	elif material != null:
		_mesh.material_override = material
	if collide:
		var body := StaticBody3D.new()
		body.collision_layer = collision_layer
		var shape := CollisionShape3D.new()
		shape.shape = m.create_trimesh_shape()
		body.add_child(shape)
		add_child(body)
