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
	Greybox.environment(self)
	Greybox.ground(self, WorldAdapter.LAYER_GROUND)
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
	for f in Greybox.FIXTURES:
		var body := Greybox.fixture(self, f, WorldAdapter.LAYER_FIXTURE)
		match f[1]:
			"node_id": world.register_fixture("node", f[0], "oak_tree", body)
			"station_id": world.register_fixture("station", f[0], "sawhorse", body)
			"giver_id": world.register_fixture("giver", f[0], "", body)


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
