class_name ServerMotion
extends RefCounted
## Server-authoritative movement over loopback (owner approval 2026-12-20). Pure.
##
## The client sends INPUTS only: {n, dir: [x, z] (length <= 1), ms (1..200)}. It never
## sends a position. The server integrates and owns the position:
##   - time budget: the player may move only as long as SERVER time has passed. Each
##     input spends up to `ms` of a credit that refills at real time and is capped at
##     MAX_CREDIT. Spamming inputs, or claiming long `ms`, cannot buy extra distance:
##     max distance over any interval T is WALK_SPEED * (T + MAX_CREDIT).
##   - speed: |dir| <= 1 (protocol) times WALK_SPEED. There is no separate acceleration
##     model: velocity may change instantly WITHIN the speed cap (documented choice; the
##     cap is what bounds distance).
##   - ordering: n must increase per connection; an old or repeated n is StaleMove
##     (replays and reordered stale inputs move nothing).
##   - terrain: the slice is flat ground at y = 0 (HeartlandLayout); y is always 0.
##   - collisions: fixed fixtures are circles the player cannot enter (pushed back to the
##     rim); the world is a square of +-BOUND metres.
##   - teleport: impossible by construction (no position input exists).
##   - spawn / reconnect: the position lives in the server while it runs; a reconnect
##     keeps it (credit and n start fresh); a server restart starts at spawn (position
##     is not saved in this DEV slice).

const WALK_SPEED := 5.0
const MAX_CREDIT := 0.25        ## seconds of movement that can be banked
const BOUND := 30.0
const PLAYER_RADIUS := 0.4
const MAX_SUBSTEP := 0.25       ## metres; must stay below the smallest collider radius + PLAYER_RADIUS


## Fixtures the player cannot walk into: [center (x, z), radius].
static func colliders() -> Array:
	return [
		[Vector2(HeartlandLayout.TREE_POS.x, HeartlandLayout.TREE_POS.z), 0.6],
		[Vector2(HeartlandLayout.SAW_POS.x, HeartlandLayout.SAW_POS.z), 0.9],
		[Vector2(HeartlandLayout.RACK_POS.x, HeartlandLayout.RACK_POS.z), 0.8],
	]


static func new_state(pos: Vector3, now: float) -> Dictionary:
	return {"pos": Vector3(pos.x, 0.0, pos.z), "credit": 0.0, "last": now, "last_n": 0}


## A new connection: same position, fresh input numbering and credit.
static func reconnect(state: Dictionary, now: float) -> void:
	state["credit"] = 0.0
	state["last"] = now
	state["last_n"] = 0


## -> {"ok", "reason", "pos", "moved"}
static func step(state: Dictionary, n: int, dir: Vector2, ms: int, now: float) -> Dictionary:
	var out := {"ok": false, "reason": "", "pos": state["pos"], "moved": 0.0}
	if n <= int(state["last_n"]):
		out["reason"] = "StaleMove"
		return out
	if not (is_finite(dir.x) and is_finite(dir.y)) or dir.length() > 1.001 or ms < 1 or ms > Protocol.MAX_MOVE_MS:
		out["reason"] = "BadMove"
		return out
	state["last_n"] = n
	var elapsed := maxf(0.0, now - float(state["last"]))
	state["last"] = now
	state["credit"] = minf(MAX_CREDIT, float(state["credit"]) + elapsed)
	var dt := minf(ms / 1000.0, float(state["credit"]))
	if dt <= 0.0005:
		out["reason"] = "TooFast"           # no time has passed: nothing to spend
		return out
	state["credit"] = float(state["credit"]) - dt
	var from: Vector3 = state["pos"]
	state["pos"] = advance(from, dir, dt)
	out["ok"] = true
	out["pos"] = state["pos"]
	out["moved"] = from.distance_to(state["pos"])
	return out


## The pure motion rule: walk from `from` along `dir` for `dt` seconds, with colliders and
## bounds. The server is the only authority; the client uses the same rule to PREDICT.
static func advance(from: Vector3, dir: Vector2, dt: float) -> Vector3:
	var d := dir.normalized() * minf(dir.length(), 1.0) if dir.length() > 0.0 else Vector2.ZERO
	var total := d * WALK_SPEED * dt
	# Sub-steps no longer than MAX_SUBSTEP (< the smallest collider radius + player radius),
	# each resolved against the colliders, so a step can never end past a collider's centre
	# and be pushed out the far side (tunnelling; found in review 2026-12-20).
	var steps := maxi(1, ceili(total.length() / MAX_SUBSTEP))
	var p := Vector2(from.x, from.z)
	for i in steps:
		var prev := p
		p += total / steps
		p.x = clampf(p.x, -BOUND, BOUND)
		p.y = clampf(p.y, -BOUND, BOUND)
		for c in colliders():
			var min_d: float = c[1] + PLAYER_RADIUS
			var off: Vector2 = p - c[0]
			if off.length() < min_d:
				var back: Vector2 = prev - c[0]
				var nrm: Vector2 = off.normalized() if off.length() > 0.0001 else (back.normalized() if back.length() > 0.0001 else Vector2(1, 0))
				p = c[0] + nrm * min_d
	return Vector3(p.x, 0.0, p.y)
