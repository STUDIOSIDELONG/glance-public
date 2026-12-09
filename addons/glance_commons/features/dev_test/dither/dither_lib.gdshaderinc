// [TEST-DITHER-LAB 2026-12-08] The project's pixel dither language, shared by the dither lab's test toggles
// (features/dev_test/test_dither*.gd, test_pixelgrass.gd). It is the language of `test dualbar`'s arm fog
// (test_dualbar.gd's cloud shader), lifted out so other surfaces can speak it:
//   - an ordered 4x4 Bayer threshold, never noise, so a pattern is a pattern and not a shimmer;
//   - a ladder of black patterns by darkness: lone dots, diagonal hatch, checker, near solid;
//   - cells pinned to the thing they belong to, never to the screen, so a still object's dither holds still.
// World surfaces pin their cells to the surface itself: a fixed world-size grid on the surface's own plane
// (dl_surface_uv), never re-cut by distance, so a dot never moves or swaps as the camera moves.

// Ordered (4x4 Bayer) threshold of a cell, 0..1.
float dl_bayer4(vec2 c) {
	ivec2 i = ivec2(mod(c, 4.0));
	const float m[16] = float[](0.0, 8.0, 2.0, 10.0, 12.0, 4.0, 14.0, 6.0, 3.0, 11.0, 1.0, 9.0, 15.0, 7.0, 13.0, 5.0);
	return (m[i.x + i.y * 4] + 0.5) / 16.0;
}

// The dualbar fog's ladder: is cell `c` inked at pattern level `lv` (0 none, 1 lone dots, 2 diagonal hatch,
// 3 checker, 4 near solid)?
bool dl_pattern(float lv, vec2 c) {
	if (lv < 0.5) return false;
	if (lv < 1.5) return mod(c.x, 4.0) < 0.5 && mod(c.y + 2.0 * mod(floor(c.x / 4.0), 2.0), 4.0) < 0.5;
	if (lv < 2.5) return mod(c.x + c.y, 4.0) < 0.5;
	if (lv < 3.5) return mod(c.x + c.y, 2.0) < 0.5;
	return !(mod(c.x, 2.0) < 0.5 && mod(c.y, 2.0) < 0.5);
}

// Darkness (0 lit .. 1 black) to a ladder level: none below `start`, then one level per `stride` (not named
// `step`: that is a built-in function).
float dl_level(float darkness, float start, float stride) {
	return clamp(floor((darkness - start) / stride) + 1.0, 0.0, 4.0);
}

float dl_hash(vec2 v) {
	return fract(sin(dot(v, vec2(12.9898, 78.233))) * 43758.5453);
}

// The surface's own 2D coordinate (metres) on the world plane its normal faces most: x/z for floors, the wall's
// run and height for walls, so wood grain and stone courses run the way the surface does.
vec2 dl_surface_uv(vec3 wp, vec3 wn) {
	vec3 a = abs(wn);
	if (a.y >= a.x && a.y >= a.z) return wp.xz;
	if (a.x >= a.z) return vec2(wp.z, wp.y);
	return vec2(wp.x, wp.y);
}

// [AGE-LOOK-V2 2026-12-08] Smooth value noise (0..1), bilinear between hashed lattice points: the low-frequency
// "local noise" the v2 look uses for wear patches, mortar wobble and grass clumps, so nothing is a uniform carpet.
float dl_vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = dl_hash(i);
	float b = dl_hash(i + vec2(1.0, 0.0));
	float c = dl_hash(i + vec2(0.0, 1.0));
	float d = dl_hash(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

// [AGE-LOOK-V2 FOOTPRINT 2026-12-08] THE distance rule for every dither layer, on every surface, now and later.
// Owner: "it only occurs up to a foot in front of me ... This is a broad issue that we need to resolve for all of
// these kind of dither things in the future". A layer decides how much of its detail to show from ONE number: the
// size (in the surface's own units) of the screen pixel it lands in, from this function, compared against its own
// feature size (a cell, a brick, a blob, a blade). Never length(fwidth(uv)) or the longer screen step (at a
// forward, grazing look that is the foreshortened one, so every feature a metre or two ahead read as sub-pixel and
// faded), never the camera distance, never the projection matrix (the lens camera renders through its own). Like
// a GPU's anisotropic filter: the pixel's short axis decides, but the long axis may exceed it at most DL_ANISO
// times, so a strongly squashed pattern still averages before it can shimmer.
// dx, dy: the surface coordinates' change across one screen pixel in x and in y (dFdx(uv), dFdy(uv)).
const float DL_ANISO = 4.0;

float dl_footprint_aniso(vec2 dx, vec2 dy, float aniso_max) {
	float a = length(dx);
	float b = length(dy);
	return max(max(min(a, b), max(a, b) / aniso_max), 1e-6);
}

float dl_footprint(vec2 dx, vec2 dy) {
	return dl_footprint_aniso(dx, dy, DL_ANISO);
}

// [AGE-LOOK-V2 FADE RULE 2026-12-08] How every dither layer gives up its detail, now and later: LIKE THE GRASS
// BLADES, over a long, gradual reduction the player never sees end. Owner on round 5: "it gets 5 meters forward and
// then it suddenly becomes like a lower version of the dither effect ... it should be a far enough distance over a
// gradual enough state of reduction that the player doesn't notice". Past the anisotropic cap a forward look's
// footprint grows with the SQUARE of distance, so a narrow pixel span (1.2 -> 2.5 px) collapsed into a 2-3 m band,
// and several layers sat in the same band. So:
//   - fade in log(px), never linear px (the reduction is even per metre walked, not bunched at the far end);
//   - a layer that changes what the surface looks like (relief depth, mortar, brick tone, cracks) spans at least
//     DL_FADE_MIN_RATIO between its gone and full pixel sizes, and fades toward its own average tone (never toward
//     1, which reads as the effect switching off);
//   - a swap that keeps the tone (dither cells -> their analytic mean) spans at least DL_SWAP_MIN_RATIO;
//   - layers stagger their spans (feature sizes differ), so no two finish at one distance;
//   - painted lines go through dl_line, which keeps a line's average ink as it thins below a pixel.
const float DL_FADE_MIN_RATIO = 8.0;
const float DL_SWAP_MIN_RATIO = 4.0;

// How much detail a feature `size_m` across keeps on a pixel `foot` across: 0 at or below `px_lo` screen pixels, 1
// at or above `px_hi`, smooth in log(px) between (see the FADE RULE above for the spans).
float dl_detail(float size_m, float foot, float px_lo, float px_hi) {
	return smoothstep(log2(px_lo), log2(px_hi), log2(max(size_m / foot, 1e-6)));
}

// A painted line's coverage at distance `d` from its centre, half-width `w`, pixel footprint `aa` (all one unit).
// Thinner than a pixel, it widens to one and lightens by the same factor, so its average ink holds at every distance
// (no line that vanishes, thickens or pops far off).
float dl_line(float d, float w, float aa) {
	float a = max(aa, 1e-6);
	float we = max(w, a);
	return (1.0 - smoothstep(we - a, we + a, d)) * (w / we);
}

// The same footprint from world-space steps (dFdx / dFdy of a world position), for layers with no surface
// coordinates, e.g. the pixel grass. Standing blades face the view, so they pass a large aniso_max (short axis).
float dl_footprint3_aniso(vec3 dx, vec3 dy, float aniso_max) {
	float a = length(dx);
	float b = length(dy);
	return max(max(min(a, b), max(a, b) / aniso_max), 1e-6);
}
