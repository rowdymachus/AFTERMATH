class_name PlayerController
extends CharacterBody3D
## Input and movement only. Never touches inventory or the save: every action
## becomes an intent sent to WorldAdapter.request(). Positions in intents are
## requests; the session uses the trusted body position, not what is sent.
##
## Controls: WASD move, mouse look (click to capture, Esc to release), Space jump,
## E use (tree / sawhorse / tool rack), B place a wall where you look, R rotate,
## X dismantle the wall you look at, F5 save now.

const SPEED := 4.5
## Jump apex = JUMP_VELOCITY^2 / (2 * gravity) = 4.5^2 / 19.6 ~ 1.03 m, well under the
## 2.4 m wall. G2 slice test S-J checks it in the physics engine.
const JUMP_VELOCITY := 4.5
const GRAVITY := 9.8
const REACH := 6.0
const MOUSE_SENS := 0.0025

var world: WorldAdapter
var camera: Camera3D
var build_rotation := 0


func setup(world_adapter: WorldAdapter, cam: Camera3D) -> void:
	world = world_adapter
	camera = cam


func _physics_process(delta: float) -> void:
	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	var input := Vector2.ZERO
	if not DisplayServer.get_name() == "headless":
		input = Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
		if Input.is_key_pressed(KEY_A): input.x -= 1
		if Input.is_key_pressed(KEY_D): input.x += 1
		if Input.is_key_pressed(KEY_W): input.y -= 1
		if Input.is_key_pressed(KEY_S): input.y += 1
		input = input.limit_length(1.0)
	var dir := (transform.basis * Vector3(input.x, 0, input.y))
	if input != Vector2.ZERO:
		velocity.x = dir.x * SPEED
		velocity.z = dir.z * SPEED
	elif is_on_floor():
		velocity.x = move_toward(velocity.x, 0, SPEED)
		velocity.z = move_toward(velocity.z, 0, SPEED)
	move_and_slide()


func jump() -> void:
	if is_on_floor():
		velocity.y = JUMP_VELOCITY


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * MOUSE_SENS)
		camera.rotation.x = clampf(camera.rotation.x - event.relative.y * MOUSE_SENS, -1.4, 1.4)
		return
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	match event.keycode:
		KEY_ESCAPE: Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		KEY_SPACE: jump()
		KEY_E: use()
		KEY_B: place()
		KEY_R: build_rotation = 1 - build_rotation
		KEY_X: dismantle()
		KEY_F5: world.save_now()


## What the camera is looking at: {"collider", "position"} or {}.
func aim() -> Dictionary:
	var from := camera.global_position
	var to := from - camera.global_transform.basis.z * REACH
	var q := PhysicsRayQueryParameters3D.create(from, to, WorldAdapter.LAYER_GROUND | WorldAdapter.LAYER_FIXTURE | WorldAdapter.LAYER_WALL)
	q.exclude = [get_rid()]
	return get_world_3d().direct_space_state.intersect_ray(q)


func use() -> Dictionary:
	var hit := aim()
	if hit.is_empty():
		return {"ok": false, "reason": "NothingThere"}
	var c: Object = hit["collider"]
	if c.has_meta("node_id"):
		return world.request({"kind": "harvest", "node_id": c.get_meta("node_id")})
	if c.has_meta("station_id"):
		return world.request({"kind": "craft", "station_id": c.get_meta("station_id"), "recipe_id": "planks_basic"})
	if c.has_meta("giver_id"):
		return world.request({"kind": "take_tool", "giver_id": c.get_meta("giver_id")})
	return {"ok": false, "reason": "NothingThere"}


func place() -> Dictionary:
	var hit := aim()
	if hit.is_empty():
		return {"ok": false, "reason": "NothingThere"}
	var p: Vector3 = hit["position"]
	return world.request({"kind": "place", "type": "plank_wall", "x": p.x, "z": p.z, "r": build_rotation})


func dismantle() -> Dictionary:
	var hit := aim()
	if hit.is_empty() or not hit["collider"].has_meta("structure_key"):
		return {"ok": false, "reason": "NothingThere"}
	return world.request({"kind": "dismantle", "key": hit["collider"].get_meta("structure_key")})
