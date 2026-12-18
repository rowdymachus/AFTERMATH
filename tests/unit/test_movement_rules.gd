extends UnitTest
## Port of Roblox MovementRulesTests M1-M15 (milestone 4) to metres, with the Godot
## character's real values: walk 4.5 m/s, gravity 9.8, jump height
## JUMP_VELOCITY^2 / 2g ~ 1.03 m, 10 Hz samples. Distances scaled ~0.28 m/stud.

const G := 9.8
const WALK := 4.5
const DT := 0.1
var JUMP: float = PlayerController.JUMP_VELOCITY * PlayerController.JUMP_VELOCITY / (2.0 * G)
var C: Dictionary = MovementRules.CONFIG

var _t := 0.0
var _pos := Vector3.ZERO


func _fresh(pos: Vector3 = Vector3(0, 1, 0)) -> Dictionary:
	var s := MovementRules.new_state(pos, 0.0)
	_t = 0.0
	_pos = pos
	while _t < C["spawn_grace_seconds"] + 1.5:
		_t += DT
		MovementRules.step(s, _sample(pos, true, WALK))
	return s


func _sample(pos: Vector3, grounded: bool, walk: float) -> Dictionary:
	return {"pos": pos, "t": _t, "grounded": grounded, "walk_speed": walk, "jump_height": JUMP, "gravity": G}


func _step(s: Dictionary, pos: Vector3, grounded: bool = true, dt: float = DT, walk: float = WALK) -> String:
	_t += dt
	_pos = pos
	return MovementRules.step(s, _sample(pos, grounded, walk))["verdict"]


func _only(list: Array, allowed: Array, label: String) -> void:
	for i in list.size():
		check(list[i] in allowed, "%s: sample %d was %s" % [label, i, list[i]])


func _plausible(s: Variant) -> Dictionary:
	return MovementRules.is_plausible(s, _t)


func test_m01_normal_walking_is_ok() -> bool:
	var s := _fresh()
	var v: Array = []
	for i in 50:
		v.append(_step(s, _pos + Vector3(WALK * DT, 0, 0)))
	_only(v, ["Ok"], "walk")
	check(_plausible(s)["ok"])
	return true


func test_m02_high_but_legitimate_speeds_are_ok() -> bool:
	var s := _fresh()
	var v: Array = []
	for i in 30:
		v.append(_step(s, _pos + Vector3(WALK * 1.2 * DT, 0, 0)))
	for i in 30: # a deliberate sprint: walk speed 6.7, moving at 6.7
		v.append(_step(s, _pos + Vector3(0, 0, 6.7 * DT), true, DT, 6.7))
	_only(v, ["Ok"], "fast")
	check(_plausible(s)["ok"])
	return true


func test_m03_jumping_and_landing_is_ok() -> bool:
	var s := _fresh()
	var v: Array = []
	var v0 := sqrt(2.0 * G * JUMP)
	for j in 5:
		var y0 := _pos.y
		var tt := 0.0
		while true:
			tt += DT
			var y := maxf(y0, y0 + v0 * tt - 0.5 * G * tt * tt)
			var landed := y <= y0
			v.append(_step(s, Vector3(_pos.x + WALK * DT, y, _pos.z), landed))
			if landed:
				break
		v.append(_step(s, _pos + Vector3(WALK * DT, 0, 0)))
	_only(v, ["Ok"], "jumps")
	check(_plausible(s)["ok"])
	return true


func test_m04_normal_fall_is_ok() -> bool:
	var s := _fresh(Vector3(0, 29, 0)) # 28 m cliff
	var v: Array = []
	var y0 := _pos.y
	var tt := 0.0
	while true:
		tt += DT
		var y := maxf(1.0, y0 - 0.5 * G * tt * tt)
		v.append(_step(s, Vector3(_pos.x + WALK * DT, y, 0), y <= 1.0))
		if y <= 1.0:
			break
	_only(v, ["Ok"], "fall")
	check(_plausible(s)["ok"])
	return true


func test_m05_horizontal_teleport() -> bool:
	var s := _fresh()
	check_eq(_step(s, _pos + Vector3(16.8, 0, 0)), "Violation", "16.8 m:")
	var p := _plausible(s)
	check(not p["ok"] and p["reason"] == "RecentViolation", str(p))
	var s2 := _fresh()
	check_eq(_step(s2, _pos + Vector3(7.8, 0, 0)), "Suspect", "7.8 m:")
	check(_plausible(s2)["ok"], "one Suspect must not block actions")
	return true


func test_m06_upward_teleport_is_a_violation() -> bool:
	var s := _fresh()
	check_eq(_step(s, _pos + Vector3(0, 7, 0), false), "Violation")
	return true


func test_m07_abnormal_downward() -> bool:
	var s := _fresh(Vector3(0, 29, 0))
	check_eq(_step(s, _pos - Vector3(0, 14, 0), false), "Violation", "instant 14 m drop:")
	var s2 := _fresh(Vector3(0, 113, 0))
	var y0 := _pos.y
	var tt := 0.0
	var worst := "Ok"
	while true:
		tt += DT
		var y := maxf(1.0, y0 - 1.5 * G * tt * tt) # three times real gravity
		if _step(s2, Vector3(0, y, 0), y <= 1.0) == "Violation":
			worst = "Violation"
		if y <= 1.0 or worst == "Violation":
			break
	check_eq(worst, "Violation", "3x gravity fall:")
	return true


