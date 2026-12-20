extends UnitTest
## The trusted session: intents in, validated mutations out.

var t := 100.0
var player_pos := Vector3.ZERO


func _session(inventory: Array = []) -> GameSession:
	var save := SaveSchema.create_template()
	save["inventory"] = inventory
	SaveSchema.normalize(save, 1)
	GameSession.normalize_claims(save)   # fixtures holding an axe are already-claimed saves
	var s := GameSession.new(save)
	s.clock = func() -> float: return t
	s.wall_clock = func() -> int: return 1_800_000_000 + int(t)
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
	check_eq(s.handle_intent({"kind": "take_tool", "giver_id": "rack_1"})["reason"], "AlreadyClaimed")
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
	check_eq(s.node_remaining("oak_1"), 4, "node not consumed on refusal:")
	check(not s.save["resources"].has("oak_1"), "no resource entry written on refusal")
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


# ---------------------------------------------------------------- building (G1 batch 2)

func _builder(planks: int = 20) -> GameSession:
	var inv: Array = []
	if planks > 0:
		InventoryRules.add(inv, "plank", planks)
	var s := _session(inv)
	player_pos = Vector3(20, 0, 20) # far from the registered fixtures near the origin
	return s


func _place(s: GameSession, x: float, z: float, r: int) -> Dictionary:
	t += 1.0
	return s.handle_intent({"kind": "place", "type": "plank_wall", "x": x, "z": z, "r": r})


func test_g10_place_costs_planks_and_saves_a_snapped_record() -> bool:
	var s := _builder()
	var r := _place(s, 21.3, 23.9, 0)
	check(r["ok"], r["reason"])
	check_eq(InventoryRules.count(s.save["inventory"], "plank"), 16)
	check_eq(s.save["structures"].size(), 1)
	var rec: Dictionary = s.save["structures"][0]
	check(rec["x"] == 21.0 and rec["z"] == 24.0 and rec["r"] == 0, str(rec))
	check(is_equal_approx(rec["h"], 2.4), str(rec))
	check_eq(SaveSchema.check_invariants(s.save), "")
	return true


func test_g11_place_refusals_change_nothing() -> bool:
	var s := _builder(3)
	check_eq(_place(s, 21, 24, 0)["reason"], "NotEnough")
	s = _builder()
	check(_place(s, 21, 24, 0)["ok"])
	check_eq(_place(s, 21.4, 23.8, 0)["reason"], "Occupied", "same edge:")
	check_eq(_place(s, 60, 60, 0)["reason"], "TooFar")
	check_eq(_place(s, 20.2, 20.0, 0)["reason"], "PlayerInTheWay")
	player_pos = Vector3(1, 0, 4)
	check_eq(_place(s, 1, 2, 0)["reason"], "TooCloseToFixture", "next to the sawhorse:")
	player_pos = Vector3(20, 0, 20)
	check(_place(s, 23, 20, 0)["ok"], "second wall")
	check_eq(s.handle_intent({"kind": "place", "type": "plank_wall", "x": 25, "z": 20, "r": 0})["reason"], "Cooldown")
	check_eq(_place(s, 23, 20, 7)["reason"], "BadRotation")
	check_eq(_place(s, NAN, 20, 0)["reason"], "BadPosition")
	check_eq(s.save["structures"].size(), 2, "only the two valid walls:")
	check_eq(InventoryRules.count(s.save["inventory"], "plank"), 12)
	return true


