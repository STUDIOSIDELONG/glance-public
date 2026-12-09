## [MELEE-BODY-ROW-AIM 2026-12-01] Shared pure math for relative body-row melee aiming
## and carnival-game charge-to-climb row selection on Connect Four boards.
## Keeps body-height classification, crosshair projection, and charge-climb progression
## in one place so the enemy row-lines overlay, board HUD, and combat resolver agree.
extends RefCounted

## Minimum charge fraction before a held attack commits as a charge (first bar paid, board opens,
## full-line payout, and the row climb when CHARGE_CLIMB_ENABLED); below this a quick tap stays an
## uncharged relative precision swipe/lunge and never flashes the board open.
const CHARGE_CLIMB_START: float = 0.10
## [CHARGE-NO-CLIMB 2026-12-08, owner] Sandbox switch. Off: a charge no longer climbs the rows; its
## row is the one under the crosshair, picked exactly as an uncharged swipe/lunge picks it, so the
## release hits what the player is looking at. CHARGE_CLIMB_START stays the commit point (the first
## bar, the board opening, the full-line payout) either way. Gated rather than deleted because the
## climb's readers sit inside large shared hunks of the board HUD and the resolver.
static var CHARGE_CLIMB_ENABLED := false
## [CHARGE-CLIMB-DWELL] owner 2026-12-01: the climb's START row holds for this many per-row steps before the first
## step up (so a charge on the first row is easy to hold); every later row takes one step and the top row is still
## reached at full charge (the steps share the same span, so each is a little shorter).
const CHARGE_CLIMB_FIRST_ROW_STEPS: float = 2.0
## Playable vertical aim window relative to body height (span.x .. span.y). Keeps the bottom row
## anchored around the enemy's feet/lower legs while condensing the upper end onto the head/crown
## so aiming for the top row never pitches the camera so high that the player obscures the enemy.
const AIM_WINDOW_LO_FRAC: float = 0.22
const AIM_WINDOW_HI_FRAC: float = 0.98
## Guaranteed-contact vertical band on the enemy's body (share of body height) for physical swipe
## and lunge trajectories so aiming around the feet or slightly over the head still connects.
const CONTACT_CLAMP_LO_FRAC: float = 0.22
const CONTACT_CLAMP_HI_FRAC: float = 0.88

## Vertical world bounds (bottom_y, top_y) of `target` matching EnemyShieldBrackets'
## split_center.y +/- shield_half_height so drawn row guide lines and hit rows agree 1:1.
static func body_y_span(target: Node3D) -> Vector2:
	if not is_instance_valid(target):
		return Vector2(0.0, 2.0)
	var health = target.get("_health")
	if health is Object:
		var brackets = health.get("_brackets")
		if is_instance_valid(brackets) and brackets.has_method("row_bounds_world"):
			var b: Vector2 = brackets.row_bounds_world()
			if b.y > b.x + 0.01:
				return b
	if target.has_method("body_y_bounds"):
		var yb: Vector2 = target.body_y_bounds()
		if yb.y > yb.x + 0.01:
			return yb
	if target.has_method("_body_center"):
		var cy: float = (target._body_center() as Vector3).y
		var hh: float = maxf(cy - target.global_position.y, 0.5)
		return Vector2(cy - hh, cy + hh)
	return Vector2(target.global_position.y, target.global_position.y + 2.0)

static func body_center_world(target: Node3D) -> Vector3:
	if not is_instance_valid(target):
		return Vector3.ZERO
	var health = target.get("_health")
	if health is Object:
		var brackets = health.get("_brackets")
		if is_instance_valid(brackets) and brackets.has_method("row_center_world"):
			return brackets.row_center_world()
	if target.has_method("_body_center"):
		return target._body_center()
	var span := body_y_span(target)
	return Vector3(target.global_position.x, (span.x + span.y) * 0.5, target.global_position.z)

## Map a world Y height to the closest row index (0 = top / head .. n_rows - 1 = bottom / feet)
## using the shifted playable aim window [AIM_WINDOW_LO_FRAC, AIM_WINDOW_HI_FRAC].
static func row_for_world_y(target: Node3D, world_y: float, n_rows: int) -> int:
	var nr: int = maxi(n_rows, 1)
	var span := body_y_span(target)
	var h: float = maxf(span.y - span.x, 0.001)
	var aim_lo: float = span.x + h * AIM_WINDOW_LO_FRAC
	var aim_hi: float = span.x + h * AIM_WINDOW_HI_FRAC
	var t_from_top: float = clampf((aim_hi - world_y) / maxf(aim_hi - aim_lo, 0.001), 0.0, 0.999999)
	return clampi(floori(t_from_top * float(nr)), 0, nr - 1)

