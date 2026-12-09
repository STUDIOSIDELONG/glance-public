## [DIXEL-MEMORY 2026-12-09] Objects remember how they were fought. the designer's dixels (dixel.gdshaderinc) become a
## permanent record: every resolved hit, parry and block on an object that opted in leaves a MARK on it, marks are
## saved across sessions, and a shader redraws them as dixels from the list. Pitch (owner loved it, Dec 9): "the masks
## remember you ... the dixels on it are literally a record: where you hit it, how long the fight went, whether you
## parried or brute-forced it", later read by the learning system as a rumour network about the player's habits.
##
## Store events, not textures. A mark is 16 bytes (MARK_BYTES; layout in _pack): position in the canvas's local frame
## (mm), its normal, kind, strength, seed and the unix time. An object keeps at most MAX_MARKS; past that the oldest
## folds into its nearest neighbour (which grows stronger and so wider and darker), and a new hit within MERGE_M of a
## same-kind mark deepens that mark instead of adding one. So the spots the player keeps hitting become worn patches:
## the wear IS the habit record. Objects nobody marked cost nothing: no bytes, no material of their own.
##
## Opting in: the host draws its marks on a CANVAS (a MeshInstance3D whose shader includes dixel_marks.gdshaderinc,
## features/dev_test/dither/) and calls bind(host, canvas, mat) once. Marks are stored in the canvas's own frame, so
## they ride every swing of a bone-attached canvas. The newest GPU_MARKS go to the material as two vec4 arrays.
## Hits arrive from CombatSystem's two settle exits (resolve_committed_phase_attack, apply_damage) through
## note_hit / note_shot: one dictionary lookup rejects any target that is not bound.
##
## Identity is core/entity_identity.gd, the same key the knowledge store and enemy learning use, so a placed object
## is the same object every visit and habit() lines up with what an enemy learned or heard.
## MP: hits are recorded where they settle (the host; clients report theirs), so a mark is already one event.
## Replicating marks to clients is not built: a 16-byte event per hit is the planned path.
## Design rule (owner, Dec 9): CARE IS NOT RESTORATION. Cleaning or mending may lift dust and soften grime, but never
## fully resets an object's marks: some history always stays, because the object is accepted as what it is, not as what
## it was. Any future care path lowers strength or folds marks, never empties the list. `wipe` is a dev tool, not care.
## Switch: `enabled` (on). Off = nothing records, nothing binds; saved marks stay on disk.
## Lives under the tree root while anything is bound (like FogWear), saves every SAVE_EVERY_S and on exit.
## Use through a preload const (no class_name).
extends Node

const _EntityId = preload("res://addons/glance_commons/core/entity_identity.gd")

static var enabled: bool = true   # status=needs-testing owner=dixel-memory

const NODE_NAME := "DixelMarks"
const MARK_BYTES := 16
## Kept per object; 64 x 16 B = 1 KB, the per-object save budget.
const MAX_MARKS := 64
## Sent to the shader (the newest). Must match DM_MAX in dixel_marks.gdshaderinc.
const GPU_MARKS := 32
## A same-kind hit this close (canvas m) to an existing mark deepens it instead of adding one.
const MERGE_M := 0.035
## Strength is stored as a byte in steps of 1/STRENGTH_STEPS; a mark tops out at 255 / STRENGTH_STEPS.
const STRENGTH_STEPS := 32.0
## Mark kinds (dixel_marks.gdshaderinc draws each its own way; keep the numbers in step).
enum Kind { SHOT, STAB, SWIPE, PARRY, SLAM, BLOCK }
const KIND_NAMES: PackedStringArray = ["shot", "stab", "swipe", "parry", "slam", "block"]
## Strength by how the hit was delivered: a charged hit marks deeper, a light touch shallower.
const STRENGTH_BASE := 1.0
const STRENGTH_CHARGED := 2.0
const STRENGTH_LIGHT := 0.6
const SAVE_EVERY_S := 30.0
const SAVE_PATH := "user://dixel_marks/marks.dmk"
const MAGIC := "DMK1"

