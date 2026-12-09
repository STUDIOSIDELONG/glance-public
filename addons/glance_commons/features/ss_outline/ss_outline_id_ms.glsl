#[compute]
#version 450
// [SS-OUTLINE] Pass 1, MSAA version: decode the object ID from SAMPLE 0 of the multisample colour
// buffer, and copy sample 0's depth beside it. The resolved buffers average the samples, which
// blends ID codes (and depths) at every edge and seam, so edges the pass finds there are fake. One
// sample per pixel is exactly what the AA-off image holds, so the outline is the AA-off outline; it
// is then drawn over the MSAA-smoothed resolved colour.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(set = 0, binding = 0) uniform sampler2DMS color_ms;
layout(set = 0, binding = 1) uniform sampler2DMS depth_ms;
layout(r32f, set = 0, binding = 2) uniform restrict writeonly image2D id_img;
layout(r32f, set = 0, binding = 3) uniform restrict writeonly image2D depth_img;

layout(push_constant, std430) uniform Params {
	vec2 size;
	float root0;       // root of id 0's code (codes are root^2, see ss_outline_effect.gd)
	float root_step;   // root spacing between ids
	float code_tol;    // accept within this fraction of the local bucket width
	float id_count;
	float pad0;
	float pad1;
} pc;

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	if (p.x >= int(pc.size.x) || p.y >= int(pc.size.y)) {
		return;
	}
	float a = texelFetch(color_ms, p, 0).a;
	// Same decode as ss_outline_id.glsl (a code can land twice on one pixel: 2 x code).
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
	imageStore(depth_img, p, vec4(texelFetch(depth_ms, p, 0).r, 0.0, 0.0, 0.0));
}
