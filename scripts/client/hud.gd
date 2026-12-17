class_name Hud
extends CanvasLayer
## Read-only display: inventory and the last result. Never changes state.

var _inv := Label.new()
var _msg := Label.new()
var _help := Label.new()


func _ready() -> void:
	for l in [_inv, _msg, _help]:
		add_child(l)
	_inv.position = Vector2(16, 16)
	_msg.position = Vector2(16, 120)
	_help.position = Vector2(16, 160)
	_help.text = "WASD move · mouse look · Space jump · E use · B place wall · R rotate · X dismantle · F5 save"
	var cross := Label.new()
	cross.text = "+"
	cross.set_anchors_preset(Control.PRESET_CENTER)
	add_child(cross)


func bind(world: WorldAdapter) -> void:
	world.inventory_changed.connect(show_inventory)
	world.message.connect(func(t: String) -> void: _msg.text = t)


func show_inventory(inv: Array) -> void:
	var parts: Array[String] = []
	for s in inv:
		parts.append("%s x%d" % [s["item_id"], s["quantity"]])
	_inv.text = "Pack: " + (", ".join(parts) if parts.size() > 0 else "empty")
