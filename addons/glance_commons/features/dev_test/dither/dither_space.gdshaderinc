// [DITHER-DETAILING SPACE 2026-12-08] Deep space seen through a window: the enemy arms' star windows (test_dualbar.gd
// empty sockets, gun-chain segments), and any other window that wants it. "Dither detailing" is the owner's name for
// the whole pixel-dither language (dither_lib.gdshaderinc); this is its sky.
// Owner 2026-12-08, with a deep-space photo: "rather than just black with white dots ... colorful, rich, deep. You can
// see clusters of things. You can see the shape of space itself and the many gases", then on colour: "match the vibe
// of the fog arms themselves, but ... much, much further out, darker, more rich, clearly kind of an empty window
// background to what is like the foreground fog in these arms". So:
//   - the palette is the arm fog's own hue family (the caller passes the fog's lit gas and core colours), pushed
//     darker and more saturated, its neighbours a little round the colour wheel either side for richness (the photo's
//     warm/cool play, kept inside one family); only stars and a few knots go bright;
//   - nothing sits on the window: every layer is where the pixel's view ray meets a fixed shell round `anchor`
//     ([STAR-WINDOW-FIXED]), so the arms only uncover a sky that never moves, and the near shells slide against the
//     far ones as the camera moves (parallax);
//   - far shell: the gas (domain-warped noise for filaments, a pale core where it thickens) and a fine star dust;
//     middle shell: dark dust lanes with a warm lit rim, and star clusters; near shell: a few bright stars, the
//     brightest with pixel diffraction spikes;
//   - the gas is dither detailing, not a gradient: its density and hue step through a few levels by ordered Bayer
//     cells nailed to the sky (cube-face cells on the far shell), so a still sky's pixels hold still; where those
//     cells shrink under a few screen pixels they swap for their own mean (dither_lib FADE RULE, log span);
//   - a window turned edge-on would squash its sky into a dot carpet, so it fades out between facing cosines.
// Round 2, owner: "really cool ... But it's actually really subtle still ... you only see it if you get really close
// ... it could be more discernible at mid-range ... add differing light levels to the stars ... some things are closer
// and brighter, some things are farther and dimmer, some stars are bigger, some are smaller, some cluster into
// shapes". So the gas is brighter and more colourful (about the fog's own lit level, still under the trims), its
// structure small enough (dds_gas_scale) that a window a few degrees across holds clouds and lanes, not one flat
// patch; stars take a power-law brightness (most faint, few bright) and size (most a pixel, a few two or three pixels
// round with a dithered rim), dimmer and smaller with each shell out, and gather in clusters on the near and middle
// shells.
// No textures: value noise on the shell direction. Cost is only paid inside the windows.
// Include after dither_lib.gdshaderinc. Every name here is dds_-prefixed (it is included into other features' shaders).

uniform float dds_gain = 1.0;                         // the whole sky's brightness (trims and hit states must read over it)
uniform float dds_gas_value = 0.75;                   // the gas's brightest value, as a share of the fog's lit colour
uniform float dds_base_value = 0.15;                  // empty space, as a share of the fog's core colour
uniform float dds_saturation = 1.8;                   // how much richer than the fog the gas is
uniform float dds_hue_spread = 0.9;                   // radians either side of the fog's hue the gas wanders
uniform float dds_gas_scale = 7.0;                    // noise frequency on the sky (higher = smaller clouds)
uniform float dds_gas_cells = 220.0;                  // gas dither cells per cube-face unit of the far shell
uniform float dds_gas_levels = 5.0;                   // density steps the gas dithers between
uniform vec3 dds_star_cells = vec3(25.0, 60.0, 140.0);   // star cells per cube-face unit: near, middle, far shell
uniform vec3 dds_star_chance = vec3(0.03, 0.03, 0.08);   // share of cells holding a star (clusters add to near, middle)
uniform vec3 dds_star_value = vec3(1.4, 0.8, 0.35);     // the brightest star per shell (most are far fainter)
uniform vec3 dds_star_big = vec3(1.6, 0.8, 0.0);        // extra radius (screen px) of the biggest star per shell
uniform float dds_star_power = 2.5;                   // brightness and size spread: higher = more faint, fewer bright
uniform vec2 dds_cluster_boost = vec2(0.15, 0.5);     // extra star chance inside a cluster: near, middle shell
uniform float dds_spike_share = 0.4;                  // share of near stars bright enough for spikes
uniform float dds_spike_px = 5.0;                     // a spike's length, screen pixels
uniform vec2 dds_edge = vec2(0.25, 0.55);             // facing cosines where the sky fades in

float dds_h3(vec3 p) {
	p = fract(p * vec3(0.1031, 0.1030, 0.0973));
	p += dot(p, p.yxz + 33.33);
	return fract((p.x + p.y) * p.z);
}

