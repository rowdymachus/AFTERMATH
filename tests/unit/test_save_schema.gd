extends UnitTest
## SaveSchema v1. Adapted from the Roblox ProfileSchemaTests: ownership, currency,
## equipment and world.pending cases are not carried over (see save_schema.gd).

const NOW := 1_800_000_000


func _fresh() -> Dictionary:
	var d := SaveSchema.create_template()
	check_eq(SaveSchema.normalize(d, NOW)["ok"], true, "template normalize:")
	return d


func _q_fields(d: Dictionary) -> Array:
	var out: Array = []
	for e in d["quarantine"]:
		out.append(e["field"])
	return out


func test_s01_template_is_valid_and_round_trips() -> bool:
	var d := _fresh()
	check_eq(SaveSchema.check_invariants(d), "")
	check_eq(d["created_at"], NOW, "created_at:")
	var back := SaveSchema.from_json(SaveSchema.to_json(d))
	check(back["ok"], back["reason"])
	var d2: Dictionary = back["data"]
	check(SaveSchema.migrate(d2)["status"] == "Ok")
	check(SaveSchema.normalize(d2, NOW)["ok"])
	check_eq(SaveSchema.check_invariants(d2), "", "after JSON round trip:")
	check_eq(typeof(d2["schema_version"]), TYPE_INT, "schema_version int after reload:")
	return true


func test_s02_inventory_survives_json_with_int_quantities() -> bool:
	var d := _fresh()
	check(InventoryRules.add(d["inventory"], "wood", 7)["ok"])
	d["structures"].append({"type": "plank_wall", "x": 4.0, "y": 0.0, "z": -8.0, "r": 1, "h": 2.4})
	check_eq(SaveSchema.check_invariants(d), "")
	var d2: Dictionary = SaveSchema.from_json(SaveSchema.to_json(d))["data"]
	SaveSchema.migrate(d2)
	SaveSchema.normalize(d2, NOW)
	check_eq(typeof(d2["inventory"][0]["quantity"]), TYPE_INT, "quantity type:")
	check_eq(InventoryRules.count(d2["inventory"], "wood"), 7)
	check_eq(d2["structures"][0]["r"], 1)
	check_eq(SaveSchema.check_invariants(d2), "")
	check_eq(d2["quarantine"].size(), 0, "nothing quarantined:")
	return true


func test_s03_bad_stacks_are_quarantined_not_dropped() -> bool:
	var d := {
		"schema_version": 2,
		"inventory": [
			{"item_id": "wood", "quantity": 5},
			{"item_id": "wood", "quantity": -3},
			{"item_id": "bad id!", "quantity": 1},
			{"item_id": "plank", "quantity": 2.5},
			"not a stack",
			{"item_id": "wood", "quantity": 80}, # over max_stack 50
		],
		"structures": [],
	}
	var r := SaveSchema.normalize(d, NOW)
	check(r["ok"])
	check_eq(d["inventory"].size(), 1, "kept:")
	check_eq(d["quarantine"].size(), 5, "quarantined:")
	check_eq(JSON.stringify(d["quarantine"][4]["value"]), JSON.stringify({"item_id": "wood", "quantity": 80}), "value preserved:")
	check_eq(d["repair_log"].size(), 1, "repair logged:")
	check_eq(SaveSchema.check_invariants(d), "")
	return true


func test_s04_i11_more_stacks_than_slots_quarantines_the_extra() -> bool:
	# I11 (inventory port) deferred its schema half to here: a save can never load
	# with more stacks than the pack holds, and the extra stacks are kept in quarantine.
	var inv: Array = []
	for i in ItemConfig.MAX_SLOTS + 3:
		inv.append({"item_id": "junk_%d" % i, "quantity": 1})
	var d := {"schema_version": 2, "inventory": inv, "structures": []}
	check(SaveSchema.normalize(d, NOW)["ok"])
	check_eq(d["inventory"].size(), ItemConfig.MAX_SLOTS)
	check_eq(d["quarantine"].size(), 3)
	check_eq(SaveSchema.check_invariants(d), "")
	return true


func test_s05_wrong_container_types_are_quarantined() -> bool:
	var d := {"schema_version": 2, "inventory": {"wood": 5}, "structures": "nope", "quarantine": "x"}
	check(SaveSchema.normalize(d, NOW)["ok"])
	check_eq(d["inventory"], [])
	check_eq(d["structures"], [])
	var fields := _q_fields(d)
	check("quarantine" in fields and "inventory" in fields and "structures" in fields, str(fields))
	check_eq(SaveSchema.check_invariants(d), "")
	return true


