extends Node
## [FRAMEGAME 2026-12-08] Property overrides that follow the one switch (framegame_switch.gd): while
## framegame is on, each listed property of a rig's own systems holds the framegame value; switching
## off puts back exactly the value it had before, so off is the shipped rig untouched.
##
## Each entry of `entries` is [getter: Callable -> Object (null = not built yet), property: StringName,
## value]. An object built after the switch came on is picked up on the next frame (the node processes
## only until every entry has been applied). A value another system writes while the switch is on is
## not fought: the override is applied once.

const _Switch = preload("res://addons/glance_commons/features/framegame/framegame_switch.gd")

var entries: Array = []

var _saved: Array = []
var _applied: Array = []   # the object each entry was applied to (null = not yet)
var _on: bool = false


func _enter_tree() -> void:
	_Switch.register_layer(self)


func _exit_tree() -> void:
	_Switch.unregister_layer(self)


func set_framegame_active(enable: bool) -> void:
	if enable == _on:
		return
	_on = enable
	if enable:
		_saved.resize(entries.size())
		_applied.resize(entries.size())
		_applied.fill(null)
		set_process(true)
		_apply_pending()
		return
	set_process(false)
	for i in _applied.size():
		var obj = _applied[i]
		if obj != null and is_instance_valid(obj):
			obj.set(entries[i][1], _saved[i])
	_applied.fill(null)


func _ready() -> void:
	set_process(_on)


func _process(_delta: float) -> void:
	_apply_pending()


func _apply_pending() -> void:
	var done: bool = true
	for i in entries.size():
		if _applied[i] != null:
			continue
		var getter: Callable = entries[i][0]
		var obj = getter.call() if getter.is_valid() else null
		if obj == null or not is_instance_valid(obj):
			done = false
			continue
		_saved[i] = obj.get(entries[i][1])
		obj.set(entries[i][1], entries[i][2])
		_applied[i] = obj
	if done:
		set_process(false)
