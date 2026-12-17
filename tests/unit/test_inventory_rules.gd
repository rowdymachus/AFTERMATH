extends UnitTest
## Port of the Roblox InventoryRulesTests (I01-I12). I11 (save-schema
## invariants) moves to test_save_schema.gd when the schema is ported.

var MAX := InventoryRules.max_slots()


func _junk(n: int) -> Array:
	var inv: Array = []
	for i in range(1, n + 1):
		inv.append({"item_id": "junk_%d" % i, "quantity": 1})
	return inv


func test_i01_empty_inventory_two_wood_one_stack() -> bool:
	var inv: Array = []
	check(InventoryRules.add(inv, "wood", 2)["ok"])
	check(inv.size() == 1 and inv[0]["item_id"] == "wood" and inv[0]["quantity"] == 2, str(inv))
	return true


func test_i02_partial_stack_filled_first_then_new_stack() -> bool:
	var inv: Array = [{"item_id": "wood", "quantity": 49}]
	check(InventoryRules.add(inv, "wood", 2)["ok"])
	check(inv.size() == 2 and inv[0]["quantity"] == 50 and inv[1]["quantity"] == 1, JSON.stringify(inv))
	return true


func test_i03_all_or_nothing_refusal_leaves_inventory_unchanged() -> bool:
	var inv := _junk(MAX - 1)
	inv.append({"item_id": "wood", "quantity": 49})
	var before := JSON.stringify(inv)
	var r := InventoryRules.add(inv, "wood", 2)
	check(not r["ok"] and r["reason"] == "NoSpace", str(r))
	check(JSON.stringify(inv) == before, "inventory changed on refusal")
	return true


func test_i04_exact_fit_into_last_partial_stack() -> bool:
	var inv := _junk(MAX - 1)
	inv.append({"item_id": "wood", "quantity": 48})
	check(InventoryRules.add(inv, "wood", 2)["ok"])
	check(inv[MAX - 1]["quantity"] == 50 and inv.size() == MAX)
	return true


func test_i05_all_slots_full_no_wood_stack() -> bool:
	var r := InventoryRules.can_add(_junk(MAX), "wood", 2)
	check(not r["ok"] and r["reason"] == "NoSpace")
	return true


func test_i06_unknown_item_and_bad_quantities_refused() -> bool:
	check_eq(InventoryRules.can_add([], "dragon_egg", 1)["reason"], "UnknownItem")
	for q in [0, -1, 1.5, NAN, INF, "1", null]:
		check_eq(InventoryRules.can_add([], "wood", q)["reason"], "BadQuantity", "quantity %s:" % str(q))
	return true


func test_i07_max_stack_one_items_need_two_slots() -> bool:
	var inv: Array = []
	check(InventoryRules.add(inv, "axe_basic", 2)["ok"])
	check(inv.size() == 2 and inv[0]["quantity"] == 1 and inv[1]["quantity"] == 1)
	return true


func test_i08_legacy_inventory_over_max_slots_not_trimmed() -> bool:
	var inv := _junk(MAX + 5)
	check(not InventoryRules.can_add(inv, "wood", 1)["ok"])
	check(inv.size() == MAX + 5, "legacy stacks were trimmed")
	return true


func test_i09_oversized_legacy_stack_counts_as_full() -> bool:
	var inv: Array = [{"item_id": "wood", "quantity": 80}]
	check_eq(InventoryRules.space_for(inv, "wood"), (MAX - 1) * 50, "space_for")
	check(InventoryRules.add(inv, "wood", 2)["ok"])
	check(inv[0]["quantity"] == 80 and inv[1]["quantity"] == 2)
	return true


func test_i10_remove_from_last_stacks_keeps_array_contiguous() -> bool:
	var inv: Array = [{"item_id": "wood", "quantity": 50}, {"item_id": "flint", "quantity": 1}, {"item_id": "wood", "quantity": 3}]
	check(InventoryRules.remove(inv, "wood", 5)["ok"])
	check(inv.size() == 2 and inv[0]["quantity"] == 48 and inv[1]["item_id"] == "flint", JSON.stringify(inv))
	var r := InventoryRules.remove(inv, "wood", 999)
	check(not r["ok"] and r["reason"] == "NotEnough" and inv[0]["quantity"] == 48)
	return true


func test_i11_many_adds_never_exceed_stack_or_slot_caps() -> bool:
	var inv: Array = [{"item_id": "wood", "quantity": 49}]
	for _i in 30:
		InventoryRules.add(inv, "wood", 2)
	InventoryRules.add(inv, "axe_basic", 1)
	for s in inv:
		check(s["quantity"] <= ItemConfig.max_stack(s["item_id"]), "stack over max_stack: %s" % str(s))
	check(inv.size() <= MAX, "over slot cap")
	return true


func test_i12_can_add_does_not_mutate_input() -> bool:
	var inv: Array = [{"item_id": "wood", "quantity": 10}]
	var before := JSON.stringify(inv)
	InventoryRules.can_add(inv, "wood", 30)
	InventoryRules.space_for(inv, "wood")
	check(JSON.stringify(inv) == before)
	return true


func test_json_round_trip_quantities_are_floats_and_still_work() -> bool:
	# JSON loads numbers as floats; rules must accept whole floats from saves.
	var inv: Array = JSON.parse_string(JSON.stringify([{"item_id": "wood", "quantity": 49}]))
	check(InventoryRules.add(inv, "wood", 2.0)["ok"], "whole float refused")
	check_eq(InventoryRules.count(inv, "wood"), 51, "count")
	return true