func test_m08_skip_and_gap() -> bool:
	var s := _fresh()
	var last_t: float = s["last_t"]
	check_eq(_step(s, _pos + Vector3(0.014, 0, 0), true, 0.005), "Skip")
	check_eq(s["last_t"], last_t, "skip changes nothing:")
	check_eq(_step(s, _pos + Vector3(28, 0, 0), true, 3.0), "Gap", "3 s gap with a jump:")
	var p := _plausible(s)
	check(not p["ok"] and p["reason"] == "Gap", str(p))
	check_eq(_step(s, _pos + Vector3(0.45, 0, 0)), "Ok")
	check(_plausible(s)["ok"], "after one clean sample")
	return true


func test_m09_invalid_stale_inactive() -> bool:
	var s := _fresh()
	var last: Vector3 = s["last_pos"]
	for bad in [Vector3(NAN, 1, 0), Vector3(INF, 1, 0), Vector3(0, -INF, 0), Vector3(2e6, 1, 0)]:
		check_eq(_step(s, bad), "Invalid")
	check_eq(s["last_pos"], last, "invalid sample changed state:")
	check_eq(MovementRules.step(s, {"pos": "x", "t": _t + 1})["verdict"], "Invalid", "non-vector:")
	var p := MovementRules.is_plausible(s, _t + C["stale_seconds"] + 0.1)
	check(not p["ok"] and p["reason"] == "Stale", str(p))
	check_eq(MovementRules.is_plausible(null, _t)["reason"], "Inactive")
	return true


func test_m10_reset_keeps_flag() -> bool:
	var s := _fresh()
	for i in 3:
		_step(s, _pos + Vector3(16.8, 0, 0))
		_step(s, _pos)
	check_eq(_plausible(s)["reason"], "Flagged")
	MovementRules.reset(s, Vector3(140, 1, 140), _t, C["spawn_grace_seconds"])
	_pos = Vector3(140, 1, 140)
	check_eq(_plausible(s)["reason"], "Grace")
	check_eq(_step(s, _pos + Vector3(0, 11, 0), false), "Grace", "spawn settling not judged:")
	while _t < s["grace_until"]:
		_step(s, Vector3(140, 1, 140))
	_step(s, Vector3(140, 1, 140))
	check_eq(_plausible(s)["reason"], "Flagged", "reset must not clear a flag:")
	while _t < s["flagged_until"] + 0.2:
		_step(s, _pos)
	check(_plausible(s)["ok"], "after the flag lock ends")
	return true


func test_m11_inactive() -> bool:
	var s := _fresh()
	MovementRules.deactivate(s)
	check_eq(_plausible(s)["reason"], "Inactive")
	check_eq(_step(s, _pos), "Inactive")
	return true


func test_m12_lag_stalls_never_violate_or_block() -> bool:
	var s := _fresh()
	var v: Array = []
	for i in 8:
		v.append(_step(s, _pos))
	v.append(_step(s, _pos + Vector3(WALK * 0.9, 0, 0)))
	for i in 10:
		v.append(_step(s, _pos + Vector3(WALK * DT, 0, 0)))
	_only(v, ["Ok", "Suspect"], "ground stall")
	check(_plausible(s)["ok"], "ground stall blocked actions")
	var s2 := _fresh(Vector3(0, 57, 0))
	var y0 := _pos.y
	var tt := 0.0
	var l: Array = []
	for i in 6:
		tt += DT
		l.append(_step(s2, Vector3(0, y0 - 0.5 * G * tt * tt, 0), false))
	var stall_y := _pos.y
	for i in 4:
		tt += DT
		l.append(_step(s2, Vector3(0, stall_y, 0), false))
	tt += DT
	l.append(_step(s2, Vector3(0, maxf(1.0, y0 - 0.5 * G * tt * tt), 0), false))
	_only(l, ["Ok", "Suspect"], "air stall")
	return true


func test_m13_flagged_once_and_rate_limited_log() -> bool:
	var s := _fresh()
	var flagged := 0
	for i in 5:
		_t += DT
		_pos += Vector3(16.8, 0, 0)
		var r := MovementRules.step(s, _sample(_pos, true, WALK))
		check_eq(r["verdict"], "Violation")
		if r["info"]["flagged_now"]:
			flagged += 1
	check_eq(flagged, 1, "flagged events:")
	var first := MovementRules.take_log_line(s, _t)
	check("violation=5" in first, first)
	_step(s, _pos + Vector3(16.8, 0, 0))
	check_eq(MovementRules.take_log_line(s, _t), "", "suppressed inside the interval:")
	var later := MovementRules.take_log_line(s, _t + C["log_interval_seconds"])
	check("violation=1" in later, later)
	check_eq(MovementRules.take_log_line(s, _t + C["log_interval_seconds"] * 3), "", "nothing new:")
	return true


func test_m14_irregular_intervals_ok() -> bool:
	var s := _fresh()
	var v: Array = []
	for r in 6:
		for dt in [0.03, 0.25, 0.6, 0.03, 0.03, 0.25]:
			v.append(_step(s, _pos + Vector3(WALK * dt, 0, 0), true, dt))
	_only(v, ["Ok"], "irregular")
	check(_plausible(s)["ok"])
	return true


func test_m15_correction_goes_back_before_the_jump() -> bool:
	var s := _fresh()
	var start := _pos
	check_eq(_step(s, start + Vector3(0, 0, -5.6)), "Ok", "half-way sample:")
	check_eq(_step(s, start + Vector3(0, 0, -12.6)), "Violation", "rest of the jump:")
	check(s["trusted_pos"].distance_to(start) < 0.01, "trusted after violation = %s" % str(s["trusted_pos"]))
	for i in 3:
		MovementRules.rebase_after_correction(s, s["trusted_pos"], _t)
		_pos = s["trusted_pos"]
		_step(s, _pos + Vector3(0, 0, -5.6))
		_step(s, _pos + Vector3(0, 0, -7))
	check(s["trusted_pos"].distance_to(start) < 0.01, "creeping: trusted moved to %s" % str(s["trusted_pos"]))
	return true
