extends "res://addons/glance_commons/features/framegame/framegame_layer.gd"
## [FRAMEGAME 2026-12-08] Body turning and lean, pose to pose. Nothing here follows a continuous
## signal (round 2's yaw-rate-proportional lead chased every mouse move and read as drunk), and the
## upper body is a core: it holds as a block and never wobbles.
## - Turn while moving (framegame_motion.gd ev_turn_start): the feet and hips go first (the body's own
##   turn); the chain holds back one drawing behind them, then lands as one block.
## - Turn stop: only a big turn (peak yaw rate past BIG_TURN_RATE) carries the chain one drawing past,
##   then it holds. Smaller turns stop dead.
## - Bank into turns (the curve's lean: speed x turn rate): a committed pose (framegame_commit.gd)
##   that holds until the lean it should have is clearly different, then snaps there, no overshoot.
##   No pitch into speeding up: the legs drive a start, and a chest pitched ahead of them on every walk
##   start read as the upper body setting off with the legs trailing (his feedback, 2026-12-08).
## - Dash (framegame_motion.gd ev_jolt along his travel): once the legs have driven him past
##   DASH_LEAN_SPEED the upper body tips into the burst for one drawing and settles back onto the dash
##   clip's own lean, which already carries the hold (measured: a held lean on top tipped the spine
##   well past shipped for the whole burst). A walk start is a jolt too, but never reaches dash speed.
## Its turn accents play only while the pose arbiter gives it the CHEST (Lance Guard and a lock own
## the body's turns: no turn accents then). The bank and dash lean are accents and always play.
##
## The head is never in the chain (framegame_head_steady.gd brings it round last, smoothly) and the
## legs are never touched: the chain and the lean pivot start at the spine. Accents step on the drawing
## clock (on 2s), the lean's snap on 1s. Chain weights are per-bone increments (a bone's net turn is
## the sum of its own and every chain bone above it).

const _Bones = preload("res://addons/glance_commons/features/framegame/framegame_bones.gd")
const _Drawn = preload("res://addons/glance_commons/features/framegame/framegame_drawn.gd")
const _Commit = preload("res://addons/glance_commons/features/framegame/framegame_commit.gd")

## Turn start, at weight 1: degrees the chain holds back against the turn for one drawing.
const TURN_HOLD_DEG: float = 6.0
## Turn stop on a big turn, at weight 1: the one committed carry-past.
const STOP_ACCENT_DEG: float = 5.0
## A turn whose peak yaw rate (radians per second) passes this is big enough to carry past on stop.
const BIG_TURN_RATE: float = 5.0
## One drawing, then straight back to the held pose.
const ACCENT_SHAPE: PackedFloat32Array = [1.0]
## Dash: an accent into the burst on top of the clip's own lean (drawings on 2s), then one settle
## drawing; small, so the weighty compress-and-lean never over-tips past the shipped pose.
const DASH_LEAN_DEG: float = 4.0
const DASH_SHAPE: PackedFloat32Array = [1.0, 0.5]
## Horizontal speed (m/s) a jolt must carry him past before it counts as a dash (above a run).
const DASH_LEAN_SPEED: float = 14.0
## Bank: a share of the physical lean (atan(a / g)) a runner would need for that acceleration.
const LEAN_LATERAL_SHARE: float = 0.55
const MAX_LEAN_DEG: float = 12.0
const GRAVITY: float = 9.8
## The lean holds until its target is this far off (or past LEAN_DWELL_DEG for LEAN_DWELL_TIME).
const LEAN_DEADBAND_DEG: float = 4.0
const LEAN_DWELL_DEG: float = 1.5
const LEAN_DWELL_TIME: float = 0.15
## The lean's snap: travel, the new pose (on 1s). No overshoot: the core does not bob.
const LEAN_MOVE_SHAPE: PackedFloat32Array = [0.55, 1.0]

## Chain, root to tip, each bone's increment weight and its delay in drawings (set by the rig's profile).
var lead_bones: PackedStringArray = PackedStringArray()
var lead_weight: PackedFloat32Array = PackedFloat32Array()
var lead_delay: PackedInt32Array = PackedInt32Array()
## The bone the bank pivots about (the driller: the first spine bone, so the legs stay planted).
var lean_bone: String = ""

var _lead_idx: PackedInt32Array = PackedInt32Array()
var _lean_idx: int = -1
var _resolved: bool = false
var _lead: Array = []
var _bank = _Commit.new()
var _dash_lean = _Drawn.new()
var _dash_armed: Vector3 = Vector3.ZERO   # the jolt's direction while it may still become a dash


