extends UnitTest
## Protocol v0: decoding, validation, rate limits, strikes, hello-once, duplicate seqs.

const KEY := "0123456789abcdef0123456789abcdef"


func _b(m: Dictionary) -> PackedByteArray:
	return Protocol.encode(m)


func _raw(text: String) -> PackedByteArray:
	return text.to_utf8_buffer()


func _greeted() -> Protocol.PeerGuard:
	var g := Protocol.PeerGuard.new()
	check_eq(g.admit(_b({"type": "hello", "name": "Rowdy", "key": KEY}), 0.0)["action"], "handle", "hello:")
	return g


func test_p01_valid_messages_round_trip() -> bool:
	var h := Protocol.decode_c2s(_b({"type": "hello", "name": "Rowdy 2", "key": KEY}))
	check(h["ok"] and h["msg"]["name"] == "Rowdy 2", str(h))
	var i := Protocol.decode_c2s(_b({"type": "intent", "seq": 7, "intent": {"kind": "harvest", "node_id": "oak_1"}}))
	check(i["ok"] and typeof(i["msg"]["seq"]) == TYPE_INT and i["msg"]["seq"] == 7, str(i))
	var mv := Protocol.decode_c2s(_b({"type": "move", "t": 1.5, "pos": Protocol.vec_to_wire(Vector3(1, 2, 3)), "on_floor": true}))
	check(mv["ok"] and mv["msg"]["pos"] == Vector3(1, 2, 3), str(mv))
	check(Protocol.decode_c2s(_b({"type": "bye"}))["ok"])
	return true


func test_p02_malformed_messages_are_rejected_with_a_reason() -> bool:
	var cases := {
		"NotJson": [_raw("not json"), _raw(""), _raw("[1,2]"), _raw("\"x\"")],
		"Version": [_raw("{\"type\":\"bye\"}"), _raw("{\"v\":2,\"type\":\"bye\"}"), _raw("{\"v\":\"1\",\"type\":\"bye\"}")],
		"UnknownType": [_b({"type": "teleport"}), _b({"type": 5}), _b({})],
		"BadName": [_b({"type": "hello", "name": "", "key": KEY}), _b({"type": "hello", "name": "x".repeat(25), "key": KEY}),
			_b({"type": "hello", "name": "<b>hi</b>", "key": KEY}), _b({"type": "hello", "name": " pad", "key": KEY})],
		"BadKey": [_b({"type": "hello", "name": "a", "key": "short"}), _b({"type": "hello", "name": "a", "key": "Z".repeat(32)})],
		"BadSeq": [_b({"type": "intent", "seq": -1, "intent": {}}), _b({"type": "intent", "seq": 1.5, "intent": {}}),
			_b({"type": "intent", "seq": "1", "intent": {}}), _b({"type": "intent", "seq": 3000000000, "intent": {}})],
		"BadIntent": [_b({"type": "intent", "seq": 1, "intent": "harvest"}), _b({"type": "intent", "seq": 1})],
		"BadPos": [_b({"type": "move", "t": 0, "pos": [1, 2], "on_floor": true}), _b({"type": "move", "t": 0, "pos": [1, "2", 3], "on_floor": true}),
			_b({"type": "move", "t": 0, "pos": [1, 2, 2e6], "on_floor": true})],
		"BadTime": [_b({"type": "move", "pos": [1, 2, 3], "on_floor": true})],
		"BadFloor": [_b({"type": "move", "t": 0, "pos": [1, 2, 3], "on_floor": 1})],
	}
	for reason in cases:
		for bytes in cases[reason]:
			var d := Protocol.decode_c2s(bytes)
			check(not d["ok"] and d["reason"] == reason, "expected %s for %s, got %s" % [reason, bytes.get_string_from_utf8(), d["reason"]])
	return true


