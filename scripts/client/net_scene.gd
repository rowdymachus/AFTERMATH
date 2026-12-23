class_name NetScene
extends Node3D
## The playable scene of the NETWORKED client (--client --play-local). DEV, loopback.
## Input -> messages; server answers -> what is shown. It holds no authority:
##   - movement: direction + duration inputs only (ClientMotion); the shown position is the
##     server's plus a short prediction, and server corrections always win
##   - E sends the two approved intents (take_tool, harvest) with a server-issued request
##     id; the pack shown is what the server reported, never counted up by itself first
##   - no save, no world files, no fallback to standalone rules
## Flat ground, no jump, no building or crafting here (not approved over the network).
## Controls: WASD move, mouse look (click to capture, Esc to release), E use.

signal send(msg: Dictionary)
signal inventory_changed(inv: Array)
signal message(text: String)
signal hint_changed(text: String)

const LAYER := 1
const REACH := 6.0
const EYE := 1.6
const MOUSE_SENS := 0.0025

var motion := ClientMotion.new()
var online := false
var axe := 0
var wood := 0
var nodes := {}
var last_result := ""
## Test driver only: replaces the keyboard vector (x right, y back), same path after that.
var scripted_input: Variant = null
var _epoch := 0
var _seq := 0
var _in_flight := {}            ## seq -> intent kind
var _player := Node3D.new()
var _camera := Camera3D.new()
var _hud := Hud.new()
var _hint := ""


func _ready() -> void:
	Greybox.environment(self)
	Greybox.ground(self, LAYER)
	for f in Greybox.FIXTURES:
		Greybox.fixture(self, f, LAYER)
	_player.rotation.y = PI          # spawn looking at the tree, sawhorse and rack
	add_child(_player)
	_camera.position.y = EYE
	_player.add_child(_camera)
	add_child(_hud)
	_hud.set_help("WASD move · mouse look · E use · Esc release mouse   [DEV: local server]")
	_hud.bind(self, self)


# ---------------------------------------------------------------- from the server

func on_welcome(m: Dictionary) -> void:
	var you: Dictionary = m["you"] if typeof(m.get("you")) == TYPE_DICTIONARY else {}
	_epoch = int(m.get("epoch", 0))
	_seq = 0
	_in_flight.clear()
	axe = int(you.get("axe", 0))
	wood = int(you.get("wood", 0))
	nodes = you.get("nodes", {})
	motion.reset(_vec(you.get("pos"), HeartlandLayout.SPAWN))
	_player.position = motion.predicted()   # at once: looking around must start from here
	online = true
	_show_pack()
	message.emit("connected")


func on_lost() -> void:
	online = false
	_in_flight.clear()
	motion.reset(motion.server_pos)      # drop unanswered inputs; show the last server position
	message.emit("connection lost, reconnecting...")


func on_message(m: Dictionary) -> void:
	match m["type"]:
		"correct":
			motion.correct(m.get("n"), m.get("ok") == true, str(m.get("reason", "")), _vec(m.get("pos"), null))
		"result":
			_on_result(m)
		"world":                      # another player changed something we share
			if typeof(m.get("nodes")) == TYPE_DICTIONARY:
				for id in m["nodes"]:
					if nodes.has(id) and typeof(m["nodes"][id]) in [TYPE_INT, TYPE_FLOAT]:
						nodes[id] = int(m["nodes"][id])


func _on_result(m: Dictionary) -> void:
	var seq := int(m.get("seq", 0))
	if not _in_flight.has(seq):
		return
	var it: Dictionary = _in_flight[seq]
	_in_flight.erase(seq)
	var ok: bool = m.get("ok") == true
	last_result = "%s:%s" % [it["kind"], "ok" if ok else str(m.get("reason"))]
	if ok:
		match it["kind"]:
			"take_tool": axe = 1
			"harvest":
				wood += int(m.get("quantity", 0))
				if m.has("remaining"):
					nodes[it["node_id"]] = int(m["remaining"])
		_show_pack()
	message.emit("%s: %s" % [it["kind"], "ok" if ok else str(m.get("reason"))])


