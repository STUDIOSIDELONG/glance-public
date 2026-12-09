extends Node
## [VOICE 2026-12-09] Writes the voice beacon (see voice_beacon.gd for why). One JSON line per BEACON_PERIOD of wall
## time, plus one line per console command the moment it runs, to user://voice_beacon/beacon_<start>.jsonl. Times are
## unix seconds so the listener can match them to the mic clock. Render-frame _process, never physics: this is
## bookkeeping and must not multiply with catch-up steps.

const _Sw = preload("res://core/dev/switches.gd")
const DIR := "user://voice_beacon"
## Wall seconds between state lines; the listener treats a beacon older than a few periods as "game closed".
const BEACON_PERIOD := 1.0
## Old session files kept; the listener reads context from them at transcription time, so old ones are spare.
const KEEP_FILES := 30
const CAPTION_SCRIPT := "res://tools/playtest_voice/voice_caption.gd"

var _p: Node = null
var _f: FileAccess = null
var _acc := 0.0
var _con_hooked: Object = null


func begin(p: Node) -> void:
	_p = p
	DirAccess.make_dir_recursive_absolute(DIR)
	_prune()
	var stamp := Time.get_datetime_string_from_system().replace(":", "-")
	_f = FileAccess.open("%s/beacon_%s.jsonl" % [DIR, stamp], FileAccess.WRITE)
	_acc = BEACON_PERIOD
	if _Sw.on(&"voice_caption"):
		var cap: Node = (load(CAPTION_SCRIPT) as GDScript).new()
		cap.name = "VoiceCaption"
		add_child(cap)


func _process(delta: float) -> void:
	if _f == null:
		return
	_acc += delta
	if _acc < BEACON_PERIOD:
		return
	_acc = 0.0
	_hook_console()
	_write(_state())


func _exit_tree() -> void:
	if _f != null:
		_write({"t": Time.get_unix_time_from_system(), "kind": "end", "live": false})
		_f.close()
		_f = null


func _state() -> Dictionary:
	var live := _Sw.on(&"voice_live")
	var d := {"t": Time.get_unix_time_from_system(), "kind": "state", "live": live}
	if not live:
		return d
	var tree := get_tree()
	if tree.current_scene != null:
		d["scene"] = tree.current_scene.scene_file_path
	if _p != null and is_instance_valid(_p):
		var b := _p as Node3D
		if b != null:
			var o := b.global_position
			d["pos"] = [snappedf(o.x, 0.1), snappedf(o.y, 0.1), snappedf(o.z, 0.1)]
		var cb := _p as CharacterBody3D
		if cb != null:
			d["speed"] = snappedf(cb.velocity.length(), 0.1)
			d["floor"] = cb.is_on_floor()
		var lt = _p.get("_lock_target")
		if lt is Node and is_instance_valid(lt):
			d["lock"] = String(lt.name)
	var flipped: Array = []
	for r in _Sw.rows():
		if r[1] != r[2]:
			flipped.append("%s=%s" % [r[0], "on" if r[1] else "off"])
	d["switches"] = flipped
	return d


## The console is built lazily (lazy_menus.gd); its stand-in holds the real one in `_real` once opened. Hooked on the
## real console's command_submitted, so typed commands, dev keys and probes' exec all land in the beacon.
func _hook_console() -> void:
	if _p == null or not is_instance_valid(_p):
		return
	var con = _p.get("dev_console")
	if con == null:
		return
	if not con.has_signal(&"command_submitted"):
		con = con.get("_real")
	if con == null or con == _con_hooked or not con.has_signal(&"command_submitted"):
		return
	_con_hooked = con
	con.connect(&"command_submitted", _on_command)


func _on_command(cmd: String, args: Array) -> void:
	if _f == null or not _Sw.on(&"voice_live"):
		return
	_write({"t": Time.get_unix_time_from_system(), "kind": "cmd", "cmd": cmd, "args": args.map(func(a): return str(a))})


func _write(d: Dictionary) -> void:
	_f.store_line(JSON.stringify(d))
	_f.flush()


func _prune() -> void:
	var names := Array(DirAccess.get_files_at(DIR)).filter(func(n): return String(n).begins_with("beacon_"))
	# listener.json (the listener's heartbeat) is not a beacon_ file, so it is never pruned.
	names.sort()
	while names.size() >= KEEP_FILES:
		DirAccess.remove_absolute("%s/%s" % [DIR, names.pop_front()])
