class_name RagdollController
extends Node

## Frozen-pose compound rigid body ragdoll.
## Skeleton stays in its trigger-frame pose; a single RigidBody3D with a
## compound capsule collider (one capsule per major bone) tumbles. No joints,
## no per-bone simulation — so no solver instability at GuyDude's 0.168 scale.

const _SlapstickSimClass = preload("res://addons/glance_commons/scripts/physics/ragdoll_slapstick.gd")

## Ragdoll style. CLASSIC is the original statue-freeze + canned Ragdoll_Tumble
## clip. SLAPSTICK keeps everything about the rigid-body tumble (flavors, settle,
## camera, standup) but never plays the clip: the limbs are procedurally
## simulated from the captured entry pose instead (RagdollSlapstickSim).
## Switched via the `ragdollstyle` console command; applies to every entry flavor.
## SLAPSTICK is the DEFAULT as of 2026-09-01 (owner call); `ragdollstyle classic`
## returns to the clip.
enum RagdollStyle { CLASSIC, SLAPSTICK }
var style: int = RagdollStyle.SLAPSTICK

const _CapsuleRadiusByBone := {
	"pelvis": 0.15,
	"SPINE": 0.13,
	"CHEST": 0.16,
	"NECK": 0.07,
	"HEAD": 0.13,
	"hipl": 0.09,
	"hipr": 0.09,
	"legl": 0.09,
	"legr": 0.09,
	"shinl": 0.07,
	"shinr": 0.07,
}

