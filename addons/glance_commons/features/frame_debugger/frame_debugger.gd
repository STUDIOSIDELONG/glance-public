extends Node
## [FRAME DEBUGGER 2026-12-09, owner: "at any moment I press a hotkey, the game freezes, and I can step back and
## forward frame by frame through at least the last 10 seconds ... capture saves a screenshot plus a full state dump"]
##
## Flight recorder of what every tracked entity LOOKS like on each rendered frame, plus a freeze view that
## re-poses the live scene to any recorded frame for display only. Nothing re-simulates: scrubbing writes recorded
## transforms and bone poses onto the paused nodes, and resuming puts the live values back exactly.
##
## Recorded per rendered frame:
##   - the active camera (interpolated transform, fov)
##   - each entity root as drawn (get_global_transform_interpolated)
##   - child nodes seen moving or toggling visibility ("movers"; static children cost nothing after a slice check)
##   - every Skeleton3D's FINAL pose, read in skeleton_updated, so framegame layers and IK are baked in
##   - animation clip + position, framegame layer vars, the entity's state-like script vars (VAR_PATTERN), held input
## Entities: GameRefs.players + groups hostile / neutral / frame_debug_track, so a new enemy is recorded with no
## edit here. Anything far from the camera (RECORD_RADIUS) is skipped that frame.
##
## Not recorded, so it shows the frozen live state on every frame: HUD, projectiles and particles that are not under
## an entity, nodes freed since, shader TIME animation.
##
## Freeze uses the tree pause because this is a dev view, never gameplay, and it refuses in a multiplayer session.
## Anything that unpauses while frozen (the console, a menu) ends the freeze first, from the earliest physics
## callback, so the scrubbed poses never reach a sim tick.
##
## Off by default (his call): no process, no input, no signals, ring freed. `framedebug on` / `switch frame_debugger on`
## starts recording; add `save` to the switch to keep it on across restarts.

const _Sw = preload("res://addons/glance_commons/core/dev/switches.gd")

const WINDOW_USEC: int = 10_500_000      # keep a little over the asked-for 10 s
const MAX_FRAMES: int = 2400             # hard cap however high the fps runs
const RECORD_RADIUS: float = 80.0        # metres from the camera; the local player is always recorded
const SCAN_EVERY: int = 30               # frames between entity scans
const SLICE: int = 24                    # static children checked for motion per entity per frame
const WARM_FRAMES: int = 60              # a new entity checks every child each frame for this long
const MAX_NODES: int = 400               # child nodes considered per entity
const MAX_VARS: int = 600                # state vars watched per entity (root + script children)
const MAX_LAYER_VARS: int = 48           # vars per framegame layer / skeleton modifier
const BONE_FALLBACK: int = 8             # frames searched back when a skeleton did not update on a frame
const KEY_FREEZE: Key = KEY_F9
const CAPTURE_DIR: String = "res://frame_captures"
## Which script vars are "state" for the per-frame record. The full var set is dumped live at capture time.
const VAR_PATTERN: String = "(?i)(state|mode|phase|health|hp$|shield|lock|target|stun|stagger|guard|parry|combo|attack|swing|dash|rush|drift|slide|ragdoll|grounded|floor|velocity|clip|anim|break|box|meter|stamina|fatigue|block|hit|knock|airborne|charge|aim|pogo|stick|fire|shot)"
const WATCH_TYPES: Array[int] = [TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_STRING, TYPE_STRING_NAME, TYPE_VECTOR2,
	TYPE_VECTOR3, TYPE_OBJECT]


class Ent extends RefCounted:
	var node: Node3D
	var id: int
	var is_player: bool = false
	var recording: bool = false
	var known: Dictionary = {}           # Node -> true, every child already sorted into cands / movers
	var cands: Array = []                # static-so-far children
	var cand_xf: Array = []
	var cand_vis: Array = []
	var scan: int = 0
	var age: int = 0
	var movers: Array = []
	var mover_base_xf: Array = []        # value before it first moved (or hidden, for a node added later)
	var mover_base_vis: Array = []
	var skels: Array = []
	var skel_cbs: Array = []
	var mixers: Array = []               # [AnimationPlayer or AnimationTree, playback or null]
	var watch_objs: Array = []           # [Object, Array[StringName]]
	var watch_paths: Array = []          # display name per watch obj
	var layers: Array = []               # [SkeletonModifier3D, Array[StringName]]


