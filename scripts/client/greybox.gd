class_name Greybox
extends RefCounted
## Temporary greybox art shared by the standalone scene (main.gd) and the networked
## client scene (NetScene). Builds nodes only: no rules, no saves, no network.

const FIXTURES := [   ## [id, meta key, position, size, colour]
	["oak_1", "node_id", HeartlandLayout.TREE_POS, Vector3(0.8, 4, 0.8), Color(0.27, 0.43, 0.2)],
	["saw_1", "station_id", HeartlandLayout.SAW_POS, Vector3(1.6, 0.9, 0.6), Color(0.59, 0.43, 0.27)],
	["rack_1", "giver_id", HeartlandLayout.RACK_POS, Vector3(1.2, 1.6, 0.4), Color(0.35, 0.35, 0.39)],
]


static func environment(parent: Node) -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-50, 30, 0)
	sun.shadow_enabled = true
	parent.add_child(sun)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color8(170, 190, 210)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.6, 0.6, 0.6)
	parent.add_child(env)


static func ground(parent: Node, layer: int) -> void:
	var body := StaticBody3D.new()
	body.name = "Ground"
	body.collision_layer = layer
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
	parent.add_child(body)


static func fixture(parent: Node, f: Array, layer: int) -> StaticBody3D:
	var size: Vector3 = f[3]
	var body := StaticBody3D.new()
	body.name = f[0]
	body.collision_layer = layer
	body.collision_mask = 0
	body.set_meta(f[1], f[0])
	body.position = f[2]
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
	mat.albedo_color = f[4]
	bm.material = mat
	mesh.mesh = bm
	mesh.position.y = size.y / 2.0
	body.add_child(mesh)
	parent.add_child(body)
	return body
