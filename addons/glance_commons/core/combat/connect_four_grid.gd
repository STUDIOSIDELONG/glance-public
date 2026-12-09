## [CONNECT-FOUR 2026-11-27] PROTOTYPE: enemies take the player's grid-style health rules.
## ONE switch: CONNECT_FOUR_PROTOTYPE. False = every hook short-circuits and the enemy runs today's
## split-health + whole-side shield model untouched (the revert path).
##
## The grid is pure data (no nodes), so a snapshot can carry it (to_dict / from_dict). Since the
## owner's 23:51 rules a hit removes whole BOXES: SectionedHealth still decides WHETHER a hit
## reaches shield or health, and the grid takes one box (or a whole line for charged / crit hits)
## and breaks one shield row (or a whole side) instead of spending damage amounts.
## Total health stays generic_health (= live cell HP), and split_left / split_right stay the two
## halves' sums, so death, regen and every health-ratio reader keep working off the same pool.
##
## Layout: COLS x ROWS cells, row 0 = top. Columns 0..2 = screen-LEFT half, 3..5 = screen-RIGHT
## half (the player's screen sides, the [SHIELD-SCREEN] rule). Each half also has ROWS shield
## pieces, one per row, measured in the existing shield TICKS (a full side's ticks spread evenly
## over its rows), so every existing shield cost converts to rows with no new number.
##
## Use through a preload const (no class_name): const _C4 = preload("res://addons/glance_commons/core/combat/connect_four_grid.gd")
extends RefCounted

signal gun_group_destroyed(group_id: int)
var blue_boxes_broken := 0
var _mixed_block: Node

func _emit_after_contact(event: Callable) -> void:
	if is_instance_valid(_mixed_block): _mixed_block.after_current_shot.call_deferred(event)
	else: event.call()
# Emitted through an instance from static helpers (g.<signal>.emit); the analyzer only counts self uses.
@warning_ignore("unused_signal")
signal first_board_break(cleared_side: int)
@warning_ignore("unused_signal")
signal first_shield_depletion
var first_shield_depletion_seen := false
var had_board_shields := false
var first_board_broken := false
@warning_ignore("unused_signal")
signal gun_chain_segment_hit
@warning_ignore("unused_signal")
signal hitbomb_wave(cells: PackedInt32Array, step: int)

const CONNECT_FOUR_PROTOTYPE: bool = true
## [C4-ROW-AIM 2026-11-28] owner 00:37: while locked, the crosshair stays centred and the row strip of
## the enemy's expanded bar under it is the TARGETED row; hits land on that row. Needs the prototype on.
const C4_ROW_AIM: bool = true
## A gun hit clears its purple group once. Its links fill outward from contact in the board view.
## Melee never damages them (a melee hit whose first target is one makes the host shell up briefly). Lines and
## charge-stun slashes skip them. Per host `c4_gun_groups` (group sizes, e.g. turtle [1, 3]).
const C4_GUN_BOXES: bool = true
## The host's brief shell-up when melee lands on a gun box, in anim frames (60 fps).
const GUN_SHELL_FRAMES: int = 15
## [C4-GUN-GROUP-STUN] owner 05:04: fully breaking a gun group of 2+ segments puts the host in its damage-taken
## stun for this many frames (60 fps); singles don't.
const C4_GUN_GROUP_STUN_FRAMES: int = 45
## [C4-HITBOMB 2026-11-29] Hitbomb boxes (gun AND melee since [C4-HITBOMB-GUN] 2026-12-03): breaking one launches an expanding domino chain across
## all touching matching boxes (default: orange/melee). Diagonals count unless 2 live non-matching tiles block the corner.
const C4_HITBOMBS: bool = true
const HITBOMB_TYPE_MELEE: int = 0
const HITBOMB_WAVE_INTERVAL: float = 0.1275
## [C4-SUB-SIDE 2026-11-28] owner 08:57: sub-directional targeting. Every bar also has an INNER shield strip (per row,
## toward the body); a hit picks the OUTER or INNER end of its row (the attacker's strafe toward the enemy's centre =
## INNER; every lunge = INNER). INNER breaks the row's inner piece if it's up, else takes the INNERMOST live box,
## working outward. Inner pieces spawn up and never regen (gains and regen go to the outer strip; owner's call).
const C4_SUB_SIDE: bool = true
## [HB-SWIPE-EDGE 2026-11-29] Melee swipes decouple board choice (crosshair X/Y via Lance Guard) from entry edge
## (swing direction): right-swipe (->, D) always enters a board's LEFT edge (outer on left board, inner on right
## board) and left-swipe (<-, A) always enters its RIGHT edge (outer on right board, inner on left board).
const HEALTHBOARD_SWIPE_EDGE_TARGET: bool = true
## [MELEE-BODY-ROW-AIM 2026-12-01] Experimental relative precision melee aiming + carnival-game
## charge climb + enemy body row-lines overlay (replaces shield cracks on enemies).
## Uncharged swipes/lunges target the enemy body row closest to crosshair/impact without opening
## boards or activating tiles (lance icon flashes at the impacted row); swipes always enter outer-in
## on their matching board (right swipe -> left board, left swipe -> right board). Holding a charge
## opens the relevant board(s) and climbs active rows bottom-to-top until release or top lock-on.
const MELEE_BODY_ROW_AIM: bool = true
## [C4-SWIPE-CROSSOVER] owner 2026-12-01, experiment (on): a swipe whose targeted row on the swiped bar is TRULY EMPTY
## (row_truly_empty) crosses over to the SAME row on the opposite bar, entering at its INNER end (the inner piece, else
## the innermost box, outward), with the normal swipe amount and box rules. A row with anything left never crosses.
## A spinning host's one-thing swipe crosses when the whole swiped bar is empty. Off = no crossover anywhere.
const C4_SWIPE_CROSSOVER: bool = true
## [C4-SHARED-ROW] owner 04:00: boxes an uncharged swipe takes from the aimed edge of its row.
const SWIPE_BOXES: int = 1
## [SWIPE-ONE-BOX 2026-12-09] owner: "make swipes only hit one ... at a time on either given side". On a linear bar (the
## dual-bar arms) a swipe takes the first box its rules let it break, from the aimed end, instead of every box on the
## bar. Off = the [TEST-DUALBAR] sweep (every breakable box at once).
const SWIPE_ONE_BOX: bool = true

## [C4-GRID-UNLIMITED 2026-11-29] Grid dimensions are dynamically sized per host (`c4_rows` x `c4_cols_per_side`,
## uncapped >= 1). Cells index `row * total_cols() + col` (cols 0..n_half_cols-1 = left half, outer first;
## n_half_cols..2*n_half_cols-1 = right half, inner first). Per-cell flags live in `cell_flags` (PackedByteArray)
## and per-row strips in `n_rows`-sized arrays, so boards of any size work without 32/64-bit mask limits.
const DEFAULT_ROWS: int = 5
const DEFAULT_HALF_COLS: int = 3
## Legacy fixed dimensions kept only for migrating older saved Testbot presets.
const _LEGACY_COLS: int = 8
const _LEGACY_HALF_COLS: int = 4
const _LEGACY_ROWS: int = 6
## Per-cell flag bits stored in `cell_flags`.
const FLAG_WEAK: int = 1
const FLAG_SPECIAL: int = 2
const FLAG_GUN: int = 4
const FLAG_GUN_HIT: int = 8
const FLAG_HITBOMB: int = 16
const FLAG_INNER_SPECIAL: int = 32   # distinguishes inner blue specials from outer blue specials across edits/resizes
## [TEST-SOCKET] a special (blue / green) socket the gun has seated a box into loosely; a melee hit then slams it home.
const FLAG_LOOSE: int = 64
## Per-cell block overlay bits stored in `block_cell_flags[side]` (indexed row * n_half_cols + k).
const BLOCK_CELL_GROUP: int = 1
const BLOCK_CELL_TARGET: int = 2
## [C4-ROWS] rows per enemy (host `c4_rows`, >= 1). Every array and loop sizes dynamically to n_rows.
var single_board := false
var n_rows: int = DEFAULT_ROWS
## Each entry names the upper row of a link to its immediate neighbour below.
var shield_links: Array = [[], []]
## [C4-COLS] boxes per row per side (host `c4_cols_per_side`, >= 1). Every array and loop sizes dynamically.
var n_half_cols: int = DEFAULT_HALF_COLS
## [C4-NO-SHIELDS] host `c4_inner_shields` false = no inner strip pieces at spawn (an enemy with no shields at all).
var inner_enabled: bool = true
const EPS: float = 0.0001

var cell_hp: PackedFloat32Array = PackedFloat32Array()
var authored_flags := PackedByteArray()
## [TEST-DUALBAR 2026-12-07] owner: "test dualbar": each side is ONE health bar of DUALBAR_STRIPS strips (one grid row)
## running from the inner end (by the body) to the outer end (the outer shield's end); the enemy's health is spread
## over those strips, so its total is unchanged. Every board built while it is on takes this layout; the bars are drawn
## by features/dev_test/test_dualbar.gd.
## [DUALBAR-DEFAULT 2026-12-08] owner: the dual bars are every enemy's health bar (the dialogue board keeps its own).
## ONE switch; the `test dualbar` command is gone.
const DUALBAR_DEFAULT: bool = true
static var dualbar_test: bool = DUALBAR_DEFAULT
## [TEST-DUALBAR] owner 20:14: exactly this many strips per side, whatever the enemy.
const DUALBAR_STRIPS: int = 6
## [TEST-DUALBAR] the left bar's two blue strips: the strip ending at each fraction along the bar from its outer end.
const DUALBAR_BLUE_FRACS: Array[float] = [1.0 / 3.0, 2.0 / 3.0]
## [TEST-DUALBAR] the right bar's gun chain: this many neighbouring gun-only boxes, centred along the bar, one group.
const DUALBAR_GUN_CHAIN: int = 4
## [TEST-DUALBAR] linear progression: with no row aim a hit takes the next live box from its targeted END, outer =
## the bar's top (row 0 down), inner = its bottom (last row up), for gun and melee alike. Row aim still picks a row.
var linear_bar := false
## [TEST-SOCKET 2026-12-07] owner: "test socket": health reads as hollow sockets your hits FILL (same math: a "filled"
## socket is a broken box). A special (blue / green) socket takes the gun first, which seats its box loosely (FLAG_LOOSE,
## no break); the right melee (green: charged, as before) then slams it home = the break, its stun included. Melee on an
## empty special does nothing; the gun on a loose one is shot-blocked. Set by features/dev_test/test_socket.gd.
## Owner 2026-12-08: plain purple boxes follow the same two-hit rule (socketed); only the gun chain keeps its own. Slams
## land ONE at a time: a melee hit slams only the first loose box in its hit order (_socket_slam_serial).
## Owner 2026-12-08: the socket rule is the game's default. ONE switch; `test socket off` still turns it off for a session.
const SOCKET_DEFAULT: bool = true
## [GREEN-SHIELDS 2026-12-08] owner: enemy OUTER shields are green and break only to a charged melee hit that reaches them
## (swipe_breaks_outer, break_outer: [CHARGED-BREAKS-SHIELD]); a gun hit on one is a shot block and breaks nothing. ONE switch.
const GREEN_SHIELDS: bool = true
## [SHIELD-SHOT-HP 2026-12-08] owner: shot blocks an outer shield takes before it breaks (shot_dent).
const SHIELD_SHOT_HP: int = 3
## [SHIELD-SHOT-HP] a fully charged gun hit's share of those. Owner 2026-12-08, later: "It's supposed to be 3 shot blocks
## on a shield to break it ... They should only hit once": a charged shot counts the same as any other, so every shield
## breaks on exactly SHIELD_SHOT_HP shots (a bigger share made the count vary with the charge).
const SHIELD_SHOT_CHARGED_DENTS: int = 1
## [SHIELD-SHOT-HP] per side, the shot blocks its live outer shield has taken (0 = whole). Read by the dual bars' cracks.
var shield_dents := PackedInt32Array([0, 0])
## [SHIELD-SHOT-HP] the outer shield piece (side, row) the last peek_gun_target answered &"shield" for; (-1, -1) = none.
var shield_peek := Vector2i(-1, -1)
@warning_ignore("unused_signal")
signal shield_dented(side: int, row: int, hits_left: int, world_point: Vector3)   # [SHIELD-SHOT-HP] a shot block on a live outer shield
@warning_ignore("unused_signal")
signal shield_piece_broken(side: int, row: int)   # [SHIELD-SHOT-HP] any outer shield piece breaking, whatever broke it
static var socket_test: bool = SOCKET_DEFAULT
var _socket_slam_serial: int = -1   # [TEST-SOCKET] the hit_serial that already slammed a loose box home
var _sweep := false   # [TEST-DUALBAR] a dual-bar swipe taking its whole bar: every loose socket slams, not just one
var _outside_loss := false   # [TEST-SOCKET] health lost outside a hit (sync): boxes go as they always did, no socket rule
var cell_flags: PackedByteArray = PackedByteArray()
var cell_max: float = 0.0
var health_max: float = 0.0
## API: enemies/shared/enemy_cone_blast.gd (BLAST_C4_ROWS) reads and writes shield_l / shield_r directly and calls
## _row_cap, row_has_cells, row_shielded and _write_ticks; keep their names and meaning (tell the coordinator first).
## Per side, per row: shield ticks still on that row (0 = the row's piece is broken).
var shield_l: PackedFloat32Array = PackedFloat32Array()
var shield_r: PackedFloat32Array = PackedFloat32Array()
var shield_max_l: int = 0
var shield_max_r: int = 0
## Values this grid last agreed with the host on; a mismatch means something outside the grid
## (regen, a grant, a refill, a probe) moved the host's numbers and the grid follows it.
var synced_health: float = -1.0
var synced_l: int = -1
var synced_r: int = -1
## Bumped on every visible change, so the bar re-pushes uniforms only when something moved.
var revision: int = 0
## Bumped once per landed HIT (not by syncs): the bar flashes only the newest hit's cells and snaps
## every earlier ghost to its final lost colour when this moves.
var hit_serial: int = 0
## [C4-STUN-DECAY 2026-11-28] the hit_serial of the last charge-stun slash (or clean pull light hit): the bar
## shows that hit's whole decay in dark green. Carried in the snapshot with hit_serial.
var stun_serial: int = -1
## [C4-HITBOMB] the hit_serial of the last hitbomb / domino wave break: the bar flashes those cells bright orange.
var bomb_serial: int = -1
## [C4-GUN-BACKSTOP] true only while a gun-source hit resolves (SectionedHealth.resolve_attack sets it after its
## opening sync; every sync clears it), so outside health changes are never filtered. Not in the snapshot.
var gun_source: bool = false
## [C4-GREEN-CHARGED] owner 2026-12-01: this hit is a FULLY charged melee ([C4-GREEN-FULL-CHARGE]). Only such a hit
## breaks a green charge-stun box (_kill); set per hit from charged_melee_hit, cleared by every sync.
var charged_melee: bool = false
## [GREEN-SHIELDS] this melee hit's swipe direction in screen sign (-1 left / 1 right / 0 not a swipe). Set per hit by
## the resolver beside charged_melee (the host's own c4_swipe_dir is consumed before the grid runs), cleared by every sync.
var swipe_dir: int = 0
## One inner rail per flank. The renderer and older snapshots use a row projection.
var inner_rails := [false, false]
## [C4-BLOCK-ROW 2026-11-28] owner 04:25: the row the last SHOT-BLOCKED gun hit targeted, and on which sides (bit 0
## left, bit 1 right; both for a centre / between shot). Stamped on the authority by resolve_attack from the same
## resolver the hit uses; carried in the snapshot, so every peer's bar shows the same row.
var block_row: int = -1
var block_broken_shields := 0
var block_break_serial := 0
var block_sides: int = 0
## [C4-BLOCK-GUN-GROUP] a block on a SPENT segment of a 2+ gun group (-1 none). Per-side dynamic byte arrays:
## block_row_flags[side][row] != 0 keeps that row open; block_cell_flags[side][row * n_half_cols + k] holds
## BLOCK_CELL_GROUP (other group segments) and BLOCK_CELL_TARGET (the exact blocked target box).
var block_group: int = -1
var block_group_sides: int = 0
var block_row_flags: Array = [PackedByteArray(), PackedByteArray()]
var block_cell_flags: Array = [PackedByteArray(), PackedByteArray()]
## [BLOCK-ROPE-TARGET 2026-12-08] owner: per side, the box the last blocked shot actually met (-1 = its shield / inner
## piece, or no box). The shot-block rope anchors on it, never defaulting to the end shield (stamp_block).
var block_target_cell := PackedInt32Array([-1, -1])
## [BLOCK-ROPE-TARGET] the end (inner / outer) the blocked shot met, latched with the cell: the rope stays on that piece
## while the player's aim or A / D sub-side moves during the block.
var block_target_inner: bool = false
var block_revision: int = 0
## [C4-WEAK-BOX 2026-11-28] owner 00:55: green weak boxes (FLAG_WEAK in cell_flags).
## [GREEN-BOX-PARRY 2026-12-08] the hit_serial of the last melee hit a green box refused, and that box's side (0 left, 1
## right). Read by the attacker after its hit resolves; not in the snapshot (the attacker's own machine resolves the parry).
var melee_green_parry_serial: int = -1
var melee_green_parry_side: int = -1
var weak_total: int = 0
var weak_cell_from_inner: int = 0   # which cell of the row: 0 = innermost (nearest the body), increasing outward
var weak_broken: int = 0   # weak boxes broken since the last flush (each fires the host's charge stun once)
var weak_broken_sides := PackedInt32Array([0, 0])   # [GREEN-SHIELD-REFORM] the same breaks, per arm (side), for _commit
var reform_pending := PackedInt32Array([0, 0])   # [SHIELD-REFORM-DELAY] a reform is waiting out its delay on that arm
var reform_guard_attack := PackedInt32Array([-1, -1])   # [SHIELD-REFORM-GUARD] the player's attack the reformed shield ignores
## [LUNGE-ONE-CHAIN 2026-12-09] owner: "lunges can break any normal box. Like any blue boxes or purple boxes. But the lunge
## ... can only hit a maximum of 1 chain ... the most probable one ... based on the hitbox. And if you hit the wrong chain,
## then it'll do a lance block on you. But if you hit the right one while it's partialed ... it'll complete that thing."
## The arm (chain) a lance lunge works this hit, -1 = no lunge running: pair_hit and lunge_greens touch only it, and _kill
## lets the lunge break a blue or purple box outright (socketed or not; a loose one is slammed home as before). Greens
## (full charge only) and gun boxes keep their own rules. Set and cleared by the host's lunge branch
## (enemy_sectioned_health.gd); a lunge that takes nothing from its chain is a lance block (melee_green_parry_serial).
const LUNGE_ONE_CHAIN: bool = true
var lunge_side: int = -1
var regen_steps := PackedInt32Array([0, 0])   # [MASK-REGEN] wasted hits counted on each bare arm toward its mask's return
var _regen_last_key: String = ""   # [MASK-REGEN] one swing reports several contacts under one key: count it once
## [C4-GUN-BOXES] gun boxes (FLAG_GUN, FLAG_GUN_HIT, FLAG_SPECIAL in cell_flags); gun_group: group id per cell (-1 none).
var gun_group: PackedInt32Array = PackedInt32Array()
var special_box_count := 0
var inner_special_box_count := 0
## Contact cell for each cleared chain, used to draw the fill outward from impact.
var gun_chain_origins: Dictionary = {}
var gun_groups_cfg: Array = []
## [C4-HITBOMB] per host `c4_hitbombs` (count, default 0) and `c4_hitbomb_type` (default HITBOMB_TYPE_MELEE = orange/melee).
var hitbomb_count: int = 0
var hitbomb_type: int = HITBOMB_TYPE_MELEE
var bomb_frontier: PackedInt32Array = PackedInt32Array()
var bomb_timer: float = 0.0
var bomb_step: int = 0
var bomb_match_type: int = HITBOMB_TYPE_MELEE
## Transient, per hit: a melee hit's first target was a gun box (the host shells up); a slash is resolving.
var melee_gun_touch: bool = false
var contacted_gun_chain: bool = false
var gun_group_broken: bool = false   # [C4-GUN-GROUP-STUN] a 2+ segment group broke this hit (transient)
var hitbomb_triggered: bool = false  # [C4-HITBOMB] a hitbomb broke this hit (transient; starts host damage-taken-small)
var _slash: bool = false
## [MELEE-BODY-ROW-AIM] Metadata from the latest hit_serial: whether it came from melee and
## which board(s), row, and edge resolved (used to show the impact lance icon without inflating boards).
var last_hit_melee: bool = false
var last_hit_row: int = -1
var last_hit_sides: int = 0
var last_hit_inner: bool = false
var last_hit_blocked_sides: int = 0

