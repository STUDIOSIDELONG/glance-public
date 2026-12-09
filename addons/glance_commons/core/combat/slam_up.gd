## [SLAM-UP 2026-12-08] owner: "When you impact, have a ring that expands out to a 20-meter radius.
## Anything that gets caught in this as it passes, as it grows ... gets knocked upwards into the air.
## Like enemies or physics stuff ... We'll call this a slam up."
##
## A self-running, self-freeing effect any entity can fire: SlamUp.spawn(parent, origin, source, color).
## A ring grows from `origin` to RADIUS over DURATION with a gradient band rising off the ground at its
## front. Every body the FRONT passes over (hostiles, the punching bag, any CharacterBody3D or
## RigidBody3D in range, never `source`) is knocked up exactly once, at the moment the front reaches it,
## not all at impact: that is what makes it read as a wave. Enemies go through Knockback.deliver (each
## host's own mover, vertical included); rigid bodies through Knockback.impulse. No damage: the ask is a
## knock-up only.
##
## Candidates are gathered ONCE (first physics tick: one sphere query + the two groups) and re-measured
## each tick, so something walking into the ring's path after the impact is not caught, and something
## already inside is caught where it stands now.
extends Node3D

const _Knockback = preload("res://addons/glance_commons/core/combat/knockback.gd")
const _Bounds = preload("res://addons/glance_commons/scripts/resources/collision_body_bounds.gd")

const ENABLED: bool = true          # kill switch: false = the dribble impact fires no Slam Up
const RADIUS: float = 20.0          # owner's number: the ring's final radius (m)
const DURATION: float = 0.6         # time for the front to reach RADIUS
const UP_SPEED: float = 14.0        # vertical launch (u/s) a caught body gets
const OUT_SPEED: float = 3.0        # small outward drift with the lift, so the wave reads as passing through
const RIGID_UP_SPEED: float = 8.0   # vertical velocity change for a rigid prop (x its mass)
const REACH_BELOW: float = 2.0      # a body this far under the impact height is still on "the ground"
const REACH_ABOVE: float = 4.0      # ...and this far above it; anything higher is in the air already
const BAND_HEIGHT: float = 2.5      # height of the rising gradient band at the front
const BAND_ALPHA: float = 0.55      # opacity at the ground edge of the band
const FADE_FROM: float = 0.6        # share of DURATION after which the band fades out
const QUERY_MAX: int = 128

const _SHADER_CODE: String = """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, blend_mix;
uniform vec4 band_color : source_color = vec4(1.0, 0.72, 0.18, 1.0);
uniform float band_alpha = 0.55;
varying float local_y;
void vertex() { local_y = VERTEX.y + 0.5; }
void fragment() {
	ALBEDO = band_color.rgb;
	ALPHA = band_alpha * (1.0 - local_y) * (1.0 - local_y);
}
"""
static var _shader: Shader = null

var _origin: Vector3
var _source: Node3D
var _t: float = 0.0
var _gathered: bool = false
var _candidates: Array = []
var _hit: Dictionary = {}
var _band: MeshInstance3D
var _mat: ShaderMaterial


static func spawn(parent: Node, origin: Vector3, source: Node3D, color: Color) -> Node3D:
	if not ENABLED or parent == null:
		return null
	var s: Node3D = (load("res://addons/glance_commons/core/combat/slam_up.gd") as GDScript).new()
	s.set("_origin", origin)
	s.set("_source", source)
	parent.add_child(s)
	s.call("_build", color)
	return s


func _build(color: Color) -> void:
	top_level = true
	global_position = _origin
	if _shader == null:
		_shader = Shader.new()
		_shader.code = _SHADER_CODE
	_mat = ShaderMaterial.new()
	_mat.shader = _shader
	_mat.set_shader_parameter("band_color", color)
	_mat.set_shader_parameter("band_alpha", BAND_ALPHA)
	var cyl := CylinderMesh.new()
	cyl.top_radius = 1.0
	cyl.bottom_radius = 1.0
	cyl.height = 1.0
	cyl.radial_segments = 64
	cyl.rings = 1
	cyl.cap_top = false
	cyl.cap_bottom = false
	_band = MeshInstance3D.new()
	_band.mesh = cyl
	_band.material_override = _mat
	_band.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_band)
	_place_band(0.01)


func _place_band(r: float) -> void:
	_band.scale = Vector3(maxf(r, 0.01), BAND_HEIGHT, maxf(r, 0.01))
	_band.position = Vector3(0.0, BAND_HEIGHT * 0.5, 0.0)


func _physics_process(delta: float) -> void:
	if not _gathered:
		_gather()
	_t += delta
	var k: float = clampf(_t / DURATION, 0.0, 1.0)
	var r: float = RADIUS * (1.0 - pow(1.0 - k, 2.0))   # fast out of the impact, easing into the rim
	_place_band(r)
	_mat.set_shader_parameter("band_alpha", BAND_ALPHA * (1.0 - smoothstep(FADE_FROM, 1.0, k)))
	_sweep(r)
	if k >= 1.0:
		queue_free()


func _gather() -> void:
	_gathered = true
	var seen: Dictionary = {}
	var tree := get_tree()
	for g in [&"hostile", &"punching_bag"]:
		for n in tree.get_nodes_in_group(g):
			if n is Node3D and n != _source and not seen.has(n):
				seen[n] = true
				_candidates.append(n)
	var space := get_world_3d().direct_space_state
	var shape := SphereShape3D.new()
	shape.radius = RADIUS + REACH_ABOVE
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.transform = Transform3D(Basis(), _origin)
	q.collide_with_bodies = true
	q.collide_with_areas = false
	if _source is CollisionObject3D:
		q.exclude = [(_source as CollisionObject3D).get_rid()]
	for hit in space.intersect_shape(q, QUERY_MAX):
		var c = hit.get("collider")
		if (c is CharacterBody3D or c is RigidBody3D) and c != _source and not seen.has(c):
			seen[c] = true
			_candidates.append(c)


func _sweep(r: float) -> void:
	for c in _candidates:
		if not is_instance_valid(c) or _hit.has(c):
			continue
		var n: Node3D = c
		var box: AABB = _Bounds.body_aabb(n)
		var dy: float = n.global_position.y - _origin.y
		if dy < -REACH_BELOW or dy > REACH_ABOVE:
			continue
		# The front catches a body the moment it reaches the body's near side (partial touch,
		# as the dribblehit gates), not its origin.
		if _Bounds.flat_gap(box, _origin) > r:
			continue
		_hit[c] = true
		var flat := Vector3(n.global_position.x - _origin.x, 0.0, n.global_position.z - _origin.z)
		var out: Vector3 = flat.normalized() if flat.length() > 0.05 else Vector3.ZERO
		if n is RigidBody3D:
			var rb := n as RigidBody3D
			_Knockback.impulse(rb, (out * OUT_SPEED + Vector3.UP * RIGID_UP_SPEED) * rb.mass)
		else:
			_Knockback.deliver(n, out * OUT_SPEED + Vector3.UP * UP_SPEED)