var _marks: Dictionary = {}     # entity key -> PackedByteArray (MARK_BYTES per mark, oldest first)
var _bound: Dictionary = {}     # host instance id -> {key, canvas_id, mat}
var _dirty_save := false
var _save_t := 0.0
## Cost counters (bytes and record time), read by `dixelmarks stats` and the docs.
var records := 0
var record_usec := 0


## The live store. Held here as well as under the root because the first bind comes from a scene's _ready, while the
## root is busy and the node can only join it deferred; it clears itself when it leaves the tree.
static var _store: Node = null


static func get_store(tree: SceneTree, create: bool = false):
	if tree == null:
		return null
	if is_instance_valid(_store) and not _store.is_queued_for_deletion():
		return _store
	if not create:
		return null
	var s = load("res://addons/glance_commons/core/world/mark_memory.gd").new()
	s.name = NODE_NAME
	s._load()   # now, not in _ready: the bind that made it pushes saved marks before the deferred add lands
	_store = s
	tree.root.add_child.call_deferred(s)
	return s


## Opt a host in: its marks draw on `canvas` (a MeshInstance3D wearing `mat`, whose shader includes
## dixel_marks.gdshaderinc), stored in the canvas's local frame. Pushes what the host already remembers.
static func bind(host: Node3D, canvas: Node3D, mat: ShaderMaterial) -> void:
	if not enabled or host == null or canvas == null or mat == null or not host.is_inside_tree():
		return
	var s = get_store(host.get_tree(), true)
	var id := host.get_instance_id()
	s._bound[id] = {"key": _EntityId.of(host), "canvas_id": canvas.get_instance_id(), "mat": mat}
	if not host.tree_exiting.is_connected(s._unbind):
		host.tree_exiting.connect(s._unbind.bind(id), CONNECT_ONE_SHOT)
	s._push(id)


## A settled committed attack (CombatSystem.resolve_committed_phase_attack): the context and result say the kind.
static func note_hit(target: Object, attacker: Object, ctx: Dictionary, result: Dictionary) -> void:
	if not result.get("accepted", false) or result.get("duplicate", false) or result.get("pending", false) or not is_bound(target):
		return
	var s = get_store((target as Node3D).get_tree())
	var kind: int = Kind.SHOT
	if ctx.get("slam_contact", false):
		kind = Kind.SLAM
	elif ctx.has("parry_direction") and ctx.get("preserve_return_rewards", false):
		kind = Kind.PARRY
	elif result.get("blocked", false) or result.get("shield_contact", false):
		kind = Kind.BLOCK
	elif ctx.get("lance", false) and not ctx.get("lance_projectile", false):
		kind = Kind.SWIPE if int(ctx.get("lance_swipe_side", 0)) != 0 else Kind.STAB
	var strength := STRENGTH_BASE
	if ctx.get("committed_max_charge", false) or ctx.get("fully_charged_shot", false):
		strength = STRENGTH_CHARGED
	elif ctx.get("light_hit", false) or ctx.get("light_melee", false):
		strength = STRENGTH_LIGHT
	var p = ctx.get("point", null)
	if not (p is Vector3) or p == Vector3.INF:
		p = result.get("lance_contact_point", null)
	s._record(target, attacker, p, kind, strength, ctx.get("normal", null))


## True when `target` draws marks: the settle exits ask this before doing any work of their own for a mark.
static func is_bound(target: Object) -> bool:
	if not enabled or not (target is Node3D) or not (target as Node3D).is_inside_tree():
		return false
	var s = get_store((target as Node3D).get_tree())
	return s != null and s._bound.has(target.get_instance_id())