## [C4-ROWS-SIZED] a grid is never seen with empty arrays: rows / cells exist (zeroed) from construction, so a reader
## polling between a (re)build and its first sync (shield brackets after health.reset / a respawn) reads zeros.
func _init() -> void:
	_size_arrays()

func total_cols() -> int:
	return n_half_cols if single_board else 2 * n_half_cols

func total_cells() -> int:
	return n_rows * total_cols()

func cell_idx(row: int, col: int) -> int:
	return row * total_cols() + col if col_live(col) else -1

func cell_row(i: int) -> int:
	return i / total_cols()

func cell_col(i: int) -> int:
	return i % total_cols()

## Middle-outward column order across both halves for centre hits and external health syncs.
func center_order() -> Array[int]:
	var out: Array[int] = []
	var width := total_cols()
	var mid := (width - 1) >> 1
	for k in mid + 1:
		out.append(mid - k)
		var opposite := (width >> 1) + k
		if opposite != mid - k:
			out.append(opposite)
	return out

func _has_flag(i: int, bit: int) -> bool:
	return i >= 0 and i < cell_flags.size() and (int(cell_flags[i]) & bit) != 0

func _set_flag(i: int, bit: int) -> void:
	if i >= 0 and i < cell_flags.size():
		cell_flags[i] = int(cell_flags[i]) | bit

func _clear_flag(i: int, bit: int) -> void:
	if i >= 0 and i < cell_flags.size():
		cell_flags[i] = int(cell_flags[i]) & ~bit

func _clear_flag_all(bit: int) -> void:
	var inv: int = ~bit
	for i in cell_flags.size():
		cell_flags[i] = int(cell_flags[i]) & inv

func _size_arrays() -> void:
	n_rows = maxi(n_rows, 1)
	n_half_cols = maxi(n_half_cols, 1)
	var cells: int = total_cells()
	var half_cells: int = n_rows * n_half_cols
	if cell_hp.size() != cells:
		cell_hp.resize(cells)
	if cell_flags.size() != cells:
		cell_flags.resize(cells)
	if shield_l.size() != n_rows:
		shield_l.resize(n_rows)
	if shield_r.size() != n_rows:
		shield_r.resize(n_rows)
	if gun_group.size() != cells:
		gun_group.resize(cells)
		gun_group.fill(-1)
	if block_row_flags.size() != 2:
		block_row_flags = [PackedByteArray(), PackedByteArray()]
	if block_cell_flags.size() != 2:
		block_cell_flags = [PackedByteArray(), PackedByteArray()]
	for s in 2:
		var br: PackedByteArray = block_row_flags[s]
		if br.size() != n_rows:
			br.resize(n_rows)
			br.fill(0)
			block_row_flags[s] = br
		var bc: PackedByteArray = block_cell_flags[s]
		if bc.size() != half_cells:
			bc.resize(half_cells)
			bc.fill(0)
			block_cell_flags[s] = bc

# ----------------------------------------------------------------------------- host hooks
# SectionedHealth calls these; each is a no-op unless the prototype is on for that host.

## The grid for this host, built on first use; null when the prototype does not apply.
static func grid_for(health: Object) -> RefCounted:
	if not CONNECT_FOUR_PROTOTYPE or health == null or health.external_health_resource:
		return null
	if not health.split_brain_active():
		return null   # enemies only, through the shared split-health path (turtle, pelter, bag)
	var g: RefCounted = health.c4_grid
	if g == null:
		var host: Object = health._combat_host
		g = board_for_host(host)
		if is_instance_valid(host):
			if host.has_method("on_first_shield_depletion"):
				g.first_shield_depletion.connect(host.on_first_shield_depletion)
			if host.has_method("on_first_board_break"):
				g.first_board_break.connect(host.on_first_board_break)
			if host.has_method("on_gun_group_destroyed"):
				g.gun_group_destroyed.connect(host.on_gun_group_destroyed)
			if host.has_method("on_gun_chain_segment_hit"):
				g.gun_chain_segment_hit.connect(host.on_gun_chain_segment_hit)
		health.c4_grid = g
	return g

## The authored board definition shared by spawned enemies and their Testbot presets.
static func board_for_host(host: Object) -> RefCounted:
	var g = load("res://addons/glance_commons/core/combat/connect_four_grid.gd").new()
	g.single_board = is_instance_valid(host) and host.get("deployable_board_mode") == true
	if is_instance_valid(host) and host.get("c4_rows") != null:
		g.n_rows = maxi(1, int(host.get("c4_rows")))   # [C4-ROWS] uncapped
	if is_instance_valid(host) and host.get("c4_cols_per_side") != null:
		g.n_half_cols = maxi(1, int(host.get("c4_cols_per_side")))   # [C4-COLS] uncapped
	g.weak_total = maxi(0, int(host.get("c4_weak_boxes"))) if is_instance_valid(host) and host.get("c4_weak_boxes") != null else 0
	g.weak_cell_from_inner = clampi(int(host.get("c4_weak_box_cell_from_inner")), 0, maxi(g.n_half_cols - 1, 0)) if is_instance_valid(host) and host.get("c4_weak_box_cell_from_inner") != null else 0
	if is_instance_valid(host) and host.get("c4_inner_shields") != null:
		g.inner_enabled = host.get("c4_inner_shields") == true   # [C4-NO-SHIELDS]
	if C4_GUN_BOXES and is_instance_valid(host) and host.get("c4_gun_groups") is Array:
		g.gun_groups_cfg = (host.get("c4_gun_groups") as Array).duplicate()   # [C4-GUN-BOXES]
	if is_instance_valid(host) and host.get("c4_special_boxes") != null:
		g.special_box_count = maxi(0, int(host.get("c4_special_boxes")))
	if is_instance_valid(host) and host.get("c4_inner_special_boxes") != null:
		g.inner_special_box_count = maxi(0, int(host.get("c4_inner_special_boxes")))
	if C4_HITBOMBS and is_instance_valid(host) and host.get("c4_hitbombs") != null:
		g.hitbomb_count = maxi(0, int(host.get("c4_hitbombs")))
	if C4_HITBOMBS and is_instance_valid(host) and host.get("c4_hitbomb_type") != null:
		g.hitbomb_type = int(host.get("c4_hitbomb_type"))
	if is_instance_valid(host) and host.has_method("board_cell_flags"):
		g.authored_flags = host.board_cell_flags()
	if dualbar_test and not g.single_board and not (host is Node and (host as Node).is_in_group(&"dialogue_board_host")):   # the dialogue board keeps its own
		# [TEST-DUALBAR] one column per side, the same box count per side; the line's specials are placed by
		# _apply_dualbar_specials after the roll (blues left, one gun chain right), so the authored / rolled ones go.
		g.n_half_cols = DUALBAR_STRIPS
		g.n_rows = 1
		g.gun_groups_cfg = []
		g.special_box_count = 0
		g.inner_special_box_count = 0
		g.weak_cell_from_inner = 0
		g.authored_flags = PackedByteArray()
		g.inner_enabled = false   # owner 2026-12-07: the dual bar has no inner shields
		g.linear_bar = true
	g._size_arrays()
	if is_instance_valid(host) and host.has_method("configure_outer_shield_chains"):
		host.configure_outer_shield_chains(g)
	return g

## Bring the grid in line with the host (health max, outside health changes, shield ticks) and
## write back the shield ticks a fractional row leaves. Cheap when nothing moved.
static func sync(health: Object) -> void:
	var g = grid_for(health)
	if g == null:
		return
	g.gun_source = false   # [C4-GUN-BACKSTOP] a sync is never a gun hit
	g.charged_melee = false   # [C4-GREEN-CHARGED] likewise never a charged melee
	g.swipe_dir = 0   # [GREEN-SHIELDS] nor a swipe
	var b: int = health._live_block()
	var ml: int = health.bracket_left_max[b] if b < health.bracket_left_max.size() else 0
	var mr: int = health.bracket_right_max[b] if b < health.bracket_right_max.size() else 0
	g._sync_health(health.generic_health, health.generic_health_max)
	var t: Vector2i = g._sync_shields(health.shield.left, health.shield.right, ml, mr)
	health.shield.left = t.x
	health.shield.right = t.y
	health.split_left = g.side_total(0)
	health.split_right = g.side_total(1)
	_flush_board_events(health, g, null)

## Centre-hit shield gate: true while the top live row still has a shield piece on either side.
static func center_shielded(health: Object, aim_row: int = -1, inner: bool = false) -> bool:
	var g = grid_for(health)
	if g == null:
		return false
	if inner:   # [C4-SUB-SIDE] a lunge's centre gate is the row's INNER pieces
		var r: int = g.nearest_center_row(aim_row) if (MELEE_BODY_ROW_AIM and aim_row >= 0) else (aim_row if aim_row >= 0 else g.top_live_row())
		return r >= 0 and (g.inner_up(0, r) or g.inner_up(1, r))
	if aim_row >= 0:   # [C4-ROW-AIM] an aimed centre hit is gated by the aimed row's own pieces
		return g.row_shielded(0, aim_row) or g.row_shielded(1, aim_row)
	return g.top_row_shielded()

## [C4-ROW-SHIELDS 2026-11-28] owner 02:29: shields break PER ROW. The row a side hit targets: the aimed row
## if it still has anything on that side (a shield piece or a live cell), else the first row with anything in
## the attack's fallback order (melee bottom-up, gun / unclassified top-down). -1 = nothing left on that side.
## side: 0 left / 1 right (grid halves).
static func target_row(health: Object, side: int, aim_row: int, melee: bool, inner: bool = false) -> int:
	var g = grid_for(health)
	return g.target_row_of(side, aim_row, melee, inner) if g != null else -1   # [TEST-DUALBAR] inner: a linear bar's bottom end

## A centre hit breaks the contacted outer piece on each flank, including its linked rows.
static func center_break(health: Object, ticks: int, aim_row: int = -1, inner: bool = false) -> void:
	var g = grid_for(health)
	if g == null:
		return
	if inner:   # [C4-SUB-SIDE] a lunge breaks that row's INNER pieces, both sides
		g.hit_serial += 1
		var r: int = aim_row if aim_row >= 0 else g.top_live_row()
		g.break_inner(0, r)
		g.break_inner(1, r)
		return
	# [REDUCED-GHOST] same rule the whole-side centre hit used: a resisted melee tick reads gray.
	var red: float = 1.0 if ticks < health.ENEMY_SHIELD_TICKS else 0.0
	health.shield_hit_reduced = Vector2(red, red)
	g.hit_serial += 1
	if GREEN_SHIELDS:
		pass   # [GREEN-SHIELDS] a centre hit never breaks the outer shields (only their charged swipes do)
	elif aim_row >= 0:
		g.break_row(aim_row)
	else:
		g.break_top_row()
	g._write_ticks(health)

## [C4-ROW-SHIELDS] owner 02:29: a SIDE hit that meets shield breaks ONLY the piece of the row it targets,
## whatever the attack (normal, charged / crit, gun). row -1 = the topmost shielded row of that side
## (unclassified hits: pogo). side: 0 left / 2 right (the resolve_attack direction).
## [C4-SUB-SIDE] an inner-targeted side hit breaks the rail on the contacted flank. side: 0 left / 2 right.
static func break_inner_side(health: Object, side: int, row: int) -> void:
	var g = grid_for(health)
	if g == null:
		return
	g.hit_serial += 1
	g.break_inner(0 if side == 0 else 1, row)
	if g.single_board: g._write_ticks(health)

static func break_side(health: Object, side: int, row: int = -1) -> void:
	var g = grid_for(health)
	if g == null:
		return
	var s: int = 0 if side == 0 else 1
	health.shield_hit_reduced[s] = 0.0
	g.hit_serial += 1
	if row < 0:
		row = g.top_shielded_row(s)
	g.break_piece(s, row)
	g._write_ticks(health)

## Health hit landed as whole BOXES (owner 23:51): the damage amount no longer picks cells, only
## whether this hit reaches health. A normal hit takes one box, a line hit (charged / crit) the whole
## line it would hit. region: 0 left / 2 right / else centre; swipe_side picks the side for a
## centre-region swipe (right swipe -> left half), as the split pools did.
static func apply_damage(health: Object, line: bool, swipe_side: int, region: int, reduced: bool, aim_row: int = -1, melee: bool = false, inner: bool = false) -> void:
	var g = grid_for(health)
	if g == null:
		return
	var side: int = -1
	if region == 0: side = 0
	elif region == 2: side = 1
	elif swipe_side > 0: side = 0
	elif swipe_side < 0: side = 1
	var before := Vector2(g.side_total(0), g.side_total(1))
	g.hit_serial += 1
	g.last_hit_melee = melee
	var resolved_aim: int = aim_row
	if MELEE_BODY_ROW_AIM and aim_row >= 0:
		resolved_aim = g.nearest_center_row(aim_row) if side < 0 else g.nearest_live_row(side, aim_row)
	g.last_hit_row = resolved_aim
	g.last_hit_sides = (1 if g.single_board else 3) if side < 0 else (1 << side)
	g.last_hit_inner = inner
	g.last_hit_blocked_sides = 0
	# [C4-ROW-AIM] an aimed row first; an empty aimed row falls back to the nearest live row (or un-aimed rules).
	g._kill_all(g.damage_cells(side, resolved_aim, line, melee, inner), line and melee)
	var l: float = g.side_total(0)
	var r: float = g.side_total(1)
	if melee:
		if (g.last_hit_sides & 1) != 0 and l >= before.x - EPS:
			g.last_hit_blocked_sides |= 1
		if (g.last_hit_sides & 2) != 0 and r >= before.y - EPS:
			g.last_hit_blocked_sides |= 2
	health.health_hit_reduced = Vector2(1.0 if reduced and l < before.x - EPS else 0.0, 1.0 if reduced and r < before.y - EPS else 0.0)
	health.split_left = l
	health.split_right = r
	health.generic_health = l + r
	g.synced_health = health.generic_health
	_flush_board_events(health, g, null)

## Shielded regions stop their part of the cross. Exposed regions can still take box damage.
static func cross_shields(health: Object, mask: int) -> int:
	var g = grid_for(health)
	if g == null:
		return 0
	var bare := mask
	for side in 2:
		var live: int = g.live_direction(side * 2) >> 1
		var row: int = target_row(health, live, -1, true)
		if row >= 0 and (g.inner_up(live, row) if live != side else g.row_shielded(side, row)):
			bare &= ~(1 if side == 0 else 4)
	if g.top_row_shielded():
		bare &= ~2
	return bare

static func apply_cross(health: Object, mask: int, line: bool, reduced: bool, melee: bool = false) -> void:
	var g = grid_for(health)
	var left: int = g.live_direction(0)
	var right: int = g.live_direction(2)
	if mask & 1 != 0: apply_damage(health, line, 0, left, reduced, -1, melee, left != 0)
	if mask & 4 != 0: apply_damage(health, line, 0, right, reduced, -1, melee, right != 2)
	if mask & 2 != 0: apply_damage(health, line, 0, 1, reduced, -1, melee)

## [C4-WEAK-BOX] every weak box broken by any hit (gun, melee, line, block, aimed or not) charge-stuns
## its host once, on the authority only; the host owns the stun (trigger_charge_stun, guarded so a host
## without it just takes the box).
static func _flush_board_events(health: Object, g: RefCounted, _source: Object) -> void:
	for side in 2:
		var hp: float = health.split_left if side == 0 or g.single_board else health.split_right
		if hp <= EPS and (g.inner_rails[side] or g.shield_total(side) > EPS):
			var pieces: PackedFloat32Array = g.shield_l if side == 0 else g.shield_r
			pieces.fill(0.0)
			g.inner_rails[side] = false
			g._write_ticks(health)
			g.revision += 1
	# Resolve after the entire hit, so a lethal cross cannot start a survivor reaction.
	if not g.single_board and not g.first_board_broken and health.generic_health > EPS:
		if (health.split_left <= EPS) != (health.split_right <= EPS):
			g.first_board_broken = true
			g._emit_after_contact(g.first_board_break.emit.bind(0 if health.split_left <= EPS else 1))
	# A collapsed board owns its own reaction, including a hit which removes the last shield too.
	if not g.first_board_broken and not g.first_shield_depletion_seen and health.generic_health > EPS and g.first_shield_depletion.has_connections():
		var shielded: bool = g.inner_rails[0] or g.inner_rails[1] or g.synced_l > 0 or g.synced_r > 0
		if g.had_board_shields and not shielded:
			g.first_shield_depletion_seen = true
			g._emit_after_contact(g.first_shield_depletion.emit)
		g.had_board_shields = shielded
	if g.weak_broken <= 0:
		return
	var n: int = g.weak_broken
	g.weak_broken = 0
	var host: Node = health._combat_host
	if not is_instance_valid(host) or not host.has_method("trigger_charge_stun"):
		return
	if host.is_inside_tree() and not host.is_multiplayer_authority():
		return
	for i in n:
		host.trigger_charge_stun(&"weak_box")

## An unselected enemy at launch cannot borrow a later hover during the same attack.
const UNAIMED_MELEE := {"c4_aim_row": -1, "c4_guard_side": -1, "c4_sub_inner": false, "c4_aim_between": false}

## [C4-ROW-AIM] the row this attacker is aiming at on `target` (-1 = none). Decided on the ATTACKING
## machine: a row the hit already carries (reward_context "c4_aim_row", e.g. sent with a remote hit) wins,
## else the local player's own hover, which its HUD stamps on the player as meta c4_aim = [target id, row].
## Never read from another machine's HUD.
static func aim_row_for(attacker: Object, target: Object, reward_context: Dictionary, direction: int = -1) -> int:
	if not (CONNECT_FOUR_PROTOTYPE and C4_ROW_AIM):
		return -1
	if reward_context.has("c4_aim_row"):
		return int(reward_context.c4_aim_row)
	if not is_instance_valid(attacker) or not is_instance_valid(target):
		return -1
	# [C4-MELEE-AIM] owner 00:57: a melee hit in Lance Guard takes the row nearest the crosshair on the
	# side it hits, read from the attacker's OWN view of this enemy's bar (local HUD of the attacking machine).
	# [HB-SWIPE-EDGE] also honor a live pre-fire guard snapshot if guard was released mid-swing.
	if bool(reward_context.get("lance", false)):
		var bar = target.get("_bar")
		var view = bar.get("_c4_view") if bar != null else null
		var hold_match: bool = HEALTHBOARD_SWIPE_EDGE_TARGET and view != null and int(view.get("_hold_melee_serial")) >= 0 and int(view.get("_hold_melee_serial")) == int(attacker.get_meta(&"melee_attack_serial", -2))
		var guard_live: bool = attacker.has_method("guard_hold_counts") and attacker.guard_hold_counts()
		if (guard_live or hold_match) and view != null and int(view.guard_player_id) == attacker.get_instance_id() and Engine.get_process_frames() - int(view.guard_frame) <= 2:
			var r: int = view.guard_row_for(direction)
			if r >= 0:
				return r
	if not attacker.has_meta(&"c4_aim"):
		return -1
	var a = attacker.get_meta(&"c4_aim")
	if not (a is Array and a.size() >= 3 and int(a[0]) == target.get_instance_id()):
		return -1
	# [C4-GUN-NEAREST] owner 02:31: the locked row is the nearest one, clamped, even off the bars; melee only
	# takes it while the crosshair is actually on a row (its own rule), the gun always.
	if bool(reward_context.get("lance", false)) and not bool(a[2]):
		return -1
	return int(a[1])

## [C4-STUN-SLASH 2026-11-28] owner 03:27: while the host is charge-stunned every hit is a straight-line SLASH
## (aim ignored, shields a bonus in the same hit). The slash as a mask: 1 = the screen-LEFT side (a right
## swipe, a gun hit on the left), 2 = the screen-RIGHT side (a left swipe, a gun hit on the right), 4 = the
## top row (a lunge; a centre gun hit, our reading). A cross-slash slashes each region it touches.
## 0 = not a slash (not stunned, or an unclassified hit: pogo, parried projectile...).
static func stun_slash_mask(reward_context: Dictionary, direction: int, charge_stunned: bool) -> int:
	if not CONNECT_FOUR_PROTOTYPE:
		return 0
	# [C4-PULL-LIGHT-HIT] owner 03:27: the green tractor pull's automatic light hit, with no other melee begun during
	# that pull ("c4_clean_pull", tagged where the light hit is built), breaks EVERY shield piece and takes no box.
	if bool(reward_context.get("light_hit", false)):
		return 8 if bool(reward_context.get("c4_clean_pull", false)) else 0
	if not charge_stunned:
		return 0
	var lance: bool = bool(reward_context.get("lance", false))
	if lance and bool(reward_context.get("backward_xslash", false)):
		var m: int = int(reward_context.get("backward_xslash_mask", 7))
		return (1 if m & 1 != 0 else 0) | (2 if m & 4 != 0 else 0) | (4 if m & 2 != 0 else 0)
	if lance and reward_context.has("lance_swipe_side"):
		var sw: int = int(reward_context.lance_swipe_side)
		return 1 if sw > 0 else (2 if sw < 0 else 4)   # right swipe = the screen-left side (the swipe -> side rule)
	if bool(reward_context.get("orbgun", false)) and not lance:
		return 1 if direction == 0 else (2 if direction == 2 else 4)
	return 0

