extends RefCounted
## [PARRY-SIDE-PARITY 2026-12-08] status=in-dev owner=combat. The answer to a shot block (the
## blocked shot's ball coming back down the rope) is answered where it is seen, the same way on
## either side, and a missed answer says so:
##  - the ball turns into the real returning attack at the point the player sees it on the rope,
##    return_spawn_dist from them (enemy_gun_block), instead of reaching the gun hand and then
##    reappearing that far out on the enemy line;
##  - that attack is drawn where its hitbox is (no side offset), so the left answer and the right
##    answer test the ball the player sees;
##  - a melee press inside the window throws on the press (no charge commit delay);
##  - any answer attempt (melee swing, guard press, guard dash, spot parry, drift, brace) that
##    missed (the answer hit anyway) or came just after the hit gets the empty-attack crosshair
##    pulse, which a landed answer never plays.
## Entity-agnostic: it reads the victim's ShotBlockQTE state and the victim's own HUD hook only.
## false = the old delivery, offset, press delay and no miss cue.
const PARRY_SIDE_PARITY: bool = true
## An attempt this soon after the answer landed as a hit counts as late.
const LATE_GRACE_MS: int = 300
const _QTE = preload("res://addons/glance_commons/core/combat/shot_block_qte.gd")
const _SWING_META: StringName = &"shot_block_swing_ms"
const _ENDED_META: StringName = &"shot_block_ended_ms"


## True while `victim` is inside a shot-block window (its answer still to come or in flight).
static func window_open(victim: Object) -> bool:
	if not PARRY_SIDE_PARITY:
		return false
	var q = _QTE.of(victim, false)
	return q != null and q.active


## An answer attempt started (a swing, guard press, guard dash, spot parry, drift or brace). Inside
## the window it is remembered (judged when the window ends); just after a window that ended as a
## hit it is the late answer and gets the miss cue now.
static func note_attempt(victim: Object) -> void:
	if not PARRY_SIDE_PARITY or victim == null or not is_instance_valid(victim):
		return
	var q = _QTE.of(victim, false)
	if q == null:
		return
	var now: int = Time.get_ticks_msec()
	if q.active:
		victim.set_meta(_SWING_META, now)
	elif q.last_outcome == _QTE.Outcome.HIT and now - int(victim.get_meta(_ENDED_META, -100000)) <= LATE_GRACE_MS:
		_miss_cue(victim)


## The victim's window closed. A hit after an attempt inside the window = the attempt missed (early).
static func on_window_ended(victim: Object, outcome: int, started_ms: int) -> void:
	if not PARRY_SIDE_PARITY or victim == null or not is_instance_valid(victim):
		return
	victim.set_meta(_ENDED_META, Time.get_ticks_msec())
	if outcome == _QTE.Outcome.HIT and int(victim.get_meta(_SWING_META, -1)) >= started_ms:
		_miss_cue(victim)
	if victim.has_meta(_SWING_META):
		victim.remove_meta(_SWING_META)


static func _miss_cue(victim: Object) -> void:
	var hud = victim.get("player_hud")
	if hud != null and is_instance_valid(hud) and hud.has_method("pulse_empty_attack_crosshair"):
		hud.pulse_empty_attack_crosshair()