var _enabled: bool = false
var _ents: Array = []
var _ent_by_id: Dictionary = {}
var _frames: Array = []
var _cur: Dictionary = {}
var _frame_n: int = 0
var _rescan_i: int = 0
var _actions: Array[StringName] = []
var _mouse_acc: Vector2 = Vector2.ZERO
var _var_re: RegEx = null

var _frozen: bool = false
var _cursor: int = 0
var _saved: Array = []                   # per entity: [Ent, root_gxf, mover_xf, mover_vis, skel_raw, mods]
var _saved_cam: Array = []
var _capturing: bool = false
var _notice: String = ""

var _cost_usec: int = 0
var _cost_frames: int = 0
var _cost_avg: float = 0.0
var _cost_peak: int = 0
var _cells_last: int = 0

var _ui: CanvasLayer = null
var _ui_text: Label = null
var _ui_track: ColorRect = null
var _ui_cursor: ColorRect = null


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	# Read after every gameplay _process (camera controllers included) so a frame is what gets drawn.
	process_priority = 100000
	# The unpause watchdog must run before any other physics callback.
	process_physics_priority = -1000000
	_var_re = RegEx.new()
	_var_re.compile(VAR_PATTERN)
	for a in InputMap.get_actions():
		if not String(a).begins_with("ui_") and _actions.size() < 63:
			_actions.append(a)
	set_process(false)
	set_physics_process(false)
	set_process_input(false)
	_Sw.define(&"frame_debugger", false, "frame debugger",
			"F9 freezes the game; arrows scrub the last 10 s frame by frame; C saves screenshot + state to frame_captures/",
			func(v): _set_enabled(v), "needs-testing")
	var refs = get_node_or_null(^"/root/GameRefs")
	if refs != null:
		refs.player_ready.connect(_register_cmd)
		if refs.player != null and is_instance_valid(refs.player):
			_register_cmd()


func _set_enabled(v: bool) -> void:
	if v == _enabled:
		return
	_enabled = v
	if not v:
		if _frozen:
			_end_freeze()
		for e in _ents:
			_unhook(e)
		_ents.clear()
		_ent_by_id.clear()
		_frames.clear()
		_cur = {}
	set_process(v)
	set_process_input(v)


# --- recording -------------------------------------------------------------------------------------------------

func _process(_dt: float) -> void:
	if _frozen:
		_watchdog()
		return
	if get_tree().paused:
		return
	var t0 := Time.get_ticks_usec()
	_frame_n += 1
	if _frame_n % SCAN_EVERY == 1:
		_scan_entities()
	var rec := _rec_now()
	var cam := get_viewport().get_camera_3d()
	var cam_pos := Vector3.ZERO
	if cam != null:
		cam_pos = cam.global_position
		rec["cam"] = cam
		rec["cam_xf"] = cam.get_global_transform_interpolated()
		rec["cam_fov"] = cam.fov
	var mask: int = 0
	for i in _actions.size():
		if Input.is_action_pressed(_actions[i]):
			mask |= 1 << i
	rec["in"] = mask
	rec["md"] = _mouse_acc
	_mouse_acc = Vector2.ZERO
	var r2 := RECORD_RADIUS * RECORD_RADIUS
	var ents: Dictionary = rec["ents"]
	var cells: int = 0
	for e in _ents:
		if not is_instance_valid(e.node):
			e.recording = false
			continue
		e.recording = e.is_player or e.node.global_position.distance_squared_to(cam_pos) <= r2
		if e.recording:
			var ef := _record_ent(e)
			ents[e.id] = ef
			cells += 8 + (ef[1] as Array).size() + (ef[4] as Array).size()
	_cells_last = cells
	_trim()
	_add_cost(Time.get_ticks_usec() - t0)


func _rec_now() -> Dictionary:
	var f := Engine.get_process_frames()
	if not _cur.is_empty() and _cur["f"] == f:
		return _cur
	_cur = {"f": f, "pf": Engine.get_physics_frames(), "t": Time.get_ticks_usec(), "ents": {}, "bones": {},
			"in": 0, "md": Vector2.ZERO}
	_frames.append(_cur)
	return _cur


func _trim() -> void:
	var now := Time.get_ticks_usec()
	var drop: int = 0
	while drop < _frames.size() and (_frames.size() - drop > MAX_FRAMES or now - int(_frames[drop]["t"]) > WINDOW_USEC):
		drop += 1
	if drop > 0:
		_frames = _frames.slice(drop)


