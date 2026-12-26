extends CanvasLayer
## Full screen shown before the game can start: starting, "last session is still saving",
## or a problem. It only shows text; the launcher decides what happens.

@onready var _root: Control = $Root
@onready var _heading: Label = $Root/Column/Heading
@onready var _detail: Label = $Root/Column/Detail
@onready var _mark: Control = $Root/Column/Mark


func _ready() -> void:
	show_starting()


func show_starting() -> void:
	_show("Starting your world...", "", true)


func show_still_saving() -> void:
	_show("Your last session is still saving",
		"The game starts by itself when it is done.", true)


func show_problem(text: String, heading := "The game could not start") -> void:
	_show(heading, text, false)


func hide_screen() -> void:
	_root.visible = false


## Plain words for the exit codes in LocalPlay.EXIT_MEANING (the console keeps the exact ones).
const STOPPED := {
	0: "The game server closed by itself.",
	2: "This world is still open in another game window. Close it, or wait a minute, and try again.",
	3: "The saved world could not be opened. Nothing was changed or deleted.",
	4: "The game server was started in the wrong way.",
	5: "The game server lost its hold on the saved world and stopped, to be safe.",
	6: "A request to stop this world is still lying beside it, or it cannot be stopped safely here.",
	7: "The game server stopped, but something was left undone. Your latest changes may not be saved.",
	8: "Other programs are using all the connections the game tried.",
}


## Takes LocalPlay's `status` texts as they are today ("" = playing, hide the screen).
## `played`: had the player already been in the world?
func set_status(text: String, played := false) -> void:
	if text == "":
		hide_screen()
	elif text.contains("still saving"):
		show_still_saving()
	elif text.begins_with("Sorry"):
		# "Sorry: server stopped (exit 7: stopped but incomplete); ..." -> plain words only
		var reason := text.trim_prefix("Sorry").trim_prefix(":").trim_prefix(",").strip_edges()
		var from := reason.find("(exit ")
		if from >= 0:
			var code := reason.substr(from + 6).to_int()
			reason = "%s (Code %d)" % [STOPPED.get(code, "The game server stopped unexpectedly."), code]
		show_problem(reason.left(1).to_upper() + reason.substr(1), "The game had to stop" if played else "The game could not start")
	else:
		_show(text, "", true)


func _show(heading: String, detail: String, working: bool) -> void:
	_heading.text = heading
	_detail.text = detail
	_mark.visible = working
	_root.visible = true
