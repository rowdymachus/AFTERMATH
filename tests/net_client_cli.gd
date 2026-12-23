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
##   nohello     a move input before hello -> refuse NoHello + disconnect
##   silent      connect, say nothing -> refuse HelloTimeout + disconnect (~5 s)
##   intent      hello, intent seq 1 twice -> two results NotAvailable (no gameplay)
##   move        hello, then one valid move INPUT -> a "correct" with the server position
##   take_tool / take_twice / take_rid <rid>   starter-axe intents (tests/net_axe.sh)
##   loop        walk to the rack, take the axe, walk to the oak, harvest (inputs only)
##   speedhack   40 max-length move inputs in one frame -> distance capped by server time
##   teleport    a move carrying a position, an over-long dir, then one valid input
##   stale       move n=5, then n=5 and n=3 again -> StaleMove, nothing moves
##   walk <dx,dz> <seconds>   hold a direction, print the server position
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
var epoch := 0
var auto_n := 0
var retry_at := -1.0
var retry_rid := ""
var corrects: Array[String] = []
var server_pos := ""
var move_n := 0
var plan: Array = []          ## queued steps: [kind, arg, arg]
var walk_dir := Vector2.ZERO
var walk_until := -1.0
var next_move_at := 0.0
var wait_until := -1.0
var stale_pending := false


func _initialize() -> void:
	StoreAuthority.claim("client")
	var a := OS.get_cmdline_user_args()
	scenario = a[0]
	port = a[1].to_int()
	if a.size() > 2:
		player = a[2]
	for k in range(3, a.size()):
		rids.append(a[k])
	limit = {"silent": 8.0, "hold": 30.0, "reconnect": 6.0, "harvest_deplete": 7.5, "harvest_three": 5.0,
		"loop": 9.0, "take_twice": 5.0, "speedhack": 5.0}.get(scenario, 4.0)
	if OS.get_environment("NETTEST_LIMIT") != "":
		limit = OS.get_environment("NETTEST_LIMIT").to_float()
	_connect()


func _connect() -> void:
	net = ClientNet.new()
	net.connect_to("127.0.0.1", port)


func _hello(v: int = 1) -> void:
	var who := OS.get_environment("NETTEST_AS")               # act with another test player's key
	var key := ("nettest:" + (who if who != "" else player)).sha256_text().left(32)   # one identity per test name
	if v == 1:
		net.send({"type": "hello", "name": player, "key": key})
	else:
		net.send_raw(JSON.stringify({"v": v, "type": "hello", "name": player, "key": key}).to_utf8_buffer())


func _harvest(seq: int, node: Variant, rid: String = "") -> void:
	if rid == "":
		auto_n += 1
		rid = _rid(1000 + auto_n)
	net.send({"type": "intent", "seq": seq, "intent": {"kind": "harvest", "node_id": node, "rid": rid}})


func _take(seq: int, rid: String) -> void:
	net.send({"type": "intent", "seq": seq, "intent": {"kind": "take_tool", "giver_id": "rack_1", "rid": rid}})


func _move(dir: Vector2, ms: int, n: int = -1) -> void:
	if n < 0:
		move_n += 1
		n = move_n
	net.send({"type": "move", "n": n, "dir": [dir.x, dir.y], "ms": ms})


## Runs the queued plan: walks send one 100 ms input every 100 ms (inputs only).
func _run_plan() -> void:
	if walk_until > 0.0:
		if t >= walk_until:
			walk_until = -1.0
			wait_until = t + 0.3            # let the last corrections arrive
		elif t >= next_move_at:
			_move(walk_dir, 100)
			next_move_at = t + 0.1
		return
	if wait_until > 0.0:
		if t < wait_until:
			return
		wait_until = -1.0
	if plan.is_empty():
		return
	var st: Array = plan.pop_front()
	match st[0]:
		"walk":
			walk_dir = st[1]
			walk_until = t + float(st[2])
			next_move_at = t
		"wait":
			wait_until = t + float(st[1])
		"take":
			next_seq += 1
			_take(next_seq, _rid(next_seq))
			wait_until = t + 0.4
		"harvest":
			next_seq += 1
			_harvest(next_seq, "oak_1", _rid(next_seq))
			wait_until = t + 0.4
		"print":
			print("NETTEST at %s pos=%s" % [st[1], server_pos])


func _bad(n: int) -> void:
	for i in n:
		net.send_raw(("ATTACKER_TEXT_%d {{{ not json" % i).to_utf8_buffer())


