class_name PlayScript
extends RefCounted
## TEST driver for NetScene (--test-drive "step;step;..."). It only presses the same
## buttons a player has: hold a direction, look, press E, close the window. It cannot set
## positions or items. Steps:
##   face:rack|oak|saw   hold:x,y,seconds (local: x right, y back)   use   wait:seconds
##   print:label   drop (lose the connection without a bye)   quit   close (window close)

var steps: Array = []
var _left := 0.0


func _init(text: String) -> void:
	for s in text.split(";", false):
		steps.append(s.strip_edges())


## Runs until a step needs time. Returns "", "drop", "quit" or "close" for the launcher.
func tick(scene: NetScene, delta: float) -> String:
	_left -= delta
	if _left > 0.0:
		return ""
	scene.scripted_input = Vector2.ZERO
	if steps.is_empty():
		return ""
	var parts: PackedStringArray = steps.pop_front().split(":", true, 1)
	var arg := parts[1] if parts.size() > 1 else ""
	match parts[0]:
		"face":
			var at: Dictionary = {"rack": HeartlandLayout.RACK_POS, "oak": HeartlandLayout.TREE_POS, "saw": HeartlandLayout.SAW_POS}
			scene.look_at_point(at[arg] + Vector3(0, 0.6, 0))
			_left = 0.1              # let the physics space see the new camera
		"hold":
			var v := arg.split(",")
			scene.scripted_input = Vector2(v[0].to_float(), v[1].to_float())
			_left = v[2].to_float()
		"use":
			scene.use()
			_left = 0.4
		"wait":
			_left = arg.to_float()
		"print":
			print("[drive] %s %s" % [arg, scene.status_line()])
		"drop", "quit", "close":
			return parts[0]
	return ""
