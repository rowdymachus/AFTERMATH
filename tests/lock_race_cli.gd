extends SceneTree
## Real-process helper for tests/lock_race.sh. Args after "--":
##   race   <dir> <start unix> <name>  wait for start, try once, hold a win 3 s, release
##   hostid                            print this machine's lock host id
##   hold   <dir> <name>               take the lock, print HELD, hold 20 s, release
##   writer <dir> <name>               take the lock, save 8 planks; then save 4 planks +
##                                     1 wall but FREEZE 8 s right before the player file;
##                                     print SAVED and exit WITHOUT releasing (like a crash)
##   checker <dir> <name>              try the lock; if won, load and print the state

const WALL := {"type": "plank_wall", "x": 1.0, "y": 0.0, "z": 0.0, "r": 0, "h": 2.4}


func _state(planks: int, walls: int) -> Dictionary:
	var s := SaveSchema.create_template()
	SaveSchema.normalize(s, 1)
	if planks > 0:
		InventoryRules.add(s["inventory"], "plank", planks)
	for i in walls:
		s["structures"].append(WALL.duplicate())
	return s


func _now() -> int:
	return int(Time.get_unix_time_from_system())


func _initialize() -> void:
	StoreAuthority.claim("server") # each contender plays a server process
	var a := OS.get_cmdline_user_args()
	match a[0]:
		"hostid":
			print("HOSTID ", SplitSaveStore.host_id())
		"race":
			var start := float(a[2])
			while Time.get_unix_time_from_system() < start:
				OS.delay_usec(200)
			var st := SplitSaveStore.new(a[1])
			var r := st.acquire_lock(a[3], _now())
			print("RACE %s %s %s %s" % [a[3], "WON" if r["ok"] else "LOST", r.get("reason", ""), r.get("why", "")])
			if r["ok"]:
				OS.delay_msec(3000)
				print("RACE %s still_holds=%s" % [a[3], st.holds_lock()])
				st.release_lock()
		"hold":
			var st := SplitSaveStore.new(a[1])
			var r := st.acquire_lock(a[2], _now())
			print("HOLD %s %s" % [a[2], "HELD" if r["ok"] else "LOST"])
			for i in 200:
				OS.delay_msec(100)
			print("HOLD %s still_holds=%s" % [a[2], st.holds_lock()])
			st.release_lock()
		"writer":
			var st := SplitSaveStore.new(a[1])
			if not st.acquire_lock(a[2], _now())["ok"]:
				print("WRITER LOST")
				quit(1)
				return
			st.save(_state(8, 0), _now())
			st.before_file_write = func(base: String) -> void:
				if base.begins_with("player_"):
					print("WRITER frozen_mid_write")
					OS.delay_msec(8000)
			var r := st.save(_state(4, 1), _now())
			print("WRITER SAVED ok=%s" % r["ok"])
			# exit without release_lock(): the lock stays, its process is gone
		"checker":
			var st := SplitSaveStore.new(a[1])
			var r := st.acquire_lock(a[2], _now())
			if not r["ok"]:
				print("CHECK %s LOST %s" % [a[2], r.get("why", r.get("reason", ""))])
			else:
				var l := st.load_save(_now())
				if l["ok"]:
					var d: Dictionary = l["data"]
					print("CHECK %s WON took_over=%s state=%d planks %d walls" % [a[2], r.get("took_over", false),
						InventoryRules.count(d["inventory"], "plank"), d["structures"].size()])
				else:
					print("CHECK %s WON load_refused %s" % [a[2], l["reason"]])
				st.release_lock()
	quit(0)