func test_g12_ground_and_obstacles_come_from_the_world_side() -> bool:
	var s := _builder()
	s.ground_provider = func(points: Array[Vector2]) -> Dictionary:
		return {"heights": [0.0, 0.0, 0.9, 0.0, 0.0], "normals_y": [1.0, 1.0, 1.0, 1.0, 1.0]}
	check_eq(_place(s, 23, 20, 0)["reason"], "Uneven")
	s.ground_provider = func(points: Array[Vector2]) -> Dictionary:
		return {"heights": [1.0, 1.2, 1.0, 1.0, 1.0], "normals_y": [1.0, 1.0, 1.0, 1.0, 1.0]}
	s.overlap_provider = func(_b: Dictionary) -> bool: return true
	check_eq(_place(s, 23, 20, 0)["reason"], "Blocked")
	s.overlap_provider = func(_b: Dictionary) -> bool: return false
	var r := _place(s, 23, 20, 0)
	check(r["ok"], r["reason"])
	check(is_equal_approx(r["record"]["y"], 1.0) and is_equal_approx(r["record"]["h"], 2.6), str(r["record"]))
	return true


func test_g13_cannot_wall_yourself_in() -> bool:
	# 2 x 1 cell room around the player; the closing wall is away from the player,
	# so only the enclosure rule can refuse it
	var s := _builder(100)
	player_pos = Vector3(21, 0, 21)
	for w in [[21, 20, 0], [23, 20, 0], [21, 22, 0], [23, 22, 0], [20, 21, 1]]:
		check(_place(s, w[0], w[1], w[2])["ok"], str(w))
	var r := _place(s, 24, 21, 1) # closes the room 2.6 m from the player
	check_eq(r["reason"], "WouldEnclose")
	return true


func test_g14_dismantle_refunds_and_frees_the_edge() -> bool:
	var s := _builder(4)
	var r := _place(s, 23, 20, 0)
	check(r["ok"], r["reason"])
	t += 1.0
	var d := s.handle_intent({"kind": "dismantle", "key": r["key"]})
	check(d["ok"], d["reason"])
	check_eq(InventoryRules.count(s.save["inventory"], "plank"), 2, "refund 2 of 4:")
	check_eq(s.save["structures"].size(), 0)
	t += 1.0
	check_eq(s.handle_intent({"kind": "dismantle", "key": r["key"]})["reason"], "UnknownStructure")
	check_eq(s.handle_intent({"kind": "dismantle", "key": 5})["reason"], "BadIntent")
	return true


func test_g15_dismantle_far_or_full_pack_is_refused() -> bool:
	var s := _builder(4)
	var key: String = _place(s, 23, 20, 0)["key"]
	player_pos = Vector3(60, 0, 60)
	t += 1.0
	var before_far := SaveSchema.to_json(s.save)
	check_eq(s.handle_intent({"kind": "dismantle", "key": key})["reason"], "TooFar")
	check_eq(SaveSchema.to_json(s.save), before_far, "far refusal: complete save bytes unchanged:")
	player_pos = Vector3(20, 0, 20)
	for i in ItemConfig.MAX_SLOTS - s.save["inventory"].size():
		s.save["inventory"].append({"item_id": "wood", "quantity": 50})
	s.dirty = false
	t += 1.0
	var before := SaveSchema.to_json(s.save)       # complete serialized save, immediately before
	var inv_before := JSON.stringify(s.save["inventory"])
	check_eq(s.handle_intent({"kind": "dismantle", "key": key})["reason"], "InventoryFull")
	check_eq(s.save["structures"].size(), 1, "wall still there:")
	check_eq(s._find_structure(key), 0, "same wall, same key:")
	check_eq(JSON.stringify(s.save["inventory"]), inv_before, "inventory unchanged:")
	check_eq(SaveSchema.to_json(s.save), before, "full-pack refusal: complete save bytes unchanged:")
	check(not s.dirty, "nothing marked for saving")
	return true


