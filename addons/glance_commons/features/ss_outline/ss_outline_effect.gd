@tool
extends CompositorEffect
## [SS-OUTLINE] Screen-space outline pass. Runs after the transparent pass (the ID markers are
## transparent-queue draws), reads the ID code from colour alpha, then draws fixed-pixel outlines
## from ID + linear depth + view normals with coverage AA. Palette (per-ID colours, width
## multipliers, the lock band) comes from SsOutline (ss_outline.gd), which reads the live hull
## materials every frame so every gameplay tint writer keeps working unchanged.

const ID_SHADER := preload("res://addons/glance_commons/features/ss_outline/ss_outline_id.glsl")
const DRAW_SHADER := preload("res://addons/glance_commons/features/ss_outline/ss_outline_draw.glsl")
const CLEAN_SHADER := preload("res://addons/glance_commons/features/ss_outline/ss_outline_clean.glsl")
const ID_MS_SHADER := preload("res://addons/glance_commons/features/ss_outline/ss_outline_id_ms.glsl")
const RIM_SHADER := preload("res://addons/glance_commons/features/ss_outline/ss_outline_edge.glsl")
const RIM_FILTER_SHADER := preload("res://addons/glance_commons/features/ss_outline/ss_outline_rim_filter.glsl")

const MAX_IDS: int = 256
## Floats per ID in the palette buffer (8 vec4, layout in ss_outline_draw.glsl); SsOutline.STRIDE.
const PAL_FLOATS_PER_ID: int = 32
## ID codes. The marker adds ALPHA*ALPHA (Godot's add blend), so it writes sqrt(code), and that
## sqrt is rounded to fp16 before the blend: codes linear in alpha landed up to half a bucket off
## (measured: a whole surface with no ID, a character's chest). So the ROOTS are the
## code: every other fp16 value from CODE_ROOT0 up (exact in fp16, so nothing rounds before the
## blend), code = root^2 in [0.14, 0.25); twice a code (two coplanar faces of one surface) sits in
## [0.28, 0.5), clear of single codes. The decode accepts CODE_TOL of the local bucket width:
## measured on the dam frame, real codes land within 0.2 of a bucket and sums / blends of two
## different codes from 0.3 out, so the window sits in that gap.
const CODE_ROOT0: float = 0.375
const CODE_ROOT_STEP: float = 1.0 / 2048.0
const CODE_TOL: float = 0.25
## Widths are authored at this render height and scale with the real one, so a line is the same
## fraction of the screen at any resolution / render scale.
const REF_HEIGHT: float = 1080.0

var width_sil_px: float = 2.0
## Largest per-ID width multiplier in the palette (lock band, lock-range, sludge), so pass 2 searches
## far enough for the widest line on screen and no further. Set by SsOutline each frame.
var width_mult_max: float = 1.0
var width_crease_px: float = 0.0
var crease_deg: float = 60.0
var edge_threshold: float = 0.3
## Depth gap (metres, grows with distance) behind an edge before the surface there takes the band.
var edge_gap: float = 0.005
## Self-occlusion: the one-pixel depth jump (plus per metre of depth), beyond the surface's own
## plane, that makes a rim; the inner line fades in up to twice that.
var self_step: float = 0.006
var self_step_per_m: float = 0.002
## A rim pixel draws an inner line only with at least this many rim pixels in its 5x5 window
## (itself included): lines pass, 1-3 pixel freckles on curved / ribbed / grazing geometry do not.
var rim_min_run: float = 4.0
## Speck filter (pass 1b), in 8-neighbours: an outlined pixel with fewer than this many of its own
## object group around it is a lone pixel of another object and is dropped (it drew a freckle ring);
## one with its group around it but fewer of its own id is a sliver of its owner (a part seen through
## a sub-pixel gap in another) and draws no inner line. Group-based, so thin multi-surface parts
## (the lance's ribs) keep their outline.
var speck_min_same: float = 2.0
## Debug view: 1 = ID image, 2 = raw colour alpha, 4 = depth, 5 = line sources over a dimmed frame
## (red = silhouette, green = self-occlusion inner line, blue = crease).
var debug_view: int = 0
## QA only: path to dump the raw post-transparent alpha (R32F, little endian) on the next frame.
var dump_alpha_path: String = ""