func test_p03_size_cap_is_checked_before_parsing() -> bool:
	var big := _b({"type": "intent", "seq": 1, "intent": {"kind": "harvest", "pad": "x".repeat(Protocol.MAX_C2S_BYTES)}})
	check_eq(Protocol.decode_c2s(big)["reason"], "TooLarge")
	var huge := PackedByteArray()
	huge.resize(10_000_000)
	check_eq(Protocol.decode_c2s(huge)["reason"], "TooLarge", "10 MB of zeros:")
	return true


func test_p04_hello_first_and_once() -> bool:
	var g := Protocol.PeerGuard.new()
	check_eq(g.admit(_b({"type": "intent", "seq": 1, "intent": {}}), 0.0)["action"], "disconnect", "intent before hello:")
	var g2 := _greeted()
	check_eq(g2.admit(_b({"type": "hello", "name": "x", "key": KEY}), 0.1)["action"], "drop", "second hello:")
	var g3 := Protocol.PeerGuard.new()
	var v := g3.admit(_raw("{\"v\":99,\"type\":\"hello\"}"), 0.0)
	check(v["action"] == "disconnect" and v["reason"] == "Version", "wrong version before hello: %s" % str(v))
	return true


func test_p05_rate_limits_and_strikes() -> bool:
	var g := _greeted()
	var handled := 0
	var dropped := 0
	for i in 15: # 15 intents in the same instant: burst 10
		var d := g.admit(_b({"type": "intent", "seq": i, "intent": {}}), 1.0)
		if d["action"] == "handle":
			handled += 1
			g.remember(i, {"ok": true})
		elif d["action"] == "drop":
			dropped += 1
	check_eq(handled, 10, "burst:")
	check_eq(dropped, 5, "over the rate:")
	# a second later the bucket has refilled
	check_eq(g.admit(_b({"type": "intent", "seq": 100, "intent": {}}), 2.0)["action"], "handle")
	# garbage flood: disconnect at STRIKE_LIMIT within the window
	var g2 := _greeted()
	var last := ""
	for i in Protocol.STRIKE_LIMIT:
		last = g2.admit(_raw("junk"), 5.0 + i * 0.01)["action"]
	check_eq(last, "disconnect", "after %d bad messages:" % Protocol.STRIKE_LIMIT)
	# the same number spread over more than the window does not disconnect
	var g3 := _greeted()
	for i in Protocol.STRIKE_LIMIT:
		last = g3.admit(_raw("junk"), i * (Protocol.STRIKE_WINDOW / 4.0))["action"]
	check_eq(last, "drop", "slow trickle:")
	return true


func test_p06_duplicate_seq_is_replayed_not_executed_again() -> bool:
	var g := _greeted()
	var first := g.admit(_b({"type": "intent", "seq": 5, "intent": {"kind": "place"}}), 1.0)
	check_eq(first["action"], "handle")
	g.remember(5, {"seq": 5, "ok": true, "reason": ""})
	var again := g.admit(_b({"type": "intent", "seq": 5, "intent": {"kind": "place"}}), 1.1)
	check(again["action"] == "replay" and again["result"]["ok"], "resend gets the stored result: %s" % str(again))
	# an old seq whose result fell out of the cache is refused, never re-run
	for s in range(6, 6 + Protocol.RESULT_CACHE + 1):
		g.remember(s, {"seq": s, "ok": true})
	check_eq(g.admit(_b({"type": "intent", "seq": 5, "intent": {}}), 30.0)["action"], "drop", "forgotten old seq:")
	return true


func test_p07_server_messages_are_shape_checked_on_the_client() -> bool:
	check(Protocol.decode_s2c(Protocol.encode({"type": "result", "seq": 1, "ok": true, "reason": ""}))["ok"])
	check_eq(Protocol.decode_s2c(_raw("{\"v\":1,\"type\":\"explode\"}"))["reason"], "UnknownType")
	check_eq(Protocol.decode_s2c(_raw("nope"))["reason"], "NotJson")
	check_eq(Protocol.decode_s2c(_raw("{\"v\":2,\"type\":\"result\"}"))["reason"], "Version")
	return true
