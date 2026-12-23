extends SceneTree
## A headless BOT player for tests/net_multi.py (G3.1): a seeded mix of honest play and
## abuse over the normal protocol. It prints one JSON line per observation; the harness
## checks them together with the server log and the saved files. It judges nothing itself.
## Usage: godot --headless -s res://tests/net_bot_cli.gd -- <port> <name> <seed> <seconds>

const STEP := 0.05

var net: ClientNet
var rng := RandomNumberGenerator.new()
var port := 0
var bot := ""
var left := 0.0
var owner := false
var online := false
var epoch := 0
var seq := 0
var n := 0
var pos := Vector2.ZERO
var stay := 0.0
var retry := 0.0
var wait := 0.0
var acc := 0.0
var has_axe := false
var greedy := 0            ## tries for a second axe right after getting one
var pending := {}          ## seq -> [kind, rid]
var old_rids: Array = []   ## rids this bot used before (retries, also across reconnects)


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	port = a[0].to_int()
	bot = a[1]
	rng.seed = a[2].to_int()
	left = a[3].to_float()


func say(d: Dictionary) -> void:
	d["bot"] = bot
	d["ms"] = int(Time.get_unix_time_from_system() * 1000.0)
	print("BOT ", JSON.stringify(d))


func _process(delta: float) -> bool:
	left -= delta
	if left <= 0.0:
		if net != null:
			net.send({"type": "bye"})
			net.flush()
			net.close()
		return true
	if net == null:
		retry -= delta
		if retry <= 0.0:
			net = ClientNet.new()
			net.connect_to("127.0.0.1", port)
			retry = 6.0
		return false
	if not online:
		retry -= delta
		if retry <= 0.0:
			_drop(0.2)
			return false
	for ev in net.poll():
		match ev["kind"]:
			"connected":
				net.send({"type": "hello", "name": bot, "key": Crypto.new().generate_random_bytes(16).hex_encode()})
			"disconnected":
				_drop(rng.randf_range(0.1, 0.8))
				return false
			"bad":
				say({"t": "bad", "reason": ev["reason"]})
			"message":
				_on_message(ev["msg"])
	if online:
		stay -= delta
		acc += delta
		if acc >= STEP:
			acc = 0.0
			_act()
		if stay <= 0.0 and net != null:
			if rng.randf() < 0.5:       # polite, else the connection just vanishes
				net.send({"type": "bye"})
				net.flush()
			_drop(rng.randf_range(0.1, 1.0))
	return false


func _drop(again: float) -> void:
	if net != null:
		net.close()
	net = null
	online = false
	owner = false
	pending.clear()
	retry = again


func _on_message(m: Dictionary) -> void:
	match m["type"]:
		"welcome":
			var you: Dictionary = m["you"] if typeof(m.get("you")) == TYPE_DICTIONARY else {}
			online = true
			owner = not you.is_empty()
			epoch = int(m.get("epoch", 0))
			seq = 0
			n = 0
			wait = 0.0
			stay = rng.randf_range(1.0, 5.0) if owner else rng.randf_range(0.3, 2.0)
			if owner:
				has_axe = int(you["axe"]) > 0
				pos = Vector2(you["pos"][0], you["pos"][2])
				say({"t": "welcome", "epoch": epoch, "wood": int(you["wood"]), "axe": int(you["axe"]), "left": int(you["nodes"]["oak_1"])})
			else:
				say({"t": "guest", "epoch": epoch})
		"correct":
			pos = Vector2(m["pos"][0], m["pos"][2])
			if not owner and m.get("ok") == true:
				say({"t": "guest_moved"})
		"result":
			var s := int(m.get("seq", 0))
			var p: Array = pending.get(s, ["?", "?"])
			if m.get("ok") == true and p[0] == "take_tool":
				has_axe = true
				greedy = 2
			say({"t": "result", "owner": owner, "kind": p[0], "rid": p[1], "ok": m.get("ok") == true, "reason": str(m.get("reason", "")),
				"replayed": m.get("replayed") == true, "remaining": m.get("remaining"), "quantity": m.get("quantity")})
		"refuse":
			say({"t": "refuse", "reason": str(m.get("reason"))})


func _intent(kind: String, rid: Variant) -> void:
	seq += 1
	pending[seq] = [kind, rid]
	var it := {"kind": kind, "rid": rid}
	if kind == "harvest": it["node_id"] = "oak_1"
	elif kind == "take_tool": it["giver_id"] = "rack_1"
	net.send({"type": "intent", "seq": seq, "intent": it})


func _act() -> void:
	wait -= STEP
	if not owner:
		if wait <= 0.0:                 # a guest tries everything the owner may do
			wait = 0.25
			_intent(["harvest", "take_tool"][rng.randi() % 2], "%d:%d" % [rng.randi_range(1, 60), rng.randi_range(1, 5)])
			n += 1
			net.send({"type": "move", "n": n, "dir": [1, 0], "ms": 100})
		return
	var rack := Vector2(HeartlandLayout.RACK_POS.x, HeartlandLayout.RACK_POS.z)
	var oak := Vector2(HeartlandLayout.TREE_POS.x, HeartlandLayout.TREE_POS.z)
	var goal := oak if has_axe else rack
	if greedy == 0 and pos.distance_to(goal) > 1.7:
		n += 1
		var d := (goal - pos).normalized()
		net.send({"type": "move", "n": n, "dir": [d.x, d.y], "ms": 50})
	if wait > 0.0:
		return
	wait = rng.randf_range(0.15, 0.6)
	if greedy > 0:
		greedy -= 1
		_intent("take_tool", "%d:%d" % [epoch, seq + 1])
		return
	var kind := "harvest" if has_axe else "take_tool"
	var roll := rng.randf()
	if roll < 0.55 or old_rids.is_empty():
		var rid := "%d:%d" % [epoch, seq + 1]
		_intent(kind, rid)
		old_rids.append([kind, rid])
		if rng.randf() < 0.3:           # the same request id again at once (a retry)
			_intent(kind, rid)
	elif roll < 0.75:                       # an old id, maybe from an earlier connection
		var o: Array = old_rids[rng.randi() % old_rids.size()]
		_intent(o[0], o[1])
	elif roll < 0.85:                       # an epoch nobody was given
		_intent(kind, "%d:1" % (epoch + rng.randi_range(1, 50)))
	elif roll < 0.95:                       # not allowed over the network at all
		seq += 1
		var bad: String = ["craft", "place", "dismantle", "drop", "give", "sell"][rng.randi() % 6]
		pending[seq] = [bad, ""]
		net.send({"type": "intent", "seq": seq, "intent": {"kind": bad, "rid": "%d:%d" % [epoch, seq]}})
	else:                                   # ask, then vanish before the answer
		_intent(kind, "%d:%d" % [epoch, seq + 1])
		old_rids.append([kind, "%d:%d" % [epoch, seq]])
		net.flush()
		_drop(rng.randf_range(0.05, 0.4))
