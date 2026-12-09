shader_type spatial;
// [OUTLINE-SEAMS] opaque variant (the StandardMaterial outlines were opaque). Writes stencil 2 like
// the keylines EnemyXray switches over, so the through-wall band still starts outside it.
render_mode unshaded, cull_front, shadows_disabled;
stencil_mode write, write_depth_fail, compare_always, 2;
#include "res://addons/glance_commons/shaders/outline_seam_hull.gdshaderinc"

void fragment() {
	ALBEDO = outline_color.rgb;
}
