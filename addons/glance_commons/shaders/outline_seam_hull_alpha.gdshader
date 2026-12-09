shader_type spatial;
// [OUTLINE-SEAMS] alpha variant, for a carrier whose StandardMaterial was transparent.
render_mode unshaded, cull_front, blend_mix, depth_draw_never, shadows_disabled;
stencil_mode write, write_depth_fail, compare_always, 2;
#include "res://addons/glance_commons/shaders/outline_seam_hull.gdshaderinc"

void fragment() {
	ALBEDO = outline_color.rgb;
	ALPHA = outline_color.a;
}