## [LENS-FOCUS-LINES 2026-12-08] While the camera lens blurs (DofDirector sets this), every drawn line
## also writes its object's depth into the depth buffer, so depth of field gives an outline its
## object's focus instead of the background's (owner 2026-12-08: "I don't see a purpose in blurring
## the enemy's outline"). Colour is untouched. Depth of field is the only reader of the depth buffer
## after this pass (renderer_scene_render_rd.cpp _render_buffers_post_process), so nothing else moves.
## Compute cannot write a depth attachment, hence a raster pass: one fullscreen triangle, depth test
## ALWAYS, gl_FragDepth from the draw pass's line-depth image, discard where no line.
## Off = the pass is skipped and the draw pass writes nothing extra.
const LINE_DEPTH_ENABLED: bool = true   # status=needs-testing owner=camera
static var line_depth_on: bool = false
## Embedded, not an imported .glsl: compiled on the render thread at init, so no editor import gates it.
const LINE_DEPTH_VS := """#version 450
void main() {
	vec2 v = vec2((gl_VertexIndex << 1) & 2, gl_VertexIndex & 2);
	gl_Position = vec4(v * 2.0 - 1.0, 0.0, 1.0);
}
"""
const LINE_DEPTH_FS := """#version 450
layout(set = 0, binding = 0) uniform sampler2D line_depth_tex;
void main() {
	float d = texelFetch(line_depth_tex, ivec2(gl_FragCoord.xy), 0).r;
	if (d <= 0.0) {
		discard;
	}
	gl_FragDepth = d;
}
"""

var _rd: RenderingDevice
var _id_shader: RID
var _id_pipe: RID
var _draw_shader: RID
var _draw_pipe: RID
var _clean_shader: RID
var _clean_pipe: RID
var _id_raw_tex: RID
var _id_ms_shader: RID
var _id_ms_pipe: RID
var _depth0_tex: RID
var _rim_shader: RID
var _rim_pipe: RID
var _rim_filter_shader: RID
var _rim_filter_pipe: RID
var _rim_raw_tex: RID
var _rim_tex: RID
var _line_depth_tex: RID
var _line_shader: RID
var _line_pipe: RID
var _line_fmt: int = RenderingDevice.INVALID_FORMAT_ID
var _line_fb: RID
var _line_fb_depth: RID
## False once the depth buffer could not be bound as an attachment (MSAA's resolved depth, say):
## lines then keep the background's blur, as before. Render thread only.
var _line_ok: bool = true
## False once the multisample buffers could not be bound (then MSAA falls back to the resolved
## buffers + the cleanup pass). Render thread only.
var _ms_ok: bool = true
var _sampler: RID
var _pal_buf: RID
var _id_tex: RID
var _id_size := Vector2i.ZERO
var _mutex := Mutex.new()
var _pal_pending: PackedByteArray = PackedByteArray()


static func code_for(id: int) -> float:
	var r: float = CODE_ROOT0 + float(id) * CODE_ROOT_STEP
	return r * r


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	needs_normal_roughness = true
	access_resolved_color = true
	access_resolved_depth = true
	_rd = RenderingServer.get_rendering_device()
	RenderingServer.call_on_render_thread(_init_rd)


## Main thread: queue the palette (SsOutline.STRIDE floats per ID, layout in ss_outline_draw.glsl).
func set_palette_floats(f: PackedFloat32Array) -> void:
	var b := f.to_byte_array()
	_mutex.lock()
	_pal_pending = b
	_mutex.unlock()


func _init_rd() -> void:
	if _rd == null:
		return
	_id_shader = _rd.shader_create_from_spirv((ID_SHADER as RDShaderFile).get_spirv())
	_id_pipe = _rd.compute_pipeline_create(_id_shader)
	_draw_shader = _rd.shader_create_from_spirv((DRAW_SHADER as RDShaderFile).get_spirv())
	_draw_pipe = _rd.compute_pipeline_create(_draw_shader)
	_clean_shader = _rd.shader_create_from_spirv((CLEAN_SHADER as RDShaderFile).get_spirv())
	_clean_pipe = _rd.compute_pipeline_create(_clean_shader)
	_id_ms_shader = _rd.shader_create_from_spirv((ID_MS_SHADER as RDShaderFile).get_spirv())
	_id_ms_pipe = _rd.compute_pipeline_create(_id_ms_shader)
	_ms_ok = _id_ms_pipe.is_valid()
	_rim_shader = _rd.shader_create_from_spirv((RIM_SHADER as RDShaderFile).get_spirv())
	_rim_pipe = _rd.compute_pipeline_create(_rim_shader)
	_rim_filter_shader = _rd.shader_create_from_spirv((RIM_FILTER_SHADER as RDShaderFile).get_spirv())
	_rim_filter_pipe = _rd.compute_pipeline_create(_rim_filter_shader)
	_init_line_depth()
	var ss := RDSamplerState.new()
	ss.min_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	ss.mag_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	_sampler = _rd.sampler_create(ss)
	var zero := PackedByteArray()
	zero.resize(MAX_IDS * PAL_FLOATS_PER_ID * 4)
	_pal_buf = _rd.storage_buffer_create(zero.size(), zero)


