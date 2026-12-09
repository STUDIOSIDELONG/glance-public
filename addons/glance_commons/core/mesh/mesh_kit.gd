## [MESH-KIT, from KEEPSAKE 2026-12-09; moved to core 2026-12-09 so any system can build solids] Small modelling kit for 3D objects, built in code: faceted (flat-shaded) solids from
## rings, lathes, boxes and tubes. Every triangle is turned to face away from the current part's middle (`ref`), so a
## part's corners can be listed in any order and the winding still suits the outline hull (it culls front faces).
## The keepsake masks are modelled at length 1 with the hand at the origin. Use through a preload const (no class_name).
extends RefCounted

var st := SurfaceTool.new()
var ref := Vector3.ZERO


func _init() -> void:
	st.begin(Mesh.PRIMITIVE_TRIANGLES)


func commit() -> ArrayMesh:
	st.generate_normals()   # flat: every triangle has its own corners (no indices)
	return st.commit()


func tri(a: Vector3, b: Vector3, c: Vector3) -> void:
	if (b - a).cross(c - a).dot((a + b + c) / 3.0 - ref) < 0.0:
		var t: Vector3 = b
		b = c
		c = t
	# (b - a) x (c - a) points outward; Godot's front faces are clockwise seen from outside: a, c, b
	st.add_vertex(a)
	st.add_vertex(c)
	st.add_vertex(b)


func quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	tri(a, b, c)
	tri(a, c, d)


## Joins two rings of the same count.
func band(a: PackedVector3Array, b: PackedVector3Array) -> void:
	var n: int = a.size()
	for i in n:
		var j: int = (i + 1) % n
		quad(a[i], a[j], b[j], b[i])


func cap(ring: PackedVector3Array, apex: Vector3) -> void:
	var n: int = ring.size()
	for i in n:
		tri(ring[i], ring[(i + 1) % n], apex)


## A ring of `sides` points round `axis` (unit) through `centre`, radius r.
static func ring(centre: Vector3, axis: Vector3, r: float, sides: int, phase: float = 0.0) -> PackedVector3Array:
	var a: Vector3 = axis.normalized()
	var u: Vector3 = (Vector3.FORWARD if absf(a.dot(Vector3.FORWARD)) < 0.9 else Vector3.RIGHT).cross(a).normalized()
	var v: Vector3 = a.cross(u)
	var out := PackedVector3Array()
	for i in sides:
		var t: float = TAU * float(i) / float(sides) + phase
		out.append(centre + (u * cos(t) + v * sin(t)) * r)
	return out


## A solid of revolution round `axis` from `base`: profile is [radius, height along axis] pairs, ends closed.
func lathe(base: Vector3, axis: Vector3, profile: Array[Vector2], sides: int) -> void:
	var a: Vector3 = axis.normalized()
	ref = base + a * (profile[0].y + profile[profile.size() - 1].y) * 0.5
	var rings: Array[PackedVector3Array] = []
	for p in profile:
		rings.append(ring(base + a * p.y, a, maxf(p.x, 0.0001), sides))
	if profile[0].x > 0.0001:
		cap(rings[0], base + a * profile[0].y)
	for i in range(1, rings.size()):
		band(rings[i - 1], rings[i])
	if profile[profile.size() - 1].x > 0.0001:
		cap(rings[rings.size() - 1], base + a * profile[profile.size() - 1].y)


## A tube along a polyline (open ends capped), radius r.
func tube(path: PackedVector3Array, r: float, sides: int) -> void:
	var c := Vector3.ZERO
	for p in path:
		c += p
	ref = c / float(path.size())
	var rings: Array[PackedVector3Array] = []
	for i in path.size():
		var d: Vector3 = (path[mini(i + 1, path.size() - 1)] - path[maxi(i - 1, 0)]).normalized()
		rings.append(ring(path[i], d, r, sides))
	for i in rings.size():
		ref = path[i]
		if i > 0:
			ref = (path[i - 1] + path[i]) * 0.5
			band(rings[i - 1], rings[i])
	ref = path[0] - (path[1] - path[0]).normalized()
	cap(rings[0], path[0])
	ref = path[path.size() - 1] + (path[path.size() - 1] - path[path.size() - 2]).normalized()
	cap(rings[rings.size() - 1], path[path.size() - 1])


## A box: centre, half extents, turned by `b`.
func box(centre: Vector3, half: Vector3, b: Basis = Basis()) -> void:
	ref = centre
	var c: Array[Vector3] = []
	for i in 8:
		c.append(centre + b * Vector3(half.x * (1 if i & 1 else -1), half.y * (1 if i & 2 else -1), half.z * (1 if i & 4 else -1)))
	for f in [[0, 1, 3, 2], [4, 5, 7, 6], [0, 1, 5, 4], [2, 3, 7, 6], [0, 2, 6, 4], [1, 3, 7, 5]]:
		quad(c[f[0]], c[f[1]], c[f[2]], c[f[3]])


## A torus (a ring handle or chain link) round `axis`.
func torus(centre: Vector3, axis: Vector3, r_major: float, r_minor: float, segs: int, sides: int) -> void:
	var a: Vector3 = axis.normalized()
	var spine: PackedVector3Array = ring(centre, a, r_major, segs)
	var rings: Array[PackedVector3Array] = []
	for i in segs:
		var d: Vector3 = (spine[(i + 1) % segs] - spine[(i - 1 + segs) % segs]).normalized()
		rings.append(ring(spine[i], d, r_minor, sides))
	for i in segs:
		ref = spine[i]   # outward from the tube's own spine, never the torus's middle
		band(rings[i], rings[(i + 1) % segs])