@export_flags_3d_physics var ragdoll_layer: int = 1
@export_flags_3d_physics var ragdoll_mask: int = 1
@export var entry_velocity_scale: float = 1.0
@export var bone_length_min: float = 0.04
@export var rigid_mass: float = 70.0
## Damping on the tumble rigid. Both are DAMP_MODE_REPLACE, so these ARE the values —
## not added to the project defaults (0.1 / 0.1). They were 0.4 / 0.8 until 2026-09-02,
## which is 4x / 8x the engine default: the angular figure gave spin a ~1.25 s decay
## constant, so a landed body stopped rolling almost immediately and never carried down
## a ramp. Arresting the tumble is CONTACT FRICTION's job (rigid_friction below); damping
## is only here to stop free-spin from running forever, so both now sit at engine-default
## scale. Raising angular damp again is the first thing to try if a flat-ground landing
## reads as "spins too long".
@export var rigid_linear_damp: float = 0.1
@export var rigid_angular_damp: float = 0.15
## Surface friction / restitution for the tumble rigid. Until 2026-09-02 NO
## physics_material_override was set on the ordinary ragdoll at all, so both sides of every
## contact sat at Godot's default friction 1.0. A body only slides when tan(slope) > mu, so
## mu ~= 1.0 meant it needed a 45-degree ramp before it would move downhill AT ALL — that,
## not gravity or damping, was why ragdolls stuck where they landed.
##
## TWO values, because the stairs and everything else want opposite things and shipping the
## stairs number globally was wrong: "works well enough for stairs but makes flat ground or
## small slopes unusually slippery" (owner). `slope_friction` applies only while
## _probe_ground() says the terrain descends; `rigid_friction` applies everywhere else.
##
## Why the stairs need so little: sliding distance per launch is v^2/(2*mu*g), and a tread
## is FLAT, so unlike a ramp there is no along-surface gravity opposing the braking. At 0.4
## that distance is 0.53 m — one tread, and the body parked ~5 steps down on every knob
## setting tried (_diag_ragdoll_stairs_sweep.scn: bounce, trip cost, trip threshold, and
## gravity scale all moved it less than a step). 0.08 rides the whole staircase.
##
## The bounce is deliberately small — enough to keep the body from gluing to bumps, not
## enough to change the thud read on a flat landing (zero this first if it does).
## 0.8 is near the engine default of 1.0 the ragdoll effectively had before any of this,
## because flat ground wants that weight back and NOTHING needs it low any more: the ramp
## is what 0.4 was originally for, and ramps are `slope_friction` now. Terrain shallower
## than slope_settle_min_deg (10 deg) reads as flat and is meant to hold the body.
@export var rigid_friction: float = 0.8
@export var slope_friction: float = 0.08
@export var rigid_bounce: float = 0.1
## Gravity multiplier for the ragdoll rigid body. Was never set at all before 2026-07-28, so the
## body silently inherited project.godot's 3d/default_gravity (29.4 — the RIGIDBODY PROP number)
## while the player integrates a shaped curve around an effective base of 68.75. That was a ~3.8x
## acceleration seam opening at the exact moment the player loses control, which read as "the game
## switched physics engines mid-fall". 2.0 -> 58.8 base (~56.8 effective at ~20 m/s once
## linear_damp bites — it was ~50.8 while that damp was 0.4, before the 2026-09-02 slope pass),
## landing the tumble inside the player's own 53.6-81.1 fall band and closing the seam to ~1.6x.
## Deliberately a per-entity feel knob, NOT a shared base — see docs/gravity_registry.md.
@export var rigid_gravity_scale: float = 2.0
## Per-second exponential lerp rate for camera-follow Y. Lower = more lag,
## tumble bounces filter out harder. ~3-5 reads as "smooth follow"; 0 freezes
## Y entirely; 100 = stiff hard track.
@export var camera_y_follow_rate: float = 6.0
## Auto-end ragdoll once the rigid body has been below these speed thresholds
## for `settle_duration` seconds. Triggers the prestandup squash, which in
## turn fires exit() + standup pop on completion.
@export var settle_speed_threshold: float = 0.8
@export var settle_angular_threshold: float = 1.2
@export var settle_duration: float = 0.25
## Ice surfaces are nearly frictionless, so the strict default settle
## thresholds never trip on ice — the ragdoll slides indefinitely. Once the
## rigid body has touched an "ice"-grouped surface, the linear and angular
## settle thresholds are multiplied by these so the standup fires while
## the player is still sliding. With the speed mult at 50 the linear check
## is effectively disabled (sliding at any speed counts as "settled"); the
## tumble-end is gated on angular calming + the brief settle_duration hold.
@export var ice_settle_speed_mult: float = 50.0
@export var ice_settle_angular_mult: float = 4.0
## Absolute upper bound on ragdoll duration when in contact with ice — even
## if angular motion never calms, force the prestandup squash after this
## long so the player isn't stuck in a permanent slide-tumble.
@export var ice_max_duration: float = 1.4
## Slope hold — the ice rails with the opposite sign. Ice loosens the settle test so a
## body that will never stop still gets up; a SLOPE tightens it so a body still working
## its way downhill doesn't stand up mid-tumble. The default thresholds fire the standup
## at 0.8 m/s, which is a body still creeping down a ramp, so a tumble that should have
## carried another 10 m ended on the spot. Unlike `_touched_ice` this flag is LIVE, not
## sticky: roll off the ramp onto flat ground and the normal settle applies immediately.
## Ground normals within `slope_settle_min_deg` of level are flat and don't count.
@export var slope_settle_min_deg: float = 10.0
@export var slope_settle_speed_mult: float = 0.25
@export var slope_settle_angular_mult: float = 0.35
## Absolute upper bound on the slope hold (mirrors ice_max_duration): once the ragdoll has
## been going this long the slope tightening is dropped, so a body micro-jittering forever
## against a ramp can still get up. Only counts against slope holds, not the ragdoll itself.
@export var slope_max_duration: float = 4.0
## How far below the rigid to look for the ground when classifying the slope. Long enough
## to see the ramp under a body mid-bounce, short enough that a body sailing off a cliff
## edge over a ramp far below isn't held down by it.
@export var slope_probe_distance: float = 1.2
## Look-ahead descent test. The normal test above sees a RAMP; it is blind to a
## STAIRCASE, whose every tread is dead flat — so the hold never engaged on stairs and the
## body stood up a few steps in ("doesn't tend to actually tumble down stairs, it stops
## after a bounce or two", owner 2026-09-02, reproduced in _diag_ragdoll_stairs.scn with
## _on_slope false the whole way down). So the ground is also sampled `slope_lookahead`
## ahead along the direction of travel and compared with the ground underfoot: if it has
## dropped by more than the same `slope_settle_min_deg` would drop over that distance, the
## body is on descending terrain whatever the local surface is doing. Finding NO ground
## within `slope_lookahead_depth` counts as descending too — that is a ledge.
@export var slope_lookahead: float = 1.5
@export var slope_lookahead_depth: float = 4.0
## Tumble shaping — the slide-to-roll coupling a ONE-BODY ragdoll cannot get for free.
## Measured on the 25-degree lab ramp before this existed (_diag_ragdoll_spin_shape.scn):
## the body corkscrewed about its own long axis at 8.4 rad/s for the first 0.7 s, the
## rotation then died to 0.02 rad/s, and the remaining two thirds of the ramp was a flat
## sled accelerating to 9.7 m/s with NO rotation at all. Owner read: "a bit rapid, loses
## some slapstick value cause its just a rapid spiral the whole time".
##
## An articulated ragdoll re-trips itself on its own limbs. This one is a single compound
## of smooth capsules with nothing to catch on, and the slapstick limbs are massless
## visuals that cannot help, so the catching is authored. A CONTINUOUS roll drive was
## tried first and does not work: a body lying flat cannot turn about a horizontal axis
## without lifting its own centre of mass, so the solver cancelled the injected spin as
## fast as it went in (0.6 rad/s reached against a 2.7 rad/s target) while its drag term
## quietly braked the slide from 9.7 to 3.8 m/s. What reads as slapstick is not a steady
## roll anyway — it is PUNCTUATION: slide, catch, flip, land, slide. So the body is
## tripped at intervals instead: a kick of roll about the travel axis (ground normal x
## direction of travel, the axis a wheel would use) plus enough lift to actually leave the
## ground and complete the rotation, paid for out of forward speed like a real catch.
## Trips fire ONLY on descending terrain (the same _on_slope test that picks the friction).
## They ran everywhere at first and the flat-ground read suffered for it — "kinda bobbleheady
## and cheesy... there was more sourcey weight and settle before" (owner). A body that has
## come to rest on flat ground should be dead weight; nothing should be kicking it.
## Set `tumble_trip_spin` to 0 to switch the mechanism off and get the plain slide back.
##
## An IMPACT trip was also built here (convert the speed a collision takes away into spin
## about the axis the body was travelling on) to try to get it down stairs, on the theory
## that each step nose should fling it. It did not: the body still parked five steps down,
## because the stall was friction on the flat treads, not a missing fling. With that fixed
## via rigid_friction the staircase completes with impact trips disabled (measured), so
## they were removed rather than shipped for free. Worth rebuilding if "flung by a wall"
## is ever wanted for its own sake — it just isn't what stairs needed.
@export var tumble_trip_spin: float = 4.0        # rad/s of roll added per trip
@export var tumble_trip_lift: float = 2.2        # m/s along the ground normal, so it can flip
@export var tumble_trip_speed_cost: float = 0.25 # fraction of the slide each catch eats
## Seconds between trips, jittered per trip. The jitter matters: a fixed interval reads as
## a metronome, which is the same legibility problem as the uniform spiral.
@export var tumble_trip_interval: float = 0.5
@export var tumble_trip_jitter: float = 0.22
## Hard cap on the rigid's angular speed, applied every tick. 5.5 rad/s is ~0.9 rev/s —
## fast enough to read as a tumble, slow enough that the pose is legible in every frame.
## This is also what tames the entry corkscrew (8.4 rad/s measured, 1.1 after), so it does
## work on flat ground and on ramps alike, not just during a slide.
@export var tumble_spin_max: float = 5.5
## Slide speed below which nothing is applied — a body creeping to a stop should settle,
## not be kept hopping by its own assist.
@export var tumble_min_slide_speed: float = 1.2
## Prestandup squash — snappy Y-shrink on the visual mesh right before the
## ragdoll ends, then exit() fires and the body pops up. Reads as a coiled
## "loading the legs" anticipation pose.
@export var prestandup_squash_y: float = 0.55      # multiplier on Y scale at deepest squash
@export var prestandup_squash_xz: float = 1.12     # XZ spread to fake volume conservation
@export var prestandup_squash_in: float = 0.09     # seconds to reach deepest squash
## Upward velocity given to the CharacterBody3D on ragdoll exit — produces
## a brief "standup pop" before normal movement / gravity resumes.
@export var standup_pop_velocity: float = 7.0
## [STANDUP-STEER 2026-09-11] Horizontal kick added to the standup pop along the held WASD
## direction (camera-relative, via the body's ragdoll_standup_steer_dir), so holding A
## hops up arcing left. Neutral input = the plain vertical pop. 0.0 = off.
@export var standup_hop_steer_speed: float = 4.5
## Manual standup lockout (2026-09-07): the jump-out is refused for this long after
## enter(). A jump pressed inside the window is BUFFERED and fires the standup the
## tick the window closes, so mashing early still gets the earliest exit — it just
## cannot beat the clock. Applies to every flavor (settle / wipeout / manual / cosmetic).
## 1.0 s since 2026-09-08 (owner: "increase minimum ragdoll duration to 1s") — was 0.5.
@export var manual_standup_lockout: float = 1.0
## [RAGDOLL-STANDUP-CLEAR 2026-09-16] Where the CharacterBody3D stands up. The rigid's ORIGIN is a
## point pinned at the entry pose (roughly the feet) that ORBITS the centre of mass as the body
## tumbles - `_probe_ground` already casts from the pelvis for that reason - so a body flung into a
## wall by the pelter's nuke could settle with its origin INSIDE the wall while every capsule of
## the compound stayed outside it. exit() snapped the capsule onto that origin and left Jolt's
## move_and_slide recovery to dig it out: MEASURED 0.28-0.33 m into a 1 m slab
## (_diag_ragdoll_wall_standup.scn throws A / D), and a deeper embed in thicker geometry has no
## short way out, which is the owner's "stuck in the wall after standing up". Standing on the
## TORSO (the pelvis bone, the same point the camera tracked through the whole tumble) puts the
## capsule where the body actually is; the depenetration pass below then resolves whatever
## overlap the capsule's larger radius still has, BEFORE the first move_and_slide.
@export var standup_at_torso: bool = true
## Depenetration iterations at standup (0 = off). Each pass asks the physics server for the
## recovery a zero-length motion needs (`recovery_as_collision`) and applies it; Jolt recovers
## a fraction of the penetration per call, so a few passes converge on a clear capsule.
@export var standup_depenetrate_iters: int = 6
## Probe read: the total depenetration the last standup applied.
var standup_depenetration: Vector3 = Vector3.ZERO
## Restitution for the cosmetic (slide-rocketjump) ragdoll's rigid body — it overrides
## `rigid_bounce` on that flavor only (this line used to say the other flavors kept the
## "default PhysicsMaterial (bounce 0)"; since 2026-09-02 they get rigid_friction/bounce).
## 0.75 = basketball: the launched body rebounds off surfaces instead of
## flopping, and Space can pluck the player out mid-bounce.
@export var cosmetic_bounce: float = 0.75

