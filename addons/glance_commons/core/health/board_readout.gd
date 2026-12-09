## [HEALTH-DISPLAY-V2 2026-12-07] One readout of an enemy's health board, the one place a display learns what each
## piece is. Built from the board's grid (core/combat/connect_four_grid.gd) each frame by whichever layout draws it;
## every layout (board, dual bar) and the GPU board pass read THIS instead of deriving piece kinds, break flashes and
## shot-block reds from the grid or from another display's private state.
##
## Contract with the GPU board pass (frame rate thread): everything here is packed arrays indexed the grid's way, so a
## pass can upload them as they are. `revision` moves only when a kind, a shield or the target changes; the timers run
## every frame on their own (a pass animates them from their values, it does not need a revision for them).
##
## Pure data, no nodes: local presentation only (nothing here reaches a snapshot or a peer; the grid is the state).
## Use through a preload const (no class_name): const _Readout = preload("res://addons/glance_commons/core/health/board_readout.gd")
extends RefCounted

## Piece kinds, low bits of `cells`. Order matters to nothing but the layouts' colour pick.
enum { NONE, BOX, SPECIAL, WEAK, HITBOMB, GUN, GUN_HIT }
const KIND_MASK: int = 0x3f
## The cell is a gun-only seat (grid.requires_gun), kept on dead cells too: the socket look fills a lost gun-chain
## seat in the chain's colour.
const GUN_SEAT_BIT: int = 0x40
## [TEST-SOCKET] a box seated loosely by the gun, waiting for the melee that slams it home.
const LOOSE_BIT: int = 0x80
## `target` values that are not cells.
const TARGET_INNER_SHIELD: int = -1
const TARGET_OUTER_SHIELD: int = -2
const TARGET_NONE: int = -3

var n_rows: int = 0
var n_half_cols: int = 0
## Per grid cell (grid.cell_idx order): kind | GUN_SEAT_BIT | LOOSE_BIT.
var cells := PackedByteArray()
## side * n_rows + row: 1 while that side's inner / outer shield piece on the row is up.
var inner := PackedByteArray()
var outer := PackedByteArray()
## Seconds left of a just-broken piece's decay flash (cells, and the shield pieces in the `inner` / `outer` order).
var cell_flash := PackedFloat32Array()
var inner_flash := PackedFloat32Array()
var outer_flash := PackedFloat32Array()
## Seconds left of a gun-chain segment's GUN_FLASH: its group broke, or a shot was blocked on the chain.
var cell_gun_flash := PackedFloat32Array()
## Per side, seconds left of the shot-block red.
var block_t := PackedFloat32Array([0.0, 0.0])
## Per side, the piece the layout outlines (a cell, TARGET_INNER_SHIELD / TARGET_OUTER_SHIELD on row 0, or TARGET_NONE).
## Written by the layout, which owns aiming; kept here so the GPU pass draws the outline from the same buffer.
var target := PackedInt32Array([TARGET_NONE, TARGET_NONE])
var revision: int = 0
## How long a flash lasts, seconds; the layout sets it from its own tuning constant.
var flash_s: float = 0.35
var _last_hit_serial: int = -1


## The piece kind of live cell `i` (NONE when broken). Special before gun: a blue carries FLAG_GUN too
## (connect_four_grid.gd _rebuild_gun_groups).
static func kind_of(grid, i: int) -> int:
	if not grid.cell_alive(i): return NONE
	if grid.is_special(i): return SPECIAL
	if grid.is_gun(i): return GUN_HIT if grid.is_gun_hit(i) else GUN
	if grid.is_weak(i): return WEAK
	if grid.is_hitbomb(i): return HITBOMB
	return BOX


static func is_gun_kind(k: int) -> bool:
	return k == GUN or k == GUN_HIT


func kind(i: int) -> int:
	return cells[i] & KIND_MASK if i >= 0 and i < cells.size() else NONE


