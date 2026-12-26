extends CanvasLayer
## Full screen shown before the game can start: starting, "last session is still saving",
## or a problem. It only shows text; the launcher decides what happens.
## Behind the words: the camp at dusk, a picture made from the game's own models. The fire
## burns low when there is a problem.

const TIPS := [
	"The axe hangs on the tool rack.",
	"Cut trees grow back in time.",
	"Press K to turn the camera kick on or off.",
]
const TIP_SECONDS := 6.0

@onready var _root: Control = $Root
@onready var _picture: TextureRect = $Picture
@onready var _heading: Label = $Root/Column/Heading
@onready var _detail: Label = $Root/Column/Detail
@onready var _mark: Control = $Root/Column/Mark
@onready var _tip: Label = $Root/Tip

var _fade: Tween = null
var _tip_time := 0.0


func _ready() -> void:
	show_starting()
	_root.modulate.a = 0.0
	create_tween().tween_property(_root, "modulate:a", 1.0, 0.7)


func _process(delta: float) -> void:
	if not _root.visible or not _mark.visible:
		return
	_tip_time += delta
	var at := _tip_time / TIP_SECONDS
	_tip.text = TIPS[int(at) % TIPS.size()]
	_tip.modulate.a = clampf(minf(fmod(at, 1.0), 1.0 - fmod(at, 1.0)) * 10.0, 0.0, 1.0)

func show_starting() -> void:
	_show("Starting your world...", "", true)


func show_still_saving() -> void:
	_show("Your last session is still saving",
		"This takes a moment. The game starts by itself.", true)


func show_problem(text: String, heading := "The game could not start") -> void:
	_show(heading, text, false)


func hide_screen() -> void:
	_root.visible = false
	if _picture.visible and _fade == null:
		_fade = create_tween()       # the words go at once, the picture melts into the game
		_fade.tween_property(_picture, "modulate:a", 0.0, 0.7)
		_fade.tween_callback(_picture.hide)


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
	if _fade != null:
		_fade.kill()
		_fade = null
	_picture.modulate.a = 1.0
	_picture.visible = true
	_heading.text = heading
	_detail.text = detail
	_detail.visible = detail != ""
	_mark.visible = working
	_tip.visible = working
	_root.visible = true
	create_tween().tween_property(_picture.material, "shader_parameter/life", 1.0 if working else 0.12, 1.2)
