extends Control
## Three small lights that glow one after another: "still working".

var _t := 0.0


func _process(delta: float) -> void:
	if is_visible_in_tree():
		_t += delta
		queue_redraw()


func _draw() -> void:
	for i in 3:
		var glow := pow(0.5 + 0.5 * cos(_t * 3.2 - i * 1.1), 2.0)
		var at := size / 2.0 + Vector2((i - 1) * 24.0, 0)
		draw_circle(at, 5.0, Color(0.4, 0.29, 0.17).lerp(Color(1.0, 0.78, 0.36), glow), true, -1.0, true)