## A stunned target exposes a line of boxes. Under MELEE_BODY_ROW_AIM, any melee hit (left swipe,
## right swipe, or lunge) clears every melee-breakable box across both sides' active rows while
## leaving gun chains / non-melee boxes intact. Gun slashes also break shield pieces along their line.
static func stun_slash(health: Object, mask: int, melee: bool, aim_row: int = -1) -> bool:
	var g = grid_for(health)
	if g == null or mask == 0:
		return false
	g.hit_serial += 1
	g.last_hit_melee = melee
	g.stun_serial = g.hit_serial   # [C4-STUN-DECAY] this whole hit decays green
	var before: float = g.shield_total(0) + g.shield_total(1)
	var cells: Array = []
	var contact := false
	g._slash = true   # [C4-GUN-BOXES] a slash skips gun boxes
	if MELEE_BODY_ROW_AIM and melee and (mask & 7) != 0 and (mask & 8) == 0:
		var hit_sides: int = 0
		var blocked_sides: int = 0
		var hit_row: int = -1
		for side in (1 if g.single_board else 2):
			if g.side_total(side) <= EPS:
				continue
			var row_s: int = g.target_row_of(side, aim_row, true)
			if row_s < 0 or not g.row_has_cells(side, row_s):
				continue
			hit_sides |= 1 << side
			if hit_row < 0 or row_s == aim_row:
				hit_row = row_s
			var c0: int = 0 if (side == 0 or g.single_board) else g.n_half_cols
			var side_breakable := false
			for k in g.n_half_cols:
				var ci: int = g.cell_idx(row_s, c0 + k)
				if g.cell_alive(ci) and not g.requires_gun(ci):
					if not cells.has(ci):
						cells.append(ci)
					side_breakable = true
			if not side_breakable:
				blocked_sides |= 1 << side
		g.last_hit_row = hit_row
		g.last_hit_sides = hit_sides
		g.last_hit_inner = (mask == 4)
		g.last_hit_blocked_sides = blocked_sides
		g._kill_all(cells, true)
		g._slash = false
		_commit(health, g)
		health.shield_hit_reduced = Vector2.ZERO
		return false
	if melee:
		for bit in [1, 2, 4]:
			if mask & bit == 0:
				continue
			var from_right: bool = bit == 2
			var original: int = 2 if from_right else 0
			var inner_edge: bool = bit == 4 or g.live_direction(original) != original
			for cell: int in g.slash_cells(bit):
				var row: int = g.cell_row(cell)
				var side: int = 0 if g.cell_col(cell) < g.n_half_cols else 1
				var shielded: bool = g.inner_up(side, row) if inner_edge else g.row_shielded(side, row)
				if shielded:
					contact = true
				elif not cells.has(cell):
					cells.append(cell)
		if mask & 8 != 0:
			contact = before > EPS
	else:
		cells = g.slash_cells(mask)
		for side in 2:
			if mask & (1 << side) == 0:
				continue
			var routed: int = g.live_direction(side * 2)
			for row in g.n_rows:
				if routed != side * 2: g.break_inner(1 - side, row)
				elif not GREEN_SHIELDS: g.break_piece(side, row)   # [GREEN-SHIELDS] only the charged swipe breaks it
		if mask & 8 != 0:   # [C4-PULL-LIGHT-HIT] every piece, both sides, no boxes
			for row in g.n_rows:
				if GREEN_SHIELDS: break   # [GREEN-SHIELDS] only the charged swipe breaks an outer shield
				g.break_piece(0, row)
				g.break_piece(1, row)
		if mask & 4 != 0:
			var row: int = g.top_live_row()
			if row >= 0:   # [C4-SUB-SIDE] the lunge slash breaks the row's INNER pieces (lunges never hit outer shields)
				g.break_inner(0, row)
				g.break_inner(1, row)
	g._kill_all(cells)
	g._slash = false
	g._write_ticks(health)
	health.health_hit_reduced = Vector2.ZERO
	health.shield_hit_reduced = Vector2.ZERO
	health.split_left = g.side_total(0)
	health.split_right = g.side_total(1)
	health.generic_health = health.split_left + health.split_right
	g.synced_health = health.generic_health
	_flush_board_events(health, g, null)
	return contact or g.shield_total(0) + g.shield_total(1) < before - EPS

## Resolve both halves of the same row independently. A shield absorbs melee and breaks on gunfire.
## For lunges (`melee` + `inner`), each half drills independently from the inside outward (reaching
## past emptied inner columns all the way to the outermost box on each side). On a charged melee
## slice (`line`), each unshielded half slices its whole row past gun-only boxes.
## [GREEN-LUNGE-SWEEP 2026-12-08] owner: a fully charged LUNGE also breaks every partialed (loose) green box on BOTH
## sides at once, whatever row or end it sits on. A charged swipe still works only its own side (swipe_hit).
## Called by the lunge branch after its own hit; reads charged_melee, so a partial charge does nothing here.
static func lunge_greens(health: Object) -> void:
	var g = grid_for(health)
	if g == null or not g.charged_melee:
		return
	var cells: Array = []
	for i in g.total_cells():
		if g.lunge_side >= 0 and (0 if g.cell_col(i) < g.n_half_cols else 1) != g.lunge_side:
			continue   # [LUNGE-ONE-CHAIN] its one chain only
		if g.cell_alive(i) and g.is_weak(i) and g.is_loose(i):
			cells.append(i)
	if cells.is_empty():
		return
	g._sweep = true
	g._kill_all(cells, true)
	g._sweep = false
	_commit(health, g)

static func pair_hit(health: Object, aim_row: int, melee: bool, inner: bool = false, line: bool = false) -> bool:
	var g = grid_for(health)
	if g == null:
		return false
	g.hit_serial += 1
	g.last_hit_melee = melee
	var contacted: bool = false
	var row: int = g.center_row_of(aim_row, melee)
	var hit_sides: int = 0
	var blocked_sides: int = 0
	var total_before: float = g.total()
	if line and melee and row >= 0:
		for side in (1 if g.single_board else 2):
			if g.lunge_side >= 0 and side != g.lunge_side:
				continue   # [LUNGE-ONE-CHAIN] the lunge works its one chain
			if g.inner_up(side, row) if inner else g.row_shielded(side, row):
				hit_sides |= 1 << side
				blocked_sides |= 1 << side
				contacted = true
			else:
				var cells: Array = g.swipe_cells(side, row, true, 0, inner)
				if not cells.is_empty():
					hit_sides |= 1 << side
					var hp_before: float = g.side_total(side)
					g._kill_all(cells, true)
					if g.side_total(side) >= hp_before - EPS:
						blocked_sides |= 1 << side
	else:
		for p in g.pair_targets(row, inner, MELEE_BODY_ROW_AIM and melee):
			var ps: int = int(p[0])
			if g.lunge_side >= 0 and ps != g.lunge_side:
				continue   # [LUNGE-ONE-CHAIN] the lunge works its one chain
			hit_sides |= 1 << ps
			if int(p[1]) < 0:
				if not melee:
					if inner: g.break_inner(ps, row)
					elif not GREEN_SHIELDS: g.break_piece(ps, row)   # [GREEN-SHIELDS] the gun never breaks an outer shield
				else:
					blocked_sides |= 1 << ps
				contacted = true
			else:
				var hp_before: float = g.side_total(ps)
				g._kill_all([int(p[1])])
				if melee and g.side_total(ps) >= hp_before - EPS:
					blocked_sides |= 1 << ps
	if melee and g.total() < total_before - EPS:
		# At least one side broke a box; keep per-side blocked_sides for red-X feedback without
		# letting an opposite-side gun chain shell up the enemy as if nothing broke.
		g.melee_gun_touch = false
		g.contacted_gun_chain = false
	g.last_hit_row = row
	g.last_hit_sides = hit_sides
	g.last_hit_inner = inner
	g.last_hit_blocked_sides = blocked_sides
	_commit(health, g)
	return contacted

## A swipe stops at the targeted shield or takes exposed boxes from that edge.
## Charged swings (`line`) slice the whole row, piercing past gun-only boxes.
## [GREEN-SHIELDS] the swipe on this hit comes from the side that breaks `side`'s outer shield: the left board / bar's
## (side 0) is broken by a RIGHT swipe, the right one's (side 1) by a LEFT swipe (the grid's per-hit swipe_dir, screen
## sign; the host's c4_swipe_dir is already consumed by the time the grid resolves).
## [CHARGED-BREAKS-SHIELD 2026-12-08] owner: an outer shield is a physical shield: ANY charged hit that reaches it breaks it,
## whatever direction (a swipe from either side; a lunge aimed at it, break_outer). The gun still never breaks one.
static func swipe_breaks_outer(health: Object, _side: int) -> bool:
	return grid_for(health) != null

## [CHARGED-BREAKS-SHIELD] breaks side `side`'s live outer shield piece (its first shielded row) for a charged hit that met
## it outside the swipe path (a lunge aimed at the dual bar's mask). True when one broke.
## `charged` = the caller vouches the hit was charged: a hitbox that touched the mask without resolving a hit on the body
## (lance_swipe.gd break_touched_masks), so no hit has stamped charged_melee.
static func break_outer(health: Object, side: int, charged: bool = false) -> bool:
	var g = grid_for(health)
	if g == null or not (g.charged_melee or charged) or side < 0 or side > 1 or g.reform_guarded(side):
		return false
	for row in g.n_rows:
		if g.row_shielded(side, row):
			g.hit_serial += 1
			g.last_hit_melee = true
			g.break_piece(side, row)
			_commit(health, g)
			return true
	return false

static func swipe_hit(health: Object, side: int, aim_row: int, line: bool, count: int, inner: bool = false) -> bool:
	var g = grid_for(health)
	if g == null:
		return false
	g.hit_serial += 1
	g.last_hit_melee = true
	var row: int = g.target_row_of(side, aim_row, true, inner)   # [TEST-DUALBAR] a linear bar starts at the swipe's end
	g.last_hit_row = row
	g.last_hit_sides = (1 << side) if row >= 0 else 0
	g.last_hit_inner = inner
	g.last_hit_blocked_sides = 0
	var contacted: bool = false
	if row >= 0 and (g.inner_up(side, row) if inner else g.row_shielded(side, row)):
		contacted = true
		g.last_hit_blocked_sides = 1 << side
		if GREEN_SHIELDS and not inner and g.charged_melee and swipe_breaks_outer(health, side) and not g.reform_guarded(side):
			g.break_piece(side, row)   # [CHARGED-BREAKS-SHIELD] a charged swipe from either side breaks it
	elif row >= 0 and g.linear_bar:
		# [TEST-DUALBAR] owner 2026-12-08: a swipe takes EVERY box on its bar that its rules let it break (greens still
		# need the charge, gun-chain boxes and empty sockets take nothing, every loose socket slams home).
		var hp_all: float = g.side_total(side)
		var all_cells: Array = []
		for r in g.n_rows:
			all_cells.append_array(g.row_cells(side, r, true, inner))
		g._sweep = true
		if SWIPE_ONE_BOX:   # [SWIPE-ONE-BOX] box by box from the aimed end, stopping at the first that breaks
			# [WORM-REAL-FIRST] a disarmed arm's stand-ins come after its real boxes (owner: hits on an unarmed bar
			# "don't deal proper damage": a stand-in is emptied again on the pick-up, so it is no damage)
			var stand: PackedInt32Array = g.worm_cells[side]
			for pass_i in 2:
				for ci in all_cells:
					if not g.cell_alive(int(ci)) or stand.has(int(ci)) != (pass_i == 1):
						continue
					g._kill_all([ci], true)
					if g.side_total(side) < hp_all - EPS:
						break
				if g.side_total(side) < hp_all - EPS:
					break
		else:
			g._kill_all(all_cells, true)
		g._sweep = false
		if g.side_total(side) >= hp_all - EPS:
			g.last_hit_blocked_sides = 1 << side
	elif row >= 0:
		var hp_before: float = g.side_total(side)
		g._kill_all(g.swipe_cells(side, row, line, count, inner), line)
		if g.side_total(side) >= hp_before - EPS:
			g.last_hit_blocked_sides = 1 << side
	_commit(health, g)
	return contacted

static func _commit(health: Object, g: RefCounted) -> void:
	# [C4-EMPTY-ROWS] Drilling a row's last box from the inside drops any outer shield still on that row
	# without breaking adjacent linked rows that still hold live boxes.
	for side in 2:
		var a: PackedFloat32Array = g.shield_l if side == 0 else g.shield_r
		var cleared_any := false
		for row in g.n_rows:
			if row < a.size() and a[row] > EPS and not g.row_has_cells(side, row):
				a[row] = 0.0
				g.shield_links[side].erase(row - 1)
				g.shield_links[side].erase(row)
				cleared_any = true
		if cleared_any:
			if side == 0: g.shield_l = a
			else: g.shield_r = a
			g.revision += 1
		if g.shield_total(side) <= EPS:
			g.shield_dents[side] = 0   # [SHIELD-SHOT-HP] gone by any path: the next shield starts whole
	_reform_shields(health, g)
	g._write_ticks(health)
	health.health_hit_reduced = Vector2.ZERO
	health.split_left = g.side_total(0)
	health.split_right = g.side_total(1)
	health.generic_health = health.split_left + health.split_right
	g.synced_health = health.generic_health
	_flush_board_events(health, g, null)

## [GREEN-SHIELD-REFORM 2026-12-08] owner: "When you break a green box, if the enemy has no shield, the shield will
## regenerate. And that's per arm ... the shield reforms on the end of that arm. This can happen as many green boxes
## exist." Each green box broken on an arm whose outer shield is all gone reforms one shield piece on that arm (its
## first row that still has boxes, at full strength and with no shot-block dents). One piece per arm per commit: a
## second green broken in the same hit finds the shield back and reforms nothing. The green's charge stun
## (weak_broken, flushed after this) still fires for every green: the stun and the reform both happen.
## [SHIELD-REFORM-DELAY 2026-12-08] owner: the reform used to land in the same instant, so "the player's active attack"
## broke it straight away: it waits SHIELD_REFORM_DELAY_S, then [SHIELD-REFORM-GUARD] the attack the player is in when it
## forms cannot break it ("the next attack has to be a charged hit on it"): reform_guarded().
const SHIELD_REFORM_DELAY_S: float = 0.3

static func _reform_shields(health: Object, g: RefCounted) -> void:
	var host: Node = health.get("_combat_host") as Node
	for side in 2:
		var n: int = g.weak_broken_sides[side]
		g.weak_broken_sides[side] = 0
		if n <= 0 or g.shield_total(side) > EPS or g.reform_pending[side] != 0:
			continue
		if host == null or not host.is_inside_tree():
			_apply_reform(health, g, side)
			continue
		g.reform_pending[side] = 1
		var sd: int = side
		host.get_tree().create_timer(SHIELD_REFORM_DELAY_S, false, true).timeout.connect(func() -> void:
			g.reform_pending[sd] = 0
			if is_instance_valid(host) and grid_for(health) == g:
				_apply_reform(health, g, sd))

## [WORM-FILL 2026-12-09] owner: "while an arm is disarmed, have all of its boxes filled, like partially filled. When it
## picks up its mask, whatever was unfilled becomes unfilled again. But while it's in this worm state, basically any
## attacks you do on this will like hit it. Like anything that would otherwise be treated as empty is treated as full."
## worm_fill(on): every empty box on arm `side` comes back at WORM_FILL_HP, already seated loose (FLAG_LOOSE: under the
## socket rule a melee hit breaks it straight away, no gun hit first; every hit path finds it);
## worm_fill(off): those boxes are emptied again, whatever they took meanwhile (the damage that went into them is not
## the host's own health). Driven by mask_unhook.gd (worm = its SEEK state, or on the host without its mask).
const WORM_FILL_HP: float = 0.5
var worm_cells: Array = [PackedInt32Array(), PackedInt32Array()]
## [WORM-FILL] the arm is disarmed right now (its every box draws partially filled, its live ones included). Kept as
## grid meta, not a member: a member added to this script while his game runs reloads as null on the live grid
## (the O-debug crash in BarView._signature, 2026-12-09).
const WORM_ON_META: StringName = &"worm_on"
static func is_worm(g: Object, side: int) -> bool:
	return g != null and bool((g.get_meta(WORM_ON_META, [false, false]) as Array)[side])

static func worm_fill(health: Object, g: RefCounted, side: int, on: bool) -> void:
	if g == null or side < 0 or side > 1 or (g.single_board and side != 0):
		return
	if is_worm(g, side) != on:
		var wo: Array = (g.get_meta(WORM_ON_META, [false, false]) as Array).duplicate()
		wo[side] = on
		g.set_meta(WORM_ON_META, wo)
		g.revision += 1
	var cells: PackedInt32Array = g.worm_cells[side]
	if on:
		if not cells.is_empty():
			return
		var c0: int = 0 if side == 0 else g.n_half_cols
		for row in g.n_rows:
			for c in g.n_half_cols:
				var i: int = g.cell_idx(row, c0 + c)
				if i >= 0 and i < g.cell_hp.size() and not g.cell_alive(i):
					g.cell_hp[i] = WORM_FILL_HP
					g.cell_flags[i] = g.cell_flags[i] | FLAG_LOOSE
					cells.append(i)
	else:
		if cells.is_empty():
			return
		for i in cells:
			if i < g.cell_hp.size():
				g.cell_hp[i] = 0.0
				g.cell_flags[i] = g.cell_flags[i] & ~FLAG_LOOSE
		cells = PackedInt32Array()
	g.worm_cells[side] = cells
	g.revision += 1
	_commit(health, g)

## [WORM-HIT 2026-12-09] owner: "anytime you hit an unarmed armbar ... it actually does hit at least one in the swipe
## direction you hit, or a lunge". A swipe or lunge that meets a torn-off arm takes its first live box from the end the
## blade met first (`from_inner`: the shoulder end), whatever kind (a melee hit on the arm itself, no charge or gun
## needed). True when a box broke.
static func worm_strike(health: Object, side: int, from_inner: bool) -> bool:
	var g = grid_for(health)
	if g == null or side < 0 or side > 1 or (g.single_board and side != 0):
		return false
	g.hit_serial += 1
	g.last_hit_melee = true
	g.last_hit_inner = from_inner
	g.last_hit_sides = 1 << side
	g.last_hit_blocked_sides = 0
	var broke: bool = false
	var stand: PackedInt32Array = g.worm_cells[side]   # [WORM-REAL-FIRST] real boxes first, stand-ins only after
	for r in g.n_rows * 2:
		for ci in g.row_cells(side, r % g.n_rows, true, from_inner):
			if g.cell_alive(int(ci)) and stand.has(int(ci)) == (r >= g.n_rows):
				g._kill(int(ci))
				if g.cell_alive(int(ci)):
					g.cell_hp[int(ci)] = 0.0   # a box melee can't break (gun-only) still goes: the hit always takes one
				g.last_hit_row = r % g.n_rows
				broke = true
				break
		if broke:
			break
	g.revision += 1
	_commit(health, g)
	return broke

## One reform on arm `side`: its first row that still has boxes, at full strength, undented, guarded against the
## player's current attack. Nothing when the arm has a shield again or no box left to carry one.
## [MASK-UNHOOK] an arm off its host (host meta mask_unhooked, mask_unhook.gd) gets its mask back only by reclaiming its
## keepsake (`from_keepsake`): every other reform (a green break's, the regen meter's) is dropped for it, or the shield
## was back 0.3 s after the break and the keepsake never fell (owner 2026-12-09: "it reattaches instantly").
static func _apply_reform(health: Object, g: RefCounted, side: int, from_keepsake: bool = false) -> void:
	if g.shield_total(side) > EPS:
		return
	var hst: Node = health.get("_combat_host") as Node
	if not from_keepsake and hst != null and hst.has_meta(&"mask_unhooked"):
		var off: Array = hst.get_meta(&"mask_unhooked")
		if side < off.size() and off[side] == true:
			return
	var cap: float = g._row_cap(side)
	if cap <= EPS:
		return
	var a: PackedFloat32Array = g.shield_l if side == 0 else g.shield_r
	for row in g.n_rows:
		if row < a.size() and g.row_has_cells(side, row):
			a[row] = cap
			g.shield_dents[side] = 0
			if side == 0: g.shield_l = a
			else: g.shield_r = a
			g.reform_guard_attack[side] = _player_attack_id()
			g.revision += 1
			g._write_ticks(health)
			if health.has_method("_sync_bracket_hp"):
				health._sync_bracket_hp()   # the brackets read the new shield, as a blast's reinforce does
			return

