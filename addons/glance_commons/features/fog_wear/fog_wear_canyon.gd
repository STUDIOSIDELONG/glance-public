## [FOG-WEAR 2026-12-09] Hooks the route-wear grid (core/world/fog_wear.gd) into the canyon's under fog
## (features/canyon/canyon_fog.gd) without editing it. A child of the CanyonFog node while `test fogwear` is on.
##
## From above: the fog sheet's shader gets a wear-aware copy, built at runtime from the live sheet shader's own code
## (so other edits to that shader carry over), whose opacity thins over each column's most-worn cell.
## Down in the under: the volume's FogMaterial is swapped for fog_wear_volume.gdshader, which is the same fog thinned
## along worn routes around the camera. CanyonFog keeps writing its blend into its own FogMaterial; this copies the
## density across each frame (times VOLUME_BOOST).
##
## Why the boost: in the under, distance is hidden mostly by the Environment's depth fog, which is one global
## number and can't be thinned in one place. The volume is the only local fog there, and at its tuned dose a
## cleared route in it barely shows. A thicker volume makes worn routes read as lanes through the murk. The real
## fix is the fog foundation (one local density field owning most of the obscuring), tracked in the fog revision
## plan; this boost stands in until then and goes away with the toggle.
##
## Removing the node puts both original shaders/materials back exactly.
extends Node

const NODE_NAME := "FogWearCanyon"
const _VOLUME_SHADER := preload("res://addons/glance_commons/features/fog_wear/fog_wear_volume.gdshader")
const _INCLUDE := "#include \"res://addons/glance_commons/features/fog_wear/fog_wear.gdshaderinc\"\nuniform float wear_sheet_thin = 0.85;\n"

## How much a fully worn route thins the fog sheet seen from above (1 = a clean hole).
const SHEET_THIN := 0.85
## How much a fully worn route clears the under's fog volume.
const VOLUME_THIN := 0.85
## Under-fog volume density multiplier while the toggle is on (see the header for why).
const VOLUME_BOOST := 2.5

var _fog: Node = null
var _field = null   # core/world/fog_wear.gd (untyped: its methods are script members)
var _sheet_mat: ShaderMaterial = null
var _sheet_shader_orig: Shader = null
var _volume: FogVolume = null
var _volume_mat_orig: Material = null
var _volume_mat: ShaderMaterial = null
var _last_density := -1.0


func setup(fog: Node, field) -> void:
	_fog = fog
	_field = field


func _ready() -> void:
	# The fog builds its volume on its first frame; wait for it.
	await get_tree().process_frame
	await get_tree().process_frame
	if not is_instance_valid(_fog) or not is_instance_valid(_field):
		return
	# The top view covers the fog's own footprint (its volume box), read from CanyonFog's constants.
	var consts: Dictionary = _fog.get_script().get_script_constant_map()
	if consts.has("VFOG_BOX_MIN") and consts.has("VFOG_BOX_MAX"):
		var lo: Vector3 = consts["VFOG_BOX_MIN"]
		var hi: Vector3 = consts["VFOG_BOX_MAX"]
		_field.set_top_bounds(Vector2(lo.x, lo.z), Vector2(hi.x, hi.z))
	_hook_sheet()
	_hook_volume()


func _exit_tree() -> void:
	if _sheet_mat != null and _sheet_shader_orig != null:
		_swap_shader(_sheet_mat, _sheet_shader_orig)
	if is_instance_valid(_volume) and _volume_mat_orig != null:
		_volume.material = _volume_mat_orig
	if is_instance_valid(_field):
		if _sheet_mat != null:
			_field.unbind_material(_sheet_mat)
		if _volume_mat != null:
			_field.unbind_material(_volume_mat)


func _process(_delta: float) -> void:
	if _volume_mat == null or not (_volume_mat_orig is FogMaterial):
		return
	var d: float = (_volume_mat_orig as FogMaterial).density * VOLUME_BOOST
	if d != _last_density:
		_last_density = d
		_volume_mat.set_shader_parameter("density", d)


func _hook_sheet() -> void:
	_sheet_mat = _fog.get("_sheet_mat") as ShaderMaterial
	if _sheet_mat == null or _sheet_mat.shader == null:
		_sheet_mat = null
		return
	var code := _sheet_mat.shader.code
	# Two anchors in canyon_fog_sheet.gdshader: after the varying (uniforms go in), and its final opacity line.
	# If the sheet shader is rewritten and they move, skip the sheet rather than guess.
	if code.find("varying vec3 wpos;") < 0 or code.find("ALPHA = a;") < 0:
		push_warning("[fog_wear] canyon fog sheet shader changed shape; its route wear is off")
		_sheet_mat = null
		return
	code = code.replace("varying vec3 wpos;", "varying vec3 wpos;\n" + _INCLUDE)
	code = code.replace("ALPHA = a;", "ALPHA = a * (1.0 - fog_wear_clarity(fog_wear_top_at(wpos.xz)) * wear_sheet_thin);")
	var sh := Shader.new()
	sh.code = code
	_sheet_shader_orig = _sheet_mat.shader
	_swap_shader(_sheet_mat, sh)
	_sheet_mat.set_shader_parameter("wear_sheet_thin", SHEET_THIN)
	_field.bind_material(_sheet_mat)


func _hook_volume() -> void:
	_volume = _fog.get("_vfog_volume") as FogVolume
	if _volume == null:
		return
	_volume_mat_orig = _volume.material
	var fm := _volume_mat_orig as FogMaterial
	_volume_mat = ShaderMaterial.new()
	_volume_mat.shader = _VOLUME_SHADER
	if fm != null:
		_volume_mat.set_shader_parameter("albedo", fm.albedo)
		_volume_mat.set_shader_parameter("height_falloff", fm.height_falloff)
		_volume_mat.set_shader_parameter("edge_fade", fm.edge_fade)
	_volume_mat.set_shader_parameter("wear_volume_thin", VOLUME_THIN)
	_field.bind_material(_volume_mat)
	_volume.material = _volume_mat


## Swap a material's shader keeping every parameter CanyonFog already set (colours, fade).
static func _swap_shader(mat: ShaderMaterial, sh: Shader) -> void:
	var keep := {}
	for u in mat.shader.get_shader_uniform_list():
		keep[u["name"]] = mat.get_shader_parameter(u["name"])
	mat.shader = sh
	for k in keep:
		if keep[k] != null:
			mat.set_shader_parameter(k, keep[k])
