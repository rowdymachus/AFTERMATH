extends Control
## The small connection light. With `busy` on, a ring keeps spreading from it.

var color := Color.WHITE:
	set(v):
		color = v
		queue_redraw()
var busy := true:
	set(v):
		busy = v
		queue_redraw()

var _t := 0.0


func _process(delta: float) -> void:
	if busy and is_visible_in_tree():
		_t = fmod(_t + delta / 1.1, 1.0)
		queue_redraw()


func _draw() -> void:
	var c := size / 2.0
	if busy:
		draw_arc(c, 4.0 + _t * 8.0, 0, TAU, 24, Color(color, 1.0 - _t), 2.0, true)
	draw_circle(c, 5.6, Color(0, 0, 0, 0.5), true, -1.0, true)
	draw_circle(c, 4.2, color, true, -1.0, true)
	draw_circle(c - Vector2(1.2, 1.4), 1.3, Color(1, 1, 1, 0.6), true, -1.0, true)