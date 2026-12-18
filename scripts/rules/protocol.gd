class_name Protocol
extends RefCounted
## G3.0 network protocol v0 (G3 design v0, "Protocol v0"). Pure: encoding, validation
## and per-peer bookkeeping. No sockets here; the server/client adapters move bytes.
##
## Wire format: one JSON object per packet, UTF-8. JSON because it is safe to parse
## (no object decoding), easy to log and fuzz. Every message has "v" (protocol version)
## and "type". Server-side, every incoming packet goes through decode_c2s() BEFORE
## anything else; a message that fails is dropped and counted as a strike.
##
## Client -> server: hello {name, key} · intent {seq, intent} · move {t, pos[3], on_floor} · bye
## Server -> client: welcome · result {seq, ok, reason} · world · inventory · correct {pos}
##                   · players · refuse {reason}
## The intent payload is exactly the G2 intent dictionary; GameSession validates it.

const VERSION := 1
const MAX_C2S_BYTES := 2048          ## any client packet larger than this is dropped unread
const MAX_S2C_BYTES := 4 * 1024 * 1024
const NAME_MAX := 24
const KEY_MIN := 32
const KEY_MAX := 64
const MAX_SEQ := 2147483647
const MAX_COORD := 1.0e6

## Token buckets per peer: [refill per second, burst].
const RATES := {
	"hello": [0.2, 2.0],
	"intent": [10.0, 10.0],
	"move": [30.0, 30.0],
	"bye": [1.0, 2.0],
}
const STRIKE_LIMIT := 20             ## invalid / over-rate messages ...
const STRIKE_WINDOW := 10.0          ## ... within this many seconds -> disconnect
const RESULT_CACHE := 64             ## results remembered per peer for duplicate seqs

const C2S_TYPES := ["hello", "intent", "move", "bye"]
const S2C_TYPES := ["welcome", "result", "world", "inventory", "correct", "players", "refuse"]


# ---------------------------------------------------------------- encode

static func encode(msg: Dictionary) -> PackedByteArray:
	var m := msg.duplicate()
	m["v"] = VERSION
	return JSON.stringify(m).to_utf8_buffer()


static func vec_to_wire(v: Vector3) -> Array:
	return [v.x, v.y, v.z]


# ---------------------------------------------------------------- decode + validate (server side)

static func _is_num(v: Variant) -> bool:
	return (typeof(v) == TYPE_INT or typeof(v) == TYPE_FLOAT) and is_finite(v)


static func _is_int(v: Variant) -> bool:
	if typeof(v) == TYPE_INT:
		return true
	return typeof(v) == TYPE_FLOAT and is_finite(v) and v == floorf(v)


static func _valid_name(n: Variant) -> bool:
	if typeof(n) != TYPE_STRING or n.is_empty() or n.length() > NAME_MAX or n.strip_edges() != n:
		return false
	for c in n:
		if not (c == "_" or c == "-" or c == " " or (c >= "a" and c <= "z") or (c >= "A" and c <= "Z") or (c >= "0" and c <= "9")):
			return false
	return true


static func _valid_key(k: Variant) -> bool:
	if typeof(k) != TYPE_STRING or k.length() < KEY_MIN or k.length() > KEY_MAX:
		return false
	for c in k:
		if not ((c >= "0" and c <= "9") or (c >= "a" and c <= "f")):
			return false
	return true


