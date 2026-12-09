#[compute]
#version 450
// [SS-OUTLINE] Pass 1c: self-occlusion RIM mask. A pixel is a rim when it is the NEAR side of a real
// depth discontinuity inside one object: a 4-neighbour of the same object group sits behind it by a
// one-pixel jump bigger than the step the surface's own plane predicts (taken from the pixel on its
// other side). Stored as jump / threshold (>= 1 = rim, 0 = none). Pass 1d then drops short runs.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(r32f, set = 0, binding = 0) uniform restrict readonly image2D id_img;
layout(set = 0, binding = 1) uniform sampler2D depth_tex;
layout(set = 0, binding = 2, std430) restrict readonly buffer Palette {
	vec4 col[];   // layout in ss_outline_draw.glsl; [7 * id + 2].x = object group
} pal;
layout(r32f, set = 0, binding = 3) uniform restrict writeonly image2D rim_img;

layout(push_constant, std430) uniform Params {
	vec2 size;
	float proj_a;
	float proj_b;
	float self_step;        // metres: one-pixel jump (beyond the plane) that makes a rim
	float self_step_per_m;  // ... plus this per metre of depth
	float pad0;
	float pad1;
} pc;

float lin_z(ivec2 q) {
	float d = texelFetch(depth_tex, q, 0).r;
	return pc.proj_b / (d + pc.proj_a);
}

float group_of(float id) {
	return id > 0.0 ? pal.col[(int(id) - 1) * 8 + 2].x : -1.0;
}

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	ivec2 sz = ivec2(pc.size);
	if (p.x >= sz.x || p.y >= sz.y) {
		return;
	}
	float idp = imageLoad(id_img, p).r;
	float rim = 0.0;
	if (idp > 0.0 && p.x > 0 && p.y > 0 && p.x < sz.x - 1 && p.y < sz.y - 1) {
		float gp = group_of(idp);
		float zp = lin_z(p);
		float thr = pc.self_step + pc.self_step_per_m * zp;
		for (int k = 0; k < 4; k++) {
			ivec2 o = k == 0 ? ivec2(1, 0) : (k == 1 ? ivec2(-1, 0) : (k == 2 ? ivec2(0, 1) : ivec2(0, -1)));
			float idn = imageLoad(id_img, p + o).r;
			// A sliver (pass 1b, +0.5 on the id) is a sub-pixel gap, not a far side: no rim toward it.
			if (idn <= 0.0 || fract(idn) > 0.25 || group_of(idn) != gp) {
				continue;
			}
			// The plane's step toward n, from the pixel on p's other side (when it is the same object).
			float plane = 0.0;
			if (floor(imageLoad(id_img, p - o).r) == floor(idp)) {
				plane = zp - lin_z(p - o);
			}
			float jump = (lin_z(p + o) - zp) - max(plane, 0.0);
			rim = max(rim, jump / thr);
		}
	}
	imageStore(rim_img, p, vec4(rim >= 1.0 ? rim : 0.0, 0.0, 0.0, 0.0));
}
