extends RefCounted

## Collision-only world bounds and point gaps, shared by impact and combat.

static func body_aabb(root: Node3D) -> AABB:
	var box := AABB(root.global_position - Vector3(0.4, 0.0, 0.4), Vector3(0.8, 1.2, 0.8))
	var found: bool = false
	for n in root.find_children("*", "CollisionShape3D", true, false):
		var cs: CollisionShape3D = n
		if cs.disabled or cs.shape == null:
			continue
		var half: Vector3 = shape_half_extents(cs.shape)
		if half == Vector3.ZERO:
			continue
		# Standard OBB -> AABB: project each local half-axis onto the world axes so a rotated
		# shape bounds correctly instead of being treated as axis-aligned.
		var b: Basis = cs.global_transform.basis
		var ext := Vector3(
			absf(b.x.x) * half.x + absf(b.y.x) * half.y + absf(b.z.x) * half.z,
			absf(b.x.y) * half.x + absf(b.y.y) * half.y + absf(b.z.y) * half.z,
			absf(b.x.z) * half.x + absf(b.y.z) * half.y + absf(b.z.z) * half.z)
		var piece := AABB(cs.global_position - ext, ext * 2.0)
		box = piece if not found else box.merge(piece)
		found = true
	return box

static func shape_half_extents(shape: Shape3D) -> Vector3:
	if shape is BoxShape3D:
		return (shape as BoxShape3D).size * 0.5
	if shape is SphereShape3D:
		var sr: float = (shape as SphereShape3D).radius
		return Vector3(sr, sr, sr)
	if shape is CapsuleShape3D:
		var cap: CapsuleShape3D = shape
		return Vector3(cap.radius, cap.height * 0.5, cap.radius)
	if shape is CylinderShape3D:
		var cyl: CylinderShape3D = shape
		return Vector3(cyl.radius, cyl.height * 0.5, cyl.radius)
	return Vector3.ZERO

static func gap(box: AABB, p: Vector3) -> float:
	var e: Vector3 = box.end
	return Vector3(
		maxf(maxf(box.position.x - p.x, p.x - e.x), 0.0),
		maxf(maxf(box.position.y - p.y, p.y - e.y), 0.0),
		maxf(maxf(box.position.z - p.z, p.z - e.z), 0.0)).length()

static func flat_gap(box: AABB, p: Vector3) -> float:
	var e: Vector3 = box.end
	return Vector2(
		maxf(maxf(box.position.x - p.x, p.x - e.x), 0.0),
		maxf(maxf(box.position.z - p.z, p.z - e.z), 0.0)).length()