float dds_noise(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(mix(dds_h3(i), dds_h3(i + vec3(1.0, 0.0, 0.0)), f.x), mix(dds_h3(i + vec3(0.0, 1.0, 0.0)), dds_h3(i + vec3(1.0, 1.0, 0.0)), f.x), f.y),
		mix(mix(dds_h3(i + vec3(0.0, 0.0, 1.0)), dds_h3(i + vec3(1.0, 0.0, 1.0)), f.x), mix(dds_h3(i + vec3(0.0, 1.0, 1.0)), dds_h3(i + vec3(1.0, 1.0, 1.0)), f.x), f.y), f.z);
}

float dds_fbm(vec3 p, int oct) {
	float s = 0.0;
	float a = 0.5;
	float n = 0.0;
	for (int i = 0; i < 4; i++) {
		if (i >= oct) break;
		s += a * dds_noise(p);
		n += a;
		p = p * 2.03 + vec3(17.1, 9.2, 3.7);
		a *= 0.5;
	}
	return s / n;
}

// Rotate a colour's hue by `a` radians round the grey axis.
vec3 dds_hue(vec3 c, float a) {
	const vec3 k = vec3(0.57735);
	float co = cos(a);
	return c * co + cross(k, c) * sin(a) + k * dot(k, c) * (1.0 - co);
}

vec3 dds_saturate(vec3 c, float s) {
	float l = dot(c, vec3(0.2126, 0.7152, 0.0722));
	return max(mix(vec3(l), c, s), vec3(0.0));
}

// A direction's cube-face coordinates (-1..1) and its face index in z.
vec3 dds_face(vec3 n) {
	vec3 a = abs(n);
	if (a.x >= a.y && a.x >= a.z) return vec3(n.yz / a.x, n.x > 0.0 ? 0.0 : 1.0);
	if (a.y >= a.z) return vec3(n.xz / a.y, n.y > 0.0 ? 2.0 : 3.0);
	return vec3(n.xy / a.z, n.z > 0.0 ? 4.0 : 5.0);
}

// Where the view ray from `cam` along `d` leaves the shell of radius `r` round `anchor`: the direction from `anchor`.
// Inside the shell the far side is the only hit ahead.
vec3 dds_shell(vec3 cam, vec3 d, vec3 anchor, float r) {
	vec3 oc = cam - anchor;
	float b = dot(oc, d);
	float disc = b * b - (dot(oc, oc) - r * r);
	float t = -b + sqrt(max(disc, 0.0));
	return normalize(oc + d * max(t, 0.0) + d * 1e-3);
}

// One shell's stars along `n`: brightness, and in `tint` the star's colour (a temperature, pulled toward the fog).
// `chance` may vary across the sky (clusters); `big` is the biggest star's extra radius (px); `spikes` lets the
// brightest grow pixel cross spikes.
float dds_stars(vec3 n, float cells, float chance, float k, float big, bool spikes, vec3 fog, out vec3 tint) {
	vec3 fc = dds_face(n);
	vec2 c = fc.xy * cells;
	vec2 id = floor(c);
	float kk = k + fc.z * 7.3;
	tint = vec3(1.0);
	if (dl_hash(id + kk) > chance) return 0.0;
	vec2 at = vec2(dl_hash(id + kk + 1.3), dl_hash(id + kk + 2.7)) * 0.4 + 0.3;
	vec2 px = (fract(c) - at) / max(fwidth(c), vec2(1e-5));   // screen pixels from the star
	float temp = dl_hash(id + kk + 4.1);
	tint = mix(mix(vec3(0.65, 0.78, 1.0), vec3(1.0, 0.72, 0.42), temp), normalize(fog + 1e-4) * 1.4, 0.3);
	// Most stars faint and a single pixel; a few bright, and the brightest also the biggest.
	float m = pow(dl_hash(id + kk + 5.9), dds_star_power);
	float bright = 0.15 + 0.85 * m;
	float r = 0.75 + big * m;
	float d = r > 1.0 ? length(px) : max(abs(px.x), abs(px.y));
	if (d < r - 0.5) return bright;
	if (d < r + 0.5 && r > 1.0) return dl_bayer4(floor(px + 0.5)) < 0.5 ? bright * 0.55 : 0.0;   // a dithered rim
	vec2 a = abs(px);
	if (spikes && m > 0.5 && dl_hash(id + kk + 8.3) < dds_spike_share * 2.0) {
		// A one-pixel cross whose arms thin out by ordered dither toward their tips (pinned to the star, so they hold).
		float along = max(a.x, a.y);
		float len = dds_spike_px * (0.5 + m);
		if (min(a.x, a.y) < 0.5 && along < len) {
			float fall = 1.0 - along / len;
			return dl_bayer4(floor(px + 0.5)) < fall * 1.2 ? bright * (0.35 + 0.4 * fall) : 0.0;
		}
	}
	return 0.0;
}

