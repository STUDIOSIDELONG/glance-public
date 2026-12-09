## [TERRAIN-SHAPER 2026-12-09] One shared way to turn a plain floor plan into natural ground.
##
## Owner's ask: "a method of taking a very basic floor plan of where natural terrain is, and then applying a degree
## of realism to its shaping", spread to every map. A map hands over its plan as a height function (a revolved
## profile, a blockout, a baked grid: anything that answers "how high here") plus the places that must stay exactly
## as planned (an arena floor, paths, structure footprints, the ring a wall sits on). The shaper returns ONE
## heightfield, and everything that stands on the ground reads that same field: the render mesh, its collision (the
## same triangles), the grass placer (CPU and GPU), tree seating, the ground contract. So nothing floats and nothing
## sinks, because there is only one ground.
##
## What it adds, in order (each step reads the result of the last; constants hold the tuning, see DESIGN_VALUES
## "Terrain shaper"):
##   1. MOUNDS    broad domain-warped swells, so flat ground rolls instead of reading as a lathe surface.
##   2. SHELVES   soft benches across slopes (terracettes): treads with rounded risers, only on mid slopes and only in
##                patches, with wandering lines, so they never become the contour-parallel rows the canyon audit
##                failed (docs/TERRAIN_SCULPTING.md, "no floor(h/step) on raw height": the step input here is warped
##                and gated, never the raw plan height).
##   3. SCOOPS    erosion: water's flow is routed over the ground (multi-direction, so lines follow the land, not
##                the grid axes) and the ground is lowered where flow x slope is high (stream power), widened into
##                concave runnels: the owner's "scoops".
##   4. SETTLE    loose ground slides until no added slope is steeper than the settle angle (thermal talus), which
##                also keeps footing for combat. The plan's own slopes are never cut back.
##   5. ROUGH     fine two-octave roughness, under the scale of a footstep's worry but over the scale a lawn hides.
## Every step is scaled by `freedom` (0 = keep as planned, 1 = nature may move it), feathered from the keep zones, so a
## kept zone matches its plan EXACTLY and the shaped ground meets it without a lip.
##
## Deterministic: integer-seeded noise, fixed iteration order, no time or threads. Every peer and every run builds the
## same ground from the same plan, so nothing here is synced. Built once at load (or bake time); never per frame.
## Use through a preload const (no class_name: new class names rewrite the editor's class cache mid-session).
extends RefCounted

const _Sw = preload("res://addons/glance_commons/core/dev/switches.gd")
## Switch (`switch natural_ground off`, then `reload map`): the shape is baked at load, so a flip shows on the next
## load. Off = every map using the shaper builds its plain plan, as before the shaper.
const NATURAL_GROUND_ENABLED := true
const _SW_DOC := "Natural ground: plans shaped with mounds, shelves, scoops, settle and roughness (core/world/terrain_shaper.gd); reload map to see a flip"


## Whether maps shape their plans this load (registers the switch on first ask).
static func enabled() -> bool:
	return _Sw.define(&"natural_ground", NATURAL_GROUND_ENABLED, "terrain", _SW_DOC, Callable(), "needs-testing")

## ---- default tuning (a map overrides any of these through `params`) ----
## Mounds: amplitude is the swell's half-range (two-sided, metres); wavelength is the swells' spacing.
const MOUND_AMP := 1.0
const MOUND_WAVE := 48.0
## Domain warp bends the mounds so they don't sit on a noise lattice.
const WARP_AMP := 9.0
const WARP_WAVE := 70.0
## Shelves: tread spacing in height; how far a tread flattens its slope (0..1); riser share of each step.
const SHELF_STEP := 2.4
const SHELF_STRENGTH := 0.55
const SHELF_RISER := 0.55
## Slopes (degrees) where shelves fade in, are full, and fade out again; flat ground and steep faces get none.
const SHELF_SLOPE_DEG := Vector4(6.0, 11.0, 20.0, 27.0)
## Shelves come in patches this far apart; PATCH_COVER is the share of a slope that carries them.
const SHELF_PATCH_WAVE := 46.0
const SHELF_PATCH_COVER := 0.5
## Shelf lines wander this share of a step up and down along their length.
const SHELF_WANDER := 0.45
## Scoops: how deep the deepest runnel cuts, how wide it is (metres, each side), and the stream power (catchment
## metres x slope) where a runnel reaches about two thirds of its depth. SCOOP_START is the stream power below which
## nothing cuts, so open slope stays smooth and only gathered water carves.
const SCOOP_DEPTH := 0.9
const SCOOP_WIDTH := 3.0
const SCOOP_POWER := 4.0
const SCOOP_START := 1.0
## Settle: no slope the shaper ADDED may stand steeper than this; passes of the talus slide.
const SETTLE_DEG := 30.0
const SETTLE_PASSES := 3
## Roughness: half-range in metres and wavelength.
const ROUGH_AMP := 0.1
const ROUGH_WAVE := 7.0


