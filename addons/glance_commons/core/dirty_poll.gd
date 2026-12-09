extends RefCounted
## [DIRTY-POLL 2026-12-09] A per-frame poll that reads only what may have changed: the HOT keys (seen changing once,
## hot from then on), the keys a writer flagged with mark(), and a rolling slice of every key (the backstop sweep,
## all keys once every `sweep_frames` frames). A change the sweep finds first is a writer that did not call mark():
## the key goes hot and the caller is told so it can name that writer in a log line.
##
## Use it where a system mirrors or polls state it does not own (a converter copying colours, a HUD reading another
## node) and most of that state sits still most of the time. A writer it cannot reach (a Tween, an animation track)
## needs no mark: its key goes hot on its first change, at most `sweep_frames` frames late.
##
## Usage, once per rendered frame:
##     var keys := poll.begin(entries)          # entries: the Dictionary whose keys are polled
##     for i in keys.size():
##         ...read keys[i]; if it changed: if poll.changed(keys[i], i): log the missed writer
##     ...a key whose source is gone: poll.forget(key)
## Writers: DirtyPoll.mark(key) (static; reached by preload, see core/ rules).
##
## Reached by preload, not class_name, so scripts in autoload preload chains can use it.

## Key -> the process frame a writer flagged it. Static and plain values: every poll reads it against its own last
## frame, so one system's poll never consumes another's flag; it holds no Callable or node. Keys from different systems
## may collide (two RIDs never do); a collision only costs an extra read.
static var _flags: Dictionary = {}

## Frames for the sweep to cover every key once: the worst-case delay of a key's FIRST unflagged change.
var sweep_frames: int = 8
var _hot: Dictionary = {}
var _last_frame: int = -1
var _sweep_keys: Array = []
var _sweep_i: int = 0
var _sweep_size: int = -1
var _first_swept: int = 0


## Flag `key` as changed this frame, for every poll that holds it.
static func mark(key) -> void:
	_flags[key] = Engine.get_process_frames()


## This frame's keys to read: hot first, then flagged, then the sweep slice. Keys of `entries` only.
func begin(entries: Dictionary) -> Array:
	var frame: int = Engine.get_process_frames()
	var keys: Array = _hot.keys()
	var picked: Dictionary = {}
	var stale: Array = []
	for k in _flags:
		var at: int = _flags[k]
		if at < frame - 2:
			stale.append(k)   # every poll that runs once a frame has read it by now
		elif at > _last_frame and entries.has(k) and not _hot.has(k):
			picked[k] = true
			keys.append(k)
	for k in stale:
		_flags.erase(k)
	_last_frame = frame
	_first_swept = keys.size()
	# Rebuilt when the key count changes and at every wrap, so a key added as another left is still reached.
	if _sweep_size != entries.size() or _sweep_i >= _sweep_keys.size():
		_sweep_keys = entries.keys()
		_sweep_size = _sweep_keys.size()
		_sweep_i = 0
	var slice: int = ceili(float(_sweep_keys.size()) / maxi(sweep_frames, 1))
	for n in slice:
		if _sweep_i >= _sweep_keys.size():
			break
		var k = _sweep_keys[_sweep_i]
		_sweep_i += 1
		if not _hot.has(k) and not picked.has(k):
			keys.append(k)
	return keys


## The key at `index` of this frame's begin() list changed. It goes hot. Returns true when only the sweep found it
## (no writer flagged it), the first time only: the caller's cue to log the writer that missed mark().
func changed(key, index: int) -> bool:
	if _hot.has(key):
		return false
	_hot[key] = true
	return index >= _first_swept


func forget(key) -> void:
	_hot.erase(key)


func hot_count() -> int:
	return _hot.size()
