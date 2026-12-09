shader_type spatial;
render_mode blend_mul, cull_back, depth_draw_never, unshaded, fog_disabled;
// Age as pixel dither (owner, Dec 8: "pixel dither = aging": old things,
// old terrain, tools and detailing dither; newer things are smooth and
// organic). A material_overlay (scripts/env/age_dither.gd puts it on a
// subtree): it multiplies what is already drawn, so the base look is kept and
// only inked cells darken. Cells are square in world space on the surface's
// dominant plane, so they never slide as the camera moves. `age` 0 inks no
// cell, 1 inks the most; an ordered (Bayer) threshold keeps the pattern even,
// never a carpet of random dots.

uniform float age : hint_range(0.0, 1.0) = 1.0;
uniform float cell = 0.09;               // m per dither cell
uniform float ink = 0.72;                // what an inked cell multiplies the surface by
uniform float max_share = 0.38;          // share of cells inked at age 1
uniform float grime = 0.35;              // extra ink low on a piece (age settles from the ground up)
uniform float grime_height = 1.6;        // m over which that extra ink fades out upward

varying vec3 v_wp;
varying vec3 v_wn;
varying float v_local_y;

void vertex() {
	v_wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_wn = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	v_local_y = VERTEX.y;
}

float bayer4(vec2 c) {
	ivec2 p = ivec2(mod(c, 4.0));
	int i = p.x + p.y * 4;
	int m[16] = int[](0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5);
	return (float(m[i]) + 0.5) / 16.0;
}

void fragment() {
	vec3 an = abs(v_wn);
	vec2 uv = an.y > max(an.x, an.z) ? v_wp.xz : (an.x > an.z ? v_wp.zy : v_wp.xy);
	vec2 c = floor(uv / cell);
	float low = 1.0 - clamp(v_local_y / grime_height, 0.0, 1.0);
	float share = age * (max_share + grime * low);
	float inked = step(bayer4(c), share);
	ALBEDO = vec3(mix(1.0, ink, inked));
}
