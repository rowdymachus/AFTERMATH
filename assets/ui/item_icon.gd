@tool
extends Control
## Simple item picture drawn in code (no image files, sharp at every size).
## Known ids: axe_basic, wood, plank. Any other id shows a small sack.

const DARK := Color(0.13, 0.09, 0.06)
const BARK := Color(0.47, 0.31, 0.19)
const BARK_LIGHT := Color(0.6, 0.42, 0.26)
const CUT := Color(0.89, 0.72, 0.47)
const RING := Color(0.69, 0.49, 0.28)
const STEEL := Color(0.74, 0.77, 0.78)
const STEEL_LIGHT := Color(0.92, 0.94, 0.93)
const CLOTH := Color(0.72, 0.62, 0.45)

@export var item_id := "wood":
	set(v):
		item_id = v
		queue_redraw()


func _draw() -> void:
	# everything below is drawn on a 48 x 48 sheet, then fitted into this control
	var s := minf(size.x, size.y) / 48.0
	draw_set_transform((size - Vector2(48, 48) * s) / 2.0, 0.0, Vector2(s, s))
	match item_id:
		"axe_basic": _axe()
		"wood": _wood()
		"plank": _plank()
		_: _sack()


func _shape(points: Array, color: Color) -> void:
	var p := PackedVector2Array(points)
	draw_colored_polygon(p, color)
	p.append(p[0])
	draw_polyline(p, DARK, 2.0, true)


func _log(y: float, x: float) -> void:
	_shape([Vector2(x, y - 7), Vector2(x + 26, y - 7), Vector2(x + 26, y + 7), Vector2(x, y + 7)], BARK)
	draw_line(Vector2(x + 8, y - 3), Vector2(x + 21, y - 3), BARK_LIGHT, 2.0)
	draw_line(Vector2(x + 11, y + 2), Vector2(x + 24, y + 2), BARK_LIGHT, 2.0)
	draw_circle(Vector2(x, y), 8.0, DARK, true, -1.0, true)
	draw_circle(Vector2(x, y), 6.4, CUT, true, -1.0, true)
	draw_arc(Vector2(x, y), 3.4, 0, TAU, 20, RING, 1.5, true)


func _wood() -> void:
	_log(15, 15)
	_log(32, 11)


func _plank() -> void:
	for i in 3:
		var y := 8.0 + i * 12.0
		var x := 4.0 + (i % 2) * 3.0
		_shape([Vector2(x, y), Vector2(x + 37, y), Vector2(x + 37, y + 9), Vector2(x, y + 9)], CUT)
		draw_line(Vector2(x + 6, y + 3.2), Vector2(x + 24, y + 3.2), RING, 1.3)
		draw_line(Vector2(x + 15, y + 6.2), Vector2(x + 32, y + 6.2), RING, 1.3)


func _axe() -> void:
	_shape([Vector2(9, 44), Vector2(5, 40), Vector2(31, 8), Vector2(35, 11)], BARK_LIGHT)
	_shape([Vector2(23, 10), Vector2(30, 4), Vector2(44, 14), Vector2(45, 30), Vector2(37, 27), Vector2(31, 20)], STEEL)
	draw_polyline(PackedVector2Array([Vector2(42.5, 15), Vector2(43.2, 27)]), STEEL_LIGHT, 2.0, true)


func _sack() -> void:
	_shape([Vector2(17, 14), Vector2(31, 14), Vector2(40, 30), Vector2(37, 42), Vector2(11, 42), Vector2(8, 30)], CLOTH)
	_shape([Vector2(16, 6), Vector2(32, 6), Vector2(29, 14), Vector2(19, 14)], CLOTH)
	draw_line(Vector2(17, 14), Vector2(31, 14), BARK, 3.0)
