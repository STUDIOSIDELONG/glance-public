shader_type spatial;
// The flowing sludge river's surface (sludge_river.gd): the canyon sludge's
// palette and toon lighting (sludge.gdshader), its mottling streaked along
// the flow and scrolled downstream at each section's speed. Two copies of the
// pattern run half a cycle apart and cross-fade, so a section that runs
// faster than its neighbour never stretches the pattern (flow-map blending).
// UV.x: metres across from the middle; UV.y: metres along the course;
// COLOR.r: speed / 8 m/s; COLOR.g: 0.5 at the waterline.
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_toon, specular_schlick_ggx;

uniform vec4 albedo : source_color = vec4(0.26, 0.145, 0.095, 1.0);
uniform vec4 splotch_hi : source_color = vec4(0.40, 0.225, 0.16, 1.0);
uniform vec4 fresnel_color : source_color = vec4(0.92, 0.50, 0.53, 1.0);
uniform vec4 emission_tint : source_color = vec4(0.19, 0.105, 0.077, 1.0);
uniform float emission_strength : hint_range(0.0, 0.3) = 0.10;
uniform float fresnel_strength : hint_range(0.0, 1.0) = 0.52;
uniform float fresnel_power : hint_range(1.0, 8.0) = 5.0;
uniform float specular_amount : hint_range(0.0, 1.0) = 0.17;
uniform float metallic : hint_range(0.0, 1.0) = 0.59;
uniform float roughness : hint_range(0.0, 1.0) = 0.37;
// Streaks: metres per pattern cell across and along (longer along = drawn
// out by the current), the posterized value swing, the normal tilt.
uniform vec2 streak_scale = vec2(5.0, 16.0);
uniform int streak_bands : hint_range(2, 6) = 4;
uniform float streak_strength : hint_range(0.0, 0.8) = 0.35;
uniform float ripple_strength : hint_range(0.0, 2.0) = 0.6;
// Seconds per flow cycle (each copy of the pattern slides one cycle's
// worth, then fades out while the other takes over).
uniform float cycle = 3.0;
// Rapids: the pattern whitens toward splotch_hi with speed.
uniform float rapid_froth : hint_range(0.0, 1.0) = 0.45;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 ip = floor(p);
	vec2 fp = fract(p);
	fp = fp * fp * (3.0 - 2.0 * fp);
	float a = hash21(ip);
	float b = hash21(ip + vec2(1.0, 0.0));
	float c = hash21(ip + vec2(0.0, 1.0));
	float d = hash21(ip + vec2(1.0, 1.0));
	return mix(mix(a, b, fp.x), mix(c, d, fp.x), fp.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float amp = 0.5;
	for (int i = 0; i < 4; i++) {
		v += amp * vnoise(p);
		p *= 2.07;
		amp *= 0.5;
	}
	return v;
}

float field(vec2 uv) {
	vec2 q = uv / streak_scale;
	vec2 warp = vec2(fbm(q * 0.7 + vec2(11.3, 47.9)), fbm(q * 0.7 + vec2(83.1, 5.7))) - 0.5;
	return fbm(q + warp * 1.6);
}

void fragment() {
	float speed = COLOR.r * 8.0;
	float p0 = fract(TIME / cycle);
	float p1 = fract(TIME / cycle + 0.5);
	float w = abs(1.0 - 2.0 * p0);           // weight of the second copy
	float slide = speed * cycle;
	vec2 uv0 = vec2(UV.x, UV.y - slide * p0);
	vec2 uv1 = vec2(UV.x, UV.y - slide * p1 + 37.0);
	float f = mix(field(uv0), field(uv1), w);
	// Slope of the pattern for the ripples (across, along).
	vec2 e = vec2(0.6, 0.0);
	float fx = mix(field(uv0 + e.xy), field(uv1 + e.xy), w) - f;
	float fz = mix(field(uv0 + e.yx), field(uv1 + e.yx), w) - f;
	float b = float(streak_bands);
	float fp = floor(f * b) / max(b - 1.0, 1.0);
	float froth = rapid_froth * smoothstep(0.8, 3.0, speed);
	vec3 col = mix(albedo.rgb, splotch_hi.rgb, clamp((fp - 0.35) * streak_strength * 2.0 + froth * fp, 0.0, 1.0));
	vec3 n = normalize(NORMAL + (TANGENT * fx + BINORMAL * fz) * ripple_strength * 4.0);
	float fres = pow(1.0 - clamp(dot(n, VIEW), 0.0, 1.0), fresnel_power);
	col = mix(col, fresnel_color.rgb, fres * fresnel_strength);
	ALBEDO = col;
	METALLIC = metallic;
	ROUGHNESS = roughness;
	SPECULAR = specular_amount;
	NORMAL = n;
	EMISSION = emission_tint.rgb * emission_strength;
}
