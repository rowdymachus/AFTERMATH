extends Node3D
## G2 greybox slice: ground, one oak, a sawhorse, a tool rack, the player.
## Built in code so the layout is reviewable as text. Temporary art.

## DEV slot for the G3 code. The owner's G2 save in saves/slot_1 is never opened or
## migrated by this build (ChatGPT review 2026-12-19: never migrate the real save).
@export var save_dir := "user://saves/g3_dev"

var world: WorldAdapter
var player: PlayerController
var hud: Hud
var started := false

const TREE_POS := HeartlandLayout.TREE_POS
const SAW_POS := HeartlandLayout.SAW_POS
const RACK_POS := HeartlandLayout.RACK_POS
const SPAWN := HeartlandLayout.SPAWN


func _ready() -> void:
	# Process role (G3 boundary). "--server": authoritative server only, no scene.
	# "--client": networked client, never touches world files. Default: the G2
	# single-process game ("standalone") - a TEMPORARY legacy mode that opens the store in
	# its own process. It is not the networked architecture and never gets a network
	# transport; it is removed once the networked client plays the full slice via a server.
	var args := OS.get_cmdline_user_args()
	if "--server" in args:
		var srv := ServerMain.new()
		srv.name = "Server"
		get_parent().add_child.call_deferred(srv)
		queue_free()
		return
	if "--client" in args:
		var cli := ClientMain.new()
		cli.name = "Client"
		get_parent().add_child.call_deferred(cli)
		queue_free()
		return
	if not StoreAuthority.claim("standalone"):
		print("[main] refused: process role is already '%s'" % StoreAuthority.role())
		return
	_environment()
	_ground()
	world = WorldAdapter.new()
	world.name = "World"
	add_child(world)
	player = _player()
	hud = Hud.new()
	add_child(hud)
	hud.bind(world, player)
	started = world.start(save_dir, player)
	print("[main] AFTERMATH slice started=%s save_dir=%s" % [started, save_dir])
	if not started:
		player.set_physics_process(false)
		return
	world.register_spawn(SPAWN)
	world.register_fixture("node", "oak_1", "oak_tree", _fixture("oak_1", "node_id", TREE_POS, Vector3(0.8, 4, 0.8), Color8(70, 110, 50)))
	world.register_fixture("station", "saw_1", "sawhorse", _fixture("saw_1", "station_id", SAW_POS, Vector3(1.6, 0.9, 0.6), Color8(150, 110, 70)))
	world.register_fixture("giver", "rack_1", "", _fixture("rack_1", "giver_id", RACK_POS, Vector3(1.2, 1.6, 0.4), Color8(90, 90, 100)))


func _environment() -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.shadow_enabled = true
	add_child(sun)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color8(170, 190, 210)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.6, 0.6, 0.6)
	add_child(env)


func _ground() -> void:
	var body := StaticBody3D.new()
	body.name = "Ground"
	body.collision_layer = WorldAdapter.LAYER_GROUND
	body.collision_mask = 0
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(80, 1, 80)
	col.shape = shape
	col.position.y = -0.5
	body.add_child(col)
	var mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(80, 80)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color8(96, 120, 70)
	plane.material = mat
	mesh.mesh = plane
	body.add_child(mesh)
	add_child(body)


func _fixture(id: String, meta_key: String, pos: Vector3, size: Vector3, color: Color) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = id
	body.collision_layer = WorldAdapter.LAYER_FIXTURE
	body.collision_mask = 0
	body.set_meta(meta_key, id)
	body.position = pos
	var col := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	col.position.y = size.y / 2.0
	body.add_child(col)
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	bm.material = mat
	mesh.mesh = bm
	mesh.position.y = size.y / 2.0
	body.add_child(mesh)
	add_child(body)
	return body


func _player() -> PlayerController:
	var p := PlayerController.new()
	p.name = "Player"
	p.collision_layer = WorldAdapter.LAYER_PLAYER
	p.collision_mask = WorldAdapter.LAYER_GROUND | WorldAdapter.LAYER_FIXTURE | WorldAdapter.LAYER_WALL
	p.position = SPAWN
	var col := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.8
	col.shape = cap
	col.position.y = 0.9
	p.add_child(col)
	var cam := Camera3D.new()
	cam.position.y = 1.6
	p.add_child(cam)
	add_child(p)
	p.setup(world, cam)
	return p
