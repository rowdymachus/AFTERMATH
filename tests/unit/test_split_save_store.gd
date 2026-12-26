extends UnitTest
## G3.0 save split: world file + per-player file, journal commit, world lock, G2 migration.
## Real filesystem under user://test_saves/. Crashes are simulated with the store's hook.
## Conservation check used throughout: planks + 4 x walls is the same before and after
## (placing a wall costs 4 planks), so no crash order may duplicate or lose materials.

const NOW := 1_800_000_000
const WALL := {"type": "plank_wall", "x": 1.0, "y": 0.0, "z": 0.0, "r": 0, "h": 2.4}


func _dir() -> String:
	var d := "user://test_saves/x_%d_%d" % [Time.get_ticks_usec(), randi()]
	DirAccess.make_dir_recursive_absolute(d)
	return d


func _cleanup(d: String) -> void:
	for f in DirAccess.get_files_at(d):
		DirAccess.remove_absolute(d.path_join(f))
	DirAccess.remove_absolute(d)


func _state(planks: int, walls: int) -> Dictionary:
	var s := SaveSchema.create_template()
	SaveSchema.normalize(s, NOW)
	if planks > 0:
		InventoryRules.add(s["inventory"], "plank", planks)
	for i in walls:
		var w: Dictionary = WALL.duplicate()
		w["x"] = 1.0 + 4.0 * i
		s["structures"].append(w)
	return s


func _store(d: String, who: String = "server_a") -> SplitSaveStore:
	var st := SplitSaveStore.new(d)
	check(st.acquire_lock(who, NOW)["ok"], "lock for %s" % who)
	return st


func _summary(r: Dictionary) -> String:
	if not r["ok"]:
		return "refused"
	var d: Dictionary = r["data"]
	return "%d planks, %d walls" % [InventoryRules.count(d["inventory"], "plank"), d["structures"].size()]


func _conserved(r: Dictionary) -> bool:
	var d: Dictionary = r["data"]
	return InventoryRules.count(d["inventory"], "plank") + 4 * d["structures"].size() == 8


func test_x01_split_and_join_are_inverse() -> bool:
	var s := _state(8, 2)
	s["resources"]["oak_1"] = {"remaining": 1, "regrow_at": 0}
	s["quarantine"] = [{"field": "inventory[2]", "value": 1, "reason": "x", "at": 0}, {"field": "structures[0]", "value": 2, "reason": "y", "at": 0}]
	var parts := SplitSaveStore.split(s, "local")
	check_eq(parts["world"]["inventory"], [], "world has no inventory:")
	check_eq(parts["player"]["structures"], [], "player has no structures:")
	check_eq(parts["player"]["quarantine"].size(), 1, "inventory quarantine goes with the player:")
	check_eq(SaveSchema.check_invariants(parts["world"]), "")
	check_eq(SaveSchema.check_invariants(parts["player"]), "")
	var back := SplitSaveStore.join(parts["world"], parts["player"])
	for k in ["inventory", "structures", "resources", "schema_version", "created_at"]:
		check_eq(JSON.stringify(back[k]), JSON.stringify(s[k]), "%s:" % k)
	check_eq(back["quarantine"].size(), 2)
	return true


func test_x02_save_and_load_round_trip() -> bool:
	var d := _dir()
	var st := _store(d)
	check(st.save(_state(4, 1))["ok"])
	var files: Array = Array(DirAccess.get_files_at(d))
	check("world.json" in files and "player_local.json" in files and not "journal.json" in files, str(files))
	var r := st.load_save(NOW)
	check_eq(r["source"], "files")
	check_eq(_summary(r), "4 planks, 1 walls")
	st.release_lock()
	_cleanup_all(d)
	return true


func test_x03_single_writer_lock() -> bool:
	var d := _dir()
	var a := _store(d, "server_a")
	var b := SplitSaveStore.new(d)          # real liveness check: a's process (this one) is alive
	var rb := b.acquire_lock("server_b", NOW + 5)
	check(not rb["ok"] and rb["reason"] == "LockedByOther" and rb["why"] == "Alive", str(rb))
	check(not b.save(_state(8, 0), NOW + 5)["ok"], "no lock, no save")
	check(not b.load_save(NOW + 5)["ok"], "no lock, no load")
	# a frozen holder: no heartbeat for a day. Still alive -> never taken over.
	var day := b.acquire_lock("server_b", NOW + 86400)
	check(not day["ok"] and day["why"] == "Alive", "heartbeat age never decides: %s" % str(day))
	check(a.acquire_lock("server_a", NOW + 6)["ok"], "the holder re-acquiring is a no-op")
	check(a.heartbeat(NOW + 10), "heartbeat while holding")
	# a's process is gone (crash): now, and only now, b takes over
	b.is_alive = func(_pid: int) -> bool: return false
	var rt := b.acquire_lock("server_b", NOW + 11)
	check(rt["ok"] and rt["took_over"], str(rt))
	check(rt["generation"] > a.generation, "takeover gets a newer generation")
	check(not a.holds_lock() and not a.heartbeat(NOW + 12), "the old token is no longer valid")
	check(not a.save(_state(8, 0), NOW + 12)["ok"], "the old token cannot save")
	check(b.save(_state(4, 1), NOW + 13)["ok"], "new holder saves")
	b.release_lock()
	check(not DirAccess.dir_exists_absolute(d.path_join("world.lock")), "released")
	_cleanup_all(d)
	return true


func _cleanup_all(d: String) -> void:
	for sub in DirAccess.get_directories_at(d):
		for f in DirAccess.get_files_at(d.path_join(sub)):
			DirAccess.remove_absolute(d.path_join(sub).path_join(f))
		DirAccess.remove_absolute(d.path_join(sub))
	_cleanup(d)


