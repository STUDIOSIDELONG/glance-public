extends Node
## [PRESENCE 2026-12-11, owner: "How could one VERIFY when the designer has TESTED a FEATURE?"]
##
## A light log of when the game ran and what he did in it, so a thread can tell he played (and with which `test`
## toggles on, for how long) before calling a feature unseen. He often tests quietly and moves on without a word.
## It shows presence, never that a feature works.
##
## Appends JSON Lines to notes/presence/presence.jsonl (gitignored, read by tools/presence.py). Each event opens the
## file, writes one line and closes it, so a crash or a force-quit keeps every earlier line; the heartbeat gives the
## session's length even then. Every line carries `headless` and `editor_run`, so agent probes are told apart from
## his runs. No per-frame work and nothing printed: a timer drives the heartbeat.
##
## Events: boot, map, cmd (every typed console line, secret-looking words masked), test (a toggle's state: from his
## `test` command, or seen by the heartbeat for toggles turned on some other way, defaults included), beat, focus,
## quit. GameState adds this node at boot; the console calls the static `cmd` / `test`. No class_name: reach it by
## preload, so it never rewrites the global class cache under his open editor.

const BEAT_S := 60.0                       # heartbeat period: the resolution of a session's length after a crash
const CMD_MAX_CHARS := 200                 # a typed line is cut to this before it is written
const ROTATE_BYTES := 4 * 1024 * 1024      # the live file rolls to presence_YYYY-MM.jsonl past this size
const DIR := "res://notes/presence/"
const FILE := "presence.jsonl"
const _TEST_DIR := "res://features/dev_test/"
## A word after one of these is masked, so a pasted credential never lands in the log.
const _SECRET_WORDS: PackedStringArray = ["token", "key", "apikey", "password", "passwd", "pass", "secret", "auth", "bearer"]
## A long run of base64-ish characters reads as a credential whatever word precedes it.
const _SECRET_RUN := 32

# Static so the console's static calls reach the same session without holding a node reference.
static var _sid: String = ""
static var _on_tests: Dictionary = {}      # toggle name -> true, as last written
static var _map: String = ""
static var _month_checked: bool = false
static var _test_names: Dictionary = {}    # test script path -> toggle name, "" when it is not a toggle

var _quit_logged: bool = false
var _test_files: PackedStringArray = []


## One typed console line (dev_console.gd _execute).
static func cmd(raw: String) -> void:
	var t := raw.strip_edges()
	if t.is_empty():
		return
	_write("cmd", {"text": _mask(t).left(CMD_MAX_CHARS)})


## A toggle's resulting state. `src` is "cmd" for his `test` command, "state" when the heartbeat saw it change.
static func test(toggle: String, on: bool, src: String = "cmd") -> void:
	if on:
		_on_tests[toggle] = true
	else:
		_on_tests.erase(toggle)
	_write("test", {"name": toggle, "on": on, "src": src, "map": _map})


func _ready() -> void:
	name = &"PresenceLog"
	process_mode = Node.PROCESS_MODE_ALWAYS
	_write("boot", {"git": _git_head(), "main_scene": str(ProjectSettings.get_setting("application/run/main_scene", "")),
			"window": _window_mode(), "godot": str(Engine.get_version_info().get("string", ""))})
	for f in DirAccess.get_files_at(_TEST_DIR):
		var file := f.trim_suffix(".remap")
		if file.begins_with("test_") and file.ends_with(".gd"):
			_test_files.append(_TEST_DIR + file)
	var beat := Timer.new()
	beat.wait_time = BEAT_S
	beat.autostart = true
	beat.timeout.connect(_beat)
	add_child(beat)
	get_tree().scene_changed.connect(_check_map)
	GameRefs.player_ready.connect(_on_player_ready)
	# A direct boot into a map has the player in the tree before this autoload child exists (no player_ready to hear).
	_check_map.call_deferred()
	_sync_tests.call_deferred()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_WM_CLOSE_REQUEST:
			_log_quit("close")
		NOTIFICATION_APPLICATION_FOCUS_OUT:
			_write("focus", {"in": false})
		NOTIFICATION_APPLICATION_FOCUS_IN:
			_write("focus", {"in": true})


func _exit_tree() -> void:
	_log_quit("exit")


func _log_quit(why: String) -> void:
	if _quit_logged:
		return
	_quit_logged = true
	_write("quit", {"why": why, "up_s": Time.get_ticks_msec() / 1000, "map": _map, "tests": _on_tests.keys()})


func _on_player_ready() -> void:
	# Deferred: default-on toggles arm during the spawn, after player_ready.
	_check_map.call_deferred()
	_sync_tests.call_deferred()


func _beat() -> void:
	_check_map()
	_sync_tests()
	_write("beat", {"map": _map, "tests": _on_tests.keys(), "up_s": Time.get_ticks_msec() / 1000})


## Map changes come through scene_changed, the player's arrival and the heartbeat, so a scene set some other way is
## still caught within one beat; the compare keeps it to one line per change.
func _check_map() -> void:
	var scene := get_tree().current_scene
	var path := scene.scene_file_path if scene != null else ""
	if path != _map:
		_map = path
		_write("map", {"map": path})