## Clamp a world Y aim height into the enemy's guaranteed-hittable body band.
static func clamp_contact_y(target: Node3D, world_y: float) -> float:
	var span := body_y_span(target)
	var h: float = maxf(span.y - span.x, 0.001)
	return clampf(world_y, span.x + h * CONTACT_CLAMP_LO_FRAC, span.x + h * CONTACT_CLAMP_HI_FRAC)

## Resolve a guaranteed-contact aim point for the committed Lance Guard enemy (if within `max_range`),
## so aiming around the enemy's feet (lowest row) or slightly over their head (highest row) still
## drives the swipe/lunge cleanly into the enemy's collider.
static func committed_contact_target(selections: Dictionary, origin: Vector3, ray_origin: Vector3, ray_dir: Vector3, max_range: float) -> Dictionary:
	var best_enemy: Node3D = null
	var best_d2: float = max_range * max_range
	for key in selections:
		var sel = selections[key]
		if not (sel is Dictionary) or (not sel.has("c4_guard_outline_row") and not sel.has("c4_aim_row")):
			continue
		var obj: Object = instance_from_id(int(key))
		if not is_instance_valid(obj) or not (obj is Node3D):
			continue
		var enemy := obj as Node3D
		if not enemy.is_inside_tree() or enemy.get("_dead") == true:
			continue
		var c: Vector3 = body_center_world(enemy)
		var d2: float = origin.distance_squared_to(c)
		if d2 <= best_d2:
			best_d2 = d2
			best_enemy = enemy
	if best_enemy == null:
		return {}
	var center: Vector3 = body_center_world(best_enemy)
	var sample_y: float = crosshair_body_y(ray_origin, ray_dir, best_enemy)
	if is_nan(sample_y):
		sample_y = center.y
	return {"enemy": best_enemy, "point": Vector3(center.x, clamp_contact_y(best_enemy, sample_y), center.z)}

## Raycast the reticle ray directly onto `target`'s own colliders to recover the exact front-surface
## world Y under the crosshair (matching armor_world_position.y where the row guide lines draw).
## Falls back to the camera-facing FRONT plane (offset by body radius, avoiding center-plane upward
## parallax overshoot) when the crosshair sits just beside the enemy silhouette.
static func crosshair_body_y(ray_origin: Vector3, ray_dir: Vector3, target: Node3D) -> float:
	if not is_instance_valid(target) or not ray_origin.is_finite() or not ray_dir.is_finite():
		return NAN
	var d := ray_dir.normalized()
	if d.length_squared() < 0.5:
		return NAN
	if target.is_inside_tree() and target.get_world_3d() != null:
		var space := target.get_world_3d().direct_space_state
		if space != null:
			var exclude: Array[RID] = []
			var end_p: Vector3 = ray_origin + d * 32.0
			for _attempt in 4:
				var rq := PhysicsRayQueryParameters3D.create(ray_origin, end_p, 3, exclude)
				var hit: Dictionary = space.intersect_ray(rq)
				if hit.is_empty():
					break
				var col: Node = hit.get("collider") as Node
				if col != null and (col == target or target.is_ancestor_of(col)):
					return (hit.position as Vector3).y
				var rid: RID = hit.get("rid", RID())
				if not rid.is_valid() or exclude.has(rid):
					break
				exclude.append(rid)
	var center := body_center_world(target)
	var to_cam := ray_origin - center
	to_cam.y = 0.0
	var flat_dist: float = to_cam.length()
	if flat_dist < 0.0001:
		return NAN
	var plane_n := to_cam / flat_dist
	var denom: float = d.dot(plane_n)
	# Ray must travel toward the enemy plane, not nearly parallel/straight-down.
	if denom > -0.12:
		return NAN
	var radius: float = 1.0
	var health = target.get("_health")
	if health is Object:
		var brackets = health.get("_brackets")
		if is_instance_valid(brackets) and brackets.has_method("get_enclosure_size"):
			radius = maxf((brackets.get_enclosure_size() as Vector3).x * 0.5, 0.5)
	var front_r: float = clampf(radius * 0.85, 0.25, flat_dist * 0.75)
	var front_plane_pt: Vector3 = center + plane_n * front_r
	var t: float = (front_plane_pt - ray_origin).dot(plane_n) / denom
	if t <= 0.0:
		return NAN
	var hit_pt := ray_origin + d * t
	var horiz_off := Vector2(hit_pt.x - front_plane_pt.x, hit_pt.z - front_plane_pt.z).length()
	if horiz_off > maxf(radius * 3.0, 3.5):
		return NAN
	return hit_pt.y

