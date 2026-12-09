shader_type spatial;
// [SS-OUTLINE] Object-ID marker, step 2 of 2: adds this object's code into the colour buffer's alpha,
// which step 1 (ss_outline_marker_zero) just set to 0 on the same pixels. Black additive, so RGB is
// untouched. Godot's add blend accumulates alpha as ALPHA * ALPHA, hence the sqrt.
// Last in the transparent queue (SsOutline sets render priority MAX): the game's full-screen
// transparent quads (aerial, light presence, film grain) rewrite alpha, so the code must land after
// them. A small depth nudge toward the camera so it never loses the depth tie with its own surface.
render_mode unshaded, blend_add, depth_draw_never, cull_back, shadows_disabled, fog_disabled;

uniform float code = 1.0;
// QA only: tints RGB so a capture shows where markers draw.
uniform vec4 ss_outline_marker_debug = vec4(0.0);

void vertex() {
	POSITION = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	POSITION.z += POSITION.w * 0.00002;
}

void fragment() {
	ALBEDO = ss_outline_marker_debug.rgb * ss_outline_marker_debug.a;
	ALPHA = sqrt(code);
}
