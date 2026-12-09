extends SkeletonModifier3D
## [FRAMEGAME 2026-12-08] Base for every framegame layer: follows the one switch
## (framegame_switch.gd) through SkeletonModifier3D.active, so a layer that is off is never called.
## Attach any subclass under any Skeleton3D and hand it a shared `motion` (framegame_motion.gd).

const _Switch = preload("res://addons/glance_commons/features/framegame/framegame_switch.gd")
const _Arbiter = preload("res://addons/glance_commons/features/framegame/framegame_arbiter.gd")

## framegame_motion.gd shared by every layer on one rig (untyped: preloaded scripts, no class_name).
var motion = null
## This layer's id in the rig's pose arbiter (framegame_arbiter.gd); the profile declares its claims.
var claim_id: StringName = &""


func _enter_tree() -> void:
	_Switch.register_layer(self)


func _exit_tree() -> void:
	_Switch.unregister_layer(self)


func set_framegame_active(enable: bool) -> void:
	# Springs restart from rest on every switch-on, so a layer never resumes mid-swing.
	if enable and not active:
		reset_layer()
	active = enable


## Subclasses zero their springs here.
func reset_layer() -> void:
	pass


## May this layer write `group` (framegame_arbiter.gd Group) this frame? A rig without an arbiter
## arbitrates nothing.
func may_write(group: int) -> bool:
	return motion == null or motion.arbiter == null or motion.arbiter.may_write(claim_id, group)
