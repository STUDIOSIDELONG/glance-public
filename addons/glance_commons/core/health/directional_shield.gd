extends RefCounted

## [SHARED-SHIELD 2026-11-27] The shared directional shield component (docs/shared_shield_design.md).
## The SINGLE-PLAYER rules are the source of truth (the designer, settled); other entities and, later,
## multiplayer consume this file instead of keeping their own ruleset. Revise the rules HERE.
## Attach through core/component_registry.gd; the owner pushes capacities, never this file.
##
## Directional resource state only. Hosts supply capacities and own presentation.
## LEFT=0 and RIGHT=2 spend their matching half; every other direction spends
## one pip from the fuller half, left on ties. No enemy bracket/phase policy.
## Raw pip writes remain available for compatibility; clamp at host sync points.

const _DamageResult = preload("res://addons/glance_commons/core/combat/damage_result.gd")

## Emitted by grant() / absorb() when the pip counts change (raw writes stay silent: hosts that
## write directly reconcile and present at their own sync points, as before).
signal changed(left: int, right: int)
## A half reached zero through absorb(). side: 0 left, 2 right.
signal broken(side: int)

var left: int = 0
var right: int = 0
## Fractional rewards accumulate through grant_quarters. Only WHOLE bars
## (left / right) block or absorb, and damage removes only whole
## bars; the partial stays. A partial reaching QUARTERS_PER_BAR becomes a whole bar. A full side holds
## no partial. Read with whole_bars() / partial_fraction(); `changed` fires on either moving.
const QUARTERS_PER_BAR: int = 4
var left_partial: int = 0    # 0..3 quarters toward the next left bar
var right_partial: int = 0   # 0..3 quarters toward the next right bar
var left_capacity: int = 1
var right_capacity: int = 1
var _next_cubelet_left := true


func configure_capacities(max_left: int, max_right: int) -> void:
	# Changing room is not a refill or clamp event.
	left_capacity = maxi(0, max_left)
	right_capacity = maxi(0, max_right)


func capacity(side: String = "both") -> int:
	match side:
		"left":
			return left_capacity
		"right":
			return right_capacity
		"both":
			return left_capacity + right_capacity
	return 0


func clamp_to_capacity() -> void:
	left = clampi(left, 0, left_capacity)
	right = clampi(right, 0, right_capacity)
	left_partial = 0 if left >= left_capacity else clampi(left_partial, 0, QUARTERS_PER_BAR - 1)
	right_partial = 0 if right >= right_capacity else clampi(right_partial, 0, QUARTERS_PER_BAR - 1)


## Whole bars on a side ("left" / "right"; "both" = the sum). Only these block / absorb.
func whole_bars(side: String = "both") -> int:
	match side:
		"left":
			return left
		"right":
			return right
		"both":
			return left + right
	return 0


## The next bar's fill on a side, 0.0 / 0.25 / 0.5 / 0.75 ("both" = the mean of the two).
func partial_fraction(side: String = "both") -> float:
	match side:
		"left":
			return float(left_partial) / float(QUARTERS_PER_BAR)
		"right":
			return float(right_partial) / float(QUARTERS_PER_BAR)
		"both":
			return float(left_partial + right_partial) / float(2 * QUARTERS_PER_BAR)
	return 0.0


## Quarters of room left on a side ("both" = the sum): capacity minus whole bars minus partial.
func missing_quarters(side: String = "both") -> int:
	var l: int = maxi(0, (left_capacity - left) * QUARTERS_PER_BAR - left_partial)
	var r: int = maxi(0, (right_capacity - right) * QUARTERS_PER_BAR - right_partial)
	match side:
		"left":
			return l
		"right":
			return r
		"both":
			return l + r
	return 0


## Add quarters to a side ("both" = that many to EACH). 4 quarters make a whole bar; nothing past
## capacity. Returns the quarters actually granted (0 = refused, the payload is not consumed).
func grant_quarters(side: String, quarters: int = 1) -> int:
	if quarters <= 0:
		return 0
	var granted: int = 0
	if side == "left" or side == "both":
		var room: int = missing_quarters("left")
		var g: int = mini(quarters, room)
		var total: int = left * QUARTERS_PER_BAR + left_partial + g
		left = total / QUARTERS_PER_BAR
		left_partial = total % QUARTERS_PER_BAR
		granted += g
	if side == "right" or side == "both":
		var room_r: int = missing_quarters("right")
		var g_r: int = mini(quarters, room_r)
		var total_r: int = right * QUARTERS_PER_BAR + right_partial + g_r
		right = total_r / QUARTERS_PER_BAR
		right_partial = total_r % QUARTERS_PER_BAR
		granted += g_r
	if granted > 0:
		changed.emit(left, right)
	return granted


