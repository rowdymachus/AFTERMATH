extends SceneTree
## G2 slice test: loads the real main scene with real Godot physics (Jolt), drives the
## player controller's own use/place/dismantle paths (aiming with the camera ray),
## then frees the scene (quit), loads it again (reload) and checks the state.
## Run: godot --headless --path . -s res://tests/slice_cli.gd   (exit 0 = all passed)
## Evidence category: in-engine headless scene test. Not an interactive playtest.

const SAVE_DIR := "user://test_saves/slice"
var failures: Array[String] = []
var passes := 0


const WATCHDOG_SECONDS := 240.0
var _finished := false


func _initialize() -> void:
	# GDScript has no exceptions: a script error inside _run() stops the coroutine and
	# the run would hang. The watchdog turns that into a loud failure.
	create_timer(WATCHDOG_SECONDS).timeout.connect(func() -> void:
		if not _finished:
			print("  FAIL WATCHDOG: the slice run did not finish in %d s (script error or hang). Last check: SL%02d" % [WATCHDOG_SECONDS, _n])
			print("AFTERMATH slice: %d passed, %d failed + did not finish" % [passes, failures.size()])
			quit(1))
	_run.call_deferred()


var _n := 0


## Checks are numbered SL01, SL02, ... in run order; every line is printed so the
## report can cite exact IDs.
func check(cond: bool, what: String) -> void:
	_n += 1
	var id := "SL%02d" % _n
	if cond:
		passes += 1
		print("  PASS %s %s" % [id, what])
	else:
		failures.append(id)
		print("  FAIL %s %s" % [id, what])


func _frames(n: int) -> void:
	for i in n:
		await physics_frame


func _clean_dir() -> void:
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	var d := DirAccess.open(SAVE_DIR)
	for sub in d.get_directories(): # world.lock/, world.commit/ and their stale copies
		for f in DirAccess.get_files_at(SAVE_DIR.path_join(sub)):
			DirAccess.remove_absolute(SAVE_DIR.path_join(sub).path_join(f))
		DirAccess.remove_absolute(SAVE_DIR.path_join(sub))
	for f in d.get_files():
		d.remove(f)


## Test setup only: start the next load from this state. Written as a G2 save.json into
## an empty directory, so it also goes through the G2 -> split migration on load.
func _seed(s: Dictionary) -> void:
	_clean_dir()
	check_setup(LocalSaveBackend.new(SAVE_DIR).save(s)["ok"])


func check_setup(ok: bool) -> void:
	if not ok:
		print("  SETUP FAILED")
		failures.append("setup")


func _load_main() -> Node:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	main.save_dir = SAVE_DIR
	root.add_child(main)
	await _frames(3)
	return main


## The game's own teleport (spawn-style), then wait out the movement grace so actions
## are allowed again. A raw position change would be judged as impossible movement.
func _tp(main: Node, at: Vector3) -> void:
	main.world.teleport_player(at)
	# real time, like the game's own clock: a SceneTree timer counts frame time, which runs
	# ahead after a slow start-up frame, and then the first action was refused with "Grace"
	var until := Time.get_ticks_msec() + int((MovementRules.CONFIG["spawn_grace_seconds"] + 0.25) * 1000.0)
	while Time.get_ticks_msec() < until:
		await physics_frame