func _add_cost(us: int) -> void:
	_cost_usec += us
	_cost_frames += 1
	_cost_peak = maxi(_cost_peak, us)
	if _cost_frames >= 120:
		_cost_avg = float(_cost_usec) / float(_cost_frames)
		_cost_usec = 0
		_cost_frames = 0


func _record_ent(e: Ent) -> Array:
	_promote(e)
	var n: int = e.movers.size()
	var mxf: Array = []
	mxf.resize(n)
	var mvis := PackedByteArray()
	mvis.resize(n)
	for i in n:
		var m = e.movers[i]
		if is_instance_valid(m):
			mxf[i] = m.transform
			mvis[i] = 1 if m.visible else 0
		else:
			mxf[i] = e.mover_base_xf[i]
	var anims: Array = []
	for mx in e.mixers:
		var mixer = mx[0]
		if not is_instance_valid(mixer):
			anims.append(null)
		elif mx[1] != null:
			anims.append([mx[1].get_current_node(), mx[1].get_current_play_position()])
		elif mixer is AnimationPlayer:
			if mixer.is_playing():
				anims.append([mixer.current_animation, mixer.current_animation_position])
			else:
				anims.append(["", 0.0])
		else:
			# An AnimationTree with a blend-tree root has no single clip; its AnimationPlayer (if any) is its own row.
			anims.append(["(tree active)" if mixer.active else "(tree off)", 0.0])
	var vars: Array = []
	for w in e.watch_objs:
		var o = w[0]
		var ok: bool = is_instance_valid(o)
		# A freed watch object still takes its slots, so every frame keeps one column layout.
		for nm in w[1]:
			vars.append(o.get(nm) if ok else null)
	var lv: Array = []
	for l in e.layers:
		var mod = l[0]
		var row: Array = []
		if is_instance_valid(mod):
			row.append(mod.active)
			for nm in l[1]:
				row.append(mod.get(nm))
		lv.append(row)
	return [e.node.get_global_transform_interpolated(), mxf, mvis, anims, vars, lv]


## Children start "static" and are checked a slice per frame; the first change makes them a mover for good.
func _promote(e: Ent) -> void:
	e.age += 1
	var count: int = e.cands.size() if e.age <= WARM_FRAMES else mini(SLICE, e.cands.size())
	var i: int = 0
	while i < count and not e.cands.is_empty():
		i += 1
		var k: int = e.scan % e.cands.size()
		var c = e.cands[k]
		if not is_instance_valid(c):
			_drop_cand(e, k)
			continue
		if c.transform != e.cand_xf[k] or c.visible != e.cand_vis[k]:
			e.movers.append(c)
			e.mover_base_xf.append(e.cand_xf[k])
			e.mover_base_vis.append(e.cand_vis[k])
			_drop_cand(e, k)
		else:
			e.scan += 1


func _drop_cand(e: Ent, k: int) -> void:
	e.cands.remove_at(k)
	e.cand_xf.remove_at(k)
	e.cand_vis.remove_at(k)


func _on_skel(skel: Skeleton3D, e: Ent) -> void:
	if _frozen or not e.recording or get_tree().paused:
		return
	var t0 := Time.get_ticks_usec()
	var n := skel.get_bone_count()
	var poses: Array = []
	poses.resize(n)
	for b in n:
		poses[b] = skel.get_bone_pose(b)
	(_rec_now()["bones"] as Dictionary)[skel.get_instance_id()] = poses
	_cost_usec += Time.get_ticks_usec() - t0


func _input(event: InputEvent) -> void:
	if _frozen:
		_frozen_input(event)
		return
	if event is InputEventMouseMotion:
		_mouse_acc += (event as InputEventMouseMotion).relative
	elif event is InputEventKey and event.pressed and not event.echo and (event as InputEventKey).keycode == KEY_FREEZE:
		get_viewport().set_input_as_handled()
		_begin_freeze()


# --- entities --------------------------------------------------------------------------------------------------

func _scan_entities() -> void:
	var seen: Dictionary = {}
	var refs = get_node_or_null(^"/root/GameRefs")
	if refs != null:
		for p in refs.players:
			_consider(p, p == refs.player, seen)
	for g in [&"hostile", &"neutral", &"frame_debug_track"]:
		for n in get_tree().get_nodes_in_group(g):
			_consider(n, false, seen)
	for i in range(_ents.size() - 1, -1, -1):
		var e: Ent = _ents[i]
		if not is_instance_valid(e.node) or not seen.has(e.id):
			_unhook(e)
			_ent_by_id.erase(e.id)
			_ents.remove_at(i)
	if not _ents.is_empty():
		_discover(_ents[_rescan_i % _ents.size()], false)
		_rescan_i += 1


