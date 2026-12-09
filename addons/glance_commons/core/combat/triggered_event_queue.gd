extends RefCounted
## Keep each trigger until its owner releases the action or the player counters it.
var _events: Array[StringName] = []

func enqueue(event: StringName) -> void:
	_events.append(event)

func next_event() -> StringName:
	return &"" if _events.is_empty() else _events[0]

func consume(event: StringName) -> void:
	assert(next_event() == event)
	_events.pop_front()

func clear() -> void:
	_events.clear()
