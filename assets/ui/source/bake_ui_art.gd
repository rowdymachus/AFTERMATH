extends SceneTree
## Makes the pictures in assets/ui/art from the game's own models. Not used while playing.
## Run it only to make them again (needs a window, not --headless):
##   Godot --path <project> -s res://assets/ui/source/bake_ui_art.gd

const OUT := "res://assets/ui/art/"
const WORLD := "res://assets/world/"


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	await process_frame
	await _icon("axe_basic", _axe(), Vector3(0, 0, 0))
	await _icon("wood", _logs(), Vector3(-24, 38, 0))
	await _icon("plank", _planks(), Vector3(-30, 34, 0))
	_slot()
	await _camp()
	quit()


# ---------------------------------------------------------------- item pictures

func _icon(id: String, model: Node3D, turn: Vector3) -> void:
	var view := SubViewport.new()
	view.size = Vector2i(384, 384)
	view.transparent_bg = true
	view.own_world_3d = true
	view.msaa_3d = Viewport.MSAA_8X
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color.BLACK
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.62, 0.68, 0.8)
	env.environment.ambient_light_energy = 0.55
	view.add_child(env)
	_sun(view, Vector3(-42, -38, 0), Color(1.0, 0.92, 0.8), 2.5, true)
	_sun(view, Vector3(-12, 150, 0), Color(1.0, 0.68, 0.36), 1.5, false)
	var holder := Node3D.new()
	view.add_child(holder)
	holder.add_child(model)
	holder.rotation_degrees = turn
	await process_frame
	var box := _bounds(holder)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = maxf(box.size.x, box.size.y) * 1.03
	cam.position = box.get_center() + Vector3(0, 0, 10)
	view.add_child(cam)
	for i in 4:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := view.get_texture().get_image()
	img.convert(Image.FORMAT_RGBA8)
	img.resize(192, 192, Image.INTERPOLATE_LANCZOS)
	img.fix_alpha_edges()
	img.generate_mipmaps()
	_save(ImageTexture.create_from_image(img), "item_%s.res" % id)
	view.queue_free()


func _bounds(holder: Node3D) -> AABB:
	var all := AABB()
	var first := true
	for m: MeshInstance3D in holder.find_children("*", "MeshInstance3D", true, false):
		var b := m.global_transform * m.get_aabb()
		all = b if first else all.merge(b)
		first = false
	return all


func _sun(parent: Node, turn: Vector3, color: Color, energy: float, shadow: bool) -> void:
	var l := DirectionalLight3D.new()
	l.rotation_degrees = turn
	l.light_color = color
	l.light_energy = energy
	l.shadow_enabled = shadow
	parent.add_child(l)


func _axe() -> Node3D:
	var n: Node3D = load(WORLD + "axe.tscn").instantiate()
	var b := _mesh_box(n)
	print("axe box ", b)
	# lay the long side from bottom left to top right, with the flat of the blade to the viewer
	if b.size.z > b.size.x:
		n.rotation_degrees.y = 90
	var tilt := Node3D.new()
	tilt.add_child(n)
	n.scale = Vector3(1.5, 1.0, 1.25)
	tilt.rotation_degrees = Vector3(8, -18, -45)
	return tilt


func _mesh_box(n: Node) -> AABB:
	for m in n.find_children("*", "MeshInstance3D", true, false):
		return (m as MeshInstance3D).mesh.get_aabb()
	return AABB()


func _part(parent: Node3D, mesh: Mesh, mat: Material, at: Vector3, turn := Vector3.ZERO) -> void:
	var m := MeshInstance3D.new()
	m.mesh = mesh
	m.material_override = mat
	m.position = at
	m.rotation_degrees = turn
	parent.add_child(m)


func _flat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.9
	return m


func _bark() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_texture = load(WORLD + "textures/bark.res")
	m.albedo_color = Color(0.5, 0.37, 0.27)
	m.uv1_scale = Vector3(2, 1, 1)
	m.roughness = 0.95
	return m


func _log(parent: Node3D, at: Vector3, length: float, radius: float, turn: float) -> void:
	var one := Node3D.new()
	one.position = at
	one.rotation_degrees = Vector3(0, turn, 0)
	parent.add_child(one)
	var c := CylinderMesh.new()
	c.top_radius = radius
	c.bottom_radius = radius * 1.05
	c.height = length
	c.radial_segments = 14
	_part(one, c, _bark(), Vector3.ZERO, Vector3(90, 0, 0))
	for ring in [[0.9, Color(0.86, 0.66, 0.42)], [0.66, Color(0.72, 0.51, 0.3)], [0.58, Color(0.88, 0.69, 0.45)],
			[0.34, Color(0.7, 0.48, 0.28)], [0.26, Color(0.84, 0.63, 0.4)]]:
		var d := CylinderMesh.new()
		d.top_radius = radius * float(ring[0])
		d.bottom_radius = d.top_radius
		d.height = length + 0.02 + (1.0 - float(ring[0])) * 0.03
		d.radial_segments = 14
		_part(one, d, _flat(ring[1]), Vector3.ZERO, Vector3(90, 0, 0))


