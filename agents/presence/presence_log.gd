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
## Events: boot, map, cmd (every typed console line, secret-looking words masked), test (the state his `test` command
## set), beat, focus, quit. Toggle state is only what the console recorded: polling toggles' is_active from the
## heartbeat threw into his game (test_scan, Dec 11), and GDScript cannot catch that, so nothing here calls toggle code.
## GameState adds this node at boot; the console calls the static `cmd` / `test`. Game-view snapshots are a child
## node, presence_frames.gd. No class_name: reach it by preload, so it never rewrites the global class cache under his
## open editor.

const BEAT_S := 60.0                       # heartbeat period: the resolution of a session's length after a crash
const CMD_MAX_CHARS := 200                 # a typed line is cut to this before it is written
const ROTATE_BYTES := 4 * 1024 * 1024      # the live file rolls to presence_YYYY-MM.jsonl past this size
const DIR := "res://notes/presence/"
const FILE := "presence.jsonl"
## A word after one of these is masked, so a pasted credential never lands in the log.
const _SECRET_WORDS: PackedStringArray = ["token", "key", "apikey", "password", "passwd", "pass", "secret", "auth", "bearer"]
## A long run of base64-ish characters reads as a credential whatever word precedes it.
const _SECRET_RUN := 32
const _Frames = preload("res://core/dev/presence_frames.gd")

# Static so the console's static calls reach the same session without holding a node reference.
static var _sid: String = ""
static var _on_tests: Dictionary = {}      # toggle name -> true, as last written
static var _map: String = ""
static var _month_checked: bool = false

var _quit_logged: bool = false


## One typed console line (dev_console.gd _execute).
static func cmd(raw: String) -> void:
	var t := raw.strip_edges()
	if t.is_empty():
		return
	_write("cmd", {"text": _mask(t).left(CMD_MAX_CHARS)})
	# A typed test or switch changes what is on screen: snapshot it (presence_frames.gd waits for it to show).
	var w := t.to_lower().split(" ", false)
	if w.size() >= 2 and (w[0] == "test" or w[0] == "switch"):
		var tree := Engine.get_main_loop() as SceneTree
		var fr: Node = tree.root.get_node_or_null(^"GameState/PresenceLog/PresenceFrames") if tree != null else null
		if fr != null:
			fr.request("%s-%s" % [w[0], w[1]])


## For presence_frames.gd: an event line, the log folder, and what a snapshot is taken under.
static func log_event(ev: String, fields: Dictionary) -> void:
	_write(ev, fields)


static func log_dir() -> String:
	return _dir()


static func snapshot() -> Dictionary:
	_ensure_sid()
	return {"sid": _sid, "map": _map, "tests": _on_tests.keys()}


## A toggle's resulting state after his `test` command (dev_console.gd _cmd_test), under its full name.
static func test(toggle: String, on: bool) -> void:
	if on:
		_on_tests[toggle] = true
	else:
		_on_tests.erase(toggle)
	_write("test", {"name": toggle, "on": on, "src": "cmd", "map": _map})


func _ready() -> void:
	name = &"PresenceLog"
	process_mode = Node.PROCESS_MODE_ALWAYS
	_write("boot", {"git": _git_head(), "main_scene": str(ProjectSettings.get_setting("application/run/main_scene", "")),
			"window": _window_mode(), "godot": str(Engine.get_version_info().get("string", ""))})
	var beat := Timer.new()
	beat.wait_time = BEAT_S
	beat.autostart = true
	beat.timeout.connect(_beat)
	add_child(beat)
	get_tree().scene_changed.connect(_check_map)
	GameRefs.player_ready.connect(_on_player_ready)
	# A direct boot into a map has the player in the tree before this autoload child exists (no player_ready to hear).
	_check_map.call_deferred()
	_ensure_frames()


## Also from the heartbeat, so a game that picked this file up by live reload starts snapshots without a restart.
func _ensure_frames() -> void:
	if get_node_or_null(^"PresenceFrames") == null and DisplayServer.get_name() != "headless":
		add_child(_Frames.new())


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
	_check_map.call_deferred()   # deferred: the new scene becomes current after the player is ready


func _beat() -> void:
	_check_map()
	_ensure_frames()
	_write("beat", {"map": _map, "tests": _on_tests.keys(), "up_s": Time.get_ticks_msec() / 1000})


## Map changes come through scene_changed, the player's arrival and the heartbeat, so a scene set some other way is
## still caught within one beat; the compare keeps it to one line per change.
func _check_map() -> void:
	var scene := get_tree().current_scene
	var path := scene.scene_file_path if scene != null else ""
	if path != _map:
		_map = path
		_write("map", {"map": path})


static func _ensure_sid() -> void:
	if _sid.is_empty():
		_sid = "%08x%04x" % [randi(), Time.get_ticks_usec() & 0xffff]


static func _write(ev: String, fields: Dictionary) -> void:
	_ensure_sid()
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