func test_s06_bad_structures_are_quarantined() -> bool:
	var d := {"schema_version": 2, "inventory": [], "structures": [
		{"type": "plank_wall", "x": 0, "y": 0, "z": 0, "r": 0, "h": 2.4},
		{"type": "plank_wall", "x": INF, "y": 0, "z": 0, "r": 0, "h": 2.4},
		{"type": "plank_wall", "x": 0, "y": 0, "z": 0, "r": 2, "h": 2.4},
		{"type": "", "x": 0, "y": 0, "z": 0, "r": 0, "h": 2.4},
		{"type": "plank_wall", "x": 1.0e9, "y": 0, "z": 0, "r": 0, "h": 2.4},
		{"type": "plank_wall", "x": 0, "y": 0, "z": 0, "r": 0},
		{"type": "plank_wall", "x": 0, "y": 0, "z": 0, "r": 0, "h": -1},
	]}
	check(SaveSchema.normalize(d, NOW)["ok"])
	check_eq(d["structures"].size(), 1)
	check_eq(d["quarantine"].size(), 6)
	return true


func test_s07_unknown_top_level_fields_are_preserved() -> bool:
	var d := {"schema_version": 2, "inventory": [], "structures": [], "from_the_future": {"a": 1}}
	check(SaveSchema.normalize(d, NOW)["ok"])
	check(d.has("from_the_future") and d["from_the_future"]["a"] == 1)
	return true


func test_s08_missing_fields_default_to_empty_never_farmable() -> bool:
	var d := {"schema_version": 2}
	check(SaveSchema.normalize(d, NOW)["ok"])
	check_eq(d["inventory"], [])
	check_eq(d["structures"], [])
	check_eq(SaveSchema.check_invariants(d), "")
	return true


func test_s09_quarantine_full_is_a_hard_error() -> bool:
	var inv: Array = []
	for i in SaveSchema.MAX_QUARANTINE_ENTRIES + 1:
		inv.append({"item_id": "wood", "quantity": -1})
	var d := {"schema_version": 2, "inventory": inv, "structures": []}
	var r := SaveSchema.normalize(d, NOW)
	check(not r["ok"])
	check_eq(r["hard_error"], "QuarantineFull")
	check_eq(SaveSchema.normalize("nope", NOW)["hard_error"], "Invalid")
	return true


func test_s10_migrate_versions() -> bool:
	check_eq(SaveSchema.migrate({"schema_version": 1})["status"], "Ok")
	check_eq(SaveSchema.migrate({"schema_version": 1.0})["status"], "Ok", "JSON float version:")
	var no_version := {}
	check_eq(SaveSchema.migrate(no_version)["status"], "Ok")
	check_eq(no_version["schema_version"], SaveSchema.CURRENT_VERSION, "missing version assumed v1 then migrated:")
	check_eq(SaveSchema.migrate({"schema_version": SaveSchema.CURRENT_VERSION + 1})["status"], "FutureVersion")
	check_eq(SaveSchema.migrate({"schema_version": 0})["status"], "Failed")
	check_eq(SaveSchema.migrate({"schema_version": "1"})["status"], "Failed")
	check_eq(SaveSchema.migrate([])["status"], "Failed")
	return true


func test_s11_migrate_with_runs_steps_in_order_and_reports_gaps() -> bool:
	var steps := {
		1: func(d): d["log"] = ["1->2"]; return d,
		2: func(d): d["log"].append("2->3"); return d,
	}
	var d := {"schema_version": 1}
	check_eq(SaveSchema.migrate_with(d, steps, 3)["status"], "Ok")
	check_eq(d["schema_version"], 3)
	check_eq(d["log"], ["1->2", "2->3"])
	var gap := SaveSchema.migrate_with({"schema_version": 1}, {1: steps[1]}, 3)
	check_eq(gap["status"], "Failed")
	check("no migration from v2" in gap["reason"], gap["reason"])
	var bad := SaveSchema.migrate_with({"schema_version": 1}, {1: func(_d): return 5}, 2)
	check_eq(bad["status"], "Failed")
	return true


func test_s12_invariants_catch_planted_corruption() -> bool:
	var plants := {
		"negative quantity": func(d): d["inventory"].append({"item_id": "wood", "quantity": -1}),
		"over max_stack": func(d): d["inventory"].append({"item_id": "wood", "quantity": 51}),
		"too many stacks": func(d):
			for i in ItemConfig.MAX_SLOTS + 1:
				d["inventory"].append({"item_id": "wood", "quantity": 1}),
		"bad structure": func(d): d["structures"].append({"type": "plank_wall", "x": NAN, "y": 0, "z": 0, "r": 0, "h": 2.4}),
		"wrong version": func(d): d["schema_version"] = SaveSchema.CURRENT_VERSION + 1,
		"bad resource": func(d): d["resources"]["oak_1"] = {"remaining": -1, "regrow_at": 0},
		"resources not dict": func(d): d["resources"] = [],
		"inventory not array": func(d): d["inventory"] = {},
	}
	for name in plants:
		var d := _fresh()
		plants[name].call(d)
		check(SaveSchema.check_invariants(d) != "", "%s was accepted" % name)
	return true


func test_s13_from_json_rejects_garbage() -> bool:
	check(not SaveSchema.from_json("")["ok"])
	check(not SaveSchema.from_json("{\"inventory\": [")["ok"], "truncated file")
	check(not SaveSchema.from_json("[1,2,3]")["ok"], "array top level")
	check(not SaveSchema.from_json("\u0001\u0002garbage")["ok"], "binary junk")
	return true


