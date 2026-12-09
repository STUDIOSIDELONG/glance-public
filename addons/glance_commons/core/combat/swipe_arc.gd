extends RefCounted
## [SWIPE-ARC-HITBOX 2026-12-08, owner: "when the player fires the charge, that establishes what the
## trail actual hitbox will be. And you can rebuild our hitbox system around this ... for normal
## swipes, we could use the same system. But instead of it being a projection, it is what you're
## hitting"]. One flat fan swept around a pivot: the swing a side swipe draws, the volume it hits
## with, and the projection a charging swipe previews are all this one shape, so what the player is
## shown is exactly what connects. Entity-agnostic: any attacker builds one from its own pivot,
## facing and weapon length; nothing here names the player or the lance.
##
## Angles are measured around `normal` from `forward`, positive turning toward the attacker's left
## (Godot's rotation sense around UP). A RIGHT swipe (side +1) starts on the left and cuts right; a
## LEFT swipe mirrors it.
##
## [SWIPE-ARC-SLAB 2026-12-08, owner: "make it like a 3-dimensional cone. Right now it's flat. Give it
## depth downward ... it still needs to be made thicker. It needs to have like a volume thickness
## vertically"]. The fan is a SLAB around the blade line: its top sits SLAB_RISE above it and its floor SLAB_DEPTH below.
## [SWIPE-SLAB-THIN 2026-12-08, owner: "Thin out how tall you made the swipe attack, because it's a little too wide right
## now"]. The slab is a band of even height at chest and shoulder height (it used to deepen toward the ground with
## reach). The whole swing plane leans forward and down by TILT_DEG, so the band dips slightly in front. A plane, not a
## cone: the band stays convex, so the hit volume built from its corners is exactly the drawn band.
## [SWIPE-SLAB-THIN round 2, owner: "I feel like you could thin out their thickness a bit more"]. Thinner again; the hit
## volume is the drawn slab, so it thins with it.
## base_at / tip_at are blade-line points; top() and bottom() move any of them to the slab's faces.

## Half the fan's angular width, either side of forward.
const HALF_SPAN_DEG: float = 65.0
## [SWIPE-ARC-FAST 2026-12-08, owner: "our actual attack slice is way slower ... That needs to be way
## faster"]. Seconds for the blade to cross the whole fan. The live swing sweeps over this, not over the
## attack's whole contact window, so the cut lands at once and the trail is drawn at the same speed.
const SWEEP_TIME: float = 0.09
## The slab's extent above and below the blade line, and how far the swing plane leans forward and down.
const SLAB_RISE: float = 0.2
const SLAB_DEPTH: float = 0.2
const TILT_DEG: float = 3.0
## Pivot height above the attacker's origin (the shoulder line the swing turns around).
const PIVOT_HEIGHT: float = 1.3
## Distance from the pivot to where the weapon's reach starts (the hand).
const INNER_RADIUS: float = 0.45
## How far the charging preview starts rotated off to the swing's starting side; it turns in to
## zero as the charge reaches full payout.
const PREVIEW_START_YAW_DEG: float = 90.0
## [CHARGE-WIDTH 2026-12-08, owner: "while charging, the radius of your attack starts off 25% weaker, but then it grows
## to 10% wider. So you see the cone start off narrower, but it widens as it sets up"]. A charged attack's width runs
## from CHARGE_WIDTH_START to CHARGE_WIDTH_FULL of its base on the visual charge (full at full payout): the side swipe's
## fan angle here (span_scale), the lunge cone's root radius in lance_guard. Uncharged attacks keep 1.0.
const CHARGE_WIDTH_START: float = 0.75
const CHARGE_WIDTH_FULL: float = 1.10

var pivot: Vector3 = Vector3.ZERO
var forward: Vector3 = Vector3.FORWARD
var normal: Vector3 = Vector3.UP
var side: int = 1
var inner: float = INNER_RADIUS
var length: float = 1.0
## Half the band's thickness across the swing plane (the weapon's girth).
var radius: float = 0.5
## Whole-fan rotation, + = left. The preview's spin; zero for a live swing.
var yaw_offset: float = 0.0
## [CHARGE-WIDTH] the fan's angular width against HALF_SPAN_DEG. build_slab_mesh ignores it (the mesh is built at 1.0;
## shaders/swipe_slab_v2.gdshader turns the verts by it), angle_at and contains honour it.
var span_scale: float = 1.0
var slab_rise: float = SLAB_RISE
var slab_depth: float = SLAB_DEPTH


