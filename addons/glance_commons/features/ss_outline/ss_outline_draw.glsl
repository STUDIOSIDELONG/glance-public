#[compute]
#version 450
// [SS-OUTLINE] Pass 2: draw outlines from the ID image (pass 1), linear depth and view normals.
//
// A pixel takes a line from a nearby outlined pixel q (within the line width, in render pixels) when
//   - q is another object (or p is background) and q is not behind p  -> silhouette, or
//   - q is the same object but a clear depth step nearer             -> self-occlusion line, or
//   - q is the same object, similar depth, normals split (crease on)   -> crease.
// This is the inverted hull's rule set moved to screen space: the hull band sits OUTSIDE the
// silhouette, on whatever is behind it, and on the far side of self-occluding parts.
// Width is fixed in pixels, and coverage is computed from the pixel's distance to the edge, so the
// band's outer side is a ~1 px ramp instead of a stair step even with MSAA off.
// Per-object extras from the palette: a silhouette width multiplier (lock-range highlight), a
// width multiplier for every line (sludge / fatigue), and an outer BAND (the lock-on swirl) drawn
// under the line from the line's edge out to its own width, silhouette only, on what lies behind.
layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;

layout(rgba16f, set = 0, binding = 0) uniform restrict image2D color_img;
layout(r32f, set = 0, binding = 1) uniform restrict readonly image2D id_img;
layout(set = 0, binding = 2) uniform sampler2D depth_tex;
layout(set = 0, binding = 3) uniform sampler2D normal_tex;
// Self-occlusion rims that survived the run filter (passes 1c / 1d): jump / threshold, 0 = none.
layout(r32f, set = 0, binding = 5) uniform restrict readonly image2D rim_img;
// [LENS-FOCUS-LINES] The raw depth of the object each drawn line belongs to (0 = no line), so the
// line-depth pass can give the line its object's focus. Written only while pc.line_depth is on.
layout(r32f, set = 0, binding = 6) uniform restrict writeonly image2D line_depth_img;
layout(set = 0, binding = 4, std430) restrict readonly buffer Palette {
	// 8 vec4 per id (SsOutline.STRIDE):
	// [0] silhouette colour, [1] inner / crease colour (linear, a = opacity)
	// [2] x object group: surfaces of one object share it, so the seam between two of its materials
	//       is not a silhouette (the hull never drew one there); y silhouette width mult; z width mult
	//       for every line; w band width mult (0 = no band), all x w_sil
	// [3] band colour A, [4] band colour B (linear, a = opacity)
	// [5] xy band swirl centre (0..1 of the screen), z swirl phase (0..1), w bands per turn
	// [6] x silhouette-only (1 = the object draws no self-occlusion, crease or inner-colour line:
	//       landmark outlines, ss_landmark_outline.gd); [SPLIT-OUTLINE] y the split's screen x (0..1),
	//       z which side takes colour B (+1 right of it, -1 left, 0 = no split), w the blend half-width (0..1 of the screen)
	// [7] [SPLIT-OUTLINE] colour B (linear, a = opacity): one side of the object's lines, blended across the split
	vec4 col[];
} pal;

layout(push_constant, std430) uniform Params {
	vec2 size;
	float w_sil;        // silhouette width, render pixels
	float w_crease;     // crease width, render pixels (0 = creases off)
	float proj_a;       // projection z.z: view distance = proj_b / (depth + proj_a)
	float proj_b;       // projection w.z
	float edge_thr;     // metres of gap behind = silhouette colour, less = inner colour (edge hull rule)
	float crease_cos;   // normals closer than this cosine are one surface
	float debug;        // 1 = ID image, 2 = raw colour alpha, 4 = depth, 5 = line sources
	                    // (red = silhouette, green = self-occlusion inner line, blue = crease)
	float edge_gap;    // metres (per metre of depth, +1): p must sit this far behind q to take its band
	float self_step;    // metres: p must sit this far behind a rim pixel q to take q's inner line
	float self_step_per_m;  // ... plus this per metre of depth
	float mult_max;     // largest width multiplier in the palette: bounds the neighbour search
	float line_depth;  // 1 = write line_depth_img (the lens is blurring)
	float pad1;
	float pad2;
} pc;

vec4 P(int id, int k) {
	return pal.col[id * 8 + k];
}

// Landmark outlines: the object draws its outer silhouette only.
bool sil_only(int id) {
	return P(id, 6).x > 0.5;
}

