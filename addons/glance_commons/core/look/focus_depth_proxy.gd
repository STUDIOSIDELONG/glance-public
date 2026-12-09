extends RefCounted
## [LENS-FOCUS-DEPTH 2026-12-08] Gives the SOLID parts of see-through presentation pieces (an enemy's
## bars) their own depth while the camera lens blurs, so depth of field keeps them as sharp as the
## enemy they belong to. Solid parts only: a translucent piece (the bars' smoke and cloud balls) must
## not write depth, or the background seen through it takes the piece's distance and stays sharp
## (owner 2026-12-08: "you can see the grass through the fog totally clearly").
##
## WHY (Godot 4.7 source): depth of field runs in _render_buffers_post_process, after the transparent
## pass, and reads the depth buffer (renderer_scene_render_rd.cpp; with MSAA the depth is resolved after
## the transparent pass, render_forward_clustered.cpp). A transparent that writes no depth takes the
## depth of whatever is BEHIND it, so the far blur smeared the bars as background.
##
## HOW: a registered material gets a proxy next pass while the lens is live: the same shader (same
## vertex, same discards, same uniform values at registration) with depth writes on, its colour made
## invisible (ALPHA 0, so the blend leaves colour and the colour-alpha the screen-space outline reads
## untouched), and discarded wherever the piece is less opaque than its registration's cut. It draws last in the transparent
## queue, so it hides nothing that draws after it. Its depth test stays ON: with the test off Vulkan
## writes no depth at all (scene_shader_forward_clustered.cpp), and where the player stands in front of
## a bar the pixel keeps the player's depth (and the player's near blur).
## Inactive = no next pass anywhere: the frame is identical to before and costs nothing.
##
## Any material can opt in with register(mat); DofDirector calls set_active. Local presentation only.
## A piece whose uniforms move every frame (the box icons: glyph, fade, half mode) registers `live`:
## sync_live() copies its uniforms onto the proxy each tick while the lens is on, so the depth shape
## follows the glyph. Registering again is a lookup, so a per-frame caller costs nothing new.

const FOCUS_DEPTH_PROXY_ENABLED: bool = true   # status=needs-testing owner=camera; false = no proxies
## Default cut: the proxy writes depth only where the piece is at least this opaque, so only its solid
## body counts. register() can pass its own; the cut is a uniform, so one proxy shader serves all.
const ALPHA_CUT: float = 0.5
const PROXY_PRIORITY: int = Material.RENDER_PRIORITY_MAX

static var _proxy_shaders: Dictionary = {}   # source Shader -> proxy Shader (null = not convertible)
## source instance id -> [WeakRef(source ShaderMaterial), proxy ShaderMaterial, live, uniform names]
static var _entries: Dictionary = {}
static var _active: bool = false


static func register(src: ShaderMaterial, alpha_cut: float = ALPHA_CUT, live: bool = false) -> void:
	if not FOCUS_DEPTH_PROXY_ENABLED or src == null or src.shader == null:
		return
	var id: int = src.get_instance_id()
	var old: Variant = _entries.get(id)
	if old != null and (old[0] as WeakRef).get_ref() == src:
		return
	var ps: Shader = _proxy_shader_for(src.shader)
	if ps == null:
		return
	var proxy := ShaderMaterial.new()
	proxy.shader = ps
	proxy.render_priority = PROXY_PRIORITY
	var names: Array[StringName] = []
	for u: Dictionary in src.shader.get_shader_uniform_list():
		names.append(StringName(u["name"]))
	_copy(src, proxy, names)
	proxy.set_shader_parameter(&"fdp_alpha_cut", alpha_cut)
	_entries[id] = [weakref(src), proxy, live, names]
	if _active:
		_attach(src, proxy)


## Live pieces: their proxies take the source's current uniforms. DofDirector calls it each tick
## while the lens is on.
static func sync_live() -> void:
	if not _active:
		return
	for e: Array in _entries.values():
		if not e[2]:
			continue
		var src: ShaderMaterial = (e[0] as WeakRef).get_ref() as ShaderMaterial
		if src != null:
			_copy(src, e[1], e[3])


