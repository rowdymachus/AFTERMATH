extends Node3D
## One reusable burst effect. Add the scene once, then call play_at() as often as needed.
## Shows things only: no rules, no collisions, no random game results.
##
## The particle nodes below this one are copied `copies` times and used in turn, so a new
## burst never cuts off the one before it. Nothing is created or freed while playing.

@export_range(1, 6) var copies := 2

var _sets: Array[Array] = []
var _next := 0


func _ready() -> void:
	var first: Array[CPUParticles3D] = []
	for c in get_children():
		if c is CPUParticles3D:
			first.append(c)
	_sets.append(first)
	for i in copies - 1:
		var more: Array[CPUParticles3D] = []
		for p in first:
			var d: CPUParticles3D = p.duplicate()
			add_child(d)
			more.append(d)
		_sets.append(more)


## Plays the burst where the node stands now.
func play() -> void:
	for p: CPUParticles3D in _sets[_next]:
		p.restart()
	_next = (_next + 1) % _sets.size()


## Moves to a world position and plays. `facing` is the way the burst should fly out
## (for a tree: from the trunk towards the player). Leave it out for straight up effects.
func play_at(world_position: Vector3, facing := Vector3.ZERO) -> void:
	global_position = world_position
	var flat := Vector3(facing.x, 0.0, facing.z)
	if flat.length_squared() > 0.0001:
		global_basis = Basis.looking_at(flat.normalized())
	play()


func is_playing() -> bool:
	for s in _sets:
		for p: CPUParticles3D in s:
			if p.emitting:
				return true
	return false