func _init_line_depth() -> void:
	if not LINE_DEPTH_ENABLED:
		_line_ok = false
		return
	var src := RDShaderSource.new()
	src.source_vertex = LINE_DEPTH_VS
	src.source_fragment = LINE_DEPTH_FS
	var spirv: RDShaderSPIRV = _rd.shader_compile_spirv_from_source(src)
	if spirv == null or spirv.compile_error_vertex != "" or spirv.compile_error_fragment != "":
		push_warning("SsOutline: line-depth shader did not compile; outlines keep the background's blur")
		_line_ok = false
		return
	_line_shader = _rd.shader_create_from_spirv(spirv)
	_line_ok = _line_shader.is_valid()


## The line-depth framebuffer on this view's depth buffer, and its pipeline for that format.
func _line_target(depth: RID) -> RID:
	if _line_fb.is_valid() and _line_fb_depth == depth and _rd.framebuffer_is_valid(_line_fb):
		return _line_fb
	if _line_fb.is_valid() and _rd.framebuffer_is_valid(_line_fb):
		_rd.free_rid(_line_fb)
	_line_fb = _rd.framebuffer_create([depth])
	_line_fb_depth = depth
	if not _line_fb.is_valid():
		_line_ok = false
		push_warning("SsOutline: the depth buffer cannot take the line-depth pass; outlines keep the background's blur")
		return RID()
	var fmt: int = _rd.framebuffer_get_format(_line_fb)
	if fmt != _line_fmt:
		if _line_pipe.is_valid():
			_rd.free_rid(_line_pipe)
		var ds := RDPipelineDepthStencilState.new()
		ds.enable_depth_test = true   # Vulkan writes no depth with the test off
		ds.enable_depth_write = true
		ds.depth_compare_operator = RenderingDevice.COMPARE_OP_ALWAYS
		_line_pipe = _rd.render_pipeline_create(_line_shader, fmt, RenderingDevice.INVALID_FORMAT_ID,
				RenderingDevice.RENDER_PRIMITIVE_TRIANGLES, RDPipelineRasterizationState.new(),
				RDPipelineMultisampleState.new(), ds, RDPipelineColorBlendState.new())
		_line_fmt = fmt
		if not _line_pipe.is_valid():
			_line_ok = false
			push_warning("SsOutline: line-depth pipeline failed; outlines keep the background's blur")
			return RID()
	return _line_fb


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _rd != null:
		var rids := [_id_tex, _id_raw_tex, _depth0_tex, _pal_buf, _sampler, _draw_shader, _id_shader, _clean_shader, _id_ms_shader,
				_rim_raw_tex, _rim_tex, _rim_shader, _rim_filter_shader, _line_depth_tex, _line_pipe, _line_shader]
		var rd := _rd
		RenderingServer.call_on_render_thread(func() -> void:
			for r in rids:
				if (r as RID).is_valid():
					rd.free_rid(r))


func _ensure_id_tex(size: Vector2i) -> void:
	if _id_tex.is_valid() and _id_size == size:
		return
	if _id_tex.is_valid():
		_rd.free_rid(_id_tex)
	if _id_raw_tex.is_valid():
		_rd.free_rid(_id_raw_tex)
	if _depth0_tex.is_valid():
		_rd.free_rid(_depth0_tex)
	for t in [_rim_raw_tex, _rim_tex, _line_depth_tex]:
		if (t as RID).is_valid():
			_rd.free_rid(t)
	var tf := RDTextureFormat.new()
	tf.format = RenderingDevice.DATA_FORMAT_R32_SFLOAT
	tf.width = size.x
	tf.height = size.y
	tf.usage_bits = RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	_id_tex = _rd.texture_create(tf, RDTextureView.new())
	_id_raw_tex = _rd.texture_create(tf, RDTextureView.new())
	_depth0_tex = _rd.texture_create(tf, RDTextureView.new())
	_rim_raw_tex = _rd.texture_create(tf, RDTextureView.new())
	_rim_tex = _rd.texture_create(tf, RDTextureView.new())
	# Cleared once: the draw pass rewrites every pixel while lines write depth, but an editor that has
	# not reimported the draw shader yet never writes it, and garbage would become depth.
	tf.usage_bits |= RenderingDevice.TEXTURE_USAGE_CAN_COPY_TO_BIT
	_line_depth_tex = _rd.texture_create(tf, RDTextureView.new())
	_rd.texture_clear(_line_depth_tex, Color(0, 0, 0, 0), 0, 1, 0, 1)
	_id_size = size


