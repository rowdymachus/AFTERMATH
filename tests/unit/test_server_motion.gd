extends UnitTest
## Server-authoritative movement (ServerMotion): inputs in, server-owned position out.

const SPAWN := Vector3(0, 0, -2)


func test_v01_walks_at_most_walk_speed_in_server_time() -> bool:
	var st := ServerMotion.new_state(SPAWN, 10.0)
	var t := 10.0
	var n := 0
	for i in 20:                   # 20 inputs of 100 ms, 100 ms apart = 2 s
		t += 0.1
		n += 1
		check(ServerMotion.step(st, n, Vector2(1, 0), 100, t)["ok"])
	var x: float = st["pos"].x
	check(absf(x - ServerMotion.WALK_SPEED * 2.0) < 0.05, "2 s at walk speed = 10 m, got %.3f" % x)
	check_eq(st["pos"].y, 0.0, "flat ground:")
	return true


func test_v02_spamming_inputs_or_long_ms_buys_no_distance() -> bool:
	var st := ServerMotion.new_state(SPAWN, 10.0)
	var start: Vector3 = st["pos"]
	# 1000 inputs claiming 200 ms each, all at the SAME server instant 0.05 s later
	var moved_ok := 0
	for n in range(1, 1001):
		if ServerMotion.step(st, n, Vector2(0, 1), 200, 10.05)["ok"]:
			moved_ok += 1
	var dist: float = start.distance_to(st["pos"])
	check(dist <= ServerMotion.WALK_SPEED * 0.05 + 0.001, "0.05 s of server time -> <= 0.25 m, got %.3f" % dist)
	check(moved_ok <= 1, "only the first input had credit; got %d" % moved_ok)
	# the banked credit is capped: a long pause then a burst cannot jump far
	var st2 := ServerMotion.new_state(SPAWN, 0.0)
	for n in range(1, 50):
		ServerMotion.step(st2, n, Vector2(0, 1), 200, 100.0)
	var d2: float = SPAWN.distance_to(st2["pos"])
	check(d2 <= ServerMotion.WALK_SPEED * ServerMotion.MAX_CREDIT + 0.001, "100 s pause banks at most %.2f s: moved %.3f" % [ServerMotion.MAX_CREDIT, d2])
	return true


func test_v03_stale_replayed_and_bad_inputs_move_nothing() -> bool:
	var st := ServerMotion.new_state(SPAWN, 10.0)
	check(ServerMotion.step(st, 5, Vector2(1, 0), 100, 10.1)["ok"])
	var p: Vector3 = st["pos"]
	for n in [5, 4, 1]:
		var r := ServerMotion.step(st, n, Vector2(1, 0), 100, 11.0)
		check(not r["ok"] and r["reason"] == "StaleMove", "n=%d: %s" % [n, str(r)])
	for bad in [[Vector2(2, 0), 100], [Vector2(INF, 0), 100], [Vector2(NAN, 0), 100], [Vector2(1, 0), 0], [Vector2(1, 0), 5000]]:
		var r2 := ServerMotion.step(st, 9, bad[0], bad[1], 12.0)
		check(not r2["ok"] and r2["reason"] == "BadMove", "%s -> %s" % [str(bad), str(r2)])
	check_eq(st["pos"], p, "nothing moved:")
	return true


func test_v04_cannot_enter_fixtures_or_leave_the_world() -> bool:
	var tree := Vector2(HeartlandLayout.TREE_POS.x, HeartlandLayout.TREE_POS.z)
	var st := ServerMotion.new_state(Vector3(3, 0, 0), 0.0)
	var t := 0.0
	for n in range(1, 40):           # walk straight into the oak for ~4 s
		t += 0.1
		ServerMotion.step(st, n, Vector2(1, 0), 100, t)
	var d := Vector2(st["pos"].x, st["pos"].z).distance_to(tree)
	check(d >= 0.6 + ServerMotion.PLAYER_RADIUS - 0.001, "stopped at the trunk, distance %.3f" % d)
	check(d <= 1.05, "and right next to it (in harvest range)")
	var far := ServerMotion.new_state(Vector3(29, 0, 0), 0.0)
	t = 0.0
	for n in range(1, 30):
		t += 0.1
		ServerMotion.step(far, n, Vector2(1, 0), 100, t)
	check(far["pos"].x <= ServerMotion.BOUND + 0.0001, "world bound holds: %.3f" % far["pos"].x)
	return true


func test_v05_reconnect_keeps_position_resets_numbering_and_credit() -> bool:
	var st := ServerMotion.new_state(SPAWN, 0.0)
	ServerMotion.step(st, 10, Vector2(1, 0), 100, 0.1)
	var p: Vector3 = st["pos"]
	ServerMotion.reconnect(st, 50.0)
	check_eq(st["pos"], p, "position kept:")
	var r := ServerMotion.step(st, 1, Vector2(1, 0), 100, 50.0)
	check(not r["ok"] and r["reason"] == "TooFast", "no banked credit right after a reconnect: %s" % str(r))
	check(ServerMotion.step(st, 2, Vector2(1, 0), 100, 50.1)["ok"], "n starts again at 1 on a new connection")
	return true


