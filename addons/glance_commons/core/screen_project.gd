extends RefCounted
## [SCREEN-PROJECT 2026-12-01] Safe world -> screen projection for every Camera3D.unproject_position
## caller. unproject_position divides by the point's projected depth: a point ON the camera plane
## errors ("p.d == 0", camera_3d.cpp) and returns Vector2(), and a point behind the lens returns a
## mirrored pixel that looks valid. Both happen in play whenever a tracked point passes beside or
## behind the camera (an enemy brushing past the lens, the camera pushed into the player), and on
## the FxPrewarm probes that tick enemy FX right at the camera.
## Callers ask in_front() first, or take project() with the value to use when there is no
## projection: the last good pixel (hold), NAN (hide), or whatever the site already treats as "none".
## Reached through a preload const (no class_name), so it is visible to --check-only and autoloads.

## True when `p` is in front of the camera's near plane, i.e. it has a real screen position.
## Camera3D.is_position_behind is the engine's own test (it includes the near plane).
static func in_front(cam: Camera3D, p: Vector3) -> bool:
	return cam != null and is_instance_valid(cam) and p.is_finite() and not cam.is_position_behind(p)


## `p`'s screen pixel, or `fallback` when it has none (on or behind the near plane).
static func project(cam: Camera3D, p: Vector3, fallback: Vector2 = Vector2(NAN, NAN)) -> Vector2:
	return cam.unproject_position(p) if in_front(cam, p) else fallback
