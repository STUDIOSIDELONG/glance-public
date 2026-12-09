extends RefCounted
## [CORE-REGISTRY 2026-11-26] Entity-agnostic component lookup: any Node (player, enemy, prop)
## can carry shared systems (health, modifiers, combat listeners, ...) and any other system can
## find them without knowing what kind of entity it is talking to. Static API, no class_name:
##   const Components = preload("res://addons/glance_commons/core/component_registry.gd")
##   Components.attach(self, _health)                     # usually in _ready / setup
##   var h = Components.get_component(target, SectionedHealthScript)
##
## Core contract: names no feature or entity. Storage is one Dictionary in the owner's meta
## (script resource_path -> component), so it costs nothing on entities that never attach and
## dies with its owner. Lookup is by the component's SCRIPT (a preload const), or by any script
## it extends, so a subclass satisfies a request for its base.

const META: StringName = &"_core_components"


## Attach `component` to `owner` under its own script (and every base script). Re-attaching the
## same script replaces the earlier component. Returns the component for chaining.
static func attach(owner: Object, component: Object) -> Object:
	if owner == null or component == null:
		return component
	var table: Dictionary = owner.get_meta(META, {})
	var s: Script = component.get_script()
	while s != null:
		table[s.resource_path] = component
		s = s.get_base_script()
	owner.set_meta(META, table)
	return component


## Attach `component` under an explicit key, for built-in / non-script components.
static func attach_as(owner: Object, key: StringName, component: Object) -> Object:
	if owner == null:
		return component
	var table: Dictionary = owner.get_meta(META, {})
	table[String(key)] = component
	owner.set_meta(META, table)
	return component


## The component of `type` (a Script) on `owner`, or null.
static func get_component(owner: Object, type: Script) -> Object:
	if owner == null or type == null or not is_instance_valid(owner) or not owner.has_meta(META):
		return null
	var c = owner.get_meta(META).get(type.resource_path)
	return c if c != null and is_instance_valid(c) else null


static func get_keyed(owner: Object, key: StringName) -> Object:
	if owner == null or not is_instance_valid(owner) or not owner.has_meta(META):
		return null
	var c = owner.get_meta(META).get(String(key))
	return c if c != null and is_instance_valid(c) else null


static func has_component(owner: Object, type: Script) -> bool:
	return get_component(owner, type) != null


static func detach(owner: Object, type: Script) -> void:
	if owner == null or not is_instance_valid(owner) or not owner.has_meta(META):
		return
	var table: Dictionary = owner.get_meta(META)
	var c = table.get(type.resource_path)
	if c == null:
		return
	for k in table.keys():
		if table[k] == c:
			table.erase(k)
