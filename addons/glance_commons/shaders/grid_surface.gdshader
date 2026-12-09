shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_toon, specular_toon;

// [STYLE-EXP] GRID SURFACE — the bark depth kit, ported to the AUTHORED grid
// masks. Dev console: `griddepth`. Plan: docs/surface_depth_plan.md
//
// NOT proctex. `proc_surface.gdshader` GENERATES its albedo and replaces the
// look; this keeps `textures/tex_grid/*.png` exactly as authored and only adds
// the lighting layers the masks never had. The two are independent toggles over
// the same 42-odd hub materials, and only one should be on at a time.
//
// WHY THIS IS NOT bark_surface.gdshader. Bark has real authored UVs — U wraps the
// ring, V runs the limb — so that shader recovers a tangent frame from
// dFdx/dFdy of UV. The hub's grid materials are TRIPLANAR (`uv1_triplanar`,
// `uv1_scale`, several `uv1_world_triplanar`), so UV1 carries nothing usable.
// Everything here is therefore driven from world/object POSITION, and the
// relief normal is central-differenced in world space and written straight to
// NORMAL — no tangent array, which is also what proc_surface does and for the
// same reason: CSG cannot be relied on to carry one.
//
// THE MASK IS A HEIGHT FIELD, but only just. Measured value spread across the
// nine masks:
//     grid_brick  167-206  sd 10.5   23.6% below mid   <- real mortar network
//     grid_plank  200-235  sd  7.6   13.0%
//     grid_dark   209-230  sd  3.8   11.4%
//     grid_dirt   199-228  sd  2.5    0.5%             <- flat noise, no structure
// Brick is the one mask carrying genuine structure; the flattest are close to
// noise and a gradient of them puts relief where nothing is. So the converter
// pushes a per-mask `h_lo`/`h_hi` window measured from the actual image and
// stretches the height into it — without that, a 15%-contrast mask produces a
// 15%-strength normal and the whole thing is invisible.

// --- projection ------------------------------------------------------------
uniform sampler2D mask_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 tint : source_color = vec4(1.0);
uniform vec3 uv_scale = vec3(1.0);
uniform bool world_space = false;   // mirrors uv1_world_triplanar

// --- height ----------------------------------------------------------------
// The mask's own value window, measured per mask by the converter. Values below
// h_lo read as full recess, above h_hi as full plate.
uniform float h_lo = 0.62;
uniform float h_hi = 0.82;
// Mask resolution, so the sampling baseline can be expressed in TEXELS.
//
// This was `step_m` in world metres, converted with uv_scale to ~0.005 UV — but
// one texel of a 64px mask is 1/64 = 0.0156 UV, so every gradient was measured
// across a THIRD of a texel. The central difference barely moved, and the cavity
// (which took its local mean from the same taps) had mean ~= centre, so the
// high-pass cancelled itself and mortar received no occlusion whatsoever. That,
// not a lack of structure in the mask, is why brick read flat. Measuring in
// texels is the only baseline that means anything for a bitmap.
uniform float mask_px = 64.0;
// Cavity radius in texels. Wider than the gradient on purpose: mortar is 1-2
// texels across, so a mean taken at +-1 texel still contains the mortar and
// cancels it. It has to reach onto the brick faces either side to see a recess.
// 5.0, not 2.5. The mortar groove is ~3 texels wide, so a ring at 2.5 texels is
// still INSIDE the groove for every mortar pixel — the mean equals the centre,
// the high-pass cancels, and the cavity measured 1.1 against a 2.05 noise floor.
// The ring has to clear the groove and land on the brick faces either side.
uniform float cavity_texels : hint_range(1.0, 12.0) = 5.0;

// --- cues ------------------------------------------------------------------
uniform float relief : hint_range(0.0, 8.0) = 1.0;
// How dark the bottom of a recess may go in ambient. Never 0 — see the cavity
// block for what happened when it effectively was.
const float AO_FLOOR = 0.62;
uniform float ao_amount : hint_range(0.0, 2.0) = 1.0;
uniform float bevel_amount : hint_range(0.0, 4.0) = 1.0;
uniform float bevel_dir = 2.10;
uniform float graze_max : hint_range(1.0, 8.0) = 2.0;
uniform float relief_fade_start = 18.0;
uniform float relief_fade_end = 40.0;

// --- lighting --------------------------------------------------------------
// Toon BAND WIDTH, not gloss — see bark_surface.gdshader. 1.0 is the flattest
// possible ramp and is what these materials ship with.
// 0.85, not 0.6. Tightening the toon band made brick read SHINY and hard next
// to the bark and grass; these materials ship at roughness 1.0 and the painterly
// register is the target, so only ease off it slightly.
uniform float rough : hint_range(0.0, 1.0) = 0.85;
// Near-zero. A specular lobe on architecture is what read as "too shiny"; the
// grid materials ship with none. Left as a knob rather than removed.
uniform float spec : hint_range(0.0, 1.0) = 0.02;
uniform float metallic_amt : hint_range(0.0, 1.0) = 0.0;
uniform int debug_view = 0;

varying vec3 w_pos;
varying vec3 w_nrm;
varying vec3 proj_pos;


void vertex() {
	w_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	w_nrm = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	proj_pos = (world_space ? w_pos : VERTEX) * uv_scale;
}


