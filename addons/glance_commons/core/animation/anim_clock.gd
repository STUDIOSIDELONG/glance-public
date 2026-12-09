extends RefCounted
## [ANIM CLOCK 2026-12-08] The project's one animation clock: the drawing rates every stepped pose
## system draws on, so the player, enemies and props keep the same beat instead of each picking its own.
##
## The standard (docs/framegame/PLAN.md "Camera rules"): the camera, the HUD and every travel path stay
## on the render clock (smooth); only POSES step. Poses count in exposures of a 24 fps base, the way an
## animator times a shot: on 1s for snaps and contacts, on 2s for cycles and acting, on 3s for slow
## holds and background life. A 30 fps rung exists only because the exported clips were keyed on a
## 30 fps grid: a snap drawn denser than 24 fps keeps its drawings instead of losing one.
##
## Per action, not per entity: a turtle's attack and the driller's swing step on the same rung, a
## turtle's waddle and the driller's walk on the same rung. Systems read these constants; nothing here
## runs per frame, and nothing here is gameplay (timers, hit windows and sync stay on physics time).

## Seconds per drawing.
const ONES_24: float = 1.0 / 24.0
const TWOS_24: float = 1.0 / 12.0
const THREES_24: float = 1.0 / 8.0
const ONES_30: float = 1.0 / 30.0

## Action class -> the rung its poses start on. Classes are the retimer's (framegame_retimer.gd CLASSES)
## and any later stepped system's; a system that steps a pose names one of these instead of a rate.
const ACTION_RUNGS: Dictionary = {
	&"cycle": TWOS_24,
	&"acting": TWOS_24,
	&"snap": ONES_30,
	&"default": ONES_24,
	&"hold": THREES_24,
}
