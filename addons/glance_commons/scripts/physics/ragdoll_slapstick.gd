class_name RagdollSlapstickSim
extends RefCounted

## Slapstick ragdoll limb simulator — the slapstick ragdoll style's replacement
## for the canned Ragdoll_Tumble clip (`ragdollstyle` console command).
##
## The compound-RigidBody3D ragdoll (scripts/physics/ragdoll.gd) stays the truth
## for the body's gross tumble; this sim only makes the LIMBS physical. Head/neck,
## both upper+fore arms and both legs become world-space verlet particle chains
## hanging off the torso bones, which stay frozen at the ragdoll-entry pose and
## ride the rigid body. Because the anchors whirl with the tumbling rigid, limbs
## trail and flail from inertia with no explicit force coupling. Per tick:
## bone-length distance constraints (mass-weighted), a swing cone at each chain
## root, a bend cone at each interior joint, joint stiffness toward the captured
## pose, and per-particle world collision (swept ray + shape depenetration).
##
## Only bone ROTATIONS are written for simulated bones — rotations are
## scale-free, which is what sidesteps the ~0.168 armature-scale solver blowup
## that killed the old PhysicalBone3D ragdoll (physical_bone_builder.gd).
## Limbs are massless visuals: they do not feed momentum back into the rigid.
##
## ── Rig truth (dumped from Driller.glb, 37 bones, 2026-09-01) ──
## The chains below are written against the ACTUAL hierarchy, not guessed:
##   CHEST → shoulderl → bicepl → arml → handl → weaponl → drill_end
##   pelvis → hipl → legl → shinl                       (NO foot in this chain)
##   Root   → shinl.001 → footl                         (feet are root-parented!)
##   Root   → handlIK / handrik / elbowl / elbowrik / kneel / kneer   (IK targets)
## The feet and part of the hand mesh are weighted to those ROOT-PARENTED bones.
## They do not move when the FK chain moves, so simulating the FK chain alone
## tore the hands/feet off the limbs ("disconnecting / stretching / spinning").
## Fix: they are FOLLOWERS — each mirrors its FK reference bone's captured
## relative transform every tick, the same trick `aim_offset_modifier.gd`
## already uses for the hand IK↔FK sync. Hands and feet are therefore RIGID
## relative to their forearm/shin: no independent wrist/ankle spin is possible.
## Chains also end at a real anatomical tail bone (wrist / ankle) rather than an
## extruded stub, so the shin segment is its true ~0.50 m instead of 0.15 m —
## the old stub ended mid-shin and let the lower leg sink through the floor.

# --- Tuning ---
const ITERATIONS := 4          # constraint relaxation passes per tick
const DAMPING := 0.985         # per-tick world-velocity retention (@120Hz)
const CALM_DAMPING := 0.90     # extra per-tick velocity kill once the rigid body is quiet (settle)
const JOINT_DAMP_RATE := 2.5   # /s exponential damp of velocity RELATIVE to the parent particle —
                               # the anti-"helicopter" knob: kills orbiting around cone walls
const CALM_JOINT_DAMP_RATE := 14.0  # same, once the rigid is quiet — freezes residual swing fast
const QUIET_LIN_SPEED := 1.0   # rigid linear speed below which limbs enter settle damping
const QUIET_ANG_SPEED := 1.5   # rigid angular speed gate, same purpose
const FRICTION := 0.5          # tangential velocity kill on impacting surface contact
const REST_FRICTION := 0.8     # friction when the contact is too slow to bounce (resting)
const RESTITUTION := 0.2       # normal-velocity bounce on impacting surface contact
const BOUNCE_MIN_SPEED := 1.5  # m/s normal impact speed below which contacts do NOT bounce —
                               # micro-contacts rest instead of jittering
const SNAP_REL_SPEED := 0.06   # m/s — below this relative speed (while quiet) a particle's
                               # velocity snaps to its parent's, killing residual micro-jitter