func test_g16_built_walls_survive_save_and_reload() -> bool:
	var s := _builder()
	check(_place(s, 23, 20, 0)["ok"])
	check(_place(s, 24, 21, 1)["ok"])
	var back: Dictionary = SaveSchema.from_json(SaveSchema.to_json(s.save))["data"]
	SaveSchema.migrate(back)
	check(SaveSchema.normalize(back, 1)["ok"])
	check_eq(back["structures"].size(), 2)
	check_eq(back["quarantine"].size(), 0)
	var s2 := GameSession.new(back)
	s2.player_position_provider = func() -> Vector3: return player_pos
	s2.clock = func() -> float: return t + 10.0
	check_eq(s2.handle_intent({"kind": "place", "type": "plank_wall", "x": 23, "z": 20, "r": 0})["reason"], "Occupied", "reloaded walls still block:")
	return true



func test_g17_tree_state_is_in_the_save_and_survives_reload() -> bool:
	var s := _session(_axe())
	for i in 4:
		t += 1.0
		check(s.handle_intent({"kind": "harvest", "node_id": "oak_1"})["ok"], "chop %d" % i)
	var e: Dictionary = s.save["resources"]["oak_1"]
	check_eq(e["remaining"], 0)
	check_eq(e["regrow_at"], 1_800_000_000 + int(t) + int(ResourceConfig.NODE_TYPES["oak_tree"]["respawn_seconds"]))
	# quit -> reload: a fresh session on the reloaded save sees a stump
	var back: Dictionary = SaveSchema.from_json(SaveSchema.to_json(s.save))["data"]
	SaveSchema.migrate(back)
	check(SaveSchema.normalize(back, 1)["ok"])
	var s2 := GameSession.new(back)
	s2.player_position_provider = func() -> Vector3: return player_pos
	s2.clock = func() -> float: return 0.0
	s2.wall_clock = func() -> int: return 1_800_000_000 + int(t) + 10
	s2.register_node("oak_1", "oak_tree", Vector3(2, 0, 0))
	check_eq(s2.node_remaining("oak_1"), 0, "still depleted after reload:")
	check_eq(s2.handle_intent({"kind": "harvest", "node_id": "oak_1"})["reason"], "Depleted")
	check_eq(InventoryRules.count(s2.save["inventory"], "wood"), 8, "inventory kept:")
	# real time passes (even while the game is closed): it regrows
	s2.wall_clock = func() -> int: return 1_800_000_000 + int(t) + 181
	check_eq(s2.node_remaining("oak_1"), 4)
	check(s2.handle_intent({"kind": "harvest", "node_id": "oak_1"})["ok"], "regrown after reload")
	check_eq(s2.save["resources"]["oak_1"]["remaining"], 3)
	return true



func test_g18_resource_entries_apply_only_to_registered_nodes() -> bool:
	var save := SaveSchema.create_template()
	save["resources"] = {
		"oak_1": {"remaining": 1, "regrow_at": 0},
		"removed_tree": {"remaining": 0, "regrow_at": 1_900_000_000}, # no such node in the scene
	}
	SaveSchema.normalize(save, 1)
	var s := GameSession.new(save)
	s.wall_clock = func() -> int: return 1_800_000_000
	s.player_position_provider = func() -> Vector3: return Vector3.ZERO
	s.register_node("oak_1", "oak_tree", Vector3(2, 0, 0))
	s.register_node("oak_2", "oak_tree", Vector3(-2, 0, 0))
	check_eq(s.node_remaining("oak_1"), 1, "known node uses its entry:")
	check_eq(s.node_remaining("oak_2"), 4, "known node without entry is full:")
	check_eq(s.handle_intent({"kind": "harvest", "node_id": "removed_tree"})["reason"], "UnknownNode", "unknown entry never applied:")
	check(s.save["resources"].has("removed_tree"), "unknown but well-formed entry kept untouched (forward compatible)")
	return true


func test_g19_duplicate_node_registration_is_refused() -> bool:
	var s := _session()
	check(not s.register_node("oak_1", "oak_tree", Vector3(50, 0, 50)), "second oak_1 refused")
	check_eq(s.nodes["oak_1"]["position"], Vector3(2, 0, 0), "first registration kept:")
	check(not s.register_node("", "oak_tree", Vector3.ZERO), "empty id refused")
	check(not s.register_node("bad id!", "oak_tree", Vector3.ZERO), "invalid id refused")
	check(not s.register_node("x", "no_such_type", Vector3.ZERO), "unknown type refused")
	return true