func _crash_row(where: String, expect: String) -> void:
	var d := _dir()
	var st := _store(d)
	check(st.save(_state(8, 0))["ok"], "%s: old state" % where)
	st.crash_after = where
	check(not st.save(_state(4, 1))["ok"], "%s: crashed save reports failure" % where)
	# the restarted server: the crashed one never released its lock or commit mutex, so it
	# can take over only once both are stale
	var later := NOW + 1
	var fresh := SplitSaveStore.new(d)
	var early := fresh.acquire_lock("server_a2", NOW + 5)
	check(not early["ok"], "%s: while the crashed holder's process could still exist, its lock is respected" % where)
	fresh.is_alive = func(_pid: int) -> bool: return false   # the crashed process is gone
	check(fresh.acquire_lock("server_a2", later)["ok"], "%s: dead holder's lock taken over" % where)
	var r := fresh.load_save(later)
	check(r["ok"], "%s: load (%s)" % [where, r["reason"]])
	check_eq(_summary(r), expect, "%s:" % where)
	check(_conserved(r), "%s: planks + 4 x walls changed (dupe or loss)" % where)
	check(not FileAccess.file_exists(d.path_join("journal.json")), "%s: journal cleared after load" % where)
	# and the files on disk now agree with each other without any journal
	var again := fresh.load_save(later + 1)
	check_eq(_summary(again), expect, "%s: second load:" % where)
	fresh.release_lock()
	_cleanup_all(d)


func test_x04_crash_after_journal_commit_replays_new_state() -> bool:
	_crash_row("journal", "4 planks, 1 walls")
	return true


func test_x05_crash_between_world_and_player_files_replays() -> bool:
	# on disk right after the crash: world NEW (1 wall), player OLD (8 planks) = a dupe
	# if anyone read the files without the journal. The replay closes it.
	_crash_row("world", "4 planks, 1 walls")
	return true


func test_x06_crash_before_journal_removal_is_idempotent() -> bool:
	_crash_row("player", "4 planks, 1 walls")
	return true


func test_x07_crash_while_writing_the_journal_keeps_old_state() -> bool:
	var d := _dir()
	var st := _store(d)
	st.save(_state(8, 0))
	var f := FileAccess.open(d.path_join("journal.json.tmp"), FileAccess.WRITE)
	f.store_string("{\"v\": 1, \"files\": {\"world\": {\"schema_ver")  # half written
	f.close()
	var r := st.load_save(NOW + 1)
	check_eq(_summary(r), "8 planks, 0 walls")
	check(_conserved(r))
	check("never committed" in str(r["notes"]), str(r["notes"]))
	st.release_lock()
	_cleanup_all(d)
	return true


## Snapshot of every file (and lock-free) in the directory: name -> bytes.
func _snapshot(d: String) -> Dictionary:
	var out := {}
	for f in DirAccess.get_files_at(d):
		out[f] = FileAccess.get_file_as_string(d.path_join(f))
	return out


func test_x08_damaged_journal_fails_closed_and_changes_nothing() -> bool:
	# Each damage kind x each on-disk state the data files can be in when it happens:
	# old (crash right after commit), partial (world new, player old) and new (both written).
	var damages := {
		"malformed": func(_j: String) -> String: return "{not json",
		"truncated": func(j: String) -> String: return j.substr(0, j.length() / 2),
		"empty": func(_j: String) -> String: return "",
		"missing_fields": func(j: String) -> String:
			var o: Dictionary = JSON.parse_string(j)
			o.erase("sha256")
			return JSON.stringify(o),
		"wrong_version": func(j: String) -> String:
			var o: Dictionary = JSON.parse_string(j)
			o["v"] = 99
			return JSON.stringify(o),
		"checksum_mismatch": func(j: String) -> String:
			var o: Dictionary = JSON.parse_string(j)
			o["files_json"] = o["files_json"].replace("\"quantity\":4", "\"quantity\":40")
			return JSON.stringify(o),
		"bad_document": func(j: String) -> String:
			var o: Dictionary = JSON.parse_string(j)
			var files: Dictionary = JSON.parse_string(o["files_json"])
			files["world"]["structures"] = "nope"
			o["files_json"] = JSON.stringify(files)
			o["sha256"] = o["files_json"].sha256_text() # internally consistent, but not a valid save
			return JSON.stringify(o),
	}
	for where in ["journal", "world", "player"]:
		for name in damages:
			var d := _dir()
			var st := _store(d)
			st.save(_state(8, 0), NOW)
			st.crash_after = where
			st.save(_state(4, 1), NOW + 1)
			var path := d.path_join("journal.json")
			var damaged: String = damages[name].call(FileAccess.get_file_as_string(path))
			var f := FileAccess.open(path, FileAccess.WRITE)
			f.store_string(damaged)
			f.close()
			var later := NOW + 2
			var fresh := SplitSaveStore.new(d)
			fresh.is_alive = func(_pid: int) -> bool: return false
			check(fresh.acquire_lock("restarted", later)["ok"], "%s/%s: lock" % [where, name])
			var before := _snapshot(d)
			var r := fresh.load_save(later)
			check(not r["ok"] and "JournalDamaged" in r["reason"], "%s/%s: must refuse, got %s" % [where, name, r.get("reason")])
			check(_snapshot(d) == before, "%s/%s: refusal changed files" % [where, name])
			check(not fresh.diagnose()["journal"].begins_with("intact"), "%s/%s: diagnose reports the damage" % [where, name])
			fresh.release_lock()
			_cleanup_all(d)
	return true