func test_s14_repair_log_is_capped() -> bool:
	var d := _fresh()
	for i in SaveSchema.MAX_REPAIR_LOG_ENTRIES + 5:
		d.erase("structures") # forces a "filled missing" note every run
		SaveSchema.normalize(d, NOW + i)
	check_eq(d["repair_log"].size(), SaveSchema.MAX_REPAIR_LOG_ENTRIES)
	check_eq(d["repair_log"][-1]["at"], NOW + SaveSchema.MAX_REPAIR_LOG_ENTRIES + 4, "newest kept:")
	return true



func test_s15_v1_to_v2_adds_resources_and_keeps_everything_else() -> bool:
	var v1 := {"schema_version": 1, "inventory": [{"item_id": "wood", "quantity": 3}], "structures": [], "extra": 7}
	check_eq(SaveSchema.migrate(v1)["status"], "Ok")
	check_eq(v1["schema_version"], 2)
	check_eq(v1["resources"], {})
	check(v1["extra"] == 7 and v1["inventory"][0]["quantity"] == 3, "untouched")
	var odd := {"schema_version": 1, "resources": "weird"}
	SaveSchema.migrate(odd)
	check_eq(odd["resources"], "weird", "existing value kept by the migration:")
	check(SaveSchema.normalize(odd, NOW)["ok"])
	check_eq(odd["resources"], {}, "then quarantined by normalize:")
	check("resources" in _q_fields(odd), str(_q_fields(odd)))
	return true


func test_s16_resource_entries_validated_and_round_trip() -> bool:
	var d := {"schema_version": 2, "resources": {
		"oak_1": {"remaining": 0, "regrow_at": 1_800_000_180},
		"oak_2": {"remaining": 2.0, "regrow_at": 0.0},
		"bad id!": {"remaining": 1, "regrow_at": 0},
		"oak_3": {"remaining": -1, "regrow_at": 0},
		"oak_4": {"remaining": 1},
		"oak_5": "nope",
	}}
	check(SaveSchema.normalize(d, NOW)["ok"])
	check_eq(d["resources"].keys().size(), 2)
	check_eq(typeof(d["resources"]["oak_2"]["remaining"]), TYPE_INT)
	check_eq(d["quarantine"].size(), 4)
	check_eq(SaveSchema.check_invariants(d), "")
	var back: Dictionary = SaveSchema.from_json(SaveSchema.to_json(d))["data"]
	SaveSchema.migrate(back)
	SaveSchema.normalize(back, NOW)
	check_eq(back["resources"]["oak_1"]["regrow_at"], 1_800_000_180)
	check_eq(SaveSchema.check_invariants(back), "")
	return true



func test_s17_resource_id_and_value_edges() -> bool:
	var d := {"schema_version": 2, "resources": {
		"": {"remaining": 1, "regrow_at": 0},                     # empty id
		"x".repeat(65): {"remaining": 1, "regrow_at": 0},         # too long
		"r_frac": {"remaining": 1.5, "regrow_at": 0},
		"r_str": {"remaining": "2", "regrow_at": 0},
		"r_big": {"remaining": 101, "regrow_at": 0},
		"t_neg": {"remaining": 0, "regrow_at": -5},
		"t_inf": {"remaining": 0, "regrow_at": INF},
		"t_nan": {"remaining": 0, "regrow_at": NAN},
		"t_frac": {"remaining": 0, "regrow_at": 1.5},
		"t_far": {"remaining": 0, "regrow_at": SaveSchema.MAX_REGROW_AT + 1},
		"t_str": {"remaining": 0, "regrow_at": "soon"},
		"ok_edge": {"remaining": 100, "regrow_at": SaveSchema.MAX_REGROW_AT},
	}}
	check(SaveSchema.normalize(d, NOW)["ok"])
	check_eq(d["resources"].keys(), ["ok_edge"], "only the in-range boundary entry kept:")
	check_eq(d["quarantine"].size(), 11, "every bad entry quarantined with its value:")
	check_eq(SaveSchema.check_invariants(d), "")
	return true


func test_s18_duplicate_ids_cannot_exist_in_the_save() -> bool:
	# resources is a JSON object: one value per key. A hand-edited file with a
	# duplicate key parses to a single entry (Godot's parser keeps the last one),
	# so two states for one node can never both load.
	var parsed := SaveSchema.from_json("{\"schema_version\": 2, \"resources\": {\"oak_1\": {\"remaining\": 3, \"regrow_at\": 0}, \"oak_1\": {\"remaining\": 1, \"regrow_at\": 0}}}")
	check(parsed["ok"], parsed["reason"])
	var d: Dictionary = parsed["data"]
	check_eq(d["resources"].size(), 1)
	check(SaveSchema.normalize(d, NOW)["ok"])
	check_eq(int(d["resources"]["oak_1"]["remaining"]), 1, "last duplicate wins:")
	return true
