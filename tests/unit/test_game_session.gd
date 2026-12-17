extends UnitTest
## The trusted session: intents in, validated mutations out.

var t := 100.0
var player_pos := Vector3.ZERO


func _session(inventory: Array = []) -> GameSession:
	var save := SaveSchema.create_template()
	save["inventory"] = inventory
	SaveSchema.normalize(save, 1)
	var s := GameSession.new(save)
	s.clock = func() -> float: return t
	s.player_position_provider = func() -> Vector3: return player_pos
	s.register_node("oak_1", "oak_tree", Vector3(2, 0, 0))
	s.register_station("saw_1", "sawhorse", Vector3(0, 0, 2))
	s.register_giver("rack_1", Vector3(-2, 0, 0))
	t = 100.0
	player_pos = Vector3.ZERO
	return s


func _axe() -> Array:
	return [{"item_id": "axe_basic", "quantity": 1}]


func test_g01_harvest_adds_wood_and_depletes_node() -> bool:
	var s := _session(_axe())
	var r := s.handle_intent({"kind": "harvest", "node_id": "oak_1"})
	check(r["ok"], r["reason"])
	check_eq(InventoryRules.count(s.save["inventory"], "wood"), 2)
	check_eq(r["remaining"], 3)
	check(s.dirty, "dirty after a change")
	return true


func test_g02_harvest_refusals() -> bool:
	var s := _session()
	check_eq(s.handle_intent({"kind": "harvest", "node_id": "oak_1"})["reason"], "NoTool")
	s = _session(_axe())
	player_pos = Vector3(50, 0, 0)
	check_eq(s.handle_intent({"kind": "harvest", "node_id": "oak_1"})["reason"], "TooFar")
	player_pos = Vector3.ZERO
	check_eq(s.handle_intent({"kind": "harvest", "node_id": "nope"})["reason"], "UnknownNode")
	check(s.handle_intent({"kind": "harvest", "node_id": "oak_1"})["ok"])
	check_eq(s.handle_intent({"kind": "harvest", "node_id": "oak_1"})["reason"], "Cooldown")
	check_eq(InventoryRules.count(s.save["inventory"], "wood"), 2, "refusals changed nothing:")
	return true


func test_g03_node_depletes_then_regrows() -> bool:
	var s := _session(_axe())
	for i in 4:
		t += 1.0
		check(s.handle_intent({"kind": "harvest", "node_id": "oak_1"})["ok"], "harvest %d" % i)
	t += 1.0
	check_eq(s.handle_intent({"kind": "harvest", "node_id": "oak_1"})["reason"], "Depleted")
	t += ResourceConfig.NODE_TYPES["oak_tree"]["respawn_seconds"]
	check(s.handle_intent({"kind": "harvest", "node_id": "oak_1"})["ok"], "regrown")
	check_eq(InventoryRules.count(s.save["inventory"], "wood"), 10)
	return true


func test_g04_craft_through_the_session() -> bool:
	var s := _session([{"item_id": "wood", "quantity": 3}])
	var r := s.handle_intent({"kind": "craft", "station_id": "saw_1", "recipe_id": "planks_basic"})
	check(r["ok"], r["reason"])
	check_eq(InventoryRules.count(s.save["inventory"], "plank"), 2)
	t += 0.1
	check_eq(s.handle_intent({"kind": "craft", "station_id": "saw_1", "recipe_id": "planks_basic"})["reason"], "Cooldown")
	t += 5.0
	check_eq(s.handle_intent({"kind": "craft", "station_id": "saw_1", "recipe_id": "planks_basic"})["reason"], "NotEnough")
	player_pos = Vector3(0, 0, 40)
	check_eq(s.handle_intent({"kind": "craft", "station_id": "saw_1", "recipe_id": "planks_basic"})["reason"], "TooFar")
	return true


func test_g05_intent_cannot_smuggle_quantities_or_recipes() -> bool:
	var s := _session(_axe())
	# extra fields are ignored: quantity, recipe contents, position all come from trusted state
	var r := s.handle_intent({"kind": "harvest", "node_id": "oak_1", "quantity": 999, "position": Vector3(2, 0, 0)})
	check(r["ok"])
	check_eq(InventoryRules.count(s.save["inventory"], "wood"), 2, "quantity ignored:")
	t += 5.0
	r = s.handle_intent({"kind": "craft", "station_id": "saw_1", "recipe_id": "planks_basic",
		"recipe": {"inputs": [], "outputs": [{"item_id": "plank", "quantity": 50}]}})
	check(not r["ok"], "fake recipe contents must not apply")
	check_eq(InventoryRules.count(s.save["inventory"], "plank"), 0)
	return true


func test_g06_malformed_intents_are_rejected() -> bool:
	var s := _session(_axe())
	for bad in [null, 5, "harvest", [], {}, {"kind": 1}, {"kind": "teleport"},
			{"kind": "harvest"}, {"kind": "harvest", "node_id": 5}, {"kind": "harvest", "node_id": "a b"},
			{"kind": "harvest", "node_id": "x".repeat(65)}, {"kind": "craft", "station_id": "saw_1"}]:
		var r := s.handle_intent(bad)
		check(not r["ok"] and r["reason"] == "BadIntent", "%s -> %s" % [str(bad), str(r)])
	check(not s.dirty, "nothing changed")
	return true


func test_g07_starter_axe_once() -> bool:
	var s := _session()
	player_pos = Vector3(-2, 0, 0)
	check(s.handle_intent({"kind": "take_tool", "giver_id": "rack_1"})["ok"])
	check_eq(s.handle_intent({"kind": "take_tool", "giver_id": "rack_1"})["reason"], "AlreadyOwned")
	check_eq(InventoryRules.count(s.save["inventory"], "axe_basic"), 1)
	return true


func test_g08_full_pack_refuses_harvest_without_change() -> bool:
	var inv := _axe()
	for i in ItemConfig.MAX_SLOTS - 1:
		inv.append({"item_id": "plank", "quantity": 50})
	var s := _session(inv)
	var before := JSON.stringify(s.save)
	check_eq(s.handle_intent({"kind": "harvest", "node_id": "oak_1"})["reason"], "InventoryFull")
	check_eq(JSON.stringify(s.save), before, "save unchanged:")
	check_eq(s.nodes["oak_1"]["remaining"], 4, "node not consumed on refusal:")
	return true


func test_g09_state_changed_signal_and_invariants_hold() -> bool:
	var s := _session(_axe())
	var seen := [0]
	s.state_changed.connect(func(_save): seen[0] += 1)
	s.handle_intent({"kind": "harvest", "node_id": "oak_1"})
	s.handle_intent({"kind": "harvest", "node_id": "nope"})
	check_eq(seen[0], 1, "one signal per committed change:")
	check_eq(SaveSchema.check_invariants(s.save), "")
	return true
