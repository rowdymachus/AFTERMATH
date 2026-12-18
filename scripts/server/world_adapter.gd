class_name WorldAdapter
extends Node3D
## The trusted world side for the local slice (G2). Owns the GameSession and the
## save backend, answers the session's world queries with real Godot physics, and
## turns saved structure records into wall bodies. Client code (player controller,
## HUD) talks to it only through request(intent) and the read-only signals below.
##
## Collision layers (bit values):
##   1 ground   2 fixtures/props   3 walls (value 4)   4 player (value 8)
## Ground raycasts hit layer 1 only. Overlap queries test fixtures + walls (2 | 4).
## Any failed or malformed query FAILS CLOSED (no ground / blocked).

signal inventory_changed(inventory: Array)
signal message(text: String)

const LAYER_GROUND := 1
const LAYER_FIXTURE := 2
const LAYER_WALL := 4
const LAYER_PLAYER := 8
const AUTOSAVE_SECONDS := 30.0
## How often resource-node visuals are re-read from the session (regrowth happens by
## real time, not by an event, so the stump is refreshed on this interval).
const NODE_REFRESH_SECONDS := 1.0
## Movement samples are taken at this interval (MovementRules was tuned for 10 Hz).
const MOVEMENT_SAMPLE_SECONDS := 0.1
const RAY_TOP := 60.0
const RAY_BOTTOM := -60.0

var session: GameSession
var backend: SplitSaveStore
var _heartbeat_left := SplitSaveStore.LOCK_HEARTBEAT_SECONDS
var player: Node3D
var load_error := ""
var _walls: Dictionary = {}     ## edge key -> StaticBody3D
var _fixtures: Dictionary = {}  ## fixture id -> Node3D (for visual state)
var _autosave_left := AUTOSAVE_SECONDS
var _node_refresh_left := NODE_REFRESH_SECONDS
var _sample_left := MOVEMENT_SAMPLE_SECONDS
## Counts of movement verdicts since start (read by tests and the log).
var movement_counts: Dictionary = {}
signal movement_corrected(from: Vector3, to: Vector3)