var _body: CharacterBody3D
var _visual: Node3D
var _driller_tree: AnimationTree
var _driller_anim: AnimationPlayer
var _skeleton: Skeleton3D
var _body_collider: CollisionShape3D
var _freeze_subtrees: Array[Node] = []
var _tumble_anim_name: String = "Ragdoll_Tumble"
var _tumble_started: bool = false
# Deferred-tumble mode (ice-dash entry, ice-fall entry): hold the frozen
# entry pose for the first few surface contacts so the player reads as
# "slipped on ice, skidded" before the tumble kicks in. The contact count
# threshold (ICE_DASH_TUMBLE_CONTACTS) covers the bouncy ice-dash case,
# and a parallel TIMER (TUMBLE_DEFER_MAX) covers the flat ice-fall case
# where the body lands prone and never re-contacts. Whichever fires first
# wins; both call _start_tumble_anim (idempotent).
var _tumble_deferred: bool = false
var _tumble_contact_count: int = 0
var _tumble_defer_t: float = 0.0
const ICE_DASH_TUMBLE_CONTACTS: int = 2
const TUMBLE_DEFER_MAX: float = 0.45
var _touched_ice: bool = false  # true once the rigid body has contacted any "ice"-grouped surface; loosens settle thresholds.
var _on_slope: bool = false     # ground under the rigid is a ramp OR a staircase; tightens the settle thresholds. Re-read on
                                # every tick that reaches the settle test, so it is stale (and unused) for a manual ragdoll.
var _ground_hit: bool = false   # last _probe_ground(): ground found within slope_probe_distance
var _ground_normal: Vector3 = Vector3.UP  # ...and its up-facing surface normal (half of the roll axis)
var _ground_y: float = 0.0      # ...and its world height, for the look-ahead descent compare
var _trip_t: float = 0.0        # seconds until the next tumble trip (see the tumble_trip_* exports)
var _active_t: float = 0.0      # seconds since enter() — drives ice_max_duration force-standup.

## Impact sound — gates `player.play_ragdoll_impact()`. Cooldown prevents
## multi-contact retriggers, threshold filters trivial bumps. Stream pool
## and player live on player.gd / player_audio.gd.
@export var impact_sound_speed_threshold: float = 3.0
@export var impact_sound_cooldown_msec: int = 80

var _modifiers: Array[SkeletonModifier3D] = []
var _saved_modifier_active: Array[bool] = []

var _active: bool = false
var _saved_tree_active: bool = true
var _saved_collider_disabled: bool = false
var _saved_freeze_modes: Array[int] = []

var _rigid: RigidBody3D = null
var _visual_orig_parent: Node = null
var _visual_orig_xform: Transform3D
var _entry_velocity: Vector3 = Vector3.ZERO
## Velocity sampled at the TOP of the tick, i.e. before this frame's physics step
## resolves any collision. A contact reports after the solver has already killed the
## velocity, so this is the only place the speed the body actually ARRIVED at survives.
var _impact_velocity: Vector3 = Vector3.ZERO
var _settled_t: float = 0.0
## While true, the automatic settle/ice-timeout standups are suppressed and the body
## stays down. Set by the collapse sequence; cleared when the player stands up.
var hold_down: bool = false
## Wall-slam flavor (owner call 2026-09-01): NO automatic standup — the body
## stays down indefinitely until the player presses a wake key (WAKE_ACTIONS).
## Unlike hold_down the manual standup stays reachable; only the settle / ice
## timeouts are suppressed. Set by player.start_wall_slam_wipeout, cleared on exit().
var wake_on_input: bool = false
## Manual ragdoll (dev console toggle / the `ragdoll` bind): no automatic standup, so the
## body stays down until the player asks to get up. Weaker than wake_on_input, which needs
## one of WAKE_ACTIONS — with this the manual standup stays reachable on its
## own (unlike wake_on_input): jump still stands up, and the toggle still exits.
## Set by player.ragdoll_toggle(manual = true); cleared on exit().
var no_auto_standup: bool = false
const WAKE_ACTIONS: Array[StringName] = [&"jump", &"interact", &"crouch",
		&"move_forward", &"move_backward", &"move_left", &"move_right"]
var _prestanding: bool = false
var _squash_t: float = 0.0
var _standup_buffered: bool = false   # jump-out requested inside manual_standup_lockout; fires when it closes
var _squash_anchor_xform: Transform3D
# Wipeout flavor — full-rush-into-wall slam. Caller seeds wipeout with extra
# angular velocity for a violent tumble; player.gd reads is_wipeout() each
# tick to drain the rush meter while it's active. Cleared on exit().
var _wipeout: bool = false
# Cosmetic flavor — rocket-jump out of a slide. Jump press exits INSTANTLY
# with the rigid body's live momentum (no prestandup squash, no standup pop)
# so it reads as airjumping out of the tumble. Cleared on exit().
var _cosmetic: bool = false
# Smooth-exit flavor — a hostile wipeout (e.g. the turtle spin) that should hand the
# knockback momentum back on jump-out instead of the prestandup-squash "hold" + zeroed
# standup pop, so the player flows out of the fling rather than stopping and re-launching.
var _smooth_exit: bool = false
# Slapstick limb sim — non-null only while a slapstick-style ragdoll is active.
# Its presence is also the "don't play the tumble clip" gate in _start_tumble_anim.
var limb_chains: Array = [] # Empty uses the Driller profile.
var _slapstick = null
var _torso_bone: int = -1   # cached pelvis index for the camera-follow point


func set_smooth_exit(v: bool) -> void:
	_smooth_exit = v


func setup(body: CharacterBody3D,
		visual: Node3D,
		driller_tree: AnimationTree,
		skeleton: Skeleton3D,
		body_collider: CollisionShape3D,
		freeze_subtrees: Array = [],
		driller_anim: AnimationPlayer = null) -> void:
	_body = body
	_visual = visual
	_driller_tree = driller_tree
	_driller_anim = driller_anim
	_skeleton = skeleton
	_body_collider = body_collider
	_freeze_subtrees.clear()
	for node in freeze_subtrees:
		if node is Node:
			_freeze_subtrees.append(node)
	_collect_modifiers()


func is_active() -> bool:
	return _active


func is_wipeout() -> bool:
	return _wipeout