func _consider(n, is_player: bool, seen: Dictionary) -> void:
	if not (n is Node3D) or not is_instance_valid(n) or not n.is_inside_tree():
		return
	var id: int = n.get_instance_id()
	if seen.has(id):
		return
	seen[id] = true
	if _ent_by_id.has(id):
		(_ent_by_id[id] as Ent).is_player = is_player
		return
	var e := Ent.new()
	e.node = n
	e.id = id
	e.is_player = is_player
	_discover(e, true)
	_ents.append(e)
	_ent_by_id[id] = e


## Sort every child of the entity once. First pass: children start as static candidates. Later passes: a child
## that appeared since is a mover whose "before" state is hidden, so scrubbing back past its spawn hides it.
func _discover(e: Ent, first: bool) -> void:
	var stack: Array = [e.node]
	var budget: int = MAX_NODES
	var nwatch: int = 0
	for w in e.watch_objs:
		nwatch += (w[1] as Array).size()
	while not stack.is_empty() and budget > 0:
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n == e.node:
			if first:
				nwatch += _add_watch(e, n, MAX_VARS - nwatch)
			continue
		if e.known.has(n):
			continue
		e.known[n] = true
		budget -= 1
		if n is Node3D:
			if first:
				e.cands.append(n)
				e.cand_xf.append(n.transform)
				e.cand_vis.append(n.visible)
			else:
				e.movers.append(n)
				e.mover_base_xf.append(n.transform)
				e.mover_base_vis.append(false)
		if n is Skeleton3D:
			var cb := _on_skel.bind(n, e)
			n.skeleton_updated.connect(cb)
			e.skels.append(n)
			e.skel_cbs.append(cb)
		elif n is SkeletonModifier3D:
			if n.get_script() != null:
				e.layers.append([n, _script_vars(n, MAX_LAYER_VARS, false)])
		elif n is AnimationPlayer:
			e.mixers.append([n, null])
		elif n is AnimationTree:
			var pb = null
			if (n as AnimationTree).tree_root is AnimationNodeStateMachine:
				pb = n.get(&"parameters/playback")
			e.mixers.append([n, pb])
		elif n.get_script() != null and not (n is Node3D) and nwatch < MAX_VARS:
			# Script-only children (directors, controllers) hold the entity's state in this codebase.
			nwatch += _add_watch(e, n, MAX_VARS - nwatch)


func _add_watch(e: Ent, o: Object, room: int) -> int:
	if room <= 0:
		return 0
	var names := _script_vars(o, room, true)
	if names.is_empty():
		return 0
	e.watch_objs.append([o, names])
	e.watch_paths.append(String(e.node.get_path_to(o)) if o is Node else str(o))
	return names.size()


func _script_vars(o: Object, cap: int, filtered: bool) -> Array:
	var out: Array = []
	for p in o.get_property_list():
		if out.size() >= cap:
			break
		if not (int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE):
			continue
		if not WATCH_TYPES.has(int(p["type"])):
			continue
		if filtered and _var_re.search(p["name"]) == null:
			continue
		out.append(StringName(p["name"]))
	return out


func _unhook(e: Ent) -> void:
	for i in e.skels.size():
		var s = e.skels[i]
		if is_instance_valid(s) and s.skeleton_updated.is_connected(e.skel_cbs[i]):
			s.skeleton_updated.disconnect(e.skel_cbs[i])
	e.skels.clear()
	e.skel_cbs.clear()


# --- freeze / scrub --------------------------------------------------------------------------------------------

