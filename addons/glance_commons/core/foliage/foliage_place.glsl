#[compute]
#version 450
// [FOLIAGE-V2] Grass tuft placement on the GPU: one thread per MultiMesh instance writes that
// instance's transform straight into the MultiMesh's own GPU buffer (12 floats, the 3x4 row-major
// layout CanyonGrass._pack writes from the CPU), so a tile never builds or uploads a blade buffer.
// The rules are CanyonGrass._grow's: clumps of 2-4 tufts within CLUMP_RADIUS plus lone strays, kept
// by the grass mask at the clump centre, standing on the ground exactly as the game draws it, none on
// a cell steeper than the slope limit. Only the random stream differs (hashes, not an RNG), so the
// field is the same field statistically, not tuft for tuft.
//
// Instance layout per small tile (n_small instances): clump c owns instances 4c..4c+3 and uses the
// first k (2-4) of them; strays follow. A far tile is group x group small tiles, each keeping every
// `stride`-th instance (an offset per small tile), drawn at far_scale: the far tufts are a subset of
// the near ones, as on the CPU. Unused slots get a zero transform (no area, nothing drawn).
layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) restrict writeonly buffer OutBuf { float d[]; } outb;
// mode 0: grid heights (nx * nz). mode 1: radial profile heights.
layout(set = 0, binding = 1, std430) restrict readonly buffer HBuf { float h[]; } hb;
// mode 0: grass mask 0..1 on the same grid. mode 1: profile radii.
layout(set = 0, binding = 2, std430) restrict readonly buffer ABuf { float a[]; } ab;
// mode 0: per coarse cell 0 / 1 / 2 (CanyonGrass._cells). mode 1: unused.
layout(set = 0, binding = 3, std430) restrict readonly buffer CBuf { float c[]; } cb;
// mode 0: fine piece heights, concatenated. mode 1: unused.
layout(set = 0, binding = 4, std430) restrict readonly buffer FBuf { float f[]; } fb;
// Constants for the whole field: see FoliagePlacer.META_* for the layout.
layout(set = 0, binding = 5, std430) restrict readonly buffer MBuf { float m[]; } mb;
// mode 2 only, per dispatch: one block per small tile of a ground grid sampled on the CPU (a world
// with no baked data, e.g. the spiral field): gx0, gz0, then nx*nx heights, then nx*nx cover 0..1,
// with nx = M_NX and spacing M_SP from the meta.
layout(set = 0, binding = 6, std430) restrict readonly buffer TBuf { float t[]; } tb;

layout(push_constant, std430) uniform Params {
	vec4 org;      // buffer origin x, y, z (the MultiMeshInstance3D's position), tile size
	ivec4 tile;    // first small tile x, z; group (1 near); stride (1 near)
	ivec4 count;   // instances in this dispatch; instances per far small tile; seed salt; unused
	vec4 scale;    // far scale (1 near), unused...
} p;

// Meta layout (FoliagePlacer keeps the same indices).
#define M_MODE 0
#define M_NX 1
#define M_NZ 2
#define M_X0 3
#define M_Z0 4
#define M_SP 5
#define M_TMAX 6
#define M_SINK 7
#define M_CLUMPS 8
#define M_STRAYS 9
#define M_CLUMP_R 10
#define M_BLADE_H 11
#define M_BLADE_W 12
#define M_HVAR_LO 13
#define M_HVAR_HI 14
#define M_WVAR_LO 15
#define M_WVAR_HI 16
#define M_TILT 17
#define M_NFINE 18
#define M_CX 19
#define M_CZ 20
#define M_RAD_N 21
#define M_COVER_LO 22
#define M_COVER_HI 23
#define M_CY 24         // mode 1: the arena centre's height (the profile is relative to it)
#define M_FINE0 25      // per fine piece: x0, z0, sp, nx, nz, offset into fb

uint pcg(uint v) {
	uint s = v * 747796405u + 2891336453u;
	uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
	return (w >> 22u) ^ w;
}