## Camera raycast exclude — the ragdoll rigid body is on collision_layer 1
## (same as world geometry) so the third-person collision-clamp raycast
## treats it as a wall and snaps the camera right up against the player,
## producing the "player glitched behind the camera" artifact during
## airborne entries. camera_controller adds this RID to the query exclude
## list whenever ragdoll is active.
func get_rigid_rid() -> RID:
	if _rigid != null and is_instance_valid(_rigid):
		return _rigid.get_rid()
	return RID()


## Live rigid velocity (ZERO when no rigid) - player.play_ragdoll_impact reads it to
## hold the flesh thud until the body is actually coming down ([DIZZY] spin-out).
func get_rigid_velocity() -> Vector3:
	if _rigid != null and is_instance_valid(_rigid):
		return _rigid.linear_velocity
	return Vector3.ZERO


## Wipeout entry — same as enter() but seeds with the caller's chosen linear
## and angular velocity for a violent off-wall tumble, and flags is_wipeout()
## so the rush meter drains while active. Caller is responsible for setting
## player state (weapon stop, input clears) the same way ragdoll_toggle does.
func enter_wipeout(linear_velocity: Vector3, angular_velocity: Vector3) -> void:
	if _active or _skeleton == null:
		return
	# Force the body's velocity to our chosen wipeout vector so enter()'s
	# `_entry_velocity = _body.velocity` capture picks it up.
	_body.velocity = linear_velocity
	enter()
	_wipeout = true
	if _rigid != null and is_instance_valid(_rigid):
		_rigid.angular_velocity = angular_velocity
	# Wipeouts read better tumbling mid-air than as a frozen statue waiting
	# for ground contact, so skip the contact-driven trigger and play the
	# tumble clip immediately. Normal ragdolls still wait for first surface
	# touch (the frozen statue read is intentional there).
	_start_tumble_anim()


## Ice-dash ragdoll entry — mirrors enter_wipeout's setup but DEFERS the
## tumble anim. The frozen entry pose holds for the first few surface
## contacts (ICE_DASH_TUMBLE_CONTACTS) so the player reads as "slipped on
## ice, skidded a moment" before the body actually starts tumbling. Reads as
## a physical loss-of-balance rather than an immediate violent flop.
func enter_ice_dash_wipeout(linear_velocity: Vector3, angular_velocity: Vector3) -> void:
	if _active or _skeleton == null:
		return
	_body.velocity = linear_velocity
	enter()
	_wipeout = true
	if _rigid != null and is_instance_valid(_rigid):
		_rigid.angular_velocity = angular_velocity
	# Defer tumble — _on_rigid_body_entered will count contacts and only fire
	# _start_tumble_anim once the count crosses the threshold.
	_tumble_deferred = true
	_tumble_contact_count = 0


## Cosmetic ragdoll — rocket-jumping out of a slide. Same frozen-pose tumble
## as a wipeout (immediate tumble anim, caller-seeded spin), but purely for
## show: pressing jump at ANY point exits instantly with the rigid body's
## live momentum via _exit_preserving_momentum, reading as an airjump out of
## the tumble. Caller sets the body's velocity (the RJ launch) before calling.
func enter_cosmetic(angular_velocity: Vector3) -> void:
	if _active or _skeleton == null:
		return
	enter()
	_cosmetic = true
	if _rigid != null and is_instance_valid(_rigid):
		_rigid.angular_velocity = angular_velocity
		# Basketball restitution — cosmetic-only (the material is rebuilt fresh on
		# every enter(), so this can't leak into other ragdoll flavors). Only the
		# bounce is overridden; the friction enter() set is shared with every flavor.
		_rigid.physics_material_override.bounce = cosmetic_bounce
	# Mid-air launch — frozen statue reads wrong flying off a rocket, so
	# tumble immediately like a wipeout.
	_start_tumble_anim()


func toggle() -> void:
	if _active:
		exit()
	else:
		enter()


func enter() -> void:
	if _active or _skeleton == null:
		return
	_active = true

	_entry_velocity = _body.velocity
	_body.velocity = Vector3.ZERO

	# Freeze animation so the pose locks at the trigger frame.
	if _driller_tree != null:
		_saved_tree_active = _driller_tree.active
		_driller_tree.active = false
	_saved_modifier_active.clear()
	for m in _modifiers:
		_saved_modifier_active.append(m.active)
		m.active = false

	# Park weapons / other subsystems while ragdolling.
	_saved_freeze_modes.clear()
	for node in _freeze_subtrees:
		_saved_freeze_modes.append(node.process_mode)
		node.process_mode = Node.PROCESS_MODE_DISABLED

	# Build rigid body at the player's current world transform.
	var body_xform: Transform3D = _body.global_transform
	_rigid = RigidBody3D.new()
	_rigid.name = "FrozenRagdollBody"
	_rigid.mass = rigid_mass
	_rigid.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	_rigid.linear_damp = rigid_linear_damp
	_rigid.gravity_scale = rigid_gravity_scale
	_rigid.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	_rigid.angular_damp = rigid_angular_damp
	_rigid.collision_layer = ragdoll_layer
	_rigid.collision_mask = ragdoll_mask
	# Surface response. Built fresh on every enter(), so enter_cosmetic can retune the
	# bounce on this instance without leaking into the next ragdoll.
	var surface_mat := PhysicsMaterial.new()
	surface_mat.friction = rigid_friction
	surface_mat.bounce = rigid_bounce
	_rigid.physics_material_override = surface_mat
	# Contact monitoring so we can switch from frozen pose → Ragdoll_Tumble
	# anim on first surface touch.
	_rigid.contact_monitor = true
	_rigid.max_contacts_reported = 1
	_tumble_started = false
	_tumble_deferred = false
	_tumble_contact_count = 0
	_tumble_defer_t = 0.0
	_cosmetic = false
	_slapstick = null
	_touched_ice = false
	_on_slope = false
	_ground_hit = false
	_ground_normal = Vector3.UP
	_trip_t = tumble_trip_interval
	_active_t = 0.0
	_prestanding = false
	_settled_t = 0.0
	_squash_t = 0.0
	_standup_buffered = false
	_rigid.body_entered.connect(_on_rigid_body_entered)
	_body.get_parent().add_child(_rigid)
	_rigid.global_transform = body_xform

	# Compound capsule collider from current skeleton bone poses.
	_build_capsule_compound(body_xform)

	# Disable player's own collider so it doesn't fight the rigid body.
	if _body_collider != null:
		_saved_collider_disabled = _body_collider.disabled
		_body_collider.disabled = true

	# Reparent the visual mesh so it tumbles with the rigid body.
	_visual_orig_parent = _visual.get_parent()
	_visual_orig_xform = _visual.transform
	var visual_world: Transform3D = _visual.global_transform
	_visual.reparent(_rigid, false)
	_visual.global_transform = visual_world

	# Apply the entry momentum so it actually tumbles forward.
	_rigid.linear_velocity = _entry_velocity * entry_velocity_scale
	# Seed the arrival vector — a body that spawns already overlapping the floor
	# reports its first contact before tick() has sampled anything.
	_impact_velocity = _rigid.linear_velocity

	# Slapstick style — seed the limb sim from the captured pose + entry momentum.
	# It replaces the Ragdoll_Tumble clip (see _start_tumble_anim's gate); the rigid
	# body machinery above is shared by both styles unchanged. Gravity matches the
	# rigid's own (default_gravity x rigid_gravity_scale) so limbs go weightless
	# relative to the body in free fall and droop under the same pull on ground.
	if style == RagdollStyle.SLAPSTICK:
		_slapstick = _SlapstickSimClass.new()
		if not limb_chains.is_empty(): _slapstick.chain_defs = limb_chains
		var grav: float = float(ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)) * rigid_gravity_scale
		_slapstick.start(_skeleton, _rigid.linear_velocity, grav, ragdoll_mask, _rigid.get_rid(), _body.get_rid())