## Resolve the aimed row on `target` for an uncharged swipe or lunge: uses the crosshair ray's
## front-surface height on the enemy (so putting the crosshair on any body row line hits that exact
## row), else the physical impact point's Y.
static func precision_melee_row(target: Node3D, attacker: Object, reward_context: Dictionary, n_rows: int) -> int:
	if not is_instance_valid(target):
		return -1
	var sample_y: float = NAN
	if reward_context.has("c4_melee_ray_origin") and reward_context.has("c4_melee_ray_dir"):
		sample_y = crosshair_body_y(reward_context.c4_melee_ray_origin, reward_context.c4_melee_ray_dir, target)
	elif is_instance_valid(attacker) and attacker.get("camera") is Camera3D:
		var cam := attacker.get("camera") as Camera3D
		var vp := cam.get_viewport()
		if vp != null:
			var fg: Variant = attacker.get("_freeguard_offset")
			var px: Vector2 = vp.get_visible_rect().size * 0.5 + (fg if fg is Vector2 else Vector2.ZERO)
			sample_y = crosshair_body_y(cam.project_ray_origin(px), cam.project_ray_normal(px), target)
		else:
			sample_y = crosshair_body_y(cam.global_position, -cam.global_basis.z, target)
	if is_nan(sample_y):
		var pt: Variant = reward_context.get("point", Vector3.INF)
		if pt is Vector3 and (pt as Vector3).is_finite():
			sample_y = (pt as Vector3).y
	if is_nan(sample_y):
		return -1
	return row_for_world_y(target, sample_y, n_rows)

## Nearest row to `row` that still has at least one live box on either board (-1 if empty).
## Checks actual boxes (`row_has_cells`), not inner shield rails, so a cleared row is truly empty.
static func nearest_any_row_with_cells(grid: RefCounted, row: int) -> int:
	if grid == null:
		return -1
	var nr: int = maxi(int(grid.n_rows), 1)
	if row < 0 or row >= nr:
		return -1
	var two: bool = not grid.single_board
	if grid.row_has_cells(0, row) or (two and grid.row_has_cells(1, row)):
		return row
	for d in range(1, nr):
		for cand in [row - d, row + d]:
			if cand >= 0 and cand < nr and (grid.row_has_cells(0, cand) or (two and grid.row_has_cells(1, cand))):
				return cand
	return -1

## Resolve which board side, row, and edge (outer vs inner) a side swipe (`swipe_dir`: +1 right,
## -1 left) hits under MELEE_BODY_ROW_AIM. Right swipe enters left board (0) outer-in; left swipe
## enters right board (1) outer-in. [C4-SWIPE-CROSSOVER] When that primary board's row is TRULY empty
## (no box and no shield piece: Grid.row_truly_empty) while the opposing board's same row has anything,
## the swipe crosses to the opposing board's INNER edge on that same row. One rule for the HUD preview,
## the Lance Guard lock, the charge climb and the hit (CombatSystem).
static func resolve_swipe_target(grid: RefCounted, swipe_dir: int, row: int) -> Dictionary:
	if grid == null or swipe_dir == 0:
		return {"side": -1, "row": -1, "inner": false}
	var r: int = nearest_any_row_with_cells(grid, row)
	if r < 0:
		return {"side": -1, "row": -1, "inner": false}
	if grid.single_board:
		return {"side": 0, "row": r, "inner": swipe_dir < 0}
	var primary: int = 0 if swipe_dir > 0 else 1
	var other: int = 1 - primary
	if not grid.row_truly_empty(primary, r):
		return {"side": primary, "row": r, "inner": false}   # anything left (a shield piece too) is met first
	if grid.C4_SWIPE_CROSSOVER and grid.row_has_any(other, r):
		return {"side": other, "row": r, "inner": true}
	return {"side": -1, "row": -1, "inner": false}

