extends RefCounted
## [FRAMEGAME 2026-12-08] The one switch for the framegame procedural-animation layers, flipped by
## `test framegame` (features/dev_test/test_framegame.gd). ON by default since 2026-12-08 (promoted to
## base); `test framegame off` turns every layer off live and `test framegame on` brings them back.
##
## Off means untouched: every framegame layer is a SkeletonModifier3D whose `active` is false, so the
## skeleton never calls it (zero cost, and the modifier pass leaves no residue because the skeleton
## restores its bone poses after each pass), and every retimed library is swapped back to the very
## AnimationLibrary object that was there before. Presentation only: no gameplay or synced state reads
## anything here (the console refuses `test` in a multiplayer session as well).
##
## Entity-agnostic: anything that attaches a framegame layer or registers a retimer follows the switch.

static var on: bool = true
## Enemy rigs (their profiles register with `enemy = true`) follow `on` AND this row: `test framegame
## enemies off` takes only them back to shipped. On by default with the rest.
static var enemies_on: bool = true
## Haunted hovering (framegame_haunted_hover.gd: possessed objects like the punching bag float and get
## tugged by their arms) follows `on` AND this row: `test framegame haunt off` puts them back on the
## ground as plain lamp rigs. On by default.
static var haunt_on: bool = true

# Untyped on purpose: the members called here live on the scripts, not on Node / RefCounted.
static var _layers: Array = []
static var _retimers: Array = []
static var _enemy: Array = []   # layers and retimers that belong to an enemy rig
static var _haunt: Array = []   # haunted-hover layers


static func set_on(enable: bool) -> void:
	on = enable
	_apply_all()


## The enemy row (`test framegame enemies on|off`).
static func set_enemies_on(enable: bool) -> void:
	enemies_on = enable
	_apply_all()


## The haunt row (`test framegame haunt on|off`).
static func set_haunt_on(enable: bool) -> void:
	haunt_on = enable
	_apply_all()


static func _live_for(entry) -> bool:
	return on and (enemies_on or not _enemy.has(entry)) and (haunt_on or not _haunt.has(entry))


static func _apply_all() -> void:
	_prune()
	for layer in _layers:
		layer.set_framegame_active(_live_for(layer))
	for retimer in _retimers:
		retimer.apply(_live_for(retimer))


## Called by framegame_layer.gd on enter/exit tree.
static func register_layer(layer, enemy: bool = false, haunt: bool = false) -> void:
	if not _layers.has(layer):
		_layers.append(layer)
	if enemy and not _enemy.has(layer):
		_enemy.append(layer)
	if haunt and not _haunt.has(layer):
		_haunt.append(layer)
	layer.set_framegame_active(_live_for(layer))


static func unregister_layer(layer) -> void:
	_layers.erase(layer)
	_enemy.erase(layer)
	_haunt.erase(layer)


## A rig built while the switch is already on retimes at the end of the frame, after the rest of
## its setup has finished preparing the libraries (loop modes, normalised walk loops, in-between copies).
static func register_retimer(retimer, enemy: bool = false) -> void:
	_prune()
	_retimers.append(retimer)
	if enemy:
		_enemy.append(retimer)
	if _live_for(retimer):
		Callable(retimer, &"apply").call_deferred(true)


static func _prune() -> void:
	for i in range(_layers.size() - 1, -1, -1):
		if not is_instance_valid(_layers[i]):
			_enemy.erase(_layers[i])
			_haunt.erase(_layers[i])
			_layers.remove_at(i)
	for i in range(_retimers.size() - 1, -1, -1):
		if not _retimers[i].is_alive():
			_enemy.erase(_retimers[i])
			_retimers.remove_at(i)