## Move the live rigid body to `pos`, killing its momentum. Used by the collapse
## sequence's black-frame teleport — moving only the CharacterBody would leave the
## VISIBLE ragdoll behind at the collapse point, since the body follows the rigid, not
## the other way around.
func teleport_to(pos: Vector3) -> void:
	if _rigid == null or not is_instance_valid(_rigid):
		return
	var x: Transform3D = _rigid.global_transform
	x.origin = pos
	_rigid.global_transform = x
	_rigid.linear_velocity = Vector3.ZERO
	_rigid.angular_velocity = Vector3.ZERO
	if _body and is_instance_valid(_body):
		_body.global_position = pos


func exit() -> void:
	if not _active:
		return
	_active = false

	var rigid_world: Transform3D = _body.global_transform
	var rigid_rid: RID = RID()
	if _rigid != null:
		rigid_world = _rigid.global_transform
		rigid_rid = _rigid.get_rid()
	# [RAGDOLL-STANDUP-CLEAR] Read the torso BEFORE the visual is reparented below - after that
	# the skeleton's global transform is relative to the body again and the pelvis no longer
	# says where the tumble ended.
	var standup_at: Vector3 = _torso_world(rigid_world.origin) if standup_at_torso else rigid_world.origin

	# Restore visual to its original parent and local transform.
	if _visual != null and _visual_orig_parent != null:
		_visual.reparent(_visual_orig_parent, false)
		_visual.transform = _visual_orig_xform

	# Stop the tumble anim so the AnimationTree can drive the rig again on exit.
	if _tumble_started and _driller_anim != null and _driller_anim.is_playing():
		_driller_anim.stop()
	_tumble_started = false
	# Drop the slapstick limb sim — the reactivated AnimationTree overwrites the
	# sim's bone poses on its next update, same as it overwrites the tumble clip's.
	_slapstick = null

	if _rigid != null:
		if _rigid.body_entered.is_connected(_on_rigid_body_entered):
			_rigid.body_entered.disconnect(_on_rigid_body_entered)
		_rigid.queue_free()
		_rigid = null

	# Snap CharacterBody3D to where the body ended up (XZ only; preserve Y).
	# [RAGDOLL-STANDUP-CLEAR] ...the TORSO's XZ, not the rigid origin's - see standup_at_torso.
	_body.global_position = Vector3(standup_at.x, _body.global_position.y, standup_at.z)
	# Standup pop — short upward kick so the player visibly recovers off the
	# ground rather than spawning idle on it. Normal gravity / movement
	# resumes immediately and brings them back down.
	_body.velocity = Vector3(0.0, standup_pop_velocity, 0.0)
	# [STANDUP-STEER] ...steered by the held WASD. The two momentum-handing exits
	# (_exit_preserving_momentum / _exit_escaping_knockback) run through here too: the
	# first overwrites velocity afterwards, the second keeps the pop and so keeps this.
	if standup_hop_steer_speed > 0.0 and _body.has_method("ragdoll_standup_steer_dir"):
		_body.velocity += _body.ragdoll_standup_steer_dir() * standup_hop_steer_speed
	_settled_t = 0.0
	_prestanding = false
	_standup_buffered = false

	if _body_collider != null:
		_body_collider.disabled = _saved_collider_disabled
	# [RAGDOLL-STANDUP-CLEAR] With the capsule back on, push it clear of anything it overlaps
	# (the rigid is queue_freed above but still in the space this frame - excluded by rid).
	_depenetrate_standup(rigid_rid)
	for i in _modifiers.size():
		if i < _saved_modifier_active.size():
			_modifiers[i].active = _saved_modifier_active[i]
	_saved_modifier_active.clear()
	if _driller_tree != null:
		_driller_tree.active = _saved_tree_active
	for i in _freeze_subtrees.size():
		if i < _saved_freeze_modes.size():
			_freeze_subtrees[i].process_mode = _saved_freeze_modes[i] as Node.ProcessMode
	_saved_freeze_modes.clear()
	_wipeout = false
	wake_on_input = false
	_cosmetic = false
	_smooth_exit = false

	# Held-input rehydration — actions held continuously through the ragdoll
	# (e.g. shift+W during a wipeout) lost their press-edge events to the
	# ragdoll input gate, so their dependent state (drill firing, backpedal,
	# lance guard) didn't auto-resume on standup. on_ragdoll_exit polls the
	# current input state and re-fires anything still held.
	if _body != null and _body.has_method("on_ragdoll_exit"):
		_body.on_ragdoll_exit()