## A gun hit (CombatSystem.apply_damage), with its contact point when the weapon has one. A deflected bullet (the
## board's exposed stab or parry bar) only scuffs: a BLOCK mark.
static func note_shot(target: Object, attacker: Object, impact_point, deflected: bool = false) -> void:
	if not is_bound(target):
		return
	get_store((target as Node3D).get_tree())._record(target, attacker, impact_point, Kind.BLOCK if deflected else Kind.SHOT, STRENGTH_BASE)


## What `host` remembers, for the learning system: mark count and strength per kind, and the strength-weighted mean
## position and normal of its marks in its canvas frame (the player's favourite spot on it). Empty when unmarked.
static func habit(host: Node) -> Dictionary:
	var s = get_store(host.get_tree()) if host != null and host.is_inside_tree() else null
	if s == null:
		return {}
	var buf: PackedByteArray = s._marks.get(_EntityId.of(host), PackedByteArray())
	var n := buf.size() / MARK_BYTES
	if n == 0:
		return {}
	var counts := {}
	var sum_p := Vector3.ZERO
	var sum_n := Vector3.ZERO
	var sum_w := 0.0
	for i in n:
		var m := _unpack(buf, i)
		var k: String = KIND_NAMES[m.kind] if m.kind < KIND_NAMES.size() else "?"
		var c: Vector2 = counts.get(k, Vector2.ZERO)
		counts[k] = c + Vector2(1.0, m.strength)
		sum_p += m.pos * m.strength
		sum_n += m.normal * m.strength
		sum_w += m.strength
	return {"marks": n, "kinds": counts, "spot": sum_p / sum_w, "facing": sum_n.normalized()}


## Forget every mark on `host` (null = every object), and save the forgetting.
static func wipe(tree: SceneTree, host: Node = null) -> int:
	var s = get_store(tree)
	if s == null:
		s = get_store(tree, true)
	var n: int = s._marks.size()
	if host != null:
		n = 1 if s._marks.erase(_EntityId.of(host)) else 0
	else:
		s._marks.clear()
	for id in s._bound:
		s._push(id)
	s._dirty_save = true
	s._save()
	return n


## One line of cost numbers for the console and the docs.
static func stats(tree: SceneTree) -> String:
	var s = get_store(tree)
	if s == null:
		return "dixel marks: nothing bound"
	var total := 0
	var bytes := 0
	for k in s._marks:
		total += s._marks[k].size() / MARK_BYTES
		bytes += s._marks[k].size()
	var avg: float = float(s.record_usec) / maxf(1.0, float(s.records))
	return "dixel marks: %d objects, %d marks, %d B in memory, %d bound; %d records at %.1f us each" % [s._marks.size(), total, bytes, s._bound.size(), s.records, avg]


func _exit_tree() -> void:
	_save()
	if _store == self:
		_store = null


func _process(delta: float) -> void:
	if not _dirty_save:
		return
	_save_t += delta
	if _save_t >= SAVE_EVERY_S:
		_save()


func _unbind(id: int) -> void:
	_bound.erase(id)


