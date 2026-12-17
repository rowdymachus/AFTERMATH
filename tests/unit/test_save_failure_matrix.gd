extends UnitTest
## Save failure matrix (review item 1). Each row: a good save with 5 wood exists
## (main, plus an older .bak with 3 wood), then a save of 9 wood fails at one point.
## Checked: the result, which files remain, and what the next load gives.
## Real filesystem under user://test_saves/. Simulated faults use the backend's test
## hooks; real OS faults (disk full, power loss) are not reproduced here.

const NOW := 1_800_000_000


func _dir() -> String:
	var d := "user://test_saves/m_%d_%d" % [Time.get_ticks_usec(), randi()]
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
	InventoryRules.add(s["inventory"], "wood", wood)
	return s


func _setup() -> String:
	var d := _dir()
	var b := LocalSaveBackend.new(d)
	b.save(_save_with(3))
	b.save(_save_with(5)) # main = 5, bak = 3
	return d


func _files(d: String) -> Array:
	var out: Array = Array(DirAccess.get_files_at(d))
	out.sort()
	return out


func _loaded_wood(d: String) -> Variant:
	var r := LocalSaveBackend.new(d).load_save(NOW)
	if not r["ok"]:
		return "refused"
	return "%d from %s" % [InventoryRules.count(r["data"]["inventory"], "wood"), r["source"]]


func _row(name: String, fault: String, crash: int, expect_files: Array, expect_load: String) -> void:
	var d := _setup()
	var b := LocalSaveBackend.new(d)
	b.fault = fault
	b.crash_after_step = crash
	var r := b.save(_save_with(9))
	check(not r["ok"], "%s: save reported success" % name)
	check_eq(_files(d), expect_files, "%s files:" % name)
	check_eq(_loaded_wood(d), expect_load, "%s load:" % name)
	_cleanup(d)


func test_m01_temp_cannot_be_opened() -> bool:
	_row("temp_open", "temp_open", 0, ["save.json", "save.json.bak"], "5 from save.json")
	return true


func test_m02_readback_mismatch() -> bool:
	_row("readback", "readback", 0, ["save.json", "save.json.bak", "save.json.tmp"], "5 from save.json")
	return true


func test_m03_crash_after_temp_written() -> bool:
	_row("crash 1", "", 1, ["save.json", "save.json.bak", "save.json.tmp"], "5 from save.json")
	return true


func test_m04_main_to_backup_rename_fails() -> bool:
	# the old .bak was already removed before the rename was attempted
	_row("rename_main", "rename_main", 0, ["save.json", "save.json.tmp"], "5 from save.json")
	return true


func test_m05_crash_between_renames() -> bool:
	_row("crash 2", "", 2, ["save.json.bak", "save.json.tmp"], "5 from save.json.bak")
	return true


func test_m06_temp_to_main_rename_fails() -> bool:
	# newest data (9) is only in .tmp, which load ignores: the last good save (5) loads.
	_row("rename_tmp", "rename_tmp", 0, ["save.json.bak", "save.json.tmp"], "5 from save.json.bak")
	return true


func test_m07_next_save_after_any_failure_recovers() -> bool:
	for fault in ["temp_open", "readback", "rename_main", "rename_tmp"]:
		var d := _setup()
		var b := LocalSaveBackend.new(d)
		b.fault = fault
		b.save(_save_with(9))
		b.fault = ""
		check(b.save(_save_with(11))["ok"], "%s: next save" % fault)
		check_eq(_loaded_wood(d), "11 from save.json", "%s then good save:" % fault)
		check(not FileAccess.file_exists(d.path_join("save.json.tmp")), "%s: tmp cleared by the rename" % fault)
		_cleanup(d)
	return true


func test_m08_partial_temp_from_a_crash_mid_write() -> bool:
	var d := _setup()
	var f := FileAccess.open(d.path_join("save.json.tmp"), FileAccess.WRITE)
	f.store_string("{\"schema_version\": 1, \"inventory\": [{\"item_")
	f.close()
	check_eq(_loaded_wood(d), "5 from save.json", "half-written tmp ignored:")
	check(LocalSaveBackend.new(d).save(_save_with(9))["ok"], "next save overwrites the tmp")
	check_eq(_loaded_wood(d), "9 from save.json")
	_cleanup(d)
	return true


func test_m09_valid_json_invalid_schema_falls_back() -> bool:
	var d := _setup()
	var inv: Array = []
	for i in SaveSchema.MAX_QUARANTINE_ENTRIES + 1:
		inv.append({"item_id": "wood", "quantity": -1})
	var f := FileAccess.open(d.path_join("save.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify({"schema_version": 1, "inventory": inv, "structures": []}))
	f.close()
	check_eq(_loaded_wood(d), "3 from save.json.bak", "QuarantineFull main -> backup:")
	check(FileAccess.file_exists(d.path_join("save.json.corrupt-%d" % NOW)), "bad main copied aside")
	_cleanup(d)
	return true


func test_m10_both_invalid_refuses_and_keeps_both() -> bool:
	var d := _setup()
	for name in ["save.json", "save.json.bak"]:
		var f := FileAccess.open(d.path_join(name), FileAccess.WRITE)
		f.store_string("[]")
		f.close()
	check_eq(_loaded_wood(d), "refused")
	check_eq(FileAccess.get_file_as_string(d.path_join("save.json")), "[]", "main kept:")
	check_eq(FileAccess.get_file_as_string(d.path_join("save.json.bak")), "[]", "bak kept:")
	_cleanup(d)
	return true


func test_m11_unwritable_destination() -> bool:
	# the save directory path is an existing FILE: nothing can be created there
	var d := _dir()
	var blocker := d.path_join("slot")
	var f := FileAccess.open(blocker, FileAccess.WRITE)
	f.store_string("not a directory")
	f.close()
	var b := LocalSaveBackend.new(blocker)
	var r := b.save(_save_with(9))
	check(not r["ok"], "save into an unusable path must fail")
	check_eq(FileAccess.get_file_as_string(blocker), "not a directory", "blocker untouched:")
	check(not LocalSaveBackend.new(blocker).load_save(NOW)["ok"], "load from an unusable path refuses")
	_cleanup(d)
	return true