func _walk(st: Dictionary, dir: Vector2, inputs: int, ms: int, t0: float) -> float:
	var t := t0
	for i in inputs:
		t += ms / 1000.0
		ServerMotion.step(st, int(st["last_n"]) + 1, dir, ms, t)
	return t


func test_v06_max_length_steps_never_tunnel_through_any_collider() -> bool:
	for c in ServerMotion.colliders():
		check(ServerMotion.MAX_SUBSTEP < c[1] + ServerMotion.PLAYER_RADIUS, "sub-step must be shorter than every collider's blocking radius")
	# every collider, approached from 16 directions, starting exactly on its rim, with the
	# largest legal step (200 ms = 1 m): the player must never end up on the far side
	for c in ServerMotion.colliders():
		var centre: Vector2 = c[0]
		var rim: float = c[1] + ServerMotion.PLAYER_RADIUS
		for k in 16:
			var a := TAU * k / 16.0
			var away := Vector2(cos(a), sin(a))
			var start := centre + away * (rim + 0.0001)
			var st := ServerMotion.new_state(Vector3(start.x, 0, start.y), 0.0)
			_walk(st, -away, 10, 200, 0.0)              # push straight through, 2 s
			var p := Vector2(st["pos"].x, st["pos"].z)
			check((p - centre).dot(away) > 0.0, "collider %s dir %d: crossed to the far side, at %s" % [str(centre), k, str(p)])
			check(p.distance_to(centre) >= rim - 0.001, "collider %s dir %d: inside, %.3f" % [str(centre), k, p.distance_to(centre)])
	return true


func test_v07_zero_diagonal_and_clock_edges() -> bool:
	var st := ServerMotion.new_state(Vector3(0, 0, -2), 0.0)
	var r := ServerMotion.step(st, 1, Vector2.ZERO, 100, 0.2)
	check(r["ok"] and r["moved"] == 0.0, "zero input: accepted, no motion: %s" % str(r))
	# a diagonal at full length moves no faster than straight
	var d := ServerMotion.new_state(Vector3(-20, 0, -20), 0.0)
	_walk(d, Vector2(1, 1).normalized(), 10, 100, 0.0)
	var dist := Vector3(-20, 0, -20).distance_to(d["pos"])
	check(absf(dist - 5.0) < 0.05, "1 s diagonal = 5 m, got %.3f" % dist)
	# the server clock going backwards (hitch/anomaly) gives no credit
	var b := ServerMotion.new_state(Vector3(-20, 0, 0), 100.0)
	var rb := ServerMotion.step(b, 1, Vector2(1, 0), 200, 50.0)
	check(not rb["ok"] and rb["reason"] == "TooFast", "clock went back: no credit: %s" % str(rb))
	# client ms never mints time: 200 ms claimed, 10 ms elapsed -> 0.05 m
	var m := ServerMotion.new_state(Vector3(-20, 0, 0), 0.0)
	ServerMotion.step(m, 1, Vector2(1, 0), 200, 0.01)
	check(absf(m["pos"].x + 20.0 - 0.05) < 0.001, "only server time counts: moved %.4f" % (m["pos"].x + 20.0))
	# a server hitch (10 s stall) banks at most MAX_CREDIT
	var h := ServerMotion.new_state(Vector3(-20, 0, 0), 0.0)
	for n in range(1, 20):
		ServerMotion.step(h, n, Vector2(1, 0), 200, 10.0)
	check(h["pos"].x + 20.0 <= ServerMotion.WALK_SPEED * ServerMotion.MAX_CREDIT + 0.001, "hitch: %.3f" % (h["pos"].x + 20.0))
	# out-of-range inputs are refused even if the protocol were bypassed
	for bad in [[Vector2(1, 0), -5], [Vector2(1, 0), 2147483647], [Vector2(-1.5, 0), 100]]:
		var rr := ServerMotion.step(h, 99, bad[0], bad[1], 11.0)
		check(not rr["ok"] and rr["reason"] == "BadMove", str(bad))
		h["last_n"] = 98
	return true


func test_v08_boundary_contact_on_every_side() -> bool:
	var B := ServerMotion.BOUND
	for dir in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1), Vector2(1, 1).normalized()]:
		var st := ServerMotion.new_state(Vector3(dir.x * (B - 0.5), 0, dir.y * (B - 0.5)), 0.0)
		_walk(st, dir, 20, 200, 0.0)
		check(absf(st["pos"].x) <= B + 0.0001 and absf(st["pos"].z) <= B + 0.0001, "bound %s: %s" % [str(dir), str(st["pos"])])
	return true