## The player through the GameRefs autoload, fetched by path: this script is compiled at autoload time (CombatSystem
## preloads it), before the GameRefs identifier exists.
static func _player_attack_id() -> int:
	var tree := Engine.get_main_loop() as SceneTree
	var refs: Node = tree.root.get_node_or_null(^"GameRefs") if tree != null else null
	var p = refs.get("player") if refs != null else null
	return int(p.get_meta("stab_attack_id", -1)) if is_instance_valid(p) else -1

## [SHIELD-REFORM-GUARD] true while the player is still in the attack that was running when arm `side`'s shield reformed:
## a melee break of that shield is refused. Any later attack clears the guard.
func reform_guarded(side: int) -> bool:
	var id: int = reform_guard_attack[side]
	if id < 0:
		return false
	if _player_attack_id() == id:
		return true
	reform_guard_attack[side] = -1
	return false

## [MASK-REGEN 2026-12-09] owner: "hits on an armless enemy is not dealing damage. It's basically attacking a hostage ...
## you have to fire a little beam, fire a little points into each of those boxes, and then you're hammering them into
## place ... anything that fails to accomplish this ... progress the shield regen ... after it's been hit 6 times, that
## shield is going to come right back." While an arm's mask is broken, every player hit on the enemy that changes no box
## (no box broken, damaged, seated or slammed: cell_hp and cell_flags both unchanged) is a wasted hit: it counts one step
## on the bare arm it struck, or on every bare arm when it struck no arm (the body). At n_half_cols steps (the arm's box
## count) the mask reforms, MASK_REGEN_STEP_S later (when the view's meter dot arrives), through _apply_reform (so the
## attack running then cannot break it: [SHIELD-REFORM-GUARD]). A hit that does work a box counts nothing. The count
## clears whenever the arm has its shield. CombatSystem.resolve_committed_phase_attack brackets every resolved hit with
## mask_regen_snapshot / mask_regen_after.
const MASK_REGEN_ENABLED: bool = true
const MASK_REGEN_STEP_S: float = 1.0

## [MASK-REGEN] before a hit resolves: [] when the hit cannot count (not the player's, no board, no bare arm)
static func mask_regen_snapshot(target: Object, attacker: Object) -> Array:
	if not MASK_REGEN_ENABLED or not is_instance_valid(target) or not is_instance_valid(attacker) or attacker != _player_node():
		return []
	var health = target.get("_health")
	var g = health.get("c4_grid") if health != null else null
	if g == null or g.single_board:
		return []
	var bare: int = 0
	for side in 2:
		if g.shield_total(side) > EPS:
			g.regen_steps[side] = 0
		elif g._row_cap(side) > EPS and g.reform_pending[side] == 0:
			bare |= 1 << side
	if bare == 0:
		return []
	return [health, g, bare, g.cell_hp.duplicate(), g.cell_flags.duplicate(), g.hit_serial]

## [MASK-REGEN] after the hit resolved: count it on the bare arm(s) when it worked no box
static func mask_regen_after(snap: Array, result: Dictionary, attack_key: String) -> void:
	if snap.is_empty() or bool(result.get("duplicate", false)):
		return
	var health: Object = snap[0]
	var g: RefCounted = snap[1]
	if attack_key != "" and attack_key == g._regen_last_key:
		return
	g._regen_last_key = attack_key
	if g.cell_hp != snap[3] or g.cell_flags != snap[4]:
		return   # the hit worked a box: real progress
	var sides: int = snap[2]
	if g.hit_serial != int(snap[5]) and g.last_hit_sides != 0:
		sides &= int(g.last_hit_sides)   # it struck an arm: only that arm counts (a shielded one counts nothing)
	var off: Array = []   # [MASK-UNHOOK] an arm off its host gets its mask back from its keepsake, not the meter
	var hst: Node = health.get("_combat_host") as Node
	if hst != null and hst.has_meta(&"mask_unhooked"):
		off = hst.get_meta(&"mask_unhooked")
	for side in 2:
		if not ((sides >> side) & 1) or g.shield_total(side) > EPS or g.reform_pending[side] != 0:
			continue
		if side < off.size() and off[side] == true:
			continue
		g.regen_steps[side] += 1
		if g.regen_steps[side] < g.n_half_cols:
			continue
		var host: Node = health.get("_combat_host") as Node
		if host == null or not host.is_inside_tree():
			g.regen_steps[side] = 0
			_apply_reform(health, g, side)
			continue
		g.reform_pending[side] = 1
		var sd: int = side
		host.get_tree().create_timer(MASK_REGEN_STEP_S, false, true).timeout.connect(func() -> void:
			g.reform_pending[sd] = 0
			g.regen_steps[sd] = 0
			if is_instance_valid(host) and grid_for(health) == g:
				_apply_reform(health, g, sd))

static func _player_node() -> Object:
	var tree := Engine.get_main_loop() as SceneTree
	var refs: Node = tree.root.get_node_or_null(^"GameRefs") if tree != null else null
	return refs.get("player") if refs != null else null

## Spinning targets resolve melee bottom-up, stopping at a shield or losing one exposed box.
static func spin_take(health: Object, region: int, inner: bool = false) -> bool:
	var g = grid_for(health)
	if g == null:
		return false
	var side: int = 0 if region == 0 else (1 if region == 2 else -1)
	if side < 0:
		var rl: int = target_row(health, 0, -1, true)
		var rr: int = target_row(health, 1, -1, true)
		side = 1 if rr > rl else 0
	elif C4_SWIPE_CROSSOVER and not g.single_board and g.side_truly_empty(side) and not g.side_truly_empty(1 - side):
		side = 1 - side   # [C4-SWIPE-CROSSOVER] the swiped bar is gone: its one thing comes off the other bar's inner end
		inner = true
	var row: int = target_row(health, side, -1, true)
	g.hit_serial += 1
	g.last_hit_melee = true
	g.last_hit_row = row
	g.last_hit_sides = (1 << side) if row >= 0 else 0
	g.last_hit_inner = inner
	g.last_hit_blocked_sides = 0
	var contacted: bool = false
	# [C4-SUB-SIDE] a spinning host's one thing: a lunge (inner) takes the inner piece / innermost box
	if row >= 0 and (g.inner_up(side, row) if inner else g.row_shielded(side, row)):
		contacted = true
		g.last_hit_blocked_sides = 1 << side
	elif row >= 0:
		var hp_before: float = g.side_total(side)
		g._kill_all(g.row_cells(side, row, false, inner))
		if g.side_total(side) >= hp_before - EPS:
			g.last_hit_blocked_sides = 1 << side
	g._write_ticks(health)
	health.health_hit_reduced = Vector2.ZERO
	health.split_left = g.side_total(0)
	health.split_right = g.side_total(1)
	health.generic_health = health.split_left + health.split_right
	g.synced_health = health.generic_health
	_flush_board_events(health, g, null)
	return contacted

## [C4-CENTRE-EMPTY] owner 05:38: a gun hit reported on a side whose AIMED row has nothing on that side, while the
## other side's same row does, is the shared row: a centre hit (so the empty side never falls back to another row
## and blocks on an orange box there).
static func gun_centre_by_row(health: Object, direction: int, aim_row: int) -> bool:
	var g = grid_for(health)
	# [TEST-DUALBAR] owner 2026-12-07: a dual bar has no centre target, even with the aimed bar emptied (the aim moves
	# to the bar that still has strips instead).
	if g == null or g.linear_bar or not (direction == 0 or direction == 2) or aim_row < 0 or aim_row >= g.n_rows:
		return false
	var s: int = 0 if direction == 0 else 1
	return g.shares_center_row(aim_row) and g.live_direction(direction) == direction and not g.row_has_any(s, aim_row) and g.row_has_any(1 - s, aim_row)

## [C4-SUB-SIDE] owner 08:57: this hit targets the INNER end of its row. ctx "c4_sub_inner" (the orb's fire-time stamp)
## wins, else the attacker's own stamp (player meta c4_sub = [target id, inner]), written each frame by its HUD from
## the strafe toward the enemy's centre. Between the bars it is always inner: hit_inner below.
static func sub_inner_for(attacker: Object, target: Object, reward_context: Dictionary) -> bool:
	if not (CONNECT_FOUR_PROTOTYPE and C4_SUB_SIDE):
		return false
	if reward_context.has("c4_sub_inner"):
		return bool(reward_context.c4_sub_inner)
	if not is_instance_valid(attacker) or not is_instance_valid(target) or not attacker.has_meta(&"c4_sub"):
		return false
	var a = attacker.get_meta(&"c4_sub")
	return a is Array and a.size() >= 2 and int(a[0]) == target.get_instance_id() and bool(a[1])

## [HB-SWIPE-EDGE 2026-11-29] Entry edge of a melee swipe on `board_side` (0 left / 1 right):
## right-swipe (+1, ->) always enters the board's LEFT edge (outer on left board, inner on right board);
## left-swipe (-1, <-) always enters its RIGHT edge (outer on right board, inner on left board).
static func swipe_edge_inner(board_side: int, swipe_dir: int) -> bool:
	if swipe_dir == 0 or board_side < 0:
		return false
	return (board_side == 1 and swipe_dir > 0) or (board_side == 0 and swipe_dir < 0)

## [C4-GUARD-OPEN] owner 08:57: the bar side Lance Guard opened on this enemy (0 left / 1 right, -1 both or none), from
## the attacker's OWN view (same freshness rule as the guard row).
static func guard_side_for(attacker: Object, target: Object) -> int:
	if not (CONNECT_FOUR_PROTOTYPE and C4_SUB_SIDE) or not is_instance_valid(attacker) or not is_instance_valid(target):
		return -1
	var bar = target.get("_bar")
	var view = bar.get("_c4_view") if bar != null else null
	var hold_match: bool = HEALTHBOARD_SWIPE_EDGE_TARGET and view != null and int(view.get("_hold_melee_serial")) >= 0 and int(view.get("_hold_melee_serial")) == int(attacker.get_meta(&"melee_attack_serial", -2))
	if not ((attacker.has_method("guard_hold_counts") and attacker.guard_hold_counts()) or hold_match):
		return -1
	if view == null or int(view.guard_player_id) != attacker.get_instance_id() or Engine.get_process_frames() - int(view.guard_frame) > 2:
		return -1
	var m: int = int(view.guard_open)
	return 0 if m == 1 else (1 if m == 2 else -1)

## [C4-SHARED-ROW] owner 04:50: the attacker's lock aim is BETWEEN the bars, so a gun hit is a centre (both sides)
## hit for the grid and the shot block whatever body side the projectile reports. ctx "c4_aim_between" wins, else the
## attacker's own stamped aim (player meta c4_aim[3]) on this target.
## [C4-SUB-SIDE] owner 20:15: a hit's row end, the one rule every path uses (CombatSystem, the empty rope): the
## crosshair on the body / between the bars (the lock's between aim, or an un-aimed hit on the body's centre) is
## ALWAYS inner on both bars; on a bar, the attacker's sticky pick (sub_inner_for).
## [C4-ROW-NAV] owner 20:22, experiment (on): row aiming follows the drawn rows. Hit areas come from the TARGET
## layout (the selected row fully grown), the selected row holds until the crosshair passes the middle of a
## neighbour's drawn area, and every row size change is a critically damped tween (enemy_bowtie_grid.gd).
## Off = the old hover (HOVER_HYSTERESIS on the mid-ease layout) and the linear focus ease.
const C4_ROW_NAV: bool = true

static func hit_inner(attacker: Object, target: Object, reward_context: Dictionary, direction: int, aim_row: int) -> bool:
	if not (CONNECT_FOUR_PROTOTYPE and C4_SUB_SIDE):
		return false
	if aim_between(attacker, target, reward_context) or (direction in [1, 3] and (aim_row < 0 or not reward_context.has("c4_sub_inner"))):
		return true
	return sub_inner_for(attacker, target, reward_context)

static func aim_between(attacker: Object, target: Object, reward_context: Dictionary) -> bool:
	if not (CONNECT_FOUR_PROTOTYPE and C4_ROW_AIM):
		return false
	if reward_context.has("c4_aim_between"):
		return bool(reward_context.c4_aim_between)
	if not is_instance_valid(attacker) or not is_instance_valid(target) or not attacker.has_meta(&"c4_aim"):
		return false
	var a = attacker.get_meta(&"c4_aim")
	return a is Array and a.size() >= 4 and int(a[0]) == target.get_instance_id() and bool(a[3])

## A charged or crit hit takes the whole line (owner 23:51). Read from the hit's own context so the
## host never has to know which attacks charge.
## [C4-LUNGE-ROW] owner 01:20: a FORWARD lunge / stab (a lance hit whose swipe side is forward). Charged or
## crit, it is a full-width line on one row whatever side it touched (resolve_attack reads it as a centre
## hit): the aimed row, else the TOP live row, never bottom-up.
static func full_row_hit(reward_context: Dictionary) -> bool:
	return CONNECT_FOUR_PROTOTYPE and bool(reward_context.get("lance", false)) and reward_context.has("lance_swipe_side") 		and int(reward_context.lance_swipe_side) == 0 and not bool(reward_context.get("backward_upward", false))

## [C4-GREEN-CHARGED] owner 2026-12-01: the hit is a charged melee, the only kind that may break a green charge-stun
## box. Not the crit, light hits, the dash parry, gun paths or backward orbs.
## [C4-GREEN-FULL-CHARGE 2026-12-08, owner] ...and only a FULL charge: a partial charge meets a green box like any
## other melee-proof box. The one rule every board reads (the resolver here, the board HUD's preview through
## full_charge), so the preview and the hit can never disagree.
static func charged_melee_hit(reward_context: Dictionary, attacker: Object = null) -> bool:
	if not CONNECT_FOUR_PROTOTYPE or not bool(reward_context.get("lance", false)) or bool(reward_context.get("light_hit", false)) or bool(reward_context.get("lance_projectile", false)):
		return false
	return bool(reward_context.get("committed_max_charge", false)) or full_charge(float(reward_context.get("lance_charge", 0.0)), attacker)

## [C4-GREEN-FULL-CHARGE] Is `charge` (0..1) a full charge for `attacker`? Full is the attacker's max-payout
## threshold (the moment the lance goes green), not 1.0. An attacker without one needs a whole charge.
static func full_charge(charge: float, attacker: Object) -> bool:
	var full_from: float = float(attacker.get("LUNGE_CHARGE_FULL_FROM")) if is_instance_valid(attacker) and "LUNGE_CHARGE_FULL_FROM" in attacker else 1.0
	return charge >= full_from - 0.0001

static func line_hit(attacker: Object, reward_context: Dictionary) -> bool:
	if not CONNECT_FOUR_PROTOTYPE or not bool(reward_context.get("lance", false)):
		return false
	if MELEE_BODY_ROW_AIM and bool(reward_context.get("c4_charge_climb", false)):
		return true
	if bool(reward_context.get("committed_max_charge", false)):
		return true
	return is_instance_valid(attacker) and attacker.has_method("charge_pull_crit_active") and attacker.charge_pull_crit_active()

# ----------------------------------------------------------------------------- the model

func configure(p_health_max: float, current: float) -> void:
	health_max = maxf(p_health_max, 0.0)
	_size_arrays()
	cell_max = health_max / float(live_cells())
	_fill_live()
	_fill_inner()
	shield_l.fill(0.0)
	shield_r.fill(0.0)
	roll_weak()
	var missing: float = health_max - current
	if missing > EPS:
		_remove_center_order(missing)
	weak_broken = 0   # boxes a mid-fight build starts without are not breaks
	weak_broken_sides = PackedInt32Array([0, 0])
	synced_health = total()
	revision += 1

## [C4-ROW-SPACE] Count of special (non-ordinary) tiles already placed on `side` in `row`
## (gun groups, blue special boxes, green weak boxes, hitbombs).
func _row_special_load(side: int, row: int) -> int:
	var c0: int = 0 if side == 0 else n_half_cols
	var mask: int = FLAG_GUN | FLAG_WEAK | FLAG_HITBOMB
	var special_load := 0
	for k in n_half_cols:
		if _has_flag(cell_idx(row, c0 + k), mask):
			special_load += 1
	return special_load

func _side_special_count(side: int) -> int:
	var total_s := 0
	for r in n_rows:
		total_s += _row_special_load(side, r)
	return total_s

func _side_blue_count(side: int) -> int:
	var c0: int = 0 if side == 0 else n_half_cols
	var total_b := 0
	for r in n_rows:
		for k in n_half_cols:
			if _has_flag(cell_idx(r, c0 + k), FLAG_SPECIAL):
				total_b += 1
	return total_b

## [C4-ROW-SPACE] Pick a candidate cell on `side`, preferring rows with the fewest existing special
## tiles (and among empty rows, fewer adjacent occupied rows) with random tie-breaks.
func _pick_spaced_cell(side: int, candidates: Array) -> int:
	if candidates.is_empty() or (single_board and side != 0):
		return -1
	var pool: Array = candidates.duplicate()
	pool.shuffle()
	var best: int = int(pool[0])
	var best_load: int = 2147483647
	var best_adj: int = 2147483647
	for c in pool:
		var ci: int = int(c)
		var r: int = cell_row(ci)
		var special_load: int = _row_special_load(side, r)
		var adj: int = 0
		if special_load == 0:
			if r > 0 and _row_special_load(side, r - 1) > 0:
				adj += 1
			if r + 1 < n_rows and _row_special_load(side, r + 1) > 0:
				adj += 1
		if special_load < best_load or (special_load == best_load and adj < best_adj):
			best = ci
			best_load = special_load
			best_adj = adj
	return best

## Balance weak boxes across the halves, starting in the cell weak_cell_from_inner steps out from
## the innermost column and spilling into adjacent columns on that half when weak_total exceeds n_rows.
## When weak_total is odd and one side holds more blue special tiles, the extra weak box balances
## the opposite side (e.g. 2 green on one side, 2 blue on the other).
func roll_weak() -> void:
	_size_arrays()
	if not authored_flags.is_empty() and authored_flags.size() == total_cells():
		cell_flags = authored_flags.duplicate()
		_rebuild_gun_groups()
		return
	cell_flags.fill(0)
	_roll_gun()   # [C4-GUN-BOXES] gun groups + blue specials first; weak boxes avoid occupied cells and prefer empty rows
	var extra_side := -1
	if weak_total % 2 == 1:
		var blue_l := _side_blue_count(0)
		var blue_r := _side_blue_count(1)
		if blue_l != blue_r:
			extra_side = 1 if blue_l > blue_r else 0
		else:
			extra_side = randi_range(0, 1)
	var pref_from_inner: int = clampi(weak_cell_from_inner, 0, maxi(n_half_cols - 1, 0))
	var col_order: Array[int] = [pref_from_inner]
	for d in range(1, n_half_cols):
		if pref_from_inner + d < n_half_cols:
			col_order.append(pref_from_inner + d)
		if pref_from_inner - d >= 0:
			col_order.append(pref_from_inner - d)
	for side in 2:
		var want: int = (weak_total if side == 0 else 0) if single_board else (weak_total >> 1) + int(side == extra_side)
		for _p in want:
			var pick: int = -1
			for from_in in col_order:
				var col: int = (n_half_cols - 1 - from_in) if side == 0 else (n_half_cols + from_in)
				var free_cells: Array = []
				for r in n_rows:
					var i: int = cell_idx(r, col)
					if not _has_flag(i, FLAG_GUN | FLAG_WEAK):
						free_cells.append(i)
				pick = _pick_spaced_cell(side, free_cells)
				if pick >= 0:
					break
			if pick < 0:
				break
			_set_flag(pick, FLAG_WEAK)
	_roll_hitbombs()
	if linear_bar:
		_apply_dualbar_specials()

## [TEST-DUALBAR] the bars' own specials, along the single row counted from each bar's OUTER end: the left bar's blues
## at DUALBAR_BLUE_FRACS, the right bar's DUALBAR_GUN_CHAIN gun-only boxes centred and joined into one gun group (one
## gun hit breaks the whole chain). A green rolled onto those cells gives way; bomb boxes are cleared from the bars.
func _apply_dualbar_specials() -> void:
	var clear_mask: int = FLAG_WEAK | FLAG_HITBOMB | FLAG_GUN | FLAG_GUN_HIT | FLAG_SPECIAL | FLAG_INNER_SPECIAL
	var cols: int = total_cols()
	for i in total_cells():
		_clear_flag(i, FLAG_HITBOMB)   # owner 20:35: no bomb boxes on the bars (a lone bomb has nothing to chain into)
	for f in DUALBAR_BLUE_FRACS:
		var k: int = clampi(roundi(float(n_half_cols) * f) - 1, 0, n_half_cols - 1)
		var i: int = cell_idx(0, k)   # left half: column 0 is its outer end
		_clear_flag(i, clear_mask)
		_set_flag(i, FLAG_SPECIAL)
	var run: int = mini(DUALBAR_GUN_CHAIN, n_half_cols)
	var start: int = maxi(0, (n_half_cols - run) / 2)
	var chain: Array[int] = []
	for k in run:
		var i: int = cell_idx(0, cols - 1 - (start + k))   # right half: its last column is its outer end
		_clear_flag(i, clear_mask)
		_set_flag(i, FLAG_GUN)
		chain.append(i)
	_rebuild_gun_groups()
	var gid: int = gun_group[chain[0]] if not chain.is_empty() else -1
	for i in chain:
		gun_group[i] = gid   # a row run, not a column run: join it by hand