float lin_z(ivec2 q) {
	// Straight from the render projection (reverse-Z, [0,1]): clip.z = A * z + B, clip.w = -z.
	float d = texelFetch(depth_tex, q, 0).r;
	return pc.proj_b / (d + pc.proj_a);
}

vec3 view_normal(ivec2 q) {
	return normalize(texelFetch(normal_tex, q, 0).xyz * 2.0 - 1.0);
}

void main() {
	ivec2 p = ivec2(gl_GlobalInvocationID.xy);
	ivec2 sz = ivec2(pc.size);
	if (p.x >= sz.x || p.y >= sz.y) {
		return;
	}
	vec4 c = imageLoad(color_img, p);
	float idp = imageLoad(id_img, p).r;
	// -1 = an MSAA-blended edge pixel (pass 1b): no object's group, always takes a touching silhouette.
	// id + 0.5 = a sliver of its owner (pass 1b): int() drops the flag wherever the id is read.
	float gp = idp > 0.0 ? P(int(idp) - 1, 2).x : (idp < 0.0 ? -1.0 : 0.0);
	if (pc.debug > 3.5 && pc.debug < 4.5) {
		// QA: linear depth. Red = metres / 10, green = fract(metres), blue = raw depth x 20.
		float d = texelFetch(depth_tex, p, 0).r;
		float zl = lin_z(p);
		imageStore(color_img, p, vec4(zl / 10.0, fract(zl), d * 20.0, 1.0));
		return;
	}
	if (pc.debug > 2.5 && pc.debug < 3.5) {
		// QA: which alpha transfer the marker blend produced. Codes sit in [0.125, 0.5).
		float a = c.a;
		vec3 o = vec3(0.0);
		o.r = (a >= 0.125 && a < 0.5) ? 1.0 : 0.0;
		o.g = (sqrt(max(a, 0.0)) >= 0.125 && sqrt(max(a, 0.0)) < 0.5) ? 1.0 : 0.0;
		o.b = (a > 0.999) ? 1.0 : 0.0;
		imageStore(color_img, p, vec4(o, 1.0));
		return;
	}
	if (pc.debug > 1.5 && pc.debug < 2.5) {
		imageStore(color_img, p, vec4(vec3(c.a), 1.0));
		return;
	}
	if (pc.debug > 0.5 && pc.debug < 1.5) {
		float h = fract(gp * 0.6180339 + idp * 0.013);
		imageStore(color_img, p, idp > 0.0 ? vec4(h, fract(h * 3.7), fract(h * 7.3), 1.0) : vec4(0.0, 0.0, 0.0, 1.0));
		return;
	}
	float zp = lin_z(p);
	bool need_n = pc.w_crease > 0.0 && idp > 0.0;
	vec3 np = need_n ? view_normal(p) : vec3(0.0);

	float wmax = max(pc.w_sil * pc.mult_max, pc.w_crease);
	int r = int(ceil(wmax + 0.5));
	float best = 0.0;
	float best_z = 1e30;
	vec4 best_col = vec4(0.0);
	float band = 0.0;
	float band_z = 1e30;
	int band_id = -1;
	float best_src = 0.0;
	for (int dy = -r; dy <= r; dy++) {
		for (int dx = -r; dx <= r; dx++) {
			if (dx == 0 && dy == 0) {
				continue;
			}
			ivec2 q = p + ivec2(dx, dy);
			if (q.x < 0 || q.y < 0 || q.x >= sz.x || q.y >= sz.y) {
				continue;
			}
			float dist = length(vec2(dx, dy));
			// Distance from p's centre to the cell boundary on q's side.
			float b = dist - 0.5;
			if (b >= wmax + 0.5) {
				continue;
			}
			float idq = imageLoad(id_img, q).r;
			if (idq <= 0.0) {
				continue;
			}
			float zq = lin_z(q);
			float w = 0.0;
			float strength = 1.0;
			float src = 1.0;
			bool inner = false;
			vec4 mq = P(int(idq) - 1, 2);
			float gq = mq.x;
			// The silhouette-only flag is read last in each test below, so outlines that never reach
			// it (most pixels) pay no extra palette read.
			if (gq != gp) {
				// Another object (or background) at p: the hull's band is its grown BACK faces, so it
				// shows only on what lies behind q's rim. A surface level with q (a trim or decal
				// without its own hull, a marker gap) gets nothing, like the hull.
				// A blended edge pixel touching q takes the line unless it is clearly in FRONT of q
				// (then it is an occluder's edge, which the hull never lined either).
				bool blended = idp < 0.0 && dist < 1.5 && zq - zp < pc.edge_gap * (1.0 + zq);
				if (zp - zq > pc.edge_gap * (1.0 + zq) || blended) {
					w = pc.w_sil * mq.y * mq.z;
					inner = (zp - zq) < pc.edge_thr && idp > 0.0 && !sil_only(int(idq) - 1);
					if (mq.w > 0.0) {
						float cb = clamp(pc.w_sil * mq.w * mq.z - b + 0.5, 0.0, 1.0);
						if (cb > band + 0.001 || (cb > band - 0.001 && cb > 0.0 && zq < band_z)) {
							band = cb;
							band_z = zq;
							band_id = int(idq) - 1;
						}
					}
				}
			} else if (fract(idp) < 0.25 && zp - zq > pc.self_step + pc.self_step_per_m * zq && imageLoad(rim_img, q).r >= 1.0
					&& !sil_only(int(idq) - 1)) {
				// Same object, q is a kept rim (a real depth discontinuity that is part of a line, not
				// a lone freckle), p is not a sliver (pass 1b: a sub-pixel gap that only flickers a
				// dot) and p lies behind it: the hull's self-occlusion line, fading in with
				// the rim's strength instead of popping.
				strength = smoothstep(1.0, 2.0, imageLoad(rim_img, q).r);
				src = 2.0;
				w = pc.w_sil * mq.z;
				inner = (zp - zq) < pc.edge_thr;
			} else if (need_n) {
				// Same surface depth, normals split: crease. Only the far / later pixel draws, so the
				// line is w_crease wide, not twice that.
				bool owner = zq < zp || (zq == zp && (dy < 0 || (dy == 0 && dx < 0)));
				if (owner && dot(np, view_normal(q)) < pc.crease_cos && !sil_only(int(idq) - 1)) {
					w = pc.w_crease;
					src = 3.0;
					inner = true;
				}
			}
			if (w <= 0.0) {
				continue;
			}
			float cov = clamp(w - b + 0.5, 0.0, 1.0) * strength;
			if (cov > best + 0.001 || (cov > best - 0.001 && zq < best_z)) {
				int id = int(idq) - 1;
				best = cov;
				best_z = zq;
				best_src = src;
				best_col = P(id, inner ? 1 : 0);
				vec4 sp = P(id, 6);
				if (sp.z != 0.0) {
					// [SPLIT-OUTLINE] half and half by screen side (the side an enemy lost its shield on)
					float sx = (float(p.x) + 0.5) / pc.size.x - sp.y;
					best_col = mix(best_col, P(id, 7), smoothstep(-sp.w, sp.w, sx * sp.z));
				}
			}
		}
	}
	if (band > 0.0) {
		// The lock swirl: a white-to-orange gradient turning around the object's screen centre
		// (triangle wave, so no seam), under the line.
		vec4 s = P(band_id, 5);
		vec2 d = vec2(p) + 0.5 - s.xy * pc.size;
		float t = abs(fract(atan(d.x, d.y) / 6.28318530718 * s.w + s.z) * 2.0 - 1.0);
		vec4 bc = mix(P(band_id, 3), P(band_id, 4), smoothstep(0.0, 1.0, t));
		c.rgb = mix(c.rgb, bc.rgb, band * bc.a);
	}
	if (best > 0.0) {
		c.rgb = mix(c.rgb, best_col.rgb, best * best_col.a);
	}
	if (pc.debug > 4.5) {
		vec3 sc = best_src < 1.5 ? vec3(1.0, 0.0, 0.0) : (best_src < 2.5 ? vec3(0.0, 1.0, 0.0) : vec3(0.0, 0.3, 1.0));
		c.rgb = mix(c.rgb * 0.25, sc, best);
	}
	if (pc.line_depth > 0.5) {
		// Depth of field runs after this pass and blurs each pixel by its depth. A line drawn over
		// the background would take the background's blur; it takes the object's depth instead,
		// wherever it shows (a faded line, the player's under a lens pull, keeps the background's).
		float lz = 1e30;
		if (best * best_col.a > 0.05) {
			lz = best_z;
		}
		if (band > 0.05) {
			lz = min(lz, band_z);
		}
		imageStore(line_depth_img, p, vec4(lz < 1e29 ? pc.proj_b / lz - pc.proj_a : 0.0));
	}
	// The marker pass left an ID code in alpha; the rest of the frame expects opaque alpha.
	c.a = 1.0;
	imageStore(color_img, p, c);
}