func gun_seat(i: int) -> bool:
	return i >= 0 and i < cells.size() and (cells[i] & GUN_SEAT_BIT) != 0


func loose(i: int) -> bool:
	return i >= 0 and i < cells.size() and (cells[i] & LOOSE_BIT) != 0


func inner_up(side: int, row: int) -> bool:
	return inner[side * n_rows + row] != 0


func outer_up(side: int, row: int) -> bool:
	return outer[side * n_rows + row] != 0


func set_target(side: int, piece: int) -> void:
	if target[side] != piece:
		target[side] = piece
		revision += 1


## Re-reads the grid and runs the timers. Call once per frame from the layout that owns this readout.
func update(grid, delta: float) -> void:
	_decay(cell_flash, delta)
	_decay(cell_gun_flash, delta)
	_decay(inner_flash, delta)
	_decay(outer_flash, delta)
	_decay(block_t, delta)
	if grid == null:
		return
	var total: int = grid.total_cells()
	var rows: int = grid.n_rows
	var resized: bool = total != cells.size() or rows != n_rows or grid.n_half_cols != n_half_cols
	n_rows = rows
	n_half_cols = grid.n_half_cols
	var new_cells := PackedByteArray()
	new_cells.resize(total)
	for i in total:
		var b: int = kind_of(grid, i)
		if grid.requires_gun(i): b |= GUN_SEAT_BIT
		if grid.is_loose(i): b |= LOOSE_BIT
		new_cells[i] = b
	var new_inner := PackedByteArray()
	var new_outer := PackedByteArray()
	new_inner.resize(2 * rows)
	new_outer.resize(2 * rows)
	for side in 2:
		for row in rows:
			new_inner[side * rows + row] = 1 if grid.inner_up(side, row) else 0
			new_outer[side * rows + row] = 1 if grid.row_shielded(side, row) else 0
	if resized:
		# A fresh or reshaped board: no flash for pieces that were never seen alive.
		cell_flash.resize(total); cell_flash.fill(0.0)
		cell_gun_flash.resize(total); cell_gun_flash.fill(0.0)
		inner_flash.resize(2 * rows); inner_flash.fill(0.0)
		outer_flash.resize(2 * rows); outer_flash.fill(0.0)
	else:
		for i in total:
			var was: int = cells[i] & KIND_MASK
			if was != NONE and (new_cells[i] & KIND_MASK) == NONE:   # a box just broke: its decay flash
				cell_flash[i] = flash_s
				if is_gun_kind(was):   # a gun-chain segment: the group's GUN_FLASH (the chain breaks as one)
					cell_gun_flash[i] = flash_s
		for j in 2 * rows:
			if inner[j] != 0 and new_inner[j] == 0: inner_flash[j] = flash_s
			if outer[j] != 0 and new_outer[j] == 0: outer_flash[j] = flash_s
	if resized or new_cells != cells or new_inner != inner or new_outer != outer:
		revision += 1
	cells = new_cells
	inner = new_inner
	outer = new_outer
	if int(grid.hit_serial) != _last_hit_serial:
		if _last_hit_serial >= 0 and int(grid.block_row) >= 0:
			for side in 2:
				if (int(grid.block_sides) >> side) & 1:
					block_t[side] = flash_s   # [C4-BLOCK-ROW] the shot-blocked piece reads red
					if int(grid.block_group) >= 0:   # [C4-GUN-BOXES] a block on the chain pulses the whole chain
						for i in total:
							if _side_of(i) == side and grid.gun_group[i] == int(grid.block_group):
								cell_gun_flash[i] = flash_s
		_last_hit_serial = int(grid.hit_serial)


func _side_of(i: int) -> int:
	return 0 if (i % (2 * n_half_cols)) < n_half_cols else 1


static func _decay(arr: PackedFloat32Array, delta: float) -> void:
	for i in arr.size():
		if arr[i] > 0.0:
			arr[i] = maxf(0.0, arr[i] - delta)
