extends RefCounted
## [FRAMEGAME 2026-12-08] Walk cadence: one step rhythm on the walk blend space, on whole ticks.
## Follows the framegame switch like the retimer (framegame_switch.gd register_retimer: apply/is_alive).
##   1. Shared stride phase: the walk BlendSpace2D runs synced, so a directional clip that gains
##      weight joins on the same phase as the rest (the retimed walks all share one length and one
##      exposure grid) instead of resuming from wherever it stopped. Two cadences at once was the
##      diagonal / direction-change jitter.
##   2. Whole-tick stride rate: the director's stride rate (animation_director.gd, [FRAMEGAME] hunk at
##      WalkTimeScale) is snapped so every retimed drawing holds the same whole number of physics
##      ticks. A free rate held 5-tick drawings for 4 or 5 ticks in turn.
## Off restores the director's own sync choice (`walk_blend_sync`) and the free rate.

## Player meta the director reads: physics ticks one walk drawing holds at rate 1.
const QUANTUM_META: StringName = &"framegame_walk_tick_quantum"
## Clip whose retimed exposure sets the walk's drawing grid (all four walks share it).
const GRID_CLIP: StringName = &"Forward_Drill"

var player: Node = null
var director = null   # animation_director.gd (untyped: preloaded script, no class_name)


func _init(p_player: Node, p_director) -> void:
	player = p_player
	director = p_director


func is_alive() -> bool:
	return is_instance_valid(player)


func apply(enable: bool) -> void:
	if not is_instance_valid(player):
		return
	if enable:
		player.set_meta(QUANTUM_META, _quantum())
	elif player.has_meta(QUANTUM_META):
		player.remove_meta(QUANTUM_META)
	sync_blend_space(director, enable)


## Synced while framegame is on; the director's own choice otherwise. The director also calls this
## when the blend space is built after the switch was applied.
static func sync_blend_space(p_director, enable: bool) -> void:
	if p_director == null or p_director._walk_blend_space == null:
		return
	p_director._walk_blend_space.sync = true if enable else p_director.walk_blend_sync


## Ticks per walk drawing at rate 1. Read from the live clip, so it follows the retimer's grid (the
## retimer swaps its library in on the same switch; before it has, the shipped 30 fps keys are used).
func _quantum() -> float:
	var ticks: float = float(Engine.physics_ticks_per_second)
	var anim: AnimationPlayer = player.get("_driller_anim")
	if anim != null and anim.has_animation(GRID_CLIP):
		var clip: Animation = anim.get_animation(GRID_CLIP)
		if clip.has_meta(&"framegame_retimed"):
			return float(clip.get_meta(&"framegame_retimed")) * ticks
	return ticks / 30.0


## The rate nearest `rate` at which one drawing holds a whole number of ticks.
static func snap_rate(rate: float, quantum: float) -> float:
	if rate <= 0.0 or quantum <= 0.0:
		return rate
	return quantum / float(maxi(1, roundi(quantum / rate)))