## [C4-HITBOMB] place configured hitbombs in the largest connected chunk(s) of matching cells
## (using the same orthogonal + unblocked-diagonal touching rule the domino chain uses),
## preferring rows with fewer existing special tiles inside each chosen chunk.
func _roll_hitbombs() -> void:
	_clear_flag_all(FLAG_HITBOMB)
	bomb_frontier.clear()
	bomb_timer = 0.0
	bomb_step = 0
	if not C4_HITBOMBS or hitbomb_count <= 0:
		return
	var cols: int = total_cols()
	var visited: Dictionary = {}
	var chunks: Array = []
	for row in n_rows:
		for col in cols:
			var start: int = cell_idx(row, col)
			if visited.has(start) or not _matches_bomb_type(start, hitbomb_type, true):
				continue
			var comp: Array[int] = []
			var q: Array[int] = [start]
			visited[start] = true
			var head: int = 0
			while head < q.size():
				var u: int = q[head]
				head += 1
				comp.append(u)
				for v in hitbomb_neighbors(u, hitbomb_type, true):
					if not visited.has(v):
						visited[v] = true
						q.append(v)
			comp.shuffle()
			chunks.append(comp)
	if chunks.is_empty():
		return
	chunks.shuffle()   # random tie-break among equal-largest chunks
	chunks.sort_custom(func(a: Array, b: Array) -> bool: return a.size() > b.size())
	var placed: int = 0
	for comp in chunks:
		if placed >= hitbomb_count:
			break
		if not comp.is_empty():
			var side: int = 0 if cell_col(int(comp[0])) < n_half_cols else 1
			var pick: int = _pick_spaced_cell(side, comp)
			if pick >= 0:
				_set_flag(pick, FLAG_HITBOMB)
				comp.erase(pick)
				placed += 1
	if placed < hitbomb_count:
		for comp in chunks:
			while placed < hitbomb_count and not comp.is_empty():
				var side: int = 0 if cell_col(int(comp[0])) < n_half_cols else 1
				var pick: int = _pick_spaced_cell(side, comp)
				if pick < 0:
					break
				_set_flag(pick, FLAG_HITBOMB)
				comp.erase(pick)
				placed += 1

## [TESTBOT] Rebuild gun_group IDs from current FLAG_GUN / FLAG_SPECIAL flags: vertically adjacent
## purple gun-only cells in a column share one group ID (0..), while each blue special cell gets
## its own unique group ID >= max(chain_count, gun_groups_cfg.size()).
func _rebuild_gun_groups() -> void:
	gun_chain_origins.clear()
	var cells: int = total_cells()
	var cols: int = total_cols()
	if gun_group.size() != cells:
		gun_group.resize(cells)
	gun_group.fill(-1)
	var next_gid := 0
	for col in cols:
		var in_run := false
		for row in n_rows:
			var i := cell_idx(row, col)
			if requires_gun(i):
				if not in_run:
					in_run = true
					next_gid += 1
				gun_group[i] = next_gid - 1
			else:
				in_run = false
	var special_gid: int = maxi(next_gid, gun_groups_cfg.size())
	for row in n_rows:
		for col in cols:
			var i := cell_idx(row, col)
			if _has_flag(i, FLAG_SPECIAL):
				_set_flag(i, FLAG_GUN)
				gun_group[i] = special_gid
				special_gid += 1

## Assign one editor tile. An explicit group makes every painted purple cell break together.
func paint_editor_cell(i: int, flags: int, group: int = -1) -> void:
	if flags & FLAG_SPECIAL and cell_col(i) != 0 and cell_col(i) != total_cols() - 1:
		flags |= FLAG_INNER_SPECIAL
	cell_flags[i] = flags
	if not cell_alive(i):
		cell_hp[i] = cell_max
	if flags & FLAG_GUN and group < 0:
		group = 0
		for existing in gun_group:
			group = maxi(group, existing + 1)
	gun_group[i] = group
	synced_health = total()
	revision += 1

## [TESTBOT] Swap all tile properties (flags + HP) between two live cells on this board.
func swap_cells(a: int, b: int) -> void:
	var cells: int = total_cells()
	if a == b or a < 0 or b < 0 or a >= cells or b >= cells:
		return
	var hp_a: float = cell_hp[a]
	cell_hp[a] = cell_hp[b]
	cell_hp[b] = hp_a
	var fl_a: int = cell_flags[a]
	cell_flags[a] = cell_flags[b]
	cell_flags[b] = fl_a
	var group_a := gun_group[a]
	gun_group[a] = gun_group[b]
	gun_group[b] = group_a
	revision += 1

## [TESTBOT] Describe a cell's tile kind for editor UI badges and tooltips.
func cell_kind_name(i: int) -> String:
	if i < 0 or i >= total_cells() or not cell_alive(i):
		return "Empty"
	if _has_flag(i, FLAG_WEAK):
		return "Green Weak"
	if _has_flag(i, FLAG_SPECIAL):
		return "Blue Special"
	if is_hitbomb(i):
		return "Hitbomb"
	if is_gun(i):
		return "Purple Gun"
	return "Purple Omni"

## [TESTBOT] Export exact cell layout + summary counts for saving as a reusable preset.
func export_layout_masks() -> Dictionary:
	var outer_blue := 0
	var inner_blue := 0
	var weak_n := 0
	var bomb_n := 0
	var cols: int = total_cols()
	var chain_sizes: Dictionary = {}
	for row in n_rows:
		for col in cols:
			var i := cell_idx(row, col)
			if _has_flag(i, FLAG_WEAK):
				weak_n += 1
			if is_hitbomb(i):
				bomb_n += 1
			if _has_flag(i, FLAG_SPECIAL):
				if _has_flag(i, FLAG_INNER_SPECIAL):
					inner_blue += 1
				elif col == 0 or col == cols - 1:
					outer_blue += 1
				else:
					outer_blue += 1
			elif requires_gun(i):
				var gid := gun_group[i]
				chain_sizes[gid] = int(chain_sizes.get(gid, 0)) + 1
	var ggroups: Array = []
	for gid in chain_sizes:
		ggroups.append(int(chain_sizes[gid]))
	var flags_arr: Array[int] = []
	flags_arr.resize(cell_flags.size())
	for i in cell_flags.size():
		flags_arr[i] = int(cell_flags[i]) & ~FLAG_GUN_HIT
	return {
		"custom_layout": true,
		"shield_links": shield_links.duplicate(true),
		"c4_rows": n_rows,
		"c4_cols_per_side": n_half_cols,
		"c4_inner_shields": inner_enabled,
		"c4_gun_groups": ggroups,
		"c4_special_boxes": outer_blue,
		"c4_inner_special_boxes": inner_blue,
		"c4_weak_boxes": weak_n,
		"c4_hitbombs": bomb_n,
		"cell_flags": flags_arr,
		"cell_groups": Array(gun_group),
	}

## [TESTBOT] Restore exact saved cell layout onto this grid (supports unlimited cell_flags + legacy bitmasks).
func apply_custom_masks(d: Dictionary) -> void:
	_size_arrays()
	load_shield_links(d)
	cell_flags.fill(0)
	var cells: int = total_cells()
	if d.has("cell_flags") and d["cell_flags"] is Array:
		var src: Array = d["cell_flags"]
		# Saved layouts may predate the one-board toggle. Copy by row and column.
		var stride := total_cols()
		if single_board and src.size() == cells * 2:
			stride = 2 * n_half_cols
		elif not single_board and src.size() * 2 == cells:
			stride = n_half_cols
		for i in cells:
			var col := cell_col(i)
			var source := cell_row(i) * stride + col
			if col >= stride or source >= src.size():
				continue
			var f: int = int(src[source]) & ~FLAG_GUN_HIT
			if (f & FLAG_SPECIAL) != 0:
				f |= FLAG_GUN
			cell_flags[i] = f
	else:
		# Migrate older presets saved with legacy 8-col 64-bit masks.
		var wm: int = int(d.get("weak_mask", 0))
		var sm: int = int(d.get("special_mask", 0))
		var gm: int = int(d.get("gun_mask", 0)) | sm
		var hm: int = int(d.get("hitbomb_mask", 0))
		var mr: int = mini(n_rows, _LEGACY_ROWS)
		var mc: int = mini(n_half_cols, _LEGACY_HALF_COLS)
		for row in mr:
			for k in mc:
				for side in (1 if single_board else 2):
					var old_col: int = k if side == 0 else _LEGACY_COLS - 1 - k
					var old_i: int = row * _LEGACY_COLS + old_col
					var new_col: int = k if side == 0 else total_cols() - 1 - k
					var new_i: int = cell_idx(row, new_col)
					var f: int = 0
					if ((wm >> old_i) & 1) == 1: f |= FLAG_WEAK
					if ((sm >> old_i) & 1) == 1: f |= FLAG_SPECIAL | FLAG_GUN
					if ((gm >> old_i) & 1) == 1: f |= FLAG_GUN
					if ((hm >> old_i) & 1) == 1: f |= FLAG_HITBOMB
					cell_flags[new_i] = f
	bomb_frontier.clear()
	bomb_timer = 0.0
	bomb_step = 0
	_fill_live()
	_rebuild_gun_groups()
	var saved_groups: Array = d.get("cell_groups", [])
	if saved_groups.size() == cells:
		for i in cells:
			if is_gun(i): gun_group[i] = int(saved_groups[i])
	revision += 1

## [C4-GUN-BOXES] each configured group (a vertical run of `size` rows) goes on a random side, alternating, in that
## side's second-outermost column, at a start row minimizing existing special load and never over another gun box.
func _roll_gun() -> void:
	gun_chain_origins.clear()
	_clear_flag_all(FLAG_SPECIAL | FLAG_GUN | FLAG_GUN_HIT)
	var cells: int = total_cells()
	var cols: int = total_cols()
	gun_group.resize(cells)
	gun_group.fill(-1)
	if not C4_GUN_BOXES:
		return
	var sides: Array = [0] if single_board else [0, 1]
	sides.shuffle()
	for gi in gun_groups_cfg.size():
		var size: int = clampi(int(gun_groups_cfg[gi]), 1, n_rows)
		var side: int = int(sides[gi % sides.size()])
		var inset := mini(1, n_half_cols - 1)
		var col: int = inset if side == 0 else cols - 1 - inset
		var starts: Array = range(n_rows - size + 1)
		starts.shuffle()
		var best_st: int = -1
		var best_load: int = 2147483647
		for st in starts:
			var free: bool = true
			var load_sum: int = 0
			for r in range(int(st), int(st) + size):
				if _has_flag(cell_idx(r, col), FLAG_GUN):
					free = false
					break
				load_sum += _row_special_load(side, r)
			if not free:
				continue
			if load_sum < best_load:
				best_st = int(st)
				best_load = load_sum
		if best_st >= 0:
			for r in range(best_st, best_st + size):
				var ci: int = cell_idx(r, col)
				_set_flag(ci, FLAG_GUN)
				gun_group[ci] = gi

	var next_gid: int = gun_groups_cfg.size()
	# Outer blue special boxes: deal alternately across sides in outermost column first, spilling inward if full.
	if special_box_count > 0:
		var next_side := randi_range(0, 1)
		for _n in special_box_count:
			var pick: int = -1
			for k in n_half_cols:
				for attempt in 2:
					var s: int = next_side if attempt == 0 else (1 - next_side)
					var col: int = k if s == 0 else cols - 1 - k
					var free_cells: Array = []
					for row in n_rows:
						var cell := cell_idx(row, col)
						if not is_gun(cell):
							free_cells.append(cell)
					pick = _pick_spaced_cell(s, free_cells)
					if pick >= 0:
						next_side = 1 - s
						break
				if pick >= 0:
					break
			if pick < 0:
				break
			_set_flag(pick, FLAG_SPECIAL | FLAG_GUN)
			gun_group[pick] = next_gid
			next_gid += 1

	# Inner blue special boxes: innermost column of whichever side has fewer special tiles, spilling outward if full.
	if inner_special_box_count > 0:
		for _m in inner_special_box_count:
			var count_l := _side_special_count(0)
			var count_r := _side_special_count(1)
			var pref_side: int = randi_range(0, 1) if count_l == count_r else (0 if count_l < count_r else 1)
			var pick: int = -1
			for offset in n_half_cols:
				for attempt in 2:
					var s: int = pref_side if attempt == 0 else (1 - pref_side)
					var inner_col: int = (n_half_cols - 1 - offset) if s == 0 else (n_half_cols + offset)
					var free_cells: Array = []
					for row in n_rows:
						var cell := cell_idx(row, inner_col)
						if not is_gun(cell):
							free_cells.append(cell)
					pick = _pick_spaced_cell(s, free_cells)
					if pick >= 0:
						break
				if pick >= 0:
					break
			if pick < 0:
				break
			_set_flag(pick, FLAG_SPECIAL | FLAG_INNER_SPECIAL | FLAG_GUN)
			gun_group[pick] = next_gid
			next_gid += 1

## [TESTBOT] Resize and reconcile tile counts while retaining the existing layout as closely as possible:
## - Existing rows stay bottom-anchored so adding rows stacks new blank rows on top without moving existing boxes.
## - Existing columns stay inner-anchored so adding columns expands outward without moving existing boxes.
## - Outer blue, inner blue, green weak, and hitbomb counts add or remove ONLY the delta instead of re-rolling.
func resize_and_reconcile(new_rows: int, new_half_cols: int, new_health_max: float) -> void:
	var old_rows: int = maxi(n_rows, 1)
	var old_half_cols: int = maxi(n_half_cols, 1)
	var old_cols: int = total_cols()
	var old_flags: PackedByteArray = cell_flags.duplicate()

	n_rows = maxi(1, new_rows)
	n_half_cols = maxi(1, new_half_cols)
	health_max = maxf(new_health_max, 0.0)
	_size_arrays()
	cell_max = health_max / float(live_cells())
	_fill_live()
	_fill_inner()
	cell_flags.fill(0)
	bomb_frontier.clear()
	bomb_timer = 0.0
	bomb_step = 0

	# Copy existing cells: bottom-anchored vertically (matching upward row stacking), inner-anchored horizontally.
	var row_shift: int = n_rows - old_rows
	if row_shift != 0:
		for side in 2:
			var shifted := []
			for link in shield_links[side]:
				var row := int(link) + row_shift
				if row >= 0 and row + 1 < n_rows:
					shifted.append(row)
			shield_links[side] = shifted
	var copy_cols: int = mini(old_half_cols, n_half_cols)
	if old_flags.size() == old_rows * old_cols:
		for old_r in old_rows:
			var new_r: int = old_r + row_shift
			if new_r < 0 or new_r >= n_rows:
				continue
			for side in (1 if single_board else 2):
				for d_in in copy_cols:
					var old_col: int = (old_half_cols - 1 - d_in) if side == 0 else (old_half_cols + d_in)
					var new_col: int = (n_half_cols - 1 - d_in) if side == 0 else (n_half_cols + d_in)
					var old_i: int = old_r * old_cols + old_col
					var new_i: int = cell_idx(new_r, new_col)
					cell_flags[new_i] = int(old_flags[old_i]) & ~FLAG_GUN_HIT

	_reconcile_blue(false, special_box_count)
	_reconcile_blue(true, inner_special_box_count)
	_reconcile_weak(weak_total)
	_reconcile_hitbombs(hitbomb_count)
	_rebuild_gun_groups()
	weak_broken = 0
	weak_broken_sides = PackedInt32Array([0, 0])
	synced_health = total()
	revision += 1

func _reconcile_blue(inner_kind: bool, want: int) -> void:
	want = maxi(0, want)
	var cells: int = total_cells()
	var cols: int = total_cols()
	var cur: Array[int] = []
	for i in cells:
		if _has_flag(i, FLAG_SPECIAL) and _has_flag(i, FLAG_INNER_SPECIAL) == inner_kind:
			cur.append(i)
	if cur.size() > want:
		var drop: int = cur.size() - want
		for _d in drop:
			# Prefer removing from whichever side currently has more specials, then newest/topmost row.
			var c_l := _side_special_count(0)
			var c_r := _side_special_count(1)
			var pref_side: int = 0 if c_l >= c_r else 1
			var pick_idx: int = -1
			for idx_k in cur.size():
				var ci: int = cur[idx_k]
				var s: int = 0 if cell_col(ci) < n_half_cols else 1
				if s == pref_side:
					pick_idx = idx_k
					break
			if pick_idx < 0:
				pick_idx = cur.size() - 1
			var rem_cell: int = cur[pick_idx]
			cur.remove_at(pick_idx)
			_clear_flag(rem_cell, FLAG_SPECIAL | FLAG_INNER_SPECIAL | FLAG_GUN | FLAG_GUN_HIT)
	elif cur.size() < want:
		var add_n: int = want - cur.size()
		var blue_l := _side_blue_count(0)
		var blue_r := _side_blue_count(1)
		var next_side: int = 0 if blue_l < blue_r else (1 if blue_r < blue_l else randi_range(0, 1))
		for _a in add_n:
			var pick: int = -1
			var pref_side: int = next_side
			if inner_kind:
				var sl := _side_special_count(0)
				var sr := _side_special_count(1)
				pref_side = randi_range(0, 1) if sl == sr else (0 if sl < sr else 1)
			# First pass avoids all existing specials/weak/bombs; second pass falls back to any non-gun cell.
			for strict in [true, false]:
				var avoid_mask: int = (FLAG_GUN | FLAG_WEAK | FLAG_HITBOMB) if strict else FLAG_GUN
				for step in n_half_cols:
					for attempt in 2:
						var s: int = pref_side if attempt == 0 else (1 - pref_side)
						var col: int
						if inner_kind:
							col = (n_half_cols - 1 - step) if s == 0 else (n_half_cols + step)
						else:
							col = step if s == 0 else (cols - 1 - step)
						var free_cells: Array = []
						for row in n_rows:
							var ci: int = cell_idx(row, col)
							if not _has_flag(ci, avoid_mask):
								free_cells.append(ci)
						pick = _pick_spaced_cell(s, free_cells)
						if pick >= 0:
							next_side = 1 - s
							break
					if pick >= 0:
						break
				if pick >= 0:
					break
			if pick < 0:
				break
			_clear_flag(pick, FLAG_WEAK | FLAG_HITBOMB)
			var bits: int = (FLAG_SPECIAL | FLAG_INNER_SPECIAL | FLAG_GUN) if inner_kind else (FLAG_SPECIAL | FLAG_GUN)
			_set_flag(pick, bits)

func _reconcile_weak(want: int) -> void:
	want = maxi(0, want)
	var cells: int = total_cells()
	var cur: Array[int] = []
	for i in cells:
		if _has_flag(i, FLAG_WEAK):
			cur.append(i)
	if cur.size() > want:
		var drop: int = cur.size() - want
		for _d in drop:
			var wl := 0
			var wr := 0
			for ci in cur:
				if cell_col(ci) < n_half_cols: wl += 1
				else: wr += 1
			var pref_side: int = 0 if wl >= wr else 1
			var pick_idx: int = -1
			for idx_k in cur.size():
				var s: int = 0 if cell_col(cur[idx_k]) < n_half_cols else 1
				if s == pref_side:
					pick_idx = idx_k
					break
			if pick_idx < 0:
				pick_idx = cur.size() - 1
			var rem_cell: int = cur[pick_idx]
			cur.remove_at(pick_idx)
			_clear_flag(rem_cell, FLAG_WEAK)
	elif cur.size() < want:
		var add_n: int = want - cur.size()
		var pref_from_inner: int = clampi(weak_cell_from_inner, 0, maxi(n_half_cols - 1, 0))
		var col_order: Array[int] = [pref_from_inner]
		for d in range(1, n_half_cols):
			if pref_from_inner + d < n_half_cols:
				col_order.append(pref_from_inner + d)
			if pref_from_inner - d >= 0:
				col_order.append(pref_from_inner - d)
		for _a in add_n:
			var wl := 0
			var wr := 0
			for ci in cur:
				if cell_col(ci) < n_half_cols: wl += 1
				else: wr += 1
			var pref_side: int
			if wl != wr:
				pref_side = 0 if wl < wr else 1
			else:
				var bl := _side_blue_count(0)
				var br := _side_blue_count(1)
				pref_side = (1 if bl > br else 0) if bl != br else randi_range(0, 1)
			var pick: int = -1
			for strict in [true, false]:
				var avoid_mask: int = (FLAG_GUN | FLAG_WEAK | FLAG_HITBOMB) if strict else (FLAG_GUN | FLAG_WEAK)
				for attempt in 2:
					var s: int = pref_side if attempt == 0 else (1 - pref_side)
					for from_in in col_order:
						var col: int = (n_half_cols - 1 - from_in) if s == 0 else (n_half_cols + from_in)
						var free_cells: Array = []
						for r in n_rows:
							var ci: int = cell_idx(r, col)
							if not _has_flag(ci, avoid_mask):
								free_cells.append(ci)
						pick = _pick_spaced_cell(s, free_cells)
						if pick >= 0:
							break
					if pick >= 0:
						break
				if pick >= 0:
					break
			if pick < 0:
				break
			_clear_flag(pick, FLAG_HITBOMB)
			_set_flag(pick, FLAG_WEAK)
			cur.append(pick)

