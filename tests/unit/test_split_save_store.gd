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
	var b := SplitSaveStore.new(d)
	var rb := b.acquire_lock("server_b", NOW + 5)
	check(not rb["ok"] and rb["reason"] == "LockedByOther", str(rb))
	check(not b.save(_state(8, 0), NOW + 5)["ok"], "no lock, no save")
	check(not b.load_save(NOW + 5)["ok"], "no lock, no load")
	check(a.acquire_lock("server_a", NOW + 6)["ok"], "the holder re-acquiring is a no-op")
	check(a.heartbeat(NOW + 10), "heartbeat while holding")
	# a paused server: no heartbeat for LOCK_STALE_SECONDS -> takeover, noted
	var rt := b.acquire_lock("server_b", NOW + 10 + SplitSaveStore.LOCK_STALE_SECONDS)
	check(rt["ok"] and rt["took_over"], str(rt))
	check(rt["generation"] > a.generation, "takeover gets a newer generation")
	# the paused server resumes: every write path refuses
	check(not a.holds_lock(), "old holder no longer holds")
	check(not a.heartbeat(NOW + 30), "old holder's heartbeat fails")
	check(not a.save(_state(8, 0), NOW + 30)["ok"], "old holder can no longer save")
	check(not a.load_save(NOW + 30)["ok"], "old holder can no longer load/replay")
	check(b.save(_state(4, 1), NOW + 31)["ok"], "new holder saves")
	b.release_lock()
	check(not DirAccess.dir_exists_absolute(d.path_join("world.lock")), "released")
	check(a.acquire_lock("server_a", NOW + 40)["ok"], "free again after release")
	a.release_lock()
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
	var later := NOW + SplitSaveStore.COMMIT_STALE_SECONDS + 1
	var fresh := SplitSaveStore.new(d)
	var early := fresh.acquire_lock("server_a2", NOW + 5)
	check(not early["ok"], "%s: a crashed holder's fresh lock is respected" % where)
	check(fresh.acquire_lock("server_a2", later)["ok"], "%s: stale lock taken over" % where)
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
			var later := NOW + SplitSaveStore.COMMIT_STALE_SECONDS + 2
			var fresh := SplitSaveStore.new(d)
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
	var later := NOW + SplitSaveStore.COMMIT_STALE_SECONDS + 2
	var fresh := SplitSaveStore.new(d)
	fresh.acquire_lock("restarted", later)
	var r := fresh.load_save(later)
	check_eq(_summary(r), "4 planks, 1 walls")
	fresh.release_lock()
	_cleanup_all(d)
	return true


func test_x14_commit_mutex_blocks_a_second_writer_and_is_broken_only_when_stale() -> bool:
	var d := _dir()
	var a := _store(d, "server_a")
	a.save(_state(8, 0), NOW)
	a.crash_after = "journal"            # a holds the commit mutex, as if frozen mid-save
	a.save(_state(4, 1), NOW + 1)
	a.crash_after = ""
	# a new holder after the lock went stale, while a's commit is still young
	var b := SplitSaveStore.new(d)
	check(b.acquire_lock("server_b", NOW + 1 + SplitSaveStore.LOCK_STALE_SECONDS)["ok"])
	var busy := b.load_save(NOW + 1 + SplitSaveStore.LOCK_STALE_SECONDS)
	check(not busy["ok"] and "Busy" in busy["reason"], "young commit mutex is respected: %s" % busy.get("reason"))
	var later := NOW + 1 + SplitSaveStore.COMMIT_STALE_SECONDS + 1
	var r := b.load_save(later)
	check_eq(_summary(r), "4 planks, 1 walls", "after the commit mutex went stale:")
	# a resumes: refused everywhere
	check(not a.save(_state(0, 2), later + 1)["ok"], "old holder save refused after resuming")
	check_eq(_summary(b.load_save(later + 2)), "4 planks, 1 walls", "nothing from the old holder:")
	b.release_lock()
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
