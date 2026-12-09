class_name StairStep
extends Object

## Shared stair-step check for CharacterBody3D-derived nodes. Used by anyone
## that needs to differentiate "steppable ledge" from "real wall" when
## handling collision response — pelter wall-impact bar-break, future enemy
## navigation, and (down the road) player movement_controller's step routine
## once that's refactored to delegate here.
##
## The current public API is the YES/NO check `is_obstruction_steppable`.
## Three Godot test_motion probes verify the path:
##   1. Rise — can the body move up by `step_height` from its current pose?
##   2. Forward — at the elevated pose, can it move along `h_dir` by the probe
##      distance without being blocked?
##   3. Floor — past the forward probe, is there walkable floor within
##      `step_height + 0.1m` below?
## If any probe fails, the obstruction is treated as a real wall (return
## false). All three pass → it's a step the body could navigate over.
##
## Notes:
## * Pure side-effect-free check — no body state is mutated. Callers can use
##   it freely in collision-response loops.
## * Uses `PhysicsServer3D.body_test_motion` so per-shape collision is
##   honored (vs raycasts, which would miss capsule-overhang cases).
## * `h_dir` should be normalized and roughly horizontal — Y is ignored
##   internally but the test will return garbage if you pass `Vector3.ZERO`.

const _FWD_PROBE_DIST: float = 0.22       # how far ahead we test for clearance at the elevated pose
const _FWD_MIN_TRAVEL: float = 0.05       # minimum forward travel that counts as "unblocked"
const _RISE_MIN_USEFUL: float = 0.05      # if a rise less than this is even possible, no clearance


static func is_obstruction_steppable(body: CharacterBody3D, h_dir: Vector3, step_height: float) -> bool:
	if not body or not is_instance_valid(body):
		return false
	if h_dir.length_squared() < 0.0001:
		return false
	if step_height <= 0.0:
		return false
	var dir: Vector3 = Vector3(h_dir.x, 0.0, h_dir.z).normalized()
	if dir.length_squared() < 0.0001:
		return false

	var origin: Transform3D = body.global_transform
	var params := PhysicsTestMotionParameters3D.new()
	params.from = origin
	params.recovery_as_collision = false
	var result := PhysicsTestMotionResult3D.new()

	# --- 1. Rise test — can the body move up by step_height? ---
	params.motion = Vector3.UP * step_height
	var rise: float = step_height
	if PhysicsServer3D.body_test_motion(body.get_rid(), params, result):
		rise = result.get_travel().y
		if rise < _RISE_MIN_USEFUL:
			return false   # ceiling blocks the rise — not a step
	var elevated_origin: Vector3 = origin.origin + Vector3.UP * rise

	# --- 2. Forward test at the elevated pose — must be unblocked enough. ---
	params.from = Transform3D(origin.basis, elevated_origin)
	params.motion = dir * _FWD_PROBE_DIST
	var fwd_travel: float = _FWD_PROBE_DIST
	if PhysicsServer3D.body_test_motion(body.get_rid(), params, result):
		fwd_travel = result.get_travel().length()
		if fwd_travel < _FWD_MIN_TRAVEL:
			return false   # blocked at elevated position — wall extends above the step
	var fwd_endpoint: Vector3 = elevated_origin + dir * fwd_travel

	# --- 3. Down test — must find a floor within step_height of the forward endpoint. ---
	params.from = Transform3D(origin.basis, fwd_endpoint)
	params.motion = Vector3.DOWN * (step_height + 0.1)
	if not PhysicsServer3D.body_test_motion(body.get_rid(), params, result):
		return false   # nothing below to land on — it's a drop, not a step

	return true