// The sky behind a window. p = this pixel's view-space position (VERTEX), cam / wp = camera and pixel in world space,
// anchor / depth = the fixed shells' centre and radii (near, middle, far), fog / fog_core = the arm fog's lit gas and
// core colours (linear, as its cloud shader gets them). Returns the colour to draw (premultiplied by the edge fade).
vec3 dd_space(vec3 p, vec3 cam, vec3 wp, vec3 anchor, vec3 depth, vec3 fog, vec3 fog_core) {
	vec3 wn = normalize(cross(dFdx(p), dFdy(p)));
	float edge_k = smoothstep(dds_edge.x, dds_edge.y, abs(dot(normalize(-p), wn)));
	if (edge_k <= 0.0) return vec3(0.0);
	vec3 d = normalize(wp - cam);
	vec3 n_near = dds_shell(cam, d, anchor, depth.x);
	vec3 n_mid = dds_shell(cam, d, anchor, depth.y);
	vec3 n_far = dds_shell(cam, d, anchor, depth.z);

	// Far shell: the gas. Warped so it strings out into filaments; a slow field picks its hue within the family.
	vec3 q = n_far * dds_gas_scale;
	vec3 w = vec3(dds_fbm(q + 3.1, 2), dds_fbm(q + 8.7, 2), dds_fbm(q + 13.3, 2)) - 0.5;
	float gas = smoothstep(0.25, 0.75, dds_fbm(q + w * 1.6, 4));
	float tint = dds_fbm(n_far * dds_gas_scale * 0.5 + 7.0, 3);
	float core = smoothstep(0.58, 0.8, dds_noise(n_far * dds_gas_scale * 0.4 + 3.0)) * gas;

	// Middle shell: dust lanes (a ridge of the noise, only in some regions) with a warm lit rim, and clusters.
	float ridge = 1.0 - abs(2.0 * dds_fbm(n_mid * dds_gas_scale * 1.3 + w, 3) - 1.0);
	float lane = smoothstep(0.78, 0.95, ridge) * smoothstep(0.4, 0.62, dds_noise(n_mid * dds_gas_scale * 0.6 + 19.0));
	float cluster = smoothstep(0.62, 0.85, dds_noise(n_mid * dds_gas_scale * 1.1 + 41.0));
	float cluster_n = smoothstep(0.7, 0.9, dds_noise(n_near * dds_gas_scale * 1.6 + 53.0));

	// Dither detailing: density, hue band and lanes step through a few levels by Bayer cells nailed to the far shell.
	vec3 fc = dds_face(n_far);
	vec2 gc = fc.xy * dds_gas_cells;
	float foot = dl_footprint(dFdx(gc), dFdy(gc));
	float cells_k = dl_detail(1.0, foot, 0.75, 3.0);
	float b = dl_bayer4(floor(gc) + fc.z * 3.0);
	float L = dds_gas_levels;
	gas = mix(gas, floor(gas * L + b) / L, cells_k);
	tint = mix(tint, floor(tint * 3.0 + b) / 3.0, cells_k);
	lane = mix(lane, floor(lane * 3.0 + b) / 3.0, cells_k);

	// Colour: the fog's hue, richer and far darker; cool one way, warm the other; the core paler.
	vec3 hue = dds_saturate(fog, dds_saturation);
	vec3 gas_c = dds_hue(hue, (tint - 0.5) * 2.0 * dds_hue_spread) * dds_gas_value;
	gas_c = mix(gas_c, dds_saturate(fog, 0.7) * dds_gas_value * 1.8, core);
	vec3 col = dds_saturate(fog_core, dds_saturation) * dds_base_value;
	col += gas_c * gas * (1.0 - 0.85 * lane);
	col += dds_hue(hue, dds_hue_spread * 1.6) * dds_gas_value * 0.5 * lane * (1.0 - lane) * 4.0 * gas;   // the lane's lit rim

	// Stars: far dust, middle (clustered), near (bright, some spiked); each shell its own parallax.
	vec3 t;
	float s;
	s = dds_stars(n_far, dds_star_cells.z, dds_star_chance.z * (1.0 - 0.7 * lane), 3.0, dds_star_big.z, false, fog, t);
	col = max(col, t * s * dds_star_value.z);
	s = dds_stars(n_mid, dds_star_cells.y, dds_star_chance.y + dds_cluster_boost.y * cluster, 21.0, dds_star_big.y, false, fog, t);
	col = max(col, t * s * dds_star_value.y);
	s = dds_stars(n_near, dds_star_cells.x, dds_star_chance.x + dds_cluster_boost.x * cluster_n, 40.0, dds_star_big.x, true, fog, t);
	col = max(col, t * s * dds_star_value.x);
	return col * dds_gain * edge_k;
}