func _reconcile_hitbombs(want: int) -> void:
	want = maxi(0, want)
	var cells: int = total_cells()
	var cur: Array[int] = []
	for i in cells:
		if _has_flag(i, FLAG_HITBOMB):
			if C4_HITBOMBS and _matches_bomb_type(i, hitbomb_type, true):
				cur.append(i)
			else:
				_clear_flag(i, FLAG_HITBOMB)
	if not C4_HITBOMBS or want <= 0:
		_clear_flag_all(FLAG_HITBOMB)
		return
	if cur.size() > want:
		var drop: int = cur.size() - want
		for _d in drop:
			var rem_cell: int = cur.pop_back()
			_clear_flag(rem_cell, FLAG_HITBOMB)
		return
	if cur.size() == want:
		return
	var need: int = want - cur.size()
	var cols: int = total_cols()
	var visited: Dictionary = {}
	var chunks: Array = []
	for row in n_rows:
		for col in cols:
			var start: int = cell_idx(row, col)
			if visited.has(start) or not _matches_bomb_type(start, hitbomb_type, true):
				continue
			var comp: Array[int] = []
			var q: Array[int] = [start]
			visited[start] = true
			var head: int = 0
			while head < q.size():
				var u: int = q[head]
				head += 1
				if not _has_flag(u, FLAG_HITBOMB):
					comp.append(u)
				for v in hitbomb_neighbors(u, hitbomb_type, true):
					if not visited.has(v):
						visited[v] = true
						q.append(v)
			if not comp.is_empty():
				comp.shuffle()
				chunks.append(comp)
	if chunks.is_empty():
		return
	chunks.shuffle()
	chunks.sort_custom(func(a: Array, b: Array) -> bool: return a.size() > b.size())
	var placed: int = 0
	for comp in chunks:
		if placed >= need:
			break
		var side: int = 0 if cell_col(int(comp[0])) < n_half_cols else 1
		var pick: int = _pick_spaced_cell(side, comp)
		if pick >= 0:
			_set_flag(pick, FLAG_HITBOMB)
			comp.erase(pick)
			placed += 1
	if placed < need:
		for comp in chunks:
			while placed < need and not comp.is_empty():
				var side: int = 0 if cell_col(int(comp[0])) < n_half_cols else 1
				var pick: int = _pick_spaced_cell(side, comp)
				if pick < 0:
					break
				_set_flag(pick, FLAG_HITBOMB)
				comp.erase(pick)
				placed += 1

func _fill_live() -> void:
	_size_arrays()
	cell_hp.fill(cell_max)

func live_cells() -> int:
	return total_cells()

func col_live(col: int) -> bool:
	return col >= 0 and col < total_cols()

## [C4-SUB-SIDE] every inner piece up on the host's rows (spawn, full reset / respawn).
func _fill_inner() -> void:
	_size_arrays()
	inner_rails[0] = C4_SUB_SIDE and inner_enabled and not single_board
	inner_rails[1] = inner_rails[0] and not single_board

func inner_up(side: int, row: int) -> bool:
	if single_board:
		return side == 0 and row_shielded(1, row)
	return row >= 0 and row < n_rows and inner_rails[side] and (row_has_cells(side, row) or side_total(side) > EPS)

func break_inner(side: int, row: int) -> void:
	if single_board:
		if side == 0: break_piece(1, row)
		return
	if row < 0 or row >= n_rows:
		return
	inner_rails[side] = false
	revision += 1

## Project the continuous rail across the board, including gaps in its health cells.
func inner_rows(side: int) -> PackedFloat32Array:
	if single_board and side == 0:
		return shield_rows(1)
	var out := PackedFloat32Array()
	out.resize(n_rows)
	out.fill(1.0 if inner_rails[side] and side_total(side) > EPS else 0.0)
	return out

func is_weak(i: int) -> bool:
	return _has_flag(i, FLAG_WEAK)

func is_special(i: int) -> bool:
	return _has_flag(i, FLAG_SPECIAL)

func is_gun(i: int) -> bool:
	return _has_flag(i, FLAG_GUN)

func is_gun_hit(i: int) -> bool:
	return _has_flag(i, FLAG_GUN_HIT)

func is_loose(i: int) -> bool:
	return _has_flag(i, FLAG_LOOSE)

## [TEST-SOCKET] a box under the two-hit socket rule (gun seats, melee slams): blue, green and plain purple; the gun
## chain and bomb boxes keep their own rules.
func socketed(i: int) -> bool:
	return socket_test and not requires_gun(i) and not is_hitbomb(i)

## [TEST-SOCKET] owner 2026-12-08: half-cell (side, row, k) and its neighbour k + dk on the same row are live segments of
## one gun chain, so the socket look outlines them as one run (no ring between them).
func half_cell_chain_joined(side: int, row: int, k: int, dk: int) -> bool:
	var k2: int = k + dk
	if k2 < 0 or k2 >= n_half_cols:
		return false
	var cols: int = total_cols()
	var a: int = cell_idx(row, k if side == 0 else cols - 1 - k)
	var b: int = cell_idx(row, k2 if side == 0 else cols - 1 - k2)
	return cell_alive(a) and cell_alive(b) and requires_gun(a) and requires_gun(b) and gun_group[a] >= 0 and gun_group[a] == gun_group[b]

## [TEST-SOCKET] the loose flag of half-cell (side, row, k), in the renderer's half order (k from the outer edge).
func half_cell_loose(side: int, row: int, k: int) -> bool:
	var col: int = k if side == 0 else total_cols() - 1 - k
	var i: int = cell_idx(row, col)
	return cell_alive(i) and is_loose(i)

func is_hitbomb(i: int) -> bool:
	return C4_HITBOMBS and _has_flag(i, FLAG_HITBOMB)

func accepts_direct_aim(i: int) -> bool:
	# Keep the cursor on a melee-only emblem so a blocked shot cannot hit its neighbour.
	# [TEST-SOCKET] owner 21:15: a green socket needs the gun first, so it takes a direct aim like any box.
	return socket_test or not is_weak(i)

func requires_gun(i: int) -> bool:
	return is_gun(i) and not is_special(i)

## [C4-HITBOMB] True when cell `i` is a live box matching `btype` (default HITBOMB_TYPE_MELEE = orange/melee).
func _matches_bomb_type(i: int, btype: int, ignore_alive: bool = false) -> bool:
	if not ignore_alive and not cell_alive(i):
		return false
	if btype == HITBOMB_TYPE_MELEE:
		return not is_gun(i) and not is_weak(i)
	return false

## [C4-HITBOMB] True when cell `i` is a LIVE non-matching tile (e.g. gun, special, weak box).
## Empty/already-broken cells have no tile and do not block a diagonal step.
func _is_non_matching_tile(i: int, btype: int, ignore_alive: bool = false) -> bool:
	if not ignore_alive and not cell_alive(i):
		return false
	return not _matches_bomb_type(i, btype, ignore_alive)

## [C4-HITBOMB] Same-board matching neighbors of cell `origin`, including diagonals unless 2 live
## non-matching tiles block the diagonal corner.
func hitbomb_neighbors(origin: int, btype: int = HITBOMB_TYPE_MELEE, ignore_alive: bool = false) -> PackedInt32Array:
	var out := PackedInt32Array()
	var cols: int = total_cols()
	var r: int = cell_row(origin)
	var c: int = cell_col(origin)
	var left_half: bool = c < n_half_cols
	for dr in [-1, 0, 1]:
		var nr: int = r + dr
		if nr < 0 or nr >= n_rows:
			continue
		for dc in [-1, 0, 1]:
			if dr == 0 and dc == 0:
				continue
			var nc: int = c + dc
			if nc < 0 or nc >= cols or (nc < n_half_cols) != left_half:
				continue
			if dr != 0 and dc != 0:
				var corner_a: int = cell_idx(nr, c)
				var corner_b: int = cell_idx(r, nc)
				if _is_non_matching_tile(corner_a, btype, ignore_alive) and _is_non_matching_tile(corner_b, btype, ignore_alive):
					continue
			var v: int = cell_idx(nr, nc)
			if _matches_bomb_type(v, btype, ignore_alive):
				out.append(v)
	return out

## [C4-HITBOMB] Remaining duration (seconds) of the active domino chain from the current frontier.
## Simulates wave expansion without mutating cell_hp so the host stays in damage-taken-small for the full effect.
func hitbomb_chain_duration() -> float:
	if bomb_frontier.is_empty():
		return 0.0
	var visited: Dictionary = {}
	var frontier: Array[int] = []
	for u in bomb_frontier:
		var ui: int = int(u)
		visited[ui] = true
		frontier.append(ui)
	var waves: int = 0
	while not frontier.is_empty():
		var next_f: Array[int] = []
		for u in frontier:
			for v in hitbomb_neighbors(u, bomb_match_type):
				if not visited.has(v):
					visited[v] = true
					next_f.append(v)
		if next_f.is_empty():
			break
		waves += 1
		frontier = next_f
	if waves <= 0:
		return maxf(bomb_timer, 0.05)
	return maxf(bomb_timer, 0.0) + float(waves - 1) * HITBOMB_WAVE_INTERVAL + 0.05

## [C4-HITBOMB] Advance active domino chain waves on `health` (called from SectionedHealth.tick).
## Returns the newly broken cells in this tick (empty when idle or waiting on the wave timer).
static func tick_hitbombs(health: Object, delta: float) -> PackedInt32Array:
	var broken := PackedInt32Array()
	if not (CONNECT_FOUR_PROTOTYPE and C4_HITBOMBS) or health == null:
		return broken
	var g = health.c4_grid
	if g == null or g.bomb_frontier.is_empty():
		return broken
	var host: Node = health._combat_host
	if is_instance_valid(host):
		if host.get("_dead") == true:
			g.bomb_frontier.clear()
			g.bomb_timer = 0.0
			return broken
		if host.is_inside_tree() and not host.is_multiplayer_authority():
			return broken
	g.bomb_timer -= delta
	while g.bomb_timer <= 0.0 and not g.bomb_frontier.is_empty():
		var next_wave: Array[int] = []
		var seen: Dictionary = {}
		for u in g.bomb_frontier:
			for v in g.hitbomb_neighbors(int(u), g.bomb_match_type):
				if not seen.has(v):
					seen[v] = true
					next_wave.append(v)
		if next_wave.is_empty():
			g.bomb_frontier.clear()
			g.bomb_timer = 0.0
			break
		g.hit_serial += 1
		g.bomb_serial = g.hit_serial
		g.bomb_step += 1
		var wave_arr := PackedInt32Array()
		for v in next_wave:
			g.cell_hp[v] = 0.0
			wave_arr.append(v)
			broken.append(v)
		# [C4-EMPTY-ROWS] clear the outer shield on any row emptied by the domino wave.
		for side in 2:
			for row in g.n_rows:
				if not g.row_has_cells(side, row) and g.row_shielded(side, row):
					g.break_piece(side, row)
		g.revision += 1
		_commit(health, g)
		g.hitbomb_wave.emit(wave_arr, g.bomb_step)
		g.bomb_frontier = wave_arr
		g.bomb_timer += HITBOMB_WAVE_INTERVAL
		var has_next_wave := false
		if health.generic_health > EPS:
			for u in wave_arr:
				if not g.hitbomb_neighbors(int(u), g.bomb_match_type).is_empty():
					has_next_wave = true
					break
		if not has_next_wave:
			g.bomb_frontier.clear()
			g.bomb_timer = 0.0
			break
	return broken

func cell_alive(i: int) -> bool:
	return i >= 0 and i < cell_hp.size() and cell_hp[i] > EPS   # [C4-ROWS-SIZED] bounds: dead

func total() -> float:
	var s: float = 0.0
	for v in cell_hp:
		s += v
	return s

## side 0 = left half (cols 0..n_half_cols-1), 1 = right half (cols n_half_cols..2*n_half_cols-1).
## Side directions use combat codes (left 0, centre 1, right 2). Only a completely
## depleted health half hands the hit across the body to the surviving inner edge.
func live_direction(direction: int) -> int:
	if direction == 0 or direction == 2:
		var side := direction >> 1
		if side_total(side) <= EPS and side_total(1 - side) > EPS:
			return 2 - direction
	return direction

## The only flank offering a melee target from this swing's entry edge, and
## its nearest reachable row. A blocked front cell still protects cells behind it.
func sole_melee_target(swing: int, aim_row: int) -> Vector2i:
	var pick := Vector2i(-1, -1)
	var best := n_rows + 1
	var aim := clampi(aim_row, 0, n_rows - 1) if aim_row >= 0 else n_rows - 1
	for side in 2:
		var inner := swing == 0 or swipe_edge_inner(side, swing)
		for row in n_rows:
			if inner_up(side, row) if inner else row_shielded(side, row):
				continue
			for offset in n_half_cols:
				var col := offset if ((side == 0) != inner) else n_half_cols - 1 - offset
				var cell := cell_idx(row, side * n_half_cols + col)
				if not cell_alive(cell):
					continue
				if not requires_gun(cell):
					if pick.x >= 0 and pick.x != side:
						return Vector2i(-1, -1)
					var distance := absi(row - aim)
					if distance < best:
						pick = Vector2i(side, row)
						best = distance
				break
	return pick

func side_total(side: int) -> float:
	if single_board and side != 0:
		return 0.0
	var s: float = 0.0
	var c0: int = 0 if side == 0 else n_half_cols
	for row in n_rows:
		for c in n_half_cols:
			s += cell_hp[cell_idx(row, c0 + c)]
	return s

# API: used by enemy_cone_blast.gd (BLAST_C4_ROWS); keep the name and meaning.
func _row_cap(side: int) -> float:
	var m: int = shield_max_l if side == 0 else shield_max_r
	return float(m) / float(maxi(n_rows, 1))

func row_shield(side: int, row: int) -> float:
	var a: PackedFloat32Array = shield_l if side == 0 else shield_r
	return a[row] if row >= 0 and row < a.size() else 0.0   # [C4-ROWS-SIZED] bounds: no piece

# API: used by enemy_cone_blast.gd (BLAST_C4_ROWS); keep the name and meaning.
func row_shielded(side: int, row: int) -> bool:
	return row_shield(side, row) > EPS

## [C4-SWIPE-CROSSOVER] nothing on this half's row for a swipe to meet: no live box of any type and no shield piece of
## its own. The inner rail runs the whole bar while the half has health, so it is not a piece OF an emptied row (it
## would otherwise keep every cleared row "occupied" while the rest of the bar lives).
func row_truly_empty(side: int, row: int) -> bool:
	return not row_has_cells(side, row) and not row_shielded(side, row)

## [C4-SWIPE-CROSSOVER] nothing left on the whole half (no box, no shield piece, no rail): a spin swipe crosses over.
func side_truly_empty(side: int) -> bool:
	return side_total(side) <= EPS and shield_total(side) <= EPS and not inner_rails[side]

## [C4-ROW-SHIELDS] anything left on this half's row: its shield piece or a live cell.
func row_has_any(side: int, row: int) -> bool:
	if single_board and side != 0: return false
	if row_shielded(side, row) or inner_up(side, row):
		return true
	var c0: int = 0 if side == 0 else n_half_cols
	for c in n_half_cols:
		if cell_alive(cell_idx(row, c0 + c)):
			return true
	return false

# API: used by enemy_cone_blast.gd (BLAST_C4_ROWS); keep the name and meaning.
func row_has_cells(side: int, row: int) -> bool:
	if row < 0 or row >= n_rows or cell_hp.size() != total_cells():
		return false   # [C4-ROWS-SIZED] bounds: no cells
	var c0: int = 0 if side == 0 or single_board else n_half_cols
	for c in n_half_cols:
		if cell_alive(cell_idx(row, c0 + c)):
			return true
	return false

func top_shielded_row(side: int) -> int:
	for row in n_rows:
		if row_shielded(side, row):
			return row
	return -1

## Follow adjacent links in both directions to find the whole outer shield piece.
func piece_rows(side: int, row: int) -> Array:
	var first := row
	var last := row
	while shield_links[side].has(first - 1):
		first -= 1
	while shield_links[side].has(last):
		last += 1
	return range(first, last + 1)

func set_shield_chain(side: int, start: int, end: int) -> void:
	var first := mini(start, end)
	var last := maxi(start, end)
	if side < 0 or side > 1 or first < 0 or last >= n_rows:
		return
	var links: Array = shield_links[side]
	links.erase(first - 1)
	links.erase(last)
	for row in range(first, last):
		if not links.has(row):
			links.append(row)
	revision += 1

## A blast reinforces adjoining live rows. Compare outer shield first, then remaining box health.
func restore_weakest_shield_pair(side: int) -> bool:
	var cap := _row_cap(side)
	if cap <= EPS:
		return false
	var strength: Array[Vector2] = []
	for row in n_rows:
		var hp := 0.0
		for col in n_half_cols:
			hp += cell_hp[cell_idx(row, col if single_board else side * n_half_cols + col)]
		strength.append(Vector2(row_shield(side, row), hp) if row_has_cells(side, row) else Vector2.INF)

	# Shuffle before comparing so equally weak pairs have equal standing on either flank.
	var order := range(n_rows)
	order.shuffle()
	var first := -1
	var second := -1
	var single := -1
	for row: int in order:
		if not strength[row].is_finite():
			continue
		if single < 0 or strength[row] < strength[single]:
			single = row
		var next := row + 1
		if next >= n_rows or not strength[next].is_finite():
			continue
		var weak := row if strength[row] <= strength[next] else next
		var neighbour := next if weak == row else row
		if first < 0 or strength[weak] < strength[first] or (strength[weak] == strength[first] and strength[neighbour] < strength[second]):
			first = weak
			second = neighbour
	if first < 0:
		if single < 0:
			return false
		first = single
		second = single
	var shields := shield_l if side == 0 else shield_r
	shields[first] = cap
	shields[second] = cap
	if side == 0: shield_l = shields
	else: shield_r = shields
	set_shield_chain(side, first, second)
	shield_dents[side] = 0   # [SHIELD-SHOT-HP] a reinforced shield starts whole
	return true

func load_shield_links(d: Dictionary) -> void:
	shield_links = [[], []]
	var saved = d.get("shield_links", [])
	if not saved is Array or saved.size() != 2:
		return
	for side in 2:
		if saved[side] is Array:
			for value in saved[side]:
				var row := int(value)
				if row >= 0 and row + 1 < n_rows and not shield_links[side].has(row):
					shield_links[side].append(row)

## Nearest row to `row` on `side` that still has anything (shield or live cell); -1 when empty.
func nearest_live_row(side: int, row: int) -> int:
	if row < 0 or row >= n_rows:
		return -1
	if row_has_any(side, row):
		return row
	for d in range(1, n_rows):
		for cand in [row - d, row + d]:
			if cand >= 0 and cand < n_rows and row_has_any(side, cand):
				return cand
	return -1

## Nearest row to `row` that still has anything on either board; -1 when empty.
func nearest_center_row(row: int) -> int:
	if row < 0 or row >= n_rows:
		return -1
	if row_has_any(0, row) or row_has_any(1, row):
		return row
	for d in range(1, n_rows):
		for cand in [row - d, row + d]:
			if cand >= 0 and cand < n_rows and (row_has_any(0, cand) or row_has_any(1, cand)):
				return cand
	return -1

func target_row_of(side: int, aim_row: int, melee: bool, inner: bool = false) -> int:
	if aim_row >= 0 and aim_row < n_rows:
		if row_has_any(side, aim_row):
			return aim_row
		if MELEE_BODY_ROW_AIM and melee:
			return nearest_live_row(side, aim_row)
	for k in n_rows:
		# [TEST-DUALBAR] linear: the targeted END decides (outer = top down, inner = bottom up), not gun / melee
		var bottom_up: bool = inner if linear_bar else melee
		var row: int = n_rows - 1 - k if bottom_up else k
		if row_has_any(side, row):
			return row
	return -1

## [C4-SHARED-ROW] the centre row: aimed (if it has anything on either side), else the first row with anything
## on either side (melee bottom-up, gun top-down). -1 = the grid is empty.
func shares_center_row(row: int) -> bool:
	return row >= 0 and row < n_rows and (single_board or row >= n_rows - 2)