func _begin_freeze() -> void:
	if _frozen or _frames.size() < 2 or get_tree().paused:
		return
	var net = get_node_or_null(^"/root/NetSession")
	if net != null and net.get("active") == true:
		return
	_frozen = true
	_saved.clear()
	for e in _ents:
		if not is_instance_valid(e.node):
			continue
		var mxf: Array = []
		var mvis: Array = []
		for m in e.movers:
			mxf.append(m.transform if is_instance_valid(m) else Transform3D())
			mvis.append(m.visible if is_instance_valid(m) else false)
		var raw: Array = []
		var mods: Array = []
		for s in e.skels:
			var poses: Array = []
			if is_instance_valid(s):
				# Outside skeleton_updated the pose is the unmodified one, which is what must come back on resume.
				for b in s.get_bone_count():
					poses.append(s.get_bone_pose(b))
				# Modifiers would re-run on top of a recorded (already modified) pose, so they sit out the freeze.
				for c in s.get_children():
					if c is SkeletonModifier3D:
						mods.append([c, c.active])
						c.active = false
			raw.append(poses)
		_saved.append([e, e.node.global_transform, mxf, mvis, raw, mods, e.movers.size()])
	var cam := get_viewport().get_camera_3d()
	_saved_cam = [cam, cam.global_transform, cam.fov] if cam != null else []
	get_tree().paused = true
	set_physics_process(true)
	_cursor = _frames.size() - 1
	_notice = ""
	_show_ui(true)
	_apply(_cursor)


func _end_freeze() -> void:
	if not _frozen:
		return
	for s in _saved:
		var e: Ent = s[0]
		if not is_instance_valid(e.node):
			continue
		e.node.global_transform = s[1]
		var n: int = s[6]
		for i in n:
			var m = e.movers[i]
			if is_instance_valid(m):
				m.transform = s[2][i]
				m.visible = s[3][i]
		for si in e.skels.size():
			_set_pose(e.skels[si], s[4][si])
		for md in s[5]:
			if is_instance_valid(md[0]):
				md[0].active = md[1]
		e.node.reset_physics_interpolation()
	if not _saved_cam.is_empty() and is_instance_valid(_saved_cam[0]):
		_saved_cam[0].global_transform = _saved_cam[1]
		_saved_cam[0].fov = _saved_cam[2]
		_saved_cam[0].reset_physics_interpolation()
	_saved.clear()
	_saved_cam = []
	_frozen = false
	set_physics_process(false)
	_show_ui(false)
	if get_tree().paused:
		get_tree().paused = false
	# Frames recorded across the freeze would read as one huge step; the ring restarts its clock instead.
	_cur = {}


## Something else unpaused the tree (console, menu): put the live state back before any sim tick runs on it.
func _watchdog() -> void:
	if _frozen and not get_tree().paused:
		_end_freeze()


func _physics_process(_dt: float) -> void:
	_watchdog()


func _apply(idx: int) -> void:
	var rec: Dictionary = _frames[idx]
	var ents: Dictionary = rec["ents"]
	for s in _saved:
		var e: Ent = s[0]
		if not is_instance_valid(e.node):
			continue
		var ef = ents.get(e.id)
		var n: int = s[6]
		if ef == null:
			e.node.global_transform = s[1]
			for i in n:
				if is_instance_valid(e.movers[i]):
					e.movers[i].transform = s[2][i]
					e.movers[i].visible = s[3][i]
		else:
			e.node.global_transform = ef[0]
			var mxf: Array = ef[1]
			var mvis: PackedByteArray = ef[2]
			for i in n:
				var m = e.movers[i]
				if not is_instance_valid(m):
					continue
				if i < mxf.size():
					m.transform = mxf[i]
					m.visible = mvis[i] == 1
				else:
					m.transform = e.mover_base_xf[i]
					m.visible = e.mover_base_vis[i]
		for si in e.skels.size():
			var sk = e.skels[si]
			if not is_instance_valid(sk):
				continue
			var poses = null
			if ef != null:
				var sid: int = sk.get_instance_id()
				for back in BONE_FALLBACK:
					if idx - back < 0:
						break
					poses = (_frames[idx - back]["bones"] as Dictionary).get(sid)
					if poses != null:
						break
			_set_pose(sk, poses if poses != null else s[4][si])
		e.node.reset_physics_interpolation()
	if rec.has("cam") and not _saved_cam.is_empty() and is_instance_valid(_saved_cam[0]) and rec["cam"] == _saved_cam[0]:
		_saved_cam[0].global_transform = rec["cam_xf"]
		_saved_cam[0].fov = rec["cam_fov"]
		_saved_cam[0].reset_physics_interpolation()
	_refresh_ui()


func _set_pose(sk, poses) -> void:
	if not is_instance_valid(sk) or poses == null:
		return
	var n: int = mini(sk.get_bone_count(), (poses as Array).size())
	for b in n:
		var t: Transform3D = poses[b]
		sk.set_bone_pose_position(b, t.origin)
		sk.set_bone_pose_rotation(b, t.basis.get_rotation_quaternion())
		sk.set_bone_pose_scale(b, t.basis.get_scale())