static func make(p_pivot: Vector3, p_forward: Vector3, p_normal: Vector3, p_side: int, p_length: float, p_radius: float, p_yaw_offset: float = 0.0) -> RefCounted:
	var arc = load("res://addons/glance_commons/core/combat/swipe_arc.gd").new()
	arc.pivot = p_pivot
	arc.normal = p_normal.normalized() if not p_normal.is_zero_approx() else Vector3.UP
	var flat: Vector3 = p_forward - arc.normal * p_forward.dot(arc.normal)
	arc.forward = flat.normalized() if not flat.is_zero_approx() else Vector3.FORWARD
	# Lean the plane: the forward edge goes down, the normal tips forward with it.
	var lean_axis: Vector3 = arc.forward.cross(arc.normal).normalized()
	arc.normal = arc.normal.rotated(lean_axis, -deg_to_rad(TILT_DEG)).normalized()
	arc.forward = arc.forward.rotated(lean_axis, -deg_to_rad(TILT_DEG)).normalized()
	arc.side = 1 if p_side >= 0 else -1
	arc.length = maxf(p_length, 0.01)
	arc.radius = maxf(p_radius, 0.0)
	arc.yaw_offset = p_yaw_offset
	return arc


## Rotation the charging preview wears at `charge_k` (0..1 toward full payout): off to the swing's
## starting side at 0, settled on the real arc at 1.
static func preview_yaw(p_side: int, charge_k: float) -> float:
	return float(1 if p_side >= 0 else -1) * deg_to_rad(PREVIEW_START_YAW_DEG) * (1.0 - clampf(charge_k, 0.0, 1.0))


## [CHARGE-WIDTH] the width scale at visual charge `k` (0..1 to full payout).
static func charge_width_scale(k: float) -> float:
	return lerpf(CHARGE_WIDTH_START, CHARGE_WIDTH_FULL, clampf(k, 0.0, 1.0))


## Angle of the blade at `t` (0..1 through the swing).
func angle_at(t: float) -> float:
	var a0: float = deg_to_rad(HALF_SPAN_DEG) * span_scale * side
	return lerpf(a0, -a0, clampf(t, 0.0, 1.0)) + yaw_offset


func dir_at(t: float) -> Vector3:
	return forward.rotated(normal, angle_at(t))


## The slab's full height across the blade: what a box over the blade has to cover.
func tip_height() -> float:
	return slab_rise + slab_depth


## A blade-line point moved up to the slab's top / down to its floor.
func top(p: Vector3) -> Vector3:
	return p + normal * slab_rise


func bottom(p: Vector3) -> Vector3:
	return p - normal * slab_depth


func base_at(t: float) -> Vector3:
	return pivot + dir_at(t) * inner


func tip_at(t: float) -> Vector3:
	return pivot + dir_at(t) * (inner + length)


## Does the band swept from t0 to t1 contain `point`? The analytic twin of the physics sweep, for
## callers with a point rather than a collider (probes, projectiles, AI reads).
func contains(point: Vector3, t0: float = 0.0, t1: float = 1.0, pad: float = 0.0) -> bool:
	var off: Vector3 = point - pivot
	var h: float = off.dot(normal)
	var planar: Vector3 = off - normal * h
	var d: float = planar.length()
	if d < inner - radius - pad or d > inner + length + radius + pad:
		return false
	if h > slab_rise + radius + pad or h < -slab_depth - radius - pad:
		return false
	if d < 0.0001:
		return true
	var ang: float = forward.signed_angle_to(planar, normal)
	var lo: float = minf(angle_at(t0), angle_at(t1))
	var hi: float = maxf(angle_at(t0), angle_at(t1))
	# Girth widens the fan's edges by the angle the band's half-width subtends at this distance.
	var edge: float = asin(clampf((radius + pad) / d, 0.0, 1.0))
	return _angle_between(ang, lo - edge, hi + edge)


static func _angle_between(a: float, lo: float, hi: float) -> bool:
	var span: float = hi - lo
	if span >= TAU:
		return true
	return fposmod(a - lo, TAU) <= span


