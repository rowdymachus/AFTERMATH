class_name MovementRules
extends RefCounted
## Movement sanity (port of the Roblox MovementRules, M4 core only; plan v1
## correction 6: "speed/teleport sanity only"). Pure: arithmetic on samples the
## trusted world side observes. No nodes, no physics queries.
##
## Per sample:
##   * Horizontal: a distance budget refilled at H_FACTOR x max(walk_speed, MIN_H_SPEED),
##     capped at ~1 s worth + slack. Lag stalls followed by catch-up are paid from it.
##   * Upward: a separate budget refilled at UP_SPEED, capped at ~1.25 x jump height.
##   * Downward: the drop since the last grounded/rising sample must fit
##     slack + v0*t + g*t^2/2 (free fall).
##   * Over budget by <= VIOLATION_EXCESS -> "Suspect"; more -> "Violation".
##   * Too-close samples -> "Skip"; long gaps -> "Gap" (re-base, no judgement);
##     NaN/inf/huge -> "Invalid"; spawn/teleport grace -> "Grace".
## Per player: Suspects feed a decaying score; a Violation locks actions briefly;
## CONFIRM_VIOLATIONS within CONFIRM_WINDOW = "Flagged". Nothing here punishes.
##
## Not ported (deferred with the G3 specs): path integrity / noclip (M5) and
## hover / flight (M6). Units: metres and seconds. Roblox values were converted at
## ~0.28 m/stud (walk 16 studs/s ~ 4.5 m/s) so every ratio of the M4 tests holds.
##
## Single-player note: this is architecture for G3 (the same rules will run in the
## server process). Locally it only refuses actions right after an impossible move
## and puts the character back; it is not anti-cheat.

const CONFIG: Dictionary = {
	"min_sample_gap": 0.02,      # closer samples are skipped
	"max_sample_gap": 1.0,       # longer gaps (hitch) re-base without judging
	"stale_seconds": 0.5,        # no fresh sample for this long = not plausible
	"h_factor": 1.25,            # allowed speed = factor x max(walk_speed, min_h_speed)
	"min_h_speed": 4.5,
	"h_burst_seconds": 1.0,      # budget cap: this many seconds of allowed speed...
	"h_slack": 0.85,             # ...plus this
	"up_speed": 5.6,             # upward budget refill (slopes, repeated jumps)
	"up_burst_jump_factor": 1.25,
	"up_slack": 0.85,
	"down_initial_speed": 2.8,   # free-fall bound: slack + v0*t + g*t^2/2
	"down_slack": 1.1,
	"violation_excess": 2.25,    # over budget by more than this = Violation (else Suspect)
	"violation_lock_seconds": 3.0,
	"suspicion_decay_seconds": 2.0,
	"suspicion_block_score": 4,
	"confirm_violations": 3,
	"confirm_window_seconds": 30.0,
	"flag_lock_seconds": 15.0,
	"spawn_grace_seconds": 1.5,
	"correct_on_violation": true,
	"correct_min_distance": 2.8, # only move the character back if it is this far away
	"correct_lookback_seconds": 0.3,
	"trusted_history_seconds": 1.0,
	"log_interval_seconds": 10.0,
	"max_coord": 1.0e6,
}


static func _finite_vec(v: Variant, cfg: Dictionary) -> bool:
	if typeof(v) != TYPE_VECTOR3:
		return false
	for n in [v.x, v.y, v.z]:
		if not is_finite(n) or absf(n) > cfg["max_coord"]:
			return false
	return true


static func new_state(pos: Vector3, now: float, cfg: Dictionary = CONFIG) -> Dictionary:
	return {
		"active": true,
		"last_pos": pos, "last_t": now,
		"trusted_pos": pos, "trusted_t": now,
		"trusted_history": [{"t": now, "pos": pos}],
		"h_budget": INF, "u_budget": INF,
		"fall_start_y": pos.y, "fall_start_t": now,
		"grace_until": now + cfg["spawn_grace_seconds"],
		"gap_pending": false,
		"score": 0, "score_t": now,
		"last_violation_t": -INF,
		"violation_times": [],
		"flagged_until": -INF,
		"last_sample_t": now,
		"counts": {},
		"pending": {"suspect": 0, "violation": 0, "flagged": 0, "max_excess": 0.0},
		"last_log_t": -INF,
	}


static func _bump(state: Dictionary, key: String) -> void:
	state["counts"][key] = state["counts"].get(key, 0) + 1


static func _remember(state: Dictionary, pos: Vector3, t: float, cfg: Dictionary) -> void:
	var h: Array = state["trusted_history"]
	h.append({"t": t, "pos": pos})
	while h.size() > 1 and t - h[0]["t"] > cfg["trusted_history_seconds"]:
		h.pop_front()