func test_x13_intact_journal_with_valid_checksum_still_replays() -> bool:
	var d := _dir()
	var st := _store(d)
	st.save(_state(8, 0), NOW)
	st.crash_after = "world"
	st.save(_state(4, 1), NOW + 1)
	check(st.read_journal()["ok"], "the journal written by save is intact")
	var later := NOW + 2
	var fresh := SplitSaveStore.new(d)
	fresh.is_alive = func(_pid: int) -> bool: return false
	fresh.acquire_lock("restarted", later)
	var r := fresh.load_save(later)
	check_eq(_summary(r), "4 planks, 1 walls")
	fresh.release_lock()
	_cleanup_all(d)
	return true


func test_x14_owner_frozen_mid_write_cannot_be_taken_over() -> bool:
	# The review's case: the owner is paused INSIDE the actual file-write path (after the
	# journal commit and the world file, right before the player file). While it is
	# paused, another writer tries everything it can. Nothing may land from it, and the
	# owner's save must complete intact when it resumes.
	var d := _dir()
	var a := _store(d, "server_a")
	check(a.save(_state(8, 0), NOW)["ok"])
	var b := SplitSaveStore.new(d)
	var during := {}
	a.before_file_write = func(base: String) -> void:
		if base != "player_local":
			return
		# --- a is frozen here, mid-save ---
		var r := b.acquire_lock("server_b", NOW + 86400)  # a day later: heartbeat long gone
		during["acquire"] = r
		during["save"] = b.save(_state(0, 2), NOW + 86400)
		during["load"] = b.load_save(NOW + 86400)
		during["files_journal"] = FileAccess.file_exists(d.path_join("journal.json"))
	var saved := a.save(_state(4, 1), NOW + 1)
	a.before_file_write = Callable()
	check(not during["acquire"]["ok"] and during["acquire"]["why"] == "Alive", "takeover while frozen refused: %s" % str(during["acquire"]))
	check(not during["save"]["ok"] and not during["load"]["ok"], "no save/load by the other writer while frozen")
	check(during["files_journal"], "the journal was committed when a froze (mid-save)")
	check(saved["ok"], "a's save completes after resuming (%s)" % saved["reason"])
	check_eq(_summary(a.load_save(NOW + 2)), "4 planks, 1 walls", "a's save is the only one that landed:")
	# also the commit mutex: a frozen writer holding it keeps every other writer out
	a.crash_after = "journal"
	a.save(_state(8, 0), NOW + 3)      # leaves world.commit held by a (alive)
	var c := SplitSaveStore.new(d)
	c.is_alive = func(pid: int) -> bool: return pid == OS.get_process_id() # a alive
	check(not c.acquire_lock("server_c", NOW + 4)["ok"], "lock still a's")
	_cleanup_all(d)
	return true