func center_row_of(aim_row: int, melee: bool) -> int:
	if MELEE_BODY_ROW_AIM and melee:
		if aim_row >= 0 and aim_row < n_rows:
			return nearest_center_row(aim_row)
		for k in n_rows:
			var row: int = n_rows - 1 - k
			if row_has_any(0, row) or row_has_any(1, row):
				return row
		return -1
	# [C4-CENTRE-EMPTY] owner 05:38: an AIMED centre gun shot is that row on both sides, never a fallback row (an empty
	# side, or an empty row, takes nothing and blocks nothing).
	if shares_center_row(aim_row) and (not melee or row_has_any(0, aim_row) or row_has_any(1, aim_row)):
		return aim_row
	for k in n_rows:
		var row: int = n_rows - 1 - k if melee else k
		if shares_center_row(row) and (row_has_any(0, row) or row_has_any(1, row)):
			return row
	return -1

## Per side on `row`: [side, -1] = its shield piece breaks, [side, cell] = that outermost live box goes; a side
## with nothing on the row is left out. Pure (pair_hit and peek_gun_target both read it).
func pair_targets(row: int, inner: bool = false, any_row: bool = false) -> Array:
	var out: Array = []
	if row < 0 or row >= n_rows or (not any_row and not shares_center_row(row)):
		return out
	for side in (1 if single_board else 2):
		# [C4-SUB-SIDE] inner (every lunge): the row's INNER piece, else its innermost live box
		if inner_up(side, row) if inner else row_shielded(side, row):
			out.append([side, -1])
		else:
			var c: Array = row_cells(side, row, false, inner)
			if not c.is_empty():
				out.append([side, int(c[0])])
	return out

## A blocked centre shot can still break the companion shield or gun chain. Its earned
## reactions wait for the rope. The return value reports a shield break.
static func block_shields(health: Object, aim_row: int, inner: bool) -> bool:
	var g = grid_for(health)
	if g == null:
		return false
	var row: int = g.center_row_of(aim_row, false)
	var broke: bool = false
	var chain_hit := false
	var host: Node = health._combat_host
	g._mixed_block = host.get_node_or_null(^"GunBlock") if is_instance_valid(host) else null
	for p in g.pair_targets(row, inner):
		if int(p[1]) < 0:
			if inner:
				g.block_broken_shields |= 1 << int(p[0])
				g.break_inner(int(p[0]), row)
			elif not GREEN_SHIELDS:   # [GREEN-SHIELDS] a blocked shot never breaks an outer shield
				g.block_broken_shields |= 1 << int(p[0])
				g.break_piece(int(p[0]), row)
			broke = true
		elif g.requires_gun(int(p[1])) and not g.is_gun_hit(int(p[1])):
			g._kill_all([int(p[1])])
			chain_hit = true
	if broke: g.block_break_serial += 1
	if broke or chain_hit:
		g.hit_serial += 1
		g.last_hit_melee = false
		_commit(health, g)
	g._mixed_block = null
	return broke

## A swipe's boxes on its row: the outermost `count` live ones (a line: all live cells in that row). Pure.
func swipe_cells(side: int, row: int, line: bool, count: int, inner: bool = false) -> Array:
	var c: Array = row_cells(side, row, true, inner)
	return c if line else c.slice(0, mini(count, c.size()))

## [C4-BLOCK-ROW] stamp the row a blocked gun shot in `side` (resolve direction 0 / 1 / 2) targeted, through the same
## pickers peek_gun_target and the hit use.
## [C4-BLOCK-DEBUG] prints every stamp (side, row, sides, targets) when on.
const C4_DEBUG_BLOCK: bool = false

func is_block_row(side: int, row: int) -> bool:
	if side < 0 or side > 1 or row < 0 or row >= n_rows:
		return false
	var br: PackedByteArray = block_row_flags[side]
	return row < br.size() and br[row] != 0

func block_cell_bits(side: int, row: int, k: int) -> int:
	if side < 0 or side > 1 or row < 0 or row >= n_rows or k < 0 or k >= n_half_cols:
		return 0
	var bc: PackedByteArray = block_cell_flags[side]
	var pos: int = row * n_half_cols + k
	return int(bc[pos]) if pos < bc.size() else 0

func _half_pos(i: int) -> int:
	var row: int = cell_row(i)
	var col: int = cell_col(i)
	var k: int = col if col < n_half_cols else (total_cols() - 1 - col)
	return row * n_half_cols + k

func stamp_block(side: int, aim_row: int, inner: bool = false, picked: int = -1) -> void:
	_size_arrays()
	block_broken_shields = 0
	var routed := live_direction(side)
	if not single_board or aim_row < 0:
		inner = inner or routed != side
	side = routed
	block_group_sides = 0
	block_group = -1
	for s in 2:
		var rows: PackedByteArray = block_row_flags[s]
		var marks: PackedByteArray = block_cell_flags[s]
		rows.fill(0)
		marks.fill(0)
		block_row_flags[s] = rows
		block_cell_flags[s] = marks
	var tcells: Array = [-1, -1]   # per half, the target cell (idx)
	block_target_cell = PackedInt32Array([-1, -1])
	block_target_inner = inner
	if side == 0 or side == 2:
		var s01: int = 0 if side == 0 else 1
		block_row = target_row_of(s01, aim_row, false, inner)
		block_sides = 1 << s01
		var c: Array = [picked] if picked >= 0 else damage_cells(s01, block_row, false, false, inner)   # [C4-SUB-SIDE] the shot's own end
		if not c.is_empty():
			var ci: int = int(c[0])
			var bc: PackedByteArray = block_cell_flags[s01]
			var hp: int = _half_pos(ci)
			if hp >= 0 and hp < bc.size():
				bc[hp] = int(bc[hp]) | BLOCK_CELL_TARGET
				block_cell_flags[s01] = bc
			tcells[s01] = ci
			# [BLOCK-ROPE-TARGET] a directly aimed box, or the row's own box when no shield / inner piece stands in front of it
			if picked >= 0 or not (inner_up(s01, block_row) if inner else row_shielded(s01, block_row)):
				block_target_cell[s01] = ci
	else:
		block_row = center_row_of(aim_row, false)
		block_sides = 1 if single_board else 3
		for p in pair_targets(block_row, inner):   # [C4-SUB-SIDE] owner 19:44: a centre shot honours inner too
			if int(p[1]) >= 0:
				var ps: int = int(p[0])
				var ci: int = int(p[1])
				var bc: PackedByteArray = block_cell_flags[ps]
				var hp: int = _half_pos(ci)
				if hp >= 0 and hp < bc.size():
					bc[hp] = int(bc[hp]) | BLOCK_CELL_TARGET
					block_cell_flags[ps] = bc
				tcells[ps] = ci
				block_target_cell[ps] = ci   # [BLOCK-ROPE-TARGET] pair_targets already names a standing piece as -1
	var cells: int = total_cells()
	for s in 2:
		var br: PackedByteArray = block_row_flags[s]
		var bc: PackedByteArray = block_cell_flags[s]
		if block_row >= 0 and block_row < br.size() and (block_sides >> s) & 1 == 1:
			br[block_row] = 1
		var tc: int = int(tcells[s])
		if tc < 0 or not is_gun(tc) or gun_group.size() != cells:
			block_row_flags[s] = br
			continue
		var members: Array = []
		for j in cells:
			if gun_group[j] == gun_group[tc] and cell_alive(j):
				members.append(j)
		if members.size() < 2:
			block_row_flags[s] = br
			continue
		block_group_sides |= 1 << s
		block_group = gun_group[tc]
		for j in members:
			var ji: int = int(j)
			var jr: int = cell_row(ji)
			if jr >= 0 and jr < br.size():
				br[jr] = 1
			if ji != tc:
				var hp: int = _half_pos(ji)
				if hp >= 0 and hp < bc.size():
					bc[hp] = int(bc[hp]) | BLOCK_CELL_GROUP
		block_row_flags[s] = br
		block_cell_flags[s] = bc
	if C4_DEBUG_BLOCK:
		print("[C4-BLOCK] stamp side=%d aim=%d -> row=%d sides=%d group=%d" % [side, aim_row, block_row, block_sides, block_group])
	block_revision += 1
	revision += 1

## [C4-STUN-SLASH] the boxes a slash mask takes (stun_slash's choice, pure): bit 1 the leftmost live global
## column, bit 2 the rightmost, bit 4 the topmost row with boxes, bit 8 none (pieces only).
func slash_cells(mask: int) -> Array:
	var out: Array = []
	for m in [[1, true], [2, false]]:
		if mask & int(m[0]) != 0:
			var col: int = edge_column(bool(m[1]))
			if col >= 0:
				for row in n_rows:
					var ci: int = cell_idx(row, col)
					if cell_alive(ci) and not out.has(ci):
						out.append(ci)
	if mask & 4 != 0:
		var row: int = top_live_row()
		if row >= 0:
			for col in total_cols():
				var ci: int = cell_idx(row, col)
				if cell_alive(ci) and not out.has(ci):
					out.append(ci)
	return out

## The legacy orange and green verdicts mean gun-blocking and gun-breakable respectively.
## A green stun tile has the blocking verdict while retaining its weak-box identity.
func peek_gun_target(side: int, ctx: Dictionary) -> StringName:
	var aim: int = int(ctx.get("c4_aim_row", -1))
	shield_peek = Vector2i(-1, -1)
	if bool(ctx.get("charge_stunned", false)):
		var mask: int = 1 if side == 0 else (2 if side == 2 else 4)
		var line: Array = slash_cells(mask)
		for i in line:
			if _cell_kind(int(i)) == &"orange":
				return &"orange"
		if not line.is_empty():
			return &"green"
		var sh: bool = shield_total(0) > EPS if side == 0 else (shield_total(1) > EPS if side == 2 else top_row_shielded())
		return &"shield" if sh else &"none"
	var cells: Array = []
	var routed := live_direction(side)
	var inner: bool = routed != side or C4_SUB_SIDE and bool(ctx.get("c4_sub_inner", false))   # [C4-SUB-SIDE] the strafe's end (centre too)
	if single_board and aim >= 0 and ctx.has("c4_sub_inner"):
		inner = bool(ctx.c4_sub_inner)
	side = routed
	if side == 0 or side == 2:
		var s01: int = 0 if side == 0 else 1
		var row: int = target_row_of(s01, aim, false, inner)   # = resolve_attack's side branch, gun rule
		if row >= 0 and (inner_up(s01, row) if inner else row_shielded(s01, row)):
			if not inner:
				shield_peek = Vector2i(s01, row)   # [SHIELD-SHOT-HP]
			return &"shield"
		if arm_sealed(s01):
			shield_peek = Vector2i(s01, top_shielded_row(s01))   # [SHIELD-SHOT-HP]
			return &"shield"   # [SHIELD-SLEEVE] the sealed arm's inner end answers with its shield too
		cells = damage_cells(s01, row, false, false, inner)
	else:
		# The first blocking cell determines the rope response. The companion shield
		# or gun chain can still break when that contact resolves.
		var kinds: Array = []
		var crow: int = center_row_of(aim, false)
		var shield_at := Vector2i(-1, -1)
		for p in pair_targets(crow, inner):   # [C4-SUB-SIDE] owner 19:44: inner = both inner ends
			kinds.append(&"shield" if int(p[1]) < 0 else _cell_kind(int(p[1])))
			if int(p[1]) < 0 and shield_at.x < 0 and not inner:
				shield_at = Vector2i(int(p[0]), crow)
		for k in [&"orange", &"green", &"shield"]:
			if kinds.has(k):
				if k == &"shield":
					shield_peek = shield_at   # [SHIELD-SHOT-HP]
				return k
		return &"none"
	if cells.is_empty():
		return &"none"
	return _cell_kind(int(cells[0]))

## [C4-GUN-BOXES] a gun hit's view of one box: a spent gun segment is shot-blocked like an orange box (&"orange"); an
## unspent one is never blocked, like a green box (&"green"); so will_block_body needs no change.
## A gun hit's view of one box: &"orange" = the gun is shot-blocked and takes nothing, &"green" = not blocked.
## Owner (baseline 49ad04a7): STANDARD (dark purple) boxes take BOTH gun and melee, so they are &"green" and the gun
## removes them; specials and a spent gun-only box are &"orange". [C4-HITBOMB-GUN] owner 2026-12-03: the purple bomb box
## is gun-targetable again (&"green"): a gun hit breaks it and starts its domino exactly as melee does. [C4-GREEN-CHARGED] owner 2026-12-01: a
## green charge-stun (FLAG_WEAK) box is &"green" too (the gun is not blocked) but takes nothing from it (_kill).
## [TEST-DUALBAR] owner 20:34: on a linear bar a green box shot-blocks the gun as well (&"orange"); the boards keep
## [C4-GREEN-CHARGED]'s unblocked green.
func _cell_kind(i: int) -> StringName:
	if socketed(i):
		return &"orange" if _has_flag(i, FLAG_LOOSE) else &"green"   # [TEST-SOCKET] empty: the gun seats it; loose: blocked
	return &"orange" if is_special(i) or is_gun_hit(i) or (linear_bar and is_weak(i)) else &"green"

## [C4-STUN-SLASH] the outermost global column with any live box: from the left edge (0 up) or the right (cols-1 down).
func edge_column(from_left: bool) -> int:
	var cols: int = total_cols()
	for k in cols:
		var col: int = k if from_left else cols - 1 - k
		for row in n_rows:
			if cell_alive(cell_idx(row, col)):
				return col
	return -1

func break_piece(side: int, row: int) -> void:
	if row < 0 or row >= n_rows or not row_shielded(side, row):
		return
	# [SHIELD-HIT-LOG] owner 2026-12-08 (shields breaking in 1 or 2 shots): every outer-shield break names its caller
	var st: Array = get_stack()
	print("[SHIELD-BREAK] side=%d after %d/%d shot hits, via %s" % [side, shield_dents[side], SHIELD_SHOT_HP, (st[1].function if st.size() > 1 else "?")])
	var a: PackedFloat32Array = shield_l if side == 0 else shield_r
	for r in piece_rows(side, row):
		a[r] = 0.0
	if side == 0: shield_l = a
	else: shield_r = a
	revision += 1
	shield_dents[side] = 0   # [SHIELD-SHOT-HP] a new piece starts whole
	shield_piece_broken.emit(side, row)

## [SHIELD-SHOT-HP 2026-12-08] owner: an outer shield takes SHIELD_SHOT_HP shot blocks: each costs it one and the last
## breaks it; a fully charged shot costs SHIELD_SHOT_CHARGED_DENTS, but never breaks a whole shield. `side`/`row` = the piece the gun hit met (shield_peek), `world_point`
## = the impact (for the bars' cracks and combat's rivet). Returns the blocks it has left (0 = it broke, -1 = no piece).
static func shot_dent(health: Object, side: int, row: int, charged: bool, world_point: Vector3) -> int:
	var g = grid_for(health)
	if g == null or side < 0 or side > 1 or row < 0 or not g.row_shielded(side, row):
		return -1
	var was: int = g.shield_dents[side]
	# [KEEPSAKE 2026-12-09] whatever holds the shield slot may refuse the dent (features/keepsake: the open umbrella):
	# the shot is still blocked as usual, the shield just takes nothing from it
	var refuse: Variant = g.get_meta(&"dent_refuse", null)
	if refuse is Callable and (refuse as Callable).is_valid() and (refuse as Callable).call(side) == true:
		return maxi(0, SHIELD_SHOT_HP - was)
	g.shield_dents[side] = was + (SHIELD_SHOT_CHARGED_DENTS if charged else 1)
	if was == 0:   # a whole shield always survives its first gun hit, charged or not (owner: "they're supposed to take multiple hits")
		g.shield_dents[side] = mini(g.shield_dents[side], SHIELD_SHOT_HP - 1)
	var left: int = maxi(0, SHIELD_SHOT_HP - g.shield_dents[side])
	var st: Array = get_stack()   # [SHIELD-HIT-LOG] one line per shot hit on a shield, with the path that dealt it
	print("[SHIELD-HIT] side=%d hit %d/%d charged=%s via %s" % [side, g.shield_dents[side], SHIELD_SHOT_HP, charged, (st[2].function if st.size() > 2 else "?")])
	g.revision += 1
	g.shield_dented.emit(side, row, left, world_point)
	if left == 0:
		g.hit_serial += 1
		g.break_piece(side, row)
		_commit(health, g)
	return left

func shield_total(side: int) -> float:
	var a: PackedFloat32Array = shield_l if side == 0 else shield_r
	var s: float = 0.0
	for v in a:
		s += v
	return s

func top_live_row() -> int:
	var cols: int = total_cols()
	for row in n_rows:
		for c in cols:
			if cell_alive(cell_idx(row, c)):
				return row
	return -1

func top_row_shielded() -> bool:
	var row: int = top_live_row()
	return row >= 0 and (row_shielded(0, row) or row_shielded(1, row))

func break_top_row() -> void:
	break_row(top_live_row())

## [C4-GUN-PEEK] every box choice below is a PURE picker (cell indices, no change); the take_* calls kill what
## it picks, and peek_gun_target reads the same pickers, so a peek can never disagree with the hit.
## Side boxes: the first live box in the side sweep (outer column top to bottom, then inward, then
## the far half, skipping cells its row's shield still covers, own half included). A line takes that whole column.
func side_cells(side: int, line: bool) -> Array:
	var out: Array = []
	var cols: int = total_cols()
	for step in cols:
		var col: int = step if side == 0 else cols - 1 - step
		var col_side: int = 0 if col < n_half_cols else 1
		for row in n_rows:
			var i: int = cell_idx(row, col)
			if not cell_alive(i) or row_shielded(col_side, row):
				continue
			out.append(i)
			if not line:
				break
		if not out.is_empty():
			break
	return out

## Centre boxes: the top live row, middle out; a line takes the whole row. A shielded row is the
## shield's (resolve_attack breaks it instead), so nothing is taken from it here.
func center_cells(line: bool) -> Array:
	var row: int = top_live_row()
	if row < 0 or row_shielded(0, row) or row_shielded(1, row):
		return []
	return _ordered_live(row, center_order(), line)

## [C4-ROW-AIM] boxes from one aimed row. side 0/1: the outer live cell of that half (a line clears the
## half's cells); side -1 (centre): middle out (a line clears all cells). Empty when the row has nothing
## there (the caller falls back to the un-aimed rules).
func row_cells(side: int, row: int, line: bool, inner: bool = false) -> Array:
	if row < 0 or row >= n_rows or (single_board and side == 1):
		return []
	var order: Array = []
	if side < 0:
		# [C4-SUB-SIDE] an inner centre hit (a charged lunge) is gated by the row's INNER pieces, not the outer ones
		if (inner_up(0, row) or inner_up(1, row)) if inner else (row_shielded(0, row) or row_shielded(1, row)):
			return []
		order = center_order()
	elif inner_up(side, row) if inner else row_shielded(side, row):
		return []   # [C4-ROW-SHIELDS] a row takes boxes only once its own piece (this end's) is broken
	else:
		var cols: int = total_cols()
		for k in n_half_cols:
			# outer: the half's outermost column first; [C4-SUB-SIDE] inner: its innermost first, working outward
			var kk: int = n_half_cols - 1 - k if inner else k
			order.append(kk if side == 0 else cols - 1 - kk)
	return _ordered_live(row, order, line)

func _ordered_live(row: int, order: Array, line: bool) -> Array:
	var out: Array = []
	for col in order:
		var i: int = cell_idx(row, int(col))
		if cell_alive(i):
			out.append(i)
			if not line:
				break
	return out

## The boxes a health hit takes (apply_damage's choice): the aimed row, then (un-aimed melee) the lowest
## live row, then the side sweep / centre row. side 0/1, -1 = centre.
func damage_cells(side: int, aim_row: int, line: bool, melee: bool, inner: bool = false) -> Array:
	var c: Array = []
	if aim_row >= 0:
		c = row_cells(side, aim_row, line, inner)
	if c.is_empty() and linear_bar and side >= 0:
		# [TEST-DUALBAR] linear: the next live box from the targeted end (outer = top down, inner = bottom up)
		for k in n_rows:
			c = row_cells(side, (n_rows - 1 - k) if inner else k, line, inner)
			if not c.is_empty():
				return c
	if c.is_empty() and melee and C4_ROW_AIM:
		# [C4-MELEE-BOTTOM-UP] owner 01:57: an un-aimed melee hit works from the BOTTOM: the lowest row
		# with a live cell on the hit side (centre: the lowest unshielded row with any live cell).
		c = row_cells(side, lowest_live_row(side, inner), line, inner)
	if c.is_empty() and not inner:
		c = side_cells(side, line) if side >= 0 else center_cells(line)
	elif c.is_empty():
		# [C4-SUB-SIDE] un-aimed inner: the centre takes the top live row (a charged lunge), a side its first row top-down
		if side < 0:
			c = row_cells(-1, top_live_row(), line, true)
		else:
			for row in n_rows:
				c = row_cells(side, row, line, true)
				if not c.is_empty():
					break
	return c

