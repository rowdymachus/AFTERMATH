extends SceneTree
const A := "res://study/"

func put(root: Node, name: String, t: Transform3D) -> Node3D:
	var n: Node3D = load(A + name + ".tscn").instantiate()
	n.transform = t
	root.add_child(n)
	return n

func _init() -> void:
	run()

func run() -> void:
	await process_frame
	var out: String = OS.get_cmdline_user_args()[0]
	var vp := SubViewport.new()
	vp.size = Vector2i(1600, 900)
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.msaa_3d = Viewport.MSAA_4X
	root.add_child(vp)
	var w := Node3D.new()
	vp.add_child(w)
	var i4 := Transform3D.IDENTITY
	put(w, "light", i4)
	put(w, "ground_study", i4)
	put(w, "house", i4)
	put(w, "oak", Transform3D(Basis(Vector3.UP, 0.4), Vector3(-8.2, 0.0, -0.8)))
	put(w, "stone_wall", Transform3D(Basis(Vector3.UP, -0.22), Vector3(3.9, 0.02, 4.6)))
	put(w, "rock", Transform3D(Basis(Vector3.UP, 0.5), Vector3(-5.0, 0.0, 4.4)))
	put(w, "chopping_block", Transform3D(i4.basis, Vector3(-1.9, 0, 4.6)))
	# axe bitten into the block, handle towards the viewer
	var b := Basis(Vector3.UP, 0.75) * Basis(Vector3.RIGHT, deg_to_rad(-122))
	put(w, "axe_crude", Transform3D(b, Vector3(-1.9, 0.475, 4.6) - b * Vector3(0, 0.52, -0.188)))
	var cam := Camera3D.new()
	w.add_child(cam)
	cam.current = true
	var shots := {
		"1_together": [Vector3(3.2, 1.9, 14.2), Vector3(-1.3, 2.35, 0), 50.0],
		"2_house": [Vector3(-3.6, 1.7, 7.6), Vector3(-0.3, 2.3, 1.0), 58.0],
		"3_oak": [Vector3(-4.6, 1.6, 11.5), Vector3(-8.0, 3.7, -0.8), 52.0],
		"4_axe": [Vector3(-2.75, 1.12, 5.5), Vector3(-1.85, 0.62, 4.62), 42.0],
		"5_rock": [Vector3(-4.3, 1.35, 7.4), Vector3(-5.0, 0.42, 4.4), 42.0],
		"6_stone_wall": [Vector3(5.2, 1.5, 9.0), Vector3(6.2, 0.45, 5.0), 50.0],
		"7_ground": [Vector3(0.6, 1.6, 9.2), Vector3(0.3, 0.0, 5.6), 55.0],
		"8_clay": [Vector3(-3.7, 1.55, 4.1), Vector3(-2.3, 1.25, 2.1), 50.0],
	}
	var rid := vp.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	for k in shots:
		cam.fov = shots[k][2]
		cam.look_at_from_position(shots[k][0], shots[k][1])
		for i in 14:
			await process_frame
		var img := vp.get_texture().get_image()
		img.save_png(out + "/" + k + ".png")
		if k == "1_together":
			img.convert(Image.FORMAT_L8)
			img.save_png(out + "/9_grey_test.png")
		print("%s tris=%d draws=%d shadow tris=%d gpu=%.2fms" % [k,
			RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME),
			RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_DRAW_CALLS_IN_FRAME),
			RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_SHADOW, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME),
			RenderingServer.viewport_get_measured_render_time_gpu(rid)])
	quit()
