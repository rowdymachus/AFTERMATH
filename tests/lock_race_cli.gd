extends SceneTree
## One contender in a lock race between REAL processes (run by tests/lock_race.sh).
## Args after "--": <world dir (absolute)> <start unix time> <name>
## Waits until the start time, tries to take the world lock once, prints the result,
## holds a won lock for 3 s (so late starters see it held), then releases and quits.

func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	var dir: String = a[0]
	var start := float(a[1])
	var who: String = a[2]
	while Time.get_unix_time_from_system() < start:
		OS.delay_usec(200)
	var st := SplitSaveStore.new(dir)
	var r := st.acquire_lock(who, int(Time.get_unix_time_from_system()))
	print("RACE %s %s %s" % [who, "WON" if r["ok"] else "LOST", r.get("reason", "")])
	if r["ok"]:
		OS.delay_msec(3000)
		print("RACE %s still_holds=%s" % [who, st.holds_lock()])
		st.release_lock()
	quit(0)