// DOMINANT AXIS, single tap. The hub authors `uv1_triplanar_sharpness = 150`,
// which is not a blend at all — pow(abs(n), 150) is a one-hot selector, and it
// is the documented underflow trap (all three weights round to zero and the
// surface goes black). Picking the axis outright expresses the same intent and
// costs one lookup instead of three.
vec2 proj_uv(vec3 p, vec3 n, out vec3 ax_t, out vec3 ax_b) {
	vec3 a = abs(n);
	if (a.z >= a.x && a.z >= a.y) {
		ax_t = vec3(1.0, 0.0, 0.0);
		ax_b = vec3(0.0, 1.0, 0.0);
		return p.xy;
	}
	if (a.y >= a.x) {
		ax_t = vec3(1.0, 0.0, 0.0);
		ax_b = vec3(0.0, 0.0, 1.0);
		return p.xz;
	}
	ax_t = vec3(0.0, 0.0, 1.0);
	ax_b = vec3(0.0, 1.0, 0.0);
	return p.zy;
}


float height_at(vec2 uv) {
	float v = texture(mask_tex, uv).r;
	return clamp((v - h_lo) / max(h_hi - h_lo, 0.001), 0.0, 1.0);
}


void fragment() {
	vec3 ax_t;
	vec3 ax_b;
	vec2 uv = proj_uv(proj_pos, w_nrm, ax_t, ax_b);

	vec3 c = tint.rgb * texture(mask_tex, uv).rgb;
	ROUGHNESS = rough;
	SPECULAR = spec;
	METALLIC = metallic_amt;

	float fade = 1.0 - clamp((length(w_pos - CAMERA_POSITION_WORLD) - relief_fade_start)
			/ max(relief_fade_end - relief_fade_start, 0.001), 0.0, 1.0);

	if ((relief > 0.0 || bevel_amount > 0.0 || ao_amount > 0.0) && fade > 0.001) {
		// Baseline floored at the pixel footprint, same lesson as bark: a fixed
		// step smaller than the footprint makes both taps land in one
		// mip-averaged texel, the gradient collapses to zero, and the cue
		// vanishes exactly where the surface is most raking.
		vec2 fp = abs(dFdx(uv)) + abs(dFdy(uv));
		float tx = 1.0 / max(mask_px, 1.0);
		// One texel, or the pixel footprint if that is coarser — below the
		// footprint both taps land in the same mip-averaged texel and the
		// gradient collapses (the lesson from bark).
		float su = max(tx, fp.x);
		float sv = max(tx, fp.y);
		float hc = height_at(uv);
		float hxp = height_at(uv + vec2(su, 0.0));
		float hxn = height_at(uv - vec2(su, 0.0));
		float hyp = height_at(uv + vec2(0.0, sv));
		float hyn = height_at(uv - vec2(0.0, sv));
		vec2 g = vec2(hxp - hxn, hyp - hyn) * 0.5;

		// CAVITY as a HIGH-PASS against the local mean of the taps we already
		// have — NOT the raw height.
		//
		// This shipped as `AO = mix(1.0, hc, ao_amount)` and that was a bad bug:
		// the height is STRETCHED to fill 0-1 (see h_lo/h_hi), so roughly half
		// of every surface sits near 0, which is full occlusion. With
		// AO_LIGHT_AFFECT = 0 the scene's ambient is most of its light, so the
		// result was every shadowed area going pitch black. Only what sits below
		// its NEIGHBOURS should darken, and it needs a floor.
		// Local mean from a WIDER ring than the gradient taps — see cavity_texels.
		float cr_u = max(tx * cavity_texels, fp.x);
		float cr_v = max(tx * cavity_texels, fp.y);
		float mean = (height_at(uv + vec2(cr_u, 0.0)) + height_at(uv - vec2(cr_u, 0.0))
				+ height_at(uv + vec2(0.0, cr_v)) + height_at(uv - vec2(0.0, cr_v))) * 0.25;
		float cav = clamp(1.0 + (hc - mean) * 3.0, AO_FLOOR, 1.0);
		AO = mix(1.0, cav, clamp(ao_amount, 0.0, 1.0));
		AO_LIGHT_AFFECT = 0.0;

		// PAINTED BEVEL, added to albedo. Non-physical and independent of the
		// scene lights on purpose: it is the drawn highlight/shadow pair a pixel
		// artist puts on a recess, and unlike a normal it survives shadow, flat
		// ambient and minification. On this geometry it is also the cue that
		// holds up at a grazing wall, where the relief cannot.
		if (bevel_amount > 0.0) {
			vec2 ld = vec2(cos(bevel_dir), sin(bevel_dir));
			c += clamp(-dot(g, ld) * bevel_amount * 1.2, -0.30, 0.30);
		}

		if (relief > 0.0) {
			vec3 vdir = normalize(CAMERA_POSITION_WORLD - w_pos);
			float ndv = clamp(abs(dot(w_nrm, vdir)), 0.08, 1.0);
			float graze = mix(1.0, min(1.0 / ndv, graze_max), smoothstep(0.65, 0.15, ndv));
			vec3 nw = normalize(w_nrm - (ax_t * g.x + ax_b * g.y) * relief * fade * graze * 6.0);
			NORMAL = normalize((VIEW_MATRIX * vec4(nw, 0.0)).xyz);
			if (debug_view == 1) {
				c = vec3(length(nw - w_nrm) * 3.0, ndv, hc);
			}
		}
	}
	ALBEDO = c;
}
