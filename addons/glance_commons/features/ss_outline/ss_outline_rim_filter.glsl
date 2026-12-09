#[compute]
#version 450
// [SS-OUTLINE] Pass 1d: keep a rim pixel (pass 1c) only when it is part of a RUN: at least min_run rim
// pixels in its 5x5 window, itself included. A real inner edge (a hood brim, an arm over the torso,
// the lens ring) is a line and passes; the 1-3 pixel freckles that curved, ribbed or grazing
// geometry throws up for a frame or two have nothing around them and are dropped.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(r32f, set = 0, binding = 0) uniform restrict readonly image2D rim_in;
layout(r32f, set = 0, binding = 1) uniform restrict writeonly image2D rim_out;

layout(push_constant, std430) uniform Params {
	vec2 size;
	float min_run;
	float pad;
} pc;

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	ivec2 sz = ivec2(pc.size);
	if (p.x >= sz.x || p.y >= sz.y) {
		return;
	}
	float v = imageLoad(rim_in, p).r;
	if (v > 0.0) {
		int n = 0;
		for (int dy = -2; dy <= 2; dy++) {
			for (int dx = -2; dx <= 2; dx++) {
				ivec2 q = clamp(p + ivec2(dx, dy), ivec2(0), sz - 1);
				if (imageLoad(rim_in, q).r > 0.0) {
					n++;
				}
			}
		}
		if (float(n) < pc.min_run) {
			v = 0.0;
		}
	}
	imageStore(rim_out, p, vec4(v, 0.0, 0.0, 0.0));
}