func _record(target: Node3D, attacker: Object, world_p, kind: int, strength: float, world_n = null) -> void:
	var t0 := Time.get_ticks_usec()
	var b: Dictionary = _bound[target.get_instance_id()]
	var canvas := instance_from_id(b.canvas_id) as Node3D
	if canvas == null:
		_bound.erase(target.get_instance_id())
		return
	if not (world_p is Vector3) or world_p == Vector3.INF:
		world_p = _contact(target, attacker)
	var inv := canvas.global_transform.affine_inverse()
	var lp: Vector3 = inv * (world_p as Vector3)
	# The contact's own normal when the route has one (lance contacts); else outward from the canvas mesh's middle,
	# right for the round bodies that carry marks so far (the bag, masks).
	var nrm: Vector3
	if world_n is Vector3 and (world_n as Vector3).length_squared() > 1e-6:
		nrm = (inv.basis * (world_n as Vector3)).normalized()
	else:
		var mi := canvas as MeshInstance3D
		var centre: Vector3 = mi.get_aabb().get_center() if mi != null else Vector3.ZERO
		var out: Vector3 = lp - centre
		out.y *= 0.25   # taller than wide: lean the guessed normal toward the horizontal
		nrm = out.normalized() if out.length_squared() > 1e-6 else Vector3.FORWARD
	var key: String = b.key
	var buf: PackedByteArray = _marks.get(key, PackedByteArray())
	var n := buf.size() / MARK_BYTES
	var now := int(Time.get_unix_time_from_system())
	# A hit on a mark of the same kind deepens it: the habit wears one spot instead of filling the list.
	var near := -1
	var near_d := MERGE_M
	for i in n:
		if buf[i * MARK_BYTES + 8] != kind:
			continue
		var d: float = _pos(buf, i).distance_to(lp)
		if d < near_d:
			near_d = d
			near = i
	if near >= 0:
		var o := near * MARK_BYTES + 9
		buf[o] = mini(255, buf[o] + int(roundf(strength * STRENGTH_STEPS)))
		buf.encode_u32(near * MARK_BYTES + 12, now)
	else:
		if n >= MAX_MARKS:
			buf = _fold_oldest(buf)
		buf.append_array(_pack(lp, nrm, kind, strength, randi() & 0xFFFF, now))
	_marks[key] = buf
	_dirty_save = true
	_push(target.get_instance_id())
	records += 1
	record_usec += Time.get_ticks_usec() - t0


## The oldest mark joins its nearest neighbour: that one gains its strength, so old fights become wear, not loss.
func _fold_oldest(buf: PackedByteArray) -> PackedByteArray:
	var n := buf.size() / MARK_BYTES
	var old_p := _pos(buf, 0)
	var best := 1
	var best_d := INF
	for i in range(1, n):
		var d: float = _pos(buf, i).distance_to(old_p)
		if d < best_d:
			best_d = d
			best = i
	var o := best * MARK_BYTES + 9
	buf[o] = mini(255, buf[o] + buf[9])
	return buf.slice(MARK_BYTES)


## Where a hit with no contact point landed: a ray from the attacker's chest to the target's aim point, else the aim
## point itself.
func _contact(target: Node3D, attacker: Object) -> Vector3:
	var aim: Vector3 = target.get_aim_point() if target.has_method("get_aim_point") else target.global_position
	if not (attacker is Node3D):
		return aim
	var from: Vector3 = (attacker as Node3D).global_position + Vector3.UP * 1.2
	var q := PhysicsRayQueryParameters3D.create(from, aim + (aim - from).normalized() * 0.5)
	if attacker is CollisionObject3D:
		q.exclude = [(attacker as CollisionObject3D).get_rid()]
	var hit := target.get_world_3d().direct_space_state.intersect_ray(q)
	# The body may be a child collider of the host (a bag's head, a mask's shell).
	if not hit.is_empty() and (hit.collider == target or target.is_ancestor_of(hit.collider)):
		return hit.position
	return aim


func _push(id: int) -> void:
	var b: Dictionary = _bound.get(id, {})
	if b.is_empty():
		return
	var mat: ShaderMaterial = b.mat
	var buf: PackedByteArray = _marks.get(b.key, PackedByteArray())
	var n := buf.size() / MARK_BYTES
	var first := maxi(0, n - GPU_MARKS)
	var pos := PackedVector4Array()
	var info := PackedVector4Array()
	pos.resize(GPU_MARKS)
	info.resize(GPU_MARKS)
	for i in range(first, n):
		var o := i * MARK_BYTES
		var p := _pos(buf, i)
		var nm := _unoct(Vector2(buf.decode_s8(o + 6), buf.decode_s8(o + 7)) / 127.0)
		# info.w: the kind in the whole part, the seed (0..1) in the fraction.
		pos[i - first] = Vector4(p.x, p.y, p.z, buf[o + 9] / STRENGTH_STEPS)
		info[i - first] = Vector4(nm.x, nm.y, nm.z, float(buf[o + 8]) + float(buf.decode_u16(o + 10)) / 65536.0)
	mat.set_shader_parameter("dm_count", n - first)
	mat.set_shader_parameter("dm_pos", pos)
	mat.set_shader_parameter("dm_info", info)