func _done() -> void:
	print("NETTEST %s welcome=%d refuse=%s results=%s disconnected=%s you=%s epoch=%d corrects=%s pos=%s" % [scenario, welcomes,
		",".join(refusals), ",".join(results), disconnected, JSON.stringify(you), epoch, ",".join(corrects), server_pos])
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
						epoch = int(m.get("epoch", 0))
						_on_welcome()
					"refuse": refusals.append(str(m.get("reason")))
					"correct":
						corrects.append("ok" if m.get("ok") else str(m.get("reason")))
						var pp: Array = m.get("pos", [0, 0, 0])
						server_pos = "%.2f,%.2f" % [float(pp[0]), float(pp[2])]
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
	if scenario == "speedhack" and welcomes > 0 and deplete_at > 0.0 and t >= deplete_at:
		deplete_at = -1.0
		for i in 40:
			_move(Vector2(1, 0), 200)
	if scenario == "stale" and welcomes > 0 and plan.is_empty() and wait_until < 0.0 and move_n == 0:
		_move(Vector2(1, 0), 100, 5)
		move_n = 5
		retry_at = -1.0
		wait_until = t + 0.2
		plan = [["wait", 0.0]]
		stale_pending = true
	if stale_pending and plan.is_empty() and wait_until < 0.0:
		stale_pending = false
		_move(Vector2(1, 0), 100, 5)
		_move(Vector2(1, 0), 100, 3)
	if welcomes > 0:
		_run_plan()
	if retry_at > 0.0 and t >= retry_at:
		retry_at = -1.0
		_harvest(3, "oak_1", retry_rid)
	if scenario in ["harvest_deplete", "harvest_three"] and welcomes > 0 and next_seq <= deplete_count and t >= deplete_at:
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
			_move(Vector2(1, 0), 100)
		"silent":
			pass
		"intent":
			_hello()
			# craft is NOT an approved network intent -> NotAvailable (harvest is tested in net_harvest.sh)
			var it := {"type": "intent", "seq": 1, "intent": {"kind": "craft", "station_id": "saw_1", "recipe_id": "plank"}}
			net.send(it)
			net.send(it)
		"harvest", "watch_then_harvest", "watch", "harvest_dup", "harvest_spam", "harvest_bad", \
				"harvest_deplete", "harvest_three", "lost_reply", "retry", "race_last", "no_rid", "refused_retry", \
				"take_tool", "take_twice", "take_rid", "harvest_then_same", "move", "loop", "speedhack", \
				"teleport", "stale", "walk":
			_hello()                  # the actions start when the welcome (with the epoch) arrives
		"reconnect":
			if round == 1:
				_bad(15)
			else:
				_bad(10)
				_hello()


func _rid(n: int) -> String:
	return "%d:%d" % [epoch, n]


## Turn an argument into a request id: "E:N" is used as is, "N" uses this welcome's epoch.
func _arg_rid(i: int) -> String:
	return rids[i] if ":" in rids[i] else _rid(int(rids[i]))


func _on_welcome() -> void:
	match scenario:
		"move":
			plan = [["wait", 0.2], ["walk", Vector2(1, 0), 0.1]]
		"take_tool":
			_take(1, _rid(1))
		"take_rid":
			_take(1, _arg_rid(0))
		"take_twice":
			_take(1, _rid(1))
			next_seq = 1
			plan = [["wait", 1.3], ["take"]]
		"loop":
			# spawn (0,-2) -> the rack at (-6,0): blocked by its collider, in reach
			var to_rack := Vector2(-6, 2).normalized()
			next_seq = 0
			plan = [["wait", 0.15], ["walk", to_rack, 1.5], ["print", "rack"], ["take"],
				["walk", Vector2(1, 0.03).normalized(), 2.6], ["print", "tree"], ["harvest"]]
		"speedhack":
			plan = [["wait", 0.5]]
			retry_at = -1.0
			lost_until = -1.0
			deplete_at = t + 0.5      # reuse as a timer below
		"teleport":
			net.send_raw(JSON.stringify({"v": 1, "type": "move", "n": 1, "dir": [0, 0], "ms": 10, "pos": [6, 0, 0]}).to_utf8_buffer())
			net.send_raw(JSON.stringify({"v": 1, "type": "move", "n": 2, "dir": [50, 0], "ms": 200}).to_utf8_buffer())
			move_n = 2
			plan = [["wait", 0.3], ["walk", Vector2(1, 0), 0.1]]
		"stale":
			plan = [["wait", 0.3]]
			move_n = 0
		"walk":
			var d: PackedStringArray = rids[0].split(",")
			plan = [["wait", 0.2], ["walk", Vector2(d[0].to_float(), d[1].to_float()), rids[1].to_float()]]
		"harvest", "watch_then_harvest":
			_harvest(1, "oak_1")
		"harvest_dup":
			_harvest(1, "oak_1", _rid(1))
			_harvest(1, "oak_1", _rid(1))
		"harvest_spam":
			for i in range(1, 31):
				_harvest(i, "oak_1")
		"harvest_bad":
			_harvest(1, "nope")
			_harvest(2, 5)
			net.send({"type": "intent", "seq": 3, "intent": {"kind": "craft", "station_id": "saw_1", "recipe_id": "plank"}})
			net.send({"type": "intent", "seq": 4, "intent": {"kind": "harvest", "node_id": "oak_1"}})   # no rid
			_harvest(5, "x".repeat(200))
		"lost_reply":
			# the server commits; this client never reads the result
			var r := _arg_rid(0)
			print("NETTEST lost_reply rid=%s" % r)
			_harvest(1, "oak_1", r)
			lost_until = t + 0.6
		"retry":
			_harvest(1, "oak_1", _arg_rid(0))
		"race_last":
			_harvest(1, "oak_1", _arg_rid(0))
			_harvest(2, "oak_1", _arg_rid(1))
		"no_rid":
			net.send({"type": "intent", "seq": 1, "intent": {"kind": "harvest", "node_id": "oak_1"}})
		"harvest_then_same":
			# n=1 succeeds; n=2 is sent at once (Cooldown, not recorded) and resent with
			# the SAME id after the cooldown (re-evaluated -> ok)
			_harvest(1, "oak_1", _rid(1))
			_harvest(2, "oak_1", _rid(2))
			retry_rid = _rid(2)
			retry_at = t + 1.2