## bytes from the network -> {"ok", "reason", "msg"}. msg is normalised (ints are ints,
## pos is a Vector3). Never trusts anything before the size check.
static func decode_c2s(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() > MAX_C2S_BYTES:
		return {"ok": false, "reason": "TooLarge", "msg": {}}
	var text := bytes.get_string_from_utf8()
	var json := JSON.new()
	if json.parse(text) != OK or typeof(json.data) != TYPE_DICTIONARY:
		return {"ok": false, "reason": "NotJson", "msg": {}}
	return validate_c2s(json.data)


static func validate_c2s(m: Variant) -> Dictionary:
	var bad := func(reason: String) -> Dictionary:
		return {"ok": false, "reason": reason, "msg": {}}
	if typeof(m) != TYPE_DICTIONARY:
		return bad.call("NotObject")
	if not _is_int(m.get("v")) or int(m["v"]) != VERSION:
		return bad.call("Version")
	var t: Variant = m.get("type")
	if typeof(t) != TYPE_STRING or not t in C2S_TYPES:
		return bad.call("UnknownType")
	match t:
		"hello":
			if not _valid_name(m.get("name")):
				return bad.call("BadName")
			if not _valid_key(m.get("key")):
				return bad.call("BadKey")
			return {"ok": true, "reason": "", "msg": {"type": "hello", "name": m["name"], "key": m["key"]}}
		"intent":
			var seq: Variant = m.get("seq")
			if not _is_int(seq) or seq < 0 or seq > MAX_SEQ:
				return bad.call("BadSeq")
			if typeof(m.get("intent")) != TYPE_DICTIONARY:
				return bad.call("BadIntent")
			# the intent's own fields are checked by GameSession.handle_intent
			return {"ok": true, "reason": "", "msg": {"type": "intent", "seq": int(seq), "intent": m["intent"]}}
		"move":
			var p: Variant = m.get("pos")
			if typeof(p) != TYPE_ARRAY or p.size() != 3:
				return bad.call("BadPos")
			for c in p:
				if not _is_num(c) or absf(c) > MAX_COORD:
					return bad.call("BadPos")
			if not _is_num(m.get("t")):
				return bad.call("BadTime")
			if typeof(m.get("on_floor")) != TYPE_BOOL:
				return bad.call("BadFloor")
			return {"ok": true, "reason": "", "msg": {"type": "move", "t": float(m["t"]),
				"pos": Vector3(p[0], p[1], p[2]), "on_floor": m["on_floor"]}}
		"bye":
			return {"ok": true, "reason": "", "msg": {"type": "bye"}}
	return bad.call("UnknownType")


## Client side: server packets are trusted for content (the server is the authority)
## but still size- and shape-checked so a broken server cannot crash the client.
static func decode_s2c(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() > MAX_S2C_BYTES:
		return {"ok": false, "reason": "TooLarge", "msg": {}}
	var json := JSON.new()
	if json.parse(bytes.get_string_from_utf8()) != OK or typeof(json.data) != TYPE_DICTIONARY:
		return {"ok": false, "reason": "NotJson", "msg": {}}
	var m: Dictionary = json.data
	if not _is_int(m.get("v")) or int(m["v"]) != VERSION:
		return {"ok": false, "reason": "Version", "msg": {}}
	if typeof(m.get("type")) != TYPE_STRING or not m["type"] in S2C_TYPES:
		return {"ok": false, "reason": "UnknownType", "msg": {}}
	return {"ok": true, "reason": "", "msg": m}


# ---------------------------------------------------------------- per-peer guard (server side)

## Per-connection bookkeeping: rate limits, strikes, hello-once, duplicate seqs.
## Usage per packet:  var d := guard.admit(bytes, now)
##   d.action == "handle"     -> process d.msg
##   d.action == "replay"     -> resend d.result (same seq seen before; NOT executed again)
##   d.action == "drop"       -> ignore (counted as a strike)
##   d.action == "disconnect" -> close the connection (d.reason)
class PeerGuard:
	var buckets := {}
	var strikes: Array[float] = []
	var greeted := false
	var results := {}          ## seq -> result (last RESULT_CACHE)
	var result_order: Array[int] = []
	var highest_seq := -1

	func _take(kind: String, now: float) -> bool:
		var rate: Array = Protocol.RATES[kind]
		var b: Array = buckets.get(kind, [rate[1], now])
		var tokens: float = minf(rate[1], b[0] + (now - b[1]) * rate[0])
		if tokens < 1.0:
			buckets[kind] = [tokens, now]
			return false
		buckets[kind] = [tokens - 1.0, now]
		return true

	func _strike(reason: String, now: float) -> Dictionary:
		strikes.append(now)
		while strikes.size() > 0 and now - strikes[0] > Protocol.STRIKE_WINDOW:
			strikes.pop_front()
		if strikes.size() >= Protocol.STRIKE_LIMIT:
			return {"action": "disconnect", "reason": "TooManyBadMessages (last: %s)" % reason}
		return {"action": "drop", "reason": reason}

	func admit(bytes: PackedByteArray, now: float) -> Dictionary:
		var d := Protocol.decode_c2s(bytes)
		if not d["ok"]:
			if d["reason"] == "Version" and not greeted:
				return {"action": "disconnect", "reason": "Version"}
			return _strike(d["reason"], now)
		var msg: Dictionary = d["msg"]
		var kind: String = msg["type"]
		if not _take(kind, now):
			return _strike("RateLimited:" + kind, now)
		if kind == "hello":
			if greeted:
				return _strike("SecondHello", now)
			greeted = true
			return {"action": "handle", "msg": msg}
		if not greeted:
			return {"action": "disconnect", "reason": "NoHello"}
		if kind == "intent":
			var seq: int = msg["seq"]
			if results.has(seq):
				return {"action": "replay", "result": results[seq]}
			if seq <= highest_seq:
				# an old seq whose result was already forgotten: never execute it again
				return _strike("StaleSeq", now)
		return {"action": "handle", "msg": msg}

	## Record the result of a handled intent so a resend of the same seq is replayed.
	func remember(seq: int, result: Dictionary) -> void:
		results[seq] = result
		result_order.append(seq)
		highest_seq = maxi(highest_seq, seq)
		while result_order.size() > Protocol.RESULT_CACHE:
			results.erase(result_order.pop_front())