func test_x15_replaced_owner_file_means_lost_lock() -> bool:
	var d := _dir()
	var a := _store(d, "server_a")
	# someone rewrites the owner file (another process's takeover, or a hand edit)
	var f := FileAccess.open(d.path_join("world.lock").path_join("owner.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"name": "intruder", "token": "x", "generation": 999, "heartbeat": NOW}))
	f.close()
	check(not a.holds_lock(), "token mismatch detected")
	check(not a.save(_state(8, 0), NOW + 1)["ok"], "save refused")
	check(not a.heartbeat(NOW + 1), "heartbeat refused (does not overwrite the other owner)")
	check(JSON.parse_string(FileAccess.get_file_as_string(d.path_join("world.lock").path_join("owner.json")))["name"] == "intruder", "other owner's file left alone")
	_cleanup_all(d)
	return true


func test_x09_g2_save_is_migrated_once_and_kept() -> bool:
	var d := _dir()
	check(LocalSaveBackend.new(d).save(_state(4, 1))["ok"], "a G2 save.json")
	var st := _store(d)
	var r := st.load_save(NOW)
	check_eq(r["source"], "migrated")
	check_eq(_summary(r), "4 planks, 1 walls")
	check(FileAccess.file_exists(d.path_join("save.json")), "G2 file kept as a backup")
	check(FileAccess.file_exists(d.path_join("world.json")) and FileAccess.file_exists(d.path_join("player_local.json")))
	var r2 := st.load_save(NOW + 1)
	check_eq(r2["source"], "files", "second load uses the new files:")
	check_eq(_summary(r2), "4 planks, 1 walls")
	st.release_lock()
	_cleanup_all(d)
	return true


func test_x10_broken_g2_save_refuses_and_writes_nothing() -> bool:
	var d := _dir()
	var f := FileAccess.open(d.path_join("save.json"), FileAccess.WRITE)
	f.store_string("{broken")
	f.close()
	var st := _store(d)
	check_eq(_summary(st.load_save(NOW)), "refused")
	check(not FileAccess.file_exists(d.path_join("world.json")), "no world file written")
	check_eq(FileAccess.get_file_as_string(d.path_join("save.json")), "{broken", "original untouched:")
	st.release_lock()
	_cleanup_all(d)
	return true


func test_x11_player_without_world_refuses() -> bool:
	var d := _dir()
	var st := _store(d)
	st.save(_state(8, 0))
	for n in ["world.json", "world.json.bak"]:
		DirAccess.remove_absolute(d.path_join(n))
	var r := st.load_save(NOW)
	check(not r["ok"] and "without a world" in r["reason"], str(r["reason"]))
	st.release_lock()
	_cleanup_all(d)
	return true


func test_x12_invalid_data_never_written() -> bool:
	var d := _dir()
	var st := _store(d)
	st.save(_state(8, 0))
	var bad := _state(8, 0)
	bad["inventory"].append({"item_id": "plank", "quantity": -1})
	check(not st.save(bad)["ok"])
	check_eq(_summary(st.load_save(NOW)), "8 planks, 0 walls")
	check(not FileAccess.file_exists(d.path_join("journal.json")), "no journal for a refused save")
	st.release_lock()
	_cleanup_all(d)
	return true


func test_x16_force_unlock_needs_the_phrase_and_keeps_the_old_lock() -> bool:
	var d := _dir()
	var a := _store(d, "server_a")
	var r := SplitSaveStore.force_unlock(d, "yes")
	check(not r["ok"], "a casual confirmation is refused")
	check(DirAccess.dir_exists_absolute(d.path_join("world.lock")), "lock untouched")
	var live := SplitSaveStore.force_unlock(d, SplitSaveStore.FORCE_PHRASE)
	check(not live["ok"] and live["reason"] == "OwnerAlive", "a live holder is never forced out: %s" % str(live))
	var f := SplitSaveStore.force_unlock(d, SplitSaveStore.FORCE_PHRASE, func(_pid: int) -> bool: return false)
	check(f["ok"] and f["moved"].size() == 1, str(f))
	check(DirAccess.dir_exists_absolute(d.path_join(f["moved"][0])), "old lock kept aside")
	check(not a.holds_lock(), "the forced-out holder knows it lost the lock")
	var b := SplitSaveStore.new(d)
	check(b.acquire_lock("server_b", NOW)["ok"], "world can be opened after manual recovery")
	b.release_lock()
	_cleanup_all(d)
	return true


func test_x17_unknown_or_foreign_owner_is_never_taken_over() -> bool:
	var d := _dir()
	DirAccess.make_dir_absolute(d.path_join("world.lock"))  # created, owner never written
	var b := SplitSaveStore.new(d)
	b.is_alive = func(_pid: int) -> bool: return false
	var r := b.acquire_lock("server_b", NOW)
	check(not r["ok"] and r["why"] == "OwnerUnknown", str(r))
	var f := FileAccess.open(d.path_join("world.lock").path_join("owner.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"name": "laptop", "token": "t", "generation": 1, "host": "another-machine", "pid": 4242, "heartbeat": 0}))
	f.close()
	var r2 := b.acquire_lock("server_b", NOW)
	check(not r2["ok"] and r2["why"] == "OtherMachine", "a lock from another machine cannot be judged: %s" % str(r2))
	_cleanup_all(d)
	return true


## Every file and directory under d (recursively) with its bytes: the "nothing changed" proof.
func _tree(d: String) -> Dictionary:
	var out := {}
	for f in DirAccess.get_files_at(d):
		out[f] = FileAccess.get_file_as_string(d.path_join(f))
	for sub in DirAccess.get_directories_at(d):
		out[sub + "/"] = _tree(d.path_join(sub))
	return out


func _owner(d: String, info: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(d.path_join("world.lock"))
	var f := FileAccess.open(d.path_join("world.lock").path_join("owner.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(info) if not info.has("_raw") else info["_raw"])
	f.close()


func _world_with_data() -> String:
	var d := _dir()
	var st := _store(d, "first")
	st.save(_state(4, 1), NOW)
	st.release_lock()
	return d


func test_x18_ambiguous_owners_refuse_and_change_nothing() -> bool:
	var host := SplitSaveStore.host_id()
	var dead := func(_pid: int) -> bool: return false
	var cases := {
		"malformed_json": [{"_raw": "{owner"}, dead],
		"not_an_object": [{"_raw": "[1,2,3]"}, dead],
		"missing_pid": [{"name": "x", "token": "t", "generation": 1, "host": host}, func(pid: int) -> bool: return pid <= 0],
		"pid_as_text": [{"name": "x", "token": "t", "generation": 1, "host": host, "pid": "1234"}, func(pid: int) -> bool: return pid <= 0],
		"missing_host": [{"name": "x", "token": "t", "generation": 1, "pid": 4242}, dead],
		"other_host": [{"name": "x", "token": "t", "generation": 1, "host": "other-pc", "pid": 4242}, dead],
		# PID reuse: the recorded pid now belongs to an unrelated live process
		"pid_reused": [{"name": "x", "token": "t", "generation": 1, "host": host, "pid": 4242}, func(_pid: int) -> bool: return true],
		# the process table cannot be read (permission, tool missing): the check answers alive
		"inspection_error": [{"name": "x", "token": "t", "generation": 1, "host": host, "pid": 4242}, func(_pid: int) -> bool: return SplitSaveStore.exit_code_alive(-1, 3)],
	}
	for name in cases:
		var d := _world_with_data()
		_owner(d, cases[name][0])
		var before := _tree(d)
		var b := SplitSaveStore.new(d)
		b.is_alive = cases[name][1]
		var r := b.acquire_lock("contender", NOW)
		check(not r["ok"], "%s: must refuse, got %s" % [name, str(r)])
		check(_tree(d) == before, "%s: refusal changed files or lock" % name)
		check(not b.load_save(NOW)["ok"] and not b.save(_state(0, 2), NOW)["ok"], "%s: no load/save" % name)
		check(_tree(d) == before, "%s: load/save attempts changed something" % name)
		_cleanup_all(d)
	return true


func test_x19_owner_replaced_during_the_takeover_decision() -> bool:
	# First look: owner dead. While it is being judged, a new live owner replaces the lock
	# (a real race the process harness found). The takeover must notice and refuse, and the
	# new owner's lock must stay exactly as it is.
	var d := _world_with_data()
	_owner(d, {"name": "dead", "token": "old", "generation": 1, "host": SplitSaveStore.host_id(), "pid": 4242})
	var b := SplitSaveStore.new(d)
	var calls := [0]
	b.is_alive = func(pid: int) -> bool:
		calls[0] += 1
		if calls[0] == 1:
			# the dead owner's lock is replaced by a live one right now
			DirAccess.remove_absolute(d.path_join("world.lock").path_join("owner.json"))
			DirAccess.remove_absolute(d.path_join("world.lock"))
			_owner(d, {"name": "newcomer", "token": "fresh", "generation": 2, "host": SplitSaveStore.host_id(), "pid": OS.get_process_id()})
			return false
		return pid == OS.get_process_id()
	var r := b.acquire_lock("contender", NOW)
	check(not r["ok"] and r.get("why") == "OwnerChanged", "must refuse: %s" % str(r))
	var owner: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(d.path_join("world.lock").path_join("owner.json")))
	check(owner["token"] == "fresh", "the newcomer's lock is untouched")
	check(not DirAccess.dir_exists_absolute(d.path_join("world.lock.takeover")), "takeover mutex released")
	_cleanup_all(d)
	return true


func test_x20_crashed_takeover_mutex_fails_closed_until_manual_recovery() -> bool:
	var d := _world_with_data()
	_owner(d, {"name": "dead", "token": "old", "generation": 1, "host": SplitSaveStore.host_id(), "pid": 4242})
	DirAccess.make_dir_absolute(d.path_join("world.lock.takeover"))  # left by a crashed taker
	var before := _tree(d)
	var b := SplitSaveStore.new(d)
	b.is_alive = func(_pid: int) -> bool: return false
	var r := b.acquire_lock("contender", NOW)
	check(not r["ok"] and r.get("why") == "TakeoverInProgress", str(r))
	check(_tree(d) == before, "nothing changed")
	var f := SplitSaveStore.force_unlock(d, SplitSaveStore.FORCE_PHRASE, func(_pid: int) -> bool: return false)
	check(f["ok"] and f["moved"].size() == 2, "lock + takeover mutex moved aside: %s" % str(f))
	check(b.acquire_lock("contender", NOW)["ok"], "opens after manual recovery")
	b.release_lock()
	_cleanup_all(d)
	return true


func test_x21_force_unlock_moves_locks_and_touches_no_data() -> bool:
	var d := _dir()
	var a := _store(d, "server_a")
	a.save(_state(8, 0), NOW)
	a.crash_after = "world"          # leaves journal + commit mutex, like a crash mid-save
	a.save(_state(4, 1), NOW + 1)
	var data_before := {}
	for f in DirAccess.get_files_at(d):
		data_before[f] = FileAccess.get_file_as_string(d.path_join(f))
	var lock_owner := FileAccess.get_file_as_string(d.path_join("world.lock").path_join("owner.json"))
	var r := SplitSaveStore.force_unlock(d, SplitSaveStore.FORCE_PHRASE, func(_pid: int) -> bool: return false)
	check(r["ok"] and r["moved"].size() == 2, str(r))
	check(DirAccess.dir_exists_absolute(r["copy"]), "a recovery copy was made first")
	check(FileAccess.get_file_as_string(r["copy"].path_join("journal.json")) == data_before["journal.json"], "copy holds the journal")
	var data_after := {}
	for f in DirAccess.get_files_at(d):
		data_after[f] = FileAccess.get_file_as_string(d.path_join(f))
	check(data_after == data_before, "world/player/journal/backup files byte-identical")
	check("journal.json" in data_after, "journal kept (the next load decides about it)")
	var aside: String = r["moved"][0]
	check(FileAccess.get_file_as_string(d.path_join(aside).path_join("owner.json")) == lock_owner, "old lock moved with its owner file, not deleted")
	_cleanup_all(d)
	return true


func test_x22_liveness_helpers_fail_closed() -> bool:
	# /proc: positive evidence of absence only when the process table is fully visible
	var root := _dir()
	DirAccess.make_dir_absolute(root.path_join("1"))
	DirAccess.make_dir_absolute(root.path_join("777"))
	check(SplitSaveStore.linux_proc_alive(777, root), "present pid -> alive")
	check(not SplitSaveStore.linux_proc_alive(888, root), "absent pid with pid 1 visible -> dead")
	DirAccess.remove_absolute(root.path_join("1"))   # hidepid: other processes hidden
	check(SplitSaveStore.linux_proc_alive(888, root), "hidden process table -> unknown -> alive")
	_cleanup_all(root)
	# exit codes: only the one "not found" code means dead
	check(not SplitSaveStore.exit_code_alive(1, 1), "ps: 1 = not found")
	for code in [0, -1, 2, 127, 255]:
		check(SplitSaveStore.exit_code_alive(code, 1), "ps exit %d must count as alive" % code)
	check(not SplitSaveStore.exit_code_alive(3, 3), "powershell: 3 = not found")
	for code in [0, -1, 1, 4]:
		check(SplitSaveStore.exit_code_alive(code, 3), "powershell exit %d must count as alive" % code)
	# real OS (Linux here): own process alive, pid 0 / negative unknown -> alive
	check(SplitSaveStore.process_alive(OS.get_process_id()), "own pid")
	check(SplitSaveStore.process_alive(0) and SplitSaveStore.process_alive(-5), "invalid pid -> alive")
	if OS.get_name() == "Linux":
		check(not SplitSaveStore.process_alive(4_000_000), "a pid that cannot exist on Linux -> dead")
	return true


func _bytes(path: String) -> String:
	return FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else "<missing>"


func test_x23_migration_never_changes_the_g2_files_and_resumes_after_a_crash() -> bool:
	# The v2 source (save.json and its .bak) must stay byte-identical through migration,
	# including a migration interrupted at every journal step and then retried.
	for step in ["journal", "world", "player"]:
		var d := _dir()
		var b := LocalSaveBackend.new(d)
		check(b.save(_state(8, 0))["ok"], "first G2 save")
		check(b.save(_state(4, 1))["ok"], "second G2 save (creates save.json.bak)")
		var src := _bytes(d.path_join("save.json"))
		var bak := _bytes(d.path_join("save.json.bak"))
		var st := _store(d)
		st.crash_after = step
		st.load_save(NOW) # crashes inside the migration's commit
		check_eq(_bytes(d.path_join("save.json")), src, "%s: save.json unchanged after the crash:" % step)
		check_eq(_bytes(d.path_join("save.json.bak")), bak, "%s: save.json.bak unchanged:" % step)
		# the restarted server (the crashed process is gone, as in _crash_row)
		var fresh := SplitSaveStore.new(d)
		fresh.is_alive = func(_pid: int) -> bool: return false
		check(fresh.acquire_lock("server_a2", NOW + 1)["ok"], "%s: dead holder's lock taken over" % step)
		var r := fresh.load_save(NOW + 1) # resumes (journal replay) or migrates again
		check_eq(_summary(r), "4 planks, 1 walls", "%s: retried migration:" % step)
		check(r["ok"] and _conserved(r), "%s: materials conserved" % step)
		check_eq(_bytes(d.path_join("save.json")), src, "%s: save.json unchanged after the retry:" % step)
		check_eq(_bytes(d.path_join("save.json.bak")), bak, "%s: .bak unchanged after the retry:" % step)
		fresh.release_lock()
		_cleanup_all(d)
	return true


func test_x24_force_unlock_refuses_live_frozen_unknown_and_foreign_owners() -> bool:
	var d := _world_with_data()
	var rec := {"name": "other", "token": "t", "generation": 1, "host": SplitSaveStore.host_id(), "pid": 4242}
	var cases := [
		["live owner (this very process)", rec.merged({"pid": OS.get_process_id()}, true), Callable(), "OwnerAlive"],
		["frozen owner (process exists)", rec, func(_pid: int) -> bool: return true, "OwnerAlive"],
		["liveness unknown -> alive", rec, func(_pid: int) -> bool: return true, "OwnerAlive"],
		["owner on another machine", rec.merged({"host": "some-other-pc"}, true), func(_pid: int) -> bool: return false, "OtherMachine"],
		["record with text pid", rec.merged({"pid": "4242"}, true), func(_pid: int) -> bool: return false, "OwnerUnknown"],
	]
	for c in cases:
		_owner(d, c[1])
		var before := _tree(d)
		var r := SplitSaveStore.force_unlock(d, SplitSaveStore.FORCE_PHRASE, c[2])
		check(not r["ok"] and r["reason"] == c[3], "%s: %s" % [c[0], str(r)])
		check(_tree(d) == before, "%s: nothing changed, no copy made" % c[0])
	# empty lock folder (no owner record) and an unreadable record
	DirAccess.remove_absolute(d.path_join("world.lock").path_join("owner.json"))
	var e := SplitSaveStore.force_unlock(d, SplitSaveStore.FORCE_PHRASE, func(_pid: int) -> bool: return false)
	check(not e["ok"] and e["reason"] == "OwnerUnknown", "empty lock folder: %s" % str(e))
	var f := FileAccess.open(d.path_join("world.lock").path_join("owner.json"), FileAccess.WRITE)
	f.store_string("{garbage")
	f.close()
	var g := SplitSaveStore.force_unlock(d, SplitSaveStore.FORCE_PHRASE, func(_pid: int) -> bool: return false)
	check(not g["ok"] and g["reason"] == "OwnerUnknown", "unreadable record: %s" % str(g))
	# a live writer recorded only in the commit mutex is refused too
	_owner(d, rec)
	DirAccess.make_dir_absolute(d.path_join("world.commit"))
	var by := FileAccess.open(d.path_join("world.commit").path_join("by.json"), FileAccess.WRITE)
	by.store_string(JSON.stringify(rec.merged({"pid": 5151}, true)))
	by.close()
	var m := SplitSaveStore.force_unlock(d, SplitSaveStore.FORCE_PHRASE, func(pid: int) -> bool: return pid == 5151)
	check(not m["ok"] and m["reason"] == "OwnerAlive" and m["where"] == "world.commit", "live commit writer: %s" % str(m))
	_cleanup_all(d)
	return true


func test_x25_release_that_cannot_remove_the_lock_folder_leaves_a_provable_record() -> bool:
	# Simulates the read-only-world case from tests/nonroot_stop.sh in-process: the lock
	# folder cannot be removed because something else is in it.
	var d := _dir()
	var a := _store(d, "server_a")
	var blocker := FileAccess.open(d.path_join("world.lock").path_join("stray.txt"), FileAccess.WRITE)
	blocker.close()
	a.release_lock()
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(d.path_join("world.lock").path_join("owner.json")))
	var rec: Dictionary = parsed if typeof(parsed) == TYPE_DICTIONARY else {}
	check(int(rec.get("pid", -1)) == OS.get_process_id(), "owner record put back, not left empty: %s" % str(rec))
	var b := SplitSaveStore.new(d)
	b.is_alive = func(_pid: int) -> bool: return false   # the released process has exited
	check(b.acquire_lock("server_b", NOW)["ok"], "the next server can prove the owner gone and open the world")
	b.release_lock()
	_cleanup_all(d)
	return true


func _write(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _g2_world() -> String:
	var d := _dir()
	var b := LocalSaveBackend.new(d)
	check(b.save(_state(8, 0))["ok"] and b.save(_state(4, 1))["ok"], "G2 save + .bak")
	return d


func test_x26_migration_state_selection_with_the_g2_source_present() -> bool:
	# Which data is active, for every odd on-disk state, while save.json is still there.
	# The G2 source must stay byte-identical in every row.
	var rows := [
		["partial world.json, no journal", func(d: String) -> void: _write(d.path_join("world.json"), "{\"schema_ver"), "refused"],
		["player file without world file", func(d: String) -> void: _write(d.path_join("player_local.json"), JSON.stringify(_state(4, 0))), "refused"],
		["damaged journal", func(d: String) -> void: _write(d.path_join("journal.json"), "{\"v\": 2, \"files_json\": \"{}\", \"sha256\": \"00\"}"), "refused"],
		["half-written journal.json.tmp only", func(d: String) -> void: _write(d.path_join("journal.json.tmp"), "{\"v\": 2, \"fil"), "migrated"],
		["half-written world.json.tmp only", func(d: String) -> void: _write(d.path_join("world.json.tmp"), "{\"sch"), "migrated"],
	]
	for row in rows:
		var d := _g2_world()
		var src := _bytes(d.path_join("save.json"))
		var bak := _bytes(d.path_join("save.json.bak"))
		row[1].call(d)
		var world_before := _bytes(d.path_join("world.json"))
		var st := _store(d)
		var r := st.load_save(NOW)
		var got: String = r["source"] if r["ok"] else "refused"
		check_eq(got, row[2], "%s:" % row[0])
		if row[2] == "refused":
			check_eq(_bytes(d.path_join("world.json")), world_before, "%s: world.json not written" % row[0])
		else:
			check_eq(_summary(r), "4 planks, 1 walls", "%s: migrated content:" % row[0])
		check_eq(_bytes(d.path_join("save.json")), src, "%s: save.json unchanged" % row[0])
		check_eq(_bytes(d.path_join("save.json.bak")), bak, "%s: save.json.bak unchanged" % row[0])
		st.release_lock()
		_cleanup_all(d)
	# a committed (intact) journal wins over migration, even with save.json present
	var j := _g2_world()
	var src2 := _bytes(j.path_join("save.json"))
	var w := _store(j)
	w.crash_after = "journal"            # migration commits its journal, then "dies"
	w.load_save(NOW)
	check(not FileAccess.file_exists(j.path_join("world.json")), "after a crash right at the commit point no world.json exists yet")
	var fresh := SplitSaveStore.new(j)
	fresh.is_alive = func(_pid: int) -> bool: return false
	check(fresh.acquire_lock("b", NOW + 1)["ok"])
	var r2 := fresh.load_save(NOW + 1)
	check_eq(r2["source"], "journal", "the committed journal is replayed, not a second migration:")
	check_eq(_summary(r2), "4 planks, 1 walls")
	check_eq(_bytes(j.path_join("save.json")), src2, "save.json unchanged")
	fresh.release_lock()
	_cleanup_all(j)
	return true


# ---- files in use, lock records, the adopted pack (review 2026-12-25)

func _hold(name: String) -> void:
	LocalSaveBackend.is_held = func(path: String) -> bool: return path.get_file() == name


func _crashed_store(d: String, where: String) -> SplitSaveStore:
	var st := _store(d)
	st.save(_state(8, 0), NOW)
	st.crash_after = where
	st.save(_state(4, 1), NOW + 1)
	var fresh := SplitSaveStore.new(d)
	fresh.is_alive = func(_pid: int) -> bool: return false
	check(fresh.acquire_lock("restarted", NOW + 2)["ok"])
	return fresh


func test_x27_a_world_file_in_use_refuses_the_start_instead_of_loading_the_backup() -> bool:
	var d := _dir()
	var st := _store(d)
	st.save(_state(8, 0), NOW)
	st.save(_state(4, 1), NOW)
	var before := _snapshot(d)
	for name in ["world.json", "player_local.json"]:
		_hold(name)
		var r := st.load_save(NOW + 1)
		LocalSaveBackend.is_held = Callable()
		check(not r["ok"] and "in use" in r["reason"], "%s: %s" % [name, _summary(r)])
		check(_snapshot(d) == before, "%s: nothing written" % name)
	check_eq(_summary(st.load_save(NOW + 2)), "4 planks, 1 walls", "then the newest save opens:")
	st.release_lock()
	_cleanup_all(d)
	return true


func test_x28_a_journal_in_use_is_neither_damaged_nor_dropped() -> bool:
	var d := _dir()
	var st := _crashed_store(d, "world")
	var before := _snapshot(d)
	_hold("journal.json")
	var r := st.load_save(NOW + 3)
	check(not r["ok"] and "in use" in r["reason"] and not "JournalDamaged" in r["reason"], str(r["reason"]))
	check(not st.save(_state(0, 2), NOW + 3)["ok"], "a save does not replace it")
	check("in use" in st.finish_journal(NOW + 3), "nor does finishing it")
	LocalSaveBackend.is_held = Callable()
	check(_snapshot(d) == before, "nothing changed")
	check_eq(_summary(st.load_save(NOW + 4)), "4 planks, 1 walls", "later it is replayed:")
	st.release_lock()
	_cleanup_all(d)
	return true


func test_x29_the_lock_record_is_whole_at_every_moment() -> bool:
	var d := _dir()
	var a := _store(d)
	var path := d.path_join("world.lock/owner.json")
	var first := FileAccess.get_file_as_string(path)
	var seen := []
	# the moment before the new record goes in: the old one must be there, untouched
	a.rename_op = func(from: String, to: String) -> Error:
		seen.append([FileAccess.get_file_as_string(to), JSON.parse_string(FileAccess.get_file_as_string(from))])
		return DirAccess.rename_absolute(from, to)
	check(a.heartbeat(NOW + 5), "heartbeat")
	check(seen.size() == 1 and seen[0][0] == first and seen[0][1]["heartbeat"] == NOW + 5, "old whole beside new whole: %s" % str(seen))
	# another program holds the record: it stays as it is and the lock is still ours
	a.rename_op = func(_f: String, _t: String) -> Error: return ERR_FILE_CANT_WRITE
	var held := FileAccess.get_file_as_string(path)
	for i in 10:
		check_eq(a.heartbeat_state(NOW + 10 + i), "ok", "record in use:")
	check(FileAccess.get_file_as_string(path) == held and a.holds_lock(), "old record whole, lock kept")
	check(a.save(_state(8, 0), NOW + 20)["ok"] == false, "no save without a signed mutex")
	check(not DirAccess.dir_exists_absolute(d.path_join("world.commit")), "and no unsigned mutex left behind")
	a.rename_op = DirAccess.rename_absolute
	check(a.save(_state(8, 0), NOW + 21)["ok"], "saves again")
	a.release_lock()
	check(not DirAccess.dir_exists_absolute(d.path_join("world.lock")), "released, no stray temp file keeps the folder")
	_cleanup_all(d)
	return true


func test_x30_a_kill_while_the_lock_record_is_replaced() -> bool:
	var host := SplitSaveStore.host_id()
	var whole := JSON.stringify({"name": "x", "token": "t", "generation": 1, "host": host, "pid": 4242, "heartbeat": NOW})
	# [owner.json, owner.json.tmp, is the owner alive, may the next server open the world]
	var rows := [
		[null, whole, false, true], [null, whole, true, false],
		[whole, "{half", false, true], [whole, "", true, false],
		[null, "{half", false, false], [null, null, false, false],
		["{half", whole, false, false],                      # a damaged record is never guessed at
	]
	for row in rows:
		var d := _world_with_data()
		DirAccess.make_dir_absolute(d.path_join("world.lock"))
		for i in 2:
			if row[i] != null:
				_write(d.path_join("world.lock/owner.json" + ["", ".tmp"][i]), row[i])
		var before := _tree(d)
		var b := SplitSaveStore.new(d)
		b.is_alive = func(_pid: int) -> bool: return row[2]
		var r := b.acquire_lock("next", NOW)
		check_eq(r["ok"], row[3], "%s: %s" % [str(row), str(r)])
		if row[3]:
			check_eq(_summary(b.load_save(NOW)), "4 planks, 1 walls")
			b.release_lock()
		else:
			check(_tree(d) == before, "refusal changed nothing: %s" % str(row))
		_cleanup_all(d)
	# the owner itself lives on after such a half replace (its move failed, the old file was gone)
	var e := _dir()
	var a := _store(e)
	var path := e.path_join("world.lock/owner.json")
	DirAccess.rename_absolute(path, path + ".tmp")
	check(a.holds_lock(), "the temp file is the record")
	a.rename_op = func(_f: String, _t: String) -> Error: return ERR_FILE_CANT_WRITE
	var only := FileAccess.get_file_as_string(path + ".tmp")
	check_eq(a.heartbeat_state(NOW + 1), "ok")
	check_eq(FileAccess.get_file_as_string(path + ".tmp"), only, "the only whole record is never rewritten in place:")
	a.rename_op = DirAccess.rename_absolute
	check(a.heartbeat(NOW + 2) and FileAccess.file_exists(path), "put back by the next heartbeat")
	a.release_lock()
	_cleanup_all(e)
	return true


func test_x31_a_kill_while_the_save_mutex_is_signed() -> bool:
	var other := {"name": "x", "token": "t", "host": SplitSaveStore.host_id(), "pid": 4242, "started": NOW}
	for row in [["{half", true, true], ["", true, true], [JSON.stringify(other), false, true], [JSON.stringify(other), true, false]]:
		var d := _dir()
		var st := _store(d)
		st.is_alive = func(_pid: int) -> bool: return row[1]
		DirAccess.make_dir_absolute(d.path_join("world.commit"))
		_write(d.path_join("world.commit/by.json.tmp"), row[0])
		check_eq(st.save(_state(4, 1), NOW)["ok"], row[2], "by.json.tmp %s, writer alive=%s:" % [row[0].left(12), row[1]])
		check_eq(DirAccess.dir_exists_absolute(d.path_join("world.commit")), not row[2])
		st.release_lock()
		_cleanup_all(d)
	return true


func test_x32_a_damaged_old_pack_matters_only_until_it_is_adopted() -> bool:
	for record in ["none", "world", "file"]:
		var d := _dir()
		var st := _store(d)
		var parts := SplitSaveStore.split(_state(8, 0), "local")
		if record == "world":
			parts["world"][SplitSaveStore.LEGACY_FIELD] = "k" + "0".repeat(32)
		for i in 2:                                          # twice: a .bak exists too
			check(st.save_docs(parts["world"], {"local": parts["player"]}, NOW)["ok"])
		if record == "file":
			_write(d.path_join(SplitSaveStore.ADOPTED_FILE), "k" + "0".repeat(32))
		for n in ["player_local.json", "player_local.json.bak"]:
			_write(d.path_join(n), "{ bad")
		var count := DirAccess.get_files_at(d).size()
		var r := st.load_save(NOW)
		check_eq(r["ok"], record != "none", "adoption recorded in %s: %s" % [record, r["reason"]])
		for n in ["player_local.json", "player_local.json.bak"]:
			check_eq(_bytes(d.path_join(n)), "{ bad", "%s untouched:" % n)
		if r["ok"]:
			check_eq(DirAccess.get_files_at(d).size(), count, "no new copies with every start:")
			_hold("player_local.json")
			check(st.load_save(NOW)["ok"], "nor does it matter when it is in use")
			LocalSaveBackend.is_held = Callable()
		st.release_lock()
		_cleanup_all(d)
	return true
