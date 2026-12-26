extends Control
## Listening room for the owner: open listen.tscn and press F6. Not part of the game.

@onready var _player: SoundPlayer = $SoundPlayer


func _ready() -> void:
	var box := VBoxContainer.new()
	box.position = Vector2(40, 30)
	box.add_theme_constant_override("separation", 8)
	add_child(box)
	_label(box, "AFTERMATH sounds. Press a button several times to hear it vary.")
	for sound in SoundPlayer.SOUNDS:
		var info: Dictionary = SoundPlayer.SOUNDS[sound]
		var b := Button.new()
		b.text = sound if not info["files"].is_empty() else sound + "  (not made yet)"
		b.disabled = info["files"].is_empty()
		b.custom_minimum_size.x = 320
		if sound in ["wind", "music"]:
			b.toggle_mode = true
			b.text = sound + "  (on / off)"
			b.toggled.connect(func(on: bool) -> void:
				if on: _player.start_loop(sound, 1.0)
				else: _player.stop_loop(sound, 1.0))
		else:
			b.pressed.connect(func() -> void: _player.play(sound))
		box.add_child(b)
	for group in SoundPlayer.GROUPS:
		_label(box, "Volume: " + group)
		var s := HSlider.new()
		s.max_value = 1.0
		s.step = 0.05
		s.value = 1.0
		s.value_changed.connect(func(v: float) -> void: _player.set_volume(group, v))
		box.add_child(s)


func _label(box: Control, text: String) -> void:
	var l := Label.new()
	l.text = text
	box.add_child(l)