## Grid: vertex (i, j) sits at (x0 + i * sp, z0 + j * sp), in the owner's local frame.
var x0 := 0.0
var z0 := 0.0
var sp := 1.0
var nx := 0
var nz := 0
## The plan, how free each vertex is (0 = keep as planned, 1 = fully shaped), and the shaped result.
var base := PackedFloat32Array()
var freedom := PackedFloat32Array()
var h := PackedFloat32Array()
## 1 = the plan has ground at this vertex. A cell draws only when all four corners have ground.
var valid := PackedByteArray()
## Per cell (i, j) at j * nx + i: 1 = split a-d (a-b-d / a-d-c), 0 = split b-c (a-b-c / b-d-c); the same rule and
## layout as canyon_grass.gd `_cells` and foliage_place.glsl, so blades stand on the drawn triangles.
var flip := PackedByteArray()
## Tuning overrides, by constant name (e.g. {"MOUND_AMP": 1.5}).
var params := {}
var stats := {}


func setup(origin_x: float, origin_z: float, spacing: float, count_x: int, count_z: int) -> void:
	x0 = origin_x
	z0 = origin_z
	sp = spacing
	nx = count_x
	nz = count_z
	var n := nx * nz
	base.resize(n)
	freedom.resize(n)
	freedom.fill(1.0)
	valid.resize(n)
	valid.fill(1)


## The plan: fn(x, z) -> height, NAN where the plan has no ground.
func fill_base(fn: Callable) -> void:
	for j in nz:
		var z := z0 + j * sp
		for i in nx:
			var k := j * nx + i
			var y: float = fn.call(x0 + i * sp, z)
			if is_nan(y):
				valid[k] = 0
				base[k] = 0.0
			else:
				base[k] = y


# ---- keep zones (freedom = 0 inside, eased back to 1 over `feather` metres) ----

## Keep a disc as planned.
func keep_circle(cx: float, cz: float, r: float, feather: float) -> void:
	_keep_radial(cx, cz, r, feather, 1.0)


## Keep everything beyond a radius as planned (a map's outer ring: walls, the far land's join).
func keep_outside_circle(cx: float, cz: float, r: float, feather: float) -> void:
	_keep_radial(cx, cz, r, feather, -1.0)


## The two round zones without a Callable per vertex (they are the common case and the cost is per vertex).
func _keep_radial(cx: float, cz: float, r: float, feather: float, sgn: float) -> void:
	var inv := 1.0 / maxf(feather, 0.001)
	for j in nz:
		var dz := z0 + j * sp - cz
		for i in nx:
			var k := j * nx + i
			if freedom[k] <= 0.0:
				continue
			var dx := x0 + i * sp - cx
			var t := clampf(sgn * (sqrt(dx * dx + dz * dz) - r) * inv, 0.0, 1.0)
			freedom[k] = minf(freedom[k], t * t * (3.0 - 2.0 * t))


## Keep a polyline corridor (a path, a rail, a wall's footing) as planned; half_width each side.
func keep_path(points: PackedVector2Array, half_width: float, feather: float) -> void:
	_keep_by(func(x: float, z: float) -> float:
		var p := Vector2(x, z)
		var best := INF
		for s in points.size() - 1:
			best = minf(best, p.distance_to(Geometry2D.get_closest_point_to_segment(p, points[s], points[s + 1])))
		return best - half_width, feather)


## Keep a rectangular footprint (a house, a platform), yaw in radians round +Y.
func keep_rect(centre: Vector2, half: Vector2, yaw: float, feather: float) -> void:
	var c := cos(yaw)
	var s := sin(yaw)
	_keep_by(func(x: float, z: float) -> float:
		var dx := x - centre.x
		var dz := z - centre.y
		var q := Vector2(absf(dx * c - dz * s), absf(dx * s + dz * c)) - half
		return Vector2(maxf(q.x, 0.0), maxf(q.y, 0.0)).length() + minf(maxf(q.x, q.y), 0.0), feather)


