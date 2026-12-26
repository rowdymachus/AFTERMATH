extends "res://assets/effects/effect.gd"
## Small dust puff at the feet. Either call play_at(feet) yourself for every step, or call
## walk_to(feet) every frame and it puffs once per step of walking.

@export var step_length := 1.7      ## metres walked between puffs
@export var jump_distance := 2.0    ## a bigger move in one frame is a teleport, not a walk

var _last := Vector3.INF
var _walked := 0.0


func walk_to(feet: Vector3) -> void:
	if not _last.is_finite():
		_last = feet
		return
	var moved := Vector2(feet.x - _last.x, feet.z - _last.z).length()
	_last = feet
	if moved > jump_distance:
		_walked = 0.0
		return
	_walked += moved
	if _walked >= step_length:
		_walked = fmod(_walked, step_length)
		play_at(feet)
