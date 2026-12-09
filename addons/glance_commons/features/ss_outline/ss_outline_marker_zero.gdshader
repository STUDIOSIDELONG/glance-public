shader_type spatial;
// [SS-OUTLINE] Object-ID marker, step 1 of 2: multiplies the colour buffer's alpha by 0 on this
// object's pixels (white multiply, so RGB is untouched). Whatever the transparent queue left in
// alpha before it is unknown (1 on sky, 2 under the light-presence quad), so step 2 can only write
// an exact code on top of a known 0. Render priority MAX - 1, right before step 2.
render_mode unshaded, blend_mul, depth_draw_never, cull_back, shadows_disabled, fog_disabled;

void vertex() {
	POSITION = PROJECTION_MATRIX * MODELVIEW_MATRIX * vec4(VERTEX, 1.0);
	POSITION.z += POSITION.w * 0.00002;
}

void fragment() {
	ALBEDO = vec3(1.0);
	ALPHA = 0.0;
}
