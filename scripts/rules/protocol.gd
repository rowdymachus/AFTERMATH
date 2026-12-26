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
## Client -> server: hello {name, key} · intent {seq, intent} · move {n, dir[2], ms} (an input, never a position) · bye
## Server -> client: welcome · result {seq, ok, reason} · world · inventory · correct {pos}
##                   · players · refuse {reason}
## The intent payload is exactly the G2 intent dictionary; GameSession validates it.
##
## TRANSPORT CONTRACT (for the ENet adapter, G3.0): client->server packets for one peer
## are delivered on ONE reliable, ordered channel, each packet exactly once, in send
## order, never merged or split. The adapter hands every packet, unmodified and in
## order, to that peer's PeerGuard.admit() and processes "handle" results in the same
## order before admitting the next packet. The sequence policy below relies on this: a
## gap can only come from a buggy or forged client, never from the network. Moves may
## use an unreliable channel; they carry no seq and are judged by MovementRules.

const VERSION := 1
const MAX_C2S_BYTES := 2048          ## ENCODED bytes (UTF-8); larger packets are dropped unread
const LOG_INTERVAL := 10.0           ## at most one protocol log line per peer per interval
const MAX_S2C_BYTES := 4 * 1024 * 1024
const NAME_MAX := 24
const KEY_MIN := 32
const KEY_MAX := 64
const MAX_SEQ := 2147483647
const MAX_COORD := 1.0e6
const MAX_MOVE_MS := 200              ## one move input covers at most this many ms

## Token buckets per peer: [refill per second, burst].
const RATES := {
	"hello": [0.2, 2.0],
	"intent": [10.0, 10.0],
	"move": [30.0, 30.0],
	"bye": [1.0, 2.0],
}
const STRIKE_LIMIT := 20             ## invalid / over-rate messages ...
const STRIKE_WINDOW := 10.0          ## ... within this many seconds -> disconnect
const RESULT_CACHE := 64             ## results remembered per peer for duplicate seqs ...
const RESULT_TTL := 60.0             ## ... and for at most this many seconds
## Structure limits checked on every client message before its fields are read.
const MAX_DEPTH := 6
const MAX_COLLECTION := 32           ## entries in any one array or object
const MAX_STRING := 128              ## characters in any one string (keys included)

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


## Strict UTF-8 check (no overlongs, no surrogates, max U+10FFFF, no NUL). Done before
## get_string_from_utf8(), which would otherwise print an engine warning per bad packet
## (an unbounded, attacker-triggered log line).
static func is_valid_utf8(b: PackedByteArray) -> bool:
	var i := 0
	var n := b.size()
	while i < n:
		var c := b[i]
		var need := 0
		var cp := 0
		if c == 0:
			return false
		elif c < 0x80:
			i += 1
			continue
		elif c >= 0xC2 and c <= 0xDF:
			need = 1; cp = c & 0x1F
		elif c >= 0xE0 and c <= 0xEF:
			need = 2; cp = c & 0x0F
		elif c >= 0xF0 and c <= 0xF4:
			need = 3; cp = c & 0x07
		else:
			return false
		if i + need >= n:
			return false
		for k in range(1, need + 1):
			var cc := b[i + k]
			if cc & 0xC0 != 0x80:
				return false
			cp = (cp << 6) | (cc & 0x3F)
		if (need == 2 and cp < 0x800) or (need == 3 and cp < 0x10000) or cp > 0x10FFFF or (cp >= 0xD800 and cp <= 0xDFFF):
			return false
		i += need + 1
	return true