func _logs() -> Node3D:
	var n := Node3D.new()
	_log(n, Vector3(-0.27, 0, 0), 1.25, 0.25, 0)
	_log(n, Vector3(0.27, 0, 0.05), 1.2, 0.26, 0)
	_log(n, Vector3(0.0, 0.44, 0.02), 1.22, 0.24, 5)
	return n


func _planks() -> Node3D:
	var n := Node3D.new()
	var tones := [Color(0.93, 0.74, 0.52), Color(1.0, 0.82, 0.58), Color(0.86, 0.67, 0.46), Color(1.0, 0.85, 0.62)]
	var at := [Vector3(-0.2, 0, 0), Vector3(0.21, 0, 0.04), Vector3(-0.17, 0.12, 0.03), Vector3(0.12, 0.24, 0)]
	var turn := [0.0, 2.0, -3.0, 14.0]
	for i in 4:
		var b := BoxMesh.new()
		b.size = Vector3(0.37, 0.1, 1.45)
		var m := StandardMaterial3D.new()
		m.albedo_texture = load(WORLD + "textures/wood.res")
		m.albedo_color = tones[i]
		m.uv1_triplanar = true
		m.uv1_scale = Vector3(1.6, 1.6, 0.5)
		m.uv1_offset = Vector3(i * 0.37, i * 0.21, 0)
		m.roughness = 0.85
		_part(n, b, m, at[i], Vector3(0, turn[i], 0))
	return n


# ---------------------------------------------------------------- worn metal plate for the slots

func _slot() -> void:
	const N := 136
	var img := Image.create(N, N, false, Image.FORMAT_RGBA8)
	var grain := FastNoiseLite.new()
	grain.seed = 4
	grain.frequency = 0.035
	grain.fractal_octaves = 5
	var scratch := FastNoiseLite.new()
	scratch.seed = 9
	scratch.frequency = 0.05
	for y in N:
		for x in N:
			var ex := minf(x, N - 1 - x)
			var ey := minf(y, N - 1 - y)
			var cut := (ex + ey - 15.0) / 1.414          # corners cut off at an angle
			var edge := minf(minf(ex, ey), cut)
			if edge < 0.0:
				img.set_pixel(x, y, Color(0.1, 0.09, 0.08, clampf(1.0 + edge, 0, 1)))
				continue
			var g := grain.get_noise_2d(x, y)
			var s := scratch.get_noise_2d((x + y) * 0.35, (x - y) * 3.0)
			var c := Color(0.135, 0.13, 0.125).lerp(Color(0.24, 0.225, 0.205), clampf(0.42 + g * 0.5, 0, 1))
			c = c.lerp(Color(0.36, 0.2, 0.1), clampf((g - 0.2) * 1.6, 0, 0.22))      # rust
			c = c.lerp(Color(0.42, 0.4, 0.37), clampf((s - 0.42) * 2.4, 0, 0.4))     # scratches
			var light := 1.12 - 0.34 * float(y) / N
			c = Color(c.r * light, c.g * light, c.b * light, 0.93)
			if edge < 3.0:       # rim: lit from above, worn bright in places
				var rim := Color(0.52, 0.47, 0.4) if y < N / 2.0 else Color(0.27, 0.24, 0.21)
				c = c.lerp(rim, clampf(0.75 + g * 1.4, 0.2, 1.0))
				c.a = 1.0
			elif edge < 9.0:     # shadow just inside the rim: the plate looks pressed in
				var k := (edge - 3.0) / 6.0
				c = Color(c.r, c.g, c.b, c.a).lerp(Color(0.04, 0.035, 0.03, 0.96), (1.0 - k) * 0.65)
			img.set_pixel(x, y, c)
	img.generate_mipmaps()
	_save(ImageTexture.create_from_image(img), "slot.res")


# ---------------------------------------------------------------- the camp at dusk (waiting screen)