## MUSCLE TONE. The joint stiffness below is constant from the first frame, which is why
## limbs read "oddly flimsy and loose the moment ragdoll starts... legs and neck immediately
## wiggle and jiggle when you trip over" (owner 2026-09-02). A body that trips does not go
## limp on frame 1 — it holds its own limbs up for a moment, and the tone is beaten out of
## it by the landing. So `_tone` starts at 1 and falls to 0, and while it is up it stiffens
## the pose spring, tightens the joint cones and adds relative damping. It decays on BOTH
## the clocks the owner named: a time ramp (TONE_DECAY_TIME) and impacts, where a sharp drop
## in the rigid's speed knocks tone out proportionally to the speed lost.
const TONE_DECAY_TIME := 0.55   # s of held tone before the body is fully limp
const TONE_STIFF_MULT := 5.0    # extra pose-spring rate at full tone, as a multiplier
const TONE_CONE_SCALE := 0.35   # joint cones shrink to this fraction at full tone
const TONE_JOINT_DAMP := 8.0    # /s of EXTRA relative-velocity damping at full tone
const TONE_IMPACT_DV := 1.0     # m/s of rigid speed lost in one step to count as an impact
const TONE_IMPACT_DROP := 0.09  # tone removed per m/s lost in such an impact. 0.22 first,
                                # which was far too greedy: traced frame by frame, the first
                                # floor contact of a body ragdolled STANDING STILL took tone
                                # from 0.79 to 0 in one step, so no ordinary landing ever kept
                                # any muscle. At 0.09 a ~4 m/s landing costs ~0.35 and a 10 m/s
                                # slam still takes nearly all of it, which is the intent — a
                                # big hit SHOULD knock the body limp.
const MIN_SEG := 0.03          # segments shorter than this keep their captured rotation
const MAX_STRETCH := 1.02      # hard cap enforced after every solve — anti-"laffy taffy"
const MAX_DEPEN_PER_TICK := 0.035  # m — depenetration is spread over ticks instead of one hard
                               # projection. A standing entry starts with the ankle particle
                               # already touching the floor, and resolving that in one step
                               # rotated the shin ~10 deg on frame 1 (a visible leg twitch).

## Limb chains. `bones` are consecutive parent→child FK bones (validated at
## capture); particle 0 sits at bones[0]'s head and is PINNED to the frozen
## torso, particles 1..n are free, and the last particle sits at `tail`'s head
## (a real bone: wrist / ankle) or an extrusion when `tail` is empty.
## `masses` / `radii` are per FREE particle (root→tip): heavier moves less in
## constraint resolution, which is what conveys weight — heavy biceps/thighs
## swing lazily, lighter wrists/ankles trail. Wrists are weighted UP because
## the hands carry the gun (right) / lance (left). The torso and bag are
## effectively infinite mass: they ride the 70 kg rigid and limbs cannot drag
## them. `bend_degs` is per interior joint (elbow, knee, skull-on-neck).
## `followers` are [root-parented bone, FK reference] pairs — see the header.
const _CHAIN_DEFS := [
	{
		"key": "neck", "parent": "CHEST", "bones": ["NECK", "HEAD"], "tail": "",
		"tail_extrude": 0.13,
		"swing_deg": 32.0, "bend_degs": [26.0], "stiff_rate": 7.0,
		"masses": [1.2, 1.6], "radii": [0.08, 0.12], "followers": [],
	},
	{
		"key": "arm_l", "parent": "shoulderl", "bones": ["bicepl", "arml"], "tail": "handl",
		"tail_extrude": 0.12,
		"swing_deg": 78.0, "bend_degs": [115.0], "stiff_rate": 1.8,
		"masses": [2.2, 1.8], "radii": [0.075, 0.06],
		"followers": [["handlIK", "handl"], ["elbowl", "arml"]],
	},
	{
		"key": "arm_r", "parent": "shoulderr", "bones": ["bicepr", "armr"], "tail": "handr",
		"tail_extrude": 0.12,
		"swing_deg": 78.0, "bend_degs": [115.0], "stiff_rate": 1.8,
		"masses": [2.2, 1.8], "radii": [0.075, 0.06],
		"followers": [["handrik", "handr"], ["elbowrik", "armr"]],
	},
	{
		"key": "leg_l", "parent": "pelvis", "bones": ["hipl", "legl", "shinl"], "tail": "footl",
		"tail_extrude": 0.15,
		"swing_deg": 62.0, "bend_degs": [42.0, 95.0], "stiff_rate": 2.8,
		"masses": [2.8, 2.6, 1.1], "radii": [0.10, 0.09, 0.07],
		"followers": [["shinl.001", "shinl"], ["kneel", "shinl"]],
	},
	{
		"key": "leg_r", "parent": "pelvis", "bones": ["hipr", "legr", "shinr"], "tail": "footr",
		"tail_extrude": 0.15,
		"swing_deg": 62.0, "bend_degs": [42.0, 95.0], "stiff_rate": 2.8,
		"masses": [2.8, 2.6, 1.1], "radii": [0.10, 0.09, 0.07],
		"followers": [["shinr.001", "shinr"], ["kneer", "shinr"]],
	},
]