func _frozen_input(event: InputEvent) -> void:
	var step: int = 0
	if event is InputEventMouseButton and event.pressed:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			step = -1
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			step = 1
	elif event is InputEventKey and event.pressed:
		var k := event as InputEventKey
		var big: int = 10 if k.shift_pressed else 1
		match k.keycode:
			KEY_LEFT, KEY_A:
				step = -big
			KEY_RIGHT, KEY_D:
				step = big
			KEY_HOME:
				step = -_frames.size()
			KEY_END:
				step = _frames.size()
			KEY_C:
				if not k.echo:
					_capture()
			KEY_FREEZE:
				if not k.echo and not _capturing:
					get_viewport().set_input_as_handled()
					_end_freeze()
					return
	if step != 0 and not _capturing:
		_cursor = clampi(_cursor + step, 0, _frames.size() - 1)
		_notice = ""
		_apply(_cursor)
	if event is InputEventKey or event is InputEventMouseButton:
		get_viewport().set_input_as_handled()


# --- capture ---------------------------------------------------------------------------------------------------

func _capture() -> void:
	if _capturing:
		return
	_capturing = true
	var rec: Dictionary = _frames[_cursor]
	_ui.visible = false
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	_ui.visible = true
	var root_dir := ProjectSettings.globalize_path(CAPTURE_DIR)
	DirAccess.make_dir_recursive_absolute(root_dir)
	if not FileAccess.file_exists(root_dir.path_join(".gdignore")):
		# Keeps the editor from importing every screenshot.
		FileAccess.open(root_dir.path_join(".gdignore"), FileAccess.WRITE)
	var stamp := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	var dir := root_dir.path_join("%s_f%d" % [stamp, int(rec["f"])])
	DirAccess.make_dir_recursive_absolute(dir)
	img.save_png(dir.path_join("screenshot.png"))
	var fj := FileAccess.open(dir.path_join("frame.json"), FileAccess.WRITE)
	if fj != null:
		fj.store_string(JSON.stringify(_frame_dump(_cursor), "  ", false))
	var lj := FileAccess.open(dir.path_join("live_at_freeze.json"), FileAccess.WRITE)
	if lj != null:
		lj.store_string(JSON.stringify(_live_dump(), "  ", false))
	DisplayServer.clipboard_set(dir)
	_notice = "saved " + dir + "  (path copied)"
	_capturing = false
	_refresh_ui()


func _frame_dump(idx: int) -> Dictionary:
	var rec: Dictionary = _frames[idx]
	var last: Dictionary = _frames[_frames.size() - 1]
	var out := {
		"frame": rec["f"],
		"physics_tick": rec["pf"],
		"frames_before_freeze": _frames.size() - 1 - idx,
		"seconds_before_freeze": snappedf(float(int(last["t"]) - int(rec["t"])) / 1e6, 0.0001),
		"input_held": _held_names(int(rec["in"])),
		"mouse_delta": _js(rec["md"]),
		"note": "Recorded per rendered frame. 'vars' is the state-like subset (name filter); live_at_freeze.json has every script var at the freeze.",
	}
	if rec.has("cam_xf"):
		out["camera"] = {"node": _js(rec["cam"]), "transform": _js(rec["cam_xf"]), "fov": snappedf(rec["cam_fov"], 0.01)}
	var ents_out: Array = []
	var ents: Dictionary = rec["ents"]
	for e in _ents:
		if not ents.has(e.id):
			continue
		var ef: Array = ents[e.id]
		var d := {"name": _js(e.node), "player": e.is_player, "transform": _js(ef[0])}
		var anims: Array = []
		for i in mini(e.mixers.size(), (ef[3] as Array).size()):
			var a = ef[3][i]
			if a != null and is_instance_valid(e.mixers[i][0]):
				anims.append({"node": String(e.node.get_path_to(e.mixers[i][0])), "clip": str(a[0]), "time": snappedf(float(a[1]), 0.0001)})
		d["animation"] = anims
		var vars := {}
		var vi: int = 0
		var vals: Array = ef[4]
		for wi in e.watch_objs.size():
			var w = e.watch_objs[wi]
			var block := {}
			for nm in w[1]:
				if vi < vals.size():
					block[String(nm)] = _js(vals[vi])
				vi += 1
			vars[e.watch_paths[wi]] = block
		d["vars"] = vars
		var layers := {}
		for li in mini(e.layers.size(), (ef[5] as Array).size()):
			var l = e.layers[li]
			var row: Array = ef[5][li]
			if row.is_empty() or not is_instance_valid(l[0]):
				continue
			var block := {"active": row[0]}
			for ni in (l[1] as Array).size():
				if ni + 1 < row.size():
					block[String(l[1][ni])] = _js(row[ni + 1])
			layers[String(e.node.get_path_to(l[0]))] = block
		d["framegame_layers"] = layers
		var bones := {}
		for sk in e.skels:
			if not is_instance_valid(sk):
				continue
			var poses = (rec["bones"] as Dictionary).get(sk.get_instance_id())
			if poses == null:
				continue
			var pb := {}
			for b in mini(sk.get_bone_count(), (poses as Array).size()):
				pb[sk.get_bone_name(b)] = _js(poses[b])
			bones[String(e.node.get_path_to(sk))] = pb
		d["bone_poses_local"] = bones
		ents_out.append(d)
	out["entities"] = ents_out
	return out


