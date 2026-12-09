#[compute]
#version 450
// [SS-OUTLINE] Pass 1: decode the object-ID the marker pass multiplied into the colour buffer's
// alpha (see ss_outline_marker.gdshader) into a separate R32F image, so pass 2 can read
// neighbour IDs while it rewrites the colour buffer in place. 0 = no outlined object / MSAA-mixed.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(rgba16f, set = 0, binding = 0) uniform restrict readonly image2D color_img;
layout(r32f, set = 0, binding = 1) uniform restrict writeonly image2D id_img;

layout(push_constant, std430) uniform Params {
	vec2 size;
	float root0;       // root of id 0's code (codes are root^2, see ss_outline_effect.gd)
	float root_step;   // root spacing between ids
	float code_tol;    // accept within this fraction of the local bucket width
	float id_count;
	float raw;    // QA only: 1 = store the raw alpha instead of the decoded ID
	float pad1;
} pc;

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	if (p.x >= int(pc.size.x) || p.y >= int(pc.size.y)) {
		return;
	}
	float a = imageLoad(color_img, p).a;
	if (pc.raw > 0.5) {
		imageStore(id_img, p, vec4(a, 0.0, 0.0, 0.0));
		return;
	}
	// A code can land twice on one pixel (two coplanar surfaces of one mesh both add it), so a
	// value in the doubled range is read as 2 x code. Codes span [0.14, 0.25) so the two ranges
	// never overlap.
	float id = 0.0;
	for (int n = 1; n <= 2; n++) {
		float v = a / float(n);
		float k = floor((sqrt(max(v, 0.0)) - pc.root0) / pc.root_step + 0.5);
		if (k >= 0.0 && k < pc.id_count) {
			float r = pc.root0 + k * pc.root_step;
			// Bucket width here: d(r^2) = 2 r dr.
			if (abs(v - r * r) <= pc.code_tol * 2.0 * r * pc.root_step) {
				id = k + 1.0;
				break;
			}
		}
	}
	imageStore(id_img, p, vec4(id, 0.0, 0.0, 0.0));
}
