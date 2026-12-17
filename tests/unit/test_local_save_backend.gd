extends UnitTest
## Save safety on the real filesystem (user://test_saves/...). Every case uses its
## own fresh directory and removes only that directory at the end.

const NOW := 1_800_000_000


func _dir() -> String:
	var d := "user://test_saves/%d_%d" % [Time.get_ticks_usec(), randi()]
	DirAccess.make_dir_recursive_absolute(d)
	return d


func _cleanup(d: String) -> void:
	var dir := DirAccess.open(d)
	if dir == null:
		return
	for f in dir.get_files():
		dir.remove(f)
	DirAccess.remove_absolute(d)


func _save_with(wood: int) -> Dictionary:
	var s := SaveSchema.create_template()
	SaveSchema.normalize(s, NOW)
	if wood > 0:
		InventoryRules.add(s["inventory"], "wood", wood)
	return s


func _write_raw(d: String, name: String, text: String) -> void:
	var f := FileAccess.open(d.path_join(name), FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _wood(r: Dictionary) -> int:
	return InventoryRules.count(r["data"]["inventory"], "wood")


func test_b01_no_files_gives_a_new_save() -> bool:
	var d := _dir()
	var r := LocalSaveBackend.new(d).load_save(NOW)
	check(r["ok"])
	check_eq(r["source"], "new")
	check_eq(SaveSchema.check_invariants(r["data"]), "")
	_cleanup(d)
	return true


func test_b02_save_then_load_round_trip_and_backup_kept() -> bool:
	var d := _dir()
	var b := LocalSaveBackend.new(d)
	check(b.save(_save_with(5))["ok"])
	check(b.save(_save_with(9))["ok"])
	var r := b.load_save(NOW)
	check(r["ok"])
	check_eq(r["source"], LocalSaveBackend.MAIN)
	check_eq(_wood(r), 9)
	check(FileAccess.file_exists(d.path_join(LocalSaveBackend.BAK)), "previous version kept")
	check(not FileAccess.file_exists(d.path_join(LocalSaveBackend.TMP)), "no temp left")
	_cleanup(d)
	return true


func test_b03_crash_after_temp_write_keeps_old_save() -> bool:
	var d := _dir()
	var b := LocalSaveBackend.new(d)
	b.save(_save_with(5))
	b.crash_after_step = 1
	check(not b.save(_save_with(9))["ok"])
	var r := LocalSaveBackend.new(d).load_save(NOW)
	check(r["ok"])
	check_eq(_wood(r), 5, "old save:")
	check(r["notes"].size() > 0 and "interrupted" in r["notes"][0], str(r["notes"]))
	_cleanup(d)
	return true


func test_b04_crash_between_renames_falls_back_to_backup() -> bool:
	var d := _dir()
	var b := LocalSaveBackend.new(d)
	b.save(_save_with(5))
	b.crash_after_step = 2
	check(not b.save(_save_with(9))["ok"])
	check(not FileAccess.file_exists(d.path_join(LocalSaveBackend.MAIN)), "main moved away")
	var r := LocalSaveBackend.new(d).load_save(NOW)
	check(r["ok"])
	check_eq(r["source"], LocalSaveBackend.BAK)
	check_eq(_wood(r), 5)
	# the next normal save recovers fully
	var b2 := LocalSaveBackend.new(d)
	check(b2.save(r["data"])["ok"])
	check_eq(LocalSaveBackend.new(d).load_save(NOW)["source"], LocalSaveBackend.MAIN)
	_cleanup(d)
	return true


func test_b05_corrupt_main_falls_back_and_is_copied_aside() -> bool:
	var d := _dir()
	var b := LocalSaveBackend.new(d)
	b.save(_save_with(5))
	b.save(_save_with(9))
	_write_raw(d, LocalSaveBackend.MAIN, "{\"schema_version\": 1, \"inventory\": [")  # truncated
	var r := b.load_save(NOW)
	check(r["ok"])
	check_eq(r["source"], LocalSaveBackend.BAK)
	check_eq(_wood(r), 5)
	var aside := d.path_join("%s.corrupt-%d" % [LocalSaveBackend.MAIN, NOW])
	check(FileAccess.file_exists(aside), "corrupt copy kept")
	check_eq(FileAccess.get_file_as_string(aside), "{\"schema_version\": 1, \"inventory\": [", "copy is byte-identical:")
	_cleanup(d)
	return true


func test_b06_all_files_unusable_refuses_to_start() -> bool:
	var d := _dir()
	_write_raw(d, LocalSaveBackend.MAIN, "garbage")
	_write_raw(d, LocalSaveBackend.BAK, "")
	var r := LocalSaveBackend.new(d).load_save(NOW)
	check(not r["ok"], "must not hand out a fresh save over existing files")
	check_eq(FileAccess.get_file_as_string(d.path_join(LocalSaveBackend.MAIN)), "garbage", "original untouched:")
	_cleanup(d)
	return true


func test_b07_future_version_is_not_loaded_or_overwritten() -> bool:
	var d := _dir()
	_write_raw(d, LocalSaveBackend.MAIN, "{\"schema_version\": 99, \"inventory\": []}")
	var r := LocalSaveBackend.new(d).load_save(NOW)
	check(not r["ok"])
	check("FutureVersion" in str(r["notes"]), str(r["notes"]))
	check_eq(FileAccess.get_file_as_string(d.path_join(LocalSaveBackend.MAIN)), "{\"schema_version\": 99, \"inventory\": []}")
	_cleanup(d)
	return true


func test_b08_bad_values_load_with_quarantine() -> bool:
	var d := _dir()
	_write_raw(d, LocalSaveBackend.MAIN, "{\"schema_version\": 1, \"inventory\": [{\"item_id\": \"wood\", \"quantity\": 4}, {\"item_id\": \"wood\", \"quantity\": -9}], \"structures\": []}")
	var r := LocalSaveBackend.new(d).load_save(NOW)
	check(r["ok"])
	check_eq(_wood(r), 4)
	check_eq(r["data"]["quarantine"].size(), 1)
	_cleanup(d)
	return true


func test_b09_invalid_data_is_never_written() -> bool:
	var d := _dir()
	var b := LocalSaveBackend.new(d)
	b.save(_save_with(5))
	var bad := _save_with(5)
	bad["inventory"].append({"item_id": "wood", "quantity": -1})
	check(not b.save(bad)["ok"])
	check_eq(_wood(b.load_save(NOW)), 5, "good save untouched:")
	_cleanup(d)
	return true