## [SWIPE-SLAB-LOOK 2026-12-08] The whole slab (t 0..1, this arc's side, length, girth, rise and depth, at span_scale 1.0) as one mesh in
## the arc's own frame (local_frame()): top, floor, hand and tip faces and both end caps, flat normals. UV.x = t,
## UV.y = hand (0) .. tip (1), UV2.x = floor (0) .. top (1), for shaders/swipe_slab.gdshader. Callers build it once per
## shape and move the instance; the per-frame look (sweep fill, colours, fade) is uniforms.
func build_slab_mesh(steps: int) -> ArrayMesh:
	var n: int = maxi(steps, 1)
	var v := PackedVector3Array()
	var nm := PackedVector3Array()
	var uv := PackedVector2Array()
	var uv2 := PackedVector2Array()
	var a0: float = deg_to_rad(HALF_SPAN_DEG) * side
	var r_in: float = inner
	var r_out: float = inner + length
	var up := Vector3(0.0, slab_rise, 0.0)
	var dn := Vector3(0.0, -slab_depth, 0.0)
	var faces: Array = []   # [four corners, their [t, r, h]]
	var quad := func(p: Array, q: Array) -> void:
		faces.append([p, q])
	var prev: Array = []
	for i in n + 1:
		var t: float = float(i) / n
		var ang: float = lerpf(a0, -a0, t)
		var d := Vector3(-sin(ang), 0.0, -cos(ang))
		var bl: Vector3 = d * r_in
		var tl: Vector3 = d * r_out
		var row: Array = [bl + up, tl + up, tl + dn, bl + dn]   # hand top, tip top, tip floor, hand floor
		var rq: Array = [[t, 0.0, 1.0], [t, 1.0, 1.0], [t, 1.0, 0.0], [t, 0.0, 0.0]]
		if i == 0 or i == n:
			quad.call(row, rq)   # end cap
		if i > 0:
			quad.call([prev[0][0], prev[0][1], row[1], row[0]], [prev[1][0], prev[1][1], rq[1], rq[0]])   # top
			quad.call([prev[0][3], prev[0][2], row[2], row[3]], [prev[1][3], prev[1][2], rq[2], rq[3]])   # floor
			quad.call([prev[0][1], row[1], row[2], prev[0][2]], [prev[1][1], rq[1], rq[2], prev[1][2]])   # tip face
			quad.call([prev[0][0], row[0], row[3], prev[0][3]], [prev[1][0], rq[0], rq[3], prev[1][3]])   # hand face
		prev = [row, rq]
	for fc in faces:
		var p: Array = fc[0]
		var q: Array = fc[1]
		var fn: Vector3 = (p[1] - p[0]).cross(p[2] - p[0]).normalized()   # one flat normal per face
		for i in [0, 1, 2, 0, 2, 3]:
			v.append(p[i])
			nm.append(fn)
			uv.append(Vector2(q[i][0], q[i][1]))
			uv2.append(Vector2(q[i][2], 0.0))
	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_NORMAL] = nm
	arrays[Mesh.ARRAY_TEX_UV] = uv
	arrays[Mesh.ARRAY_TEX_UV2] = uv2
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


## The frame build_slab_mesh's mesh is built in: origin at the pivot, +Y the swing plane's normal, -Z forward turned
## by yaw_offset.
func local_frame() -> Transform3D:
	var f: Vector3 = forward.rotated(normal, yaw_offset)
	var z: Vector3 = -f
	var x: Vector3 = normal.cross(z).normalized()
	return Transform3D(Basis(x, normal, z), pivot)


## Append the band from t0 to t1 to an open TRIANGLE_STRIP: hand edge `inner_col`, tip edge
## `outer_col`. `steps` is the angular resolution; vertex colours are taken as given.
func add_strip(im: ImmediateMesh, t0: float, t1: float, steps: int, inner_col: Color, outer_col: Color) -> void:
	var n: int = maxi(steps, 1)
	for i in n + 1:
		var t: float = lerpf(t0, t1, float(i) / n)
		im.surface_set_color(inner_col)
		im.surface_add_vertex(base_at(t))
		im.surface_set_color(outer_col)
		im.surface_add_vertex(tip_at(t))
