class_name Hud
extends CanvasLayer
## Read-only display: pack, what you can do right now, and the last result.
## Never changes state.

const REASONS: Dictionary = {
	"NotEnough": "not enough materials",
	"TooFar": "too far away",
	"Cooldown": "too soon, wait a moment",
	"Occupied": "a wall is already there",
	"NoGround": "no ground there",
	"TooSteep": "ground too steep",
	"Uneven": "ground too uneven",
	"PlayerInTheWay": "you are standing there",
	"TooCloseToFixture": "too close to the tree, sawhorse, rack or spawn",
	"Blocked": "something is in the way",
	"WouldEnclose": "that would wall you in",
	"TooMany": "too many walls",
	"InventoryFull": "pack is full",
	"NoTool": "you need an axe",
	"Depleted": "only a stump left",
	"AlreadyClaimed": "you already took your starter axe",
	"RecentViolation": "moved back, wait a moment",
	"Flagged": "wait a moment",
	"Grace": "getting ready...",
	"Stale": "wait a moment",
	"Gap": "wait a moment",
	"Suspicious": "wait a moment",
	"NothingThere": "nothing to use there",
	"UnknownStructure": "no wall there",
	"NotAvailable": "not possible yet",
	"WrongSession": "not joined",
	"ShuttingDown": "the server is stopping",
	"RateLimited": "too fast, slow down",
	"BadIntent": "invalid action",
	"BadRequestId": "that did not reach the game properly, try again",
	"RequestExpired": "that took too long, try again",
	"UnknownNode": "nothing to use there",
	"UnknownGiver": "nothing to use there",
	"Invariant": "that is not possible right now",
	"BadPosition": "invalid position",
	"BadRotation": "invalid rotation",
}

var _inv := Label.new()
var _hint := Label.new()
var _msg := Label.new()
var _help := Label.new()
var _help_text := "WASD move · mouse look · Space jump · E use · B build · click place · R rotate · X dismantle · F5 save"


static func reason_text(reason: String) -> String:
	return REASONS.get(reason, reason)


func _ready() -> void:
	for l in [_inv, _hint, _msg, _help]:
		add_child(l)
	_inv.position = Vector2(16, 16)
	_hint.position = Vector2(16, 48)
	_msg.position = Vector2(16, 80)
	_help.position = Vector2(16, 120)
	_help.modulate = Color(1, 1, 1, 0.6)
	_help.text = _help_text
	var cross := Label.new()
	cross.text = "+"
	cross.set_anchors_preset(Control.PRESET_CENTER)
	add_child(cross)


func set_help(t: String) -> void:
	_help_text = t
	_help.text = t


## Any source with these signals: WorldAdapter + PlayerController (standalone) or NetScene.
func bind(world: Node, player: Node = null) -> void:
	world.connect("inventory_changed", show_inventory)
	world.connect("message", show_message)
	if player != null:
		player.connect("hint_changed", func(t: String) -> void: _hint.text = t)


func show_message(t: String) -> void:
	# "place: TooFar" -> "place: too far away"
	var parts := t.split(": ", true, 1)
	_msg.text = t if parts.size() < 2 else "%s: %s" % [parts[0], reason_text(parts[1]) if parts[1] != "ok" else "done"]


func hint_text() -> String:
	return _hint.text


func message_text() -> String:
	return _msg.text


func show_inventory(inv: Array) -> void:
	_inv.text = pack_text(inv)


static func pack_text(inv: Array) -> String:
	var parts: Array[String] = []
	for s in inv:
		parts.append("%s x%d" % [s["item_id"], s["quantity"]])
	return "Pack: " + (", ".join(parts) if parts.size() > 0 else "empty")


func inventory_text() -> String:
	return _inv.text