## 16 bytes: 0-5 position (int16 mm x3), 6-7 normal (octahedral int8 x2), 8 kind, 9 strength (1/STRENGTH_STEPS),
## 10-11 seed, 12-15 unix time (s).
static func _pack(p: Vector3, n: Vector3, kind: int, strength: float, seed: int, t: int) -> PackedByteArray:
	var b := PackedByteArray()
	b.resize(MARK_BYTES)
	b.encode_s16(0, clampi(roundi(p.x * 1000.0), -32767, 32767))
	b.encode_s16(2, clampi(roundi(p.y * 1000.0), -32767, 32767))
	b.encode_s16(4, clampi(roundi(p.z * 1000.0), -32767, 32767))
	var o := _oct(n)
	b.encode_s8(6, clampi(roundi(o.x * 127.0), -127, 127))
	b.encode_s8(7, clampi(roundi(o.y * 127.0), -127, 127))
	b[8] = kind
	b[9] = clampi(roundi(strength * STRENGTH_STEPS), 1, 255)
	b.encode_u16(10, seed)
	b.encode_u32(12, t)
	return b


## Just a mark's position: the per-hit merge scans read only this, so they skip building a Dictionary per mark.
static func _pos(b: PackedByteArray, i: int) -> Vector3:
	var o := i * MARK_BYTES
	return Vector3(b.decode_s16(o), b.decode_s16(o + 2), b.decode_s16(o + 4)) / 1000.0


static func _unpack(b: PackedByteArray, i: int) -> Dictionary:
	var o := i * MARK_BYTES
	return {
		"pos": Vector3(b.decode_s16(o), b.decode_s16(o + 2), b.decode_s16(o + 4)) / 1000.0,
		"normal": _unoct(Vector2(b.decode_s8(o + 6), b.decode_s8(o + 7)) / 127.0),
		"kind": b[o + 8],
		"strength": b[o + 9] / STRENGTH_STEPS,
		"seed": b.decode_u16(o + 10),
		"time": b.decode_u32(o + 12),
	}


static func _oct(n: Vector3) -> Vector2:
	var v := n / (absf(n.x) + absf(n.y) + absf(n.z))
	if v.z < 0.0:
		return Vector2((1.0 - absf(v.y)) * signf(v.x), (1.0 - absf(v.x)) * signf(v.y))
	return Vector2(v.x, v.y)


static func _unoct(e: Vector2) -> Vector3:
	var v := Vector3(e.x, e.y, 1.0 - absf(e.x) - absf(e.y))
	if v.z < 0.0:
		v = Vector3((1.0 - absf(e.y)) * signf(e.x), (1.0 - absf(e.x)) * signf(e.y), v.z)
	return v.normalized()


func _save() -> void:
	if not _dirty_save:
		return
	_dirty_save = false
	_save_t = 0.0
	DirAccess.make_dir_recursive_absolute(SAVE_PATH.get_base_dir())
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f == null:
		push_warning("[dixel marks] can't write %s" % SAVE_PATH)
		return
	f.store_buffer(MAGIC.to_ascii_buffer())
	f.store_32(_marks.size())
	for key: String in _marks:
		f.store_pascal_string(key)
		f.store_32(_marks[key].size())
		f.store_buffer(_marks[key])


func _load() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var f := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if f == null or f.get_buffer(4).get_string_from_ascii() != MAGIC:
		push_warning("[dixel marks] %s is not a marks file; starting fresh" % SAVE_PATH)
		return
	var n := f.get_32()
	for i in n:
		var key := f.get_pascal_string()
		var size := f.get_32()
		_marks[key] = f.get_buffer(size)
