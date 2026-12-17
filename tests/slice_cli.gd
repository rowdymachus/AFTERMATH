extends SceneTree
## G2 slice test: loads the real main scene with real Godot physics (Jolt), drives the
## player controller's own use/place/dismantle paths (aiming with the camera ray),
## then frees the scene (quit), loads it again (reload) and checks the state.
## Run: godot --headless --path . -s res://tests/slice_cli.gd   (exit 0 = all passed)
## Evidence category: in-engine headless scene test. Not an interactive playtest.

const SAVE_DIR := "user://test_saves/slice"
var failures: Array[String] = []
var passes := 0


func _initialize() -> void:
	_run.call_deferred()


func check(cond: bool, what: String) -> void:
	if cond:
		passes += 1
	else:
		failures.append(what)
		print("  FAIL ", what)


func _frames(n: int) -> void:
	for i in n:
		await physics_frame


func _clean_dir() -> void:
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	var d := DirAccess.open(SAVE_DIR)
	for f in d.get_files():
		d.remove(f)


func _load_main() -> Node:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	main.save_dir = SAVE_DIR
	root.add_child(main)
	await _frames(3)
	return main


## Stand at `at`, look at `target` (camera ray), wait for physics to settle.
func _stand(main: Node, at: Vector3, target: Vector3) -> void:
	var p: PlayerController = main.player
	p.global_position = at
	p.velocity = Vector3.ZERO
	await _frames(2)
	var flat := Vector3(target.x, p.global_position.y, target.z)
	if flat.distance_to(p.global_position) > 0.01:
		p.look_at(flat, Vector3.UP)
	p.camera.look_at(target, Vector3.UP)
	await _frames(1)


func _count(main: Node, item: String) -> int:
	return InventoryRules.count(main.world.session.save["inventory"], item)


