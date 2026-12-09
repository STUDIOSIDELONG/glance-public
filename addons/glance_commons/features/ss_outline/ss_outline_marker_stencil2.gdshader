shader_type spatial;
// [SS-OUTLINE] Stencil-only stand-in for an enemy hull: writes the same stencil 2 the hull wrote over
// the body footprint (EnemyXray reads it), at the FRONT of the transparent queue (render priority
// MIN) where the hull's write used to be. White multiply with alpha 1: colour and alpha untouched.
render_mode unshaded, blend_mul, depth_draw_never, cull_back, shadows_disabled, fog_disabled;
stencil_mode write, compare_always, 2;

void vertex() {
	POSITION = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	POSITION.z += POSITION.w * 0.00002;
}

void fragment() {
	ALBEDO = vec3(1.0);
	ALPHA = 1.0;
}
