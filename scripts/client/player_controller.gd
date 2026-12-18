class_name PlayerController
extends CharacterBody3D
## Input and movement only. Never touches inventory or the save: every action
## becomes an intent sent to WorldAdapter.request(). Positions in intents are
## requests; the session uses the trusted body position, not what is sent.
##
## Controls: WASD move, mouse look (click to capture, Esc to release), Space jump,
## E use (tree / sawhorse / tool rack), B build mode on/off (a ghost wall follows your
## aim: green = can place, red = cannot, with the reason), left click places in build
## mode, R rotate, X dismantle the wall you look at, F5 save now.
## The ghost and the hint line are display only; the session decides every action.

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
var build_mode := false
var ghost: MeshInstance3D
var last_preview: Dictionary = {}
## One line telling the player what they can do right now (read by the HUD).
var hint := ""
signal hint_changed(text: String)

const GHOST_OK := Color(0.3, 0.9, 0.4, 0.45)
const GHOST_BAD := Color(0.95, 0.3, 0.25, 0.45)


func setup(world_adapter: WorldAdapter, cam: Camera3D) -> void:
	world = world_adapter
	camera = cam
	ghost = MeshInstance3D.new()
	ghost.name = "BuildGhost"
	var mesh := BoxMesh.new()
	var def: Dictionary = StructureConfig.STRUCTURES["plank_wall"]
	mesh.size = Vector3(def["width"], def["height"], def["thickness"])
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = GHOST_OK
	mesh.material = mat
	ghost.mesh = mesh
	ghost.visible = false
	ghost.top_level = true # world-space transform, not attached to the player
	add_child(ghost)


func _process(_delta: float) -> void:
	if world != null and camera != null:
		update_preview()


## Refreshes the ghost and the hint from what the camera is aiming at. Display only.
func update_preview() -> void:
	var hit := aim()
	var text := ""
	if build_mode:
		if hit.is_empty():
			ghost.visible = false
			last_preview = {}
			text = "Build: aim at the ground · B exit"
		else:
			var p: Vector3 = hit["position"]
			last_preview = world.preview("plank_wall", p.x, p.z, build_rotation)
			if last_preview.has("center"):
				var h: float = last_preview["height"]
				ghost.visible = true
				ghost.global_transform = Transform3D(Basis(Vector3.UP, PI / 2.0 if last_preview["rot"] == 1 else 0.0),
					last_preview["center"] + Vector3(0, h / 2.0, 0))
				(ghost.mesh as BoxMesh).size.y = h
				var mat := (ghost.mesh as BoxMesh).material as StandardMaterial3D
				mat.albedo_color = GHOST_OK if last_preview["ok"] else GHOST_BAD
			else:
				ghost.visible = false
			text = "Build: click to place · R rotate · B exit — " + ("OK" if last_preview["ok"] else Hud.reason_text(last_preview["reason"]))
	else:
		ghost.visible = false
		last_preview = {}
		if not hit.is_empty():
			var c: Object = hit["collider"]
			if c.has_meta("node_id"):
				var left := world.session.node_remaining(c.get_meta("node_id")) if world.session != null else 0
				text = "E: Chop tree (%d left)" % left if left > 0 else "Stump — grows back in time"
			elif c.has_meta("station_id"):
				text = "E: Saw planks (3 wood → 2 planks)"
			elif c.has_meta("giver_id"):
				text = "E: Take an axe"
			elif c.has_meta("structure_key"):
				text = "X: Dismantle wall (+2 planks)"
		if text == "":
			text = "B: build a wall"
	if text != hint:
		hint = text
		hint_changed.emit(hint)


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
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and build_mode:
		place()
		return
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * MOUSE_SENS)
		camera.rotation.x = clampf(camera.rotation.x - event.relative.y * MOUSE_SENS, -1.4, 1.4)
		return
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	match event.keycode:
		KEY_ESCAPE:
			build_mode = false
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		KEY_SPACE: jump()
		KEY_E: use()
		KEY_B: build_mode = not build_mode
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