class _Chain:
	extends RefCounted
	var bones: PackedInt32Array         # root→tip, consecutive parent→child
	var parent_bone: int                # frozen bone above bones[0]
	var parent_basis_skel: Basis        # captured skeleton-space basis of parent_bone (orthonormalized)
	var anchor_skel: Vector3            # captured skeleton-space origin of bones[0]
	var bone_basis_skel: Array[Basis]   # captured skeleton-space basis per bone (orthonormalized)
	var seg_dir_local: Array[Vector3]   # captured segment dir in that bone's OWN captured frame.
	                                    # Aligning this (not a hardcoded +Y) means the write is
	                                    # identity at capture for ANY bone axis convention — a
	                                    # bone whose tail isn't along +Y no longer snaps on entry.
	var pos: Array[Vector3] = []        # particle world positions; [0] = pinned, [n] = tail
	var prev: Array[Vector3] = []
	var lengths: PackedFloat32Array
	var inv_mass: PackedFloat32Array    # per particle; [0] = 0.0 (pinned)
	var radii: PackedFloat32Array       # per particle collision radius; [0] unused
	var grounded: PackedByteArray       # 1 = resting contact while quiet (gravity skipped)
	var vel: Array[Vector3] = []        # this tick's INTEGRATED displacement per particle (pre-constraint)
	var ref_dir_parent: Vector3         # captured segment-0 direction in parent_bone frame
	var ref_rel: Array[Vector3] = []    # captured dir of segment i in bone i-1's captured frame
	var bone_world_basis: Array[Basis] = []  # last-written world basis per bone
	var swing_rad: float
	var bend_rads: PackedFloat32Array   # per interior joint
	var preserve_bend: bool
	var stiff_rate: float


class _Follower:
	extends RefCounted
	var bone: int
	var parent_bone: int
	var ref_bone: int
	var rel_basis: Basis                # captured ref→follower rotation
	var rel_off: Vector3                # captured ref→follower offset, world units, in ref frame


## [NPC-DEATH 2026-09-23] The chain table the next start() builds from. Defaults to the
## Driller's (_CHAIN_DEFS); another rig (a dying NPC, npc/npc_death.gd) hands in its own
## table with the same keys before calling start().
var chain_defs: Array = _CHAIN_DEFS
var _skeleton: Skeleton3D = null
var _chains: Array[_Chain] = []
var _followers: Array[_Follower] = []
var _gravity: float = 58.8
var _tone: float = 1.0             # 1 = muscle tone held, 0 = fully limp. See TONE_*.
var _prev_rigid_speed: float = 0.0 # last step's rigid linear speed, for impact detection
var _mask: int = 1
var _exclude: Array[RID] = []
# Reused query objects — the depenetration pass runs per particle per tick, so
# allocating a shape/params per call would churn.
var _probe_sphere: SphereShape3D = null
var _probe_params: PhysicsShapeQueryParameters3D = null


## Capture the current (frozen) pose as the sim seed. `entry_velocity` is the
## rigid body's launch velocity — free particles inherit it so limbs don't whip
## from a standing start. `exclude_rid` = the ragdoll rigid body, so limb queries
## don't collide with its own compound capsules.
func start(skeleton: Skeleton3D, entry_velocity: Vector3, gravity: float,
		collision_mask: int, exclude_rid: RID, host_rid := RID()) -> void:
	_skeleton = skeleton
	_tone = 1.0
	_prev_rigid_speed = entry_velocity.length()
	_gravity = gravity
	_mask = collision_mask
	_exclude.clear()
	if exclude_rid.is_valid():
		_exclude.append(exclude_rid)
	if host_rid.is_valid(): _exclude.append(host_rid)
	_chains.clear()
	_followers.clear()
	_probe_sphere = SphereShape3D.new()
	_probe_params = PhysicsShapeQueryParameters3D.new()
	_probe_params.shape = _probe_sphere
	_probe_params.collision_mask = collision_mask
	_probe_params.margin = 0.0
	_probe_params.exclude = _exclude
	var skel_world: Transform3D = skeleton.global_transform
	var sw_basis: Basis = skel_world.basis.orthonormalized()
	var dt: float = 1.0 / float(Engine.physics_ticks_per_second)
	for def in chain_defs:
		var c: _Chain = _build_chain(skeleton, def, skel_world, sw_basis, entry_velocity, dt)
		if c != null:
			_chains.append(c)
		for pair in def["followers"]:
			var f: _Follower = _build_follower(skeleton, pair[0], pair[1], skel_world)
			if f != null:
				_followers.append(f)