## bytes from the network -> {"ok", "reason", "msg"}. msg is normalised (ints are ints,
## pos is a Vector3). Never trusts anything before the size check.
static func decode_c2s(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() > MAX_C2S_BYTES:
		return {"ok": false, "reason": "TooLarge", "msg": {}}
	if not is_valid_utf8(bytes): # checked here so the engine never logs attacker bytes
		return {"ok": false, "reason": "NotUtf8", "msg": {}}
	var text := bytes.get_string_from_utf8()
	var json := JSON.new()
	if json.parse(text) != OK or typeof(json.data) != TYPE_DICTIONARY:
		return {"ok": false, "reason": "NotJson", "msg": {}}
	var bounds := check_bounds(json.data)
	if bounds != "":
		return {"ok": false, "reason": "Bounds", "detail": bounds, "msg": {}}
	return validate_c2s(json.data)


## "" if the value respects MAX_DEPTH / MAX_COLLECTION / MAX_STRING, else what broke.
## Iterative (no recursion), so a hostile nesting depth cannot exhaust the stack.
static func check_bounds(root: Variant) -> String:
	var stack: Array = [[root, 1]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var v: Variant = item[0]
		var depth: int = item[1]
		if depth > MAX_DEPTH:
			return "depth > %d" % MAX_DEPTH
		match typeof(v):
			TYPE_STRING:
				if v.length() > MAX_STRING:
					return "string longer than %d" % MAX_STRING
			TYPE_ARRAY:
				if v.size() > MAX_COLLECTION:
					return "array longer than %d" % MAX_COLLECTION
				for e in v:
					stack.append([e, depth + 1])
			TYPE_DICTIONARY:
				if v.size() > MAX_COLLECTION:
					return "object with more than %d keys" % MAX_COLLECTION
				for k in v:
					if str(k).length() > MAX_STRING:
						return "key longer than %d" % MAX_STRING
					stack.append([v[k], depth + 1])
	return ""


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
			if not _is_int(seq) or seq < 1 or seq > MAX_SEQ:
				return bad.call("BadSeq")
			if typeof(m.get("intent")) != TYPE_DICTIONARY:
				return bad.call("BadIntent")
			# the intent's own fields are checked by GameSession.handle_intent
			return {"ok": true, "reason": "", "msg": {"type": "intent", "seq": int(seq), "intent": m["intent"]}}
		"move":
			# A movement INPUT (owner approval 2026-12-20): a direction and how long it was
			# held. Never a position: the server integrates and owns the position.
			var n: Variant = m.get("n")
			if not _is_int(n) or n < 1 or n > MAX_SEQ:
				return bad.call("BadMoveSeq")
			var d: Variant = m.get("dir")
			if typeof(d) != TYPE_ARRAY or d.size() != 2 or not _is_num(d[0]) or not _is_num(d[1]) \
					or is_nan(float(d[0])) or is_nan(float(d[1])) or Vector2(d[0], d[1]).length() > 1.001:
				return bad.call("BadDir")
			var ms: Variant = m.get("ms")
			if not _is_int(ms) or ms < 1 or ms > MAX_MOVE_MS:
				return bad.call("BadMoveTime")
			if m.has("pos") or m.has("position"):
				return bad.call("PositionNotAccepted")
			return {"ok": true, "reason": "", "msg": {"type": "move", "n": int(n), "dir": Vector2(d[0], d[1]), "ms": int(ms)}}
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

## Per-connection bookkeeping: rate limits, strikes, hello-once, sequence policy.
## ONE PeerGuard per connection; a reconnect gets a new one (nothing is inherited: no
## greeting, no seq, no cached results). Sequence policy for intents:
##   * seqs start at 1 and go up by exactly 1 on each connection
##   * seq already seen and still cached (<= RESULT_CACHE entries, <= RESULT_TTL s): the
##     stored result is resent; the intent is NOT executed again
##   * seq already seen but no longer cached: dropped (StaleSeq), never re-run
##   * seq that skips ahead (a gap): dropped (SeqGap), and the next expected seq is
##     unchanged; ordering comes from the reliable ordered channel, so a gap is a client
##     bug or forgery, not network reordering
##   * over the intent rate: answered RateLimited and the seq IS consumed (no gap for the
##     client), plus a strike
##   * no wraparound: seq never exceeds MAX_SEQ; a client that reaches it reconnects
##     (at 10 intents/s that is ~6.8 years of one connection)
## Usage per packet:  var d := guard.admit(bytes, now)
##   "handle"     -> process d.msg, then guard.remember(seq, result, now)
##   "replay"     -> resend d.result (duplicate seq, not executed again)
##   "reply"      -> send d.result (answered without executing, e.g. RateLimited)
##   "drop"       -> ignore (counted as a strike)
##   "disconnect" -> close the connection (d.reason)
class PeerGuard:
	## Everything that was not handled, counted by reason. Reasons are fixed constants
	## (never text from the packet), so this dictionary has a small fixed maximum size.
	var counts := {}
	var _last_log := -INF
	var buckets := {}
	var strikes: Array[float] = []
	var greeted := false
	var results := {}          ## seq -> {"result", "at"}
	var result_order: Array[int] = []
	var highest_seq := 0       ## last consumed seq; the next must be highest_seq + 1

	func _take(kind: String, now: float) -> bool:
		var rate: Array = Protocol.RATES[kind]
		var b: Array = buckets.get(kind, [rate[1], now])
		var tokens: float = minf(rate[1], b[0] + (now - b[1]) * rate[0])
		if tokens < 1.0:
			buckets[kind] = [tokens, now]
			return false
		buckets[kind] = [tokens - 1.0, now]
		return true

	func _count(reason: String) -> void:
		counts[reason] = int(counts.get(reason, 0)) + 1

	## At most one line per LOG_INTERVAL summarising what was refused since the last
	## line; "" when there is nothing new or it is too soon. Log output is therefore
	## bounded by time, not by how much garbage a peer sends.
	func take_log_line(now: float) -> String:
		if counts.is_empty() or now - _last_log < Protocol.LOG_INTERVAL:
			return ""
		var keys := counts.keys()
		keys.sort()
		var parts: Array[String] = []
		for k in keys:
			parts.append("%s=%d" % [k, counts[k]])
		_last_log = now
		counts.clear()
		return "refused: " + ", ".join(parts)

	func _strike(reason: String, now: float) -> Dictionary:
		_count(reason)
		strikes.append(now)
		while strikes.size() > 0 and now - strikes[0] > Protocol.STRIKE_WINDOW:
			strikes.pop_front()
		if strikes.size() >= Protocol.STRIKE_LIMIT:
			return {"action": "disconnect", "reason": "TooManyBadMessages (last: %s)" % reason}
		return {"action": "drop", "reason": reason}

	func _expire(now: float) -> void:
		while result_order.size() > 0:
			var oldest: int = result_order[0]
			if result_order.size() > Protocol.RESULT_CACHE or now - results[oldest]["at"] > Protocol.RESULT_TTL:
				results.erase(oldest)
				result_order.pop_front()
			else:
				break

	func admit(bytes: PackedByteArray, now: float) -> Dictionary:
		_expire(now)
		var d := Protocol.decode_c2s(bytes)
		if not d["ok"]:
			if d["reason"] in ["Version", "BadName", "BadKey"] and not greeted:
				# this client can never get in: tell it why instead of letting it time out
				_count(d["reason"])
				return {"action": "disconnect", "reason": d["reason"]}
			return _strike(d["reason"], now)
		var msg: Dictionary = d["msg"]
		var kind: String = msg["type"]
		if kind == "hello":
			if not _take("hello", now):
				return _strike("RateLimited:hello", now)
			if greeted:
				return _strike("SecondHello", now)
			greeted = true
			return {"action": "handle", "msg": msg}
		if not greeted:
			_count("NoHello")
			return {"action": "disconnect", "reason": "NoHello"}
		if kind != "intent":
			if not _take(kind, now):
				return _strike("RateLimited:" + kind, now)
			return {"action": "handle", "msg": msg}
		var seq: int = msg["seq"]
		if results.has(seq):
			return {"action": "replay", "result": results[seq]["result"]}
		if seq <= highest_seq:
			return _strike("StaleSeq", now)
		if seq != highest_seq + 1:
			return _strike("SeqGap", now)
		if not _take("intent", now):
			var limited := {"seq": seq, "ok": false, "reason": "RateLimited"}
			_count("RateLimited:intent")
			remember(seq, limited, now)
			strikes.append(now)
			while strikes.size() > 0 and now - strikes[0] > Protocol.STRIKE_WINDOW:
				strikes.pop_front()
			var s := {"action": "reply"} if strikes.size() < Protocol.STRIKE_LIMIT else {"action": "disconnect", "reason": "TooManyBadMessages (last: RateLimited:intent)"}
			if s["action"] == "disconnect":
				return s
			return {"action": "reply", "result": limited}
		return {"action": "handle", "msg": msg}

	## Record the result of a handled (or answered) intent: consumes the seq.
	func remember(seq: int, result: Dictionary, now: float) -> void:
		results[seq] = {"result": result, "at": now}
		result_order.append(seq)
		highest_seq = maxi(highest_seq, seq)
		_expire(now)