static func _vec(v: Variant, fallback: Variant) -> Variant:
	if typeof(v) != TYPE_ARRAY or v.size() != 3:
		return fallback
	for c in v:
		if not typeof(c) in [TYPE_INT, TYPE_FLOAT] or not is_finite(c):
			return fallback
	return Vector3(v[0], v[1], v[2])


func _show_pack() -> void:
	var inv := []
	if axe > 0: inv.append({"item_id": "axe_basic", "quantity": axe})
	if wood > 0: inv.append({"item_id": "wood", "quantity": wood})
	inventory_changed.emit(inv)


# ---------------------------------------------------------------- input -> messages

func _process(delta: float) -> void:
	if online:
		var input := _read_input()
		var d := _player.global_transform.basis * Vector3(input.x, 0, input.y)
		for msg in motion.tick(Vector2(d.x, d.z).limit_length(1.0), delta):
			send.emit(msg)
	_player.position = motion.predicted()
	_update_hint()


func _read_input() -> Vector2:
	if scripted_input != null:
		return scripted_input
	if DisplayServer.get_name() == "headless":
		return Vector2.ZERO
	var v := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	if Input.is_key_pressed(KEY_A): v.x -= 1
	if Input.is_key_pressed(KEY_D): v.x += 1
	if Input.is_key_pressed(KEY_W): v.y -= 1
	if Input.is_key_pressed(KEY_S): v.y += 1
	return v.limit_length(1.0)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_player.rotate_y(-event.screen_relative.x * MOUSE_SENS)   # not scaled by window size
		_camera.rotation.x = clampf(_camera.rotation.x - event.screen_relative.y * MOUSE_SENS, -1.4, 1.4)
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_ESCAPE: Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			KEY_E: use()


func look_at_point(p: Vector3) -> void:
	var to := p - _player.position
	_player.rotation.y = atan2(-to.x, -to.z)
	_camera.rotation.x = atan2(p.y - EYE, Vector2(to.x, to.z).length())


func _aim() -> Object:
	var from := _camera.global_position
	var q := PhysicsRayQueryParameters3D.create(from, from - _camera.global_transform.basis.z * REACH, LAYER)
	return get_world_3d().direct_space_state.intersect_ray(q).get("collider")


## Asks the server to use what the camera looks at. The server judges range and rules.
func use() -> void:
	if not online:
		message.emit("use: not connected")
		return
	if not _in_flight.is_empty():
		return                       # one request at a time
	var c := _aim()
	var intent := {}
	if c != null and c.has_meta("node_id"):
		intent = {"kind": "harvest", "node_id": c.get_meta("node_id")}
	elif c != null and c.has_meta("giver_id"):
		intent = {"kind": "take_tool", "giver_id": c.get_meta("giver_id")}
	else:
		last_result = "use:NothingThere"
		message.emit("use: NothingThere")
		return
	_seq += 1
	intent["rid"] = "%d:%d" % [_epoch, _seq]
	_in_flight[_seq] = intent
	send.emit({"type": "intent", "seq": _seq, "intent": intent})


func _update_hint() -> void:
	var text := ""
	if not online:
		text = "Reconnecting..."
	elif motion.stalled():
		text = "Waiting for the server..."
	else:
		var c := _aim()
		if c != null and c.has_meta("node_id"):
			var left := int(nodes.get(c.get_meta("node_id"), 0))
			text = "E: Chop tree (%d left)" % left if left > 0 else "Stump — grows back in time"
		elif c != null and c.has_meta("giver_id"):
			text = "E: Take an axe" if axe == 0 else "Tool rack"
	if text != _hint:
		_hint = text
		hint_changed.emit(text)


func status_line() -> String:
	var s := motion.server_pos
	return "server=%.2f,%.2f shown=%.2f,%.2f pending=%d corrections=%d refused=%s snap=%.3f axe=%d wood=%d last=%s online=%s hud=[%s]" % [
		s.x, s.z, _player.position.x, _player.position.z, motion.pending.size(), motion.corrections,
		JSON.stringify(motion.refusals), motion.max_snap, axe, wood, last_result, online, _hud.inventory_text()]
