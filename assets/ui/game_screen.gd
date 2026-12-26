extends CanvasLayer
## The in-game screen. It only shows what it is told; it never asks the game anything and
## never changes anything. Every function may be called at any time after it is in the tree.
## Clicks and keys pass through it (it must never swallow mouse capture or building clicks).

const ItemIcon := preload("res://assets/ui/item_icon.gd")
const PackSlot := preload("res://assets/ui/pack_slot.gd")
const KeyCap := preload("res://assets/ui/key_cap.gd")
const MIN_SLOTS := 6
const MAX_MESSAGES := 3
const HELP_SECONDS := 14.0

const GOOD := Color(0.66, 0.86, 0.48)
const WAIT := Color(1.0, 0.72, 0.3)
const BAD := Color(1.0, 0.5, 0.38)
const PLAIN := Color(0.94, 0.92, 0.87)

## state -> [text, colour, still busy]
const CONNECTION := {
	"connecting": ["Connecting", WAIT, true],
	"online": ["Connected", GOOD, false],
	"waiting": ["The server is slow to answer", WAIT, true],
	"reconnecting": ["Connection lost. Trying again", WAIT, true],
	"offline": ["Not connected", BAD, false],
}

@onready var _root: Control = $Root
@onready var _crosshair: Control = $Root/Crosshair
@onready var _prompt: Control = $Root/Prompt
@onready var _letter: Control = $Root/Prompt/Row/Key
@onready var _action: Label = $Root/Prompt/Row/Words/Action
@onready var _note: Label = $Root/Prompt/Row/Words/Note
@onready var _connection_light: Control = $Root/Connection/Light
@onready var _connection_text: Label = $Root/Connection/Text
@onready var _save_warning: Control = $Root/SaveWarning
@onready var _save_text: Label = $Root/SaveWarning/Column/Text
@onready var _messages: Control = $Root/Messages      ## every short line, centre and right
@onready var _empty: Label = $Root/Pack/Empty
@onready var _slots: GridContainer = $Root/Pack/Places/Slots   ## places with something in them
@onready var _spare: HBoxContainer = $Root/Pack/Places/Spare   ## empty places after them
@onready var _help: VBoxContainer = $Root/Help

var _pack_known := false
var _tweens := {}


func _ready() -> void:
	_let_clicks_through(_root)
	set_connection("connecting")
	_messages.resized.connect(_arrange)
	for i in MIN_SLOTS:
		_spare.add_child(PackSlot.new())
	set_help("")


## One running movement per name: a new one replaces the old one.
func _tween(id: String) -> Tween:
	if _tweens.has(id):
		_tweens[id].kill()
	_tweens[id] = create_tween()
	return _tweens[id]


# ---------------------------------------------------------------- pack

## items: [{"item_id": "wood", "quantity": 3}, ...] - the same list `inventory_changed` sends.
## A place whose item or number went up jumps (not for the first list after joining).
func set_pack(items: Array) -> void:
	while _slots.get_child_count() < items.size():
		_slots.add_child(PackSlot.new())
	while _slots.get_child_count() > items.size():
		_drop(_slots, _slots.get_child(-1))
	for i in items.size():
		var slot: Control = _slots.get_child(i)
		var id := str(items[i].get("item_id", ""))
		var n := int(items[i].get("quantity", 0))
		slot.put(id, n, item_name(id), _pack_known and (id != slot.item_id or n > slot.quantity))
	for i in _spare.get_child_count():
		_spare.get_child(i).visible = i < MIN_SLOTS - items.size()
	_slots.visible = not items.is_empty()
	_spare.visible = items.size() < MIN_SLOTS
	_empty.visible = items.is_empty()
	_pack_known = true


func _icon(item_id: String, pixels: float) -> Control:
	var icon := ItemIcon.new()
	icon.item_id = item_id
	icon.custom_minimum_size = Vector2(pixels, pixels)
	return icon


static func item_name(item_id: String) -> String:
	var known: Dictionary = ItemConfig.ITEMS.get(item_id, {})
	return str(known.get("display_name", item_id.capitalize()))

# ---------------------------------------------------------------- "Press E"

## set_prompt("E", "Chop tree", "5 left") -> [E] Chop tree / 5 left
func set_prompt(key: String, action: String, note := "") -> void:
	_show_prompt(key, action, note)


