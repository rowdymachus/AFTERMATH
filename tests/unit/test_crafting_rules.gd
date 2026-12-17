extends UnitTest
## Port of the Roblox CraftingRulesTests (U0-U8).

var PLANKS: Dictionary = RecipeConfig.RECIPES["planks_basic"]
var MAX := ItemConfig.MAX_SLOTS


func _stacks(item_id: String, n: int, qty: int) -> Array:
	var out: Array = []
	for _i in n:
		out.append({"item_id": item_id, "quantity": qty})
	return out


func _expect_fail(inv: Array, reason: String) -> void:
	var before := JSON.stringify(inv)
	var r := CraftingRules.apply(inv, PLANKS)
	check(not r["ok"], "expected failure")
	check_eq(r["reason"], reason, "reason:")
	check(JSON.stringify(inv) == before, "inventory changed on failure")


func test_u0_real_recipe_config_is_valid() -> bool:
	var r := CraftingRules.validate_config(RecipeConfig.as_config())
	check(r["ok"], "; ".join(r["errors"]))
	return true


func test_u1_exact_three_wood_gives_two_planks() -> bool:
	var inv: Array = [{"item_id": "wood", "quantity": 3}]
	check(CraftingRules.apply(inv, PLANKS)["ok"])
	check_eq(InventoryRules.count(inv, "wood"), 0, "wood left:")
	check_eq(InventoryRules.count(inv, "plank"), 2, "planks:")
	check_eq(inv.size(), 1, "stacks:")
	return true


func test_u2_not_enough_leaves_inventory_unchanged() -> bool:
	_expect_fail([{"item_id": "wood", "quantity": 2}, {"item_id": "axe_basic", "quantity": 1}], "NotEnough")
	_expect_fail([], "NotEnough")
	return true


func test_u3_wood_taken_from_last_stack_first() -> bool:
	var inv: Array = [{"item_id": "wood", "quantity": 50}, {"item_id": "wood", "quantity": 2}]
	check(CraftingRules.apply(inv, PLANKS)["ok"])
	check_eq(JSON.stringify(inv), JSON.stringify([{"item_id": "wood", "quantity": 49}, {"item_id": "plank", "quantity": 2}]))
	return true


func test_u4_full_pack_no_stack_emptied_is_no_space() -> bool:
	var inv := _stacks("wood", MAX - 1, 50)
	inv.append({"item_id": "wood", "quantity": 10})
	check_eq(inv.size(), MAX)
	_expect_fail(inv, "NoSpace")
	return true


func test_u5_removal_frees_a_slot_for_the_planks() -> bool:
	var inv := _stacks("wood", MAX - 1, 50)
	inv.append({"item_id": "wood", "quantity": 3})
	check(CraftingRules.apply(inv, PLANKS)["ok"])
	check_eq(inv.size(), MAX, "slots:")
	check(InventoryRules.count(inv, "plank") == 2 and InventoryRules.count(inv, "wood") == (MAX - 1) * 50)
	return true


func test_u6_plank_stack_near_max_splits() -> bool:
	var inv: Array = [{"item_id": "plank", "quantity": 49}, {"item_id": "wood", "quantity": 5}]
	check(CraftingRules.apply(inv, PLANKS)["ok"])
	check_eq(JSON.stringify(inv), JSON.stringify([{"item_id": "plank", "quantity": 50}, {"item_id": "wood", "quantity": 2}, {"item_id": "plank", "quantity": 1}]))
	return true


func test_u7_unknown_items_still_use_slots() -> bool:
	var junk: Array = []
	for i in range(1, MAX):
		junk.append({"item_id": "old_item_%d" % i, "quantity": 1})
	var a: Array = [{"item_id": "wood", "quantity": 4}]
	a.append_array(junk.duplicate(true))
	_expect_fail(a, "NoSpace") # 1 wood left over: no slot freed
	var b: Array = [{"item_id": "wood", "quantity": 3}]
	b.append_array(junk.duplicate(true))
	check(CraftingRules.apply(b, PLANKS)["ok"])
	check(b.size() == MAX and InventoryRules.count(b, "plank") == 2 and InventoryRules.count(b, "old_item_1") == 1)
	return true


func _variant(mutate: Callable) -> Dictionary:
	var cfg: Dictionary = RecipeConfig.as_config().duplicate(true)
	mutate.call(cfg)
	return CraftingRules.validate_config(cfg)


func test_u8_config_check_rejects_tool_inputs_and_malformed_recipes() -> bool:
	var cases := {
		"tool": func(c): c["recipes"]["planks_basic"]["inputs"] = [{"item_id": "axe_basic", "quantity": 1}],
		"tool_among_others": func(c): c["recipes"]["planks_basic"]["inputs"].append({"item_id": "axe_basic", "quantity": 1}),
		"unknown_item": func(c): c["recipes"]["planks_basic"]["outputs"][0]["item_id"] = "gold_bar",
		"zero_qty": func(c): c["recipes"]["planks_basic"]["inputs"][0]["quantity"] = 0,
		"fraction_qty": func(c): c["recipes"]["planks_basic"]["outputs"][0]["quantity"] = 1.5,
		"string_qty": func(c): c["recipes"]["planks_basic"]["inputs"][0]["quantity"] = "3",
		"unknown_station": func(c): c["recipes"]["planks_basic"]["station"] = "anvil",
		"empty_inputs": func(c): c["recipes"]["planks_basic"]["inputs"] = [],
		"duplicate_input": func(c): c["recipes"]["planks_basic"]["inputs"].append({"item_id": "wood", "quantity": 1}),
		"bad_station_range": func(c): c["stations"]["sawhorse"]["interact_range"] = -1,
		"bad_recipe_id": func(c): c["recipes"]["bad id!"] = c["recipes"]["planks_basic"],
	}
	for name in cases:
		var r := _variant(cases[name])
		check(not r["ok"], "%s was accepted" % name)
		if name.begins_with("tool"):
			check("tool" in "; ".join(r["errors"]), "%s: error does not mention the tool rule" % name)
	return true
