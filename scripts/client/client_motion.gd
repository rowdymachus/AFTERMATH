class_name ClientMotion
extends RefCounted
## Client half of server-authoritative movement. Pure (no nodes, no network).
## It turns held input into {n, dir, ms} messages, PREDICTS where the server will put the
## player (same rule: ServerMotion.advance), and always gives way to the server: every
## "correct" replaces the base position and only the still-unanswered inputs are replayed.
## Nothing here can send a position; the prediction is display only.

const SEND_INTERVAL := 0.05     ## one input every 50 ms = 20/s, under the server's 30/s
const MAX_PENDING := 10         ## unanswered inputs (0.5 s); then stop and wait for the server
const PENDING_TTL := 2.0        ## an input never answered (dropped by a rate limit) is forgotten

var server_pos := Vector3.ZERO
var pending: Array = []         ## [{n, dir, ms, age}] sent, not answered yet
var corrections := 0
var refusals := {}              ## reason -> count, from the server's answers
var max_snap := 0.0             ## largest jump a correction caused in the shown position
var ignored := 0                ## answers dropped: malformed, stale, or for an input never sent
var _n := 0
var _answered := 0              ## highest input number the server has answered
var _held := 0.0                ## seconds of input not sent yet
var _dir := Vector2.ZERO
var _since_send := 1.0


## A welcome (first or after a reconnect): take the server's position, start over.
func reset(pos: Vector3) -> void:
	server_pos = pos
	pending.clear()
	_n = 0
	_answered = 0
	_held = 0.0
	_dir = Vector2.ZERO
	_since_send = 1.0


func stalled() -> bool:
	return pending.size() >= MAX_PENDING


## Advances the input clock; returns the messages to send now (0 or 1).
func tick(dir: Vector2, delta: float) -> Array:
	_since_send += delta
	for p in pending:
		p["age"] += delta
	while not pending.is_empty() and pending[0]["age"] > PENDING_TTL:
		pending.pop_front()
	if stalled():
		_held = 0.0            # the server is not answering: do not run ahead
		return []
	if dir != Vector2.ZERO:
		_held = minf(_held + delta, Protocol.MAX_MOVE_MS / 1000.0)
		_dir = dir.limit_length(1.0)
	if _held <= 0.0 or _since_send < SEND_INTERVAL:
		return []
	var ms := clampi(roundi(_held * 1000.0), 1, Protocol.MAX_MOVE_MS)
	_held = 0.0
	_since_send = 0.0
	_n += 1
	pending.append({"n": _n, "dir": _dir, "ms": ms, "age": 0.0})
	return [{"type": "move", "n": _n, "dir": [_dir.x, _dir.y], "ms": ms}]


## The server's answer to input `n`: its position wins, whatever it says.
## Only a well-formed answer to an input of this connection counts, and each answer once:
## anything malformed, stale, repeated or for a number never sent changes nothing.
func correct(n: Variant, ok: bool, reason: String, pos: Variant) -> bool:
	if typeof(pos) != TYPE_VECTOR3 or not pos.is_finite() or not typeof(n) in [TYPE_INT, TYPE_FLOAT] \
			or n != floor(n) or n <= _answered or n > _n:
		ignored += 1
		return false
	_answered = int(n)
	var before := predicted()
	corrections += 1
	if not ok:
		refusals[reason] = int(refusals.get(reason, 0)) + 1
	while not pending.is_empty() and pending[0]["n"] <= n:
		pending.pop_front()
	server_pos = pos
	max_snap = maxf(max_snap, before.distance_to(predicted()))
	return true


## Where to draw the player: the server's position plus the unanswered inputs.
func predicted() -> Vector3:
	var p := server_pos
	for i in pending:
		p = ServerMotion.advance(p, i["dir"], i["ms"] / 1000.0)
	if _held > 0.0:
		p = ServerMotion.advance(p, _dir, _held)
	return p
