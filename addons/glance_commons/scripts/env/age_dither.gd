extends Node3D
## Age as pixel dither (owner, Dec 8: pixel dither reads as age; old things
## dither, new restorations stay smooth; placed with intent, never blanket).
## Puts one shared overlay (shaders/age_dither.gdshader) on every
## GeometryInstance3D under this node, or under its parent with `on_parent`
## (drop it as a child of an instanced model), that has none, once at ready,
## when that subtree (GLB instances, sweeps) is already built. Any entity gets
## it by adding this node and setting `age`; nothing else changes. Visual
## only: no gameplay, no network state.

const _SHADER := preload("res://addons/glance_commons/shaders/age_dither.gdshader")

@export_range(0.0, 1.0) var age := 1.0
@export var on_parent := false

static var _mats := {}


func _ready() -> void:
	var key := snappedf(age, 0.05)
	var mat: ShaderMaterial = _mats.get(key)
	if mat == null:
		mat = ShaderMaterial.new()
		mat.shader = _SHADER
		mat.set_shader_parameter(&"age", key)
		_mats[key] = mat
	var root: Node = get_parent() if on_parent else self
	for n in root.find_children("*", "GeometryInstance3D", true, false):
		var g := n as GeometryInstance3D
		if g.material_overlay == null:
			g.material_overlay = mat