func tick(_delta: float) -> void:
	if not _active or _rigid == null or not is_instance_valid(_rigid):
		return
	# Arrival velocity, sampled before this frame's physics step resolves any
	# collision — see _impact_velocity.
	_impact_velocity = _rigid.linear_velocity
	# Force-advance the AnimationPlayer manually — the AnimationTree is set
	# inactive during ragdoll, which can leave the player's playback stuck
	# (the tree was driving it). Calling advance() each frame guarantees the
	# Ragdoll_Tumble clip we play()ed actually progresses.
	if _tumble_started and _driller_anim != null and _driller_anim.is_playing():
		_driller_anim.advance(_delta)
	# Camera-follow: XZ snaps to the rigid body (so horizontal travel / skids
	# read instantly), Y lags via exponential lerp so the bounce-jitter from
	# the tumble doesn't whip the camera up and down. Slow vertical motion
	# (gravity drop, cliff fall) still catches up within ~1/rate seconds.
	# XZ tracks the TORSO, not the rigid body's origin. The origin is a point
	# rigidly attached at the entry pose (roughly the feet); as the body tumbles
	# it ORBITS the center of mass at ~1 m radius, so following it whipped the
	# camera around and threw the ragdoll out of frame. The pelvis bone is the
	# stable "centerish of the body" point the camera should sit on. Y keeps the
	# rigid origin + exponential lerp — it's already filtered, and exit() reads
	# body Y for the standup, so the ground-level meaning must not change.
	var rp: Vector3 = _rigid.global_position
	var track: Vector3 = _torso_world(rp)
	var t: float = 1.0 - exp(-camera_y_follow_rate * _delta)
	var smooth_y: float = lerp(_body.global_position.y, rp.y, t)
	_body.global_position = Vector3(track.x, smooth_y, track.z)

	# Slapstick limb sim — steps on the physics clock alongside the rigid body.
	# Frozen during the prestandup squash (the squash manually drives the visual
	# transform; limbs holding their last pose reads as the body gathering itself).
	# The rigid speeds gate the sim's settle regime (heavy damping, rest contacts).
	if _slapstick != null and not _prestanding:
		_slapstick.step(_delta, _rigid.linear_velocity.length(), _rigid.angular_velocity.length())

	# Ground probe + tumble shaping. Runs BEFORE every early return below, so a manual
	# or held-down ragdoll tumbles the same way one on the settle path does.
	_probe_ground()
	if not _prestanding:
		_shape_tumble(_delta)

	# Auto-end: accumulate time-below-thresholds and kick off the prestandup
	# squash once the rigid body has been quiet long enough.
	if _prestanding:
		_tick_prestandup_squash(_delta)
		return
	_active_t += _delta
	# Deferred-tumble timer fallback — if the contact count never crosses
	# ICE_DASH_TUMBLE_CONTACTS (e.g. ice-fall lands flat with no bounces),
	# fire the tumble after TUMBLE_DEFER_MAX seconds regardless. Without
	# this, the body would freeze in the entry pose until settle.
	if _tumble_deferred and not _tumble_started:
		_tumble_defer_t += _delta
		if _tumble_defer_t >= TUMBLE_DEFER_MAX:
			_start_tumble_anim()
	# HOLD DOWN — the collapse ("passed out") sequence pins the body until the sequence
	# itself releases it. Placed ABOVE the manual standup so it blocks THAT too: the whole
	# point is that the player can't mash their way out of the blackout. Every standup
	# path below is unreachable while this is set.
	if hold_down:
		_settled_t = 0.0
		return
	# Manual standup — pressing jump or Shift during ragdoll force-fires the
	# prestandup squash so the player can get up early instead of waiting
	# for the body to settle. Cosmetic ragdolls skip the squash entirely and
	# exit with the rigid body's live momentum (airjump-out read).
	# Gated by manual_standup_lockout: a press inside the window is latched and
	# fires the same exit the tick the window closes (buffered, never dropped).
	# Shift (propellor) works on its own, without any held movement direction.
	if Input.is_action_just_pressed("jump") or Input.is_action_just_pressed("propellor") or (wake_on_input and _wake_pressed()):
		_standup_buffered = true
	if _standup_buffered and _active_t >= manual_standup_lockout:
		_standup_buffered = false
		if _cosmetic:
			_exit_preserving_momentum()   # keep the knockback momentum, no squash-hold
		elif _smooth_exit:
			_exit_escaping_knockback()    # drop the horizontal fling — jumping out escapes the shove
		else:
			_start_prestandup_squash()
		return
	# [MIN-RAGDOLL 2026-09-08] manual_standup_lockout is a MINIMUM TIME DOWN, not just a
	# manual-jump-out gate (owner: "increase minimum ragdoll duration to 1s"). Raising it to
	# 1.0 exposed that the AUTOMATIC paths below never respected it: probe-caught standing the
	# body up on the settle at 0.84 s, so the floor the manual path enforced did not exist.
	# Applied to the auto triggers only, and as a refusal rather than an early return, so
	# _settled_t keeps accumulating underneath and the body stands the instant it is allowed.
	var min_hold: bool = _active_t < manual_standup_lockout
	# Wall-slam / manual toggle: no settle / ice timeout — down until a wake key
	# or jump (above).
	if wake_on_input or no_auto_standup:
		_settled_t = 0.0
		return
	# Ice timeout — if the body's been ragdolling on ice for ice_max_duration,
	# force the standup regardless of motion. Catches the case where ice
	# friction is so low the body never angularly settles either.
	if _touched_ice and _active_t >= ice_max_duration and not min_hold:
		_start_prestandup_squash()
		return
	var lv: float = _rigid.linear_velocity.length()
	var av: float = _rigid.angular_velocity.length()
	var lv_thresh: float = settle_speed_threshold
	var av_thresh: float = settle_angular_threshold
	if _touched_ice:
		lv_thresh *= ice_settle_speed_mult
		av_thresh *= ice_settle_angular_mult
	# Slope hold — see the slope_settle_* exports. Ice and slope can both apply (an icy
	# ramp): the ice multipliers are large enough that the product still reads as "let it
	# go", which is right — an ice slide should end, not be held down twice over.
	if _on_slope and _active_t < slope_max_duration:
		lv_thresh *= slope_settle_speed_mult
		av_thresh *= slope_settle_angular_mult
	if lv < lv_thresh and av < av_thresh:
		_settled_t += _delta
		if _settled_t >= settle_duration and not min_hold:
			_start_prestandup_squash()
	else:
		_settled_t = 0.0


## Ground under the tumbling rigid: is it there, which way does it face, and does the
## terrain fall away nearby. A downward ray, not the contact normals: a compound of
## capsules resting on an edge reports contact normals that have nothing to do with the
## surface it will slide down, and reading contacts would mean raising
## max_contacts_reported, which also changes how fast _on_rigid_body_entered's count
## reaches ICE_DASH_TUMBLE_CONTACTS.
func _probe_ground() -> void:
	var space: PhysicsDirectSpaceState3D = _rigid.get_world_3d().direct_space_state
	# Cast from the PELVIS, not the rigid's origin — that origin is a point pinned at the
	# entry pose (roughly the feet) which orbits the center of mass as the body tumbles,
	# so it spends part of every roll underneath the floor, where a downward ray sees
	# nothing. The pelvis stays inside the body.
	var from: Vector3 = _torso_world(_rigid.global_position)
	var q := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * slope_probe_distance)
	q.collision_mask = ragdoll_mask
	q.exclude = [_rigid.get_rid()]
	var hit: Dictionary = GlanceSpaceQuery.intersect_ray(space, q)
	if hit.is_empty():
		_ground_hit = false
		_on_slope = false
		return
	_ground_hit = true
	var n: Vector3 = hit["normal"]
	# Face the normal up — a ray reports either side depending on how it entered.
	_ground_normal = n if n.y >= 0.0 else -n
	_ground_y = (hit["position"] as Vector3).y
	_on_slope = _ground_normal.y < cos(deg_to_rad(slope_settle_min_deg)) or _terrain_descends_near(from)
	_apply_surface_friction()


## Swap the rigid's friction to match the terrain under it. RigidBody3D listens to its
## PhysicsMaterial's `changed` signal, so writing the property is enough — no need to
## rebuild the material. Guarded on an actual change so it isn't re-emitted every tick.
func _apply_surface_friction() -> void:
	var mat: PhysicsMaterial = _rigid.physics_material_override
	if mat == null:
		return
	var want: float = slope_friction if _on_slope else rigid_friction
	if not is_equal_approx(mat.friction, want):
		mat.friction = want


## Second half of the slope test: does the ground fall away anywhere near the body?
## This is what sees a staircase — see the slope_lookahead exports.
func _terrain_descends_near(from: Vector3) -> bool:
	# The same angle the normal test uses, expressed as a drop over the look-ahead run, so
	# `slope_settle_min_deg` stays the single definition of "steep enough to count".
	var drop_needed: float = slope_lookahead * tan(deg_to_rad(slope_settle_min_deg))
	var space: PhysicsDirectSpaceState3D = _rigid.get_world_3d().direct_space_state
	for i in 8:
		var a: float = TAU * float(i) / 8.0
		var probe: Vector3 = from + Vector3(cos(a), 0.0, sin(a)) * slope_lookahead
		var q := PhysicsRayQueryParameters3D.create(probe, probe + Vector3.DOWN * slope_lookahead_depth)
		q.collision_mask = ragdoll_mask
		q.exclude = [_rigid.get_rid()]
		var hit: Dictionary = GlanceSpaceQuery.intersect_ray(space, q)
		if hit.is_empty():
			return true   # nothing under the next stride in that direction — a ledge
		if _ground_y - (hit["position"] as Vector3).y > drop_needed:
			return true
	return false