## One physics tick: integrate, constrain, collide, write bone rotations, then
## sync the root-parented follower bones. Call from the ragdoll controller's
## tick — nothing else drives the skeleton while ragdolled (AnimationTree
## inactive, modifiers off), so direct pose writes are safe.
## `rigid_lin_speed` / `rigid_ang_speed` are the ragdoll rigid body's current
## speeds — they gate the settle regime (heavy damping + rest contacts).
func step(dt: float, rigid_lin_speed: float, rigid_ang_speed: float) -> void:
	if _skeleton == null or not is_instance_valid(_skeleton):
		return
	var skel_world: Transform3D = _skeleton.global_transform
	var sw_basis: Basis = skel_world.basis.orthonormalized()
	var space: PhysicsDirectSpaceState3D = _skeleton.get_world_3d().direct_space_state
	var grav_step: Vector3 = Vector3.DOWN * _gravity * dt * dt
	var quiet: bool = rigid_lin_speed < QUIET_LIN_SPEED and rigid_ang_speed < QUIET_ANG_SPEED
	# Muscle tone — see the TONE_* consts. Impacts first (the speed the rigid lost since the
	# last step), then the time ramp, so a hard landing can strip tone in one frame.
	var speed_lost: float = _prev_rigid_speed - rigid_lin_speed
	if speed_lost > TONE_IMPACT_DV:
		_tone = maxf(_tone - speed_lost * TONE_IMPACT_DROP, 0.0)
	_prev_rigid_speed = rigid_lin_speed
	_tone = maxf(_tone - dt / TONE_DECAY_TIME, 0.0)
	var damping: float = DAMPING * (CALM_DAMPING if quiet else 1.0)
	var joint_rate: float = (CALM_JOINT_DAMP_RATE if quiet else JOINT_DAMP_RATE) + _tone * TONE_JOINT_DAMP
	var joint_keep: float = exp(-joint_rate * dt)
	var cone_scale: float = lerpf(1.0, TONE_CONE_SCALE, _tone)
	var snap_disp: float = SNAP_REL_SPEED * dt
	for c in _chains:
		var n: int = c.bones.size()
		if not quiet:
			c.grounded.fill(0)
		# Kinematic anchor — rides the frozen torso, which rides the rigid body.
		var anchor: Vector3 = skel_world * c.anchor_skel
		var anchor_vel: Vector3 = anchor - c.pos[0]
		c.pos[0] = anchor
		c.prev[0] = anchor
		# Verlet integrate, parent-first. Velocity is damped in the WORLD frame
		# and again RELATIVE to the parent particle — the relative damp is what
		# stops limbs orbiting their cone walls; while quiet, tiny relative
		# motion snaps to the parent outright so settled limbs freeze dead.
		var vels: Array[Vector3] = [anchor_vel]
		for i in range(1, n + 1):
			var v: Vector3 = (c.pos[i] - c.prev[i]) * damping
			var rel: Vector3 = (v - vels[i - 1]) * joint_keep
			if quiet and rel.length() < snap_disp:
				rel = Vector3.ZERO
			v = vels[i - 1] + rel
			vels.append(v)
			c.prev[i] = c.pos[i]
			var g: Vector3 = grav_step
			if quiet and c.grounded[i] == 1:
				g = Vector3.ZERO  # resting contact — don't pump energy into the floor
			c.vel[i] = v + g
			c.pos[i] = c.pos[i] + v + g
		var parent_world: Basis = sw_basis * c.parent_basis_skel
		var ref_dir: Vector3 = (parent_world * c.ref_dir_parent).normalized()
		# Joint stiffness — weak spring rotating each segment toward its captured
		# relative pose (targets transformed through last tick's bone bases).
		# Muscle/tissue resistance: counters laffy-taffy full limpness. OFF once
		# the rigid is quiet — at rest the spring would fight the floor contacts
		# (~0.5°/tick creep); settled limbs stay where they lie instead.
		var stiff: float = 0.0 if quiet else (1.0 - exp(-c.stiff_rate * (1.0 + _tone * TONE_STIFF_MULT) * dt))
		if stiff > 0.0:
			for i in n:
				var target: Vector3
				if i == 0:
					target = ref_dir
				else:
					if c.ref_rel[i] == Vector3.ZERO:
						continue
					target = (c.bone_world_basis[i - 1] * c.ref_rel[i]).normalized()
				_rotate_toward(c, i, target, stiff)
		# Constraint relaxation, with collision interleaved so contact projections
		# and distance/cone constraints agree instead of fighting across ticks
		# (that fight read as jitter).
		for iter_i in ITERATIONS:
			_solve_chain_constraints(c, n, ref_dir, quiet, cone_scale)
			if iter_i == 1 or iter_i == ITERATIONS - 1:
				for i in range(1, n + 1):
					_collide_particle(c, i, space, dt)
		# Final hard length pass — collision projection above can stretch a
		# segment past its bone length; snapping child-to-parent exactly (no
		# mass split, parent already resolved) guarantees no visible stretch.
		if c.preserve_bend:
			_solve_chain_constraints(c, n, ref_dir, false, cone_scale)
		_enforce_lengths(c, n)
		# Write rotations top-down, accumulating ancestor swing corrections.
		var w_parent: Basis = parent_world
		var accum := Basis.IDENTITY
		for i in n:
			var b_pre: Basis = accum * (sw_basis * c.bone_basis_skel[i])
			var b_new: Basis = b_pre
			var seg: Vector3 = c.pos[i + 1] - c.pos[i]
			if c.lengths[i] >= MIN_SEG and seg.length_squared() > 0.000001:
				var cur_dir: Vector3 = (b_pre * c.seg_dir_local[i]).normalized()
				var swing: Basis = _arc_basis(cur_dir, seg.normalized())
				b_new = swing * b_pre
				accum = swing * accum
			var local: Basis = w_parent.inverse() * b_new
			_skeleton.set_bone_pose_rotation(c.bones[i], local.get_rotation_quaternion())
			c.bone_world_basis[i] = b_new
			w_parent = b_new
	# Root-parented followers (feet, hand IK, elbow/knee IK) mirror their FK
	# reference AFTER every chain write, so hands and feet stay welded to the
	# forearm/shin instead of being left behind at the Root pose.
	_sync_followers(skel_world)


