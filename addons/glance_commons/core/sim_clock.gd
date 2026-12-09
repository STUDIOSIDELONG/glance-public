class_name SimClock
extends RefCounted

## The SIMULATION clock — time measured in physics ticks, for anything that GATES
## BEHAVIOUR.
##
## Glance runs a fixed timestep (`physics_ticks_per_second = 120`). In a fixed-step
## simulation the tick count IS the time base; wallclock is a different, unrelated
## clock that happens to run alongside it. Gating a gameplay decision on wallclock
## makes that decision depend on how fast the machine happened to be rendering,
## which produces three distinct problems:
##
##   * FRAMERATE-DEPENDENT BEHAVIOUR. `max_physics_steps_per_frame = 4` means a
##     slow frame runs up to 4 ticks back-to-back; every one of them reads a
##     wallclock that barely moved, so a "0.1 s" gate can pass on 1 tick or on 4
##     depending purely on load. The enemy behaves differently on a busy machine.
##   * NON-REPRODUCIBLE REPLAYS. Two runs of the same recorded input land the same
##     gate on different ticks, so the fight diverges. This is how the class was
##     found — see EntityCull.phase_of for the measurement.
##   * MULTIPLAYER DESYNC. Under this project's host-authoritative model two peers
##     must agree on when a decision fired. They cannot agree on wallclock.
##
## So: **wallclock is for presentation, sim time is for behaviour.** Cosmetic
## timers (sfx refractories, flash decay, footstep spacing, shader phases) may keep
## reading `Time.get_ticks_msec()` — they are allowed to drift with the frame rate,
## because that is what they are describing. Anything that changes what an entity
## DOES should read this.
##
## A static-API script rather than a 15th autoload, per the CLAUDE.md architecture
## note (the CosmeticRegistry / PropRegistry pattern). A fresh `class_name` is
## invisible to `--check-only` and to headless runs until the editor rescans its
## class cache, so CONSUMERS PRELOAD THE .gd rather than naming `SimClock`
## directly — see the callers.
##
## Both accessors are monotonic and never reset, matching the wallclock functions
## they replace. NOTE the origin differs: wallclock is already large at scene start
## while sim time starts near zero, so a cache stamp initialised to 0 that used to
## be "long ago" becomes "right now". Initialise such stamps to a large negative
## (the way turtle._last_stab_ms already does) when converting a site.


## [SIMCLOCK-RATE 2026-10-13] The duel arena switches the physics rate (60 Hz) while
## it is loaded. Dividing the whole frame count by the CURRENT rate made sim time jump
## (x2 on entry, /2 on exit), so it is rebased whenever the rate changes and stays
## continuous and monotonic.
static var _base_s: float = 0.0
static var _base_frames: int = 0
static var _base_hz: int = 0

## Seconds since process start, on the physics tick clock.
static func now_s() -> float:
	var frames: int = Engine.get_physics_frames()
	var hz: int = maxi(1, Engine.physics_ticks_per_second)
	if _base_hz == 0:
		_base_hz = hz
	elif hz != _base_hz:
		_base_s += float(frames - _base_frames) / float(_base_hz)
		_base_frames = frames
		_base_hz = hz
	return _base_s + float(frames - _base_frames) / float(hz)


## Milliseconds since process start, on the physics tick clock. Integer, to drop
## into sites that were comparing `Time.get_ticks_msec()` values.
static func now_ms() -> int:
	return int(now_s() * 1000.0)
