// [DITHER-DETAILING SKY 2026-12-08] The age look's sky: the same dither detailing as the stone and the arm windows'
// space, laid on the sky. Owner 2026-12-08: "the sky is also very old ... certain things like clouds or whatever are
// less dithered, but the sky itself ... could have some subtle dithering following the logic we're deploying for like
// the stone and for the space dither".
// Round 2, owner on the first pass (every sky pixel value-stepped through one even dither grid): "too aggressive ...
// it really creates a sensation of like a fake world ... sense of scale is really important ... I don't want to feel
// like I'm in a big box of pixel effects ... I don't just want all the pixels to feel like they're staring at me. I
// want them to feel like they're a part of like an endless cosmos". So there is no full-sky grid any more:
//   - three veils of dither, each on its own shell round the world's origin (far bigger than any map), so moving
//     across the map slides the nearer veils against the farther ones (parallax, as the arm windows' space does);
//   - each veil's cells are a different size on screen: the near one a few pixels, the far one about a pixel, so it
//     settles into a soft haze (its cells swap for their mean under a few pixels, FADE RULE); scale reads as depth;
//   - each veil lives only in sparse, drifting-shaped patches of its own (most of the sky is untouched), and inks
//     only a few percent: the near veil darkens a hair, the far one lightens a hair;
//   - clouds stay almost clean (they remove nearly all of it by their coverage), the sun's disc is left alone.
// Round 3 [SKY FIELD 2026-12-08], owner on the veils: they read as flat planes; the sky should be "a true 3D field"
// of dither, so moving through the world gives real parallax, shows the player their motion and conveys the scale of
// the universe, the way clouds do. Round 4, owner on a field of single dots (never seen in his game: too faint, and
// gated behind the age look): "dithers being ... fragments of space-time ... way out in the skybox in a way that sort
// of parallaxes ... perceive space between space in an abstract way", like vines in a jungle, birds in the sky, jet
// contrails. So the field is now FRAGMENTS (dsk_fragments, its own strength dsk_frag_amt, set by shaped_sky.gd
// SKY_FIELD and shown whatever the age look): on shells from a hundred-odd metres to kilometres out round the world
// origin, a few cells hold one fragment each, drawn in single dither pixels: a curling vine strand (stippled), a small
// V of birds, or a straight contrail fading along its length. Each sits at a fixed world place, so near ones slide past
// far ones as the player moves: space between space. Scale rule (owner): the sky gets the finest grain and the least
// amount, so they are one pixel wide, few, and fade upward (the eye stays low). While it is on, the veils are off.
// Strength 0 is an exact no-op (dsk_amt; dither_surfaces.gd SKY_DITHER sets it under the age look). Include after
// dither_lib.gdshaderinc. Every name here is dsk_-prefixed (it is included into other features' shaders).

uniform float dsk_amt = 0.0;                                   // 0 off (exact no-op) .. 1 full
uniform vec3 dsk_shell_m = vec3(400.0, 1500.0, 6000.0);        // the veils' shell radii: near, middle, far
uniform vec3 dsk_cells = vec3(200.0, 330.0, 550.0);            // cells per cube-face unit (bigger = smaller cells)
uniform vec3 dsk_patch_scale = vec3(3.0, 5.0, 8.0);            // patch noise frequency per veil
uniform vec3 dsk_patch_thresh = vec3(0.62, 0.58, 0.55);        // patch threshold per veil (higher = sparser)
uniform vec3 dsk_ink = vec3(-0.05, -0.035, 0.03);              // what a cell does: negative darkens, positive lightens
uniform float dsk_cover = 0.5;                                 // the densest a patch's cells get
uniform float dsk_cloud_keep = 0.95;                           // how much of it a cloud's coverage removes
// [SKY FIELD] The fragments (dsk_fragments). Each shell costs one sphere hit, one cube-face lookup and one hash on an
// empty cell (most of them); the loop count is a uniform so the cost can be traded live.
uniform float dsk_field = 0.0;                                 // 1: fragments replace the veils inside dd_sky
uniform float dsk_frag_amt = 0.0;                              // 0 off (exact no-op) .. 1 full
uniform int dsk_frag_shells = 8;                               // how many shells of fragments
uniform vec2 dsk_frag_radius_m = vec2(140.0, 6000.0);          // nearest and farthest shell (geometric between)
uniform vec2 dsk_frag_cells = vec2(4.0, 7.0);                  // slots per cube-face unit, nearest and farthest shell
uniform vec2 dsk_frag_chance = vec2(0.2, 0.1);                 // share of slots holding a fragment, nearest and farthest
uniform vec3 dsk_frag_ink = vec3(-0.3, -0.3, 0.22);            // vine, birds (darken), contrail (lightens)
uniform float dsk_frag_far_ink = 0.6;                          // the farthest shell's ink against the nearest's
uniform float dsk_frag_step_px = 2.0;                          // a vine's stipple: one lit pixel every this many
uniform float dsk_frag_rise = 0.75;                            // how fast they fade going up the sky (eye stays low)