## Where to put a character back after a Violation: the newest trusted position at
## least CORRECT_LOOKBACK old (samples just before a teleport can be part of it).
static func correction_target(state: Dictionary, now: float, cfg: Dictionary = CONFIG) -> Vector3:
	var h: Array = state["trusted_history"]
	if h.is_empty():
		return state["trusted_pos"]
	var best: Dictionary = h[0]
	for e in h:
		if now - e["t"] >= cfg["correct_lookback_seconds"]:
			best = e
	return best["pos"]


static func _decay(state: Dictionary, now: float, cfg: Dictionary) -> void:
	var steps := int(floorf((now - state["score_t"]) / cfg["suspicion_decay_seconds"]))
	if steps > 0:
		state["score"] = maxi(0, state["score"] - steps)
		state["score_t"] += steps * cfg["suspicion_decay_seconds"]


static func _record_violation(state: Dictionary, t: float, cfg: Dictionary) -> bool:
	state["score"] += 3
	state["last_violation_t"] = t
	var recent: Array = []
	for vt in state["violation_times"]:
		if t - vt <= cfg["confirm_window_seconds"]:
			recent.append(vt)
	recent.append(t)
	state["violation_times"] = recent
	if recent.size() >= cfg["confirm_violations"] and t >= state["flagged_until"]:
		state["flagged_until"] = t + cfg["flag_lock_seconds"]
		state["pending"]["flagged"] += 1
		return true
	return false


## sample: {"pos": Vector3, "t": float, "grounded": bool, "walk_speed": float,
##          "jump_height": float, "gravity": float}
## Returns {"verdict": String, "info": Dictionary}.
static func step(state: Dictionary, sample: Dictionary, cfg: Dictionary = CONFIG) -> Dictionary:
	if not state["active"]:
		return {"verdict": "Inactive", "info": {}}
	var t_v: Variant = sample.get("t")
	if not _finite_vec(sample.get("pos"), cfg) or not ((typeof(t_v) == TYPE_FLOAT or typeof(t_v) == TYPE_INT) and is_finite(t_v)):
		_bump(state, "Invalid")
		return {"verdict": "Invalid", "info": {}}
	var t: float = t_v
	var pos: Vector3 = sample["pos"]
	var dt: float = t - state["last_t"]
	if dt < cfg["min_sample_gap"]:
		_bump(state, "Skip")
		return {"verdict": "Skip", "info": {}}
	_decay(state, t, cfg)

	if dt > cfg["max_sample_gap"]:
		state["last_pos"] = pos
		state["last_t"] = t
		state["fall_start_y"] = pos.y
		state["fall_start_t"] = t
		state["h_budget"] = INF
		state["u_budget"] = INF
		state["gap_pending"] = true
		state["last_sample_t"] = t
		_bump(state, "Gap")
		return {"verdict": "Gap", "info": {}}

	if t < state["grace_until"]:
		state["last_pos"] = pos
		state["last_t"] = t
		state["trusted_pos"] = pos
		state["trusted_t"] = t
		state["fall_start_y"] = pos.y
		state["fall_start_t"] = t
		state["h_budget"] = INF
		state["u_budget"] = INF
		state["last_sample_t"] = t
		_bump(state, "Grace")
		return {"verdict": "Grace", "info": {}}

	var walk: float = float(sample.get("walk_speed", 0.0))
	var jump: float = float(sample.get("jump_height", 0.0))
	var g: float = float(sample.get("gravity", 9.8))
	var h_speed: float = maxf(walk, cfg["min_h_speed"]) * cfg["h_factor"]
	var h_cap: float = h_speed * cfg["h_burst_seconds"] + cfg["h_slack"]
	var u_cap: float = maxf(jump, 0.0) * cfg["up_burst_jump_factor"] + cfg["up_slack"]
	state["h_budget"] = minf(h_cap, state["h_budget"] + h_speed * dt)
	state["u_budget"] = minf(u_cap, state["u_budget"] + cfg["up_speed"] * dt)

	var delta: Vector3 = pos - state["last_pos"]
	var horizontal := Vector2(delta.x, delta.z).length()
	var up := maxf(delta.y, 0.0)
	var h_excess: float = horizontal - state["h_budget"]
	var u_excess: float = up - state["u_budget"]
	var fall_t: float = t - state["fall_start_t"]
	var drop: float = state["fall_start_y"] - pos.y
	var allowed_drop: float = cfg["down_slack"] + cfg["down_initial_speed"] * fall_t + 0.5 * g * fall_t * fall_t
	var d_excess: float = (drop - allowed_drop) if delta.y < 0.0 else 0.0
	var excess := maxf(maxf(h_excess, u_excess), maxf(d_excess, 0.0))
	var info := {"dt": dt, "horizontal": horizontal, "up": up, "drop": maxf(drop, 0.0), "excess": excess, "flagged_now": false}
	state["last_sample_t"] = t

	if excess > cfg["violation_excess"]:
		info["flagged_now"] = _record_violation(state, t, cfg)
		var back := correction_target(state, t, cfg)
		state["trusted_pos"] = back
		state["trusted_t"] = t
		state["trusted_history"] = [{"t": t, "pos": back}]
		state["last_pos"] = pos
		state["last_t"] = t
		state["fall_start_y"] = pos.y
		state["fall_start_t"] = t
		state["h_budget"] = 0.0
		state["u_budget"] = 0.0
		state["pending"]["violation"] += 1
		state["pending"]["max_excess"] = maxf(state["pending"]["max_excess"], excess)
		_bump(state, "Violation")
		return {"verdict": "Violation", "info": info}

	state["h_budget"] = maxf(0.0, state["h_budget"] - horizontal)
	state["u_budget"] = maxf(0.0, state["u_budget"] - up)
	state["last_pos"] = pos
	state["last_t"] = t
	if bool(sample.get("grounded", false)) or delta.y > 0.015:
		state["fall_start_y"] = pos.y
		state["fall_start_t"] = t

	if excess > 0.0:
		state["score"] += 1
		state["pending"]["suspect"] += 1
		state["pending"]["max_excess"] = maxf(state["pending"]["max_excess"], excess)
		_bump(state, "Suspect")
		return {"verdict": "Suspect", "info": info}

	state["trusted_pos"] = pos
	state["trusted_t"] = t
	_remember(state, pos, t, cfg)
	state["gap_pending"] = false
	_bump(state, "Ok")
	return {"verdict": "Ok", "info": info}