# ─── Constraint helpers ─────────────────────────────────────────────────────

## `rest_yields`: while the rigid is quiet, a cone whose target particle is in
## resting contact is SKIPPED. The torso is frozen, so a lying pose can leave a
## cone and the floor with no common solution (a hip bone pointing 50 deg into
## the ground wants the thigh at least 8 deg down; the floor says flat). Each
## tick the cone then swung the knee 6 cm under the floor along an arc and the
## floor lifted it straight back up — a lateral ratchet that crawled the whole
## leg across the ground forever. At rest the contact wins; the cone is only a
## few degrees violated and nothing is moving, so nothing reads as unnatural.
func _solve_chain_constraints(c: _Chain, n: int, ref_dir: Vector3, rest_yields: bool,
		cone_scale: float = 1.0) -> void:
	for i in n:
		_solve_distance(c, i)
	if not (rest_yields and c.grounded[1] == 1):
		c.pos[1] = _clamp_cone(c.pos[0], c.pos[1], ref_dir, c.swing_rad * cone_scale)
	for j in range(1, n):
		if rest_yields and c.grounded[j + 1] == 1:
			continue
		var prev_seg: Vector3 = c.pos[j] - c.pos[j - 1]
		if prev_seg.length_squared() > 0.000001:
			var axis := prev_seg.normalized()
			if c.preserve_bend and not c.ref_rel[j].is_zero_approx():
				# Carry the captured knee angle through the thigh's current swing.
				var thigh := c.bone_world_basis[j - 1]
				var swing := _arc_basis((thigh * c.seg_dir_local[j - 1]).normalized(), axis)
				axis = (swing * thigh * c.ref_rel[j]).normalized()
			c.pos[j + 1] = _clamp_cone(c.pos[j], c.pos[j + 1], axis,
					c.bend_rads[j - 1] * cone_scale)


func _solve_distance(c: _Chain, i: int) -> void:
	var a: Vector3 = c.pos[i]
	var b: Vector3 = c.pos[i + 1]
	var d: Vector3 = b - a
	var dist: float = d.length()
	if dist < 0.000001:
		return
	var diff: float = (dist - c.lengths[i]) / dist
	# Correction split by inverse mass — the heavier particle moves less, which
	# is what carries weight down the chain (particle 0's inv_mass is 0: pinned).
	var wa: float = c.inv_mass[i]
	var wb: float = c.inv_mass[i + 1]
	var wsum: float = wa + wb
	if wsum < 0.000001:
		return
	c.pos[i] = a + d * (diff * wa / wsum)
	c.pos[i + 1] = b - d * (diff * wb / wsum)


