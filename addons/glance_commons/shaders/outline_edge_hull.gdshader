shader_type spatial;
// [OUTLINE-EDGE 2026-11-26] Inverted-hull enemy outline that splits the SILHOUETTE edge from the
// INNER crease lines. A plain hull draws both with one colour; here each hull fragment compares its
// own depth against the opaque scene depth behind it:
//   - scene far behind (background / ground beyond edge_threshold) = outer silhouette -> edge_color
//     (the colour EnemyHitFeedback drives: engaged / blocked / flash states);
//   - the body's own surface just behind (within edge_threshold) = an inner line -> inner_color
//     (the resting dark outline).
// Reading the depth texture puts this hull in the transparent queue (blend_mix). Cost: one depth
// sample per hull fragment, nothing per vertex beyond the grow. It also writes stencil 2 like the
// StandardMaterial keylines EnemyXray switches over, so the through-wall band still starts outside it.
render_mode unshaded, cull_front, depth_draw_never, blend_mix, shadows_disabled;
stencil_mode write, write_depth_fail, compare_always, 2;

uniform sampler2D depth_tex : hint_depth_texture, filter_nearest;
uniform vec4 edge_color : source_color = vec4(0.16, 0.12, 0.10, 1.0);
uniform vec4 inner_color : source_color = vec4(0.16, 0.12, 0.10, 1.0);
uniform float grow = 0.02;             // model units, same as the StandardMaterial hull's grow_amount
uniform float edge_threshold = 0.3;    // metres of empty space behind = silhouette
// [LOCK-RANGE-OUTLINE] true = draw the silhouette band only (inner crease fragments discarded), so a
// second, thicker pass can widen the outer outline without widening the crease lines.
uniform bool silhouette_only = false;

void vertex() {
	// [OUTLINE-SEAMS] grow along the welded normal (CUSTOM1, baked by EnemyShieldBrackets) so the
	// hull stays closed at hard edges / UV seams; NORMAL when the mesh carries no bake.
	vec3 ext = NORMAL;
	if (CUSTOM1.w > 0.5) {
		vec3 sn = CUSTOM1.x * TANGENT + CUSTOM1.y * BINORMAL + CUSTOM1.z * NORMAL;
		if (dot(sn, sn) > 0.000001) { ext = normalize(sn); }
	}
	VERTEX += ext * grow;
}

void fragment() {
	float d = texture(depth_tex, SCREEN_UV).r;
	vec4 view = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, d, 1.0);
	float scene_z = -view.z / view.w;
	float frag_z = -VERTEX.z;
	float silhouette = step(edge_threshold, scene_z - frag_z);
	if (silhouette_only && silhouette < 0.5) discard;
	vec4 c = mix(inner_color, edge_color, silhouette);
	ALBEDO = c.rgb;
	ALPHA = c.a;
}
