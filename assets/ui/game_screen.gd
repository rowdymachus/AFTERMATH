extends CanvasLayer
## The in-game screen. It only shows what it is told; it never asks the game anything and
## never changes anything. Every function may be called at any time after it is in the tree.
## Clicks and keys pass through it (it must never swallow mouse capture or building clicks).

const ItemIcon := preload("res://assets/ui/item_icon.gd")
const SLOT := 56.0
const MAX_MESSAGES := 3

const GOOD := Color(0.62, 0.83, 0.45)
const WAIT := Color(0.97, 0.75, 0.32)
const BAD := Color(0.95, 0.5, 0.4)
const PLAIN := Color(0.95, 0.91, 0.82)

## state -> [text, colour]
const CONNECTION := {
	"connecting": ["Connecting...", WAIT],
	"online": ["Connected", GOOD],
	"waiting": ["Waiting for the server...", WAIT],
	"reconnecting": ["Connection lost. Reconnecting...", WAIT],
	"offline": ["Not connected", BAD],
}

@onready var _root: Control = $Root
@onready var _crosshair: Control = $Root/Crosshair
@onready var _prompt: Control = $Root/Prompt
@onready var _press: Label = $Root/Prompt/Row/Press
@onready var _key: Control = $Root/Prompt/Row/Key
@onready var _letter: Label = $Root/Prompt/Row/Key/Letter
@onready var _action: Label = $Root/Prompt/Row/Action
@onready var _note: Label = $Root/Prompt/Row/Note
@onready var _connection_dot: Panel = $Root/Connection/Row/Dot
@onready var _connection_text: Label = $Root/Connection/Row/Text
@onready var _save_warning: Control = $Root/SaveWarning
@onready var _save_text: Label = $Root/SaveWarning/Column/Text
@onready var _messages: VBoxContainer = $Root/Messages
@onready var _empty: Label = $Root/Pack/Column/Empty
@onready var _slots: GridContainer = $Root/Pack/Column/Slots
@onready var _help: Label = $Root/Help

var _dot_style := StyleBoxFlat.new()


func _ready() -> void:
	_dot_style.set_corner_radius_all(5)
	_connection_dot.add_theme_stylebox_override("panel", _dot_style)
	_let_clicks_through(_root)
	set_connection("connecting")
	set_pack([])
	set_help("")


# ---------------------------------------------------------------- pack

## items: [{"item_id": "wood", "quantity": 3}, ...] - the same list `inventory_changed` sends.
func set_pack(items: Array) -> void:
	for c in _slots.get_children():
		_slots.remove_child(c)
		c.queue_free()
	for it: Dictionary in items:
		_slots.add_child(_slot(str(it.get("item_id", "")), int(it.get("quantity", 0))))
	_empty.visible = items.is_empty()
	_slots.visible = not items.is_empty()


func _slot(item_id: String, quantity: int) -> Control:
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 2)
	var box := PanelContainer.new()
	box.theme_type_variation = "SlotPanel"
	box.custom_minimum_size = Vector2(SLOT, SLOT)
	box.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	box.add_child(_icon(item_id, 44.0))
	if quantity != 1:
		var count := Label.new()
		count.text = str(quantity)
		count.theme_type_variation = "WorldLabel"
		count.add_theme_font_size_override("font_size", 18)
		count.add_theme_constant_override("outline_size", 9)
		count.add_theme_color_override("font_outline_color", Color(0.1, 0.07, 0.05))
		count.size_flags_horizontal = Control.SIZE_SHRINK_END
		count.size_flags_vertical = Control.SIZE_SHRINK_END
		box.add_child(count)
	column.add_child(box)
	var title := Label.new()
	title.text = item_name(item_id)
	title.theme_type_variation = "SmallLabel"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(title)
	_let_clicks_through(column)
	return column


func _icon(item_id: String, pixels: float) -> Control:
	var icon := ItemIcon.new()
	icon.item_id = item_id
	icon.custom_minimum_size = Vector2(pixels, pixels)
	return icon