## Hard anti-stretch: walk root→tip and pin each child at exactly its bone
## length from its (already final) parent, but only when it has drifted past
## MAX_STRETCH. Direction is preserved, so this never fights the cone limits.
func _enforce_lengths(c: _Chain, n: int) -> void:
	for i in n:
		var d: Vector3 = c.pos[i + 1] - c.pos[i]
		var dist: float = d.length()
		if dist < 0.000001:
			continue
		if dist <= c.lengths[i] * MAX_STRETCH:
			continue
		c.pos[i + 1] = c.pos[i] + d * (c.lengths[i] / dist)


## Rotate segment `i` toward `target` by fraction `t` (0..1), pivoting on the
## parent particle so the bone length is preserved exactly.
func _rotate_toward(c: _Chain, i: int, target: Vector3, t: float) -> void:
	var v: Vector3 = c.pos[i + 1] - c.pos[i]
	var l: float = v.length()
	if l < 0.000001:
		return
	var d: Vector3 = v / l
	var ang: float = acos(clampf(d.dot(target), -1.0, 1.0))
	if ang < 0.001:
		return
	var axis: Vector3 = d.cross(target)
	if axis.length_squared() < 0.00000001:
		return
	c.pos[i + 1] = c.pos[i] + d.rotated(axis.normalized(), ang * t) * l


static func _clamp_cone(pin: Vector3, p: Vector3, ref_dir: Vector3, max_rad: float) -> Vector3:
	var v: Vector3 = p - pin
	var l: float = v.length()
	if l < 0.000001:
		return p
	var dn: Vector3 = v / l
	var ang: float = acos(clampf(dn.dot(ref_dir), -1.0, 1.0))
	if ang <= max_rad:
		return p
	var axis: Vector3 = ref_dir.cross(dn)
	if axis.length_squared() < 0.00000001:
		axis = ref_dir.cross(Vector3.RIGHT)
		if axis.length_squared() < 0.00000001:
			axis = ref_dir.cross(Vector3.FORWARD)
	axis = axis.normalized()
	return pin + ref_dir.rotated(axis, max_rad) * l


# ─── Collision ──────────────────────────────────────────────────────────────

func _collide_particle(c: _Chain, i: int, space: PhysicsDirectSpaceState3D, dt: float) -> void:
	var radius: float = c.radii[i]
	# Contact response is judged on the particle's INTEGRATED velocity (what it
	# was actually doing this tick), never on `pos - prev`: by the time we get
	# here the constraint passes have moved `pos`, and a cone shoving a resting
	# knee 6 cm under the floor read as a 7 m/s impact — which then BOUNCED
	# (restitution) and fed ~1.5 m/s back into a settled leg every tick. That
	# was the endless leg / neck wobble on a sleeping rigid body.
	var vel: Vector3 = c.vel[i]
	# 1) Swept ray for this tick's motion — catches fast limbs that would
	#    otherwise tunnel through thin geometry in one step.
	var from: Vector3 = c.prev[i]
	var to: Vector3 = c.pos[i]
	var motion: Vector3 = to - from
	if motion.length_squared() > 0.00000001:
		var query := PhysicsRayQueryParameters3D.create(from, to + motion.normalized() * radius, _mask)
		query.exclude = _exclude
		var hit: Dictionary = GlanceSpaceQuery.intersect_ray(space, query)
		if not hit.is_empty():
			var normal: Vector3 = hit["normal"]
			if normal.length_squared() > 0.000001:
				# Resolve ALONG THE NORMAL from where the particle is, not to the
				# ray's crossing point: the crossing sits up to `radius` further
				# along the ray, which shoved every floor contact sideways.
				var depth: float = radius - (c.pos[i] - hit["position"]).dot(normal)
				if depth > 0.0:
					c.pos[i] += normal * depth
					_contact_response(c, i, normal, vel, dt)
	# 2) Static depenetration — a ray from an ALREADY-embedded position reports
	#    no hit, so once a limb sank it stayed sunk (the reported "body parts
	#    sink into the ground"). A sphere rest query catches residual overlap
	#    regardless of motion and lifts the particle back to the surface.
	_probe_sphere.radius = radius
	_probe_params.transform = Transform3D(Basis.IDENTITY, c.pos[i])
	var rest: Dictionary = space.get_rest_info(_probe_params)
	if rest.is_empty():
		return
	var rn: Vector3 = rest["normal"]
	if rn.length_squared() < 0.000001:
		return
	var surface: Vector3 = rest["point"] + rn * radius
	var push: float = (surface - c.pos[i]).dot(rn)
	if push <= 0.0:
		return
	c.pos[i] += rn * minf(push, MAX_DEPEN_PER_TICK)
	if vel.dot(rn) <= 0.0:
		_contact_response(c, i, rn, vel, dt)


