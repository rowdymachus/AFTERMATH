extends UnitTest
## Client prediction (ClientMotion) against the real server rule (ServerMotion).

const DT := 1.0 / 60.0


## Runs client and server together with `lag` frames each way; returns [client, state, sent].
func _play(frames: int, dir_at: Callable, lag := 3, start := Vector3(0, 0, -2)) -> Array:
	var c := ClientMotion.new()
	c.reset(start)
	var st := ServerMotion.new_state(start, 0.0)
	var up := []
	var down := []
	var sent := 0
	for f in frames + lag * 2 + 8:
		var t := f * DT
		for m in c.tick(dir_at.call(f) if f < frames else Vector2.ZERO, DT):
			up.append([f + lag, m])
			sent += 1
		while not up.is_empty() and up[0][0] <= f:
			var m: Dictionary = up.pop_front()[1]
			var r := ServerMotion.step(st, m["n"], Vector2(m["dir"][0], m["dir"][1]), m["ms"], t)
			down.append([f + lag, m["n"], r])
		while not down.is_empty() and down[0][0] <= f:
			var a: Array = down.pop_front()
			c.correct(a[1], a[2]["ok"], a[2]["reason"], a[2]["pos"])
	return [c, st, sent]


func test_m01_prediction_agrees_with_the_server() -> bool:
	var r := _play(120, func(f: int) -> Vector2: return Vector2(1, 0) if f < 60 else Vector2(0.6, 0.8))
	var c: ClientMotion = r[0]
	check(c.pending.is_empty(), "everything answered")
	check_eq(c.predicted(), r[1]["pos"], "client ends exactly where the server is:")
	check(c.predicted().distance_to(Vector3(0, 0, -2)) > 8.0, "really walked: %s" % str(c.predicted()))
	check(c.max_snap < 0.26, "no visible jumps, max %.3f" % c.max_snap)
	return true


func test_m02_turning_every_frame_stays_under_the_rate_limit() -> bool:
	var r := _play(300, func(f: int) -> Vector2: return Vector2.from_angle(f * 0.3) if f % 7 != 0 else Vector2.ZERO)
	check(r[2] <= 5 * 20 + 1, "at most 20 inputs/s, sent %d in 5 s" % r[2])
	check(1.0 / ClientMotion.SEND_INTERVAL < Protocol.RATES["move"][0], "send rate below the server's refill rate")
	check(ClientMotion.MAX_PENDING <= Protocol.RATES["move"][1], "a full backlog fits the server's burst")
	return true


func test_m03_the_server_always_wins() -> bool:
	var c := ClientMotion.new()
	c.reset(Vector3.ZERO)
	for i in 12:
		c.tick(Vector2(0, 1), DT)
	check(c.pending.size() >= 2 and c.predicted().z > 0.5, "ran ahead locally")
	var last: int = c.pending[-1]["n"]
	c.correct(last, false, "TooFast", Vector3(-3, 0, 4))
	c._held = 0.0
	check_eq(c.predicted(), Vector3(-3, 0, 4), "a refusal puts the player at the server's position:")
	check_eq(c.refusals, {"TooFast": 1})
	return true


func test_m07_bad_answers_change_nothing_and_prediction_resumes() -> bool:
	var c := ClientMotion.new()
	c.reset(Vector3.ZERO)
	for i in 30:
		c.tick(Vector2(0, 1), DT)
	var sent: int = c._n
	check(sent >= 5, "inputs sent: %d" % sent)
	check(c.correct(3, true, "", Vector3(0, 0, 0.5)), "a good answer counts")
	var pos := c.server_pos
	var shown := c.predicted()
	var far := Vector3(25, 0, 25)
	for bad in [[3, far], [2, far], [0, far], [-1, far], [sent + 1, far], [4.5, far], ["4", far], [null, far],
			[NAN, far], [4, null], [4, "0,0,0"], [4, Vector3(NAN, 0, 0)], [4, Vector3(INF, 0, 0)]]:
		check(not c.correct(bad[0], true, "", bad[1]), "refused: %s" % str(bad))
	check(c.server_pos == pos and c.predicted() == shown and c.ignored == 13, "nothing moved: %s %d" % [str(c.predicted()), c.ignored])
	# a late refusal: only the server's position plus the inputs it has not answered remain
	check(c.correct(sent, false, "TooFast", Vector3(0, 0, 0.6)), "late refusal accepted")
	check(c.predicted().distance_to(Vector3(0, 0, 0.6)) <= ServerMotion.WALK_SPEED * ClientMotion.SEND_INTERVAL + 0.001, "back at the confirmed position")
	# and movement goes on from there
	var before := c.predicted()
	for i in 12:
		c.tick(Vector2(0, 1), DT)
	check(c.predicted().z > before.z + 0.8, "prediction resumes: %.2f -> %.2f" % [before.z, c.predicted().z])
	# a new connection starts its own numbering: an old number is not valid there
	c.reset(Vector3.ZERO)
	check(not c.correct(sent, true, "", far) and c.predicted() == Vector3.ZERO, "answers from the old connection refused")
	return true


func test_m08_malformed_wire_positions_are_not_positions() -> bool:
	for v in [null, "x", [], [1, 2], [1, 2, 3, 4], [1, "2", 3], [1, null, 3], [NAN, 0, 0], [INF, 0, 0], {"x": 1}]:
		check(NetScene._vec(v, null) == null, "refused: %s" % str(v))
	check_eq(NetScene._vec([1, 0, -2.5], null), Vector3(1, 0, -2.5))
	return true


func test_m04_a_silent_server_stops_the_client() -> bool:
	var c := ClientMotion.new()
	c.reset(Vector3(-20, 0, 0))
	for i in 90:                        # 1.5 s without any answer
		c.tick(Vector2(1, 0), DT)
	check(c.stalled(), "waiting")
	check(c.predicted().x < -20.0 + 5.0 * 0.6, "at most ~0.5 s ahead, x=%.2f" % c.predicted().x)
	for i in 300:
		c.tick(Vector2.ZERO, DT)
	check(c.pending.is_empty(), "unanswered inputs are forgotten")
	check_eq(c.predicted(), Vector3(-20, 0, 0), "back at the last server position:")
	return true


func test_m05_messages_are_valid_and_never_carry_a_position() -> bool:
	var c := ClientMotion.new()
	c.reset(Vector3.ZERO)
	var got := 0
	for d in [0.004, 0.016, 0.05, 0.3, 2.0]:       # including long frames
		for i in 5:
			for m in c.tick(Vector2(3, -4), d):
				got += 1
				check(not m.has("pos"), "no position")
				var back := Protocol.decode_c2s(Protocol.encode(m))
				check(back["ok"], "accepted by the protocol: %s %s" % [str(m), back["reason"]])
				c.correct(m["n"], true, "", Vector3.ZERO)
	check(got > 10, "messages were produced: %d" % got)
	return true


func test_m06_predicts_the_same_collision_as_the_server() -> bool:
	var r := _play(120, func(_f: int) -> Vector2: return Vector2(1, 0), 3, Vector3(3, 0, 0))
	check_eq(r[0].predicted(), r[1]["pos"], "same rim:")
	check(absf(r[0].predicted().x - 5.0) < 0.001, "stopped at the oak, x=%.3f" % r[0].predicted().x)
	return true