## d(x, z) = signed distance outside the zone (<= 0 inside). Smoothstep ease so the shaped ground leaves the plan
## with zero slope change at the zone's edge (no crease).
func _keep_by(d: Callable, feather: float) -> void:
	var fe := maxf(feather, 0.001)
	for j in nz:
		var z := z0 + j * sp
		for i in nx:
			var k := j * nx + i
			if freedom[k] <= 0.0:
				continue
			var t := clampf(float(d.call(x0 + i * sp, z)) / fe, 0.0, 1.0)
			freedom[k] = minf(freedom[k], t * t * (3.0 - 2.0 * t))


# ---- shaping -----------------------------------------------------------------

static var _consts: Dictionary = {}


## A tuning value: the map's override, else the constant of that name.
func _p(key: String) -> float:
	if params.has(key):
		return float(params[key])
	if _consts.is_empty():
		_consts = (get_script() as Script).get_script_constant_map()
	return float(_consts[key])


## Run every step. Pure function of (plan, keep zones, params, seed), so its result is cached on disk under that
## fingerprint (CACHE_DIR): a later load with the same inputs reads the shaped heights instead of re-running the
## erosion. Any change to the plan, a keep zone, a tuning value, the seed or VERSION misses the cache and re-shapes;
## a stale file can never be read.
func shape(seed: int) -> void:
	var t0 := Time.get_ticks_usec()
	h = base.duplicate()
	var n := nx * nz
	if not enabled():
		_build_flips()
		stats = {"off": true}
		return
	var key := fingerprint(seed)
	if _read_cache(key):
		_build_flips()
		stats["cached"] = true
		stats["ms_total"] = (Time.get_ticks_usec() - t0) / 1000.0
		return
	var tm := Time.get_ticks_usec()
	_mounds(seed)
	stats["ms_mounds"] = (Time.get_ticks_usec() - tm) / 1000.0
	tm = Time.get_ticks_usec()
	_shelves(seed)
	stats["ms_shelves"] = (Time.get_ticks_usec() - tm) / 1000.0
	tm = Time.get_ticks_usec()
	_scoops()
	stats["ms_scoops"] = (Time.get_ticks_usec() - tm) / 1000.0
	tm = Time.get_ticks_usec()
	_settle()
	stats["ms_settle"] = (Time.get_ticks_usec() - tm) / 1000.0
	tm = Time.get_ticks_usec()
	_rough(seed)
	stats["ms_rough"] = (Time.get_ticks_usec() - tm) / 1000.0
	# Kept vertices are the plan, bit for bit (float noise could leave 1e-7 behind).
	for k in n:
		if freedom[k] <= 0.0:
			h[k] = base[k]
	_build_flips()
	stats["ms_total"] = (Time.get_ticks_usec() - t0) / 1000.0
	_measure()
	_write_cache(key)


## Bump when the shaping maths change meaning, so every cached field re-shapes.
const VERSION := 1
## Shaped fields cached per fingerprint (user data, never the project tree: a cache file there would be one more
## thing in his git status and his editor's import).
const CACHE_DIR := "user://terrain_shaper"


## Hash of everything shape() reads.
func fingerprint(seed: int) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(var_to_bytes([VERSION, seed, x0, z0, sp, nx, nz, params, _consts_snapshot()]))
	ctx.update(base.to_byte_array())
	ctx.update(freedom.to_byte_array())
	ctx.update(valid)
	return ctx.finish().hex_encode().substr(0, 32)


func _consts_snapshot() -> Dictionary:
	if _consts.is_empty():
		_consts = (get_script() as Script).get_script_constant_map()
	var d := {}
	for k in _consts:
		var c = _consts[k]
		if c is float or c is int or c is Vector4:
			d[k] = c
	return d


func _read_cache(key: String) -> bool:
	var f := FileAccess.open("%s/%s.bin" % [CACHE_DIR, key], FileAccess.READ)
	if f == null:
		return false
	var buf := f.get_buffer(f.get_length())
	f.close()
	if buf.size() != h.size() * 4:
		return false
	h = buf.to_float32_array()
	return true


func _write_cache(key: String) -> void:
	DirAccess.make_dir_recursive_absolute(CACHE_DIR)
	var f := FileAccess.open("%s/%s.bin" % [CACHE_DIR, key], FileAccess.WRITE)
	if f == null:
		return
	f.store_buffer(h.to_byte_array())
	f.close()


func _noise(seed: int, wave: float, octaves: int) -> FastNoiseLite:
	var nz_ := FastNoiseLite.new()
	nz_.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	nz_.seed = seed
	nz_.frequency = 1.0 / wave
	nz_.fractal_type = FastNoiseLite.FRACTAL_FBM if octaves > 1 else FastNoiseLite.FRACTAL_NONE
	nz_.fractal_octaves = octaves
	nz_.fractal_gain = 0.5
	return nz_


