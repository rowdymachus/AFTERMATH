extends Node
## Start the networked DEV game from the Godot editor: open scenes/play_local.tscn and press
## F6. Same as `--client --play-local` on the command line, plus on-screen status text.

var _label := Label.new()


func _ready() -> void:
	if not StoreAuthority.claim("client"):
		print("[client] process role already '%s'" % StoreAuthority.role())
		get_tree().quit(4)
		return
	var layer := CanvasLayer.new()
	add_child(layer)
	_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_label.text = "Starting the local server..."
	layer.add_child(_label)
	var lp := LocalPlay.new()
	lp.name = "LocalPlay"
	lp.show_status = true
	lp.lock_wait = 45.0
	lp.status.connect(func(t: String) -> void: _label.text = t)
	add_child(lp)
