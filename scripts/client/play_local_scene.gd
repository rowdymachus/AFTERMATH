extends Node
## Start the networked DEV game from the Godot editor: open scenes/play_local.tscn and press
## F6. Same as `--client --play-local` on the command line, plus the waiting screen, which
## shows what the launcher (LocalPlay.status) says until the game runs or has to stop.

## Off = the camera never moves by itself on a chop (motion sickness). K switches it in the game.
@export var camera_kick := true


func _ready() -> void:
	if not StoreAuthority.claim("client"):
		print("[client] process role already '%s'" % StoreAuthority.role())
		get_tree().quit(4)
		return
	var lp := LocalPlay.new()
	lp.name = "LocalPlay"
	lp.show_status = true
	lp.lock_wait = 45.0
	lp.camera_kick = camera_kick
	if DisplayServer.get_name() != "headless":
		var screen: Node = load("res://assets/ui/waiting_screen.tscn").instantiate()
		add_child(screen)
		lp.status.connect(func(t: String) -> void: screen.set_status(t, lp.was_playing()))
	add_child(lp)