## Stand at `at`, look at `target` (camera ray), wait for physics to settle.
func _stand(main: Node, at: Vector3, target: Vector3) -> void:
	var p: PlayerController = main.player
	await _tp(main, at)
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
	check(p.use()["reason"] == "AlreadyClaimed", "second axe refused (one-time claim)")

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
	await _tp(main, Vector3(0, 0, -8))
	# real physics: past the map edge there is no ground (ground ends at z = -40)
	await _tp(main, Vector3(0, 0, -38.5))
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
	await _tp(main, Vector3(10, 0, -15.5))
	var steep := world.request({"kind": "place", "type": "plank_wall", "x": 10.4, "z": -20, "r": 0})
	check(steep["reason"] == "TooSteep", "40 degree ramp: TooSteep (got %s)" % steep["reason"])
	ramp.queue_free()
	await _tp(main, Vector3(0, 0, -8))
	check(world.request({"kind": "place", "type": "plank_wall", "x": "0", "z": 0, "r": 0})["reason"] == "BadPosition", "malformed place refused")
	check(world.request({"kind": "fly"})["reason"] == "BadIntent", "malformed intent refused")
	check(JSON.stringify(world.session.save) == save_before, "refusals left the save byte-identical")

	# 5. jump test: the wall is taller than the jump
	var wall: StaticBody3D = world._walls[key]
	var wall_z: float = wall.global_position.z
	await _tp(main, Vector3(wall.global_position.x, 0, wall_z + 1.2))
	p.rotation = Vector3.ZERO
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
	check(FileAccess.file_exists(SAVE_DIR.path_join("world.json")) and FileAccess.file_exists(SAVE_DIR.path_join("player_local.json")), "save files written on quit (world + player)")

	var main2: Node = await _load_main()
	var w2: WorldAdapter = main2.world
	check(main2.started, "reload succeeds")
	check(JSON.stringify(w2.session.save["inventory"]) == expected, "inventory identical after reload")
	check(w2.wall_keys().size() == 0, "no walls after reload (dismantled one stays gone)")
	check(w2.session.node_remaining("oak_1") == 0, "tree still depleted after reload")
	check(main2.get_node("oak_1").scale.y < 0.5, "tree loads as a stump")
	await _stand(main2, Vector3(4.0, 0, 0), Vector3(6, 0.6, 0))
	check(main2.player.use()["reason"] == "Depleted", "reloaded stump cannot be chopped")
	check(InventoryRules.count(w2.session.save["inventory"], "wood") == 2, "no wood from the stump")

	# keep-clear checks against every fixture type, with the real fixture bodies
	for fx in [["tree", Vector3(6, 0, -4), Vector3(6.5, 0, -2)], ["sawhorse", Vector3(0, 0, 2), Vector3(0.5, 0, 4)],
			["rack", Vector3(-6, 0, -4), Vector3(-5.5, 0, -2)]]:
		await _tp(main2, fx[1])
		var r: Dictionary = w2.request({"kind": "place", "type": "plank_wall", "x": fx[2].x, "z": fx[2].z, "r": 0})
		check(r["reason"] == "TooCloseToFixture", "keep clear of the %s (got %s)" % [fx[0], r["reason"]])
	main2.queue_free()
	await _frames(2)

	# a save with planks (test setup, not a cheat path in the game): more structures
	var s := SaveSchema.create_template()
	SaveSchema.normalize(s, 1)
	InventoryRules.add(s["inventory"], "plank", 12)
	_seed(s)
	var main3: Node = await _load_main()
	var w3: WorldAdapter = main3.world
	await _stand(main3, Vector3(0, 0, -8), Vector3(0.3, 0, -11.2))
	var placed3: Dictionary = main3.player.place()
	check(placed3["ok"], "place on reloaded save (%s)" % placed3.get("reason"))
	await _frames(2)
	# a second, different structure meeting the first at a corner: real overlap query must not block it
	await create_timer(0.6).timeout
	var corner := w3.request({"kind": "place", "type": "plank_wall", "x": 0.1, "z": -11.3, "r": 1})
	check(corner["ok"], "perpendicular wall at the corner allowed (%s)" % corner.get("reason"))
	await _frames(2)
	check(w3.wall_keys().size() == 2, "two wall bodies")
	# player keep-clear: a wall through the player's own spot
	await create_timer(0.6).timeout
	var feet := w3.request({"kind": "place", "type": "plank_wall", "x": 0.3, "z": -8.0, "r": 0})
	check(feet["reason"] == "PlayerInTheWay", "wall through the player refused (got %s)" % feet["reason"])
	# an unregistered prop (fixture layer) in the way: only the physics overlap query can see it
	var crate := StaticBody3D.new()
	crate.collision_layer = WorldAdapter.LAYER_FIXTURE
	var cc := CollisionShape3D.new()
	var cs := BoxShape3D.new()
	cs.size = Vector3(0.8, 0.8, 0.8)
	cc.shape = cs
	crate.add_child(cc)
	crate.position = Vector3(3, 0.4, -12)
	main3.add_child(crate)
	await _frames(2)
	var blocked := w3.request({"kind": "place", "type": "plank_wall", "x": 3.0, "z": -12.1, "r": 0})
	check(blocked["reason"] == "Blocked", "prop in the way: Blocked by the physics query (got %s)" % blocked["reason"])
	var keys3: Array = w3.wall_keys()
	keys3.sort()
	var planks3 := InventoryRules.count(w3.session.save["inventory"], "plank")
	main3.queue_free()
	await _frames(2)

	# first load: walls exist as physics bodies immediately and block their edges
	var main4: Node = await _load_main()
	var w4: WorldAdapter = main4.world
	var keys4: Array = w4.wall_keys()
	keys4.sort()
	check(keys4 == keys3, "walls rebuilt from the save on first load")
	check(InventoryRules.count(w4.session.save["inventory"], "plank") == planks3 and planks3 == 4, "planks 12 - 8 = 4 after reload")
	var body: StaticBody3D = w4._walls[placed3.get("key")]
	check(body.collision_layer == WorldAdapter.LAYER_WALL, "rebuilt wall is on the wall layer")
	var ray := PhysicsRayQueryParameters3D.create(body.global_position + Vector3(0, 0, 3), body.global_position - Vector3(0, 0, 3), WorldAdapter.LAYER_WALL)
	var hit: Dictionary = main4.get_world_3d().direct_space_state.intersect_ray(ray)
	check(not hit.is_empty() and hit["collider"].get_meta("structure_key") == placed3.get("key"), "physics ray hits the rebuilt wall")
	await _stand(main4, Vector3(0, 0, -8), Vector3(0.3, 0, -11.2))
	check(main4.player.place()["reason"] == "Occupied", "reloaded wall still occupies its edge")
	main4.queue_free()
	await _frames(2)

	# corrupt save: the game must refuse to start and leave the file alone
	var f := FileAccess.open(SAVE_DIR.path_join("world.json"), FileAccess.WRITE)
	f.store_string("{broken")
	f.close()
	var f2 := FileAccess.open(SAVE_DIR.path_join("world.json.bak"), FileAccess.WRITE)
	f2.store_string("")
	f2.close()
	var main5: Node = await _load_main()
	check(not main5.started, "unusable saves: game does not start")
	main5.queue_free()
	await _frames(2)
	check(FileAccess.get_file_as_string(SAVE_DIR.path_join("world.json")) == "{broken", "broken save not overwritten on exit")

	# --- added after the audit of 1af1c7c (IDs SL53+; SL01-SL52 unchanged) ---
	_clean_dir()
	# spawn point keep-clear: a wall over the spawn would trap the player on the next load
	var m6: Node = await _load_main()
	await _tp(m6, Vector3(0, 0, -6))
	var over_spawn: Dictionary = m6.world.request({"kind": "place", "type": "plank_wall", "x": 0.3, "z": -2.0, "r": 0})
	check(over_spawn["reason"] == "TooCloseToFixture", "wall over the spawn point refused (got %s)" % over_spawn["reason"])
	m6.queue_free()
	await _frames(2)

	# a depleted tree visibly regrows once its time has passed, without being chopped
	var now := int(Time.get_unix_time_from_system())
	var s7 := SaveSchema.create_template()
	SaveSchema.normalize(s7, now)
	s7["resources"]["oak_1"] = {"remaining": 0, "regrow_at": now + 100}
	_seed(s7)
	var m7: Node = await _load_main()
	check(m7.get_node("oak_1").scale.y < 0.5, "depleted tree loads as a stump")
	m7.world.session.wall_clock = func() -> int: return now + 101 # time passes (injected clock)
	await create_timer(WorldAdapter.NODE_REFRESH_SECONDS + 1.5).timeout
	check(is_equal_approx(m7.get_node("oak_1").scale.y, 1.0), "stump shows as a full tree after regrowth without a chop")
	m7.queue_free()
	await _frames(2)

	# movement sanity in the real engine (MovementRules fed by WorldAdapter at 10 Hz)
	_clean_dir()
	var m8: Node = await _load_main()
	var w8: WorldAdapter = m8.world
	var p8: PlayerController = m8.player
	await _tp(m8, Vector3(-10, 0, -10))
	w8.movement_counts.clear()
	for i in 240: # 4 s of walking with jumps, through real physics
		p8.velocity.x = PlayerController.SPEED
		if i % 40 == 0:
			p8.jump()
		await physics_frame
	check(w8.movement_counts.get("Violation", 0) == 0 and w8.movement_counts.get("Suspect", 0) == 0,
		"walking and jumping: no Suspect/Violation (%s)" % str(w8.movement_counts))
	# a cheat-style move: set the position directly, 15 m in one step
	await _tp(m8, Vector3(-4.2, 0, 0))
	var before := p8.global_position
	w8.movement_counts.clear()
	p8.global_position = before + Vector3(0, 0, 15)
	await create_timer(0.35).timeout
	check(w8.movement_counts.get("Violation", 0) >= 1, "15 m jump in one sample: Violation (%s)" % str(w8.movement_counts))
	check(p8.global_position.distance_to(before) < 1.0, "player moved back (now %s)" % str(p8.global_position))
	var refused := w8.request({"kind": "take_tool", "giver_id": "rack_1"})
	check(refused["reason"] == "RecentViolation", "action right after it refused (got %s)" % refused["reason"])
	await create_timer(MovementRules.CONFIG["violation_lock_seconds"] + 0.3).timeout
	check(w8.request({"kind": "take_tool", "giver_id": "rack_1"})["ok"], "after the lock the action works again")
	m8.queue_free()
	await _frames(2)

	# build preview ghost + hint line (display only)
	_clean_dir()
	var s9 := SaveSchema.create_template()
	SaveSchema.normalize(s9, 1)
	InventoryRules.add(s9["inventory"], "plank", 4)
	_seed(s9)
	var m9: Node = await _load_main()
	var p9: PlayerController = m9.player
	var w9: WorldAdapter = m9.world
	await _stand(m9, Vector3(6, 0, 4.5), Vector3(6, 1.0, 0))
	await process_frame
	check(p9.hint.begins_with("E: Chop tree"), "hint when aiming at the tree (got '%s')" % p9.hint)
	check(m9.hud.hint_text() == p9.hint, "HUD shows the hint")
	p9.build_mode = true
	await _stand(m9, Vector3(0, 0, -8), Vector3(0.3, 0, -11.2))
	await process_frame
	var save9 := SaveSchema.to_json(w9.session.save)
	p9.update_preview()
	check(p9.ghost.visible and p9.last_preview.get("ok", false), "ghost shown, placement OK (%s)" % str(p9.last_preview.get("reason")))
	var expect := StructureGeometry.snap(0.3, -11.2, 0)
	check(Vector2(p9.ghost.global_position.x, p9.ghost.global_position.z).distance_to(expect) < 0.01, "ghost sits on the snapped edge (%s vs %s)" % [str(p9.ghost.global_position), str(expect)])
	var mat := (p9.ghost.mesh as BoxMesh).material as StandardMaterial3D
	check(mat.albedo_color == PlayerController.GHOST_OK, "ghost is green")
	check(p9.hint.ends_with("OK"), "build hint says OK (got '%s')" % p9.hint)
	check(SaveSchema.to_json(w9.session.save) == save9 and not w9.session.dirty, "preview changed nothing")
	# the ghost tells the truth: green -> a real place succeeds on the same edge
	var key_preview: String = p9.last_preview["key"]
	var r9 := p9.place()
	check(r9["ok"] and r9["key"] == key_preview, "place where the ghost was green (%s)" % r9.get("reason"))
	await create_timer(0.6).timeout
	p9.update_preview()
	check(not p9.last_preview["ok"] and p9.last_preview["reason"] == "Occupied", "ghost on the new wall: Occupied (%s)" % str(p9.last_preview.get("reason")))
	check(mat.albedo_color == PlayerController.GHOST_BAD, "ghost is red")
	check("a wall is already there" in p9.hint, "hint explains why (got '%s')" % p9.hint)
	p9.build_rotation = 1
	await _stand(m9, Vector3(-4.0, 0, 4.0), Vector3(-6, 0, 1.8))
	await process_frame
	p9.update_preview()
	check(p9.last_preview["reason"] == "TooCloseToFixture" and not p9.ghost.global_transform.basis.is_equal_approx(Basis()), "rotated ghost near the rack: red, TooCloseToFixture (%s)" % str(p9.last_preview.get("reason")))
	p9.build_mode = false
	p9.update_preview()
	check(not p9.ghost.visible, "ghost hidden outside build mode")
	m9.queue_free()
	await _frames(2)

	# G3.0 save split in the real game: migration, two games on one world, lock release
	var s10 := SaveSchema.create_template()
	SaveSchema.normalize(s10, 1)
	InventoryRules.add(s10["inventory"], "plank", 4)
	_seed(s10)
	var m10: Node = await _load_main()
	check(m10.started and InventoryRules.count(m10.world.session.save["inventory"], "plank") == 4, "G2 save.json migrated on load")
	check(FileAccess.file_exists(SAVE_DIR.path_join("world.json")) and FileAccess.file_exists(SAVE_DIR.path_join("player_local.json")), "split files written by the migration")
	var m11: Node = await _load_main() # a second game on the same world while the first runs
	check(not m11.started and "another game" in m11.world.load_error, "second game on the same world refused (%s)" % m11.world.load_error)
	m11.queue_free()
	await _frames(2)
	check(DirAccess.dir_exists_absolute(SAVE_DIR.path_join("world.lock")), "the refused game did not remove the first game's lock")
	m10.queue_free()
	await _frames(2)
	check(not DirAccess.dir_exists_absolute(SAVE_DIR.path_join("world.lock")), "lock released when the game closes")
	var m12: Node = await _load_main()
	check(m12.started, "the world opens again after the first game closed")
	m12.queue_free()
	await _frames(2)

	_clean_dir()
	_finished = true
	print("AFTERMATH slice: %d passed, %d failed" % [passes, failures.size()])
	quit(0 if failures.is_empty() else 1)