## Text without a key, for things that cannot be used now ("Stump, grows back in time").
func set_info(text: String) -> void:
	_show_prompt("", text, "")


func clear_prompt() -> void:
	_crosshair.active = false
	_prompt.visible = false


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
	var fresh := not _prompt.visible or _action.text != action
	_letter.visible = key != ""
	_letter.text = key
	_action.text = action
	_note.text = note
	_note.visible = note != ""
	_prompt.visible = true
	_prompt.reset_size()
	_crosshair.active = key != ""
	var t := _tween("prompt")
	if fresh:
		_prompt.modulate.a = 0.0
		_prompt.pivot_offset = _prompt.size / 2.0
		_prompt.scale = Vector2(0.86, 0.86)
	t.set_parallel()
	t.tween_property(_prompt, "modulate:a", 1.0, 0.12)
	t.tween_property(_prompt, "scale", Vector2.ONE, 0.22).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


# ---------------------------------------------------------------- short messages

## kind: "info", "good" or "bad". Goes away by itself. The same words twice do not pile up.
func show_message(text: String, kind := "info", seconds := 3.0) -> void:
	if text == "":
		return
	var line: Control = null
	for c in _lines(false):
		if c.get_meta("text") == text:
			line = c
	if line == null:
		while _lines(false).size() >= MAX_MESSAGES:
			_drop(_messages, _lines(false)[0])
		var label := Label.new()
		label.text = text
		label.theme_type_variation = "ShadowLabel"
		label.add_theme_color_override("font_color", {"good": GOOD, "bad": BAD}.get(kind, PLAIN))
		line = _line(label, "FadePanel")
		line.set_meta("text", text)
		_arrange()
	var panel: Control = line.get_child(0)
	var t := _restart(line)
	if kind == "bad":
		# a short "no" shake
		for x: float in [-9.0, 7.0, -5.0, 3.0, 0.0]:
			t.tween_property(panel, "position:x", x, 0.045)
	else:
		panel.position.y = 12.0
		t.tween_property(panel, "position:y", 0.0, 0.2).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_leave(t, line, seconds)


## "+1 Wood" with its picture, sliding in from the right. Call it when the server confirmed
## the item. More of the same item adds up in the same line.
func show_gain(item_id: String, quantity: int) -> void:
	_crosshair.hit()
	var line: Control = null
	for c in _lines(true):
		if c.get_meta("item") == item_id:
			line = c
	var number: Label
	if line == null:
		while _lines(true).size() >= MAX_MESSAGES:
			_drop(_messages, _lines(true)[0])
		var row := HBoxContainer.new()
		number = Label.new()
		number.theme_type_variation = "GainNumber"
		row.add_child(number)
		var what := Label.new()
		what.text = item_name(item_id)
		what.theme_type_variation = "ActionLabel"
		row.add_child(what)
		row.add_child(_icon(item_id, 42.0))
		number.text = "+%d" % quantity
		line = _line(row, "SidePanel")
		line.set_meta("item", item_id)
		line.set_meta("number", number)
		line.set_meta("total", quantity)
		_arrange()
		line.get_child(0).position.x = line.size.x + 60.0
	else:
		number = line.get_meta("number")
		line.set_meta("total", int(line.get_meta("total")) + quantity)
		number.text = "+%d" % line.get_meta("total")
		line.get_child(0).reset_size()
		line.size = line.get_child(0).get_combined_minimum_size()
		_arrange()
		line.get_child(0).position.x = -10.0
	var t := _restart(line)
	t.tween_property(line.get_child(0), "position:x", 0.0, 0.28).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	number.modulate = Color(1.7, 1.6, 1.4)
	t.parallel().tween_property(number, "modulate", Color.WHITE, 0.5)
	_leave(t, line, 2.6)


## One line. _arrange() places the holder; the panel inside it is free to move.
func _line(content: Control, look: String) -> Control:
	var holder := Control.new()
	var panel := PanelContainer.new()
	panel.theme_type_variation = look
	panel.add_child(content)
	holder.add_child(panel)
	_let_clicks_through(holder)
	_messages.add_child(holder)
	holder.size = panel.get_combined_minimum_size()
	return holder


