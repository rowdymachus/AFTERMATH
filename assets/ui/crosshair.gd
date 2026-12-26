extends Control
## A small dot. When there is something to use, a broken ring closes in around it and turns.
## hit() makes it jump, for a confirmed chop or pickup.

const EMBER := Color(1.0, 0.7, 0.36)
const SHADE := Color(0.04, 0.04, 0.04, 0.55)

var active := false

var _shown := 0.0
var _jump := 0.0
var _turn := 0.0


func hit() -> void:
	_jump = 1.0


func _process(delta: float) -> void:
	var to := 1.0 if active else 0.0
	if _shown == to and to == 0.0 and _jump == 0.0:
		return
	_shown = move_toward(_shown, to, delta * 7.0)
	_jump = move_toward(_jump, 0.0, delta * 3.6)
	_turn += delta * 0.7
	queue_redraw()


func _draw() -> void:
	var c := size / 2.0
	draw_circle(c, 3.4, Color(0.04, 0.04, 0.04, 0.7), true, -1.0, true)
	draw_circle(c, 2.1, Color(1, 0.98, 0.94).lerp(EMBER, _jump), true, -1.0, true)
	var seen := maxf(_shown, _jump)
	if seen <= 0.0:
		return
	var r := 11.0 + (1.0 - _shown) * 7.0 * float(active) + sin(_jump * PI) * 7.0
	for i in 3:
		var from := _turn + i * TAU / 3.0
		draw_arc(c, r, from, from + 1.5, 14, Color(SHADE, SHADE.a * seen), 4.5, true)
		draw_arc(c, r, from, from + 1.5, 14, Color(EMBER, seen), 2.2, true)