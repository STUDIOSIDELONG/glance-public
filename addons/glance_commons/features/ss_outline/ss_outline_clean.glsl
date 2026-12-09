#[compute]
#version 450
// [SS-OUTLINE] Pass 1b: clean the decoded ID image. Always, the speck filter (min_same = needed
// 8-neighbours):
//   - an outlined pixel with too few neighbours of its own OBJECT GROUP is a lone pixel of another
//     object (a strand or tip a pixel wide over something else) and is dropped: it used to get a
//     full outline ring of its own, a freckle. Counted by group, not id: one object's surfaces
//     (the lance's ribs and grooves) are separate ids, and an id count erased whole thin parts.
//   - one with enough of its group around it but too few of its own ID is a SLIVER of its owner: a
//     sub-pixel strip of one part seen through a gap in another part of the same object (the lance
//     handle through the bellows' ribs). It takes the id around it and is flagged (+0.5 on the
//     id): pass 1c never makes a rim toward it and pass 2 draws no self-occlusion line on it, so
//     the gap does not flicker a dot. Silhouettes are by group, so no real outline is touched.
// MSAA fallback only (when the multisample buffers cannot be read directly; ss_outline_id_ms.glsl is
// the normal MSAA path): the colour buffer is
// resolved (samples averaged), so a silhouette pixel's alpha is a blend of the object's code and
// whatever was behind it, and a pixel between two outlined objects is a blend of two codes:
//   - a blend can land on a THIRD object's code -> a wrong id. Such a pixel shares its id with none
//     of its 4 neighbours, so an isolated id is dropped.
//   - a pixel that failed to decode between two decoded ones (opposite sides) is a seam inside the
//     body and takes their id; one that failed next to a decoded one on one side only is an EDGE pixel:
//     it is marked -1 so pass 2 always draws the neighbour's silhouette over it, whatever its depth
//     (the resolved depth there may be the object's own, which used to leave it uncovered: specks).
// With MSAA off nothing is blended and the image passes through untouched.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(r32f, set = 0, binding = 0) uniform restrict readonly image2D id_in;
layout(r32f, set = 0, binding = 1) uniform restrict writeonly image2D id_out;
layout(set = 0, binding = 2, std430) restrict readonly buffer Palette {
	vec4 col[];   // layout in ss_outline_draw.glsl; [7 * id + 2].x = object group
} pal;

layout(push_constant, std430) uniform Params {
	vec2 size;
	float msaa;   // 1 = the ids were decoded from the resolved (blended) colour
	float min_same;   // speck filter: same-group (to stay) / same-id (else sliver) 8-neighbours needed
} pc;

float group_of(float id) {
	return id >= 1.0 ? pal.col[(int(id) - 1) * 8 + 2].x : -1.0;   // < 1: the QA raw-alpha dump
}

float id_at(ivec2 q) {
	ivec2 sz = ivec2(pc.size);
	if (q.x < 0 || q.y < 0 || q.x >= sz.x || q.y >= sz.y) {
		return 0.0;
	}
	return imageLoad(id_in, q).r;
}

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	if (p.x >= int(pc.size.x) || p.y >= int(pc.size.y)) {
		return;
	}
	float id = imageLoad(id_in, p).r;
	float sliver = 0.0;
	if (id > 0.0) {
		float g = group_of(id);
		int same = 0;
		int same_g = 0;
		float other = 0.0;
		for (int dy = -1; dy <= 1; dy++) {
			for (int dx = -1; dx <= 1; dx++) {
				float n = id_at(p + ivec2(dx, dy));
				if ((dx == 0 && dy == 0) || n <= 0.0) {
					continue;
				}
				if (n == id) {
					same++;
					same_g++;
				} else if (group_of(n) == g) {
					same_g++;
					other = n;
				}
			}
		}
		if (float(same_g) < pc.min_same) {
			id = 0.0;
		} else if (float(same) < pc.min_same) {
			id = other;
			sliver = 0.5;
		}
	}
	if (pc.msaa < 0.5) {
		imageStore(id_out, p, vec4(id + sliver, 0.0, 0.0, 0.0));
		return;
	}
	float n0 = id_at(p + ivec2(1, 0));
	float n1 = id_at(p + ivec2(-1, 0));
	float n2 = id_at(p + ivec2(0, 1));
	float n3 = id_at(p + ivec2(0, -1));
	if (id > 0.0 && id != n0 && id != n1 && id != n2 && id != n3) {
		id = 0.0;
	}
	if (id == 0.0) {
		sliver = 0.0;
		// Decoded on two opposite sides: a seam INSIDE the body (two materials of one mesh, or two
		// touching objects): it belongs to them, not to the background, and must not take a line.
		if (n0 > 0.0 && n1 > 0.0) {
			id = n0;
		} else if (n2 > 0.0 && n3 > 0.0) {
			id = n2;
		} else if (n0 > 0.0 || n1 > 0.0 || n2 > 0.0 || n3 > 0.0) {
			id = -1.0;
		}
	}
	imageStore(id_out, p, vec4(id > 0.0 ? id + sliver : id, 0.0, 0.0, 0.0));
}
