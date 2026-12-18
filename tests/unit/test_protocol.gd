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
		"BadSeq": [_b({"type": "intent", "seq": -1, "intent": {}}), _b({"type": "intent", "seq": 0, "intent": {}}), _b({"type": "intent", "seq": 1.5, "intent": {}}),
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
	check_eq(g.admit(_intent(1), 0.0)["action"], "disconnect", "intent before hello:")
	var g2 := _greeted()
	check_eq(g2.admit(_b({"type": "hello", "name": "x", "key": KEY}), 0.1)["action"], "drop", "second hello:")
	var g3 := Protocol.PeerGuard.new()
	var v := g3.admit(_raw("{\"v\":99,\"type\":\"hello\"}"), 0.0)
	check(v["action"] == "disconnect" and v["reason"] == "Version", "wrong version before hello: %s" % str(v))
	return true


func _intent(seq: int) -> PackedByteArray:
	return _b({"type": "intent", "seq": seq, "intent": {"kind": "harvest", "node_id": "oak_1"}})


## Feed seqs through a guard like the server would: handled ones are remembered.
func _run(g: Protocol.PeerGuard, seq: int, now: float) -> Dictionary:
	var d := g.admit(_intent(seq), now)
	if d["action"] == "handle":
		g.remember(seq, {"seq": seq, "ok": true, "reason": "", "run": true}, now)
	return d


func test_p05_rate_limits_and_strikes() -> bool:
	var g := _greeted()
	var actions := {}
	for seq in range(1, 16): # 15 intents in the same instant: burst 10
		var a: String = _run(g, seq, 1.0)["action"]
		actions[a] = actions.get(a, 0) + 1
	check_eq(actions.get("handle", 0), 10, "burst handled:")
	check_eq(actions.get("reply", 0), 5, "over the rate answered RateLimited:")
	check_eq(g.highest_seq, 15, "rate-limited seqs are consumed (no gap for the client):")
	check_eq(g.admit(_intent(14), 1.0)["result"]["reason"], "RateLimited", "a resent rate-limited seq gets the same answer:")
	check_eq(_run(g, 16, 2.0)["action"], "handle", "a second later the bucket refilled:")
	# garbage flood: disconnect at STRIKE_LIMIT within the window
	var g2 := _greeted()
	var last := ""
	for i in Protocol.STRIKE_LIMIT:
		last = g2.admit(_raw("junk"), 5.0 + i * 0.01)["action"]
	check_eq(last, "disconnect", "after %d bad messages:" % Protocol.STRIKE_LIMIT)
	var g3 := _greeted()
	for i in Protocol.STRIKE_LIMIT:
		last = g3.admit(_raw("junk"), i * (Protocol.STRIKE_WINDOW / 4.0))["action"]
	check_eq(last, "drop", "slow trickle:")
	return true


func test_p06_duplicates_are_replayed_until_evicted_then_never_rerun() -> bool:
	var g := _greeted()
	check_eq(_run(g, 1, 1.0)["action"], "handle")
	var again := g.admit(_intent(1), 1.1)
	check(again["action"] == "replay" and again["result"]["run"], "resend gets the stored result: %s" % str(again))
	# evicted by TIME
	var d := g.admit(_intent(1), 1.0 + Protocol.RESULT_TTL + 0.1)
	check(d["action"] == "drop" and d["reason"] == "StaleSeq", "expired duplicate is dropped, not re-run: %s" % str(d))
	# evicted by COUNT
	var g2 := _greeted()
	for seq in range(1, Protocol.RESULT_CACHE + 2):
		_run(g2, seq, 100.0 + seq * 0.2)   # spaced out so the rate limit never bites
	var e := g2.admit(_intent(1), 100.0 + (Protocol.RESULT_CACHE + 2) * 0.2)
	check(e["action"] == "drop" and e["reason"] == "StaleSeq", "count-evicted duplicate dropped: %s" % str(e))
	check_eq(g2.admit(_intent(Protocol.RESULT_CACHE + 1), 120.0)["action"], "replay", "a recent one is still replayed:")
	check(g2.results.size() <= Protocol.RESULT_CACHE, "cache bounded by count: %d" % g2.results.size())
	return true


## What happened to a message, as one string (never a missing-key error in a test).
func _why(d: Dictionary) -> String:
	return str(d.get("reason", "action:" + str(d.get("action"))))


func test_p08_sequence_policy() -> bool:
	var g := _greeted()
	check_eq(Protocol.decode_c2s(_intent(0))["reason"], "BadSeq", "seq 0 is invalid (start at 1):")
	check_eq(_why(g.admit(_intent(2), 1.0)), "SeqGap", "first seq must be 1:")
	check_eq(_run(g, 1, 1.0)["action"], "handle")
	check_eq(_run(g, 2, 1.1)["action"], "handle")
	var future := g.admit(_intent(9), 1.2)
	check(future["action"] == "drop" and _why(future) == "SeqGap", "future seq dropped: %s" % str(future))
	check_eq(g.highest_seq, 2, "a gap does not move the expected seq:")
	check_eq(_run(g, 3, 1.3)["action"], "handle", "the next expected seq still works")
	# out of order: 5 before 4 -> 5 dropped as a gap; then 4 and 5 in order work
	check_eq(_why(g.admit(_intent(5), 1.4)), "SeqGap")
	check_eq(_run(g, 4, 1.5)["action"], "handle")
	check_eq(_run(g, 5, 1.6)["action"], "handle")
	# no wraparound
	check_eq(Protocol.decode_c2s(_b({"type": "intent", "seq": Protocol.MAX_SEQ + 1, "intent": {}}))["reason"], "BadSeq", "beyond MAX_SEQ:")
	var g2 := _greeted()
	g2.highest_seq = Protocol.MAX_SEQ - 1
	check_eq(_run(g2, Protocol.MAX_SEQ, 1.0)["action"], "handle", "MAX_SEQ itself is usable")
	check_eq(_why(g2.admit(_intent(1), 1.1)), "StaleSeq", "after MAX_SEQ nothing wraps to 1 (reconnect instead):")
	return true


func test_p09_reconnect_gets_a_fresh_isolated_guard() -> bool:
	var old := _greeted()
	_run(old, 1, 1.0)
	_run(old, 2, 1.1)
	var fresh := Protocol.PeerGuard.new()   # the new connection
	var before_hello := fresh.admit(_intent(1), 2.0)
	check(before_hello["action"] == "disconnect" and before_hello["reason"] == "NoHello", "nothing before hello on the new connection: %s" % str(before_hello))
	var fresh2 := _greeted()
	var d := fresh2.admit(_intent(1), 2.0)
	check_eq(d["action"], "handle", "seq 1 on the new connection is new work, not the old connection's replay:")
	check(fresh2.results.is_empty() and fresh2.highest_seq == 0, "nothing inherited")
	return true


func test_p10_structure_bounds() -> bool:
	var deep: Variant = 1
	for i in Protocol.MAX_DEPTH:
		deep = [deep]
	var d := Protocol.decode_c2s(_b({"type": "intent", "seq": 1, "intent": {"kind": "harvest", "x": deep}}))
	check(not d["ok"] and d["reason"] == "Bounds", "depth: %s" % str(d))
	var wide := []
	for i in Protocol.MAX_COLLECTION + 1:
		wide.append(i)
	check_eq(Protocol.decode_c2s(_b({"type": "intent", "seq": 1, "intent": {"kind": "x", "list": wide}}))["reason"], "Bounds", "array length:")
	var keys := {}
	for i in Protocol.MAX_COLLECTION + 1:
		keys["k%d" % i] = 1
	check_eq(Protocol.decode_c2s(_b({"type": "intent", "seq": 1, "intent": keys}))["reason"], "Bounds", "object size:")
	check_eq(Protocol.decode_c2s(_b({"type": "intent", "seq": 1, "intent": {"kind": "x".repeat(Protocol.MAX_STRING + 1)}}))["reason"], "Bounds", "string length:")
	check_eq(Protocol.decode_c2s(_b({"type": "intent", "seq": 1, "intent": {"k".repeat(Protocol.MAX_STRING + 1): 1}}))["reason"], "Bounds", "key length:")
	# a realistic place intent is well inside every limit
	var ok := Protocol.decode_c2s(_b({"type": "intent", "seq": 1, "intent": {"kind": "place", "type": "plank_wall", "x": 12.5, "z": -3.0, "r": 1}}))
	check(ok["ok"], "real intent accepted: %s" % str(ok))
	check_eq(Protocol.check_bounds({"a": [[[1]]]}), "")
	return true


func test_p07_server_messages_are_shape_checked_on_the_client() -> bool:
	check(Protocol.decode_s2c(Protocol.encode({"type": "result", "seq": 1, "ok": true, "reason": ""}))["ok"])
	check_eq(Protocol.decode_s2c(_raw("{\"v\":1,\"type\":\"explode\"}"))["reason"], "UnknownType")
	check_eq(Protocol.decode_s2c(_raw("nope"))["reason"], "NotJson")
	check_eq(Protocol.decode_s2c(_raw("{\"v\":2,\"type\":\"result\"}"))["reason"], "Version")
	return true