func is_full(side: String = "both") -> bool:
	match side:
		"left":
			return left >= left_capacity
		"right":
			return right >= right_capacity
		"both":
			return left >= left_capacity and right >= right_capacity
	return false


func has_pips() -> bool:
	return left > 0 or right > 0


func fill_fraction() -> float:
	var total_capacity: int = capacity()
	return float(left + right) / float(total_capacity) if total_capacity > 0 else 0.0


func reset() -> void:
	_next_cubelet_left = true
	left = 0
	right = 0
	left_partial = 0
	right_partial = 0


func serialize() -> Dictionary:
	return {"left": left, "right": right, "left_partial": left_partial, "right_partial": right_partial}


func restore(state: Dictionary) -> void:
	# Runtime partial/absent snapshots preserve earned values. Save migrations
	# supply explicit zeroes separately; capacities are supplied by the host.
	if state.is_empty():
		return
	if state.has("left") and typeof(state.left) in [TYPE_INT, TYPE_FLOAT]:
		left = clampi(int(state.left), 0, left_capacity)
	if state.has("right") and typeof(state.right) in [TYPE_INT, TYPE_FLOAT]:
		right = clampi(int(state.right), 0, right_capacity)
	if state.has("left_partial") and typeof(state.left_partial) in [TYPE_INT, TYPE_FLOAT]:
		left_partial = int(state.left_partial)
	if state.has("right_partial") and typeof(state.right_partial) in [TYPE_INT, TYPE_FLOAT]:
		right_partial = int(state.right_partial)
	clamp_to_capacity()


func grant(side: String, amount: int = 1) -> int:
	# A both payload grants the amount to EACH half, reporting the total gain.
	# The host reconciles raw writes before this mutation, as it does for hits.
	if amount <= 0:
		return 0
	var before: int = left + right
	if side == "weaker":
		if is_full(): return 0
		var left_fill := left * QUARTERS_PER_BAR + left_partial
		var right_fill := right * QUARTERS_PER_BAR + right_partial
		var use_left := not is_full("left") and (is_full("right") or left_fill < right_fill or (left_fill == right_fill and _next_cubelet_left))
		side = "left" if use_left else "right"
		_next_cubelet_left = not use_left
	if side == "left" or side == "both":
		left = mini(left_capacity, left + amount)
		if left >= left_capacity: left_partial = 0
	if side == "right" or side == "both":
		right = mini(right_capacity, right + amount)
		if right >= right_capacity: right_partial = 0
	var gained: int = left + right - before
	if gained > 0:
		changed.emit(left, right)
	return gained


func absorb(direction: int = 1) -> int:
	# Return the matching PRE-HIT count: zero refuses, one breaks that half.
	# This lets hosts present the result without adding a per-hit allocation.
	var use_left: bool
	match direction:
		0:
			use_left = true
		2:
			use_left = false
		_:
			use_left = left >= right
	var matching: int = left if use_left else right
	if matching <= 0:
		return 0
	if use_left:
		left -= 1
	else:
		right -= 1
	changed.emit(left, right)
	if matching == 1:
		broken.emit(0 if use_left else 2)
	return matching


## absorb() reported through the shared hit contract, so CombatSystem can resolve any entity's
## shield with one call. Same rule, same mutation; the Dictionary keys are DamageResult's.
func absorb_result(direction: int = 1) -> RefCounted:
	var use_left: bool = direction == 0 or (direction != 2 and left >= right)
	var matching: int = absorb(direction)
	return _DamageResult.of({
		&"accepted": true,
		&"blocked": matching > 0,
		&"shield_contact": matching > 0,
		&"shield_damage": 1 if matching > 0 else 0,
		&"bracket_break": matching == 1,
		&"side": (0 if use_left else 2) if matching > 0 else -1,
	})