## Every script var (any type) of each recorded entity and its script children, as they stand at the freeze.
func _live_dump() -> Dictionary:
	var out := {"frame": _frames[_frames.size() - 1]["f"], "entities": {}}
	for s in _saved:
		var e: Ent = s[0]
		if not is_instance_valid(e.node):
			continue
		var objs: Dictionary = {}
		var stack: Array = [e.node]
		var budget: int = MAX_NODES
		while not stack.is_empty() and budget > 0:
			var n: Node = stack.pop_back()
			budget -= 1
			for c in n.get_children():
				stack.append(c)
			if n.get_script() == null:
				continue
			var block := {}
			for p in n.get_property_list():
				if int(p["usage"]) & PROPERTY_USAGE_SCRIPT_VARIABLE:
					block[p["name"]] = _js(n.get(p["name"]))
			objs[String(e.node.get_path_to(n)) if n != e.node else "."] = block
		out["entities"][String(e.node.name)] = objs
	return out


func _held_names(mask: int) -> Array:
	var out: Array = []
	for i in _actions.size():
		if mask & (1 << i):
			out.append(String(_actions[i]))
	return out


func _js(v):
	match typeof(v):
		TYPE_FLOAT:
			return snappedf(v, 0.0001)
		TYPE_VECTOR2:
			return [snappedf(v.x, 0.0001), snappedf(v.y, 0.0001)]
		TYPE_VECTOR3:
			return [snappedf(v.x, 0.0001), snappedf(v.y, 0.0001), snappedf(v.z, 0.0001)]
		TYPE_QUATERNION:
			return _js((v as Quaternion).get_euler() * (180.0 / PI))
		TYPE_TRANSFORM3D:
			var t: Transform3D = v
			return {"pos": _js(t.origin), "rot_deg": _js(t.basis.get_euler() * (180.0 / PI)), "scale": _js(t.basis.get_scale())}
		TYPE_BASIS:
			return _js((v as Basis).get_euler() * (180.0 / PI))
		TYPE_COLOR:
			return [snappedf(v.r, 0.001), snappedf(v.g, 0.001), snappedf(v.b, 0.001), snappedf(v.a, 0.001)]
		TYPE_STRING_NAME, TYPE_NODE_PATH:
			return str(v)
		TYPE_OBJECT:
			if not is_instance_valid(v):
				return null
			if v is Node:
				return String(v.name)
			if v is Resource and v.resource_path != "":
				return v.resource_path
			return v.get_class()
		TYPE_ARRAY:
			if (v as Array).size() > 32:
				return "[Array of %d]" % (v as Array).size()
			return (v as Array).map(func(x): return _js(x))
		TYPE_DICTIONARY:
			if (v as Dictionary).size() > 32:
				return "{Dictionary of %d}" % (v as Dictionary).size()
			var d := {}
			for k in v:
				d[str(k)] = _js(v[k])
			return d
		TYPE_BOOL, TYPE_INT, TYPE_STRING, TYPE_NIL:
			return v
	if typeof(v) >= TYPE_PACKED_BYTE_ARRAY:
		return "[%s of %d]" % [type_string(typeof(v)), v.size()]
	return str(v)


# --- overlay ---------------------------------------------------------------------------------------------------