## The gains ("+1 Wood") or the other lines, oldest first.
func _lines(gains: bool) -> Array:
	return _messages.get_children().filter(func(c: Node) -> bool: return c.has_meta("item") == gains and not c.is_queued_for_deletion())


## Messages stand under the "E" line, the newest lowest; gains grow upward at the right edge.
func _arrange() -> void:
	var y := _messages.size.y / 2.0 + 112.0
	for line: Control in _lines(false):
		line.position = Vector2((_messages.size.x - line.size.x) / 2.0, y)
		y += line.size.y + 4.0
	y = _messages.size.y - 150.0
	var newest_first := _lines(true)
	newest_first.reverse()
	for line: Control in newest_first:
		y -= line.size.y
		line.position = Vector2(_messages.size.x - line.size.x, y)
		y -= 5.0

func _restart(line: Control) -> Tween:
	if line.has_meta("tween"):
		(line.get_meta("tween") as Tween).kill()
	line.modulate.a = 1.0
	var t := line.create_tween()
	line.set_meta("tween", t)
	return t


func _leave(t: Tween, line: Control, seconds: float) -> void:
	t.tween_interval(seconds)
	t.tween_property(line, "modulate:a", 0.0, 0.35)
	t.tween_callback(func() -> void:
		line.queue_free()
		_arrange())


func _drop(list: Node, line: Node) -> void:
	list.remove_child(line)
	line.queue_free()


# ---------------------------------------------------------------- save warning

## Stays on screen until clear_save_warning(). Call that only after a save has succeeded.
func show_save_warning(text := "Keep the game open. Your latest changes could be lost if it closes now.") -> void:
	_save_text.text = text
	if _save_warning.visible:
		return
	_save_warning.visible = true
	_save_warning.reset_size()
	_save_warning.position.y = -90.0
	_tween("warning").tween_property(_save_warning, "position:y", 18.0, 0.4).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


func clear_save_warning() -> void:
	if _save_warning.visible:
		_save_warning.visible = false
		show_message("Saved", "good", 2.0)

# ---------------------------------------------------------------- connection and help

## state: "connecting", "online", "waiting", "reconnecting" or "offline".
## "Connected" goes away after a moment and leaves only the green light.
func set_connection(state: String) -> void:
	var c: Array = CONNECTION.get(state, CONNECTION["offline"])
	_connection_text.text = c[0]
	_connection_light.color = c[1]
	_connection_light.busy = c[2]
	_connection_text.modulate.a = 1.0
	var t := _tween("connection")
	if state == "online":
		t.tween_interval(3.0)
		t.tween_property(_connection_text, "modulate:a", 0.0, 0.6)
	else:
		t.tween_interval(0.01)


## Key list at the bottom left, for example "WASD move · E use"; "" hides it. The first word
## of each part is drawn as a key. It gets faint after a while.
func set_help(text: String) -> void:
	for c in _help.get_children():
		_drop(_help, c)
	_help.visible = text != ""
	var tag := ""
	var open := text.find("[")
	if open >= 0:
		tag = text.substr(open).trim_prefix("[").trim_suffix("]")
		text = text.substr(0, open)
	for part in text.split("·", false):
		var words := part.strip_edges()
		if words == "":
			continue
		var row := HBoxContainer.new()
		var key := KeyCap.new()
		key.height = 20.0
		key.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		key.text = words.get_slice(" ", 0).capitalize() if words[0] != words[0].to_upper() else words.get_slice(" ", 0)
		row.add_child(key)
		var what := Label.new()
		what.theme_type_variation = "SmallLabel"
		what.text = words.substr(words.get_slice(" ", 0).length() + 1).capitalize().to_lower()
		what.text = what.text.left(1).to_upper() + what.text.substr(1)
		row.add_child(what)
		_help.add_child(row)
	if tag != "":
		var small := Label.new()
		small.theme_type_variation = "SmallLabel"
		small.text = tag
		small.modulate.a = 0.6
		_help.add_child(small)
	_let_clicks_through(_help)
	_help.modulate.a = 1.0
	var t := _tween("help")
	t.tween_interval(HELP_SECONDS)
	t.tween_property(_help, "modulate:a", 0.4, 1.5)


func _let_clicks_through(c: Control) -> void:
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in c.get_children():
		if child is Control:
			_let_clicks_through(child)