func _kill_all(cells: Array, pierce_gun: bool = false) -> int:
	var broke_any: bool = false
	var touched_gun: bool = false
	for i in cells:
		var ci: int = int(i)
		if not cell_alive(ci):
			continue
		if not gun_source and requires_gun(ci):
			touched_gun = true
		else:
			broke_any = true
	if not pierce_gun and not cells.is_empty() and not gun_source and not _slash and requires_gun(int(cells[0])):
		melee_gun_touch = true   # [C4-GUN-BOXES] melee's first target is a gun box: nothing breaks, the host shells up
	elif pierce_gun and touched_gun and not broke_any and not gun_source and not _slash:
		contacted_gun_chain = true
	for i in cells:
		if not pierce_gun and not gun_source and cell_alive(int(i)) and requires_gun(int(i)):
			contacted_gun_chain = true
		_kill(int(i))
	revision += 1
	return cells.size()

func take_side_boxes(side: int, line: bool) -> int:
	return _kill_all(side_cells(side, line))

func take_center_boxes(line: bool) -> int:
	return _kill_all(center_cells(line))

func take_row_boxes(side: int, row: int, line: bool) -> int:
	return _kill_all(row_cells(side, row, line))

## Lowest unshielded row with a live cell on one half (side 0/1), or for the centre (side -1) the lowest row
## with any live cell whose shield pieces are both down. -1 when there is none.
func lowest_live_row(side: int, inner: bool = false) -> int:
	var cols: int = total_cols()
	for k in n_rows:
		var row: int = n_rows - 1 - k
		var gated: bool
		if inner:   # [C4-SUB-SIDE] the inner end is gated by the inner pieces
			gated = (inner_up(0, row) or inner_up(1, row)) if side < 0 else inner_up(side, row)
		else:
			gated = (row_shielded(0, row) or row_shielded(1, row)) if side < 0 else row_shielded(side, row)
		if gated:
			continue
		var c0: int = 0 if side <= 0 else n_half_cols
		var c1: int = cols if side < 0 else c0 + n_half_cols
		for col in range(c0, c1):
			if cell_alive(cell_idx(row, col)):
				return row
	return -1

func break_row(row: int) -> void:
	break_piece(0, row)
	break_piece(1, row)

## [SHIELD-SLEEVE 2026-12-08] owner: on the dual bar an arm whose outer shield is up is sealed: no hit takes or seats
## any of its boxes until that shield breaks (the bars draw it as a shield-green sleeve).
func arm_sealed(side: int) -> bool:
	return linear_bar and side >= 0 and side <= 1 and row_shielded(side, 0)

func cell_sealed(i: int) -> bool:
	return linear_bar and arm_sealed(0 if cell_col(i) < n_half_cols else 1)

## [GREEN-BOX-PARRY] a plain melee a live green box refused (seated or not): the attacker reads this to be parried
## (melee_shield_parry.gd). A full charge is never a refusal here, nor the gun, a slash or an outside loss.
func _note_green_refusal(i: int) -> void:
	if is_weak(i) and cell_hp[i] > EPS and not gun_source and not _outside_loss and not _slash and not charged_melee:
		melee_green_parry_serial = hit_serial
		melee_green_parry_side = 0 if cell_col(i) < n_half_cols else 1


## Every box that dies goes through here, so a weak box's break is counted exactly once.
func _kill(i: int) -> void:
	if not _outside_loss and cell_sealed(i):
		return   # [SHIELD-SLEEVE] the arm's shield takes it first
	var cells: int = total_cells()
	var slam := false
	if cell_hp[i] > EPS and socketed(i) and not _outside_loss:
		if gun_source:   # [TEST-SOCKET] the gun seats the box loosely; nothing breaks
			if not _has_flag(i, FLAG_LOOSE):
				_set_flag(i, FLAG_LOOSE)
				revision += 1
			return
		var lunge_breaks: bool = lunge_side >= 0 and not is_weak(i) and not requires_gun(i)   # [LUNGE-ONE-CHAIN] blue / purple
		if not _has_flag(i, FLAG_LOOSE) and not lunge_breaks:
			_note_green_refusal(i)
			return   # [TEST-SOCKET] melee on an empty socket does nothing
		if _socket_slam_serial == hit_serial and not _sweep:
			return   # [TEST-SOCKET] one slam per melee hit: this hit already slammed a box home
		slam = true
	# [C4-GREEN-CHARGED] owner 2026-12-01: a green charge-stun box breaks ONLY to a fully charged melee (not a slash / spin);
	# anything else meeting it takes nothing from it.
	if is_weak(i) and cell_hp[i] > EPS and not (charged_melee and not gun_source and not _slash):
		_note_green_refusal(i)
		return
	if gun_source and _cell_kind(i) != &"green":
		return
	if is_gun(i) and cell_hp[i] > EPS:
		# A melee strike on a blue special uses the usual group break signal.
		if (requires_gun(i) and (not gun_source or _slash)) or is_gun_hit(i):
			return
		_set_flag(i, FLAG_GUN_HIT)
		var gid: int = gun_group[i] if i < gun_group.size() else -1
		var count := 0
		for j in cells:
			if gun_group[j] == gid and gid >= 0 and cell_alive(j):
				_set_flag(j, FLAG_GUN_HIT)
				cell_hp[j] = 0.0
				if is_special(j):
					blue_boxes_broken += 1
				count += 1
		if slam:
			_socket_slam_serial = hit_serial
		if count > 1:
			gun_chain_origins[gid] = i
			gun_group_broken = true
		if count > 0:
			_emit_after_contact(gun_group_destroyed.emit.bind(gid))
		revision += 1
		return
	var was_alive: bool = cell_hp[i] > EPS
	if was_alive and is_weak(i):
		weak_broken += 1
		if not single_board:
			weak_broken_sides[0 if cell_col(i) < n_half_cols else 1] += 1   # [GREEN-SHIELD-REFORM]
	if slam:
		_socket_slam_serial = hit_serial
	cell_hp[i] = 0.0
	if was_alive and is_hitbomb(i):
		if bomb_frontier.is_empty():
			bomb_timer = HITBOMB_WAVE_INTERVAL
			bomb_step = 0
			bomb_match_type = hitbomb_type
		if not bomb_frontier.has(i):
			bomb_frontier.append(i)
		bomb_serial = hit_serial
		hitbomb_triggered = true

func _eat(i: int, rem: float) -> float:
	var take: float = minf(cell_hp[i], rem)
	if take >= cell_hp[i] - EPS:
		if is_gun(i):
			cell_hp[i] = 0.0   # [C4-GUN-BOXES] outside health loss is not a hit: no type rules
		else:
			_kill(i)
	else:
		cell_hp[i] -= take
	return rem - take

## Outside health loss (no side) follows the centre sweep, ignoring shields; outside healing
## refills in the reverse of that sweep.
func _remove_center_order(amount: float) -> void:
	var rem: float = amount
	var order: Array[int] = center_order()
	_outside_loss = true   # [TEST-SOCKET] the grid must follow the host's health here, whatever the socket rule says
	for row in n_rows:
		for col in order:
			if rem <= EPS:
				_outside_loss = false
				return
			rem = _eat(cell_idx(row, col), rem)
	_outside_loss = false

func _heal_reverse(amount: float) -> void:
	var rem: float = amount
	var order: Array[int] = center_order()
	var cols: int = order.size()
	for r in n_rows:
		var row: int = n_rows - 1 - r
		for k in cols:
			var i: int = cell_idx(row, order[cols - 1 - k])
			if rem <= EPS:
				return
			var add: float = minf(cell_max - cell_hp[i], rem)
			cell_hp[i] += add
			rem -= add

func _sync_health(gh: float, gmax: float) -> void:
	if absf(gmax - health_max) > EPS or cell_hp.size() != total_cells():
		configure(gmax, gh)
		return
	var diff: float = gh - synced_health
	if absf(diff) <= EPS:
		return
	if gh >= health_max - EPS:
		_fill_live()
		_fill_inner()   # [C4-SUB-SIDE] a full reset / respawn puts every inner piece back up
		roll_weak()   # a full reset / respawn re-rolls the weak rows
	elif gh <= EPS:
		cell_hp.fill(0.0)
	elif diff < 0.0:
		_remove_center_order(-diff)
	else:
		_heal_reverse(diff)
	synced_health = gh
	revision += 1

## Follows any change to the host's integer shield ticks: a loss comes off the TOP shielded rows,
## a gain (cubelets, blast +shield, regen) restores the lowest-numbered broken row first, top-down
## ([C4-ROW-SHIELDS] owner 02:29), only on rows that still have a live box on that side ([C4-EMPTY-ROWS]
## owner 03:13). A gain with no eligible row is DROPPED: sync writes the grid's ticks back to the host. Returns the ticks the host should hold (a part-broken row keeps its
## side's count rounded up, so "any shield left" reads the same as before).
func _sync_shields(l: int, r: int, ml: int, mr: int) -> Vector2i:
	if ml != shield_max_l or mr != shield_max_r or shield_l.size() != n_rows:
		shield_max_l = ml
		shield_max_r = mr
		shield_l.resize(n_rows)
		shield_r.resize(n_rows)
		_fill_side(0, l)
		_fill_side(1, r)
		synced_l = _ticks_of(0)   # [C4-EMPTY-ROWS] ticks an emptied row can't hold are dropped
		synced_r = _ticks_of(1)
		revision += 1
		return Vector2i(synced_l, synced_r)
	if l != synced_l:
		_shift_side(0, l, synced_l, ml)
	if r != synced_r:
		_shift_side(1, r, synced_r, mr)
	return Vector2i(synced_l, synced_r)

func _fill_side(side: int, ticks: int) -> void:
	shield_dents[side] = 0   # [SHIELD-SHOT-HP] a refilled shield starts whole
	var a: PackedFloat32Array = shield_l if side == 0 else shield_r
	a.fill(0.0)
	var cap: float = _row_cap(side)
	var rem: float = float(ticks)
	for k in n_rows:
		var row: int = n_rows - 1 - k
		if not row_has_cells(side, row):
			continue   # [C4-EMPTY-ROWS] an emptied row never holds a shield
		var add: float = minf(cap, rem)
		a[row] = add
		rem -= add
	if side == 0: shield_l = a
	else: shield_r = a

func clear_board_shields(health: Object) -> void:
	shield_l.fill(0.0)
	shield_r.fill(0.0)
	inner_rails.fill(false)
	_write_ticks(health)
	revision += 1

func restore_side_shields(side: int, health: Object) -> void:
	_fill_side(side, shield_max_l if side == 0 else shield_max_r)
	inner_rails[side] = not single_board and C4_SUB_SIDE and inner_enabled and side_total(side) > EPS
	_write_ticks(health)
	revision += 1

## [TESTBOT] Refill every broken box, spent gun segment, and outer/inner shield on this board
## while keeping its exact tile layout intact.
func heal_board(health: Object) -> void:
	gun_chain_origins.clear()
	_size_arrays()
	_fill_live()
	_clear_flag_all(FLAG_GUN_HIT)
	_fill_inner()
	bomb_frontier.clear()
	bomb_timer = 0.0
	bomb_step = 0
	weak_broken = 0
	weak_broken_sides = PackedInt32Array([0, 0])
	first_board_broken = false
	if health != null:
		var b: int = health._live_block()
		var ml: int = health.bracket_left_max[b] if b < health.bracket_left_max.size() else shield_max_l
		var mr: int = health.bracket_right_max[b] if b < health.bracket_right_max.size() else shield_max_r
		shield_max_l = ml
		shield_max_r = mr
		_fill_side(0, ml)
		_fill_side(1, mr)
		_write_ticks(health)
		health.split_left = side_total(0)
		health.split_right = side_total(1)
		health.generic_health = health.split_left + health.split_right
		synced_health = health.generic_health
		health.units = health.units_max
		health.vis_units = health.units_max
		health.health_hit_reduced = Vector2.ZERO
		health.shield_hit_reduced = Vector2.ZERO
		if health.has_method("_sync_bracket_hp"):
			health._sync_bracket_hp()
	else:
		_fill_side(0, shield_max_l)
		_fill_side(1, shield_max_r)
		synced_health = total()
	revision += 1

func _shift_side(side: int, now: int, before: int, maximum: int) -> void:
	var a: PackedFloat32Array = shield_l if side == 0 else shield_r
	var cap: float = _row_cap(side)
	if now <= 0:
		a.fill(0.0)
	elif now >= maximum:
		for row in n_rows:
			a[row] = cap if row_has_cells(side, row) else 0.0   # [C4-EMPTY-ROWS]
	elif now < before:
		var rem: float = float(before - now)
		for row in n_rows:
			if rem <= EPS:
				break
			var take: float = minf(a[row], rem)
			a[row] -= take
			rem -= take
			if take > 0.0 and a[row] <= EPS:
				for linked in piece_rows(side, row):
					rem -= a[linked]
					a[linked] = 0.0
	else:
		var rem: float = float(now - before)
		for row in n_rows:
			if rem <= EPS:
				break
			if not row_has_cells(side, row):
				continue   # [C4-EMPTY-ROWS] owner 03:13: a fully emptied row never gets a shield back
			var add: float = minf(cap - a[row], rem)
			a[row] += add
			rem -= add
	if side == 0:
		shield_l = a
		synced_l = _ticks_of(0)
	else:
		shield_r = a
		synced_r = _ticks_of(1)
	revision += 1

func _ticks_of(side: int) -> int:
	return ceili(shield_total(side) - 0.001)

# API: used by enemy_cone_blast.gd (BLAST_C4_ROWS); keep the name and meaning.
func _write_ticks(health: Object) -> void:
	synced_l = _ticks_of(0)
	synced_r = _ticks_of(1)
	health.shield.left = synced_l
	health.shield.right = synced_r

# ----------------------------------------------------------------------------- display reads

## Per-cell lost flags for one bar half (length n_rows * n_half_cols, indexed row * n_half_cols + k,
## k 0 = the half's OUTERMOST column): 1 = lost, 0 = alive.
func half_lost_bytes(side: int) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(n_rows * n_half_cols)
	var cols: int = total_cols()
	for row in n_rows:
		for k in n_half_cols:
			var col: int = k if side == 0 else cols - 1 - k
			out[row * n_half_cols + k] = 0 if cell_alive(cell_idx(row, col)) else 1
	return out

## Pack one cell's shader R-byte for `grid_cell_tex`:
## bit 0=lost, 1=ghost, 2=weak, 3=hitbomb, 4=special, 5=gun_unspent, 6=gun_hit, 7=gun_join.
func half_cell_r_byte(side: int, row: int, k: int, is_ghost: bool) -> int:
	var cols: int = total_cols()
	var col: int = k if side == 0 else cols - 1 - k
	var i: int = cell_idx(row, col)
	var alive: bool = cell_alive(i)
	var b: int = 0
	if not alive:
		b |= 1
		if is_ghost:
			b |= 2
		return b
	if is_weak(i):
		b |= 4
	if is_hitbomb(i):
		b |= 8
	if is_gun(i):
		if is_special(i):
			b |= 16
		if is_gun_hit(i):
			b |= 64
		else:
			b |= 32
		if row + 1 < n_rows:
			var below: int = cell_idx(row + 1, col)
			if is_gun(below) and cell_alive(below) and gun_group[below] == gun_group[i]:
				b |= 128
	return b

## Shield piece per row for one half, 0..1 of a full row.
func shield_rows(side: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(n_rows)
	var cap: float = maxf(_row_cap(side), EPS)
	for row in n_rows:
		out[row] = clampf(row_shield(side, row) / cap, 0.0, 1.0)
	return out

# ----------------------------------------------------------------------------- snapshot (MP / timeloop)

func to_dict() -> Dictionary:
	return {
		"cell_hp": cell_hp.duplicate(), "cell_flags": cell_flags.duplicate(),
		"shield_links": shield_links.duplicate(true),
		"health_max": health_max, "shield_l": shield_l.duplicate(), "shield_r": shield_r.duplicate(),
		"shield_max_l": shield_max_l, "shield_max_r": shield_max_r,
		"synced_health": synced_health, "synced_l": synced_l, "synced_r": synced_r,
		"weak_total": weak_total, "weak_cell_from_inner": weak_cell_from_inner,
		"single_board_outer_edges": single_board, "single_board": single_board, "n_rows": n_rows, "n_half_cols": n_half_cols, "inner_enabled": inner_enabled,
		"inner_l": inner_rows(0), "inner_r": inner_rows(1),
		"hit_serial": hit_serial, "stun_serial": stun_serial, "bomb_serial": bomb_serial,
		"hitbomb_count": hitbomb_count, "hitbomb_type": hitbomb_type, "linear_bar": linear_bar,
		"gun_group": gun_group.duplicate(), "gun_chain_origins": gun_chain_origins.duplicate(),
		"block_broken_shields": block_broken_shields, "block_break_serial": block_break_serial,
		"block_row": block_row, "block_sides": block_sides, "block_group": block_group, "block_group_sides": block_group_sides,
		"block_row_flags_l": (block_row_flags[0] as PackedByteArray).duplicate(),
		"block_row_flags_r": (block_row_flags[1] as PackedByteArray).duplicate(),
		"block_cell_flags_l": (block_cell_flags[0] as PackedByteArray).duplicate(),
		"block_cell_flags_r": (block_cell_flags[1] as PackedByteArray).duplicate(),
		"block_revision": block_revision,
	}

func from_dict(d: Dictionary) -> void:
	single_board = d.get("single_board", false) == true
	n_rows = maxi(1, int(d.get("n_rows", n_rows)))
	load_shield_links(d)
	n_half_cols = maxi(1, int(d.get("n_half_cols", n_half_cols)))   # [C4-COLS] uncapped
	linear_bar = d.get("linear_bar", false) == true   # [TEST-DUALBAR]
	cell_hp = PackedFloat32Array(d.get("cell_hp", PackedFloat32Array()))
	if d.has("cell_flags"):
		cell_flags = PackedByteArray(d.get("cell_flags", PackedByteArray()))
	else:
		cell_flags = PackedByteArray()
		cell_flags.resize(total_cells())
	health_max = float(d.get("health_max", 0.0))
	shield_l = PackedFloat32Array(d.get("shield_l", PackedFloat32Array()))
	shield_r = PackedFloat32Array(d.get("shield_r", PackedFloat32Array()))
	shield_max_l = int(d.get("shield_max_l", 0))
	shield_max_r = int(d.get("shield_max_r", 0))
	synced_health = float(d.get("synced_health", -1.0))
	synced_l = int(d.get("synced_l", -1))
	synced_r = int(d.get("synced_r", -1))
	weak_total = int(d.get("weak_total", 2 * int(d.get("weak_per_side", 0))))
	weak_cell_from_inner = int(d.get("weak_cell_from_inner", 0))
	inner_enabled = d.get("inner_enabled", inner_enabled) == true
	# A surviving piece in an old snapshot retains the rail on that flank.
	for side in 2:
		var key := "inner_l" if side == 0 else "inner_r"
		if d.has(key):
			inner_rails[side] = not single_board and inner_enabled and PackedFloat32Array(d[key]).has(1.0)
	cell_max = health_max / float(live_cells())
	hit_serial = int(d.get("hit_serial", hit_serial))
	stun_serial = int(d.get("stun_serial", -1))
	bomb_serial = int(d.get("bomb_serial", -1))
	hitbomb_count = int(d.get("hitbomb_count", hitbomb_count))
	hitbomb_type = int(d.get("hitbomb_type", hitbomb_type))
	block_broken_shields = int(d.get("block_broken_shields", 0))
	block_break_serial = int(d.get("block_break_serial", 0))
	block_row = int(d.get("block_row", -1))
	gun_chain_origins = d.get("gun_chain_origins", {}).duplicate()
	gun_group = PackedInt32Array(d.get("gun_group", PackedInt32Array()))
	block_sides = int(d.get("block_sides", 0))
	block_group = int(d.get("block_group", -1))
	block_group_sides = int(d.get("block_group_sides", block_sides if block_group >= 0 else 0))
	block_row_flags = [
		PackedByteArray(d.get("block_row_flags_l", PackedByteArray())),
		PackedByteArray(d.get("block_row_flags_r", PackedByteArray())),
	]
	block_cell_flags = [
		PackedByteArray(d.get("block_cell_flags_l", PackedByteArray())),
		PackedByteArray(d.get("block_cell_flags_r", PackedByteArray())),
	]
	block_revision = int(d.get("block_revision", block_revision + 1))
	_size_arrays()   # [C4-ROWS-SIZED] an older / partial snapshot never leaves a short array
	if single_board and not d.has("single_board_outer_edges"):
		# The previous right edge was saved as a single continuous inner rail.
		_fill_side(1, shield_max_r if PackedFloat32Array(d.get("inner_l", [])).has(1.0) else 0)
		synced_r = _ticks_of(1)
	revision += 1