## After the world side moved the character back to its trusted position.
static func rebase_after_correction(state: Dictionary, pos: Vector3, now: float) -> void:
	state["last_pos"] = pos
	state["last_t"] = now
	state["fall_start_y"] = pos.y
	state["fall_start_t"] = now
	state["last_sample_t"] = now


## Respawn / deliberate teleport: new baseline + grace. Violations, flag and score are kept.
static func reset(state: Dictionary, pos: Vector3, now: float, grace_seconds: float) -> void:
	state["active"] = true
	state["last_pos"] = pos
	state["last_t"] = now
	state["trusted_pos"] = pos
	state["trusted_t"] = now
	state["trusted_history"] = [{"t": now, "pos": pos}]
	state["h_budget"] = INF
	state["u_budget"] = INF
	state["fall_start_y"] = pos.y
	state["fall_start_t"] = now
	state["grace_until"] = now + grace_seconds
	state["gap_pending"] = false
	state["last_sample_t"] = now


static func deactivate(state: Dictionary) -> void:
	state["active"] = false


## Synchronous answer for actions: {"ok": bool, "reason": String}.
static func is_plausible(state: Variant, now: float, cfg: Dictionary = CONFIG) -> Dictionary:
	if typeof(state) != TYPE_DICTIONARY or not state.get("active", false):
		return {"ok": false, "reason": "Inactive"}
	if now < state["grace_until"]:
		return {"ok": false, "reason": "Grace"}
	if now - state["last_sample_t"] > cfg["stale_seconds"]:
		return {"ok": false, "reason": "Stale"}
	if state["gap_pending"]:
		return {"ok": false, "reason": "Gap"}
	if now < state["flagged_until"]:
		return {"ok": false, "reason": "Flagged"}
	if now - state["last_violation_t"] < cfg["violation_lock_seconds"]:
		return {"ok": false, "reason": "RecentViolation"}
	var steps := int(floorf((now - state["score_t"]) / cfg["suspicion_decay_seconds"]))
	if maxi(0, state["score"] - maxi(steps, 0)) >= cfg["suspicion_block_score"]:
		return {"ok": false, "reason": "Suspicious"}
	return {"ok": true, "reason": ""}


## Rate-limited summary line, or "" when there is nothing new or it is too soon.
static func take_log_line(state: Dictionary, now: float, cfg: Dictionary = CONFIG) -> String:
	var p: Dictionary = state["pending"]
	if p["suspect"] + p["violation"] + p["flagged"] == 0:
		return ""
	if now - state["last_log_t"] < cfg["log_interval_seconds"]:
		return ""
	var line := "suspect=%d violation=%d flagged=%d maxExcess=%.1f" % [p["suspect"], p["violation"], p["flagged"], p["max_excess"]]
	state["last_log_t"] = now
	state["pending"] = {"suspect": 0, "violation": 0, "flagged": 0, "max_excess": 0.0}
	return line
