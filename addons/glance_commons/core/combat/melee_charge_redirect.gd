extends RefCounted

## Shared melee charge transfer (owner 2026-12-08). The charge TYPE is set by the direction it
## started in. Swipe charges are interchangeable: a left or right swipe windup flips to the other
## side when the actor's strafe asks for the opposite side, build-up kept. Forward and backward
## charges keep their type for the whole windup; movement keys during them only move the actor.
## Forward/back input never turns a swipe into a thrust either, so moving while winding a swipe is
## free. Pure data in, side out, so the player, a puppet or an AI actor can drive it from its own
## input and keep its own charge timer untouched.
##
## Sides follow the lunge convention: -1 left swipe, 0 forward lunge, 1 right swipe,
## 3 backward attack.

## Sandbox switch: off restores "the attack you started charging is the one you throw".
static var ENABLED := true

## `lateral` is the sign of the actor's held strafe this tick (-1 left, 0 none, 1 right). Only a
## swipe charge reads it, and only the opposite side changes anything.
static func redirect(current: int, lateral: int) -> int:
	if not ENABLED:
		return current
	if (current == -1 or current == 1) and lateral != 0 and lateral != current:
		return lateral
	return current