float dsk_h3(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.x + p.y) * p.z);
}

float dsk_noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(dsk_h3(i), dsk_h3(i + vec3(1.0, 0.0, 0.0)), f.x), mix(dsk_h3(i + vec3(0.0, 1.0, 0.0)), dsk_h3(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
		mix(mix(dsk_h3(i + vec3(0.0, 0.0, 1.0)), dsk_h3(i + vec3(1.0, 0.0, 1.0)), f.x), mix(dsk_h3(i + vec3(0.0, 1.0, 1.0)), dsk_h3(i + vec3(1.0, 1.0, 1.0)), f.x), f.y), f.z);
}

// One veil: how much of its ink lands on this pixel (0..1). The view ray from `cam` along `dir` meets the veil's shell
// of radius `r` (round the world's origin); its cells are cube-face cells on that shell, its patches noise there.
float dsk_veil(vec3 cam, vec3 dir, float r, float cells, float scale, float thresh, float seed) {
	float b0 = dot(cam, dir);
	float t = -b0 + sqrt(max(b0 * b0 - (dot(cam, cam) - r * r), 0.0));
	vec3 n = normalize(cam + dir * t);
	vec3 a = abs(n);
	vec2 fuv;
	float face;
	if (a.x >= a.y && a.x >= a.z) { fuv = n.yz / a.x; face = n.x > 0.0 ? 0.0 : 1.0; }
	else if (a.y >= a.z) { fuv = n.xz / a.y; face = n.y > 0.0 ? 2.0 : 3.0; }
	else { fuv = n.xy / a.z; face = n.z > 0.0 ? 4.0 : 5.0; }
	vec2 gc = fuv * cells;
	// Derivatives before any branch, so they stay defined at a patch's edge.
	float cells_k = dl_detail(1.0, dl_footprint(dFdx(gc), dFdy(gc)), 0.75, 3.0);
	float pt = smoothstep(thresh, thresh + 0.15, dsk_noise(n * scale + seed));
	if (pt <= 0.0) return 0.0;
	pt *= 0.4 + 0.6 * dsk_noise(n * scale * 3.1 + seed * 2.0);
	float cov = pt * dsk_cover;
	float on = dl_bayer4(floor(gc) + face * 3.0 + seed) < cov ? 1.0 : 0.0;
	return mix(cov, on, cells_k);
}

// [SKY FIELD] One shell's fragment on this pixel: x = coverage (0..1), y = which ink (0 vine, 1 birds, 2 contrail).
// The view ray from `cam` meets the shell of radius `r` round the world origin; slots are the cube-face grid there, so
// a fragment is a fixed thing in the world, kept inside its slot so a slot's edge never cuts one.
vec2 dsk_frag(vec3 cam, vec3 dir, float r, float cells, float chance, float seed) {
	float b0 = dot(cam, dir);
	float t = -b0 + sqrt(max(b0 * b0 - (dot(cam, cam) - r * r), 0.0));
	vec3 n = (cam + dir * t) / r;
	vec3 a = abs(n);
	vec2 fuv;
	float face;
	if (a.x >= a.y && a.x >= a.z) { fuv = n.yz / a.x; face = n.x > 0.0 ? 0.0 : 1.0; }
	else if (a.y >= a.z) { fuv = n.xz / a.y; face = n.y > 0.0 ? 2.0 : 3.0; }
	else { fuv = n.xy / a.z; face = n.z > 0.0 ? 4.0 : 5.0; }
	vec2 gc = fuv * cells;
	// Slot units per pixel, taken before any branch so the derivatives stay defined.
	float fp = max(max(length(dFdx(gc)), length(dFdy(gc))), 1e-5);
	vec2 id = floor(gc);
	vec3 hk = vec3(id, face * 7.0 + seed);
	if (dsk_h3(hk) >= chance) return vec2(0.0);
	float hk1 = dsk_h3(hk + 1.7);
	float kind = hk1 < 0.45 ? 0.0 : (hk1 < 0.7 ? 1.0 : 2.0);
	vec2 c = 0.5 + (vec2(dsk_h3(hk + 3.1), dsk_h3(hk + 5.3)) - 0.5) * 0.16;
	float ang = dsk_h3(hk + 7.9) * 6.2831853;
	vec2 dv = vec2(cos(ang), sin(ang));
	vec2 pv = vec2(-dv.y, dv.x);
	vec2 q = gc - id - c;
	float al = dot(q, dv);
	float la = dot(q, pv);
	float half_w = 0.5 * fp;                                     // one pixel wide
	if (kind == 1.0) {
		// Birds: up to four single pixels a side in a V, the apex leading.
		float sp = max(0.03, 2.5 * fp);
		float i = clamp(floor(al / sp + 0.5), 0.0, 3.0 + floor(dsk_h3(hk + 9.1) * 2.0));
		vec2 dd = abs(vec2(al - i * sp, abs(la) - i * sp * 0.7));
		return vec2(step(max(dd.x, dd.y), half_w + 0.25 * fp), kind);
	}
	float flen = kind == 2.0 ? 0.8 : 0.5 + 0.3 * dsk_h3(hk + 9.1);
	float s = al / flen + 0.5;
	if (s < 0.0 || s > 1.0) return vec2(0.0);
	float off = 0.0;
	float cov = 1.0;
	if (kind == 0.0) {
		// A vine: one curl along its length and a small wander, stippled in single pixels.
		off = (dsk_h3(hk + 11.3) - 0.5) * 0.3 * sin(3.14159 * s) + 0.02 * sin(s * 15.0 + dsk_h3(hk + 13.7) * 6.0);
		cov = step(fract(s * flen / fp / dsk_frag_step_px), 0.5);
	} else {
		// A contrail: straight, its head solid, fading out toward the tail.
		cov = s;
	}
	float d = abs(la - off);
	return vec2(cov * clamp((half_w - d) / fp + 0.5, 0.0, 1.0), kind);
}