## Toggles turned on without the `test` command (on by default, or by another route). Only test scripts already
## loaded are asked, so this never compiles anything; a script that is not loaded is a toggle nobody turned on.
## The name is the script's TEST_NAME, else its file name, which is the console's name for the hand-listed ones.
func _sync_tests() -> void:
	var p = GameRefs.player
	if p == null or not is_instance_valid(p):
		return
	for path in _test_files:
		if not ResourceLoader.has_cached(path):
			continue
		var sc: Script = load(path)
		if not _test_names.has(path):
			var methods := sc.get_script_method_list().map(func(m): return m["name"])
			var consts := sc.get_script_constant_map()
			var toggle := ""
			if methods.has("is_active") and methods.has("set_active"):
				toggle = String(consts["TEST_NAME"]).to_lower() if consts.has("TEST_NAME") \
						else path.get_file().trim_prefix("test_").trim_suffix(".gd").replace("_", " ")
			_test_names[path] = toggle
		var toggle: String = _test_names[path]
		if toggle.is_empty():
			continue
		var on: bool = sc.is_active(p) == true
		if on != _on_tests.has(toggle):
			test(toggle, on, "state")


static func _write(ev: String, fields: Dictionary) -> void:
	if _sid.is_empty():
		_sid = "%08x%04x" % [randi(), Time.get_ticks_usec() & 0xffff]
	var line := {"t": _now_iso(), "u": snappedf(Time.get_unix_time_from_system(), 0.001), "ev": ev, "sid": _sid,
			"headless": DisplayServer.get_name() == "headless", "editor_run": OS.has_feature("editor")}
	line.merge(fields)
	var dir := _dir()
	if not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
		# The folder lives in the project: keep the editor from scanning it.
		var ig := FileAccess.open(dir.path_join(".gdignore"), FileAccess.WRITE)
		if ig != null:
			ig.close()
	var path := dir.path_join(FILE)
	_maybe_rotate(path)
	var f := FileAccess.open(path, FileAccess.READ_WRITE) if FileAccess.file_exists(path) else FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return
	f.seek_end()
	f.store_line(JSON.stringify(line))
	f.close()


## In the editor the log sits in the project (where threads read it); an exported build has no writable res://.
static func _dir() -> String:
	return ProjectSettings.globalize_path(DIR if OS.has_feature("editor") else "user://presence/")


## Roll the live file to its month's name when the month turned (checked once per run) or it grew past ROTATE_BYTES.
static func _maybe_rotate(path: String) -> void:
	if not FileAccess.file_exists(path):
		return
	var roll := false
	var mtime := FileAccess.get_modified_time(path)
	if not _month_checked:
		_month_checked = true
		roll = Time.get_datetime_string_from_unix_time(mtime).left(7) != Time.get_datetime_string_from_system().left(7)
	if not roll:
		var f := FileAccess.open(path, FileAccess.READ)
		roll = f != null and f.get_length() > ROTATE_BYTES
		if f != null:
			f.close()
	if not roll:
		return
	var stem := path.get_base_dir().path_join("presence_" + Time.get_datetime_string_from_unix_time(mtime).left(7))
	var target := stem + ".jsonl"
	var n := 2
	while FileAccess.file_exists(target):
		target = "%s_%d.jsonl" % [stem, n]
		n += 1
	DirAccess.rename_absolute(path, target)


static func _now_iso() -> String:
	var bias: int = int(Time.get_time_zone_from_system().get("bias", 0))
	return "%s%s%02d:%02d" % [Time.get_datetime_string_from_system(false), "+" if bias >= 0 else "-", absi(bias) / 60, absi(bias) % 60]


static func _mask(text: String) -> String:
	var words := text.split(" ", false)
	var hide_next := false
	for i in words.size():
		var w := words[i]
		var bare := w.to_lower().get_slice("=", 0).strip_edges().trim_prefix("-").trim_prefix("-")
		if hide_next or _is_secret_run(w):
			words[i] = "***"
		elif w.contains("=") and _SECRET_WORDS.has(bare):
			words[i] = w.get_slice("=", 0) + "=***"
		hide_next = _SECRET_WORDS.has(bare) and not w.contains("=")
	return " ".join(words)


static func _is_secret_run(w: String) -> bool:
	if w.length() < _SECRET_RUN:
		return false
	var digit := false
	for c in w:
		if c.is_valid_int():
			digit = true
		elif not (c.is_valid_identifier() or c in "+/=-_."):
			return false
	return digit   # a long plain word (a path, a name) has no digits; keys and tokens almost always do


## The checked-out branch and commit, read from .git without spawning git (snapshot commits make it a build stamp).
static func _git_head() -> String:
	var g := ProjectSettings.globalize_path("res://.git/")
	if not FileAccess.file_exists(g + "HEAD"):
		return ""
	var head := FileAccess.get_file_as_string(g + "HEAD").strip_edges()
	if not head.begins_with("ref: "):
		return head.left(8)
	var ref := head.substr(5)
	var hash := FileAccess.get_file_as_string(g + ref).strip_edges() if FileAccess.file_exists(g + ref) else ""
	if hash.is_empty() and FileAccess.file_exists(g + "packed-refs"):
		for l in FileAccess.get_file_as_string(g + "packed-refs").split("\n"):
			if l.ends_with(" " + ref):
				hash = l.get_slice(" ", 0)
				break
	return "%s@%s" % [ref.trim_prefix("refs/heads/"), hash.left(8)]


static func _window_mode() -> String:
	if DisplayServer.get_name() == "headless":
		return "headless"
	return ["windowed", "minimized", "maximized", "fullscreen", "exclusive_fullscreen"][clampi(DisplayServer.window_get_mode(), 0, 4)]
