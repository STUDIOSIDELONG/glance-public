## [SWITCHES 2026-12-08] One registry for experiment switches: each switch is defined where it is used, lists itself
## with its owner and status, and flips live from the console (`switch`), no code edit or restart.
##
## Why: ~650 on/off constants are scattered through the tree. A const cannot change at runtime, and docs/flags.md is
## rebuilt by a script that grep-reads them and goes stale. A switch defined here is its own documentation.
##
## Use (a feature, no edit to any other file):
##   const _Sw = preload("res://addons/glance_commons/core/dev/switches.gd")
##   static var _sw_slam := _Sw.define(&"slam_up", true, "combat", "Slam Up: a held melee into the floor lifts the enemy")
##   ... if _Sw.on(&"slam_up"): ...            # one Dictionary lookup; cheap enough for a per-hit branch
## or, for a value read every frame, keep a static var and let the registry write it:
##   _Sw.define(&"x", false, "me", "doc", func(v): MyScript.x_on = v)
##
## A flip lasts the session; `switch <id> on save` keeps it across restarts in user://switches.cfg. Status words follow
## docs/flags.md (in-dev / needs-testing / kept / disabled). Switches are local: one that changes shared gameplay must
## be flipped the same on every peer, so `switch` refuses while a multiplayer session runs.
## Use through a preload const (no class_name).
extends RefCounted

const SAVE_PATH := "user://switches.cfg"

## id -> {value, default, owner, doc, status, setter}
static var _defs: Dictionary = {}
static var _saved: Dictionary = {}
static var _loaded: bool = false
static var _hooked: bool = false
static var _exit_hooked: bool = false


## Register a switch and get its live value (a saved override wins over `default`). Safe to call more than once with
## the same id (a scene reload): the first definition's value stands.
static func define(id: StringName, default: bool, owner: String, doc: String, setter: Callable = Callable(),
		status: String = "in-dev") -> bool:
	_load()
	if not _defs.has(id):
		var v: bool = bool(_saved.get(String(id), default))
		_defs[id] = {"value": v, "default": default, "owner": owner, "doc": doc, "status": status, "setter": setter}
		if setter.is_valid():
			setter.call(v)
	elif setter.is_valid():
		_defs[id]["setter"] = setter
	_hook_console()
	_hook_exit()
	return bool(_defs[id]["value"])


static func on(id: StringName) -> bool:
	var d = _defs.get(id)
	return d != null and bool(d["value"])


static func set_value(id: StringName, v: bool, persist: bool = false) -> bool:
	if not _defs.has(id):
		return false
	var d: Dictionary = _defs[id]
	d["value"] = v
	var setter: Callable = d["setter"]
	if setter.is_valid():
		setter.call(v)
	if persist:
		_saved[String(id)] = v
		var cfg := ConfigFile.new()
		for k in _saved:
			cfg.set_value("switches", k, _saved[k])
		cfg.save(SAVE_PATH)
	return true


## Every switch as rows for a doc or a probe: [id, value, default, owner, status, doc].
static func rows() -> Array:
	var out: Array = []
	var ids := _defs.keys()
	ids.sort()
	for id in ids:
		var d: Dictionary = _defs[id]
		out.append([String(id), d["value"], d["default"], d["owner"], d["status"], d["doc"]])
	return out


static func _load() -> void:
	if _loaded:
		return
	_loaded = true
	var cfg := ConfigFile.new()
	if cfg.load(SAVE_PATH) == OK and cfg.has_section("switches"):
		for k in cfg.get_section_keys("switches"):
			_saved[k] = bool(cfg.get_value("switches", k))


## [SWITCH-SETTER-EXIT 2026-12-09] a setter is often a lambda bound to the node that defined the switch (an autoload
## such as FrameDebugger). Kept in this static registry past engine teardown, it outlived its node and crashed every
## quit (0xC0000005, the [EXIT-139] lambda case). The registry drops its setters as the tree exits.
static func _hook_exit() -> void:
	if _exit_hooked:
		return
	var loop := Engine.get_main_loop() as SceneTree
	if loop == null or loop.root == null:
		return
	_exit_hooked = true
	loop.root.tree_exiting.connect(Callable(load("res://addons/glance_commons/core/dev/switches.gd"), &"_drop_setters"), CONNECT_ONE_SHOT)


static func _drop_setters() -> void:
	for id in _defs:
		_defs[id]["setter"] = Callable()


# --- console -------------------------------------------------------------------------------------------------
# The console belongs to the player (player.dev_console), which respawns; the command re-registers on each spawn.

static func _hook_console() -> void:
	if _hooked:
		return
	var loop := Engine.get_main_loop() as SceneTree
	var refs = loop.root.get_node_or_null(^"GameRefs") if loop != null else null
	if refs == null:
		return
	_hooked = true
	refs.player_ready.connect(func(): _register_cmd())
	if refs.player != null and is_instance_valid(refs.player):
		_register_cmd()


static func _console():
	var loop := Engine.get_main_loop() as SceneTree
	var refs = loop.root.get_node_or_null(^"GameRefs") if loop != null else null
	if refs == null or refs.player == null or not is_instance_valid(refs.player):
		return null
	return refs.player.get("dev_console")


static func _register_cmd() -> void:
	var con = _console()
	if con != null and con.has_method(&"register_command"):
		con.register_command("switch", "List experiment switches, or flip one live (add 'save' to keep it after a restart).",
				"[list | <id> [on|off] [save]]", func(args: Array): _cmd(args))


static func _cmd(args: Array) -> void:
	var con = _console()
	if con == null:
		return
	if args.is_empty() or str(args[0]) == "list":
		if _defs.is_empty():
			con.log_info("no switches registered yet")
		for r in rows():
			con.log_line("%s %-22s %-5s (default %s)  %s, %s: %s" % ["*" if r[1] != r[2] else " ", r[0], "on" if r[1] else "off",
					"on" if r[2] else "off", r[3], r[4], r[5]])
		return
	var id := StringName(str(args[0]))
	if not _defs.has(id):
		con.log_error("switch: no switch '%s' (switch list)" % id)
		return
	var loop := Engine.get_main_loop() as SceneTree
	var net = loop.root.get_node_or_null(^"NetSession") if loop != null else null
	if net != null and net.get("active") == true:
		con.log_error("switch: local-only, refused in a multiplayer session")
		return
	var v: bool = not on(id)
	if args.size() > 1:
		var w := str(args[1]).to_lower()
		if w in ["on", "1", "true"]: v = true
		elif w in ["off", "0", "false"]: v = false
	var persist: bool = args.size() > 2 and str(args[2]).to_lower() == "save"
	set_value(id, v, persist)
	con.log_success("%s %s%s" % [id, "on" if v else "off", " (saved)" if persist else ""])
