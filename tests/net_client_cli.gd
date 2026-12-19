extends SceneTree
## Real-process hostile/edge client for tests/net_handshake.sh (hello/welcome step).
## Runs in the "client" role (never opens a store). Usage, after "--":
##   <scenario> <port> [name]
## Scenarios:
##   ok          hello -> expect welcome
##   badversion  hello with v=2 -> expect refuse Version + disconnect
##   malformed   not-JSON, invalid UTF-8, no type, wrong shape, then hello -> still welcomed
##   oversized   a 3000-byte packet, then hello -> still welcomed
##   flood       25 bad packets carrying attacker text -> disconnected (TooManyBadMessages)
##   duphello    hello twice -> exactly one welcome, connection stays up
##   nohello     a move before hello -> refuse NoHello + disconnect
##   silent      connect, say nothing -> refuse HelloTimeout + disconnect (~5 s)
##   intent      hello, intent seq 1 twice -> two results NotAvailable (no gameplay)
##   move        hello, then a valid move sample -> refuse NotAvailable (no gameplay)
##   harvest / harvest_dup / harvest_spam / harvest_bad / harvest_deplete / watch
##               approved harvest intent cases (tests/net_harvest.sh); "watch" only says
##               hello and prints the welcome's "you" snapshot
##   reconnect   15 bad packets, leave; reconnect: 10 bad + hello -> welcomed (fresh guard)
##   hold        hello, then stay until the server disconnects (prints refusals)
## Prints one line: NETTEST <scenario> welcome=<n> refuse=<reasons> results=<reasons>
##   disconnected=<bool> and exits 0 (the shell harness judges the line).

var scenario := ""
var port := 0
var player := "tester"
var net: ClientNet
var t := 0.0
var step := 0
var welcomes := 0
var refusals: Array[String] = []
var results: Array[String] = []
var disconnected := false
var round := 1
var limit := 4.0
var you: Variant = {}
var next_seq := 1
var deplete_at := 0.0
var rids: Array = []
var deplete_count := 5
var lost_until := -1.0


func _initialize() -> void:
	StoreAuthority.claim("client")
	var a := OS.get_cmdline_user_args()
	scenario = a[0]
	port = a[1].to_int()
	if a.size() > 2:
		player = a[2]
	for k in range(3, a.size()):
		rids.append(a[k])
	limit = {"silent": 8.0, "hold": 30.0, "reconnect": 6.0, "harvest_deplete": 7.5, "harvest_three": 5.0}.get(scenario, 4.0)
	_connect()


func _connect() -> void:
	net = ClientNet.new()
	net.connect_to("127.0.0.1", port)


func _hello(v: int = 1) -> void:
	var key := "ab".repeat(16)
	if v == 1:
		net.send({"type": "hello", "name": player, "key": key})
	else:
		net.send_raw(JSON.stringify({"v": v, "type": "hello", "name": player, "key": key}).to_utf8_buffer())


func _rid() -> String:
	return Crypto.new().generate_random_bytes(16).hex_encode()


func _harvest(seq: int, node: Variant, rid: String = "") -> void:
	net.send({"type": "intent", "seq": seq, "intent": {"kind": "harvest", "node_id": node, "rid": rid if rid != "" else _rid()}})


func _bad(n: int) -> void:
	for i in n:
		net.send_raw(("ATTACKER_TEXT_%d {{{ not json" % i).to_utf8_buffer())


func _done() -> void:
	print("NETTEST %s welcome=%d refuse=%s results=%s disconnected=%s you=%s" % [scenario, welcomes,
		",".join(refusals), ",".join(results), disconnected, JSON.stringify(you)])
	net.close()
	quit(0)


