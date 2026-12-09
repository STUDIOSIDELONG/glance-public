extends "res://addons/glance_commons/features/framegame/framegame_head_steady.gd"
## [FRAMEGAME 2026-12-09, item 35] The head's righting reflex, the FINAL add on the head (pose arbiter
## HEAD group, ADD), after the head's one owner (`look`, framegame_head_steady.gd) has set the gaze and
## every other head writer has drawn: the head is rolled about its own facing so its up stays world up
## (eye line level with the horizon) whatever the torso leans, banks, squashes or slides. The facing
## is untouched, so the look the owner picked is exactly kept; pitch is only the look's.
## Same neck chain and shares as the owner (the profile hands both the same bones).

## framegame_head_steady.gd that owns the look; the reflex follows it only on frames it set the look.
var look = null


func _process_modification() -> void:
	var skel: Skeleton3D = get_skeleton()
	if skel == null or motion == null or not motion.update(skel) or look == null:
		return
	_resolve(skel)
	if _head < 0 or look.looked_frame != Engine.get_process_frames():
		return
	var fwd: Vector3 = _world(skel, _head, _head_fwd)
	var now: Basis = _frame(fwd, _world(skel, _head, _head_up))
	var goal: Basis = _frame(fwd, Vector3.UP)
	_turn_chain(skel, (goal * now.inverse()).get_rotation_quaternion())