func test_g20_spawn_point_is_kept_clear() -> bool:
	# Roblox StructureConfig: KeepClearOfFixtures covers "resource nodes, workstations,
	# tool racks, spawns". The Godot port missed spawns (audit of 1af1c7c).
	var s := _builder()
	s.register_spawn(Vector3(24, 0, 20))
	check_eq(_place(s, 24.4, 22, 0)["reason"], "TooCloseToFixture", "2 m from the spawn:")
	check(_place(s, 17, 20, 0)["ok"], "a wall well away from the spawn is still fine")
	return true


func test_g21_preview_matches_place_and_changes_nothing() -> bool:
	var s := _builder(8)
	s.register_spawn(Vector3(24, 0, 20))
	var cases := [
		[23, 20, 0], [24.4, 22, 0], [60, 60, 0], [20.2, 20.0, 0], [17, 20, 0], [17.3, 19.8, 0], [17, 21, 1], [NAN, 0, 0], [0, 0, 5],
	]
	for c in cases:
		t += 1.0
		var before := SaveSchema.to_json(s.save)
		var dirty_before := s.dirty
		var pv := s.preview_place("plank_wall", c[0], c[1], c[2])
		check_eq(SaveSchema.to_json(s.save), before, "preview %s changed the save:" % str(c))
		check_eq(s.dirty, dirty_before, "preview %s marked dirty:" % str(c))
		var real := s.handle_intent({"kind": "place", "type": "plank_wall", "x": c[0], "z": c[1], "r": c[2]})
		check_eq(pv["ok"], real["ok"], "preview vs place ok for %s (%s / %s):" % [str(c), pv["reason"], real["reason"]])
		check_eq(pv["reason"], real["reason"], "preview vs place reason for %s:" % str(c))
		if real["ok"]:
			check_eq(pv["key"], real["key"], "same edge key:")
	# no planks: preview says NotEnough exactly like a real place would
	var poor := _builder(0)
	t += 1.0
	check_eq(poor.preview_place("plank_wall", 23, 20, 0)["reason"], "NotEnough")
	check_eq(poor.handle_intent({"kind": "place", "type": "plank_wall", "x": 23, "z": 20, "r": 0})["reason"], "NotEnough")
	# preview does not start or check the build cooldown
	var s2 := _builder(8)
	t += 1.0
	check(s2.handle_intent({"kind": "place", "type": "plank_wall", "x": 23, "z": 20, "r": 0})["ok"])
	check(s2.preview_place("plank_wall", 25, 20, 0)["ok"], "preview right after a place is not a Cooldown")
	check_eq(s2.handle_intent({"kind": "place", "type": "plank_wall", "x": 25, "z": 20, "r": 0})["reason"], "Cooldown", "the real place still is:")
	return true


func test_g22_starter_axe_is_a_durable_one_time_claim() -> bool:
	var s := _session()
	player_pos = Vector3(-2, 0, 0)      # at the rack
	var first := s.handle_intent({"kind": "take_tool", "giver_id": "rack_1"})
	check(first["ok"], str(first))
	check_eq(s.save[GameSession.CLAIMS].get(GameSession.STARTER_CLAIM), true, "claim recorded with the axe:")
	check_eq(s.handle_intent({"kind": "take_tool", "giver_id": "rack_1"})["reason"], "AlreadyClaimed")
	# the axe is gone (by any future means): the claim still stands - no second axe
	s.save["inventory"] = []
	check_eq(s.handle_intent({"kind": "take_tool", "giver_id": "rack_1"})["reason"], "AlreadyClaimed", "after losing the axe:")
	check_eq(InventoryRules.count(s.save["inventory"], "axe_basic"), 0, "no axe re-granted:")
	# the claim travels in the PLAYER file
	var parts := SplitSaveStore.split(s.save, "local")
	check(parts["player"].has(GameSession.CLAIMS) and not parts["world"].has(GameSession.CLAIMS), "claims live in the player file")
	check_eq(SplitSaveStore.join(parts["world"], parts["player"])[GameSession.CLAIMS].get(GameSession.STARTER_CLAIM), true, "and come back:")
	return true