func _run() -> void:
	_clean_dir()
	var main: Node = await _load_main()
	var world: WorldAdapter = main.world
	var p: PlayerController = main.player
	check(main.started, "fresh start loads a new save")
	check(p.is_on_floor(), "player stands on the ground")

	# 1. take tool
	await _stand(main, Vector3(-4.2, 0, 0), Vector3(-6, 0.8, 0))
	check(p.use()["ok"], "take axe from the rack")
	check(_count(main, "axe_basic") == 1, "axe in pack")
	check(p.use()["reason"] == "AlreadyOwned", "second axe refused")

	# 2. harvest (4 chops, 0.9 s cooldown simulated by waiting)
	await _stand(main, Vector3(20, 0, 0), Vector3(6, 1.5, 0))
	check(world.request({"kind": "harvest", "node_id": "oak_1"})["reason"] == "TooFar", "harvest from 14 m refused")
	await _stand(main, Vector3(4.0, 0, 0), Vector3(6, 0.8, 0))
	var chops := 0
	for i in 4:
		var r := p.use()
		if r["ok"]:
			chops += 1
		await create_timer(1.0).timeout
	check(chops == 4 and _count(main, "wood") == 8, "4 chops -> 8 wood (got %d chops, %d wood)" % [chops, _count(main, "wood")])
	check(p.use()["reason"] == "Depleted", "tree depleted after 4 (aimed at the stump)")

	# 3. craft: 8 wood -> 2 crafts -> 4 planks + 2 wood
	await _stand(main, Vector3(0, 0, 4.0), Vector3(0, 0.5, 6))
	for i in 2:
		check(p.use()["ok"], "craft %d" % i)
		await create_timer(1.1).timeout
	check(_count(main, "plank") == 4 and _count(main, "wood") == 2, "planks 4, wood 2 (got %d, %d)" % [_count(main, "plank"), _count(main, "wood")])
	check(p.use()["reason"] == "NotEnough", "third craft: not enough wood")

	# 4. place a wall in the build area, looking at the ground
	await _stand(main, Vector3(0, 0, -8), Vector3(0.3, 0, -11.2))
	var placed := p.place()
	check(placed["ok"], "place wall (%s)" % placed.get("reason"))
	await _frames(2)
	check(world.wall_keys().size() == 1, "one wall body in the world")
	check(_count(main, "plank") == 0, "4 planks spent")
	var key: String = placed.get("key", "")
	await create_timer(0.6).timeout
	check(p.place()["reason"] in ["Occupied", "NotEnough"], "duplicate place refused")

	# refusals that need the real world
	var save_before := JSON.stringify(world.session.save)
	await create_timer(0.6).timeout
	check(world.request({"kind": "place", "type": "plank_wall", "x": 6.2, "z": 1.0, "r": 0})["reason"] in ["TooFar", "TooCloseToFixture"], "next to the tree refused")
	var far := world.request({"kind": "place", "type": "plank_wall", "x": 30, "z": 30, "r": 0})
	check(far["reason"] == "TooFar", "far place refused")
	p.global_position = Vector3(0, 0, -8)
	await _frames(2)
	# real physics: past the map edge there is no ground (ground ends at z = -40)
	p.global_position = Vector3(0, 0, -38.5)
	await _frames(3)
	var off_map := world.request({"kind": "place", "type": "plank_wall", "x": 0.4, "z": -42, "r": 0})
	check(off_map["reason"] == "NoGround", "past the map edge: NoGround (got %s)" % off_map["reason"])
	# real physics: a 40 degree ramp on the ground layer is too steep
	var ramp := StaticBody3D.new()
	ramp.collision_layer = WorldAdapter.LAYER_GROUND
	var rc := CollisionShape3D.new()
	var rs := BoxShape3D.new()
	rs.size = Vector3(6, 0.2, 6)
	rc.shape = rs
	ramp.add_child(rc)
	ramp.position = Vector3(10, 0.5, -20)
	ramp.rotation_degrees = Vector3(40, 0, 0)
	main.add_child(ramp)
	p.global_position = Vector3(10, 0, -15.5)
	await _frames(3)
	var steep := world.request({"kind": "place", "type": "plank_wall", "x": 10.4, "z": -20, "r": 0})
	check(steep["reason"] == "TooSteep", "40 degree ramp: TooSteep (got %s)" % steep["reason"])
	ramp.queue_free()
	p.global_position = Vector3(0, 0, -8)
	await _frames(3)
	check(world.request({"kind": "place", "type": "plank_wall", "x": "0", "z": 0, "r": 0})["reason"] == "BadPosition", "malformed place refused")
	check(world.request({"kind": "fly"})["reason"] == "BadIntent", "malformed intent refused")
	check(JSON.stringify(world.session.save) == save_before, "refusals left the save byte-identical")

	# 5. jump test: the wall is taller than the jump
	var wall: StaticBody3D = world._walls[key]
	var wall_z: float = wall.global_position.z
	p.global_position = Vector3(wall.global_position.x, 0, wall_z + 1.2)
	p.rotation = Vector3.ZERO
	await _frames(3)
	var peak := 0.0
	for i in 90:
		if i % 20 == 0:
			p.jump()
		p.velocity.z = -PlayerController.SPEED # push into the wall
		await physics_frame
		peak = maxf(peak, p.global_position.y)
	check(p.global_position.z > wall_z, "player could not jump over the wall (z %.2f vs wall %.2f)" % [p.global_position.z, wall_z])
	check(peak > 0.8 and peak < 1.3, "jump apex ~1.03 m (got %.2f)" % peak)

	# 6. dismantle, place again, save, quit, reload
	await _stand(main, Vector3(0, 0, -8), wall.global_position)
	await create_timer(0.6).timeout
	var d := p.dismantle()
	check(d["ok"], "dismantle (%s)" % d.get("reason"))
	await _frames(2)
	check(world.wall_keys().size() == 0 and _count(main, "plank") == 2, "wall gone, 2 planks back")
	await create_timer(0.6).timeout
	check(world.request({"kind": "dismantle", "key": key})["reason"] == "UnknownStructure", "replayed dismantle: no second refund")
	check(_count(main, "plank") == 2, "still 2 planks")

	# give back enough for one more wall through the real loop: chop after regrow is 180 s,
	# so instead place nothing more; persist what we have
	var expected := JSON.stringify(world.session.save["inventory"])
	main.queue_free()               # quit: WorldAdapter saves on exit
	await _frames(2)
	check(FileAccess.file_exists(SAVE_DIR.path_join("save.json")), "save file written on quit")

	var main2: Node = await _load_main()
	var w2: WorldAdapter = main2.world
	check(main2.started, "reload succeeds")
	check(JSON.stringify(w2.session.save["inventory"]) == expected, "inventory identical after reload")
	check(w2.wall_keys().size() == 0, "no walls after reload (dismantled one stays gone)")

	# place -> quit -> reload keeps the wall: hand the session 4 planks through a craft-free path
	# is not allowed (no cheats). Use the test save instead: write a save with planks, reload.
	main2.queue_free()
	await _frames(2)
	var s := SaveSchema.create_template()
	SaveSchema.normalize(s, 1)
	InventoryRules.add(s["inventory"], "plank", 8)
	LocalSaveBackend.new(SAVE_DIR).save(s)
	var main3: Node = await _load_main()
	await _stand(main3, Vector3(0, 0, -8), Vector3(0.3, 0, -11.2))
	var placed3: Dictionary = main3.player.place()
	check(placed3["ok"], "place on reloaded save (%s)" % placed3.get("reason"))
	main3.queue_free()
	await _frames(2)
	var main4: Node = await _load_main()
	check(main4.world.wall_keys() == [placed3.get("key")], "wall rebuilt from the save after reload")
	await _stand(main4, Vector3(0, 0, -8), Vector3(0.3, 0, -11.2))
	check(main4.player.place()["reason"] == "Occupied", "reloaded wall still occupies its edge")
	main4.queue_free()
	await _frames(2)

	# corrupt save: the game must refuse to start and leave the file alone
	var f := FileAccess.open(SAVE_DIR.path_join("save.json"), FileAccess.WRITE)
	f.store_string("{broken")
	f.close()
	var f2 := FileAccess.open(SAVE_DIR.path_join("save.json.bak"), FileAccess.WRITE)
	f2.store_string("")
	f2.close()
	var main5: Node = await _load_main()
	check(not main5.started, "unusable saves: game does not start")
	main5.queue_free()
	await _frames(2)
	check(FileAccess.get_file_as_string(SAVE_DIR.path_join("save.json")) == "{broken", "broken save not overwritten on exit")

	_clean_dir()
	print("AFTERMATH slice: %d passed, %d failed" % [passes, failures.size()])
	quit(0 if failures.is_empty() else 1)
