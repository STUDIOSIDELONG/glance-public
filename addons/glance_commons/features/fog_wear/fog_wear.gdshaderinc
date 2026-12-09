// [FOG-WEAR 2026-12-09] Route wear for any fog shader (core/world/fog_wear.gd fills these; bind_material()).
// Include it, then multiply the fog's density or opacity by
//     1.0 - fog_wear_clarity(fog_wear_at(world_pos)) * <how much a worn route thins this fog>
// fog_wear_at reads the 3D window around the camera (fog you are inside); fog_wear_top_at reads the top-down view
// (fog seen from above: each column's most-worn cell). Both are 0 outside what they cover, so unworn or
// out-of-window fog is untouched.

uniform sampler3D wear_volume : filter_linear, repeat_disable;
uniform vec3 wear_origin = vec3(0.0);
uniform vec3 wear_size = vec3(1.0);
uniform sampler2D wear_top : filter_linear, repeat_disable;
uniform vec2 wear_top_min = vec2(0.0);
uniform vec2 wear_top_size = vec2(1.0);
uniform float wear_lo = 0.12;
uniform float wear_hi = 0.65;

// Wear -> how clear the fog reads (0..1). The low knee hides a single pass; the high one is a well-worn route.
float fog_wear_clarity(float w) {
	return smoothstep(wear_lo, wear_hi, w);
}

float fog_wear_at(vec3 p) {
	vec3 q = (p - wear_origin) / wear_size;
	if (any(lessThan(q, vec3(0.0))) || any(greaterThan(q, vec3(1.0)))) {
		return 0.0;
	}
	// The window's slices run along world y: texture (u, v, w) = world (x, z, y).
	return texture(wear_volume, q.xzy).r;
}

float fog_wear_top_at(vec2 xz) {
	vec2 q = (xz - wear_top_min) / wear_top_size;
	if (any(lessThan(q, vec2(0.0))) || any(greaterThan(q, vec2(1.0)))) {
		return 0.0;
	}
	return texture(wear_top, q).r;
}