## Loads the save. Returns false if no usable save could be loaded: the caller must
## not start the game (and nothing will be written over the existing files).
func start(save_dir: String, player_node: Node3D) -> bool:
	player = player_node
	var now := int(Time.get_unix_time_from_system())
	backend = SplitSaveStore.new(save_dir)
	var lock := backend.acquire_lock("game_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()], now)
	if not lock["ok"]:
		load_error = "this world is open in another game (%s)" % lock["reason"]
		message.emit("Save could not be loaded: %s. Nothing was overwritten." % load_error)
		return false
	if lock.get("took_over", false):
		print("[save] took over a stale world lock (a previous game did not close cleanly)")
	var loaded := backend.load_save(now)
	for note in loaded["notes"]:
		print("[save] ", note)
	if not loaded["ok"]:
		load_error = loaded["reason"]
		backend.release_lock()
		message.emit("Save could not be loaded: %s. Nothing was overwritten." % load_error)
		return false
	session = GameSession.new(loaded["data"])
	session.player_position_provider = func() -> Vector3: return player.global_position
	session.ground_provider = _query_ground
	session.overlap_provider = _query_overlap
	session.state_changed.connect(_on_state_changed)
	session.start_movement(player.global_position)
	_rebuild_walls()
	inventory_changed.emit(session.save["inventory"])
	return true


func register_fixture(kind: String, id: String, type_id: String, body: Node3D) -> void:
	_fixtures[id] = body
	match kind:
		"node":
			session.register_node(id, type_id, body.global_position)
			_show_node_state(id) # a tree depleted in an earlier session loads as a stump
		"station":
			session.register_station(id, type_id, body.global_position)
		"giver":
			session.register_giver(id, body.global_position)


func register_spawn(position: Vector3) -> void:
	session.register_spawn(position)


## The game's own deliberate move of the player (spawn, respawn). Anything else that
## moves the character faster than it can walk/jump/fall is judged by MovementRules.
func teleport_player(position: Vector3) -> void:
	player.global_position = position
	if "velocity" in player:
		player.velocity = Vector3.ZERO
	if session != null:
		session.reset_movement(position)


func _physics_process(delta: float) -> void:
	if session == null or player == null:
		return
	_sample_left -= delta
	if _sample_left > 0.0:
		return
	_sample_left = MOVEMENT_SAMPLE_SECONDS
	var body := player as CharacterBody3D
	var r := session.observe_movement({
		"pos": player.global_position,
		"t": session.clock.call(),
		"grounded": body.is_on_floor() if body != null else true,
		"walk_speed": PlayerController.SPEED,
		"jump_height": PlayerController.JUMP_VELOCITY * PlayerController.JUMP_VELOCITY / (2.0 * PlayerController.GRAVITY),
		"gravity": PlayerController.GRAVITY,
	})
	var verdict: String = r["verdict"]
	movement_counts[verdict] = movement_counts.get(verdict, 0) + 1
	if verdict == "Violation" and session.movement_config["correct_on_violation"]:
		var back: Vector3 = session.movement["trusted_pos"]
		if back.distance_to(player.global_position) >= session.movement_config["correct_min_distance"]:
			var from := player.global_position
			player.global_position = back
			if body != null:
				body.velocity = Vector3.ZERO
			MovementRules.rebase_after_correction(session.movement, back, session.clock.call())
			movement_corrected.emit(from, back)
			message.emit("Moved back: impossible movement")
	var line := MovementRules.take_log_line(session.movement, session.clock.call(), session.movement_config)
	if line != "":
		print("[movement] ", line)


## The only door from the client side into game state.
func request(intent: Dictionary) -> Dictionary:
	if session == null:
		return {"ok": false, "reason": "NotLoaded"}
	var r := session.handle_intent(intent)
	if intent.get("kind") == "harvest" and session.nodes.has(intent.get("node_id", "")):
		_show_node_state(intent["node_id"])
	message.emit(_describe(intent, r))
	return r


## Read-only placement check for the client's build preview (changes nothing).
func preview(type_id: String, x: float, z: float, rot: int) -> Dictionary:
	if session == null:
		return {"ok": false, "reason": "NotLoaded"}
	return session.preview_place(type_id, x, z, rot)


func save_now() -> Dictionary:
	if session == null or load_error != "":
		return {"ok": false, "reason": "not loaded"}
	var stamp := int(Time.get_unix_time_from_system())
	session.save["updated_at"] = stamp
	var r := backend.save(session.save)
	if r["ok"]:
		session.dirty = false
	else:
		push_error("[save] failed: " + r["reason"])
	return r


func _process(delta: float) -> void:
	if session == null:
		return
	_node_refresh_left -= delta
	if _node_refresh_left <= 0.0:
		_node_refresh_left = NODE_REFRESH_SECONDS
		for node_id in session.nodes:
			_show_node_state(node_id)
	_heartbeat_left -= delta
	if _heartbeat_left <= 0.0:
		_heartbeat_left = SplitSaveStore.LOCK_HEARTBEAT_SECONDS
		if not backend.heartbeat(int(Time.get_unix_time_from_system())):
			push_error("[save] lost the world lock: another game took this world over; saving stopped")
	_autosave_left -= delta
	if _autosave_left <= 0.0:
		_autosave_left = AUTOSAVE_SECONDS
		if session.dirty:
			save_now()


func _notification(what: int) -> void:
	# Window close and scene teardown both save. Saving an unchanged state is harmless.
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_EXIT_TREE:
		if session != null and session.dirty:
			save_now()
		if what == NOTIFICATION_EXIT_TREE and backend != null and load_error == "":
			backend.release_lock()


# ---------------------------------------------------------------- world queries (trusted)

func _query_ground(points: Array[Vector2]) -> Dictionary:
	var heights: Array = []
	var normals: Array = []
	var space := get_world_3d().direct_space_state if is_inside_tree() else null
	for p in points:
		if space == null:
			heights.append(null)
			normals.append(null)
			continue
		var q := PhysicsRayQueryParameters3D.create(Vector3(p.x, RAY_TOP, p.y), Vector3(p.x, RAY_BOTTOM, p.y), LAYER_GROUND)
		var hit := space.intersect_ray(q)
		if hit.is_empty():
			heights.append(null)
			normals.append(null)
		else:
			heights.append(hit["position"].y)
			normals.append(hit["normal"].y)
	return {"heights": heights, "normals_y": normals}


func _query_overlap(box: Dictionary) -> bool:
	if not is_inside_tree():
		return true # fail closed
	var space := get_world_3d().direct_space_state
	var shape := BoxShape3D.new()
	shape.size = box["size"]
	var q := PhysicsShapeQueryParameters3D.new()
	q.shape = shape
	q.transform = Transform3D(Basis(), box["center"])
	q.collision_mask = LAYER_FIXTURE | LAYER_WALL
	return not space.intersect_shape(q, 1).is_empty()


# ---------------------------------------------------------------- walls from records

func _on_state_changed(_save: Dictionary) -> void:
	_rebuild_walls()
	inventory_changed.emit(session.save["inventory"])


func _rebuild_walls() -> void:
	var wanted := {}
	for rec in session.save["structures"]:
		wanted[StructureGeometry.edge_key(rec["x"], rec["z"], int(rec["r"]))] = rec
	for key in _walls.keys():
		if not wanted.has(key):
			_walls[key].queue_free()
			_walls.erase(key)
	for key in wanted:
		if not _walls.has(key):
			_walls[key] = _make_wall(key, wanted[key])


func wall_keys() -> Array:
	return _walls.keys()


func _make_wall(key: String, rec: Dictionary) -> StaticBody3D:
	var def: Dictionary = StructureConfig.STRUCTURES.get(rec["type"], StructureConfig.STRUCTURES["plank_wall"])
	var h: float = rec["h"]
	var body := StaticBody3D.new()
	body.name = "Wall_" + key.replace(":", "_").replace("-", "m")
	body.collision_layer = LAYER_WALL
	body.collision_mask = 0
	body.set_meta("structure_key", key)
	body.position = Vector3(rec["x"], rec["y"] + h / 2.0, rec["z"])
	if int(rec["r"]) == 1:
		body.rotation.y = PI / 2.0
	var size := Vector3(def["width"], h, def["thickness"])
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color8(122, 92, 62)
	bm.material = mat
	mesh.mesh = bm
	body.add_child(mesh)
	add_child(body)
	return body


func _show_node_state(node_id: String) -> void:
	var body: Node3D = _fixtures.get(node_id)
	if body == null:
		return
	var depleted: bool = session.node_remaining(node_id) <= 0
	body.scale = Vector3(1, 0.35, 1) if depleted else Vector3.ONE


func _describe(intent: Dictionary, r: Dictionary) -> String:
	var kind := str(intent.get("kind", "?"))
	if r["ok"]:
		return "%s: ok" % kind
	return "%s: %s" % [kind, r["reason"]]
