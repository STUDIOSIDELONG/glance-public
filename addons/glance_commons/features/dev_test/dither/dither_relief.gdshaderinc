// [AGE-LOOK-V2 RELIEF 2026-12-08] Pixel relief: dither that raises and sinks a surface. Owner 2026-12-08: "depth is
// the goal ... pull in the mortar between bricks. And then have depth as additional slightly raised pixels. Or
// indents for where it gets chipped ... use pixel dithering to both raise and drop surfaces on pixel levels ... some
// sort of faux 3D effect". A surface builds a height (metres, 0 = its face, negative = sunk) by stacking the layer
// helpers below in its own height function, samples it at a pixel grid nailed to the surface, and hands the
// samples to rl_shade, which lights that little height map by the real sun: faces turned toward the sun brighten
// a step, faces turned away and anything a higher neighbour hides from the sun darken a step, all through ordered
// dither cells, so a recess reads as a shadowed wall on the sun side and a lit wall on the far side.
// Layers (each returns a height to add):
//   rl_recess: sink a band along a line (mortar, crack), with a rounded bevel up to the face;
//   rl_chip:   notches knocked out of an edge where a noise says so;
//   rl_raise:  low raised blobs (grit, swelling) on the face.
// Include after dither_lib.gdshaderinc.

// Sink `depth` where `d` (distance to the line, m) is under `w`, rising back to the face over `bevel`.
float rl_recess(float d, float w, float bevel, float depth) {
	return -depth * (1.0 - smoothstep(w, w + bevel, d));
}

// Knock a notch `depth` deep out of an edge: within `reach` of it (d, m), where `n` (0..1 noise) passes `thresh`.
float rl_chip(float d, float reach, float n, float thresh, float depth) {
	return -depth * smoothstep(thresh, thresh + 0.06, n) * (1.0 - smoothstep(reach * 0.5, reach, d));
}

// Raise `height` where `n` (0..1 noise) passes `thresh`, with a one-step soft edge.
float rl_raise(float n, float thresh, float height) {
	return height * smoothstep(thresh, thresh + 0.08, n);
}

// Light a height map at one relief pixel. h0 its height; hxp/hxm/hyp/hym its neighbours one pixel along +u, -u,
// +v, -v; h_sun the height one and a half pixels toward the sun; step_m the pixel size; l = the sun in the
// surface's (u, v, normal) frame. Returns -1 (fully shaded) .. +1 (fully lit) against the flat face.
float rl_shade(float h0, float hxp, float hxm, float hyp, float hym, float h_sun, float step_m, vec3 l, float occl_h) {
	vec2 slope = vec2(hxp - hxm, hyp - hym) / (2.0 * step_m);
	vec3 n = normalize(vec3(-slope, 1.0));
	float flat_l = max(l.z, 0.2);
	float s = (dot(n, l) - flat_l) / flat_l;
	// A higher neighbour toward the sun hides this pixel: a cast shadow down into the recess.
	float occl = clamp((h_sun - h0) / max(occl_h, 1e-5), 0.0, 1.0);
	return clamp(s - occl, -1.0, 1.0);
}