// Uniform 0..1 from a tile, an instance and a stream index.
float rnd(ivec2 t, uint i, uint k) {
	uint v = pcg(uint(t.x) * 73856093u ^ uint(t.y) * 19349663u ^ uint(p.count.z));
	v = pcg(v ^ (i * 2654435761u));
	v = pcg(v ^ (k * 40503u + 0x9e3779b9u));
	return float(v & 0x00ffffffu) / 16777216.0;
}

float tri(float ha, float hb, float hc, float hd, float u, float v, bool flip) {
	if (!flip) {
		if (u + v <= 1.0) return ha + (hb - ha) * u + (hc - ha) * v;
		return hd + (hc - hd) * (1.0 - u) + (hb - hd) * (1.0 - v);
	}
	if (u >= v) return ha + (hb - ha) * u + (hd - hb) * v;
	return ha + (hc - ha) * v + (hd - hc) * u;
}

const float NAN_H = -1.0e30;

// CanyonGrass._height_at: a fine piece's triangles where one covers the point, else the coarse
// cell split as the cells file says; NAN_H off the terrain or on a cell steeper than the limit.
float height_grid(float x, float z) {
	float tmax = mb.m[M_TMAX];
	int nfine = int(mb.m[M_NFINE]);
	for (int k = 0; k < nfine; k++) {
		int b = M_FINE0 + k * 6;
		float fsp = mb.m[b + 2];
		float ffx = (x - mb.m[b]) / fsp;
		float ffz = (z - mb.m[b + 1]) / fsp;
		int fnx = int(mb.m[b + 3]);
		int fnz = int(mb.m[b + 4]);
		if (ffx >= 0.0 && ffz >= 0.0 && ffx < float(fnx - 1) && ffz < float(fnz - 1)) {
			int fi = int(floor(ffx));
			int fj = int(floor(ffz));
			int o = int(mb.m[b + 5]) + fj * fnx + fi;
			float a = fb.f[o], bb = fb.f[o + 1], c = fb.f[o + fnx], d = fb.f[o + fnx + 1];
			if (max(max(a, bb), max(c, d)) - min(min(a, bb), min(c, d)) > tmax * fsp) return NAN_H;
			return tri(a, bb, c, d, ffx - float(fi), ffz - float(fj), abs(a - d) < abs(bb - c));
		}
	}
	int nx = int(mb.m[M_NX]);
	int nz = int(mb.m[M_NZ]);
	float sp = mb.m[M_SP];
	float fx = (x - mb.m[M_X0]) / sp;
	float fz = (z - mb.m[M_Z0]) / sp;
	if (fx < 0.0 || fz < 0.0 || fx >= float(nx - 1) || fz >= float(nz - 1)) return NAN_H;
	int i = int(floor(fx));
	int j = int(floor(fz));
	int k = j * nx + i;
	float ha = hb.h[k], hbv = hb.h[k + 1], hc = hb.h[k + nx], hd = hb.h[k + nx + 1];
	if (max(max(ha, hbv), max(hc, hd)) - min(min(ha, hbv), min(hc, hd)) > tmax * sp) return NAN_H;
	bool flip = cb.c[k] == 1.0;
	return tri(ha, hbv, hc, hd, fx - float(i), fz - float(j), flip);
}

// CanyonGrass._mask_at: bilinear over the mask grid, clamped.
float mask_grid(float x, float z) {
	int nx = int(mb.m[M_NX]);
	int nz = int(mb.m[M_NZ]);
	float sp = mb.m[M_SP];
	float fx = (x - mb.m[M_X0]) / sp;
	float fz = (z - mb.m[M_Z0]) / sp;
	int i = clamp(int(floor(fx)), 0, nx - 2);
	int j = clamp(int(floor(fz)), 0, nz - 2);
	float u = clamp(fx - float(i), 0.0, 1.0);
	float v = clamp(fz - float(j), 0.0, 1.0);
	int k = j * nx + i;
	return mix(mix(ab.a[k], ab.a[k + 1], u), mix(ab.a[k + nx], ab.a[k + nx + 1], u), v);
}