## Shape the tumble. See the tumble_* exports for why a single rigid needs this at all.
## Two independent parts: the trips (only while sliding along the ground) and the spin cap
## (always, mid-air included, so an entry corkscrew can't blur either).
func _shape_tumble(dt: float) -> void:
	var av: Vector3 = _rigid.angular_velocity
	if _ground_hit and _on_slope and tumble_trip_spin > 0.0:
		var v: Vector3 = _rigid.linear_velocity
		# Travel along the surface, with the into-surface component projected out.
		var along: Vector3 = v - _ground_normal * v.dot(_ground_normal)
		var speed: float = along.length()
		if speed < tumble_min_slide_speed:
			_trip_t = tumble_trip_interval
		else:
			_trip_t -= dt
			if _trip_t <= 0.0:
				_trip_t = tumble_trip_interval + randf_range(-tumble_trip_jitter, tumble_trip_jitter)
				var dir: Vector3 = along / speed
				# The axis a wheel rolling in `dir` would turn about.
				av += _ground_normal.cross(dir).normalized() * tumble_trip_spin
				# Lift so the flip has room to happen, paid for out of the slide — a catch
				# that cost nothing would let the body hop downhill forever.
				_rigid.linear_velocity = v - along * tumble_trip_speed_cost + _ground_normal * tumble_trip_lift
	var spin: float = av.length()
	if spin > tumble_spin_max:
		av *= tumble_spin_max / spin
	_rigid.angular_velocity = av


func _wake_pressed() -> bool:
	for a in WAKE_ACTIONS:
		if Input.is_action_just_pressed(a):
			return true
	return false


# Momentum-preserving exit — cosmetic (slide-rocketjump) ragdoll jump-out.
# Hands the rigid body's live velocity AND Y back to the CharacterBody3D:
# exit() alone would zero velocity into the standup pop and leave the body
# at the camera-lagged Y (the tick's Y follow is an exponential lerp that
# trails the rigid during fast flight). Notifies the body afterward so it
# can sell the airjump read (anim + sfx) without touching velocity.
func _exit_preserving_momentum() -> void:
	if not _active:
		return
	var keep_vel: Vector3 = Vector3.ZERO
	var keep_y: float = _body.global_position.y
	if _rigid != null and is_instance_valid(_rigid):
		keep_vel = _rigid.linear_velocity
		keep_y = _rigid.global_position.y
	exit()
	_body.global_position.y = keep_y
	_body.velocity = keep_vel
	if _body != null and _body.has_method("on_cosmetic_ragdoll_jumpout"):
		_body.on_cosmetic_ragdoll_jumpout()


# Knockback-escaping exit — turtle-spin ragdoll jump-out. Unlike the cosmetic
# momentum-preserving exit above, this DROPS the horizontal fling: pressing jump
# is meant to escape the shove, not carry it. exit() already zeroes horizontal
# velocity and applies standup_pop_velocity upward, so the player pops up under
# their own control; we only re-sync Y to the rigid's real height (the tick's Y
# follow lags during the fling) so they don't teleport up or down on standup.
func _exit_escaping_knockback() -> void:
	if not _active:
		return
	var keep_y: float = _body.global_position.y
	if _rigid != null and is_instance_valid(_rigid):
		keep_y = _rigid.global_position.y
	exit()
	_body.global_position.y = keep_y


## [RAGDOLL-STANDUP-CLEAR] Resolve any overlap the standup capsule has with the world before
## the first move_and_slide: a zero-length body_test_motion with `recovery_as_collision` reports
## the recovery the server would apply as its travel, and we apply it ourselves, repeating until
## it reports nothing (Jolt recovers a fraction of the penetration per call). The result is the
## nearest clear pose, which is what a body standing up against a wall wants; standing INSIDE
## one and leaving it to move_and_slide is what got the player stuck.
func _depenetrate_standup(exclude_rid: RID) -> void:
	standup_depenetration = Vector3.ZERO
	if standup_depenetrate_iters <= 0 or _body_collider == null or _body_collider.disabled:
		return
	var params := PhysicsTestMotionParameters3D.new()
	params.motion = Vector3.ZERO
	params.recovery_as_collision = true
	if exclude_rid.is_valid():
		params.exclude_bodies = [exclude_rid]
	var result := PhysicsTestMotionResult3D.new()
	for i in standup_depenetrate_iters:
		params.from = _body.global_transform
		if not PhysicsServer3D.body_test_motion(_body.get_rid(), params, result):
			break
		var travel: Vector3 = result.get_travel()
		if travel.length_squared() < 0.00000001:
			break
		_body.global_position += travel
		standup_depenetration += travel


## Public torso position for callers outside the controller (player_fx centres the
## ragdoll blood splat on it). Falls back to the CharacterBody while no rigid exists.
func get_torso_position() -> Vector3:
	if _rigid != null and is_instance_valid(_rigid):
		return _torso_world(_rigid.global_position)
	return _body.global_position


## World position of the ragdoll's torso (pelvis bone) — the stable point to
## frame the camera on while the body tumbles. Falls back to the passed rigid
## origin before the skeleton exists.
func _torso_world(fallback: Vector3) -> Vector3:
	if _skeleton == null or not is_instance_valid(_skeleton):
		return fallback
	if _torso_bone < 0:
		_torso_bone = _skeleton.find_bone("pelvis")
		if _torso_bone < 0:
			return fallback
	return (_skeleton.global_transform * _skeleton.get_bone_global_pose(_torso_bone)).origin


# ─── Build helpers ──────────────────────────────────────────────────────────

func _build_capsule_compound(body_xform: Transform3D) -> void:
	var body_inv: Transform3D = body_xform.affine_inverse()
	var skel_world: Transform3D = _skeleton.global_transform
	for bone_name in _CapsuleRadiusByBone:
		var bone_idx: int = _skeleton.find_bone(bone_name)
		if bone_idx == -1:
			continue
		var pose: Transform3D = skel_world * _skeleton.get_bone_global_pose(bone_idx)
		var head: Vector3 = pose.origin
		var tail: Vector3 = _bone_tail_world(bone_idx, pose)
		var length: float = (tail - head).length()
		if length < bone_length_min:
			continue
		var radius: float = _CapsuleRadiusByBone[bone_name]
		var cap := CapsuleShape3D.new()
		cap.radius = radius
		cap.height = maxf(length, radius * 2.0 + 0.02)
		var cs := CollisionShape3D.new()
		cs.shape = cap
		var mid_world: Vector3 = (head + tail) * 0.5
		var dir: Vector3 = (tail - head).normalized()
		var capsule_basis: Basis = _capsule_basis_for_axis(dir)
		var world_xform := Transform3D(capsule_basis, mid_world)
		cs.transform = body_inv * world_xform
		_rigid.add_child(cs)