## Active board mask for a melee side (-1 left swipe, 0/3 lunge/uppercut, +1 right swipe).
static func charge_board_mask(grid: RefCounted, attack_side: int) -> int:
	if grid == null:
		return 0
	if grid.single_board:
		return 1 if grid.side_total(0) > grid.EPS else 0
	if attack_side == 1:
		return 1 if grid.side_total(0) > grid.EPS else 0
	if attack_side == -1:
		return 2 if grid.side_total(1) > grid.EPS else 0
	var live: int = (1 if grid.side_total(0) > grid.EPS else 0) | (2 if grid.side_total(1) > grid.EPS else 0)
	return live

static func charge_uses_inner(grid: RefCounted, attack_side: int) -> bool:
	if attack_side == 0 or attack_side == 3:
		return true
	return grid != null and grid.single_board and attack_side < 0

## Carnival-game charge climb: starts on the lowest row with live boxes at CHARGE_CLIMB_START,
## climbs row by row up to the top row with live boxes as charge reaches `full_from`, and locks
## onto the top live row once full.
static func charge_climb_row(grid: RefCounted, board_mask: int, frac: float, full_from: float = 0.75) -> int:
	if grid == null or board_mask == 0:
		return -1
	var nr: int = maxi(int(grid.n_rows), 1)
	var live_rows: Array[int] = []
	for k in nr:
		var r: int = nr - 1 - k   # bottom -> top
		var has_live: bool = ((board_mask & 1) != 0 and grid.row_has_cells(0, r)) \
			or ((board_mask & 2) != 0 and not grid.single_board and grid.row_has_cells(1, r))
		if has_live:
			live_rows.append(r)
	if live_rows.is_empty():
		return -1
	if live_rows.size() == 1 or frac >= full_from:
		return live_rows[live_rows.size() - 1]   # locked on topmost live row
	var span: float = maxf(full_from - CHARGE_CLIMB_START, 0.001)
	var t: float = clampf((frac - CHARGE_CLIMB_START) / span, 0.0, 0.9999)
	# [CHARGE-CLIMB-DWELL] the start row takes CHARGE_CLIMB_FIRST_ROW_STEPS of the span's steps, each row below the top one
	var below_top: int = live_rows.size() - 1
	var u: float = t * (float(below_top - 1) + CHARGE_CLIMB_FIRST_ROW_STEPS)
	var idx: int = 0 if u < CHARGE_CLIMB_FIRST_ROW_STEPS else clampi(1 + floori(u - CHARGE_CLIMB_FIRST_ROW_STEPS), 1, below_top - 1)
	return live_rows[idx]

## Resolve the active row, board mask, and inner-edge flag for a charging swipe or lunge,
## honoring cleared-row swipe pass-through onto the opposing board's inner edge. `aim_row` is the
## crosshair's row (precision_melee_row): with CHARGE_CLIMB_ENABLED off it is the charge's row,
## stepped to the nearest live row the same way an uncharged attack's is.
static func charge_climb_state(grid: RefCounted, attack_side: int, frac: float, full_from: float = 0.75, aim_row: int = -1) -> Dictionary:
	if grid == null:
		return {"row": -1, "mask": 0, "inner": false}
	var all_live: int = 1 if grid.single_board else ((1 if grid.side_total(0) > grid.EPS else 0) | (2 if grid.side_total(1) > grid.EPS else 0))
	var r: int = charge_climb_row(grid, all_live, frac, full_from) if CHARGE_CLIMB_ENABLED else nearest_any_row_with_cells(grid, aim_row)
	if r < 0:
		return {"row": -1, "mask": 0, "inner": false}
	if attack_side in [-1, 1]:
		var sw: Dictionary = resolve_swipe_target(grid, attack_side, r)
		var s: int = int(sw.side)
		return {"row": int(sw.row), "mask": (1 << s) if s >= 0 else 0, "inner": bool(sw.inner)}
	var lunge_mask: int = (1 if grid.row_has_cells(0, r) else 0) | (2 if (not grid.single_board and grid.row_has_cells(1, r)) else 0)
	return {"row": r, "mask": lunge_mask, "inner": true}

## True when `player` is actively in a committed lance charge past the tap threshold.
static func player_charge_climb_active(player: Node) -> bool:
	if not is_instance_valid(player) or not player.has_method("lunge_charging") or not player.lunge_charging():
		return false
	return float(player.lunge_charge_frac()) >= CHARGE_CLIMB_START
