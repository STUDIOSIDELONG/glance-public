extends RefCounted
## Frame-rate-independent conversions for smoothing / damping weights that were
## authored as PER-TICK constants at a fixed physics rate (120 Hz). Preload it:
##   const _Smooth = preload("res://addons/glance_commons/core/smooth.gd")
## At dt == 1/authored_hz both helpers return the authored value unchanged.


## Lerp weight for a per-tick weight `a_per_tick` authored at `authored_hz`, at
## timestep `dt`: 1 - (1 - a)^(dt * authored_hz)  (== 1 - exp(-k*dt), k = -ln(1-a)*hz).
static func alpha(a_per_tick: float, dt: float, authored_hz: float = 120.0) -> float:
	if a_per_tick >= 1.0:
		return 1.0
	if a_per_tick <= 0.0:
		return 0.0
	var steps: float = dt * authored_hz
	if absf(steps - 1.0) < 1e-6:
		return a_per_tick
	return 1.0 - pow(1.0 - a_per_tick, steps)


## Multiplier for a per-tick damping factor `d_per_tick` (v *= d) authored at
## `authored_hz`, at timestep `dt`: d^(dt * authored_hz).
static func damp(d_per_tick: float, dt: float, authored_hz: float = 120.0) -> float:
	if d_per_tick <= 0.0:
		return 0.0
	var steps: float = dt * authored_hz
	if absf(steps - 1.0) < 1e-6:
		return d_per_tick
	return pow(d_per_tick, steps)