## Rewrite `prev` so next tick's velocity reflects the contact: a real impact
## (integrated normal speed above BOUNCE_MIN_SPEED) bounces with restitution +
## friction; anything slower RESTS — normal velocity zeroed against the resolved
## position, heavy tangential friction, gravity skipped while quiet (grounded).
func _contact_response(c: _Chain, i: int, normal: Vector3, vel: Vector3, dt: float) -> void:
	var vn_s: float = vel.dot(normal)
	var vn: Vector3 = normal * vn_s
	var vt: Vector3 = vel - vn
	if vn_s < 0.0 and -vn_s / dt > BOUNCE_MIN_SPEED:
		c.prev[i] = c.pos[i] - (vt * (1.0 - FRICTION) - vn * RESTITUTION)
	else:
		c.prev[i] = c.pos[i] - vt * (1.0 - REST_FRICTION)
		c.grounded[i] = 1


# ─── Follower sync (root-parented feet / IK bones) ──────────────────────────

func _sync_followers(skel_world: Transform3D) -> void:
	for f in _followers:
		var ref_world: Transform3D = skel_world * _skeleton.get_bone_global_pose(f.ref_bone)
		var rb: Basis = ref_world.basis.orthonormalized()
		var target := Transform3D(rb * f.rel_basis, ref_world.origin + rb * f.rel_off)
		var parent_world: Transform3D = skel_world * _skeleton.get_bone_global_pose(f.parent_bone)
		var local: Transform3D = parent_world.affine_inverse() * target
		_skeleton.set_bone_pose_position(f.bone, local.origin)
		_skeleton.set_bone_pose_rotation(f.bone, local.basis.get_rotation_quaternion())


# ─── Build helpers ──────────────────────────────────────────────────────────

