## [SPIN-EVADE 2026-11-27] EvadableAttack: "attack fatigue on evasion" for any homing / chasing attack
## (status=needs-testing owner=combat). The host keeps one instance per attack and ticks it from the
## attack's OWN existing tick (no node, no process of its own). While the attack is live and its target
## keeps evading without contact, evasion time builds; after EVADE_GRACE the attack's speed multiplier
## decays exponentially (half-life HALF_LIFE). It freezes (no recovery) while the target stops evading,
## so a standing or slow player is still caught. Below END_MULT the host ends the attack early through
## its normal end path ("you dodged it"). The turtle spin is the first host.
##
## Evasion read (ECR hook &"combat_is_evading" on the TARGET overrides it, so any target works):
##   airborne (CharacterBody3D not on floor) OR horizontal speed >= EVADE_SPEED_FRAC x its sprint
##   (max_rush_speed(), else FALLBACK_SPRINT) OR mid-dash (is_dashing()).
extends RefCounted

const EVADE_SPEED_FRAC: float = 0.85     # of the target's sprint (rush) speed
const FALLBACK_SPRINT: float = 21.0      # u/s, a target with no max_rush_speed()
const EVADE_GRACE: float = 0.35          # s of evasion before the decay starts
const HALF_LIFE: float = 0.6             # s, the speed multiplier halves every this much evasion
const END_MULT: float = 0.15             # below this the attack ends early (the dodge payoff)

var mult: float = 1.0                    # the attack's speed multiplier (move + rotation)
var evade_time: float = 0.0              # s of evasion accumulated this attack
var evading: bool = false                # the last tick's read (probe)


func reset() -> void:
	mult = 1.0
	evade_time = 0.0
	evading = false


## One tick from the host's attack tick. Returns true when the attack should END early.
func tick(delta: float, target: Node, in_range: bool = true) -> bool:
	evading = in_range and is_evading(target)
	if evading:
		var before: float = maxf(evade_time - EVADE_GRACE, 0.0)
		evade_time += delta
		var decay_t: float = maxf(evade_time - EVADE_GRACE, 0.0) - before
		if decay_t > 0.0:
			mult *= pow(0.5, decay_t / HALF_LIFE)
	return mult < END_MULT


static func is_evading(target: Node) -> bool:
	if target == null or not is_instance_valid(target):
		return false
	if target.has_method("combat_is_evading"):
		return target.call("combat_is_evading") == true
	if target is CharacterBody3D and not (target as CharacterBody3D).is_on_floor():
		return true
	if target.has_method("is_dashing") and target.call("is_dashing") == true:
		return true
	var v: Vector3 = (target as CharacterBody3D).get_real_velocity() if target is CharacterBody3D else Vector3.ZERO
	var sprint: float = float(target.call("max_rush_speed")) if target.has_method("max_rush_speed") else FALLBACK_SPRINT
	return Vector2(v.x, v.z).length() >= EVADE_SPEED_FRAC * sprint
