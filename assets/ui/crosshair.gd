@tool
extends Control
## A small dot; a ring appears around it when there is something to use.

@export var active := false:
	set(v):
		if v != active:
			active = v
			queue_redraw()


func _draw() -> void:
	var c := size / 2.0
	draw_circle(c, 3.4, Color(0.08, 0.06, 0.05, 0.75), true, -1.0, true)
	draw_circle(c, 2.1, Color(0.98, 0.95, 0.88), true, -1.0, true)
	if active:
		draw_arc(c, 10.0, 0, TAU, 32, Color(0.08, 0.06, 0.05, 0.6), 4.0, true)
		draw_arc(c, 10.0, 0, TAU, 32, Color(0.97, 0.79, 0.44), 2.0, true)
