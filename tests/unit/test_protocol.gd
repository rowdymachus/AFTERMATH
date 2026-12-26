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
	var mv := Protocol.decode_c2s(_b({"type": "move", "n": 3, "dir": [0.6, -0.8], "ms": 100}))
	check(mv["ok"] and mv["msg"]["n"] == 3 and mv["msg"]["dir"] == Vector2(0.6, -0.8) and mv["msg"]["ms"] == 100, str(mv))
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
		"BadMoveSeq": [_b({"type": "move", "dir": [1, 0], "ms": 50}), _b({"type": "move", "n": 0, "dir": [1, 0], "ms": 50}),
			_b({"type": "move", "n": 1.5, "dir": [1, 0], "ms": 50})],
		"BadDir": [_b({"type": "move", "n": 1, "dir": [2, 0], "ms": 50}), _b({"type": "move", "n": 1, "dir": [1], "ms": 50}),
			_b({"type": "move", "n": 1, "dir": ["1", 0], "ms": 50}), _b({"type": "move", "n": 1, "dir": [0.8, 0.8], "ms": 50})],
		"BadMoveTime": [_b({"type": "move", "n": 1, "dir": [1, 0], "ms": 0}), _b({"type": "move", "n": 1, "dir": [1, 0], "ms": 5000}),
			_b({"type": "move", "n": 1, "dir": [1, 0], "ms": 10.5}), _b({"type": "move", "n": 1, "dir": [1, 0]})],
		"PositionNotAccepted": [_b({"type": "move", "n": 1, "dir": [0, 0], "ms": 10, "pos": [6, 0, 0]})],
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


func test_p11_byte_cap_counts_utf8_bytes_not_characters() -> bool:
	# 700 x "ğ" = 700 characters but 1400 bytes: under the byte cap, so the packet is
	# parsed and then refused by the structure bounds (string > 128 characters).
	var mid := Protocol.encode({"type": "hello", "name": "ğ".repeat(700), "key": KEY})
	check(mid.size() < Protocol.MAX_C2S_BYTES, "setup: %d bytes" % mid.size())
	check_eq(Protocol.decode_c2s(mid)["reason"], "Bounds", "parsed, then bounded:")
	# 1100 x "ğ" = 1100 characters (under 2048) but 2200+ bytes: dropped BEFORE parsing
	var big := Protocol.encode({"type": "hello", "name": "ğ".repeat(1100), "key": KEY})
	check(big.size() > Protocol.MAX_C2S_BYTES and "ğ".repeat(1100).length() < Protocol.MAX_C2S_BYTES, "setup")
	check_eq(Protocol.decode_c2s(big)["reason"], "TooLarge", "UTF-8 bytes, not characters:")
	# 4-byte characters (emoji): 520 of them are 2080 bytes
	check_eq(Protocol.decode_c2s(("{\"v\":1,\"type\":\"bye\",\"x\":\"" + "😀".repeat(520) + "\"}").to_utf8_buffer())["reason"], "TooLarge", "emoji:")
	# invalid UTF-8 bytes are not JSON
	var junk := PackedByteArray([0x7b, 0xff, 0xfe, 0x7d])
	check(not Protocol.decode_c2s(junk)["ok"], "invalid UTF-8 refused")
	return true


func test_p12_only_rate_limited_consumes_a_seq() -> bool:
	# Every way a packet can be refused, sent while seq 3 is the next expected one.
	var make := func() -> Protocol.PeerGuard:
		var g := _greeted()
		_run(g, 1, 1.0)
		_run(g, 2, 1.1)
		return g
	var rejections := {
		"not_json": _raw("{nope"),
		"too_large": _b({"type": "intent", "seq": 3, "intent": {"kind": "x".repeat(3000)}}),
		"bounds": _b({"type": "intent", "seq": 3, "intent": {"kind": "x".repeat(200)}}),
		"no_type": _raw("{\"v\":1,\"seq\":3}"),
		"bad_version": _b({"type": "intent", "seq": 3, "intent": {}}).get_string_from_utf8().replace("\"v\":1", "\"v\":7").to_utf8_buffer(),
		"unknown_type": _b({"type": "explode", "seq": 3}),
		"bad_seq_type": _b({"type": "intent", "seq": "3", "intent": {}}),
		"bad_intent_shape": _b({"type": "intent", "seq": 3, "intent": "harvest"}),
		"gap": _intent(4),
		"stale": _intent(1),
		"second_hello": _b({"type": "hello", "name": "x", "key": KEY}),
		"move_ok_no_seq": _b({"type": "move", "n": 1, "dir": [0, 0], "ms": 10}),
	}
	for name in rejections:
		var g: Protocol.PeerGuard = make.call()
		var d := g.admit(rejections[name], 1.2)
		check_eq(g.highest_seq, 2, "%s (%s) advanced the seq:" % [name, _why(d)])
		check_eq(_run(g, 3, 1.3)["action"], "handle", "%s: seq 3 still expected" % name)
	# the cached duplicate is replayed and also does not advance
	var gd: Protocol.PeerGuard = make.call()
	check_eq(gd.admit(_intent(2), 1.2)["action"], "replay")
	check_eq(gd.highest_seq, 2, "replay does not advance:")
	# and the one that does: an over-rate intent with the next seq
	var gr: Protocol.PeerGuard = make.call()
	var limited := {}
	var at_seq := 0
	for s in range(3, 40):   # all in the same instant until the bucket runs dry
		var d := _run(gr, s, 1.3)
		if d["action"] == "reply":
			limited = d
			at_seq = s
			break
	check(not limited.is_empty() and limited["result"]["reason"] == "RateLimited", "rate limited at some point: %s" % str(limited))
	check_eq(gr.highest_seq, at_seq, "RateLimited consumes its seq:")
	return true


