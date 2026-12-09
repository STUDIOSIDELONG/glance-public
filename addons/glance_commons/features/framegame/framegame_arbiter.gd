extends RefCounted
## [FRAMEGAME 2026-12-09, item 34] The pose arbiter: ONE place that decides which framegame layer owns
## each bone group, instead of each layer carrying its own "stand down if that other layer is on" gate.
## Shared by every layer of a rig through framegame_motion.gd (`motion.arbiter`).
##
## Each layer (or a rig state that owns bones outside framegame, like the rig's lock look) declares per
## bone GROUP a claim: an id, a priority and a mode.
## - OWN: exclusive. The highest-priority OWN claim that wants the group this frame owns it; OWN claims
##   at that same priority co-own it. Every other OWN claimant skips its write for that group.
## - ADD: an accent drawn on whatever the owner left (breath, squash, the aim turns' counters). Always
##   allowed; declared so the arbiter's table lists every writer of a group.
## - READ: reads the group only (listed for the record).
## Ownership changes pose to pose: a HIGHER-priority claim takes a group over on the frame it wants it
## (a decisive snap), a hand-back DOWN to a lower claim waits for the next drawing (motion.draw_tick).
## The decision is taken lazily, once per frame, at the first query.
##
## Why: before this, every new layer had to patch the others (the turn accents, the arm sway, the gun
## hold and the guard stance's arm count each had their own gate naming another layer's state). Now a
## new layer declares its claims, and the order of who wins lives in one table (the priorities below).

enum Group { LEGS, PELVIS, LOWER_SPINE, CHEST, HEAD, LANCE_ARM, GUN_ARM, ROOT_SCALE }
enum Mode { OWN, ADD, READ }

## Who wins, most important first. Equal priorities co-own.
const PRIORITY_PARRY: int = 100      # the parry pose over a parry window
const PRIORITY_GUN_GUARD: int = 95   # the gun guard keeps the gun arm the gun's
const PRIORITY_DASH: int = 92        # a dash's own body pose (the backdash), over the guard it leaves
const PRIORITY_GUARD: int = 90       # the Lance Guard stance (and the lance owner on it)
const PRIORITY_WEAPON: int = 80      # a held gun aimed at its point
const PRIORITY_LOCK: int = 70        # the rig's lock look / combat gaze
const PRIORITY_CARRY: int = 60       # the lance carry grip (choked up under the T)
const PRIORITY_LOCOMOTION: int = 50  # turn accents, leg lead, balance, the top-down chest
const PRIORITY_IDLE: int = 30        # idle acting: weight shift, stop settle, ready legs
const PRIORITY_ACCENT: int = 10      # accents that only play where nothing else owns (arm sway)

## framegame_motion.gd (the drawing clock), held weakly: the motion holds this arbiter.
var _motion_ref: WeakRef = null

## Per group: Array of claims [id, priority, mode, wants Callable].
var _claims: Array = []
var _owner_prio: PackedInt32Array = PackedInt32Array()
var _owner_id: Array = []   # StringName of the (first) owner, for the record and the probes
var _frame: int = -1


func _init(p_motion = null) -> void:
	if p_motion != null:
		_motion_ref = weakref(p_motion)
	var n: int = Group.size()
	_claims.resize(n)
	for g in n:
		_claims[g] = []
	_owner_prio.resize(n)
	_owner_prio.fill(-1)
	_owner_id.resize(n)
	_owner_id.fill(&"")


## Declares a claim. `wants` (Callable -> bool) unset = always wants it.
func claim(id: StringName, group: int, priority: int, mode: int, wants: Callable = Callable()) -> void:
	(_claims[group] as Array).append([id, priority, mode, wants])


## May `id` write `group` this frame?
func may_write(id: StringName, group: int) -> bool:
	_resolve()
	for c in _claims[group]:
		if c[0] == id:
			if c[2] == Mode.ADD:
				return true
			if c[2] == Mode.READ:
				return false
			return c[1] == _owner_prio[group] and _wants(c)
	return true   # a layer with no claim on the group is not arbitrated there


## The id that owns `group` this frame (&"" = nobody claims it).
func owner(group: int) -> StringName:
	_resolve()
	return _owner_id[group]


## The priority of `group`'s owner this frame (-1 = nobody claims it).
func owner_priority(group: int) -> int:
	_resolve()
	return _owner_prio[group]


func _wants(c: Array) -> bool:
	var w: Callable = c[3]
	return not w.is_valid() or w.call() == true


func _resolve() -> void:
	var frame: int = Engine.get_process_frames()
	if frame == _frame:
		return
	_frame = frame
	var m = _motion_ref.get_ref() if _motion_ref != null else null
	var drawing: bool = m == null or m.draw_tick
	for g in _claims.size():
		var best: int = -1
		var best_id: StringName = &""
		for c in _claims[g]:
			if c[2] != Mode.OWN or c[1] <= best or not _wants(c):
				continue
			best = c[1]
			best_id = c[0]
		# Take over at once; hand down only on a drawing (the owner that let go is already not writing).
		if best > _owner_prio[g] or (best < _owner_prio[g] and drawing):
			_owner_prio[g] = best
			_owner_id[g] = best_id
		elif best == _owner_prio[g]:
			_owner_id[g] = best_id


## The table, one line per group, for the record (PLAN.md, a probe).
func describe() -> String:
	var out: PackedStringArray = PackedStringArray()
	for g in _claims.size():
		var parts: PackedStringArray = PackedStringArray()
		for c in _claims[g]:
			parts.append("%s:%s:%d" % [c[0], ["OWN", "ADD", "READ"][c[2]], c[1]])
		out.append("%s owner=%s [%s]" % [Group.keys()[g], _owner_id[g], ", ".join(parts)])
	return "\n".join(out)