func _mounds(seed: int) -> void:
	var amp := _p("MOUND_AMP")
	if amp <= 0.0:
		return
	var m := _noise(seed, _p("MOUND_WAVE"), 3)
	var wx := _noise(seed + 101, _p("WARP_WAVE"), 2)
	var wz := _noise(seed + 202, _p("WARP_WAVE"), 2)
	var wa := _p("WARP_AMP")
	for j in nz:
		var z := z0 + j * sp
		for i in nx:
			var k := j * nx + i
			var f := freedom[k]
			if f <= 0.0 or valid[k] == 0:
				continue
			var x := x0 + i * sp
			var qx := x + wa * wx.get_noise_2d(x, z)
			var qz := z + wa * wz.get_noise_2d(x, z)
			h[k] += amp * f * m.get_noise_2d(qx, qz)


func _shelves(seed: int) -> void:
	var strength := _p("SHELF_STRENGTH")
	var step := _p("SHELF_STEP")
	if strength <= 0.0 or step <= 0.0:
		return
	var riser := clampf(_p("SHELF_RISER"), 0.05, 0.95)
	var band: Vector4 = params.get("SHELF_SLOPE_DEG", SHELF_SLOPE_DEG)
	var s0 := tan(deg_to_rad(band.x)); var s1 := tan(deg_to_rad(band.y))
	var s2 := tan(deg_to_rad(band.z)); var s3 := tan(deg_to_rad(band.w))
	var cover := _p("SHELF_PATCH_COVER")
	var wander := _p("SHELF_WANDER")
	var patch := _noise(seed + 303, _p("SHELF_PATCH_WAVE"), 2)
	var wn := _noise(seed + 404, _p("SHELF_PATCH_WAVE") * 0.5, 2)
	# The terrace profile's mean offset over one step, so shelving moves no ground up or down on average.
	var mean := 0.0
	for q in 64:
		var f := (q + 0.5) / 64.0
		mean += (_tread(f, riser) - f) / 64.0
	var src := h.duplicate()
	var dlt := PackedFloat32Array()
	dlt.resize(nx * nz)
	for j in range(1, nz - 1):
		var z := z0 + j * sp
		for i in range(1, nx - 1):
			var k := j * nx + i
			var fr := freedom[k]
			if fr <= 0.0 or valid[k] == 0:
				continue
			# The PLAN's slope picks where shelves go: the shaped mounds only move where they land.
			var gx := (base[k + 1] - base[k - 1]) / (2.0 * sp)
			var gz := (base[k + nx] - base[k - nx]) / (2.0 * sp)
			var s := sqrt(gx * gx + gz * gz)
			var sw := _ramp(s, s0, s1) * (1.0 - _ramp(s, s2, s3))
			if sw <= 0.0:
				continue
			var x := x0 + i * sp
			var pw := _ramp(0.5 + 0.5 * patch.get_noise_2d(x, z), 1.0 - cover - 0.12, 1.0 - cover + 0.12)
			if pw <= 0.0:
				continue
			var w := (src[k] + wander * step * wn.get_noise_2d(x, z)) / step
			var f := w - floorf(w)
			dlt[k] = (_tread(f, riser) - f - mean) * step * strength * sw * pw * fr
	# A riser is only a cell or two wide on the grid: soften the shelf field over a cell first, or its edge aliases
	# into the zigzag the grid would draw (the owner's "sawtooth").
	dlt = _blur(_blur(dlt, 1), 1)
	for k in nx * nz:
		h[k] += dlt[k]