func test_g23_claim_migration_and_invariant() -> bool:
	var old := SaveSchema.create_template()
	old["inventory"] = [{"item_id": "axe_basic", "quantity": 1}]
	SaveSchema.normalize(old, 1)
	check(GameSession.normalize_claims(old) != "", "an old save holding the axe gets the claim")
	check_eq(old[GameSession.CLAIMS][GameSession.STARTER_CLAIM], true)
	var fresh := SaveSchema.create_template()
	SaveSchema.normalize(fresh, 1)
	check_eq(GameSession.normalize_claims(fresh), "", "a fresh save: no note")
	check_eq(fresh[GameSession.CLAIMS], {}, "and no claim yet:")
	var odd := SaveSchema.create_template()
	SaveSchema.normalize(odd, 1)
	odd[GameSession.CLAIMS] = {GameSession.STARTER_CLAIM: "yes"}
	GameSession.normalize_claims(odd)
	check_eq(odd[GameSession.CLAIMS][GameSession.STARTER_CLAIM], true, "an odd value is read as claimed (fail closed):")
	var garbage := SaveSchema.create_template()
	SaveSchema.normalize(garbage, 1)
	garbage[GameSession.CLAIMS] = [1, 2]
	check(GameSession.normalize_claims(garbage) != "", "garbage claims rebuilt")
	# invariant: holding the axe without a claim is never a valid committed state
	var bad := SaveSchema.create_template()
	bad["inventory"] = [{"item_id": "axe_basic", "quantity": 1}]
	bad[GameSession.CLAIMS] = {}
	check(GameSession.claims_problem(bad) != "", "axe without claim is an invariant violation")
	bad[GameSession.CLAIMS] = {GameSession.STARTER_CLAIM: true}
	check_eq(GameSession.claims_problem(bad), "")
	# a session built on an old save marks itself dirty so the migrated claim is saved
	var old2 := SaveSchema.create_template()
	old2["inventory"] = [{"item_id": "axe_basic", "quantity": 1}]
	SaveSchema.normalize(old2, 1)
	var s := GameSession.new(old2)
	check(s.dirty, "a session built on an old axe-holding save is dirty, so the migrated claim gets saved")
	check_eq(s.save[GameSession.CLAIMS].get(GameSession.STARTER_CLAIM), true, "session holds the claim:")
	return true


func test_g24_a_corrupt_claim_record_never_resets_the_claim() -> bool:
	# no axe held, but the claim record is damaged: must stay CLAIMED (fail closed)
	for bad in ["yes", 1, [true], true, null]:
		var d := {"inventory": [], "claims": bad}
		var note := GameSession.normalize_claims(d)
		check(GameSession._is_true(d["claims"].get(GameSession.STARTER_CLAIM)), "claims=%s: reset to unclaimed (%s)" % [str(bad), note])
		check(note != "", "claims=%s: a note is recorded" % str(bad))
	# a missing record (older save without the field) and no axe: unclaimed, nothing invented
	var fresh := {"inventory": []}
	GameSession.normalize_claims(fresh)
	check(not GameSession._is_true(fresh["claims"].get(GameSession.STARTER_CLAIM)), "missing record + no axe stays unclaimed")
	# a well-formed claim is never cleared by normalization, with or without the axe
	var kept := {"inventory": [], "claims": {"starter_axe": true}}
	GameSession.normalize_claims(kept)
	check(kept["claims"]["starter_axe"] == true, "true claim kept")
	return true
