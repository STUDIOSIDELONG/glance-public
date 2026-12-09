extends RefCounted
## [ENEMY-MANAGER-V2] Significance tiers for every entity EntityCull manages
## (the "perf_cullable" group: enemies, NPCs, props). EntityCull owns the scan
## and the root's own processing; this decides each entity's tier and applies
## what the tier costs below the root, which v1 never touched (v1 switched
## only the root's _process/_physics_process, so a culled entity's
## AnimationTree, skeleton and child scripts kept running).
##
##   FULL     within FULL_RADIUS of any player, or on the local screen: nothing
##            changes, the entity plays exactly as v1.
##   REDUCED  off-screen and beyond FULL_RADIUS, still inside its cull distance:
##            its animation mixers advance at REDUCED_ANIM_HZ instead of every
##            frame (same total time, so attack timing and root motion keep
##            up). Its AI keeps its own rate; perf_tier = 1 lets it drop
##            cosmetic work as before.
##   FROZEN   beyond its cull distance (v1's culled set): every scripted node
##            and mixer under the root stops too, and resumes exactly as it was.
##
## Entity-agnostic: anything that joins "perf_cullable" gets it, no feature
## edit. MP: distance is the nearest player of all (EntityCull's snapshot); the
## screen test is the local camera only, so a peer's enemy that is near a remote
## player stays FULL by distance. Visual-rate state only, nothing synced.

const TIER_FULL := 0
const TIER_REDUCED := 1
const TIER_FROZEN := 2

## Inside this, always FULL: covers the Orbgun's lock reach (weapon_orbgun.gd
## lock_range) with a margin, so anything you can lock or melee plays at full rate.
const FULL_RADIUS := 40.0
## An entity counts as on screen when a sphere this big round its origin
## (lifted to chest height) touches the camera frustum.
const SCREEN_RADIUS := 3.0
const SCREEN_LIFT := 1.0
## Off-screen animation rate in the REDUCED tier.
const REDUCED_ANIM_HZ := 15.0

const META_TIER := &"perf_sig"
const META_SAVED := &"perf_sig_saved"     # FROZEN: [[node, process, physics, mixer_active], ...]
const META_MIXERS := &"perf_sig_mixers"   # REDUCED: [[mixer, callback_mode_process], ...]
const META_EXIT_HOOK := &"perf_sig_exit_hook"   # set while the entity's tree_exiting resets it (see apply)
## [SIG-STALE-GUARD 2026-12-08] debug switch: print once per stale mixer advance() drops (one freed under a REDUCED
## entity without the entity leaving the tree, e.g. a model swap). Off: dropped silently.
const SIG_DEBUG_DROPS := false

var _reduced := {}          # mixer instance id -> mixer (advanced by advance())
var _acc := 0.0


func tier_of(entity: Node3D, dist_sq: float, cull_sq: float, planes: Array[Plane]) -> int:
	if dist_sq > cull_sq:
		return TIER_FROZEN
	if dist_sq <= FULL_RADIUS * FULL_RADIUS:
		return TIER_FULL
	if planes.is_empty():
		return TIER_FULL          # no camera: never guess off-screen
	var c := entity.global_position + Vector3.UP * SCREEN_LIFT
	for pl in planes:
		if pl.distance_to(c) > SCREEN_RADIUS:
			return TIER_REDUCED
	return TIER_FULL


## Moves an entity to `tier`, undoing the old tier's changes first. Write on
## change only.
func apply(entity: Node, tier: int) -> void:
	var old := int(entity.get_meta(META_TIER, TIER_FULL))
	if old == tier:
		return
	if old == TIER_FROZEN:
		_thaw(entity)
	elif old == TIER_REDUCED:
		_full_rate(entity)
	if tier == TIER_FROZEN:
		_freeze(entity)
	elif tier == TIER_REDUCED:
		_reduce(entity)
	entity.set_meta(META_TIER, tier)
	# [SIG-STALE-GUARD] an entity leaving the tree (death, despawn, pool return, map travel) goes back to FULL
	# first, so no mixer of it stays in _reduced and a pooled respawn re-enters untouched; the scan re-tiers it.
	if tier != TIER_FULL and not entity.has_meta(META_EXIT_HOOK):
		entity.set_meta(META_EXIT_HOOK, true)
		entity.tree_exiting.connect(_on_entity_exiting.bind(entity), CONNECT_ONE_SHOT)


func _on_entity_exiting(entity: Node) -> void:
	entity.remove_meta(META_EXIT_HOOK)
	apply(entity, TIER_FULL)


## Advances REDUCED mixers; EntityCull calls it every process frame.
func advance(delta: float) -> void:
	if _reduced.is_empty():
		return
	_acc += delta
	if _acc < 1.0 / REDUCED_ANIM_HZ:
		return
	var step := _acc
	_acc = 0.0
	for id in _reduced.keys():
		# Untyped first: assigning a freed object to a typed var throws before is_instance_valid can see it.
		var v: Variant = _reduced[id]
		if not is_instance_valid(v):
			_reduced.erase(id)
			if SIG_DEBUG_DROPS:
				print("[entity_significance] dropped a freed mixer (id %d)" % id)
			continue
		var m := v as AnimationMixer
		if m.active and m.is_inside_tree():
			m.advance(step)


func _reduce(entity: Node) -> void:
	var saved: Array = []
	for n in entity.find_children("*", "AnimationMixer", true, false):
		var m := n as AnimationMixer
		if m.callback_mode_process == AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL:
			continue              # already driven by its owner
		saved.append([m, m.callback_mode_process])
		m.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
		_reduced[m.get_instance_id()] = m
	entity.set_meta(META_MIXERS, saved)


func _full_rate(entity: Node) -> void:
	for e: Array in entity.get_meta(META_MIXERS, []):
		var v: Variant = e[0]   # untyped: a freed mixer must reach the validity test, not a typed assignment
		if is_instance_valid(v):
			var m := v as AnimationMixer
			_reduced.erase(m.get_instance_id())
			m.callback_mode_process = e[1]
	entity.remove_meta(META_MIXERS)


func _freeze(entity: Node) -> void:
	var saved: Array = []
	for n in entity.find_children("*", "", true, false):
		if n is AnimationMixer:
			saved.append([n, false, false, n.active])
			n.active = false
		elif n.get_script() != null and (n.is_processing() or n.is_physics_processing()):
			saved.append([n, n.is_processing(), n.is_physics_processing(), false])
			n.set_process(false)
			n.set_physics_process(false)
	entity.set_meta(META_SAVED, saved)


func _thaw(entity: Node) -> void:
	for e: Array in entity.get_meta(META_SAVED, []):
		var v: Variant = e[0]   # untyped: a freed node must reach the validity test, not a typed assignment
		if not is_instance_valid(v):
			continue
		var n := v as Node
		if n is AnimationMixer:
			n.active = e[3]
		else:
			n.set_process(e[1])
			n.set_physics_process(e[2])
	entity.remove_meta(META_SAVED)