static func item_name(item_id: String) -> String:
	var known: Dictionary = ItemConfig.ITEMS.get(item_id, {})
	return str(known.get("display_name", item_id.capitalize()))


# ---------------------------------------------------------------- "Press E"

## set_prompt("E", "Chop tree", "5 left") -> Press [E] Chop tree  5 left
func set_prompt(key: String, action: String, note := "") -> void:
	_show_prompt(key, action, note)


## Text without a key, for things that cannot be used now ("Stump, grows back in time").
func set_info(text: String) -> void:
	_show_prompt("", text, "")


func clear_prompt() -> void:
	_prompt.visible = false
	_crosshair.active = false


## Takes the game's hint lines as they are today: "E: Chop tree (5 left)", "" and so on.
func set_hint(text: String) -> void:
	if text == "":
		clear_prompt()
	elif text.length() > 3 and text.substr(1, 2) == ": ":
		var action := text.substr(3)
		var note := ""
		var open := action.rfind(" (")
		if open > 0 and action.ends_with(")"):
			note = action.substr(open + 2, action.length() - open - 3)
			action = action.substr(0, open)
		set_prompt(text[0], action, note)
	else:
		set_info(text)


func _show_prompt(key: String, action: String, note: String) -> void:
	_press.visible = key != ""
	_key.visible = key != ""
	_letter.text = key
	_action.text = action
	_note.text = note
	_note.visible = note != ""
	_prompt.visible = true
	_prompt.reset_size()
	_crosshair.active = key != ""


# ---------------------------------------------------------------- short messages

## kind: "info", "good" or "bad". Goes away by itself.
func show_message(text: String, kind := "info", seconds := 3.0) -> void:
	_add_message(text, {"good": GOOD, "bad": BAD}.get(kind, PLAIN), "", seconds)


## "+1 Wood" with its picture. Call it when the server confirmed the item.
func show_gain(item_id: String, quantity: int) -> void:
	_add_message("+%d %s" % [quantity, item_name(item_id)], GOOD, item_id, 2.2)


func _add_message(text: String, color: Color, item_id: String, seconds: float) -> void:
	if text == "":
		return
	while _messages.get_child_count() >= MAX_MESSAGES:
		var old := _messages.get_child(0)
		_messages.remove_child(old)
		old.queue_free()
	var panel := PanelContainer.new()
	panel.theme_type_variation = "MessagePanel"
	panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	var row := HBoxContainer.new()
	panel.add_child(row)
	if item_id != "":
		row.add_child(_icon(item_id, 24.0))
	var label := Label.new()
	label.text = text
	label.add_theme_color_override("font_color", color)
	row.add_child(label)
	_let_clicks_through(panel)
	_messages.add_child(panel)
	var t := panel.create_tween()
	t.tween_interval(seconds)
	t.tween_property(panel, "modulate:a", 0.0, 0.4)
	t.tween_callback(panel.queue_free)


# ---------------------------------------------------------------- save warning

## Stays on screen until clear_save_warning(). Call that only after a save has succeeded.
func show_save_warning(text := "Your latest changes could be lost if the game closes now.") -> void:
	_save_text.text = text
	_save_warning.visible = true
	_save_warning.reset_size()


func clear_save_warning() -> void:
	_save_warning.visible = false


# ---------------------------------------------------------------- connection and help

## state: "connecting", "online", "waiting", "reconnecting" or "offline".
func set_connection(state: String) -> void:
	var c: Array = CONNECTION.get(state, CONNECTION["offline"])
	_connection_text.text = c[0]
	_dot_style.bg_color = c[1]


## Small key list at the bottom left; "" hides it.
func set_help(text: String) -> void:
	_help.text = text
	_help.visible = text != ""


func _let_clicks_through(c: Control) -> void:
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in c.get_children():
		if child is Control:
			_let_clicks_through(child)