func _process(delta: float) -> bool:
	t += delta
	if lost_until > 0.0:
		net.poll()                      # services ENet; every reply is DISCARDED unread
		if t >= lost_until:
			print("NETTEST lost_reply sent rid=%s and disconnected without reading any reply" % rids[0])
			net.close()
			quit(0)
			return true
		return false
	for ev in net.poll():
		match ev["kind"]:
			"connected":
				_on_connected()
			"message":
				var m: Dictionary = ev["msg"]
				match m["type"]:
					"welcome":
						welcomes += 1
						you = m.get("you", {})
					"refuse": refusals.append(str(m.get("reason")))
					"result": results.append((("ok%d" % int(m.get("remaining", -1))) + ("R" if m.get("replayed", false) else "")) if m.get("ok") else str(m.get("reason")))
			"disconnected":
				disconnected = true
	if scenario == "reconnect" and round == 1 and step == 1 and t > 1.0:
		net.close()
		round = 2
		step = 0
		_connect()
	if scenario == "harvest_three":
		deplete_count = 3
	if scenario in ["harvest_deplete", "harvest_three"] and step == 1 and next_seq <= deplete_count and t >= deplete_at:
		_harvest(next_seq, "oak_1")
		next_seq += 1
		deplete_at = t + 1.05     # just over the 0.9 s server cooldown
	if disconnected and scenario != "reconnect":
		_done()
		return true
	if t > limit:
		_done()
		return true
	return false


func _on_connected() -> void:
	step = 1
	match scenario:
		"ok", "hold":
			_hello()
		"badversion":
			_hello(2)
		"malformed":
			net.send_raw("not json{".to_utf8_buffer())
			net.send_raw(PackedByteArray([0xff, 0xfe, 0x00, 0x41]))
			net.send_raw(JSON.stringify({"v": 1}).to_utf8_buffer())
			net.send_raw(JSON.stringify({"v": 1, "type": "hello", "name": 5, "key": []}).to_utf8_buffer())
			net.send_raw(JSON.stringify([1, 2, 3]).to_utf8_buffer())
			_hello()
		"oversized":
			var big := JSON.stringify({"v": 1, "type": "hello", "name": "x", "key": "A".repeat(3000)})
			net.send_raw(big.to_utf8_buffer())
			_hello()
		"flood":
			_bad(25)
		"duphello":
			_hello()
			_hello()
		"nohello":
			net.send({"type": "move", "t": 0.0, "pos": [0, 0, 0], "on_floor": true})
		"silent":
			pass
		"intent":
			_hello()
			# craft is NOT an approved network intent -> NotAvailable (harvest is tested in net_harvest.sh)
			var it := {"type": "intent", "seq": 1, "intent": {"kind": "craft", "station_id": "saw_1", "recipe_id": "plank"}}
			net.send(it)
			net.send(it)
		"harvest", "watch_then_harvest":
			_hello()
			_harvest(1, "oak_1")
		"watch":
			_hello()
		"harvest_dup":
			_hello()
			_harvest(1, "oak_1")
			_harvest(1, "oak_1")
		"harvest_spam":
			_hello()
			for i in range(1, 31):
				_harvest(i, "oak_1")
		"harvest_bad":
			_hello()
			_harvest(1, "nope")
			_harvest(2, 5)
			net.send({"type": "intent", "seq": 3, "intent": {"kind": "craft", "station_id": "saw_1", "recipe_id": "plank"}})
			net.send({"type": "intent", "seq": 4, "intent": {"kind": "harvest"}})
			_harvest(5, "x".repeat(200))
		"harvest_deplete", "harvest_three":
			_hello()
		"lost_reply":
			# send, then vanish before the reply can be read: the server commits, the
			# client never learns the outcome
			_hello()
			_harvest(1, "oak_1", rids[0])
			lost_until = t + 0.6        # keep the link up so ENet delivers, but read nothing
		"retry":
			_hello()
			_harvest(1, "oak_1", rids[0])
		"race_last":
			_hello()
			_harvest(1, "oak_1", rids[0])
			_harvest(2, "oak_1", rids[1])
		"no_rid":
			_hello()
			net.send({"type": "intent", "seq": 1, "intent": {"kind": "harvest", "node_id": "oak_1"}})
		"move":
			_hello()
			net.send({"type": "move", "t": 0.1, "pos": [1.0, 0.0, -2.0], "on_floor": true})
		"reconnect":
			if round == 1:
				_bad(15)
			else:
				_bad(10)
				_hello()
