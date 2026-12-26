extends "res://assets/effects/effect.gd"
## Dust along a fallen trunk, plus leaves where the crown lands.
## Call play_fall() at the moment the tree touches the ground, not when it starts to tip.


## base: world position of the stump. fall_direction: the way the tree fell.
## length: how long the fallen tree is, in metres.
func play_fall(base: Vector3, fall_direction: Vector3, length := 4.0) -> void:
	for s in _sets:
		for p: CPUParticles3D in s:
			if String(p.name).begins_with("Leaves"):
				p.position = Vector3(0, 0.5, -length * 0.8)
			else:
				p.position.z = -length * 0.5      # one emitter on each side of the trunk
				p.emission_box_extents = Vector3(0.1, 0.05, length * 0.5)
	play_at(base, fall_direction)
