class_name GlanceSpaceQuery
extends RefCounted
## Box3D 0.3.1 can supply a valid instance ID but a null object in direct
## query results. Restore the object expected by Godot gameplay callers.

static func intersect_ray(space: PhysicsDirectSpaceState3D, query: PhysicsRayQueryParameters3D) -> Dictionary:
	var hit := space.intersect_ray(query)
	_resolve_collider(hit)
	return hit

static func intersect_shape(space: PhysicsDirectSpaceState3D, query: PhysicsShapeQueryParameters3D, max_results: int = 32) -> Array[Dictionary]:
	var hits := space.intersect_shape(query, max_results)
	for hit in hits:
		_resolve_collider(hit)
	return hits

static func _resolve_collider(hit: Dictionary) -> void:
	if hit.is_empty() or is_instance_valid(hit.get("collider")):
		return
	var id: int = hit.get("collider_id", 0)
	if id != 0 and is_instance_id_valid(id):
		hit["collider"] = instance_from_id(id)
