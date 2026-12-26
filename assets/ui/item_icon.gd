@tool
extends Control
## Item picture. The pictures are made from the game's own models (source/bake_ui_art.gd).
## An item without a picture shows a small drawn sack.

const PICTURES := {
	"axe_basic": preload("res://assets/ui/art/item_axe_basic.res"),
	"wood": preload("res://assets/ui/art/item_wood.res"),
	"plank": preload("res://assets/ui/art/item_plank.res"),
}

@export var item_id := "wood":
	set(v):
		item_id = v
		queue_redraw()


func _init() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS


func _draw() -> void:
	var side := minf(size.x, size.y)
	paint(self, item_id, Rect2((size - Vector2(side, side)) / 2.0, Vector2(side, side)))


## Draws the picture of an item, with a soft shadow, on any control that is drawing itself.
static func paint(on: CanvasItem, id: String, r: Rect2) -> void:
	var picture: Texture2D = PICTURES.get(id)
	if picture != null:
		for i in 3:
			on.draw_texture_rect(picture, Rect2(r.position + Vector2(1, 1.4) * (i + 1), r.size), false, Color(0, 0, 0, 0.22))
		on.draw_texture_rect(picture, r, false)
		return
	var s := r.size.x / 48.0
	on.draw_set_transform(r.position, 0.0, Vector2(s, s))
	_shape(on, [Vector2(17, 14), Vector2(31, 14), Vector2(40, 30), Vector2(37, 42), Vector2(11, 42), Vector2(8, 30)], Color(0.6, 0.5, 0.36))
	_shape(on, [Vector2(17, 16), Vector2(24, 16), Vector2(18, 38), Vector2(12, 38), Vector2(11, 30)], Color(0.72, 0.62, 0.46))
	_shape(on, [Vector2(16, 6), Vector2(32, 6), Vector2(29, 14), Vector2(19, 14)], Color(0.66, 0.56, 0.41))
	on.draw_line(Vector2(17, 14), Vector2(31, 14), Color(0.35, 0.22, 0.12), 3.0)
	on.draw_set_transform(Vector2.ZERO)


static func _shape(on: CanvasItem, points: Array, color: Color) -> void:
	on.draw_colored_polygon(PackedVector2Array(points), color)