func reset_layer() -> void:
	for d in _lead:
		d.reset()
	_bank.reset()
	_dash_lean.reset()
	_dash_armed = Vector3.ZERO


func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or motion == null or not motion.update(skel):
		return
	if not _resolved:
		_lead_idx = _Bones.resolve(skel, lead_bones)
		_lead.clear()
		for i in _lead_idx.size():
			_lead.append(_Drawn.new())
		_lean_idx = skel.find_bone(lean_bone) if lean_bone != "" else -1
		_resolved = true
	if motion.just_resumed:
		reset_layer()
	if motion.draw_tick:
		_draw_turn()
		_draw_dash()
	_Bones.rotate_bone(skel, _lean_idx, motion.to_skel * (_lean(skel) + _dash_lean.shown))
	var up_skel: Vector3 = motion.to_skel * Vector3.UP
	for i in _lead_idx.size():
		_Bones.rotate_bone(skel, _lead_idx[i], up_skel * _lead[i].shown.x)
	motion.dirty = true


func _draw_turn() -> void:
	var turn_ok: bool = motion.moving and may_write(_Arbiter.Group.CHEST)
	var accent: float = 0.0
	if turn_ok and motion.ev_turn_start:
		accent = -signf(motion.turn_rate) * deg_to_rad(TURN_HOLD_DEG)
	elif turn_ok and motion.ev_turn_stop and absf(motion.turn_rate) > BIG_TURN_RATE:
		accent = signf(motion.turn_rate) * deg_to_rad(STOP_ACCENT_DEG)
	for i in _lead.size():
		if accent != 0.0 and lead_weight[i] != 0.0:
			_lead[i].accent(Vector3(accent * lead_weight[i], 0.0, 0.0), ACCENT_SHAPE, lead_delay[i])
		_lead[i].draw(Vector3.ZERO, 1.0)


func _draw_dash() -> void:
	var dir: Vector3 = Vector3(motion.jolt_accel.x, 0.0, motion.jolt_accel.z).normalized()
	# [OVERNIGHT 2026-12-08] Only a jolt that drives him along his travel is a dash. A hard stop is a
	# jolt too (the braking crosses the jolt threshold) and leaned him 8 deg back against the stop
	# clip's own forward follow-through.
	var flat: Vector3 = Vector3(motion.velocity.x, 0.0, motion.velocity.z)
	if motion.ev_jolt and dir.dot(flat) > 0.0:
		_dash_armed = dir
	if _dash_armed != Vector3.ZERO and flat.length() > DASH_LEAN_SPEED:
		_dash_lean.accent(Vector3.UP.cross(_dash_armed) * deg_to_rad(DASH_LEAN_DEG), DASH_SHAPE)
		_dash_armed = Vector3.ZERO
	elif not motion.moving:
		_dash_armed = Vector3.ZERO
	_dash_lean.draw(Vector3.ZERO, 1.0)


## The committed bank as a world rotation vector (up x d tips the body's up toward d).
func _lean(_skel: Skeleton3D) -> Vector3:
	# [OVERNIGHT 2026-12-08] The bank is the curve's own lean (speed x turn rate, toward the inside),
	# not the raw sideways acceleration: through a sharp reversal the sideways acceleration swings from
	# one side to the other as the facing comes round, and the body lurched left then right inside one
	# turn. Speed x turn rate keeps one side for the whole turn and fades as he slows into a reversal.
	var speed: float = Vector2(motion.velocity.x, motion.velocity.z).length()
	# Only inside a turn (the motion sensor's turn start..stop): the facing's small drift at speed is not a
	# curve, and banking on it held a lean for half a second after every turn had ended.
	var lateral: float = -speed * motion.yaw_rate if motion.turning() else 0.0
	var cap: float = deg_to_rad(MAX_LEAN_DEG)
	var bank_t: float = clampf(atan(lateral / GRAVITY) * LEAN_LATERAL_SHARE, -cap, cap)
	var db: float = deg_to_rad(LEAN_DEADBAND_DEG)
	var dw: float = deg_to_rad(LEAN_DWELL_DEG)
	var bank: float = _bank.update(bank_t, db, dw, LEAN_DWELL_TIME, motion.dt, motion.tick, LEAN_MOVE_SHAPE)
	# No pitch: speeding up is the legs' work (see the header), and braking draws none either (a brake
	# lean fought the stop clips' own forward follow-through).
	return Vector3.UP.cross(motion.right) * bank
