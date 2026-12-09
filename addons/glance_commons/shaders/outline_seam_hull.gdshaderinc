// [OUTLINE-SEAMS 2026-11-26] Shared body of the enemy inverted-hull outline that grows along the
// WELDED normal baked into CUSTOM1 by EnemyShieldBrackets.skin_anchor_mesh ([SHIELD-SEAMS]), so
// split hard-edge / UV-seam vertices move together and the hull stays closed. CUSTOM1.w = 0 or a
// mesh without the bake falls back to NORMAL. Colour and grow are synced every tick from the
// StandardMaterial carrier EnemyHitFeedback (and every other writer) still drives.
uniform vec4 outline_color : source_color = vec4(0.05, 0.05, 0.05, 1.0);
uniform float grow = 0.02;

vec3 outline_seam_normal(vec3 n, vec3 t, vec3 b, vec4 c1) {
	if (c1.w > 0.5) {
		vec3 sn = c1.x * t + c1.y * b + c1.z * n;
		if (dot(sn, sn) > 0.000001) { return normalize(sn); }
	}
	return n;
}

void vertex() {
	VERTEX += outline_seam_normal(NORMAL, TANGENT, BINORMAL, CUSTOM1) * grow;
}