func _build_chain(skeleton: Skeleton3D, def: Dictionary, skel_world: Transform3D,
		sw_basis: Basis, entry_velocity: Vector3, dt: float) -> _Chain:
	var names: Array = def["bones"]
	var bones := PackedInt32Array()
	for bn in names:
		var idx: int = skeleton.find_bone(bn)
		if idx == -1:
			push_error("RagdollSlapstickSim: bone '%s' missing — chain '%s' skipped (rig changed?)"
					% [bn, def["key"]])
			return null
		bones.append(idx)
	var parent_idx: int = skeleton.find_bone(def["parent"])
	if parent_idx == -1 or skeleton.get_bone_parent(bones[0]) != parent_idx:
		push_error("RagdollSlapstickSim: chain '%s' root '%s' is not parented to '%s' (rig changed?)"
				% [def["key"], names[0], def["parent"]])
		return null
	for i in range(1, bones.size()):
		if skeleton.get_bone_parent(bones[i]) != bones[i - 1]:
			push_error("RagdollSlapstickSim: chain '%s' broken at '%s' (rig changed?)"
					% [def["key"], names[i]])
			return null
	var c := _Chain.new()
	c.bones = bones
	c.parent_bone = parent_idx
	c.parent_basis_skel = skeleton.get_bone_global_pose(parent_idx).basis.orthonormalized()
	c.anchor_skel = skeleton.get_bone_global_pose(bones[0]).origin
	c.swing_rad = deg_to_rad(def["swing_deg"])
	c.preserve_bend = def.get("preserve_bend", false)
	c.stiff_rate = def["stiff_rate"]
	var n: int = bones.size()
	c.bend_rads.resize(n - 1)
	for j in n - 1:
		c.bend_rads[j] = deg_to_rad(float(def["bend_degs"][j]))
	for i in n:
		var pose: Transform3D = skel_world * skeleton.get_bone_global_pose(bones[i])
		c.bone_basis_skel.append(skeleton.get_bone_global_pose(bones[i]).basis.orthonormalized())
		c.bone_world_basis.append(sw_basis * c.bone_basis_skel[i])
		c.pos.append(pose.origin)
	# Tail: a real anatomical bone (wrist / ankle) when named, else an extrusion
	# along the last bone's own axis.
	var tail_name: String = def["tail"]
	var tail_pos: Vector3
	if tail_name != "":
		var tail_idx: int = skeleton.find_bone(tail_name)
		if tail_idx == -1:
			push_error("RagdollSlapstickSim: tail bone '%s' missing — chain '%s' skipped"
					% [tail_name, def["key"]])
			return null
		tail_pos = (skel_world * skeleton.get_bone_global_pose(tail_idx)).origin
	else:
		var last: Transform3D = skel_world * skeleton.get_bone_global_pose(bones[n - 1])
		tail_pos = last.origin + last.basis.y.normalized() * float(def["tail_extrude"])
	c.pos.append(tail_pos)
	c.lengths.resize(n)
	for i in n:
		c.lengths[i] = (c.pos[i + 1] - c.pos[i]).length()
	# Captured segment direction in each bone's OWN frame — see seg_dir_local.
	c.seg_dir_local.resize(n)
	for i in n:
		var seg: Vector3 = c.pos[i + 1] - c.pos[i]
		if seg.length_squared() > 0.000001:
			c.seg_dir_local[i] = (sw_basis * c.bone_basis_skel[i]).inverse() * seg.normalized()
		else:
			c.seg_dir_local[i] = Vector3.UP
	var masses: Array = def["masses"]
	var radii: Array = def["radii"]
	c.inv_mass.resize(n + 1)
	c.radii.resize(n + 1)
	c.inv_mass[0] = 0.0  # pinned anchor
	c.radii[0] = float(radii[0])
	for i in range(1, n + 1):
		c.inv_mass[i] = 1.0 / maxf(float(masses[i - 1]), 0.05)
		c.radii[i] = float(radii[i - 1])
	c.grounded.resize(n + 1)
	c.grounded.fill(0)
	for i in c.pos.size():
		c.prev.append(c.pos[i] - entry_velocity * dt)
		c.vel.append(Vector3.ZERO)
	c.prev[0] = c.pos[0]
	var seg0: Vector3 = c.pos[1] - c.pos[0]
	if seg0.length_squared() > 0.000001:
		c.ref_dir_parent = (sw_basis * c.parent_basis_skel).inverse() * seg0.normalized()
	else:
		c.ref_dir_parent = Vector3.DOWN
	# Stiffness spring targets — captured relative direction per interior joint.
	c.ref_rel.resize(n)
	c.ref_rel[0] = Vector3.ZERO
	for i in range(1, n):
		var seg_i: Vector3 = c.pos[i + 1] - c.pos[i]
		if seg_i.length_squared() > 0.000001:
			c.ref_rel[i] = (sw_basis * c.bone_basis_skel[i - 1]).inverse() * seg_i.normalized()
		else:
			c.ref_rel[i] = Vector3.ZERO
	return c


func _build_follower(skeleton: Skeleton3D, follower_name: String, ref_name: String,
		skel_world: Transform3D) -> _Follower:
	var fol: int = skeleton.find_bone(follower_name)
	var ref: int = skeleton.find_bone(ref_name)
	if fol == -1 or ref == -1:
		push_error("RagdollSlapstickSim: follower '%s' → '%s' unresolved (rig changed?)"
				% [follower_name, ref_name])
		return null
	var f := _Follower.new()
	f.bone = fol
	f.ref_bone = ref
	f.parent_bone = skeleton.get_bone_parent(fol)
	var ref_world: Transform3D = skel_world * skeleton.get_bone_global_pose(ref)
	var fol_world: Transform3D = skel_world * skeleton.get_bone_global_pose(fol)
	var rb: Basis = ref_world.basis.orthonormalized()
	var rb_inv: Basis = rb.inverse()
	f.rel_basis = rb_inv * fol_world.basis.orthonormalized()
	f.rel_off = rb_inv * (fol_world.origin - ref_world.origin)
	return f


static func _arc_basis(from_dir: Vector3, to_dir: Vector3) -> Basis:
	var d: float = clampf(from_dir.dot(to_dir), -1.0, 1.0)
	if d < -0.9999:
		# Antiparallel — 180° around any perpendicular axis.
		var axis: Vector3 = from_dir.cross(Vector3.RIGHT)
		if axis.length_squared() < 0.00000001:
			axis = from_dir.cross(Vector3.FORWARD)
		return Basis(axis.normalized(), PI)
	if d > 0.9999:
		return Basis.IDENTITY
	return Basis(Quaternion(from_dir, to_dir))