func _bone_tail_world(bone_idx: int, head_pose: Transform3D) -> Vector3:
	var skel_world: Transform3D = _skeleton.global_transform
	var children: Array[int] = []
	for i in _skeleton.get_bone_count():
		if _skeleton.get_bone_parent(i) == bone_idx:
			children.append(i)
	if children.size() > 0:
		var avg := Vector3.ZERO
		for ci in children:
			var cp: Transform3D = skel_world * _skeleton.get_bone_global_pose(ci)
			avg += cp.origin
		return avg / float(children.size())
	# Tip bone (head, feet): extrude along the bone's local +Y a short distance.
	return head_pose.origin + head_pose.basis.y.normalized() * 0.15


func _capsule_basis_for_axis(axis: Vector3) -> Basis:
	# CapsuleShape3D extends along +Y. Build a basis whose Y axis aligns with `axis`.
	var y: Vector3 = axis.normalized()
	var x_ref: Vector3 = Vector3.UP
	if absf(y.dot(x_ref)) > 0.95:
		x_ref = Vector3.FORWARD
	var x: Vector3 = (x_ref - y * y.dot(x_ref)).normalized()
	var z: Vector3 = x.cross(y).normalized()
	return Basis(x, y, z)


# ─── Prestandup squash ──────────────────────────────────────────────────────

func _start_prestandup_squash() -> void:
	if _prestanding:
		return
	_prestanding = true
	if _visual == null or not is_instance_valid(_visual):
		exit()
		return
	# Freeze the rigid body so it doesn't drift while we manually drive the
	# visual's transform for the world-Y squash.
	if _rigid != null and is_instance_valid(_rigid):
		_rigid.freeze = true
	_squash_anchor_xform = _visual.global_transform
	_squash_t = 0.0
	# Sound leads the standup — fires at squash start so the pop lands on top
	# of the audio rather than after it.
	_play_standup_sound()


func _tick_prestandup_squash(delta: float) -> void:
	if _visual == null or not is_instance_valid(_visual):
		exit()
		return
	_squash_t += delta / maxf(prestandup_squash_in, 0.001)
	var s: float = clampf(_squash_t, 0.0, 1.0)
	# Ease-out quadratic — deepest squash arrives faster than linear.
	var eased: float = 1.0 - (1.0 - s) * (1.0 - s)
	var y_scale: float = lerpf(1.0, prestandup_squash_y, eased)
	var xz_scale: float = lerpf(1.0, prestandup_squash_xz, eased)
	# Build a world-axis-aligned non-uniform scale and compose it on the
	# LEFT of the anchor basis. Left-multiplying a scale means the scale is
	# applied in the parent (world) frame, so Y always compresses toward the
	# horizon regardless of how the tumbled body ended up oriented.
	var world_scale: Basis = Basis.IDENTITY.scaled(Vector3(xz_scale, y_scale, xz_scale))
	var new_basis: Basis = world_scale * _squash_anchor_xform.basis
	_visual.global_transform = Transform3D(new_basis, _squash_anchor_xform.origin)
	if s >= 1.0:
		exit()


# ─── Contact-driven tumble anim ─────────────────────────────────────────────

func _on_rigid_body_entered(_other: Node) -> void:
	_try_play_impact_sound()
	# Bounce blood (docs/blood_splatter_plan.md) — player_fx owns the gating.
	if _rigid != null and is_instance_valid(_rigid) and _body != null and _body.has_method("on_ragdoll_contact_blood"):
		# Both speeds go over: the post-collision one the bounce splat has always used,
		# and the pre-collision arrival vector, which is what grades the impact splat —
		# by contact time the solver has taken the speed a hard landing arrived with.
		_body.on_ragdoll_contact_blood(_rigid.linear_velocity.length(), _impact_velocity)
	# Deferred-tumble mode (ice-dash): count contacts, defer tumble until the
	# threshold. Once tumble has started, _start_tumble_anim is idempotent.
	if _tumble_deferred and not _tumble_started:
		_tumble_contact_count += 1
		if _tumble_contact_count >= ICE_DASH_TUMBLE_CONTACTS:
			_start_tumble_anim()
	else:
		_start_tumble_anim()
	if _other != null and _other.is_in_group("ice"):
		_touched_ice = true


# Public alias for _start_tumble_anim — same idempotent behavior. Used by
# callers (e.g. ground-landing ragdolls) that need to force tumble start
# because the rigid body already overlaps the floor at spawn, so the
# body_entered signal would never fire.
func start_tumble_now() -> void:
	_start_tumble_anim()


## Toggle the deferred-tumble flag from outside enter_ice_dash_wipeout. Used
## by start_ragdoll_from_fall which calls enter() directly (no wipeout
## velocity) but still wants the funny frozen-pose hold before tumbling.
func set_tumble_deferred(deferred: bool) -> void:
	_tumble_deferred = deferred
	if deferred:
		_tumble_contact_count = 0
		_tumble_defer_t = 0.0


# Idempotent — first caller plays Ragdoll_Tumble (looped), later calls no-op.
# Wipeout fires this on entry so the player is already tumbling mid-air;
# normal ragdolls fire it on first surface contact via _on_rigid_body_entered.
func _start_tumble_anim() -> void:
	if _tumble_started:
		return
	# Slapstick style — the limb sim IS the tumble; never play the canned clip.
	# Marking _tumble_started keeps the contact/defer machinery idempotent.
	if _slapstick != null:
		_tumble_started = true
		return
	if _driller_anim == null or not _driller_anim.has_animation(_tumble_anim_name):
		_tumble_started = true  # don't keep retrying every contact
		return
	_tumble_started = true
	# Force loop on the clip in case the import doesn't set it.
	var anim: Animation = _driller_anim.get_animation(_tumble_anim_name)
	if anim != null and anim.loop_mode == Animation.LOOP_NONE:
		anim.loop_mode = Animation.LOOP_LINEAR
	# Stop any in-flight animation first so play() doesn't get rejected by
	# stale playback state left over from when the AnimationTree was driving
	# the player. Without this, .play() can silently no-op.
	_driller_anim.stop()
	_driller_anim.play(_tumble_anim_name)
	_driller_anim.advance(0.0)  # force initial tick so playback state flushes


func _try_play_impact_sound() -> void:
	if _rigid == null or not is_instance_valid(_rigid):
		return
	if _body == null or not _body.has_method("play_ragdoll_impact"):
		return
	_body.play_ragdoll_impact(_rigid.linear_velocity.length(),
			impact_sound_speed_threshold,
			impact_sound_cooldown_msec)


func _play_standup_sound() -> void:
	if _body != null and _body.has_method("play_ragdoll_standup"):
		_body.play_ragdoll_standup()


# ─── Helpers ────────────────────────────────────────────────────────────────

func _collect_modifiers() -> void:
	_modifiers.clear()
	if _skeleton != null:
		_walk_modifiers(_skeleton)


func _walk_modifiers(node: Node) -> void:
	for child in node.get_children():
		if child is SkeletonModifier3D:
			_modifiers.append(child)
		_walk_modifiers(child)
