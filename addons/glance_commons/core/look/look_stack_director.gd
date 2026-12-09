## [LOOK-STACK] Flushes every look stack that changed this frame, after the writers' own _process (process_priority set
## by look_stack.gd). Created on the first push; one per game.
extends Node

const _Look = preload("res://addons/glance_commons/core/look/look_stack.gd")


func _process(_dt: float) -> void:
	_Look.flush_pending()