func _show_ui(on: bool) -> void:
	if on and _ui == null:
		_ui = CanvasLayer.new()
		_ui.layer = 127
		_ui.process_mode = Node.PROCESS_MODE_ALWAYS
		add_child(_ui)
		var bar := ColorRect.new()
		bar.color = Color(0, 0, 0, 0.55)
		bar.anchor_left = 0.0
		bar.anchor_right = 1.0
		bar.anchor_top = 1.0
		bar.anchor_bottom = 1.0
		bar.offset_top = -92.0
		bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_ui.add_child(bar)
		_ui_text = Label.new()
		_ui_text.position = Vector2(16, 8)
		_ui_text.add_theme_font_size_override("font_size", 16)
		_ui_text.add_theme_constant_override("outline_size", 4)
		_ui_text.add_theme_color_override("font_outline_color", Color.BLACK)
		bar.add_child(_ui_text)
		_ui_track = ColorRect.new()
		_ui_track.color = Color(1, 1, 1, 0.25)
		_ui_track.anchor_right = 1.0
		_ui_track.offset_left = 16.0
		_ui_track.offset_right = -16.0
		_ui_track.offset_top = 80.0
		_ui_track.offset_bottom = 84.0
		bar.add_child(_ui_track)
		_ui_cursor = ColorRect.new()
		_ui_cursor.color = Color(1, 0.85, 0.2)
		_ui_cursor.size = Vector2(3, 12)
		_ui_track.add_child(_ui_cursor)
	if _ui != null:
		_ui.visible = on


func _refresh_ui() -> void:
	if _ui == null or _frames.is_empty():
		return
	var rec: Dictionary = _frames[_cursor]
	var last: Dictionary = _frames[_frames.size() - 1]
	var back: int = _frames.size() - 1 - _cursor
	var secs: float = float(int(last["t"]) - int(rec["t"])) / 1e6
	var line2 := ""
	for e in _ents:
		if e.is_player and (rec["ents"] as Dictionary).has(e.id):
			var anims: Array = rec["ents"][e.id][3]
			for a in anims:
				if a != null and str(a[0]) != "":
					line2 += "%s @%.2f   " % [a[0], a[1]]
			break
	line2 += "held: " + " ".join(_held_names(int(rec["in"])))
	_ui_text.text = "FRAME DEBUGGER   frame -%d of %d   (-%.2f s)   tick %d\n%s\n%s" % [back, _frames.size() - 1, secs,
			int(rec["pf"]), line2, _notice if _notice != "" else
			"Left/Right or A/D or wheel: 1 frame   Shift: 10   Home/End   C: capture   F9: resume"]
	var w: float = _ui_track.size.x
	_ui_cursor.position = Vector2(w * float(_cursor) / float(maxi(1, _frames.size() - 1)) - 1.0, -4.0)


# --- console ---------------------------------------------------------------------------------------------------

func _register_cmd() -> void:
	var refs = get_node_or_null(^"/root/GameRefs")
	if refs == null or refs.player == null or not is_instance_valid(refs.player):
		return
	var con = refs.player.get("dev_console")
	if con != null and con.has_method(&"register_command"):
		con.register_command("framedebug", "Frame debugger: on/off, or cost and memory (once on, F9 freezes and scrubs).",
				"[on | off | stats]", func(args: Array): _cmd(con, args))


func _cmd(con, args: Array) -> void:
	var w := str(args[0]).to_lower() if not args.is_empty() else "stats"
	if w in ["on", "off"]:
		_Sw.set_value(&"frame_debugger", w == "on")
		con.log_success("frame debugger %s%s" % [w, " (F9 to freeze)" if w == "on" else ""])
	else:
		con.log_info(stats_line())


func stats_line() -> String:
	if not _enabled:
		return "frame debugger off (framedebug on)"
	var secs: float = 0.0
	if _frames.size() > 1:
		secs = float(int(_frames[_frames.size() - 1]["t"]) - int(_frames[0]["t"])) / 1e6
	var bones: int = 0
	if not _frames.is_empty():
		for k in _frames[_frames.size() - 1]["bones"]:
			bones += (_frames[_frames.size() - 1]["bones"][k] as Array).size()
	# Rough: ~40 bytes per recorded Variant, 64 per bone Transform3D.
	var mb: float = float(_frames.size()) * float(_cells_last * 40 + bones * 64) / 1048576.0
	return "frame debugger: %d frames (%.1f s), %d entities, %.0f us/frame avg, %d us peak, ~%.0f MB" % [
			_frames.size(), secs, _ents.size(), _cost_avg, _cost_peak, mb]
