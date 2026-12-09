extends RefCounted
## [PERCEPTION 2026-12-09] One switch (`test perception`, ON by default) for rules that come from how
## the human nervous system reads a game, not from any one feature. Study + ranked findings:
## docs/PERCEPTION.md. Each rule lives in the system it changes and reads `on` here, so the whole set
## turns off together and any other system can ask the same question (mycelium: no private switches).
##
## Rules wired today:
## - INPUT BREAKS THE DRAWING CLOCK (framegame_motion.gd `input_pulse`): a press is an event, so the
##   stepped pose layers draw on the press frame instead of waiting out the current drawing. Why: an
##   acknowledgement the eye sees later than ~50 ms after the hand moves reads as lag, and on 2s a
##   drawing can hold that long; clips already start on their own frame, the drawn layers did not.
## - FRAME PACING UNDER REFRESH (settings.gd `_apply_fps_cap`): the cap sits just under the monitor's
##   refresh, so frames never queue behind vsync and never leave the variable-refresh window. Why: an
##   uneven frame rhythm is felt more than a lower even one; frames past refresh are never fully shown.
## - READY DRAWING (features/framegame/framegame_ready_pose.gd): the body squares up just before a long
##   wait (hit stun, pogo, lunge) hands control back. Why: a wait with a visible end feels shorter.
## - CAMERA REST FRAME (features/player/camera_ride.gd, camera-ride thread): after a calm stretch every
##   camera layer settles fully home. Why: the inner ear wants a still reference to balance against.
## Local presentation only: nothing here touches gameplay timing, physics or what other peers see.
## Use through a preload const (no class_name).

## The master switch. Read by the rules above; flipped by features/dev_test/test_perception.gd.
static var on: bool = true

## Frames per second kept below the monitor's refresh by the pacing rule (the variable-refresh margin).
const PACING_MARGIN_FPS: int = 3
## A refresh rate under this is a bad read (or no monitor): the pacing rule stands aside.
const PACING_MIN_REFRESH: float = 50.0


## The cap the pacing rule wants for `user_cap` (0 = uncapped), or `user_cap` itself when the rule is
## off, the refresh is unknown, or the user's own cap is already under it.
static func paced_fps_cap(user_cap: int) -> int:
	if not on:
		return user_cap
	var hz: float = DisplayServer.screen_get_refresh_rate(DisplayServer.window_get_current_screen())
	if hz < PACING_MIN_REFRESH:
		return user_cap
	var ceiling: int = int(floor(hz)) - PACING_MARGIN_FPS
	if user_cap == 0 or user_cap > ceiling:
		return ceiling
	return user_cap