func _camp() -> void:
	var view := SubViewport.new()
	view.size = Vector2i(1920, 1080)
	view.own_world_3d = true
	view.msaa_3d = Viewport.MSAA_8X
	view.positional_shadow_atlas_size = 4096
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var env: Environment = (load(WORLD + "materials/daylight_environment.tres") as Environment).duplicate(true)
	var sky: ShaderMaterial = env.sky.sky_material.duplicate()
	sky.set_shader_parameter("top_color", Color(0.05, 0.1, 0.19))
	sky.set_shader_parameter("horizon_color", Color(0.72, 0.36, 0.2))
	sky.set_shader_parameter("below_color", Color(0.1, 0.08, 0.07))
	sky.set_shader_parameter("cloud_color", Color(0.36, 0.2, 0.2))
	sky.set_shader_parameter("cloud_cover", 0.45)
	env.sky.sky_material = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.3, 0.36, 0.5)
	env.ambient_light_energy = 0.4
	env.fog_light_color = Color(0.36, 0.23, 0.2)
	env.fog_density = 0.007
	var we := WorldEnvironment.new()
	we.environment = env
	view.add_child(we)
	_sun(view, Vector3(-7, 200, 0), Color(1.0, 0.36, 0.14), 0.7, true)
	for what in ["ground.tscn", "heartland_dressing.tscn"]:
		view.add_child(load(WORLD + what).instantiate())
	var camp := Node3D.new()
	camp.position = Vector3(-1.9, 0, 0.1)       # the fire lies on the bare patch of earth
	view.add_child(camp)
	print("oak ", _mesh_box(load(WORLD + "oak_tree.tscn").instantiate()), " wall ", _mesh_box(load(WORLD + "plank_wall.tscn").instantiate()))
	for t in [[-6.2, -4.0, 1.15, 20], [7.6, -7.0, 1.25, 130], [-11.0, -14.0, 1.2, 250], [12.0, -17.0, 1.1, 60], [3.0, -24.0, 1.0, 10], [-3.5, -28.0, 1.1, 90]]:
		var o: Node3D = load(WORLD + "oak_tree.tscn").instantiate()
		o.position = Vector3(t[0], 0, t[1])
		o.scale = Vector3.ONE * float(t[2])
		o.rotation_degrees.y = t[3]
		camp.add_child(o)
	# a half finished shelter beside the fire
	for w in [[3.4, -4.9, 0, 0], [5.1, -3.4, 78, 0]]:
		var p: Node3D = load(WORLD + "plank_wall.tscn").instantiate()
		p.position = Vector3(w[0], 0, w[1])
		p.rotation_degrees = Vector3(w[3], w[2], 0)
		camp.add_child(p)
	var saw: Node3D = load(WORLD + "oak_stump.tscn").instantiate()
	saw.position = Vector3(1.0, 0, -4.4)
	camp.add_child(saw)
	# fire place: logs, stones and light. The flames themselves are drawn live by camp.gdshader.
	var fire := Vector3(2.2, 0, -2.2)
	for i in 5:
		var stick := Node3D.new()
		stick.position = fire + Vector3(0, 0.12, 0)
		stick.rotation_degrees = Vector3(0, i * 72.0, 0)
		camp.add_child(stick)
		var c := CylinderMesh.new()
		c.top_radius = 0.05
		c.bottom_radius = 0.07
		c.height = 0.72
		_part(stick, c, _bark(), Vector3(0, 0.18, 0.17), Vector3(-28, 0, 0))
	for i in 9:
		var r: Node3D = load(WORLD + "rock_small.tscn").instantiate()
		var a := TAU * i / 9.0
		r.position = fire + Vector3(cos(a), 0, sin(a)) * 0.62
		r.scale = Vector3.ONE * 0.42
		r.rotation.y = a * 3.0
		camp.add_child(r)
	var glow := OmniLight3D.new()
	glow.position = fire + Vector3(0, 0.75, 0.1)
	glow.light_color = Color(1.0, 0.64, 0.36)
	glow.light_energy = 5.0
	glow.omni_range = 9.0
	glow.omni_attenuation = 1.2
	glow.shadow_enabled = true
	camp.add_child(glow)
	var cam := Camera3D.new()
	cam.fov = 46
	camp.add_child(cam)
	cam.look_at_from_position(camp.position + Vector3(-0.6, 1.25, 4.6), camp.position + Vector3(0.1, 1.95, -4))
	for i in 12:
		await process_frame
	await RenderingServer.frame_post_draw
	print("FIRE uv ", cam.unproject_position(camp.position + fire + Vector3(0, 0.15, 0)) / Vector2(view.size),
		" top ", cam.unproject_position(camp.position + fire + Vector3(0, 1.0, 0)) / Vector2(view.size))
	var img := view.get_texture().get_image()
	img.convert(Image.FORMAT_RGB8)
	var tex := PortableCompressedTexture2D.new()
	tex.keep_compressed_buffer = true
	tex.create_from_image(img, PortableCompressedTexture2D.COMPRESSION_MODE_LOSSY, false, 0.86)
	_save(tex, "camp.res")
	view.queue_free()


func _save(r: Resource, file: String) -> void:
	print(file, " ", error_string(ResourceSaver.save(r, OUT + file, ResourceSaver.FLAG_COMPRESS)))
	if OS.get_environment("UI_ART_PNG") != "":
		(r as Texture2D).get_image().save_png(OS.get_environment("UI_ART_PNG") + "/" + file.replace(".res", ".png"))