// training_room_arena.gd profile_height: linear between the profile's samples.
float height_radial(float x, float z) {
	float r = length(vec2(x - mb.m[M_CX], z - mb.m[M_CZ]));
	int n = int(mb.m[M_RAD_N]);
	float cy = mb.m[M_CY];
	if (r <= ab.a[0]) return cy;
	if (r >= ab.a[n - 1]) return cy + hb.h[n - 1];
	int lo = 0;
	int hi = n - 1;
	while (hi - lo > 1) {
		int mid = (lo + hi) / 2;
		if (ab.a[mid] <= r) lo = mid; else hi = mid;
	}
	float u = (r - ab.a[lo]) / (ab.a[hi] - ab.a[lo]);
	return cy + mix(hb.h[lo], hb.h[hi], u);
}

float mask_radial(float x, float z) {
	float r = length(vec2(x - mb.m[M_CX], z - mb.m[M_CZ]));
	return (r >= mb.m[M_COVER_LO] && r <= mb.m[M_COVER_HI]) ? 1.0 : 0.0;
}

// Mode 2: the small tile's own block (see TBuf), cells split a-b-c / b-d-c like the streamed chunks.
float height_tile(uint s, float x, float z) {
	int n = int(mb.m[M_NX]);
	float sp = mb.m[M_SP];
	uint b = s * uint(2 + 2 * n * n);
	float fx = (x - tb.t[b]) / sp;
	float fz = (z - tb.t[b + 1u]) / sp;
	int i = clamp(int(floor(fx)), 0, n - 2);
	int j = clamp(int(floor(fz)), 0, n - 2);
	uint k = b + 2u + uint(j * n + i);
	float ha = tb.t[k], hbv = tb.t[k + 1u], hc = tb.t[k + uint(n)], hd = tb.t[k + uint(n) + 1u];
	if (max(max(ha, hbv), max(hc, hd)) - min(min(ha, hbv), min(hc, hd)) > mb.m[M_TMAX] * sp) return NAN_H;
	return tri(ha, hbv, hc, hd, fx - float(i), fz - float(j), false);
}

float mask_tile(uint s, float x, float z) {
	int n = int(mb.m[M_NX]);
	float sp = mb.m[M_SP];
	uint b = s * uint(2 + 2 * n * n);
	float fx = (x - tb.t[b]) / sp;
	float fz = (z - tb.t[b + 1u]) / sp;
	int i = clamp(int(floor(fx)), 0, n - 2);
	int j = clamp(int(floor(fz)), 0, n - 2);
	float u = clamp(fx - float(i), 0.0, 1.0);
	float v = clamp(fz - float(j), 0.0, 1.0);
	uint k = b + 2u + uint(n * n) + uint(j * n + i);
	return mix(mix(tb.t[k], tb.t[k + 1u], u), mix(tb.t[k + uint(n)], tb.t[k + uint(n) + 1u], u), v);
}

void write_zero(uint o) {
	for (int k = 0; k < 12; k++) outb.d[o + uint(k)] = 0.0;
}