func test_p13_logging_and_counters_stay_bounded_under_sustained_abuse() -> bool:
	var g := _greeted()
	var lines := 0
	var garbage := [_raw("x"), _raw("{"), _b({"type": "teleport"}), _intent(99), _b({"type": "hello", "name": "a", "key": KEY})]
	# one bad packet every 0.6 s for 1200 s (under 20 strikes per 10 s, so no disconnect)
	for i in 2000:
		var now := i * 0.6
		var d := g.admit(garbage[i % garbage.size()], now)
		check(d["action"] != "disconnect", "a slow trickle must not disconnect")
		if g.take_log_line(now) != "":
			lines += 1
	check(lines <= int(1200.0 / Protocol.LOG_INTERVAL) + 1, "log lines bounded by time: %d" % lines)
	check(lines >= 50, "but refusals are still reported: %d" % lines)
	check(g.counts.size() <= 16, "counter keys are a small fixed set: %s" % str(g.counts.keys()))
	# reasons are constants, never packet text
	var g2 := _greeted()
	g2.admit(_raw("{\"v\":1,\"type\":\"secret-attacker-text\"}"), 0.0)
	g2.admit(_b({"type": "intent", "seq": 1, "intent": {"kind": "x".repeat(200)}}), 0.1)
	var line := g2.take_log_line(100.0)
	check(not "attacker" in line and not "xxxx" in line, "no packet text in logs: %s" % line)
	# a flood (many per second) disconnects instead of logging forever
	var g3 := _greeted()
	var last := ""
	for i in 100:
		last = g3.admit(_raw("x"), 1.0 + i * 0.001)["action"]
		if last == "disconnect":
			break
	check_eq(last, "disconnect", "flood ends the connection:")
	return true


func test_p14_ordered_channel_adapter_contract() -> bool:
	# A fake reliable ordered channel: the adapter admits packets one by one, in order,
	# and handles each "handle" before the next packet. Accepted intents must be executed
	# exactly once each, in seq order; resends are replayed, never re-executed.
	var g := _greeted()
	var channel: Array = []
	for s in range(1, 8):
		channel.append(_intent(s))
	channel.insert(3, _intent(2))          # a resend after a lost ack
	channel.append(_intent(5))             # another resend
	var executed: Array = []
	var replies: Array = []
	var t := 10.0
	for packet in channel:
		t += 0.2
		var d := g.admit(packet, t)
		match d["action"]:
			"handle":
				executed.append(d["msg"]["seq"])
				g.remember(d["msg"]["seq"], {"seq": d["msg"]["seq"], "ok": true}, t)
			"replay", "reply":
				replies.append(d["result"]["seq"])
	check_eq(executed, [1, 2, 3, 4, 5, 6, 7], "each accepted intent executed once, in order:")
	check_eq(replies, [2, 5], "resends answered from the cache:")
	return true


func test_p15_strict_utf8_before_parsing() -> bool:
	check(Protocol.is_valid_utf8("plain ascii".to_utf8_buffer()))
	check(Protocol.is_valid_utf8("ğüşıöç 🌲".to_utf8_buffer()), "Turkish + emoji are valid")
	check(Protocol.is_valid_utf8(PackedByteArray()), "empty is valid UTF-8 (then NotJson)")
	var bad := {
		"lone continuation": [0x80], "bad lead ff": [0xff], "bad lead fe": [0xfe],
		"overlong slash": [0xc0, 0xaf], "overlong 3-byte": [0xe0, 0x80, 0xaf],
		"overlong 4-byte": [0xf0, 0x80, 0x80, 0xaf], "surrogate": [0xed, 0xa0, 0x80],
		"above U+10FFFF": [0xf4, 0x90, 0x80, 0x80], "truncated 2-byte": [0x41, 0xc3],
		"truncated 4-byte": [0xf0, 0x9f, 0x8c], "NUL": [0x41, 0x00, 0x42],
		"bad continuation": [0xc3, 0x41],
	}
	for k in bad:
		var b := PackedByteArray(bad[k])
		check(not Protocol.is_valid_utf8(b), k)
		check_eq(Protocol.decode_c2s(b)["reason"], "NotUtf8", k)
	return true


func test_p16_a_hello_that_can_never_work_is_told_why() -> bool:
	for c in [["BadKey", {"type": "hello", "name": "a", "key": "short"}], ["BadName", {"type": "hello", "name": "", "key": KEY}]]:
		var g := Protocol.PeerGuard.new()
		var r := g.admit(_b(c[1]), 0.0)
		check(r["action"] == "disconnect" and r["reason"] == c[0], "%s: %s" % [c[0], str(r)])
	return true