static func _copy(src: ShaderMaterial, proxy: ShaderMaterial, names: Array[StringName]) -> void:
	for n: StringName in names:
		var v: Variant = src.get_shader_parameter(n)
		if v != null:
			proxy.set_shader_parameter(n, v)


static func set_active(on: bool) -> void:
	if on == _active:
		return
	_active = on
	for id: int in _entries.keys():
		var e: Array = _entries[id]
		var src: ShaderMaterial = (e[0] as WeakRef).get_ref() as ShaderMaterial
		if src == null:
			_entries.erase(id)   # the piece is gone: drop its proxy
			continue
		if on:
			if e[2]:
				_copy(src, e[1], e[3])
			_attach(src, e[1])
		elif src.next_pass == e[1]:
			src.next_pass = null


static func is_active() -> bool:
	return _active


static func _attach(src: ShaderMaterial, proxy: ShaderMaterial) -> void:
	# A material that already chains its own next pass keeps it; that piece simply goes without.
	if src.next_pass == null:
		src.next_pass = proxy


## The source shader with every depth_* render mode replaced by depth_draw_always and the colour
## zeroed at the end of fragment(). Refused (null, with a warning) when that cannot be done safely:
## no fragment() that writes ALPHA, an early return (it would skip the zeroing and draw the colour
## twice), or a blend mode where ALPHA 0 still changes the colour (mul, premul_alpha).
static func _proxy_shader_for(sh: Shader) -> Shader:
	if _proxy_shaders.has(sh):
		return _proxy_shaders[sh]
	var out: Shader = null
	var code: String = sh.code
	var re := RegEx.new()
	re.compile("render_mode([^;]*);")
	var m: RegExMatch = re.search(code)
	if m != null:
		var toks: PackedStringArray = []
		var blocked: bool = false
		for t: String in m.get_string(1).split(","):
			t = t.strip_edges()
			if t == "blend_mul" or t == "blend_premul_alpha":
				blocked = true
			if t == "" or t.begins_with("depth_"):
				continue
			toks.append(t)
		toks.append("depth_draw_always")
		code = code.substr(0, m.get_start()) + "render_mode " + ", ".join(toks) + ";" + code.substr(m.get_end())
		var fi: int = code.find("void fragment()")
		var close: int = _body_end(code, fi) if fi >= 0 else -1
		if not blocked and close > 0:
			var body: String = code.substr(fi, close - fi)
			if body.contains("ALPHA") and not body.contains("return"):
				code = code.substr(0, close) + "\n\tif (ALPHA < fdp_alpha_cut) { discard; }\n\tALPHA = 0.0;\n" \
						+ code.substr(close)
				code = code.substr(0, fi) + "uniform float fdp_alpha_cut = %.3f;\n" % ALPHA_CUT + code.substr(fi)
				out = Shader.new()
				out.code = code
	if out == null:
		push_warning("[LENS-FOCUS-DEPTH] no depth proxy for %s: its fragment cannot be made invisible safely" % sh.resource_path)
	_proxy_shaders[sh] = out
	return out


## Index of the closing brace of the block opened after `from`, skipping comments.
static func _body_end(code: String, from: int) -> int:
	var depth: int = 0
	var i: int = code.find("{", from)
	if i < 0:
		return -1
	var n: int = code.length()
	while i < n:
		var c: String = code[i]
		if c == "/" and i + 1 < n and code[i + 1] == "/":
			var e: int = code.find("\n", i)
			i = n if e < 0 else e
			continue
		if c == "/" and i + 1 < n and code[i + 1] == "*":
			var e2: int = code.find("*/", i + 2)
			i = n if e2 < 0 else e2 + 2
			continue
		if c == "{":
			depth += 1
		elif c == "}":
			depth -= 1
			if depth == 0:
				return i
		i += 1
	return -1