## One step of a terrace, 0..1 in, 0..1 out: flat tread, then a riser rounded at both ends (smoothstep).
static func _tread(f: float, riser: float) -> float:
	var t := clampf((f - (1.0 - riser)) / riser, 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func _ramp(v: float, a: float, b: float) -> float:
	var t := clampf((v - a) / maxf(b - a, 1e-6), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


## Stream-power runnels. Flow is routed from every vertex to all its lower neighbours in proportion to the drop
## (multi-direction: lines follow the land instead of the grid's 8 compass directions), highest first. Order comes
## from a counting sort on quantised height: O(n) and identical on every machine.
func _scoops() -> void:
	var depth := _p("SCOOP_DEPTH")
	if depth <= 0.0:
		return
	var n := nx * nz
	var lo := INF
	var hi := -INF
	for k in n:
		if valid[k] == 1:
			lo = minf(lo, h[k])
			hi = maxf(hi, h[k])
	if hi <= lo:
		return
	const BUCKETS := 65536
	var scale := (BUCKETS - 1) / (hi - lo)
	var count := PackedInt32Array()
	count.resize(BUCKETS + 1)
	var key := PackedInt32Array()
	key.resize(n)
	for k in n:
		var b := int((h[k] - lo) * scale) if valid[k] == 1 else 0
		key[k] = b
		count[b + 1] += 1
	for b in BUCKETS:
		count[b + 1] += count[b]
	var order := PackedInt32Array()
	order.resize(n)
	for k in n:
		order[count[key[k]]] = k
		count[key[k]] += 1
	var area := PackedFloat32Array()
	area.resize(n)
	area.fill(sp * sp)
	var offs := PackedInt32Array([-1, 1, -nx, nx, -nx - 1, -nx + 1, nx - 1, nx + 1])
	var dist := PackedFloat32Array([sp, sp, sp, sp, sp * 1.41421356, sp * 1.41421356, sp * 1.41421356, sp * 1.41421356])
	var slope := PackedFloat32Array()
	slope.resize(n)
	var wts := PackedFloat32Array()
	wts.resize(8)
	for q in range(n - 1, -1, -1):
		var k := order[q]
		if valid[k] == 0:
			continue
		var i := k % nx
		var j := k / nx
		if i == 0 or j == 0 or i == nx - 1 or j == nz - 1:
			continue
		var tot := 0.0
		var steep := 0.0
		for d in 8:
			var m := k + offs[d]
			var w := 0.0
			if valid[m] == 1:
				var g := (h[k] - h[m]) / dist[d]
				if g > 0.0:
					# Weight = drop gradient^4: flow gathers into the swales between mounds (a low exponent spreads it
					# evenly down a smooth bowl, which only lowers a ring instead of cutting runnels).
					var g2 := g * g
					w = g2 * g2
					steep = maxf(steep, g)
			wts[d] = w
			tot += w
		slope[k] = steep
		if tot <= 0.0:
			continue
		var a := area[k] / tot
		for d in 8:
			if wts[d] > 0.0:
				area[offs[d] + k] += a * wts[d]
	# Stream power -> cut, saturating so the biggest catchments don't trench.
	var power := _p("SCOOP_POWER")
	var start := _p("SCOOP_START")
	var sp_pow := PackedFloat32Array()
	sp_pow.resize(n)
	for k in n:
		sp_pow[k] = sqrt(area[k]) * slope[k]
	# Only flow gathered MORE than its surroundings cuts (power minus its local mean): a runnel, not a lowered band
	# wherever the whole slope drains the same way.
	var r_bg := maxi(2, roundi(4.0 * _p("SCOOP_WIDTH") / sp))
	var bg := _blur(sp_pow, r_bg)
	var cut := PackedFloat32Array()
	cut.resize(n)
	var peak := 0.0
	for k in n:
		if valid[k] == 0 or freedom[k] <= 0.0:
			continue
		var e := maxf(sp_pow[k] - bg[k] - start, 0.0) / power
		cut[k] = depth * (1.0 - exp(-e))
		peak = maxf(peak, cut[k])
	# Widen each line into a concave scoop: two box blurs = a soft tent, rounded by the second pass.
	var r := maxi(1, roundi(_p("SCOOP_WIDTH") / sp))
	cut = _blur(_blur(cut, r), r)
	for k in n:
		if valid[k] == 1:
			h[k] -= cut[k] * freedom[k]
	stats["scoop_peak"] = peak


## Separable box blur, radius r vertices, both axes; edges clamp.
func _blur(src: PackedFloat32Array, r: int) -> PackedFloat32Array:
	var tmp := PackedFloat32Array()
	tmp.resize(src.size())
	var out := PackedFloat32Array()
	out.resize(src.size())
	var inv := 1.0 / (2 * r + 1)
	for j in nz:
		var row := j * nx
		var acc := 0.0
		for i in range(-r, r + 1):
			acc += src[row + clampi(i, 0, nx - 1)]
		for i in nx:
			tmp[row + i] = acc * inv
			acc += src[row + mini(i + r + 1, nx - 1)] - src[row + maxi(i - r, 0)]
	for i in nx:
		var acc := 0.0
		for j in range(-r, r + 1):
			acc += tmp[clampi(j, 0, nz - 1) * nx + i]
		for j in nz:
			out[j * nx + i] = acc * inv
			acc += tmp[mini(j + r + 1, nz - 1) * nx + i] - tmp[maxi(j - r, 0) * nx + i]
	return out


## Thermal talus: where the shaped drop between two neighbours is steeper than the settle angle AND steeper than the
## plan's own drop there, a share of the excess slides down. The plan's slopes are the floor of the limit, so an
## authored rim is never shaved; only what the shaper added settles.
func _settle() -> void:
	var tal := tan(deg_to_rad(_p("SETTLE_DEG"))) * sp
	var passes := int(_p("SETTLE_PASSES"))
	var moved := 0.0
	for _pass in passes:
		for j in range(0, nz):
			for i in range(0, nx):
				var k := j * nx + i
				if valid[k] == 0 or freedom[k] <= 0.0:
					continue
				for d in 2:
					var m := k + (1 if d == 0 else nx)
					if (d == 0 and i == nx - 1) or (d == 1 and j == nz - 1) or valid[m] == 0:
						continue
					var dh := h[k] - h[m]
					var lim := maxf(tal, absf(base[k] - base[m]) + 0.02 * sp)
					var ex := absf(dh) - lim
					if ex <= 0.0:
						continue
					var share := 0.25 * ex * minf(freedom[k], freedom[m])
					if dh > 0.0:
						h[k] -= share; h[m] += share
					else:
						h[k] += share; h[m] -= share
					moved += share
	stats["settle_moved_m"] = moved


func _rough(seed: int) -> void:
	var amp := _p("ROUGH_AMP")
	if amp <= 0.0:
		return
	var r := _noise(seed + 505, _p("ROUGH_WAVE"), 2)
	for j in nz:
		var z := z0 + j * sp
		for i in nx:
			var k := j * nx + i
			if freedom[k] > 0.0 and valid[k] == 1:
				h[k] += amp * freedom[k] * r.get_noise_2d(x0 + i * sp, z)


## Each cell split along its closer-in-height diagonal (the fine-piece rule in canyon_grass.gd), so the drawn and
## collided triangles hug ridges and runnels instead of cutting across them.
func _build_flips() -> void:
	flip.resize(nx * nz)
	flip.fill(0)
	for j in nz - 1:
		for i in nx - 1:
			var k := j * nx + i
			flip[k] = 1 if absf(h[k] - h[k + nx + 1]) < absf(h[k + 1] - h[k + nx]) else 0


## Gate numbers for the report: how far the ground moved and how steep the shaper made it (combat footing).
func _measure() -> void:
	var moved := 0.0
	var peak := 0.0
	var count := 0
	var added_steep := 0
	var tal := tan(deg_to_rad(_p("SETTLE_DEG")))
	for j in range(1, nz - 1):
		for i in range(1, nx - 1):
			var k := j * nx + i
			if valid[k] == 0 or freedom[k] <= 0.0:
				continue
			var d := absf(h[k] - base[k])
			moved += d
			peak = maxf(peak, d)
			count += 1
			var s := Vector2(h[k + 1] - h[k - 1], h[k + nx] - h[k - nx]).length() / (2.0 * sp)
			var sb := Vector2(base[k + 1] - base[k - 1], base[k + nx] - base[k - nx]).length() / (2.0 * sp)
			if s > maxf(tal, sb) + 0.05:
				added_steep += 1
	stats["mean_move_m"] = moved / maxf(count, 1)
	stats["peak_move_m"] = peak
	stats["shaped_vertices"] = count
	stats["added_steep_share"] = float(added_steep) / maxf(count, 1)


# ---- sampling (pure reads: safe from worker threads once shape() has run) ----

## Ground height at local (x, z) on the drawn triangles; NAN off the grid, on a cell without ground, or (tmax > 0)
## on a cell steeper than tmax (the grass rule: no blades on a face).
func height_at(x: float, z: float, tmax: float = 0.0) -> float:
	var fx := (x - x0) / sp
	var fz := (z - z0) / sp
	if fx < 0.0 or fz < 0.0 or fx >= nx - 1 or fz >= nz - 1:
		return NAN
	var i := floori(fx)
	var j := floori(fz)
	var k := j * nx + i
	if valid[k] == 0 or valid[k + 1] == 0 or valid[k + nx] == 0 or valid[k + nx + 1] == 0:
		return NAN
	var a := h[k]; var b := h[k + 1]; var c := h[k + nx]; var d := h[k + nx + 1]
	if tmax > 0.0 and maxf(maxf(a, b), maxf(c, d)) - minf(minf(a, b), minf(c, d)) > tmax * sp:
		return NAN
	return tri(a, b, c, d, fx - i, fz - j, flip[k] == 1)


## The placer's triangle rule (foliage_place.glsl tri, canyon_grass.gd _tri), kept identical.
static func tri(ha: float, hb: float, hc: float, hd: float, u: float, v: float, flipped: bool) -> float:
	if not flipped:
		if u + v <= 1.0:
			return ha + (hb - ha) * u + (hc - ha) * v
		return hd + (hc - hd) * (1.0 - u) + (hb - hd) * (1.0 - v)
	if u >= v:
		return ha + (hb - ha) * u + (hd - hb) * v
	return ha + (hc - ha) * v + (hd - hc) * u


## Smooth vertex normal (central differences), the one the mesh is shaded with.
func normal_at_vertex(i: int, j: int) -> Vector3:
	var k := j * nx + i
	var l := h[k - 1] if i > 0 else h[k]
	var r := h[k + 1] if i < nx - 1 else h[k]
	var u := h[k - nx] if j > 0 else h[k]
	var d := h[k + nx] if j < nz - 1 else h[k]
	var sx := sp * (2.0 if i > 0 and i < nx - 1 else 1.0)
	var sz := sp * (2.0 if j > 0 and j < nz - 1 else 1.0)
	return Vector3(-(r - l) / sx, 1.0, -(d - u) / sz).normalized()


## Normal at local (x, z), bilinear over vertex normals (blade roots, seating).
func normal_at(x: float, z: float) -> Vector3:
	var fx := clampf((x - x0) / sp, 0.0, nx - 1.001)
	var fz := clampf((z - z0) / sp, 0.0, nz - 1.001)
	var i := floori(fx)
	var j := floori(fz)
	var u := fx - i
	var v := fz - j
	return (normal_at_vertex(i, j).lerp(normal_at_vertex(i + 1, j), u)).lerp(
			normal_at_vertex(i, j + 1).lerp(normal_at_vertex(i + 1, j + 1), u), v).normalized()


## Seat height for something with a footprint radius (a trunk's flare, a post): the lowest ground under its rim, so
## its downhill side never stands off the ground. NAN off the ground.
func seat_at(x: float, z: float, radius: float) -> float:
	var y := height_at(x, z)
	if is_nan(y) or radius <= 0.0:
		return y
	for q in 8:
		var a := TAU * q / 8.0
		var yq := height_at(x + cos(a) * radius, z + sin(a) * radius)
		if not is_nan(yq):
			y = minf(y, yq)
	return y


# ---- meshes --------------------------------------------------------------------

## The shaped ground as chunk meshes (each chunk_cells x chunk_cells cells, so the renderer can cull what's off
## screen). keep_cell(i, j) -> bool drops cells the map doesn't want (under a floor). With clip_r > 0 every cell is
## clipped to the disc of that radius round (clip_cx, clip_cz): whole cells inside, none outside, and cut triangles on
## the edge, so a round map ends on a true circle instead of the grid's staircase. Indexed: a chunk's grid vertices
## are shared by its cells. Returns the non-empty chunk meshes.
func build_meshes(chunk_cells: int, keep_cell: Callable = Callable(), clip_cx := 0.0, clip_cz := 0.0,
		clip_r := 0.0, uv_scale := 0.25) -> Array:
	var out: Array = []
	var cxn := ceili(float(nx - 1) / chunk_cells)
	var czn := ceili(float(nz - 1) / chunk_cells)
	var nrm := vertex_normals()
	var r2 := clip_r * clip_r
	# Per vertex: inside the clip disc?
	var inside := PackedByteArray()
	inside.resize(nx * nz)
	for j in nz:
		var dz := z0 + j * sp - clip_cz
		for i in nx:
			var dx := x0 + i * sp - clip_cx
			inside[j * nx + i] = 1 if clip_r <= 0.0 or dx * dx + dz * dz <= r2 else 0
	var remap := PackedInt32Array()
	remap.resize(nx * nz)
	for cj in czn:
		for ci in cxn:
			var v := PackedVector3Array()
			var n := PackedVector3Array()
			var idx := PackedInt32Array()
			remap.fill(-1)
			var i0 := ci * chunk_cells
			var j0 := cj * chunk_cells
			for j in range(j0, mini(j0 + chunk_cells, nz - 1)):
				for i in range(i0, mini(i0 + chunk_cells, nx - 1)):
					var k := j * nx + i
					if valid[k] == 0 or valid[k + 1] == 0 or valid[k + nx] == 0 or valid[k + nx + 1] == 0:
						continue
					var ins := inside[k] + inside[k + 1] + inside[k + nx] + inside[k + nx + 1]
					if ins == 0:
						continue
					if keep_cell.is_valid() and not keep_cell.call(i, j):
						continue
					var fl := flip[k] == 1
					if ins == 4:
						var ka := _vref(k, remap, v, n, nrm)
						var kb := _vref(k + 1, remap, v, n, nrm)
						var kc := _vref(k + nx, remap, v, n, nrm)
						var kd := _vref(k + nx + 1, remap, v, n, nrm)
						if fl:
							idx.append(ka); idx.append(kb); idx.append(kd)
							idx.append(ka); idx.append(kd); idx.append(kc)
						else:
							idx.append(ka); idx.append(kb); idx.append(kc)
							idx.append(kb); idx.append(kd); idx.append(kc)
						continue
					if fl:
						_clip_tri(k, k + 1, k + nx + 1, nrm, inside, clip_cx, clip_cz, clip_r, v, n, idx)
						_clip_tri(k, k + nx + 1, k + nx, nrm, inside, clip_cx, clip_cz, clip_r, v, n, idx)
					else:
						_clip_tri(k, k + 1, k + nx, nrm, inside, clip_cx, clip_cz, clip_r, v, n, idx)
						_clip_tri(k + 1, k + nx + 1, k + nx, nrm, inside, clip_cx, clip_cz, clip_r, v, n, idx)
			if idx.is_empty():
				continue
			var uv := PackedVector2Array()
			var uv2 := PackedVector2Array()
			uv.resize(v.size())
			uv2.resize(v.size())
			for q in v.size():
				uv2[q] = Vector2(v[q].x, v[q].z)   # metres, for anything laid in world units
				uv[q] = uv2[q] * uv_scale
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = v
			arrays[Mesh.ARRAY_NORMAL] = n
			arrays[Mesh.ARRAY_TEX_UV] = uv
			arrays[Mesh.ARRAY_TEX_UV2] = uv2
			arrays[Mesh.ARRAY_INDEX] = idx
			var m := ArrayMesh.new()
			m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			out.append(m)
	return out


## A grid vertex's index in the chunk being built, adding it on first use.
func _vref(g: int, remap: PackedInt32Array, v: PackedVector3Array, n: PackedVector3Array, nrm: PackedVector3Array) -> int:
	var q := remap[g]
	if q < 0:
		q = v.size()
		remap[g] = q
		v.append(Vector3(x0 + (g % nx) * sp, h[g], z0 + (g / nx) * sp))
		n.append(nrm[g])
	return q


## Every vertex's smooth normal (normal_at_vertex), in one pass.
func vertex_normals() -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(nx * nz)
	var inv2 := 1.0 / (2.0 * sp)
	for j in nz:
		for i in nx:
			var k := j * nx + i
			if i == 0 or j == 0 or i == nx - 1 or j == nz - 1:
				out[k] = normal_at_vertex(i, j)
				continue
			out[k] = Vector3((h[k - 1] - h[k + 1]) * inv2, 1.0, (h[k - nx] - h[k + nx]) * inv2).normalized()
	return out


## One edge triangle clipped to the disc: Sutherland-Hodgman against the tangent half-plane at the triangle's own
## bearing (the circle's sag across one 1-2 m cell is millimetres). Its vertices are its own (not shared), which is
## invisible: positions and normals match the neighbours' exactly where they meet.
func _clip_tri(ga: int, gb: int, gc: int, nrm: PackedVector3Array, inside: PackedByteArray, cx: float, cz: float,
		r: float, v: PackedVector3Array, n: PackedVector3Array, idx: PackedInt32Array) -> void:
	var g := [ga, gb, gc]
	if inside[ga] + inside[gb] + inside[gc] == 0:
		return
	var pts: Array = []
	var ns: Array = []
	for q: int in g:
		pts.append(Vector3(x0 + (q % nx) * sp, h[q], z0 + (q / nx) * sp))
		ns.append(nrm[q])
	var cen: Vector3 = (pts[0] + pts[1] + pts[2]) / 3.0
	var dir := Vector2(cen.x - cx, cen.z - cz).normalized()
	var poly: Array = []
	var pn: Array = []
	for e in 3:
		var p: Vector3 = pts[e]
		var q: Vector3 = pts[(e + 1) % 3]
		var dp := Vector2(p.x - cx, p.z - cz).dot(dir) - r
		var dq := Vector2(q.x - cx, q.z - cz).dot(dir) - r
		if dp <= 0.0:
			poly.append(p); pn.append(ns[e])
		if (dp <= 0.0) != (dq <= 0.0):
			var s := dp / (dp - dq)
			poly.append(p.lerp(q, s)); pn.append((ns[e] as Vector3).lerp(ns[(e + 1) % 3], s).normalized())
	if poly.size() < 3:
		return
	var base_i := v.size()
	for q in poly.size():
		v.append(poly[q])
		n.append(pn[q])
	for f in range(1, poly.size() - 1):
		idx.append_array(PackedInt32Array([base_i, base_i + f, base_i + f + 1]))
