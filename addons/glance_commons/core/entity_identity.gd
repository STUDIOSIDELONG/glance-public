extends RefCounted

## [ENTITY-ID 2026-12-09, consolidation] One stable id for an entity across visits, shared by every system that keys
## data by "who" (the knowledge store's knowers, enemy learning's memory, anything later). Before this each system made
## its own (knowers from display names, learning from scene paths), so the same enemy was two strangers to them and a
## bridge had to copy between them.
##
## An authored `entity_id` meta wins (how a named host is tagged), then the older per-system metas, then the map plus
## the node's path in it, so a placed entity is the same entity every time its map loads. Spawned entities get engine
## names and start fresh each spawn, which is the honest default until encounters persist.
## Use through a preload const (no class_name).

const METAS: Array[StringName] = [&"entity_id", &"knower_id", &"learn_id"]


static func of(h: Node) -> String:
	if h == null:
		return ""
	for m in METAS:
		if h.has_meta(m):
			return String(h.get_meta(m))
	var scene: Node = h.get_tree().current_scene if h.is_inside_tree() else null
	if scene == null or not scene.is_ancestor_of(h):
		return str(h.get_path()) if h.is_inside_tree() else "%s#%d" % [h.name, h.get_instance_id()]
	return "%s|%s" % [scene.scene_file_path.get_file().get_basename(), str(scene.get_path_to(h))]
