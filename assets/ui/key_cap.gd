@tool
extends Control
## A keyboard key. With `alive` on, it presses itself down now and then.

@export var text := "E":
	set(v):
		text = v
		_fit()
@export var height := 32.0:
	set(v):
		height = v
		_fit()
@export var alive := false

var _t := 0.0
var _down := 0.0


func _ready() -> void:
	_fit()


func _fit() -> void:
	if not is_inside_tree():
		return
	var w := _font().get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, _letters()).x
	custom_minimum_size = Vector2(maxf(height, ceilf(w) + height * 0.62), height + 3.0)
	queue_redraw()


func _font() -> Font:
	return get_theme_font("font", "ActionLabel")


func _letters() -> int:
	return int(height * (0.62 if text.length() == 1 else 0.5))


func _process(delta: float) -> void:
	if not alive or not is_visible_in_tree():
		return
	_t = fmod(_t + delta, 1.5)
	var was := _down
	_down = maxf(0.0, 1.0 - absf(_t - 0.75) / 0.13)
	if _down != was:
		queue_redraw()


func _draw() -> void:
	var r := Rect2(0, _down * 3.0, size.x, height)
	var corner := StyleBoxFlat.new()
	corner.set_corner_radius_all(int(height * 0.17))
	corner.bg_color = Color(0.36, 0.33, 0.29)
	draw_style_box(corner, Rect2(0, 3, size.x, height))                    # side of the key
	corner.bg_color = Color(0.93, 0.9, 0.83).lerp(Color(1.0, 0.76, 0.42), _down)
	draw_style_box(corner, r)
	corner.bg_color = Color(1, 1, 1, 0.35)
	draw_style_box(corner, Rect2(r.position + Vector2(2, 1), Vector2(r.size.x - 4, height * 0.4)))
	var f := _font()
	var px := _letters()
	var w := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px)
	var at := Vector2((size.x - w.x) / 2.0, r.position.y + (height + f.get_ascent(px) - f.get_descent(px)) / 2.0)
	draw_string(f, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, Color(0.12, 0.11, 0.1))