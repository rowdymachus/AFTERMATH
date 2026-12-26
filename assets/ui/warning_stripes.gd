@tool
extends Control
## Yellow and black stripes that keep moving, like a warning tape.

var _t := 0.0


func _process(delta: float) -> void:
	if is_visible_in_tree():
		_t = fmod(_t + delta * 16.0, 22.0)
		queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.13, 0.12, 0.11))
	var x := -44.0 + _t
	while x < size.x:
		# a slanted stripe, cut off at both ends of the tape
		var p := PackedVector2Array()
		for q: Vector2 in [Vector2(x + size.y, 0), Vector2(x + size.y + 11.0, 0), Vector2(x + 11.0, size.y), Vector2(x, size.y)]:
			p.append(Vector2(clampf(q.x, 0.0, size.x), q.y))
		if p[1].x - p[0].x + p[2].x - p[3].x > 0.5:
			draw_colored_polygon(p, Color(1.0, 0.7, 0.16))
		x += 22.0