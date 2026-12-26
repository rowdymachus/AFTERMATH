extends Control
## A thin line with an ember running along it: "still working".

const EMBER := Color(1.0, 0.6, 0.24)

var _t := 0.0


func _process(delta: float) -> void:
	if is_visible_in_tree():
		_t += delta
		queue_redraw()


func _draw() -> void:
	var y := size.y / 2.0
	var w := minf(size.x, 360.0)
	draw_line(Vector2(0, y), Vector2(w, y), Color(1, 0.95, 0.88, 0.16), 2.0)
	# runs from left to right, slower at both ends
	var turn := fmod(_t / 2.1, 1.0)
	var head := smoothstep(0.0, 1.0, turn) * (w + 130.0)
	for i in 26:
		var from := clampf(head - (i + 1) * 5.0, 0.0, w)
		var to := clampf(head - i * 5.0, 0.0, w)
		if to > from:
			var k := 1.0 - i / 26.0
			draw_line(Vector2(from, y), Vector2(to, y), Color(EMBER, k * k), 3.0)
	if head < w:
		draw_circle(Vector2(head, y), 6.0, Color(EMBER, 0.25), true, -1.0, true)
		draw_circle(Vector2(head, y), 3.0, Color(1.0, 0.88, 0.62), true, -1.0, true)