// [SKY FIELD] The fragments on the sky colour `col` along `dir` from `cam`. `cloud` (0..1) hides the far shells behind
// the clouds (the near ones pass in front), `sun` keeps the disc clean. dsk_frag_amt 0 is an exact no-op.
vec3 dsk_fragments(vec3 col, vec3 dir, vec3 cam, float cloud, float sun) {
	if (dsk_frag_amt <= 0.0) return col;
	float rise = 1.0 - smoothstep(0.0, dsk_frag_rise, dir.y);
	float m = 1.0;
	float cam_r = length(cam);
	for (int i = 0; i < dsk_frag_shells; i++) {
		float k = float(i) / max(float(dsk_frag_shells - 1), 1.0);
		float r = dsk_frag_radius_m.x * pow(dsk_frag_radius_m.y / dsk_frag_radius_m.x, k);
		vec2 f = dsk_frag(cam, dir, r, mix(dsk_frag_cells.x, dsk_frag_cells.y, k),
			mix(dsk_frag_chance.x, dsk_frag_chance.y, k), float(i) * 13.1 + 3.0);
		// A shell the camera nears would sweep the screen; it fades out first.
		float keep = (1.0 - smoothstep(0.6 * r, 0.9 * r, cam_r)) * mix(1.0, 1.0 - cloud, k);
		float ink = f.y < 0.5 ? dsk_frag_ink.x : (f.y < 1.5 ? dsk_frag_ink.y : dsk_frag_ink.z);
		m += ink * mix(1.0, dsk_frag_far_ink, k) * f.x * keep;
	}
	return col * mix(1.0, m, dsk_frag_amt * rise * (1.0 - sun));
}

// The aged sky colour for `col` seen along `dir` (unit) from `cam` (the camera's world position), with `cloud` (0..1)
// the cloud coverage there and `sun` (0..1) how much of the sun's disc is in this pixel.
vec3 dd_sky(vec3 col, vec3 dir, vec3 cam, float cloud, float sun) {
	if (dsk_amt <= 0.0) return col;
	float k = dsk_amt * (1.0 - dsk_cloud_keep * cloud) * (1.0 - sun);
	if (k <= 0.0) return col;
	if (dsk_field > 0.5) {
		return col;   // [SKY FIELD] the fragments (dsk_fragments) stand in for the veils
	}
	float m = 1.0;
	m += dsk_ink.x * dsk_veil(cam, dir, dsk_shell_m.x, dsk_cells.x, dsk_patch_scale.x, dsk_patch_thresh.x, 3.0);
	m += dsk_ink.y * dsk_veil(cam, dir, dsk_shell_m.y, dsk_cells.y, dsk_patch_scale.y, dsk_patch_thresh.y, 17.0);
	m += dsk_ink.z * dsk_veil(cam, dir, dsk_shell_m.z, dsk_cells.z, dsk_patch_scale.z, dsk_patch_thresh.z, 41.0);
	return col * mix(1.0, m, k);
}