func _image_uniform(binding: int, tex: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
	u.binding = binding
	u.add_id(tex)
	return u


func _sampler_uniform(binding: int, tex: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
	u.binding = binding
	u.add_id(_sampler)
	u.add_id(tex)
	return u


func _render_callback(callback_type: int, render_data: RenderData) -> void:
	if _rd == null or callback_type != effect_callback_type or not _draw_pipe.is_valid() or not _clean_pipe.is_valid() \
			or not _rim_pipe.is_valid() or not _rim_filter_pipe.is_valid():
		return
	var rsb := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	if rsb == null:
		return
	var size: Vector2i = rsb.get_internal_size()
	if size.x == 0 or size.y == 0:
		return
	_mutex.lock()
	var pal := _pal_pending
	_pal_pending = PackedByteArray()
	_mutex.unlock()
	if not pal.is_empty():
		_rd.buffer_update(_pal_buf, 0, pal.size(), pal)
	_ensure_id_tex(size)
	var scene_data: RenderSceneData = render_data.get_render_scene_data()
	var proj: Projection = scene_data.get_cam_projection()
	var proj_a: float = proj.z.z
	var proj_b: float = proj.w.z
	var px_scale: float = float(size.y) / REF_HEIGHT
	var gx: int = (size.x + 7) / 8
	var gy: int = (size.y + 7) / 8
	var normal_tex: RID = rsb.get_texture("forward_clustered", "normal_roughness")
	# MSAA: the resolved buffers average the samples, blending ID codes and depths at every edge and
	# seam (fake edges everywhere, more with more samples). IDs and depth come from SAMPLE 0 of the
	# multisample buffers instead, so the outline matches AA off; it is drawn over the resolved colour.
	# If those cannot be bound, the resolved buffers + the cleanup pass stand in.
	var msaa_on: bool = rsb.get_msaa_3d() != RenderingServer.VIEWPORT_MSAA_DISABLED
	var lines_depth: bool = line_depth_on and _line_ok and debug_view == 0
	for view in rsb.get_view_count():
		var color: RID = rsb.get_color_layer(view)
		var depth: RID = rsb.get_depth_layer(view)
		var use_ms: bool = false
		var set_ms := RID()
		if msaa_on and _ms_ok:
			var color_ms: RID = rsb.get_color_layer(view, true)
			var depth_ms: RID = rsb.get_depth_layer(view, true)
			if color_ms.is_valid() and depth_ms.is_valid():
				set_ms = UniformSetCacheRD.get_cache(_id_ms_shader, 0, [_sampler_uniform(0, color_ms), _sampler_uniform(1, depth_ms),
						_image_uniform(2, _id_raw_tex), _image_uniform(3, _depth0_tex)])
			if set_ms.is_valid():
				use_ms = true
			else:
				_ms_ok = false
				push_warning("SsOutline: multisample buffers could not be bound; MSAA uses the resolved fallback")
		if use_ms:
			depth = _depth0_tex
		var pc1 := PackedFloat32Array([size.x, size.y, CODE_ROOT0, CODE_ROOT_STEP, CODE_TOL, MAX_IDS, 1.0 if dump_alpha_path != "" else 0.0, 0.0]).to_byte_array()
		var set1: RID = UniformSetCacheRD.get_cache(_id_shader, 0, [_image_uniform(0, color), _image_uniform(1, _id_raw_tex)])
		# The cleanup pass always runs (speck filter); its MSAA blending repair only on the fallback.
		var pc1b := PackedFloat32Array([size.x, size.y, 1.0 if msaa_on and not use_ms else 0.0, speck_min_same]).to_byte_array()
		var pcl := RDUniform.new()
		pcl.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		pcl.binding = 2
		pcl.add_id(_pal_buf)
		var set1b: RID = UniformSetCacheRD.get_cache(_clean_shader, 0, [_image_uniform(0, _id_raw_tex), _image_uniform(1, _id_tex), pcl])
		var pc2 := PackedFloat32Array([size.x, size.y, width_sil_px * px_scale, width_crease_px * px_scale,
				proj_a, proj_b, edge_threshold, cos(deg_to_rad(crease_deg)), float(debug_view), edge_gap, self_step, self_step_per_m,
				width_mult_max, 1.0 if lines_depth else 0.0, 0.0, 0.0]).to_byte_array()
		var pu := RDUniform.new()
		pu.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		pu.binding = 4
		pu.add_id(_pal_buf)
		var set2: RID = UniformSetCacheRD.get_cache(_draw_shader, 0, [_image_uniform(0, color), _image_uniform(1, _id_tex),
				_sampler_uniform(2, depth), _sampler_uniform(3, normal_tex), pu, _image_uniform(5, _rim_tex),
				_image_uniform(6, _line_depth_tex)])
		var pr := RDUniform.new()
		pr.uniform_type = RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
		pr.binding = 2
		pr.add_id(_pal_buf)
		var set_rim: RID = UniformSetCacheRD.get_cache(_rim_shader, 0, [_image_uniform(0, _id_tex), _sampler_uniform(1, depth),
				pr, _image_uniform(3, _rim_raw_tex)])
		var pc_rim := PackedFloat32Array([size.x, size.y, proj_a, proj_b, self_step, self_step_per_m, 0.0, 0.0]).to_byte_array()
		var set_rf: RID = UniformSetCacheRD.get_cache(_rim_filter_shader, 0, [_image_uniform(0, _rim_raw_tex), _image_uniform(1, _rim_tex)])
		var pc_rf := PackedFloat32Array([size.x, size.y, rim_min_run, 0.0]).to_byte_array()
		var cl := _rd.compute_list_begin()
		if use_ms:
			_rd.compute_list_bind_compute_pipeline(cl, _id_ms_pipe)
			_rd.compute_list_bind_uniform_set(cl, set_ms, 0)
		else:
			_rd.compute_list_bind_compute_pipeline(cl, _id_pipe)
			_rd.compute_list_bind_uniform_set(cl, set1, 0)
		_rd.compute_list_set_push_constant(cl, pc1, pc1.size())
		_rd.compute_list_dispatch(cl, gx, gy, 1)
		_rd.compute_list_add_barrier(cl)
		_rd.compute_list_bind_compute_pipeline(cl, _clean_pipe)
		_rd.compute_list_bind_uniform_set(cl, set1b, 0)
		_rd.compute_list_set_push_constant(cl, pc1b, pc1b.size())
		_rd.compute_list_dispatch(cl, gx, gy, 1)
		_rd.compute_list_add_barrier(cl)
		_rd.compute_list_bind_compute_pipeline(cl, _rim_pipe)
		_rd.compute_list_bind_uniform_set(cl, set_rim, 0)
		_rd.compute_list_set_push_constant(cl, pc_rim, pc_rim.size())
		_rd.compute_list_dispatch(cl, gx, gy, 1)
		_rd.compute_list_add_barrier(cl)
		_rd.compute_list_bind_compute_pipeline(cl, _rim_filter_pipe)
		_rd.compute_list_bind_uniform_set(cl, set_rf, 0)
		_rd.compute_list_set_push_constant(cl, pc_rf, pc_rf.size())
		_rd.compute_list_dispatch(cl, gx, gy, 1)
		_rd.compute_list_add_barrier(cl)
		_rd.compute_list_bind_compute_pipeline(cl, _draw_pipe)
		_rd.compute_list_bind_uniform_set(cl, set2, 0)
		_rd.compute_list_set_push_constant(cl, pc2, pc2.size())
		_rd.compute_list_dispatch(cl, gx, gy, 1)
		_rd.compute_list_end()
		if lines_depth:
			# The resolved depth (the one depth of field reads), not the MSAA sample-0 copy.
			var fb: RID = _line_target(rsb.get_depth_layer(view))
			if fb.is_valid():
				var set_ld: RID = UniformSetCacheRD.get_cache(_line_shader, 0, [_sampler_uniform(0, _line_depth_tex)])
				var dl: int = _rd.draw_list_begin(fb)
				_rd.draw_list_bind_render_pipeline(dl, _line_pipe)
				_rd.draw_list_bind_uniform_set(dl, set_ld, 0)
				_rd.draw_list_draw(dl, false, 1, 3)
				_rd.draw_list_end()
	if dump_alpha_path != "":
		var data: PackedByteArray = _rd.texture_get_data(_id_tex, 0)
		var f := FileAccess.open(dump_alpha_path, FileAccess.WRITE)
		if f:
			f.store_32(size.x)
			f.store_32(size.y)
			f.store_buffer(data)
			f.close()
		print("SSFX dumped ", dump_alpha_path, " ", data.size())
		dump_alpha_path = ""
