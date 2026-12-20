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