void main() {
	uint gid = gl_GlobalInvocationID.x;
	if (gid >= uint(p.count.x)) return;
	uint o = gid * 12u;
	int group = p.tile.z;
	int stride = p.tile.w;
	float tile_m = p.org.w;
	// Which small tile, and which of its instances.
	uint per_small = uint(p.count.y);
	uint s = gid / per_small;
	uint j = gid % per_small;
	ivec2 t = ivec2(p.tile.x + int(s) % group, p.tile.y + int(s) / group);
	uint i = j;
	if (stride > 1) {
		uint off = uint(rnd(t, 0xffffu, 7u) * float(stride));
		i = j * uint(stride) + off;
	}
	int clumps = int(mb.m[M_CLUMPS]);
	int strays = int(mb.m[M_STRAYS]);
	if (i >= uint(clumps * 4 + strays)) { write_zero(o); return; }
	int mode = int(mb.m[M_MODE]);
	float x0 = float(t.x) * tile_m;
	float z0 = float(t.y) * tile_m;
	// The clump (or stray) this instance belongs to, and its centre.
	uint cid;
	uint member;
	int k;
	if (i < uint(clumps * 4)) {
		cid = i / 4u;
		member = i % 4u;
		k = 2 + int(min(rnd(t, cid, 1u) * 3.0, 2.0));
	} else {
		cid = uint(clumps) + (i - uint(clumps * 4));
		member = 0u;
		k = 1;
	}
	if (int(member) >= k) { write_zero(o); return; }
	float px = x0 + rnd(t, cid, 2u) * tile_m;
	float pz = z0 + rnd(t, cid, 3u) * tile_m;
	float mk = mode == 0 ? mask_grid(px, pz) : (mode == 1 ? mask_radial(px, pz) : mask_tile(s, px, pz));
	// A grid ground may also carry a radial cover rule (COVER_HI > 0: the Training Room's shaped bowl, whose grass
	// stops exactly at the curb and the plateau's edge); grids without one (the canyon) leave COVER_HI at 0.
	if (mode == 0 && mb.m[M_COVER_HI] > 0.0) mk *= mask_radial(px, pz);
	if (!(rnd(t, cid, 4u) < mk)) { write_zero(o); return; }
	float qx = px;
	float qz = pz;
	uint tuft = cid * 4u + member;
	if (k > 1) {
		float ang = rnd(t, tuft, 5u) * 6.2831853;
		float rad = mb.m[M_CLUMP_R] * sqrt(rnd(t, tuft, 6u));
		qx += cos(ang) * rad;
		qz += sin(ang) * rad;
	}
	float gy = mode == 0 ? height_grid(qx, qz) : (mode == 1 ? height_radial(qx, qz) : height_tile(s, qx, qz));
	if (gy < -1.0e29) { write_zero(o); return; }
	float hgt = mb.m[M_BLADE_H] * mix(mb.m[M_HVAR_LO], mb.m[M_HVAR_HI], rnd(t, tuft, 8u)) * p.scale.x;
	float wid = mb.m[M_BLADE_W] * mix(mb.m[M_WVAR_LO], mb.m[M_WVAR_HI], rnd(t, tuft, 9u)) * p.scale.x;
	float yaw = rnd(t, tuft, 10u) * 6.2831853;
	float tilt = mb.m[M_TILT] * sqrt(rnd(t, tuft, 11u));
	float tdir = rnd(t, tuft, 12u) * 6.2831853;
	// up = Basis(axis (cos tdir, 0, sin tdir), tilt) * UP, as _grow.
	vec3 ax = vec3(cos(tdir), 0.0, sin(tdir));
	vec3 up = vec3(0.0, cos(tilt), 0.0) + cross(ax, vec3(0.0, 1.0, 0.0)) * sin(tilt);
	up = normalize(up);
	vec3 ref = vec3(cos(yaw), 0.0, sin(yaw));
	vec3 xax = normalize(ref - up * dot(up, ref));
	vec3 zax = cross(up, xax);
	vec3 org = vec3(qx - p.org.x, gy - mb.m[M_SINK] - p.org.y, qz - p.org.z);
	outb.d[o] = xax.x * wid; outb.d[o + 1u] = up.x * hgt; outb.d[o + 2u] = zax.x * wid; outb.d[o + 3u] = org.x;
	outb.d[o + 4u] = xax.y * wid; outb.d[o + 5u] = up.y * hgt; outb.d[o + 6u] = zax.y * wid; outb.d[o + 7u] = org.y;
	outb.d[o + 8u] = xax.z * wid; outb.d[o + 9u] = up.z * hgt; outb.d[o + 10u] = zax.z * wid; outb.d[o + 11u] = org.z;
}
