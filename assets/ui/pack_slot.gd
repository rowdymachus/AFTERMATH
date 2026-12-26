extends Control
## One place in the pack: worn metal plate, item picture, number and name.

const ItemIcon := preload("res://assets/ui/item_icon.gd")
const PLATE := preload("res://assets/ui/art/slot.res")
const SIDE := 66.0
const NAME := 18.0
const EMBER := Color(1.0, 0.66, 0.3)

var item_id := ""
var quantity := 0
var title := ""

var _jump := 0.0


func _init() -> void:
	custom_minimum_size = Vector2(SIDE, SIDE + NAME)
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)


func put(id: String, count: int, name_text: String, jump: bool) -> void:
	if id == item_id and count == quantity:
		return
	item_id = id
	quantity = count
	title = name_text
	if jump:
		_jump = 1.0
		set_process(true)
	queue_redraw()


func _process(delta: float) -> void:
	_jump = move_toward(_jump, 0.0, delta * 1.9)
	if _jump == 0.0:
		set_process(false)
	queue_redraw()


func _draw() -> void:
	var plate := Rect2(0, 0, SIDE, SIDE)
	if item_id == "":
		draw_texture_rect(PLATE, plate, false, Color(0.8, 0.82, 0.85, 0.5))
		return
	draw_texture_rect(PLATE, plate, false, Color.WHITE.lerp(Color(1.9, 1.35, 0.9), _jump))
	# the picture jumps up and settles again
	var grow := 1.0 + sin(_jump * PI) * 0.22
	var side := (SIDE - 10.0) * grow
	ItemIcon.paint(self, item_id, Rect2(Vector2(SIDE - side, SIDE - side) / 2.0 - Vector2(0, sin(_jump * PI) * 5.0), Vector2(side, side)))
	if quantity != 1:
		var f := get_theme_font("font", "ActionLabel")
		var text := str(quantity)
		var px := 21
		var w := f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
		var at := Vector2(SIDE - w - 7.0, SIDE - 7.0)
		draw_string_outline(f, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, 7, Color(0.05, 0.045, 0.04, 0.95))
		draw_string(f, at, text, HORIZONTAL_ALIGNMENT_LEFT, -1, px, Color(1, 0.98, 0.94).lerp(EMBER, _jump))
	var small := get_theme_font("font", "SmallLabel")
	var line := Vector2(-3, SIDE + NAME - 4.0)
	draw_string_outline(small, line, title, HORIZONTAL_ALIGNMENT_CENTER, SIDE + 6.0, 13, 4, Color(0, 0, 0, 0.6))
	draw_string(small, line, title, HORIZONTAL_ALIGNMENT_CENTER, SIDE + 6.0, 13, Color(0.92, 0.9, 0.85))